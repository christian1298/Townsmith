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
//! - [`bans`] — the operator ban file keyed by `account_id` and by exact-host
//!   or CIDR network. A ban is checked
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
//! TLS, the listener handshake, `hello`/`auth_*`/`resume` frames, the
//! per-IP pre-auth connection cap, audit sinks, and the `ServerSave` account
//! link are separate milestones. This module adds the account file, the token
//! authority, the operator ban file, and the per-name/per-account failure
//! cooldown; no protocol v1 shape changes.

pub mod accounts;
pub mod bans;
pub mod token;

use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::net::IpAddr;
use std::path::Path;

use serde::{Deserialize, Serialize};

use accounts::{AccountId, AccountRecord, AccountStore};
use bans::BanList;
use token::{IssuedToken, ServerId, SessionToken, SessionTokens};

/// Failed-credential attempts before a cooldown starts.
const FAILURE_THRESHOLD: u32 = 5;
/// Window in which failures count toward one cooldown.
const FAILURE_WINDOW_SECS: u64 = 60;
/// First cooldown; doubles per further failure.
const BACKOFF_BASE_SECS: u64 = 30;
/// Hard cooldown ceiling.
const BACKOFF_MAX_SECS: u64 = 15 * 60;
/// Bound on per-account/per-name failure records. Keeps a stream of distinct
/// submitted names from growing process memory without bound.
const FAILURE_TRACKER_CAPACITY: usize = 4_096;

/// One account's or submitted name's recent failed-credential state.
#[derive(Debug, Clone, Copy)]
struct FailureState {
    window_start: u64,
    last_failure: u64,
    count: u32,
    blocked_until: u64,
}

/// Failure-tracker key: a known account id, or a normalized submitted name.
///
/// Unknown names must share the cooldown path, otherwise the `auth.rate_limited`
/// code itself tells an attacker whether a name is registered.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
enum FailureKey {
    Account(AccountId),
    Name(String),
}

/// Normalize an unknown submitted name for bounded tracking.
fn failure_name(account: &str) -> String {
    account.trim().to_lowercase().chars().take(128).collect()
}

