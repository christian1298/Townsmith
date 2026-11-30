//! Server-issued session tokens (D-041, `docs/83` §4.3–4.4).
//!
//! [`SessionTokens`] is a pure token authority: no sockets, no TLS, no wall
//! clock. Every operation takes `now_secs` from the caller, so tests and
//! replays are exact.
//!
//! # Token shape
//!
//! - 32 bytes from the OS CSPRNG, encoded base64url without padding (43
//!   characters), shown to the client once.
//! - Stored server-side only as `BLAKE3(token)`. [`SessionToken`] redacts its
//!   `Debug`, and no error message contains a token or a hash.
//! - Claims: `account_id`, `server_id`, `issued_at`, `expires_at`,
//!   `generation`, `session_family`, `bound_channel`. Never a `PlayerId`,
//!   role, or permission bit.
//! - 24 h absolute expiry ([`TOKEN_TTL_SECS`]) from issue. Rotation keeps the
//!   original `expires_at`; there is no sliding renewal.
//!
//! # Rotation and revocation
//!
//! - [`SessionTokens::issue`] starts a new family at generation 1.
//! - [`SessionTokens::rotate`] validates the presented token, then issues a
//!   fresh token in the same family at generation + 1 and makes the previous
//!   generation stale.
//! - Presenting a stale generation is reuse: the whole family is revoked, the
//!   call fails with [`codes::RESUME_REVOKED`], and every token in that family
//!   (including the current one) stops working. There is no silent replay
//!   grace window.
//! - Logout/kick, ban, and expiry are the other revocation paths.
//! - A rejected call does not mutate the authority, with the single documented
//!   exception of reuse detection, whose mutation *is* the security response.
//!   In particular, an expired or malformed token cannot rotate.
//!
//! # Identity
//!
//! The token is the only input that resolves an account.
//! [`SessionTokens::authenticate`] and [`SessionTokens::rotate`] have no
//! account, generation, expiry, or family parameter, so a client cannot supply
//! an identity. The returned [`TokenClaims`] are server-side facts.

use std::collections::BTreeMap;
use std::fmt;

use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine as _;
use rand::rngs::OsRng;
use rand::TryRngCore;

use crate::auth::accounts::AccountId;
use crate::auth::{codes, AuthError};

/// Entropy in a session token, in bytes.
pub const TOKEN_BYTES: usize = 32;

/// Absolute token lifetime: 24 hours, in seconds (Q-126 recommendation).
pub const TOKEN_TTL_SECS: u64 = 24 * 60 * 60;

/// Maximum characters in a `server_id` instance identifier.
pub const MAX_SERVER_ID_CHARS: usize = 128;

/// Bytes in a channel-binding value (TLS exporter plus client nonce digest).
pub const BOUND_CHANNEL_LEN: usize = 32;

/// An opaque session token. The plaintext exists only in the issuing process
/// and in the client that received it.
///
/// `Debug` is redacted. There is no `Display` and no serde implementation:
/// tokens are not persisted and must never be logged.
#[derive(Clone, PartialEq, Eq)]
pub struct SessionToken {
    bytes: [u8; TOKEN_BYTES],
}

impl SessionToken {
    /// Mint a token from the OS CSPRNG.
    pub fn generate() -> Result<Self, AuthError> {
        let mut bytes = [0_u8; TOKEN_BYTES];
        fill_random(&mut bytes)?;
        Ok(Self { bytes })
    }

    /// Build a token from fixed bytes.
    ///
    /// For deterministic tests and fixtures only. A server always mints with
    /// [`SessionToken::generate`].
    #[must_use]
    pub fn from_bytes(bytes: [u8; TOKEN_BYTES]) -> Self {
        Self { bytes }
    }

