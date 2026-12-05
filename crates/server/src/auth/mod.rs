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
//! - [`bans`] — the operator ban file keyed by `account_id`. A ban is checked
//!   only after a password or token verifies, never before, so an
//!   unauthenticated caller cannot use `auth.banned` to enumerate accounts.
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
//! per-account rate limits, audit sinks, and the `ServerSave` account link are
//! separate milestones. This module adds the account file, the token authority,
//! and the operator ban file; no protocol v1 shape changes.

pub mod accounts;
pub mod bans;
pub mod token;

use std::fmt;
use std::fs;
use std::path::Path;

use accounts::{AccountId, AccountRecord, AccountStore};
use bans::BanList;
use token::{IssuedToken, ServerId, SessionToken, SessionTokens};

/// Process-only authentication state attached to one [`crate::world::ServerWorld`].
///
/// It bundles the operator account store, the server-issued token authority,
/// and the injected wall clock the executor uses for token expiry. It is
/// **not** save data: it is never serialized, never part of the world
/// checksum, and a loaded world starts with [`None`].
///
/// The world holds this behind an `Option`; `None` is the unchanged loopback
/// and debug path where `hello` is open and `auth_join` is rejected with
/// [`codes::AUTH_REQUIRED`]. `Some` enables the D-041 handshake: plain `hello`
/// is rejected, `auth_join` verifies a password and issues a token, and
/// `resume` rotates that token.
#[derive(Debug, Clone)]
pub struct AuthState {
    accounts: AccountStore,
    tokens: SessionTokens,
    /// Operator ban file, if one was installed. `None` means no account is
    /// banned; the check is skipped entirely.
    bans: Option<BanList>,
    /// Injected server clock, seconds since the Unix epoch. The listener
    /// refreshes it once per decoded frame; tests set it directly.
    now_secs: u64,
}

impl AuthState {
    /// Build the state for one server instance.
    ///
    /// `server_id` must be stable for the lifetime of the process: a token
    /// minted under one id is rejected by another.
    #[must_use]
    pub fn new(accounts: AccountStore, server_id: ServerId, now_secs: u64) -> Self {
        Self {
            accounts,
            tokens: SessionTokens::new(server_id),
            bans: None,
            now_secs,
        }
    }

    /// The operator account store.
    #[must_use]
    pub fn accounts(&self) -> &AccountStore {
        &self.accounts
    }

    /// The installed ban list, if any.
    #[must_use]
    pub fn bans(&self) -> Option<&BanList> {
        self.bans.as_ref()
    }

    /// Install the operator ban list.
    ///
    /// This is process configuration from `--bans`; it is not save data and
    /// never takes part in the world checksum. Every account that is newly
    /// present in the list has all of its live token families revoked, so a
    /// ban takes effect for reconnects immediately and the executor evicts a
    /// live session on its next command. Re-installing an unchanged list is
    /// idempotent.
    pub fn set_bans(&mut self, bans: BanList) {
        let newly_banned: Vec<AccountId> = bans
            .iter()
            .filter(|entry| {
                !self
                    .bans
                    .as_ref()
                    .is_some_and(|previous| previous.contains(&entry.account_id))
            })
            .map(|entry| entry.account_id.clone())
            .collect();
        for account_id in newly_banned {
            self.tokens.revoke_account(&account_id);
        }
        self.bans = Some(bans);
    }

    /// The server-issued token authority.
    #[must_use]
    pub fn tokens(&self) -> &SessionTokens {
        &self.tokens
    }

    /// Mutable access to the token authority.
    pub fn tokens_mut(&mut self) -> &mut SessionTokens {
        &mut self.tokens
    }

    /// Current injected server clock.
    #[must_use]
    pub const fn now_secs(&self) -> u64 {
        self.now_secs
    }

    /// Advance or reset the injected server clock.
    pub fn set_now_secs(&mut self, now_secs: u64) {
        self.now_secs = now_secs;
    }

    /// Resolve the `auth_join` account field to an account id.
    ///
    /// A namespaced account id (`local:…`) is accepted first, then a display
    /// name (case-insensitively) because the local file guarantees unique
    /// labels. A display name is a label, not identity: the returned id always
    /// comes from the operator file.
    #[must_use]
    pub fn account_id_for(&self, account: &str) -> Option<AccountId> {
        if let Ok(id) = AccountId::parse(account) {
            if self.accounts.get(&id).is_some() {
                return Some(id);
            }
        }
        self.accounts
            .account_for_display_name(account)
            .map(|record| record.account_id.clone())
    }

