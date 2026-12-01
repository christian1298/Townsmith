//! Account identity and server-issued session tokens (D-041).
//!
//! This module is the pure, transport-free half of
//! `docs/83 - Remote Transport and Authentication.md`: it knows nothing about
//! sockets, TLS, rustls, frames, or [`crate::world::ServerWorld`]. It provides
//! two standalone pieces:
//!
//! - [`accounts`] — the operator-provisioned local account file
//!   (`account_id`, Argon2id PHC hash, display name, optional `role`), validated
//!   on load and read with a `0600` mode requirement on Unix. The role is
//!   server-granted: it is read from the operator file only, defaults to
//!   `mayor`, and no client frame can supply or change one.
//! - [`token`] — the [`token::SessionTokens`] authority: CSPRNG session
//!   tokens, BLAKE3 hashes at rest, a 24 h absolute expiry, generation
//!   rotation, and stale-generation family revocation, driven by an injected
//!   clock (every call takes `now_secs`; there is no wall clock here).
//!
//! # Contract
//!
//! - The server issues every token. A client never chooses a token, an
//!   account id, a generation, an expiry, or a family. The API has no path
//!   that accepts a client-supplied identity: [`token::SessionTokens::authenticate`]
//!   and [`token::SessionTokens::rotate`] resolve the account from the token
//!   hash, and that is the only account the caller ever sees.
//! - Tokens are opaque: only `BLAKE3(token)` is stored, and `Debug` for
//!   [`token::SessionToken`] prints `[redacted]`. A token, password, or hash
//!   never appears in an error message.
//! - Absolute expiry is server-side only. Rotation never extends
//!   `expires_at`; a lost rotation response requires a fresh authentication.
//! - A rejected operation does not mutate the store (except the documented
//!   reuse case: presenting a superseded generation revokes the family, which
//!   is the security response, not a silent retry).
//!
//! # Not implemented here
//!
//! TLS, the listener handshake, `hello`/`auth_*`/`resume` frames, per-IP and
//! per-account rate limits, bans, audit sinks, and the `ServerSave` account
//! link are separate milestones. This module only adds the account file and
//! the token authority; no protocol v1 shape changes.

pub mod accounts;
pub mod token;

use std::fmt;

/// Stable authentication and account error codes.
///
/// These strings are the wire/API contract from
/// `docs/83 - Remote Transport and Authentication.md` §7 plus the `account.*`
/// file-validation codes. Do not rename them; add new ones instead.
pub mod codes {
    /// A valid hello on an auth-enabled server, or a command before auth.
    pub const AUTH_REQUIRED: &str = "auth.required";
    /// Uniform failure for an unknown account, a wrong password, or a token
    /// that is not bound to this channel. Never distinguishes the cause.
    pub const AUTH_INVALID: &str = "auth.invalid";
    /// The token's absolute expiry passed. Resume cannot extend it.
    pub const AUTH_EXPIRED: &str = "auth.expired";
    /// The account is banned. Checked before a token is issued.
    pub const AUTH_BANNED: &str = "auth.banned";
    /// A per-IP or per-account handshake budget is exhausted.
    pub const AUTH_RATE_LIMITED: &str = "auth.rate_limited";
    /// An old token generation, a logout/kick, or a revoked family.
    pub const RESUME_REVOKED: &str = "resume.revoked";
    /// The token was issued by a different server instance.
    pub const SERVER_IDENTITY_MISMATCH: &str = "server.identity_mismatch";

    /// The account file is missing or cannot be read.
    pub const RNG_UNAVAILABLE: &str = "rng.unavailable";
    pub const ACCOUNT_FILE_UNREADABLE: &str = "account.file_unreadable";
    /// The account file grants group/other access; it must be `0600`.
    pub const ACCOUNT_FILE_INSECURE: &str = "account.file_insecure";
    /// The account file is not valid JSON or has the wrong shape.
    pub const ACCOUNT_FILE_INVALID: &str = "account.file_invalid";
    /// The account file uses a format version this server does not read.
    pub const ACCOUNT_FILE_VERSION: &str = "account.file_version";
    /// Two records share an account id or a display name.
    pub const ACCOUNT_DUPLICATE: &str = "account.duplicate";
    /// The account file holds more than
    /// [`crate::auth::accounts::MAX_ACCOUNTS`] records.
    pub const ACCOUNT_LIMIT: &str = "account.limit";
    /// An `account_id` is not a namespaced id (`local:` or `steam:`).
    pub const ACCOUNT_ID_INVALID: &str = "account.id_invalid";
    /// A display name is empty, too long, or contains control characters.
    pub const ACCOUNT_NAME_INVALID: &str = "account.name_invalid";
    /// The stored password hash is not a valid Argon2id PHC string.
    pub const ACCOUNT_HASH_INVALID: &str = "account.hash_invalid";
    /// A record's `role` is not one of `viewer`, `mayor`, or `admin` in the
    /// exact lowercase spelling.
    pub const ACCOUNT_ROLE_INVALID: &str = "account.role_invalid";
    /// The account exists but is disabled; it cannot authenticate.
    pub const ACCOUNT_DISABLED: &str = "account.disabled";