    /// Parse a base64url token presented by a client.
    ///
    /// Rejects anything that is not exactly [`TOKEN_BYTES`] bytes, and rejects
    /// a non-canonical encoding so one token has exactly one wire form.
    pub fn parse(text: &str) -> Result<Self, AuthError> {
        let decoded = URL_SAFE_NO_PAD.decode(text).map_err(|_| {
            AuthError::invalid("session token is not valid base64url")
        })?;
        let bytes: [u8; TOKEN_BYTES] = decoded.try_into().map_err(|_| {
            AuthError::invalid(format!(
                "session token must be {TOKEN_BYTES} bytes"
            ))
        })?;
        let token = Self { bytes };
        if token.to_wire() != text {
            return Err(AuthError::invalid("session token is not canonical base64url"));
        }
        Ok(token)
    }

    /// The base64url wire form, as handed to the client once.
    #[must_use]
    pub fn to_wire(&self) -> String {
        URL_SAFE_NO_PAD.encode(self.bytes)
    }

    /// `BLAKE3` of the token. This is the only form stored at rest.
    #[must_use]
    pub fn hash(&self) -> TokenHash {
        let hash = blake3::hash(&self.bytes);
        TokenHash(*hash.as_bytes())
    }
}

impl fmt::Debug for SessionToken {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("SessionToken([redacted])")
    }
}

/// The BLAKE3 digest of a [`SessionToken`], used as the store key.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct TokenHash([u8; 32]);

impl TokenHash {
    /// Digest of `token`.
    #[must_use]
    pub fn of(token: &SessionToken) -> Self {
        token.hash()
    }

    /// Raw digest bytes.
    #[must_use]
    pub const fn as_bytes(&self) -> &[u8; 32] {
        &self.0
    }

    /// Lowercase hex, for audit correlation. Never reversible to the token.
    #[must_use]
    pub fn to_hex(&self) -> String {
        let mut hex = String::with_capacity(64);
        for byte in self.0 {
            hex.push(char::from_digit(u32::from(byte >> 4), 16).unwrap_or('0'));
            hex.push(char::from_digit(u32::from(byte & 0x0f), 16).unwrap_or('0'));
        }
        hex
    }
}

impl fmt::Debug for TokenHash {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "TokenHash(b3:{})", self.to_hex())
    }
}

/// A stable, non-secret server instance identifier.
///
/// Persisted with the server configuration/save. A token minted by one
/// instance fails [`codes::SERVER_IDENTITY_MISMATCH`] on another.
#[derive(Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ServerId(String);

impl ServerId {
    /// Validate a server id: 1–128 characters, no control characters.
    pub fn parse(value: &str) -> Result<Self, AuthError> {
        let trimmed = value.trim();
        if trimmed.is_empty() {
            return Err(AuthError::invalid("server id must not be empty"));
        }
        if trimmed.chars().count() > MAX_SERVER_ID_CHARS {
            return Err(AuthError::invalid(format!(
                "server id is longer than {MAX_SERVER_ID_CHARS} characters"
            )));
        }
        if trimmed.chars().any(char::is_control) {
            return Err(AuthError::invalid("server id contains a control character"));
        }
        Ok(Self(trimmed.to_owned()))
    }

    /// The identifier text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Display for ServerId {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl fmt::Debug for ServerId {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "ServerId({:?})", self.0)
    }
}

/// One rotation lineage. Revoking a family kills every token in it.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct SessionFamily(u64);

impl SessionFamily {
    /// The opaque family value, for logs and tests.
    #[must_use]
    pub const fn get(self) -> u64 {
        self.0
    }
}

impl fmt::Debug for SessionFamily {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "SessionFamily({:016x})", self.0)
    }
}

/// Server-side claims attached to a token hash.
#[derive(Clone, PartialEq, Eq)]
pub struct TokenClaims {
    /// Account that authenticated to obtain this token.
    pub account_id: AccountId,
    /// Instance that minted it.
    pub server_id: ServerId,
    /// Issue time, server clock, seconds since the Unix epoch.
    pub issued_at: u64,
    /// Absolute expiry, server clock. Rotation never changes it.
    pub expires_at: u64,
    /// Rotation generation; starts at 1 and increments on every resume.
    pub generation: u64,
    /// Rotation lineage.
    pub session_family: SessionFamily,
    /// Optional channel binding (TLS exporter plus client nonce digest).
    /// `Some` means the token only authenticates with the same value.
    pub bound_channel: Option<[u8; BOUND_CHANNEL_LEN]>,
}