/// Process-local authentication counters.
///
/// Exposed through `server_status`; never saved, journaled, or included in the
/// world checksum. Counters are monotonic for the life of the process and
/// contain no account ids, names, or addresses.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuthCounters {
    /// Successful `auth_join` credential verifications.
    #[serde(default)]
    pub auth_ok: u64,
    /// Failed credential verifications, including banned and disabled paths.
    #[serde(default)]
    pub auth_fail: u64,
    /// Successful token rotations.
    #[serde(default)]
    pub resume_rotated: u64,
    /// Reuse of a revoked or superseded token family, including stale
    /// generations, logout, kick, and ban revocations.
    #[serde(default)]
    pub resume_reuse_detected: u64,
    /// Credential, resume, or live-session attempts rejected because the
    /// account is banned.
    #[serde(default)]
    pub banned_attempt: u64,
    /// Attempts rejected by the per-account cooldown.
    #[serde(default)]
    pub rate_limited: u64,
}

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
    /// Per-account failed-login backoff. Known accounts are keyed by id and
    /// unknown names by a normalized submitted name, so the cooldown code is
    /// uniform. Bounded by [`FAILURE_TRACKER_CAPACITY`] and pruned as entries
    /// age out.
    failures: BTreeMap<FailureKey, FailureState>,
    /// Monotonic process counters. Not saved or checksummed.
    counters: AuthCounters,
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
            failures: BTreeMap::new(),
            counters: AuthCounters::default(),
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

    /// True when `ip` is banned at `now`.
    ///
    /// IP bans are checked before a credential is verified, so this is the
    /// pre-auth half of the ban check. An unexpired exact-host or CIDR record
    /// covering the canonical address (IPv4-mapped IPv6 folded to IPv4) blocks
    /// the connection.
    #[must_use]
    pub fn is_ip_banned(&self, ip: IpAddr, now: u64) -> bool {
        self.bans
            .as_ref()
            .is_some_and(|bans| bans.is_ip_banned(ip, now))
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
                let now = self.now_secs;
                !self
                    .bans
                    .as_ref()
                    .is_some_and(|previous| previous.is_banned(&entry.account_id, now))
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

    /// Process-local authentication counters.
    #[must_use]
    pub const fn counters(&self) -> AuthCounters {
        self.counters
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
    /// [`codes::AUTH_INVALID`] error after equivalent Argon2id work. Both known
    /// accounts and unknown submitted names accumulate the same bounded
    /// failed-attempt cooldown, so a blocked name returns
    /// [`codes::AUTH_RATE_LIMITED`] without revealing whether it is
    /// registered. A valid password during a known account's cooldown is
    /// rejected before any hash work.
    pub fn verify(&mut self, account: &str, credential: &str) -> Result<AccountRecord, AuthError> {
        let now = self.now_secs;
        let known = self.account_id_for(account);
        let key = match &known {
            Some(account_id) => FailureKey::Account(account_id.clone()),
            None => FailureKey::Name(failure_name(account)),
        };
        if self
            .failures
            .get(&key)
            .is_some_and(|state| state.blocked_until > now)
        {
            self.counters.rate_limited = self.counters.rate_limited.saturating_add(1);
            return Err(AuthError::rate_limited());
        }

        let result = match &known {
            Some(account_id) => match self.accounts.verify(account_id, credential).cloned() {
                Ok(record) => {
                    self.failures.remove(&key);
                    // Check the ban only after the password verified, so a
                    // banned account is not distinguishable from an unknown
                    // one without the credential.
                    if self
                        .bans
                        .as_ref()
                        .is_some_and(|bans| bans.is_banned(&record.account_id, now))
                    {
                        self.counters.banned_attempt =
                            self.counters.banned_attempt.saturating_add(1);
                        self.counters.auth_fail = self.counters.auth_fail.saturating_add(1);
                        Err(AuthError::banned())
                    } else {
                        self.counters.auth_ok = self.counters.auth_ok.saturating_add(1);
                        Ok(record)
                    }
                }
                Err(error) => {
                    self.counters.auth_fail = self.counters.auth_fail.saturating_add(1);
                    self.record_failure(&key);
                    Err(error)
                }
            },
            None => {
                // Spend the same verification work as a real account so the
                // unknown-account path is not a timing oracle.
                let _ = self.accounts.verify(&dummy_account_id(), credential);
                self.counters.auth_fail = self.counters.auth_fail.saturating_add(1);
                self.record_failure(&key);
                Err(AuthError::invalid("invalid account or password"))
            }
        };
        self.prune_failures(now);
        result
    }

    /// Record one failed credential attempt and arm the cooldown.
    fn record_failure(&mut self, key: &FailureKey) {
        let now = self.now_secs;
        if !self.failures.contains_key(key) && self.failures.len() >= FAILURE_TRACKER_CAPACITY {
            // Never evict a blocked entry; if every slot is blocked, leave the
            // new name untracked rather than weaken an active cooldown.
            if !self.evict_unblocked(now) {
                return;
            }
        }
        let state = self.failures.entry(key.clone()).or_insert(FailureState {
            window_start: now,
            last_failure: now,
            count: 0,
            blocked_until: 0,
        });
        if state.count < FAILURE_THRESHOLD {
            if now.saturating_sub(state.window_start) > FAILURE_WINDOW_SECS {
                state.window_start = now;
                state.count = 0;
            }
        } else if now.saturating_sub(state.last_failure) >= BACKOFF_MAX_SECS {
            // A full ceiling-length idle period earns a fresh burst.
            state.window_start = now;
            state.count = 0;
        }
        state.count = state.count.saturating_add(1);
        state.last_failure = now;
        if state.count >= FAILURE_THRESHOLD {
            let exponent = (state.count - FAILURE_THRESHOLD).min(5);
            let cooldown = BACKOFF_BASE_SECS
                .saturating_mul(1_u64 << exponent)
                .min(BACKOFF_MAX_SECS);
            state.blocked_until = now.saturating_add(cooldown);
        }
    }

    /// Drop aged-out failure records and enforce the tracker bound.
    ///
    /// An unblocked entry is kept for the full backoff ceiling after its last
    /// failure, so an unrelated login cannot reset an attacker's escalation
    /// ladder.
    fn prune_failures(&mut self, now: u64) {
        self.failures.retain(|_, state| {
            state.blocked_until > now || now.saturating_sub(state.last_failure) <= BACKOFF_MAX_SECS
        });
        while self.failures.len() > FAILURE_TRACKER_CAPACITY && self.evict_unblocked(now) {}
    }

    /// Remove the oldest unblocked failure record, if any.
    fn evict_unblocked(&mut self, now: u64) -> bool {
        let oldest = self
            .failures
            .iter()
            .filter(|(_, state)| state.blocked_until <= now)
            .min_by_key(|(_, state)| state.last_failure)
            .map(|(key, _)| key.clone());
        if let Some(key) = oldest {
            self.failures.remove(&key);
            true
        } else {
            false
        }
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
        let result = self.tokens.rotate(token, None, now);
        match &result {
            Ok(_) => {
                self.counters.resume_rotated = self.counters.resume_rotated.saturating_add(1);
            }
            Err(error) => self.note_token_error(error),
        }
        result
    }

    /// Validate a presented resume token without rotating it.
    pub fn authenticate(&mut self, token: &SessionToken) -> Result<token::TokenClaims, AuthError> {
        let now = self.now_secs;
        let result = self.tokens.authenticate(token, None, now);
        if let Err(error) = &result {
            self.note_token_error(error);
        }
        result
    }

    fn note_token_error(&mut self, error: &AuthError) {
        if error.code() == codes::RESUME_REVOKED {
            self.counters.resume_reuse_detected =
                self.counters.resume_reuse_detected.saturating_add(1);
        }
    }

    /// Count a ban rejection that happened outside credential verification:
    /// a resume for a banned account, or eviction of a live banned session.
    pub fn note_banned_attempt(&mut self) {
        self.counters.banned_attempt = self.counters.banned_attempt.saturating_add(1);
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
    /// A per-name cooldown or the pre-auth connection cap is exhausted.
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
    /// A served `ban`/`unban` needs an operator ban file (`--bans PATH`).
    pub const BAN_FILE_REQUIRED: &str = "ban.file_required";
    /// A `ban` reason is empty or longer than the documented limit.
    pub const BAN_REASON_INVALID: &str = "ban.reason_invalid";
    /// A `--ban-ip`/`--ban-remove-ip` address is not a valid IPv4/IPv6 literal.
    pub const BAN_IP_INVALID: &str = "ban.ip_invalid";
    /// A ban duration is not `30m`, `24h`, `7d`, or `never`.
    pub const BAN_DURATION_INVALID: &str = "ban.duration_invalid";
    /// A CIDR prefix has a bad mask length, set host bits, or is wider than
    /// `/8` (IPv4) or `/16` (IPv6).
    pub const BAN_CIDR_INVALID: &str = "ban.cidr_invalid";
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
    /// A display-name lookup matched no account in the file.
    pub const ACCOUNT_NOT_FOUND: &str = "account.not_found";
    /// A display-name lookup matched more than one account in the file.
    pub const ACCOUNT_AMBIGUOUS: &str = "account.ambiguous";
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

    /// A per-name cooldown or the pre-auth connection cap is exhausted
    /// (`auth.rate_limited`).
    #[must_use]
    pub fn rate_limited() -> Self {
        Self::new(
            codes::AUTH_RATE_LIMITED,
            "too many failed authentication attempts; wait before trying again",
        )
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
            codes::BAN_FILE_REQUIRED,
            codes::BAN_REASON_INVALID,
            codes::BAN_IP_INVALID,
            codes::BAN_CIDR_INVALID,
            codes::ACCOUNT_FILE_INVALID,
            codes::ACCOUNT_FILE_VERSION,
            codes::ACCOUNT_DUPLICATE,
            codes::ACCOUNT_LIMIT,
            codes::ACCOUNT_ID_INVALID,
            codes::ACCOUNT_NAME_INVALID,
            codes::ACCOUNT_HASH_INVALID,
            codes::ACCOUNT_ROLE_INVALID,
            codes::ACCOUNT_NOT_FOUND,
            codes::ACCOUNT_AMBIGUOUS,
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

    fn backoff_auth(now: u64) -> super::AuthState {
        use super::accounts::{AccountRecord, AccountRole, AccountStore};
        use super::token::ServerId;

        let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#)
            .expect("empty account store");
        store
            .insert(
                AccountRecord::provision_with_role("alice", "password123", AccountRole::Mayor, now)
                    .expect("provision account"),
            )
            .expect("insert account");
        super::AuthState::new(
            store,
            ServerId::parse("test-server").expect("server id"),
            now,
        )
    }

    fn wrong_password(auth: &mut super::AuthState) -> &'static str {
        auth.verify("alice", "wrong password")
            .expect_err("wrong password")
            .code()
    }

    #[test]
    fn five_failures_start_and_expire_a_cooldown() {
        let mut auth = backoff_auth(1_000);
        for _ in 0..super::FAILURE_THRESHOLD {
            assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        }
        assert_eq!(
            auth.verify("alice", "password123")
                .expect_err("cooldown blocks even a valid password")
                .code(),
            codes::AUTH_RATE_LIMITED
        );
        auth.set_now_secs(1_029);
        assert_eq!(
            auth.verify("alice", "password123")
                .expect_err("still cooling down")
                .code(),
            codes::AUTH_RATE_LIMITED
        );
        auth.set_now_secs(1_030);
        auth.verify("alice", "password123")
            .expect("cooldown expired and a valid password clears it");
        assert_eq!(
            auth.counters(),
            super::AuthCounters {
                auth_ok: 1,
                auth_fail: 5,
                resume_rotated: 0,
                resume_reuse_detected: 0,
                banned_attempt: 0,
                rate_limited: 2,
            }
        );
    }

    #[test]
    fn further_failures_escalate_the_cooldown() {
        let mut auth = backoff_auth(1_000);
        for _ in 0..super::FAILURE_THRESHOLD {
            assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        }
        // The first cooldown is 30 s. The next failure starts a 60 s one.
        auth.set_now_secs(1_030);
        assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        auth.set_now_secs(1_089);
        assert_eq!(
            auth.verify("alice", "password123")
                .expect_err("escalated cooldown still active")
                .code(),
            codes::AUTH_RATE_LIMITED
        );
        auth.set_now_secs(1_090);
        auth.verify("alice", "password123")
            .expect("second cooldown expired");
    }

    #[test]
    fn a_success_clears_the_failure_burst() {
        let mut auth = backoff_auth(1_000);
        for _ in 0..(super::FAILURE_THRESHOLD - 1) {
            assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        }
        auth.verify("alice", "password123")
            .expect("valid password before threshold");
        for _ in 0..(super::FAILURE_THRESHOLD - 1) {
            assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        }
        auth.verify("alice", "password123")
            .expect("the success reset the burst, so this is not blocked");
    }

    #[test]
    fn known_and_unknown_names_share_the_rate_limit_code() {
        let mut auth = backoff_auth(1_000);
        for _ in 0..super::FAILURE_THRESHOLD {
            assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        }
        assert_eq!(
            auth.verify("alice", "password123")
                .expect_err("known account is cooling down")
                .code(),
            codes::AUTH_RATE_LIMITED
        );
        for _ in 0..super::FAILURE_THRESHOLD {
            assert_eq!(
                auth.verify("nobody", "wrong password")
                    .expect_err("unknown name fails uniformly")
                    .code(),
                codes::AUTH_INVALID
            );
        }
        assert_eq!(
            auth.verify("nobody", "wrong password")
                .expect_err("unknown name shares the cooldown code")
                .code(),
            codes::AUTH_RATE_LIMITED
        );
    }

    #[test]
    fn an_unrelated_prune_does_not_reset_the_ladder() {
        let mut auth = backoff_auth(1_000);
        for _ in 0..super::FAILURE_THRESHOLD {
            assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        }
        let key = super::FailureKey::Account(auth.account_id_for("alice").expect("account id"));
        auth.set_now_secs(1_061);
        auth.prune_failures(1_061);
        assert!(
            auth.failures.contains_key(&key),
            "the block expired, but the escalation record is retained"
        );
        auth.set_now_secs(1_062);
        assert_eq!(wrong_password(&mut auth), codes::AUTH_INVALID);
        let state = auth.failures.get(&key).expect("failure state");
        assert_eq!(
            state.blocked_until, 1_122,
            "the sixth failure arms a 60 s cooldown, not a fresh 30 s one"
        );
    }

    #[test]
    fn token_counters_track_rotation_and_reuse() {
        let mut auth = backoff_auth(1_000);
        let account_id = auth.account_id_for("alice").expect("account id");
        let issued = auth.issue(account_id).expect("issue token");
        let token = issued.token;
        auth.rotate(&token).expect("first rotation");
        let error = auth.rotate(&token).expect_err("stale generation");
        assert_eq!(error.code(), codes::RESUME_REVOKED);
        let counters = auth.counters();
        assert_eq!(counters.resume_rotated, 1);
        assert_eq!(counters.resume_reuse_detected, 1);
    }
}