    /// A session-token lifetime is zero or otherwise unusable.
    pub const TOKEN_TTL_INVALID: &str = "token.ttl_invalid";
}

/// An authentication or account-file failure with a stable code.
///
/// `message()` is diagnostic text for operators and tests. It never contains
/// a token, a password, a password hash, or a secret derived from one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AuthError {
    code: &'static str,
    message: String,
}

impl AuthError {
    /// Build an error with a stable code and a redacted message.
    #[must_use]
    pub fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    /// The stable code; see [`codes`].
    #[must_use]
    pub const fn code(&self) -> &'static str {
        self.code
    }

    /// Operator-facing diagnostic text. Never contains a secret.
    #[must_use]
    pub fn message(&self) -> &str {
        &self.message
    }

    /// The uniform authentication failure (`auth.invalid`).
    #[must_use]
    pub fn invalid(message: impl Into<String>) -> Self {
        Self::new(codes::AUTH_INVALID, message)
    }

    /// The token expiry failure (`auth.expired`).
    #[must_use]
    pub fn expired() -> Self {
        Self::new(
            codes::AUTH_EXPIRED,
            "session token expired; authenticate again",
        )
    }

    /// The revoked-family failure (`resume.revoked`).
    #[must_use]
    pub fn revoked(message: impl Into<String>) -> Self {
        Self::new(codes::RESUME_REVOKED, message)
    }

    /// The cross-server failure (`server.identity_mismatch`).
    #[must_use]
    pub fn identity_mismatch() -> Self {
        Self::new(
            codes::SERVER_IDENTITY_MISMATCH,
            "session token was issued by a different server",
        )
    }

    /// The account is disabled (`account.disabled`).
    #[must_use]
    pub fn disabled() -> Self {
        Self::new(codes::ACCOUNT_DISABLED, "account is disabled")
    }
}

impl fmt::Display for AuthError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for AuthError {}

#[cfg(test)]
mod tests {
    use super::{codes, AuthError};

    #[test]
    fn error_codes_are_stable_and_distinct() {
        let all = [
            codes::AUTH_REQUIRED,
            codes::AUTH_INVALID,
            codes::AUTH_EXPIRED,
            codes::AUTH_BANNED,
            codes::AUTH_RATE_LIMITED,
            codes::RESUME_REVOKED,
            codes::SERVER_IDENTITY_MISMATCH,
            codes::ACCOUNT_FILE_UNREADABLE,
            codes::ACCOUNT_FILE_INSECURE,
            codes::ACCOUNT_FILE_INVALID,
            codes::ACCOUNT_FILE_VERSION,
            codes::ACCOUNT_DUPLICATE,
            codes::ACCOUNT_LIMIT,
            codes::ACCOUNT_ID_INVALID,
            codes::ACCOUNT_NAME_INVALID,
            codes::ACCOUNT_HASH_INVALID,
            codes::ACCOUNT_ROLE_INVALID,
            codes::ACCOUNT_DISABLED,
            codes::TOKEN_TTL_INVALID,
        ];
        for (index, left) in all.iter().enumerate() {
            for right in all.iter().skip(index + 1) {
                assert_ne!(left, right, "duplicate code {left}");
            }
        }
        assert_eq!(codes::AUTH_INVALID, "auth.invalid");
        assert_eq!(codes::RESUME_REVOKED, "resume.revoked");
        assert_eq!(codes::SERVER_IDENTITY_MISMATCH, "server.identity_mismatch");
    }

    #[test]
    fn display_and_code_agree() {
        let error = AuthError::invalid("bad proof");
        assert_eq!(error.code(), codes::AUTH_INVALID);
        assert_eq!(error.to_string(), "auth.invalid: bad proof");
        assert_eq!(
            AuthError::expired().code(),
            codes::AUTH_EXPIRED,
            "expiry keeps its own code"
        );
    }
}