impl fmt::Debug for TokenClaims {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        // Deliberately does not print channel-binding material.
        formatter
            .debug_struct("TokenClaims")
            .field("account_id", &self.account_id)
            .field("server_id", &self.server_id)
            .field("issued_at", &self.issued_at)
            .field("expires_at", &self.expires_at)
            .field("generation", &self.generation)
            .field("session_family", &self.session_family)
            .field(
                "bound_channel",
                &self.bound_channel.as_ref().map(|_| "[bound]"),
            )
            .finish()
    }
}

/// A freshly minted token and its claims. The token is shown once.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IssuedToken {
    /// Plaintext token handed to the client.
    pub token: SessionToken,
    /// Server-side claims; the plaintext is never stored.
    pub claims: TokenClaims,
}

#[derive(Debug, Clone)]
struct FamilyState {
    account_id: AccountId,
    current_generation: u64,
    revoked: bool,
    expires_at: u64,
}

/// The session-token authority: issue, authenticate, rotate, revoke.
///
/// Holds only token hashes and claims. There is no persistence in v1: a
/// restart drops every token and requires re-authentication (documented
/// current behavior, not a regression).
#[derive(Debug, Clone)]
pub struct SessionTokens {
    server_id: ServerId,
    ttl_secs: u64,
    families: BTreeMap<SessionFamily, FamilyState>,
    claims: BTreeMap<TokenHash, TokenClaims>,
}

impl SessionTokens {
    /// Build an authority for `server_id` with the 24 h lifetime.
    #[must_use]
    pub fn new(server_id: ServerId) -> Self {
        Self {
            server_id,
            ttl_secs: TOKEN_TTL_SECS,
            families: BTreeMap::new(),
            claims: BTreeMap::new(),
        }
    }

    /// Build an authority with an explicit lifetime.
    ///
    /// A zero or overflowing lifetime is [`codes::TOKEN_TTL_INVALID`]. Tests
    /// use this to exercise expiry without long waits.
    pub fn with_ttl(server_id: ServerId, ttl_secs: u64) -> Result<Self, AuthError> {
        if ttl_secs == 0 {
            return Err(AuthError::new(
                codes::TOKEN_TTL_INVALID,
                "session token lifetime must be positive",
            ));
        }
        let mut authority = Self::new(server_id);
        authority.ttl_secs = ttl_secs;
        Ok(authority)
    }

    /// The instance identifier.
    #[must_use]
    pub fn server_id(&self) -> &ServerId {
        &self.server_id
    }

    /// Absolute lifetime applied to new tokens, in seconds.
    #[must_use]
    pub const fn ttl_secs(&self) -> u64 {
        self.ttl_secs
    }

    /// Mint the first token of a new family.
    ///
    /// The caller supplies the account resolved by the account provider, the
    /// optional channel binding, and the server clock.
    pub fn issue(
        &mut self,
        account_id: AccountId,
        bound_channel: Option<[u8; BOUND_CHANNEL_LEN]>,
        now_secs: u64,
    ) -> Result<IssuedToken, AuthError> {
        let expires_at = now_secs
            .checked_add(self.ttl_secs)
            .ok_or_else(|| {
                AuthError::new(
                    codes::TOKEN_TTL_INVALID,
                    "session token expiry overflows the clock",
                )
            })?;
        let family = self.new_family()?;
        let token = self.mint()?;
        let claims = TokenClaims {
            account_id: account_id.clone(),
            server_id: self.server_id.clone(),
            issued_at: now_secs,
            expires_at,
            generation: 1,
            session_family: family,
            bound_channel,
        };
        self.families.insert(
            family,
            FamilyState {
                account_id,
                current_generation: 1,
                revoked: false,
                expires_at,
            },
        );
        self.claims.insert(token.hash(), claims.clone());
        Ok(IssuedToken { token, claims })
    }