    /// Verify a password uniformly.
    ///
    /// An unknown account and a wrong password return the same
    /// [`codes::AUTH_INVALID`] error after equivalent Argon2id work. The
    /// caller must never branch on which one failed.
    pub fn verify(&self, account: &str, credential: &str) -> Result<AccountRecord, AuthError> {
        let record = match self.account_id_for(account) {
            Some(account_id) => self.accounts.verify(&account_id, credential).cloned()?,
            None => {
                // Spend the same verification work as a real account so the
                // unknown-account path is not a timing oracle.
                let _ = self.accounts.verify(&dummy_account_id(), credential);
                return Err(AuthError::invalid("invalid account or password"));
            }
        };
        // Check the ban only after the password verified, so a banned account
        // is not distinguishable from an unknown one without the credential.
        if self
            .bans
            .as_ref()
            .is_some_and(|bans| bans.contains(&record.account_id))
        {
            return Err(AuthError::banned());
        }
        Ok(record)
    }

    /// The operator record for an authenticated account, if it still exists.
    #[must_use]
    pub fn record_for(&self, account_id: &AccountId) -> Option<&AccountRecord> {
        self.accounts.get(account_id)
    }

    /// Issue the first token of a new family for `account_id`.
    ///
    /// # Errors
    ///
    /// Propagates [`codes::TOKEN_TTL_INVALID`] if the expiry overflows the
    /// clock or [`codes::RNG_UNAVAILABLE`] if the CSPRNG fails.
    pub fn issue(&mut self, account_id: AccountId) -> Result<IssuedToken, AuthError> {
        let now = self.now_secs;
        self.tokens.issue(account_id, None, now)
    }

    /// Rotate a presented resume token, using the injected clock.
    ///
    /// A stale generation revokes the family inside the authority and fails
    /// with [`codes::RESUME_REVOKED`]; every other rejection leaves the
    /// authority untouched.
    pub fn rotate(&mut self, token: &SessionToken) -> Result<IssuedToken, AuthError> {
        let now = self.now_secs;
        self.tokens.rotate(token, None, now)
    }

    /// Validate a presented resume token without rotating it.
    pub fn authenticate(&mut self, token: &SessionToken) -> Result<token::TokenClaims, AuthError> {
        let now = self.now_secs;
        self.tokens.authenticate(token, None, now)
    }
}

/// Require `0600` (no group/other bits) on Unix.
///
/// Shared by the account and ban file loaders so both enforce the same
/// policy. `code` is the file-specific insecure-mode code and `label` names
/// the file in the diagnostic (`account file`, `ban file`). Non-Unix builds
/// have no mode bits to check.
#[cfg(unix)]
pub(crate) fn ensure_private_mode(
    path: &Path,
    metadata: &fs::Metadata,
    code: &'static str,
    label: &str,
) -> Result<(), AuthError> {
    use std::os::unix::fs::PermissionsExt;

    let mode = metadata.permissions().mode() & 0o777;
    if mode & 0o077 != 0 {
        return Err(AuthError::new(
            code,
            format!(
                "{label} {} has mode {mode:04o}; expected 0600 or stricter",
                path.display()
            ),
        ));
    }
    Ok(())
}

/// Non-Unix builds have no mode bits to check.
#[cfg(not(unix))]
pub(crate) fn ensure_private_mode(
    _path: &Path,
    _metadata: &fs::Metadata,
    _code: &'static str,
    _label: &str,
) -> Result<(), AuthError> {
    Ok(())
}

/// A syntactically valid account id used only to spend dummy verification work.
fn dummy_account_id() -> AccountId {
    AccountId::parse("local:00000000000000000000000000000000")
        .expect("built-in dummy account id is valid")
}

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
    /// No live connection exists for the requested player identity.
    pub const PLAYER_UNKNOWN: &str = "auth.player_unknown";
    /// The token was issued by a different server instance.
    pub const SERVER_IDENTITY_MISMATCH: &str = "server.identity_mismatch";

    /// The account file is missing or cannot be read.
    pub const RNG_UNAVAILABLE: &str = "rng.unavailable";
    pub const ACCOUNT_FILE_UNREADABLE: &str = "account.file_unreadable";
    /// The account file grants group/other access; it must be `0600`.
    pub const ACCOUNT_FILE_INSECURE: &str = "account.file_insecure";
    /// The ban file grants group/other access; it must be `0600`.
    pub const BAN_FILE_INSECURE: &str = "ban.file_insecure";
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

    /// The banned-account failure (`auth.banned`).
    #[must_use]
    pub fn banned() -> Self {
        Self::new(codes::AUTH_BANNED, "this account is banned by the operator")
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
            codes::BAN_FILE_INSECURE,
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