    /// Validate a presented token and return its claims.
    ///
    /// Takes `&mut self` because detecting a stale generation is a reuse
    /// event that revokes the family. On success the claims are a clone of
    /// server-side state; nothing in the return value is client-controlled.
    pub fn authenticate(
        &mut self,
        token: &SessionToken,
        bound_channel: Option<[u8; BOUND_CHANNEL_LEN]>,
        now_secs: u64,
    ) -> Result<TokenClaims, AuthError> {
        self.resolve(token, bound_channel, now_secs)
            .map(|(_hash, claims)| claims)
    }

    /// Rotate a presented token: validate it, then issue the next generation.
    ///
    /// The new token inherits the family and the original absolute expiry; it
    /// does not extend the session. A stale generation revokes the family and
    /// fails with [`codes::RESUME_REVOKED`]. Any other rejection leaves the
    /// authority untouched.
    pub fn rotate(
        &mut self,
        token: &SessionToken,
        bound_channel: Option<[u8; BOUND_CHANNEL_LEN]>,
        now_secs: u64,
    ) -> Result<IssuedToken, AuthError> {
        let (_presented, previous) = self.resolve(token, bound_channel, now_secs)?;
        let generation = previous.generation + 1;
        let next = self.mint()?;
        let claims = TokenClaims {
            account_id: previous.account_id.clone(),
            server_id: self.server_id.clone(),
            issued_at: now_secs,
            // Absolute expiry: rotation never extends the session.
            expires_at: previous.expires_at,
            generation,
            session_family: previous.session_family,
            bound_channel: previous.bound_channel,
        };
        if let Some(state) = self.families.get_mut(&previous.session_family) {
            state.current_generation = generation;
        }
        self.claims.insert(next.hash(), claims.clone());
        Ok(IssuedToken {
            token: next,
            claims,
        })
    }

    /// Revoke a family. Returns the number of stored tokens it invalidated.
    pub fn revoke_family(&mut self, family: SessionFamily) -> usize {
        let live = self
            .claims
            .values()
            .filter(|claims| claims.session_family == family)
            .count();
        if let Some(state) = self.families.get_mut(&family) {
            state.revoked = true;
        }
        live
    }

    /// Logout/kick: revoke the family a token belongs to.
    pub fn revoke_token(&mut self, token: &SessionToken) -> usize {
        match self.claims.get(&token.hash()) {
            Some(claims) => self.revoke_family(claims.session_family),
            None => 0,
        }
    }

    /// Ban/logout-everywhere: revoke every live family for an account.
    pub fn revoke_account(&mut self, account_id: &AccountId) -> usize {
        let families: Vec<SessionFamily> = self
            .families
            .iter()
            .filter(|(_, state)| !state.revoked && &state.account_id == account_id)
            .map(|(family, _)| *family)
            .collect();
        families
            .into_iter()
            .map(|family| self.revoke_family(family))
            .sum()
    }

    /// Live tokens for `account_id` at `now_secs`.
    ///
    /// A token is live when its family is not revoked, it is the current
    /// generation, and its absolute expiry is still in the future.
    #[must_use]
    pub fn active_for_account(&self, account_id: &AccountId, now_secs: u64) -> usize {
        self.claims
            .values()
            .filter(|claims| {
                &claims.account_id == account_id
                    && claims.expires_at > now_secs
                    && self.families.get(&claims.session_family).is_some_and(|state| {
                        !state.revoked && state.current_generation == claims.generation
                    })
            })
            .count()
    }

    /// Stored token records, including superseded generations retained for
    /// reuse detection.
    #[must_use]
    pub fn len(&self) -> usize {
        self.claims.len()
    }

    /// True when no token record is stored.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.claims.is_empty()
    }

    /// Drop records whose absolute expiry has passed. Returns the number of
    /// token records removed.
    ///
    /// Expired records are dead anyway; sweeping keeps the in-memory table
    /// bounded on a long-lived server.
    pub fn sweep_expired(&mut self, now_secs: u64) -> usize {
        let before = self.claims.len();
        self.claims
            .retain(|_, claims| claims.expires_at > now_secs);
        self.families
            .retain(|_, state| state.expires_at > now_secs);
        before - self.claims.len()
    }

    /// Shared validation for authenticate and rotate.
    fn resolve(
        &mut self,
        token: &SessionToken,
        bound_channel: Option<[u8; BOUND_CHANNEL_LEN]>,
        now_secs: u64,
    ) -> Result<(TokenHash, TokenClaims), AuthError> {
        let hash = token.hash();
        let Some(claims) = self.claims.get(&hash).cloned() else {
            return Err(AuthError::invalid("session token is unknown"));
        };
        if claims.server_id != self.server_id {
            return Err(AuthError::identity_mismatch());
        }
        let Some((revoked, current_generation)) = self
            .families
            .get(&claims.session_family)
            .map(|state| (state.revoked, state.current_generation))
        else {
            return Err(AuthError::invalid("session token has no live family"));
        };
        if revoked {
            return Err(AuthError::revoked("session family was revoked"));
        }
        if claims.generation < current_generation {
            // Reuse of a superseded generation: kill the whole family.
            self.revoke_family(claims.session_family);
            return Err(AuthError::revoked(
                "superseded session token; family revoked",
            ));
        }
        if claims.generation > current_generation {
            return Err(AuthError::invalid("session token generation is not known"));
        }
        if now_secs >= claims.expires_at {
            return Err(AuthError::expired());
        }
        if let Some(bound) = claims.bound_channel {
            if bound_channel != Some(bound) {
                return Err(AuthError::invalid(
                    "session token is not bound to this channel",
                ));
            }
        }
        Ok((hash, claims))
    }

    /// Mint a token whose hash is not already stored.
    fn mint(&self) -> Result<SessionToken, AuthError> {
        for _ in 0..4 {
            let token = SessionToken::generate()?;
            if !self.claims.contains_key(&token.hash()) {
                return Ok(token);
            }
        }
        Err(AuthError::new(
            codes::RNG_UNAVAILABLE,
            "could not mint a unique session token",
        ))
    }

    /// A fresh, non-zero, unused family value from the CSPRNG.
    fn new_family(&self) -> Result<SessionFamily, AuthError> {
        for _ in 0..4 {
            let mut bytes = [0_u8; 8];
            fill_random(&mut bytes)?;
            let value = u64::from_be_bytes(bytes);
            let family = SessionFamily(value);
            if value != 0 && !self.families.contains_key(&family) {
                return Ok(family);
            }
        }
        Err(AuthError::new(
            codes::RNG_UNAVAILABLE,
            "could not allocate a session family",
        ))
    }
}

/// Fill `bytes` from the OS CSPRNG.
fn fill_random(bytes: &mut [u8]) -> Result<(), AuthError> {
    OsRng.try_fill_bytes(bytes).map_err(|error| {
        AuthError::new(
            codes::RNG_UNAVAILABLE,
            format!("OS random source unavailable: {error}"),
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const T0: u64 = 1_796_000_000;

    fn account(id: &str) -> AccountId {
        AccountId::parse(id).expect("account id")
    }

    fn authority() -> SessionTokens {
        SessionTokens::new(ServerId::parse("server-one").expect("server id"))
    }

    fn channel(byte: u8) -> [u8; BOUND_CHANNEL_LEN] {
        [byte; BOUND_CHANNEL_LEN]
    }

    #[test]
    fn tokens_are_32_csprng_bytes_with_one_wire_form() {
        let token = SessionToken::generate().expect("token");
        let wire = token.to_wire();
        assert_eq!(wire.len(), 43, "32 bytes base64url without padding");
        assert!(wire
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_')));
        assert_eq!(SessionToken::parse(&wire).expect("round trip"), token);
        assert_ne!(token, SessionToken::generate().expect("token"));

        let fixed = SessionToken::from_bytes([9_u8; TOKEN_BYTES]);
        assert_eq!(SessionToken::parse(&fixed.to_wire()).expect("fixed"), fixed);
        assert_eq!(TokenHash::of(&fixed).as_bytes(), fixed.hash().as_bytes());
        assert_eq!(TokenHash::of(&fixed).to_hex().len(), 64);

        for bad in ["", "not base64!", &"a".repeat(42), &format!("{wire}=")] {
            let error = SessionToken::parse(bad).expect_err("malformed token");
            assert_eq!(error.code(), codes::AUTH_INVALID, "input {bad:?}");
        }
    }

    #[test]
    fn token_and_hash_debug_do_not_leak_the_secret() {
        let token = SessionToken::from_bytes([3_u8; TOKEN_BYTES]);
        let wire = token.to_wire();
        let debug = format!("{token:?}");
        assert_eq!(debug, "SessionToken([redacted])");
        assert!(!debug.contains(&wire));

        let hash = token.hash();
        let hash_debug = format!("{hash:?}");
        assert!(hash_debug.starts_with("TokenHash(b3:"));
        assert!(!hash_debug.contains(&wire));

        let issued = authority()
            .issue(account("local:aaaa1111"), None, T0)
            .expect("issue");
        let issued_debug = format!("{issued:?}");
        assert!(!issued_debug.contains(&issued.token.to_wire()));
    }

    #[test]
    fn issue_sets_claims_and_absolute_expiry() {
        let mut store = authority();
        let issued = store
            .issue(account("local:aaaa1111"), None, T0)
            .expect("issue");

        assert_eq!(issued.claims.account_id, account("local:aaaa1111"));
        assert_eq!(issued.claims.server_id.as_str(), "server-one");
        assert_eq!(issued.claims.issued_at, T0);
        assert_eq!(issued.claims.expires_at, T0 + TOKEN_TTL_SECS);
        assert_eq!(issued.claims.generation, 1);
        assert_eq!(issued.claims.bound_channel, None);
        assert_eq!(store.len(), 1);

        let claims = store
            .authenticate(&issued.token, None, T0 + 60)
            .expect("authenticate");
        assert_eq!(claims, issued.claims);

        assert_eq!(
            SessionTokens::with_ttl(ServerId::parse("s").expect("id"), 0)
                .expect_err("zero ttl")
                .code(),
            codes::TOKEN_TTL_INVALID
        );
        assert_eq!(
            SessionTokens::new(ServerId::parse("short").expect("id")).ttl_secs(),
            TOKEN_TTL_SECS
        );
    }

    #[test]
    fn unknown_and_expired_tokens_are_rejected_without_mutation() {
        let mut store = authority();
        let issued = store
            .issue(account("local:aaaa1111"), None, T0)
            .expect("issue");

        let stranger = SessionToken::from_bytes([42_u8; TOKEN_BYTES]);
        let error = store
            .authenticate(&stranger, None, T0)
            .expect_err("unknown token");
        assert_eq!(error.code(), codes::AUTH_INVALID);

        // Boundary: `expires_at - 1` is still valid, `expires_at` is not.
        store
            .authenticate(&issued.token, None, issued.claims.expires_at - 1)
            .expect("inside expiry");
        let error = store
            .authenticate(&issued.token, None, issued.claims.expires_at)
            .expect_err("expired");
        assert_eq!(error.code(), codes::AUTH_EXPIRED);
        assert_eq!(store.len(), 1, "expiry check does not delete the record");
        assert_eq!(
            store.active_for_account(&issued.claims.account_id, issued.claims.expires_at),
            0
        );

        // An expired token cannot rotate, and the failed rotation leaves the
        // original record intact (visible by time-travelling back inside).
        let error = store
            .rotate(&issued.token, None, issued.claims.expires_at + 10)
            .expect_err("expired rotation");
        assert_eq!(error.code(), codes::AUTH_EXPIRED);
        assert_eq!(store.len(), 1);
        store
            .authenticate(&issued.token, None, T0 + 1)
            .expect("still usable after a rejected rotation");
    }

    #[test]
    fn rotation_issues_a_new_generation_without_extending_expiry() {
        let mut store = authority();
        let first = store
            .issue(account("local:aaaa1111"), None, T0)
            .expect("issue");
        let rotated = store
            .rotate(&first.token, None, T0 + 3_600)
            .expect("rotate");

        assert_ne!(rotated.token, first.token);
        assert_eq!(rotated.claims.session_family, first.claims.session_family);
        assert_eq!(rotated.claims.generation, first.claims.generation + 1);
        assert_eq!(rotated.claims.issued_at, T0 + 3_600);
        assert_eq!(
            rotated.claims.expires_at, first.claims.expires_at,
            "rotation must not extend the absolute expiry"
        );
        assert_eq!(
            store.active_for_account(&first.claims.account_id, T0 + 3_601),
            1
        );
    }

    #[test]
    fn replayed_old_generation_revokes_the_family() {
        let mut store = authority();
        let first = store
            .issue(account("local:aaaa1111"), None, T0)
            .expect("issue");
        let rotated = store.rotate(&first.token, None, T0 + 10).expect("rotate");

        // Replay the captured, now-superseded token.
        let error = store
            .authenticate(&first.token, None, T0 + 20)
            .expect_err("reuse");
        assert_eq!(error.code(), codes::RESUME_REVOKED);

        // Reuse kills the whole family: the current token is dead too.
        let error = store
            .authenticate(&rotated.token, None, T0 + 21)
            .expect_err("family revoked");
        assert_eq!(error.code(), codes::RESUME_REVOKED);
        assert_eq!(
            store.active_for_account(&first.claims.account_id, T0 + 21),
            0
        );

        // And a second presentation of the stale token still reports revoked,
        // not an unknown token.
        let error = store
            .rotate(&first.token, None, T0 + 22)
            .expect_err("revoked");
        assert_eq!(error.code(), codes::RESUME_REVOKED);
    }

    #[test]
    fn logout_revokes_the_family_and_ban_revokes_every_family() {
        let mut store = authority();
        let owner = account("local:aaaa1111");
        let other = account("local:bbbb2222");
        let first = store.issue(owner.clone(), None, T0).expect("issue");
        let second = store.issue(owner.clone(), None, T0).expect("issue");
        let unrelated = store.issue(other.clone(), None, T0).expect("issue");
        assert_eq!(store.active_for_account(&owner, T0), 2);

        assert_eq!(store.revoke_token(&first.token), 1);
        assert_eq!(
            store
                .authenticate(&first.token, None, T0 + 1)
                .expect_err("logout")
                .code(),
            codes::RESUME_REVOKED
        );
        assert_eq!(store.active_for_account(&owner, T0), 1);
        assert_eq!(
            store
                .authenticate(&second.token, None, T0 + 1)
                .expect("second family")
                .account_id,
            owner
        );

        assert_eq!(store.revoke_account(&owner), 1);
        assert_eq!(
            store
                .authenticate(&second.token, None, T0 + 1)
                .expect_err("banned")
                .code(),
            codes::RESUME_REVOKED
        );
        assert_eq!(store.active_for_account(&owner, T0), 0);
        store
            .authenticate(&unrelated.token, None, T0 + 1)
            .expect("unrelated account is untouched");
        assert_eq!(store.revoke_token(&SessionToken::from_bytes([1; 32])), 0);
    }

    #[test]
    fn channel_binding_is_required_when_the_token_was_bound() {
        let mut store = authority();
        let issued = store
            .issue(account("local:aaaa1111"), Some(channel(7)), T0)
            .expect("issue");

        for presented in [None, Some(channel(8))] {
            let error = store
                .authenticate(&issued.token, presented, T0 + 1)
                .expect_err("wrong channel");
            assert_eq!(error.code(), codes::AUTH_INVALID);
        }
        store
            .authenticate(&issued.token, Some(channel(7)), T0 + 1)
            .expect("bound channel");

        let error = store
            .rotate(&issued.token, None, T0 + 2)
            .expect_err("rotation needs the binding");
        assert_eq!(error.code(), codes::AUTH_INVALID);
        assert_eq!(store.len(), 1, "rejected rotation inserts nothing");

        let rotated = store
            .rotate(&issued.token, Some(channel(7)), T0 + 3)
            .expect("rotate");
        assert_eq!(rotated.claims.bound_channel, Some(channel(7)));
        store
            .authenticate(&rotated.token, Some(channel(7)), T0 + 4)
            .expect("rotation keeps the binding");
    }

    #[test]
    fn tokens_are_bound_to_one_server_instance() {
        let mut minted = authority();
        let issued = minted
            .issue(account("local:aaaa1111"), None, T0)
            .expect("issue");

        // A different instance does not know the token at all.
        let mut other = SessionTokens::new(ServerId::parse("server-two").expect("id"));
        assert_eq!(
            other
                .authenticate(&issued.token, None, T0 + 1)
                .expect_err("other server")
                .code(),
            codes::AUTH_INVALID
        );

        // Simulate a save/config move that carried a stale claim across: the
        // hash resolves but the instance id does not match.
        let mut moved = authority();
        moved
            .claims
            .insert(issued.token.hash(), issued.claims.clone());
        moved.server_id = ServerId::parse("server-two").expect("id");
        assert_eq!(
            moved
                .authenticate(&issued.token, None, T0 + 1)
                .expect_err("identity mismatch")
                .code(),
            codes::SERVER_IDENTITY_MISMATCH
        );
    }

    #[test]
    fn identity_always_comes_from_the_token_never_from_the_caller() {
        let mut store = authority();
        let ada = account("local:aaaa1111");
        let grace = account("local:bbbb2222");
        let ada_token = store.issue(ada.clone(), None, T0).expect("issue");
        let grace_token = store.issue(grace.clone(), None, T0).expect("issue");

        // The API takes no account parameter. Two tokens, two accounts, no
        // way to ask for a third.
        assert_eq!(
            store
                .authenticate(&ada_token.token, None, T0 + 1)
                .expect("ada")
                .account_id,
            ada
        );
        assert_eq!(
            store
                .authenticate(&grace_token.token, None, T0 + 1)
                .expect("grace")
                .account_id,
            grace
        );
        let fabricated = SessionToken::from_bytes([0xAB; TOKEN_BYTES]);
        assert_eq!(
            store
                .authenticate(&fabricated, None, T0 + 1)
                .expect_err("fabricated token")
                .code(),
            codes::AUTH_INVALID
        );
        assert_eq!(
            store.active_for_account(&ada, T0 + 1),
            1,
            "a fabricated token must not create state"
        );
    }

    #[test]
    fn sweeping_drops_expired_records_only() {
        let mut store = SessionTokens::with_ttl(
            ServerId::parse("server-one").expect("id"),
            100,
        )
        .expect("ttl");
        let first = store
            .issue(account("local:aaaa1111"), None, T0)
            .expect("issue");
        let _second = store
            .issue(account("local:bbbb2222"), None, T0 + 50)
            .expect("issue");
        assert_eq!(store.len(), 2);

        assert_eq!(store.sweep_expired(T0 + 100), 1);
        assert_eq!(store.len(), 1);
        assert!(store
            .authenticate(&first.token, None, T0 + 100)
            .is_err());
        assert_eq!(store.sweep_expired(T0 + 150), 1);
        assert!(store.is_empty());
    }

    #[test]
    fn server_ids_and_families_validate_and_render() {
        assert_eq!(
            ServerId::parse("  ").expect_err("empty").code(),
            codes::AUTH_INVALID
        );
        assert_eq!(
            ServerId::parse(&"s".repeat(MAX_SERVER_ID_CHARS + 1))
                .expect_err("long")
                .code(),
            codes::AUTH_INVALID
        );
        let id = ServerId::parse(" server-one ").expect("trimmed");
        assert_eq!(id.as_str(), "server-one");
        assert_eq!(id.to_string(), "server-one");
        let family = SessionFamily(0x1234);
        assert_eq!(family.get(), 0x1234);
        assert!(format!("{family:?}").starts_with("SessionFamily(0000000000001234"));
    }
}
