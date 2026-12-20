//! Operator-provisioned local account file (D-041, `docs/83` §4.2).
//!
//! One JSON file holds every local account:
//!
//! ```json
//! {
//!   "format_version": 1,
//!   "accounts": [
//!     {
//!       "account_id": "local:0f8c8f6d1c2b4a1e9d3c5b7a9e0f1234",
//!       "display_name": "Ada",
//!       "argon2id_hash": "$argon2id$v=19$m=19456,t=2,p=1$...$...",
//!       "created_at": 1796000000,
//!       "disabled": false,
//!       "role": "admin"
//!     }
//!   ]
//! }
//! ```
//!
//! # Rules
//!
//! - The file is read-only at runtime. An operator provisions and rotates
//!   accounts out of band; there is no network-facing account mutation here.
//! - On Unix the file must be `0600` (or stricter). A file that grants group
//!   or other access is rejected with [`codes::ACCOUNT_FILE_INSECURE`] rather
//!   than silently widened or read.
//! - `account_id` is namespaced: `local:<id>` now, `steam:<steamid64>` later.
//!   The namespace is part of the identity so a provider migration is explicit.
//! - `argon2id_hash` is a PHC string from [`hash_password`]; the salt is
//!   embedded in the PHC string and never stored separately. No plaintext or
//!   reversible material is kept.
//! - `display_name` is a label, not identity. It is unique per file
//!   (case-insensitively) so two accounts cannot present the same name, but
//!   [`AccountStore::account_for_display_name`] must never authenticate a peer.
//! - `role` is optional and server-granted: `viewer`, `mayor`, or `admin`, in
//!   that exact lowercase spelling. A record without it is [`AccountRole::Mayor`],
//!   so an existing account file keeps its full-player behaviour. A bad role is
//!   [`codes::ACCOUNT_ROLE_INVALID`] and fails the whole load. No client frame
//!   can supply or change a role.
//! - Authentication failures are uniform: an unknown account, a wrong
//!   password, and a disabled account all return [`codes::AUTH_INVALID`] after
//!   the same Argon2id work, so the caller cannot enumerate accounts.
//!
//! # Not implemented here
//!
//! Steam/OpenID providers, bans, account recovery, password reset, MFA, and
//! the `ServerSave` account-to-`PlayerId` link are later milestones.

use std::collections::BTreeMap;
use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use argon2::password_hash::{PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::{Algorithm, Argon2, Params, Version};
use rand::rngs::OsRng;
use rand::TryRngCore;
use serde::{Deserialize, Serialize};

use crate::auth::{codes, ensure_private_mode, AuthError};
use crate::protocol::MAX_PLAYER_NAME_CHARS;

/// Account file format version understood by this server.
pub const ACCOUNT_FILE_FORMAT_VERSION: u16 = 1;

/// Maximum account records accepted from one file.
pub const MAX_ACCOUNTS: usize = 1_024;

/// Maximum display-name length in Unicode scalar values.
///
/// Matches the protocol's player-name bound so a label cannot be longer than
/// the name a client may present in `hello`.
pub const MAX_DISPLAY_NAME_CHARS: usize = MAX_PLAYER_NAME_CHARS;

/// Maximum accepted password length in bytes.
///
/// Argon2id hashes the whole input, so an unbounded password is an
/// unauthenticated CPU amplifier. 1 KiB is far above any real passphrase.
pub const MAX_PASSWORD_LEN: usize = 1_024;

/// Length of the random salt embedded in a new PHC hash, in bytes.
pub const SALT_LEN: usize = 16;

/// The `local:` account namespace.
pub const LOCAL_NAMESPACE: &str = "local";

/// The `steam:` account namespace (reserved for a later provider).
pub const STEAM_NAMESPACE: &str = "steam";

/// The role an operator grants an account.
///
/// This is the **server-granted** role: it is read only from the operator
/// account file (`role`) and never from a client frame. It maps one-to-one
/// onto [`crate::world::ClientRole`] via `From`, so the executor keeps a single
/// permission scale.
///
/// The default is [`AccountRole::Mayor`], not viewer: an account file written
/// before roles existed must keep the full-player behaviour it had, and a
/// missing role is not an implicit downgrade.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Default)]
pub enum AccountRole {
    /// Read-only.
    Viewer,
    /// Viewer plus economy and placement commands.
    #[default]
    Mayor,
    /// Mayor plus admin-only commands, including time control.
    Admin,
}

impl AccountRole {
    /// Every role, weakest first.
    pub const ALL: [Self; 3] = [Self::Viewer, Self::Mayor, Self::Admin];

    /// The strict lowercase spelling used in the account file.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Viewer => "viewer",
            Self::Mayor => "mayor",
            Self::Admin => "admin",
        }
    }

    /// Parse the strict lowercase spelling.
    ///
    /// Unlike [`crate::world::ClientRole::parse`] this is deliberately
    /// case-sensitive and does not trim: an operator file that says `Admin`,
    /// ` admin`, or `owner` is a typo, and a silent accept would grant a role
    /// the operator did not write.
    pub fn parse(value: &str) -> Result<Self, AuthError> {
        match value {
            "viewer" => Ok(Self::Viewer),
            "mayor" => Ok(Self::Mayor),
            "admin" => Ok(Self::Admin),
            _ => Err(AuthError::new(
                codes::ACCOUNT_ROLE_INVALID,
                "role must be one of viewer, mayor, admin in lowercase",
            )),
        }
    }

    /// True for the default role (`mayor`).
    ///
    /// Used by serde to omit a default role, so an account file written by an
    /// older server and one rewritten now stay equivalent.
    #[must_use]
    pub fn is_default(&self) -> bool {
        *self == Self::default()
    }
}

impl std::fmt::Display for AccountRole {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(self.as_str())
    }
}

impl Serialize for AccountRole {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(self.as_str())
    }
}

impl<'de> Deserialize<'de> for AccountRole {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let raw = String::deserialize(deserializer)?;
        Self::parse(&raw).map_err(|error| {
            serde::de::Error::custom(format!("{}: {}", error.code(), error.message()))
        })
    }
}

/// How many accounts hold each [`AccountRole`].
///
/// Printed by the `SERVER_ACCOUNTS` marker in stable role order so an operator
/// can see a mis-set role without reading the file.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct RoleCounts {
    /// Accounts with [`AccountRole::Viewer`].
    pub viewer: usize,
    /// Accounts with [`AccountRole::Mayor`].
    pub mayor: usize,
    /// Accounts with [`AccountRole::Admin`].
    pub admin: usize,
}

impl RoleCounts {
    /// The count for one role.
    #[must_use]
    pub fn count(self, role: AccountRole) -> usize {
        match role {
            AccountRole::Viewer => self.viewer,
            AccountRole::Mayor => self.mayor,
            AccountRole::Admin => self.admin,
        }
    }

    /// Sum of all three roles.
    #[must_use]
    pub fn total(self) -> usize {
        self.viewer + self.mayor + self.admin
    }
}

/// The outcome of one `set_role_by_display_name` edit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RoleChange {
    /// Account identity that was resolved from the logical name.
    pub account_id: AccountId,
    /// Canonical stored display name.
    pub display_name: String,
    /// Role before the edit.
    pub previous: AccountRole,
    /// Role requested (and now stored when `changed` is true).
    pub role: AccountRole,
    /// False when the account already had `role`; the file is not rewritten.
    pub changed: bool,
}

/// Maximum characters in an account-id suffix after the namespace.
const MAX_ACCOUNT_SUFFIX_CHARS: usize = 64;

/// A namespaced, deployment-wide account identity (`local:<id>`).
///
/// Deserialization goes through [`AccountId::parse`], so a value obtained from
/// the account file (or from any future store) is always syntactically valid.
/// There is deliberately no `From<&str>`; construction is always fallible.
#[derive(Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct AccountId(String);

impl AccountId {
    /// Parse and validate a namespaced account id.
    ///
    /// Accepted shapes: `local:<1..=64 of [A-Za-z0-9._-]>` and
    /// `steam:<1..=64 ASCII digits>`. Anything else is
    /// [`codes::ACCOUNT_ID_INVALID`].
    pub fn parse(value: &str) -> Result<Self, AuthError> {
        let (namespace, suffix) = value.split_once(':').ok_or_else(|| {
            AuthError::new(
                codes::ACCOUNT_ID_INVALID,
                "account id must be namespaced, for example local:<id>",
            )
        })?;
        if namespace != LOCAL_NAMESPACE && namespace != STEAM_NAMESPACE {
            return Err(AuthError::new(
                codes::ACCOUNT_ID_INVALID,
                format!("unknown account namespace {namespace:?}"),
            ));
        }
        if suffix.is_empty() || suffix.chars().count() > MAX_ACCOUNT_SUFFIX_CHARS {
            return Err(AuthError::new(
                codes::ACCOUNT_ID_INVALID,
                "account id suffix is empty or too long",
            ));
        }
        let suffix_ok = if namespace == STEAM_NAMESPACE {
            suffix.bytes().all(|byte| byte.is_ascii_digit())
        } else {
            suffix
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'_' | b'-'))
        };
        if !suffix_ok {
            return Err(AuthError::new(
                codes::ACCOUNT_ID_INVALID,
                "account id suffix has characters outside the allowed set",
            ));
        }
        Ok(Self(value.to_owned()))
    }

    /// Build a fresh `local:` id from 16 CSPRNG bytes (32 lowercase hex chars).
    pub fn generate_local() -> Result<Self, AuthError> {
        let mut bytes = [0_u8; 16];
        fill_random(&mut bytes)?;
        let mut id = String::with_capacity(local_prefix_len() + 32);
        id.push_str(LOCAL_NAMESPACE);
        id.push(':');
        for byte in bytes {
            id.push(hex_digit(byte >> 4));
            id.push(hex_digit(byte & 0x0f));
        }
        Self::parse(&id)
    }

    /// The full id, including the namespace prefix.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// The namespace before `:` (`local` or `steam`).
    #[must_use]
    pub fn namespace(&self) -> &str {
        self.0
            .split_once(':')
            .map_or(self.0.as_str(), |(namespace, _)| namespace)
    }

    /// True for a `local:` account.
    #[must_use]
    pub fn is_local(&self) -> bool {
        self.namespace() == LOCAL_NAMESPACE
    }
}

impl std::fmt::Debug for AccountId {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        // Account ids are not secret and appear in audit entries.
        write!(formatter, "AccountId({:?})", self.0)
    }
}

impl std::fmt::Display for AccountId {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl Serialize for AccountId {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&self.0)
    }
}

impl<'de> Deserialize<'de> for AccountId {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let raw = String::deserialize(deserializer)?;
        Self::parse(&raw).map_err(serde::de::Error::custom)
    }
}

/// One account record as stored on disk.
///
/// Deserialization is not derived: [`AccountStore::parse`] first decodes
/// [`RawAccountFile`] (where `role` is an unvalidated optional JSON value) and
/// then converts through `TryFrom`, so a bad role keeps
/// [`codes::ACCOUNT_ROLE_INVALID`] instead of collapsing into a generic JSON
/// error.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct AccountRecord {
    /// Namespaced account identity (`local:<id>`).
    pub account_id: AccountId,
    /// Presentation label; unique per file, not an identity.
    pub display_name: String,
    /// Argon2id PHC string including the embedded salt.
    pub argon2id_hash: String,
    /// Provisioning time, seconds since the Unix epoch (server clock).
    pub created_at: u64,
    /// Disabled accounts keep their record and their `PlayerId` link later,
    /// but can never authenticate.
    #[serde(default)]
    pub disabled: bool,
    /// Server-granted role. Omitted from the file when it is the default
    /// (`mayor`), so a pre-role account file round-trips unchanged.
    #[serde(default, skip_serializing_if = "AccountRole::is_default")]
    pub role: AccountRole,
}

impl AccountRecord {
    /// Provision a new local account with an Argon2id hash and the default
    /// [`AccountRole::Mayor`].
    ///
    /// `now_secs` is injected so provisioning is deterministic in tests; the
    /// server passes its own clock.
    pub fn provision(display_name: &str, password: &str, now_secs: u64) -> Result<Self, AuthError> {
        Self::provision_with_role(display_name, password, AccountRole::default(), now_secs)
    }

    /// Provision a new local account with an explicit role.
    pub fn provision_with_role(
        display_name: &str,
        password: &str,
        role: AccountRole,
        now_secs: u64,
    ) -> Result<Self, AuthError> {
        validate_display_name(display_name)?;
        validate_password(password)?;
        Ok(Self {
            account_id: AccountId::generate_local()?,
            display_name: display_name.trim().to_owned(),
            argon2id_hash: hash_password(password)?,
            created_at: now_secs,
            disabled: false,
            role,
        })
    }
}

/// The account file document, ready to serialize.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct AccountFile {
    /// [`ACCOUNT_FILE_FORMAT_VERSION`] for this server.
    pub format_version: u16,
    /// Account records; order is irrelevant, ids and names must be unique.
    pub accounts: Vec<AccountRecord>,
}

/// Decoded account file before role validation.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawAccountFile {
    format_version: u16,
    accounts: Vec<RawAccountRecord>,
}

/// Decoded record before role validation.
///
/// `role` stays an optional raw JSON value here: a string is checked against
/// the strict lowercase set by `TryFrom`, and any other JSON type (number,
/// boolean, array, object) is [`codes::ACCOUNT_ROLE_INVALID`] rather than a
/// generic parse failure. `null` and an absent field both mean "use the
/// default".
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawAccountRecord {
    account_id: AccountId,
    display_name: String,
    argon2id_hash: String,
    created_at: u64,
    #[serde(default)]
    disabled: bool,
    #[serde(default)]
    role: Option<serde_json::Value>,
}

impl TryFrom<RawAccountRecord> for AccountRecord {
    type Error = AuthError;

    fn try_from(raw: RawAccountRecord) -> Result<Self, AuthError> {
        let role = match raw.role {
            None => AccountRole::default(),
            Some(serde_json::Value::String(name)) => AccountRole::parse(&name)?,
            Some(_) => {
                return Err(AuthError::new(
                    codes::ACCOUNT_ROLE_INVALID,
                    "role must be a JSON string",
                ))
            }
        };
        Ok(Self {
            account_id: raw.account_id,
            display_name: raw.display_name,
            argon2id_hash: raw.argon2id_hash,
            created_at: raw.created_at,
            disabled: raw.disabled,
            role,
        })
    }
}

impl TryFrom<RawAccountFile> for AccountFile {
    type Error = AuthError;

    fn try_from(raw: RawAccountFile) -> Result<Self, AuthError> {
        let accounts = raw
            .accounts
            .into_iter()
            .map(AccountRecord::try_from)
            .collect::<Result<Vec<_>, _>>()?;
        Ok(Self {
            format_version: raw.format_version,
            accounts,
        })
    }
}

/// An immutable, validated account store loaded from one file.
///
/// The store owns its records; there is no interior mutability and no runtime
/// mutation API beyond provisioning helpers on a value the caller owns. A
/// failed verification cannot change a record.
#[derive(Debug, Clone)]
pub struct AccountStore {
    path: Option<PathBuf>,
    records: BTreeMap<AccountId, AccountRecord>,
    names: BTreeMap<String, AccountId>,
}

impl AccountStore {
    /// Parse and validate an account file's text.
    ///
    /// Decoding happens in two steps: the raw JSON document (unknown fields
    /// rejected) then `TryFrom` for each record, so a malformed `role` reports
    /// [`codes::ACCOUNT_ROLE_INVALID`] while structural JSON errors stay
    /// [`codes::ACCOUNT_FILE_INVALID`].
    pub fn parse(text: &str) -> Result<Self, AuthError> {
        let raw: RawAccountFile = serde_json::from_str(text).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                format!("account file is not valid JSON: {error}"),
            )
        })?;
        let file = AccountFile::try_from(raw)?;
        Self::from_file(file).map(|mut store| {
            store.path = None;
            store
        })
    }

    /// Load and validate an account file.
    ///
    /// On Unix the file mode is checked before the contents are read: a file
    /// with any group/other permission bit is rejected with
    /// [`codes::ACCOUNT_FILE_INSECURE`]. A missing or unreadable file is
    /// [`codes::ACCOUNT_FILE_UNREADABLE`].
    pub fn load(path: &Path) -> Result<Self, AuthError> {
        let metadata = fs::metadata(path).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_UNREADABLE,
                format!("cannot stat account file: {error}"),
            )
        })?;
        ensure_private_mode(
            path,
            &metadata,
            codes::ACCOUNT_FILE_INSECURE,
            "account file",
        )?;
        let text = fs::read_to_string(path).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_UNREADABLE,
                format!("cannot read account file: {error}"),
            )
        })?;
        let mut store = Self::parse(&text)?;
        store.path = Some(path.to_path_buf());
        Ok(store)
    }

    /// Validate a decoded document and index it.
    fn from_file(file: AccountFile) -> Result<Self, AuthError> {
        if file.format_version != ACCOUNT_FILE_FORMAT_VERSION {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_VERSION,
                format!(
                    "unsupported account file format {}; expected {}",
                    file.format_version, ACCOUNT_FILE_FORMAT_VERSION
                ),
            ));
        }
        if file.accounts.len() > MAX_ACCOUNTS {
            return Err(AuthError::new(
                codes::ACCOUNT_LIMIT,
                format!("account file has more than {MAX_ACCOUNTS} records"),
            ));
        }
        let mut store = Self {
            path: None,
            records: BTreeMap::new(),
            names: BTreeMap::new(),
        };
        for record in file.accounts {
            store.insert(record)?;
        }
        Ok(store)
    }

    /// Insert a record, rejecting duplicates and invalid fields.
    ///
    /// Used by provisioning and by [`AccountStore::parse`]; both account ids
    /// and case-insensitive display names must be unique.
    pub fn insert(&mut self, record: AccountRecord) -> Result<(), AuthError> {
        validate_display_name(&record.display_name)?;
        validate_password_hash(&record.argon2id_hash)?;
        if record.created_at == 0 {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                "created_at must be a positive Unix timestamp",
            ));
        }
        if self.records.contains_key(&record.account_id) {
            return Err(AuthError::new(
                codes::ACCOUNT_DUPLICATE,
                format!("duplicate account id {}", record.account_id),
            ));
        }
        let name_key = normalize_name(&record.display_name);
        if let Some(existing) = self.names.get(&name_key) {
            return Err(AuthError::new(
                codes::ACCOUNT_DUPLICATE,
                format!(
                    "display name {:?} is already used by {existing}",
                    record.display_name
                ),
            ));
        }
        if self.records.len() >= MAX_ACCOUNTS {
            return Err(AuthError::new(
                codes::ACCOUNT_LIMIT,
                format!("account store is capped at {MAX_ACCOUNTS} records"),
            ));
        }
        self.names.insert(name_key, record.account_id.clone());
        self.records.insert(record.account_id.clone(), record);
        Ok(())
    }

    /// Verify a password for an already-resolved account id.
    ///
    /// This is the only authentication entry point. The account id must come
    /// from a server-side source — the token claims, or an operator CLI — never
    /// from a client frame. Unknown accounts, wrong passwords, and disabled
    /// accounts all return [`codes::AUTH_INVALID`] after equivalent Argon2id
    /// work, so success/failure timing does not reveal whether the account
    /// exists.
    pub fn verify(
        &self,
        account_id: &AccountId,
        password: &str,
    ) -> Result<&AccountRecord, AuthError> {
        let Some(record) = self.records.get(account_id) else {
            // Spend the same work as a real verification, then fail uniformly.
            let dummy = dummy_hash();
            let _ = verify_hash(dummy, password);
            return Err(AuthError::invalid("invalid account or password"));
        };
        // A disabled account must not become an oracle: verify first, then
        // reject with the same uniform code.
        let matched = verify_hash(&record.argon2id_hash, password)?;
        if !matched || record.disabled {
            return Err(AuthError::invalid("invalid account or password"));
        }
        Ok(record)
    }

    /// Look up an account by its label.
    ///
    /// Display names are labels: this is for provisioning output, duplicate
    /// checks, and Admin display, never for authentication.
    #[must_use]
    pub fn account_for_display_name(&self, display_name: &str) -> Option<&AccountRecord> {
        self.names
            .get(&normalize_name(display_name))
            .and_then(|id| self.records.get(id))
    }

    /// Resolve one account by its logical display name.
    ///
    /// The name is validated with [`validate_display_name`] and matched
    /// case-insensitively after trimming, the same key uniqueness uses. A
    /// missing name is [`codes::ACCOUNT_NOT_FOUND`]; a name matching more than
    /// one record is [`codes::ACCOUNT_AMBIGUOUS`] rather than an arbitrary
    /// winner.
    pub fn resolve_by_display_name(&self, display_name: &str) -> Result<&AccountRecord, AuthError> {
        validate_display_name(display_name)?;
        let key = normalize_name(display_name);
        let mut matches = self
            .records
            .values()
            .filter(|record| normalize_name(&record.display_name) == key);
        let Some(first) = matches.next() else {
            return Err(AuthError::new(
                codes::ACCOUNT_NOT_FOUND,
                format!("no account named {:?}", display_name.trim()),
            ));
        };
        if matches.next().is_some() {
            return Err(AuthError::new(
                codes::ACCOUNT_AMBIGUOUS,
                format!("more than one account is named {:?}", display_name.trim()),
            ));
        }
        Ok(first)
    }

    /// Remove one account by its logical display name.
    ///
    /// The name must resolve to exactly one record; a missing, ambiguous, or
    /// invalid name returns an error and leaves the store untouched. The
    /// returned record is the removed one; every other record is preserved.
    pub fn remove_by_display_name(
        &mut self,
        display_name: &str,
    ) -> Result<AccountRecord, AuthError> {
        let account_id = self
            .resolve_by_display_name(display_name)?
            .account_id
            .clone();
        let record = self
            .records
            .remove(&account_id)
            .ok_or_else(|| AuthError::new(codes::ACCOUNT_NOT_FOUND, "account disappeared"))?;
        self.names.remove(&normalize_name(&record.display_name));
        Ok(record)
    }

    /// Change one account's role by its logical display name.
    ///
    /// The name must resolve to exactly one record. Setting the role it already
    /// has is an explicit no-op (`changed == false`) and leaves the records
    /// untouched, so a caller can skip rewriting the file. Credentials, hashes,
    /// and every other record are preserved.
    pub fn set_role_by_display_name(
        &mut self,
        display_name: &str,
        role: AccountRole,
    ) -> Result<RoleChange, AuthError> {
        let (account_id, previous) = {
            let record = self.resolve_by_display_name(display_name)?;
            (record.account_id.clone(), record.role)
        };
        let changed = previous != role;
        if changed {
            let record = self
                .records
                .get_mut(&account_id)
                .ok_or_else(|| AuthError::new(codes::ACCOUNT_NOT_FOUND, "account disappeared"))?;
            record.role = role;
        }
        let record = self
            .records
            .get(&account_id)
            .ok_or_else(|| AuthError::new(codes::ACCOUNT_NOT_FOUND, "account disappeared"))?;
        Ok(RoleChange {
            account_id,
            display_name: record.display_name.clone(),
            previous,
            role,
            changed,
        })
    }

    /// Look up a record by id.
    #[must_use]
    pub fn get(&self, account_id: &AccountId) -> Option<&AccountRecord> {
        self.records.get(account_id)
    }

    /// The server-granted role for an account, if it exists.
    ///
    /// A missing account is `None`, never a default role: callers must not
    /// grant permissions to an id they could not resolve.
    #[must_use]
    pub fn role(&self, account_id: &AccountId) -> Option<AccountRole> {
        self.records.get(account_id).map(|record| record.role)
    }

    /// Count accounts per role, in stable role order.
    #[must_use]
    pub fn role_counts(&self) -> RoleCounts {
        let mut counts = RoleCounts::default();
        for record in self.records.values() {
            match record.role {
                AccountRole::Viewer => counts.viewer += 1,
                AccountRole::Mayor => counts.mayor += 1,
                AccountRole::Admin => counts.admin += 1,
            }
        }
        counts
    }

    /// Number of records.
    #[must_use]
    pub fn len(&self) -> usize {
        self.records.len()
    }

    /// True when the file has no accounts.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.records.is_empty()
    }

    /// Records in stable account-id order.
    pub fn iter(&self) -> impl Iterator<Item = &AccountRecord> {
        self.records.values()
    }

    /// The path this store was loaded from, if any.
    #[must_use]
    pub fn path(&self) -> Option<&Path> {
        self.path.as_deref()
    }

    /// Serialize the store as a canonical account file.
    pub fn to_json(&self) -> Result<String, AuthError> {
        let file = AccountFile {
            format_version: ACCOUNT_FILE_FORMAT_VERSION,
            accounts: self.records.values().cloned().collect(),
        };
        serde_json::to_string_pretty(&file).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                format!("cannot encode account file: {error}"),
            )
        })
    }

    /// Write the store to `path` with mode `0600`, atomically.
    ///
    /// Provisioning and operator edits use this path: the canonical JSON goes
    /// to a sibling `.tmp` file at mode `0600` (Unix), is fsynced, then renamed
    /// over `path`. A crash leaves either the previous file or the complete new
    /// one, never a truncated file. The parent directory is not created.
    pub fn write(&self, path: &Path) -> Result<(), AuthError> {
        let json = self.to_json()?;
        let tmp = sibling_tmp(path);
        if let Err(error) = write_private(&tmp, json.as_bytes()) {
            let _ = fs::remove_file(&tmp);
            return Err(error);
        }
        if let Err(error) = fs::rename(&tmp, path) {
            let _ = fs::remove_file(&tmp);
            return Err(write_error(error));
        }
        Ok(())
    }
}

/// Hash a password with Argon2id (default OWASP parameters) and a 16-byte
/// CSPRNG salt. The returned PHC string contains the salt.
pub fn hash_password(password: &str) -> Result<String, AuthError> {
    validate_password(password)?;
    let mut salt_bytes = [0_u8; SALT_LEN];
    fill_random(&mut salt_bytes)?;
    let salt = SaltString::encode_b64(&salt_bytes).map_err(|error| {
        AuthError::new(
            codes::ACCOUNT_HASH_INVALID,
            format!("cannot encode salt: {error}"),
        )
    })?;
    let hash = argon2()
        .hash_password(password.as_bytes(), &salt)
        .map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_HASH_INVALID,
                format!("cannot hash password: {error}"),
            )
        })?;
    Ok(hash.to_string())
}

/// Validate that `hash` is an Argon2id PHC string.
pub fn validate_password_hash(hash: &str) -> Result<(), AuthError> {
    let parsed = PasswordHash::new(hash).map_err(|error| {
        AuthError::new(
            codes::ACCOUNT_HASH_INVALID,
            format!("password hash is not a PHC string: {error}"),
        )
    })?;
    if parsed.algorithm.as_str() != "argon2id" {
        return Err(AuthError::new(
            codes::ACCOUNT_HASH_INVALID,
            format!(
                "password hash algorithm {} is not argon2id",
                parsed.algorithm
            ),
        ));
    }
    if parsed.salt.is_none() {
        return Err(AuthError::new(
            codes::ACCOUNT_HASH_INVALID,
            "password hash has no salt",
        ));
    }
    Ok(())
}

/// Validate a display-name label.
pub fn validate_display_name(display_name: &str) -> Result<(), AuthError> {
    let trimmed = display_name.trim();
    if trimmed.is_empty() {
        return Err(AuthError::new(
            codes::ACCOUNT_NAME_INVALID,
            "display name is empty",
        ));
    }
    if trimmed.chars().count() > MAX_DISPLAY_NAME_CHARS {
        return Err(AuthError::new(
            codes::ACCOUNT_NAME_INVALID,
            format!("display name is longer than {MAX_DISPLAY_NAME_CHARS} characters"),
        ));
    }
    if trimmed.chars().any(char::is_control) {
        return Err(AuthError::new(
            codes::ACCOUNT_NAME_INVALID,
            "display name contains a control character",
        ));
    }
    Ok(())
}

/// Validate a password's length before hashing.
pub fn validate_password(password: &str) -> Result<(), AuthError> {
    if password.is_empty() {
        return Err(AuthError::invalid("password must not be empty"));
    }
    if password.len() > MAX_PASSWORD_LEN {
        return Err(AuthError::invalid(format!(
            "password is longer than {MAX_PASSWORD_LEN} bytes"
        )));
    }
    Ok(())
}

/// The shared Argon2id configuration: `v=19`, `m=19456`, `t=2`, `p=1`.
fn argon2() -> Argon2<'static> {
    Argon2::new(Algorithm::Argon2id, Version::V0x13, Params::DEFAULT)
}

/// True when `password` matches the PHC `hash`.
fn verify_hash(hash: &str, password: &str) -> Result<bool, AuthError> {
    if password.len() > MAX_PASSWORD_LEN {
        return Ok(false);
    }
    let parsed = match PasswordHash::new(hash) {
        Ok(parsed) => parsed,
        // A corrupt stored hash is an operator error, not a client failure.
        Err(error) => {
            return Err(AuthError::new(
                codes::ACCOUNT_HASH_INVALID,
                format!("stored password hash is unreadable: {error}"),
            ))
        }
    };
    Ok(argon2()
        .verify_password(password.as_bytes(), &parsed)
        .is_ok())
}

/// A fixed hash used only to keep unknown-account timing close to a real
/// verification. Computed once per process.
fn dummy_hash() -> &'static str {
    static DUMMY: OnceLock<String> = OnceLock::new();
    DUMMY
        .get_or_init(|| hash_password("townsmith-dummy-password").unwrap_or_else(|_| String::new()))
}

/// Lowercase and trim a display name for uniqueness checks.
fn normalize_name(display_name: &str) -> String {
    display_name.trim().to_lowercase()
}

/// Fill `bytes` from the OS CSPRNG.
fn fill_random(bytes: &mut [u8]) -> Result<(), AuthError> {
    OsRng.try_fill_bytes(bytes).map_err(|error| {
        AuthError::new(
            codes::ACCOUNT_FILE_INVALID,
            format!("OS random source unavailable: {error}"),
        )
    })
}

fn hex_digit(nibble: u8) -> char {
    char::from_digit(u32::from(nibble), 16).unwrap_or('0')
}

const fn local_prefix_len() -> usize {
    // `local:` is 6 bytes; kept as a function so the capacity stays in sync.
    LOCAL_NAMESPACE.len() + 1
}

fn write_error(error: io::Error) -> AuthError {
    AuthError::new(
        codes::ACCOUNT_FILE_UNREADABLE,
        format!("cannot write account file: {error}"),
    )
}

/// The sibling temporary path used for an atomic save.
fn sibling_tmp(path: &Path) -> PathBuf {
    let mut name = path
        .file_name()
        .map(std::ffi::OsString::from)
        .unwrap_or_default();
    name.push(".tmp");
    path.with_file_name(name)
}

/// Create (or truncate) `path` at mode `0600` and write `bytes`.
#[cfg(unix)]
fn write_private(path: &Path, bytes: &[u8]) -> Result<(), AuthError> {
    use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};

    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true).mode(0o600);
    let mut file = options.open(path).map_err(write_error)?;
    // `mode` only applies on creation; force it for a leftover file too.
    file.set_permissions(fs::Permissions::from_mode(0o600))
        .map_err(write_error)?;
    file.write_all(bytes).map_err(write_error)?;
    file.sync_all().map_err(write_error)?;
    Ok(())
}

/// Non-Unix builds have no mode bits to set.
#[cfg(not(unix))]
fn write_private(path: &Path, bytes: &[u8]) -> Result<(), AuthError> {
    let mut file = fs::File::create(path).map_err(write_error)?;
    file.write_all(bytes).map_err(write_error)?;
    file.sync_all().map_err(write_error)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A syntactically valid Argon2id PHC string (salt `c29tZXNhbHQ`, password
    /// is not needed by parse-only tests).
    const VALID_PHC: &str = "$argon2id$v=19$m=19456,t=2,p=1$c29tZXNhbHQ$YWJjZGVmZ2hpamtsbW5vcA";

    fn record(id: &str, name: &str) -> AccountRecord {
        record_with_role(id, name, AccountRole::default())
    }

    fn record_with_role(id: &str, name: &str, role: AccountRole) -> AccountRecord {
        AccountRecord {
            account_id: AccountId::parse(id).expect("valid id"),
            display_name: name.to_owned(),
            argon2id_hash: VALID_PHC.to_owned(),
            created_at: 1_796_000_000,
            disabled: false,
            role,
        }
    }

    fn store_with(records: &[AccountRecord]) -> AccountStore {
        let file = AccountFile {
            format_version: ACCOUNT_FILE_FORMAT_VERSION,
            accounts: records.to_vec(),
        };
        AccountStore::from_file(file).expect("valid store")
    }

    #[test]
    fn account_roles_parse_default_and_reject_unknown() {
        let base = format!(
            r#"{{"format_version":{},"accounts":[{{"account_id":"local:0f8c8f6d1c2b4a1e","display_name":"Mayor","argon2id_hash":"{}","created_at":1796000000,"disabled":false,"role":"admin"}}]}}"#,
            ACCOUNT_FILE_FORMAT_VERSION, VALID_PHC
        );
        let store = AccountStore::parse(&base).expect("explicit role");
        let id = AccountId::parse("local:0f8c8f6d1c2b4a1e").expect("id");
        assert_eq!(store.role(&id), Some(AccountRole::Admin));
        assert_eq!(store.role_counts().admin, 1);

        let missing = base.replace(r#","role":"admin""#, "");
        let store = AccountStore::parse(&missing).expect("default role");
        assert_eq!(store.role(&id), Some(AccountRole::Mayor));

        for bad in [r#""Admin""#, r#"" mayor""#, r#""owner""#, "1"] {
            let text = base.replace(r#""admin""#, bad);
            let error = AccountStore::parse(&text).expect_err("bad role");
            assert_eq!(error.code(), codes::ACCOUNT_ROLE_INVALID, "role={bad}");
        }
    }

    #[test]
    fn account_id_namespaces_parse_and_reject() {
        let local = AccountId::parse("local:0f8c8f6d1c2b4a1e").expect("local id");
        assert!(local.is_local());
        assert_eq!(local.namespace(), "local");
        assert_eq!(local.as_str(), "local:0f8c8f6d1c2b4a1e");

        let steam = AccountId::parse("steam:76561198000000000").expect("steam id");
        assert_eq!(steam.namespace(), "steam");
        assert!(!steam.is_local());

        for bad in [
            "",
            "local",
            "local:",
            "admin:root",
            "local:has space",
            "steam:not-digits",
            "local:../escape",
            &format!("local:{}", "a".repeat(MAX_ACCOUNT_SUFFIX_CHARS + 1)),
        ] {
            let error = AccountId::parse(bad).expect_err("must reject");
            assert_eq!(error.code(), codes::ACCOUNT_ID_INVALID, "input {bad:?}");
        }
    }

    #[test]
    fn generated_local_ids_are_unique_and_valid() {
        let first = AccountId::generate_local().expect("id");
        let second = AccountId::generate_local().expect("id");
        assert_ne!(first, second);
        assert!(first.is_local());
        assert_eq!(first.as_str().len(), "local:".len() + 32);
        assert!(first.as_str()["local:".len()..]
            .bytes()
            .all(|byte| byte.is_ascii_hexdigit()));
    }

    #[test]
    fn parses_a_valid_file_and_indexes_names() {
        let one = record("local:aaaa1111", "Ada");
        let two = record("local:bbbb2222", "Grace");
        let store = store_with(&[one.clone(), two.clone()]);

        assert_eq!(store.len(), 2);
        assert_eq!(store.get(&one.account_id), Some(&one));
        assert_eq!(
            store
                .account_for_display_name("  ada ")
                .map(|record| record.account_id.clone()),
            Some(one.account_id.clone()),
            "label lookup is trimmed and case-insensitive"
        );
    }

    #[test]
    fn duplicate_account_id_is_rejected() {
        let one = record("local:aaaa1111", "Ada");
        let mut duplicate = one.clone();
        duplicate.display_name = "Grace".to_owned();
        let error = AccountStore::from_file(AccountFile {
            format_version: ACCOUNT_FILE_FORMAT_VERSION,
            accounts: vec![one, duplicate],
        })
        .expect_err("duplicate id");
        assert_eq!(error.code(), codes::ACCOUNT_DUPLICATE);
    }

    #[test]
    fn duplicate_display_name_is_rejected_case_insensitively() {
        let one = record("local:aaaa1111", "Ada");
        let two = record("local:bbbb2222", "ADA");
        let error = AccountStore::from_file(AccountFile {
            format_version: ACCOUNT_FILE_FORMAT_VERSION,
            accounts: vec![one, two],
        })
        .expect_err("duplicate name");
        assert_eq!(error.code(), codes::ACCOUNT_DUPLICATE);
    }

    #[test]
    fn rejects_bad_hashes_versions_and_names() {
        let mut bad_hash = record("local:aaaa1111", "Ada");
        bad_hash.argon2id_hash = "not-a-phc-string".to_owned();
        let error = AccountStore::from_file(AccountFile {
            format_version: ACCOUNT_FILE_FORMAT_VERSION,
            accounts: vec![bad_hash],
        })
        .expect_err("bad hash");
        assert_eq!(error.code(), codes::ACCOUNT_HASH_INVALID);

        let mut wrong_algorithm = record("local:aaaa1111", "Ada");
        wrong_algorithm.argon2id_hash = VALID_PHC.replace("argon2id", "argon2i");
        let error = AccountStore::from_file(AccountFile {
            format_version: ACCOUNT_FILE_FORMAT_VERSION,
            accounts: vec![wrong_algorithm],
        })
        .expect_err("wrong algorithm");
        assert_eq!(error.code(), codes::ACCOUNT_HASH_INVALID);

        let error = AccountStore::from_file(AccountFile {
            format_version: 99,
            accounts: vec![record("local:aaaa1111", "Ada")],
        })
        .expect_err("wrong version");
        assert_eq!(error.code(), codes::ACCOUNT_FILE_VERSION);

        for name in [
            "",
            "   ",
            "line\nbreak",
            &"n".repeat(MAX_DISPLAY_NAME_CHARS + 1),
        ] {
            let error = AccountStore::from_file(AccountFile {
                format_version: ACCOUNT_FILE_FORMAT_VERSION,
                accounts: vec![record("local:aaaa1111", name)],
            })
            .expect_err("bad name");
            assert_eq!(error.code(), codes::ACCOUNT_NAME_INVALID, "name {name:?}");
        }

        let error = AccountStore::parse("{not json").expect_err("bad json");
        assert_eq!(error.code(), codes::ACCOUNT_FILE_INVALID);
    }

    #[test]
    fn rejects_unknown_fields_and_account_limit() {
        let json = format!(
            r#"{{"format_version":1,"accounts":[{{"account_id":"local:aaaa1111","display_name":"Ada","argon2id_hash":"{VALID_PHC}","created_at":1,"nickname":"ada"}}]}}"#
        );
        let error = AccountStore::parse(&json).expect_err("unknown field");
        assert_eq!(error.code(), codes::ACCOUNT_FILE_INVALID);

        let mut store = AccountStore {
            path: None,
            records: BTreeMap::new(),
            names: BTreeMap::new(),
        };
        for index in 0..MAX_ACCOUNTS {
            let record = record(&format!("local:{index:08x}"), &format!("name-{index}"));
            store.insert(record).expect("insert");
        }
        let error = store
            .insert(record("local:ffffffff", "overflow"))
            .expect_err("limit");
        assert_eq!(error.code(), codes::ACCOUNT_LIMIT);
    }

    #[test]
    fn password_hash_round_trip_and_uniform_failures() {
        let password = "correct horse battery staple";
        let hash = hash_password(password).expect("hash");
        validate_password_hash(&hash).expect("valid phc");
        assert!(hash.starts_with("$argon2id$v=19$"));

        let mut account = record("local:aaaa1111", "Ada");
        account.argon2id_hash = hash;
        let store = store_with(&[account.clone()]);

        let ok = store
            .verify(&account.account_id, password)
            .expect("correct password");
        assert_eq!(ok.display_name, "Ada");

        let wrong_password = store
            .verify(&account.account_id, "wrong password")
            .expect_err("wrong password");
        assert_eq!(wrong_password.code(), codes::AUTH_INVALID);

        let unknown_id = AccountId::parse("local:cccc3333").expect("id");
        let unknown = store
            .verify(&unknown_id, password)
            .expect_err("unknown account");
        assert_eq!(unknown.code(), codes::AUTH_INVALID);
        assert_eq!(
            unknown.message(),
            wrong_password.message(),
            "unknown account and wrong password must be indistinguishable"
        );
    }

    #[test]
    fn disabled_accounts_never_authenticate_and_records_are_unchanged() {
        let password = "let me in";
        let mut account = record("local:aaaa1111", "Ada");
        account.argon2id_hash = hash_password(password).expect("hash");
        account.disabled = true;
        let store = store_with(&[account.clone()]);

        let error = store
            .verify(&account.account_id, password)
            .expect_err("disabled");
        assert_eq!(error.code(), codes::AUTH_INVALID);
        assert_eq!(
            store.get(&account.account_id),
            Some(&account),
            "a rejected verification must not mutate the record"
        );
    }

    #[test]
    fn display_name_is_not_identity() {
        // Two accounts, two labels: a label never resolves a password.
        let first = record("local:aaaa1111", "Ada");
        let second = record("local:bbbb2222", "Grace");
        let store = store_with(&[first.clone(), second.clone()]);
        assert_eq!(
            store
                .account_for_display_name("Ada")
                .map(|record| record.account_id.clone()),
            Some(first.account_id.clone())
        );
        // The label lookup returns a record, but authentication always goes
        // through the server-resolved id, so a caller cannot swap the label.
        let error = store
            .verify(&second.account_id, "Ada")
            .expect_err("a name is not a password");
        assert_eq!(error.code(), codes::AUTH_INVALID);
    }

    #[test]
    fn file_mode_is_required_and_written_0600() {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|elapsed| elapsed.as_nanos())
            .unwrap_or(0);
        let dir = std::env::temp_dir().join(format!(
            "townsmith-auth-accounts-{}-{unique}",
            std::process::id()
        ));
        fs::create_dir_all(&dir).expect("temp dir");
        let path = dir.join("accounts.json");

        let store = store_with(&[record("local:aaaa1111", "Ada")]);
        store.write(&path).expect("write");

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(&path).expect("stat").permissions().mode() & 0o777;
            assert_eq!(mode, 0o600, "provisioning must create a 0600 file");
        }

        let loaded = AccountStore::load(&path).expect("load");
        assert_eq!(loaded.len(), 1);
        assert_eq!(loaded.path(), Some(path.as_path()));

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).expect("widen for test");
            let error = AccountStore::load(&path).expect_err("insecure mode");
            assert_eq!(error.code(), codes::ACCOUNT_FILE_INSECURE);
        }

        let missing = dir.join("missing.json");
        let error = AccountStore::load(&missing).expect_err("missing");
        assert_eq!(error.code(), codes::ACCOUNT_FILE_UNREADABLE);

        fs::remove_dir_all(&dir).expect("cleanup");
    }

    #[test]
    fn remove_and_set_role_by_display_name_preserve_other_records() {
        let ada = record_with_role("local:aaaa1111", "Ada", AccountRole::Admin);
        let grace = record_with_role("local:bbbb2222", "Grace", AccountRole::Viewer);
        let mut store = store_with(&[ada.clone(), grace.clone()]);

        let change = store
            .set_role_by_display_name("  ada ", AccountRole::Mayor)
            .expect("role change");
        assert_eq!(change.account_id, ada.account_id);
        assert_eq!(change.display_name, "Ada");
        assert_eq!(change.previous, AccountRole::Admin);
        assert_eq!(change.role, AccountRole::Mayor);
        assert!(change.changed);
        assert_eq!(
            store.get(&ada.account_id).map(|r| r.role),
            Some(AccountRole::Mayor)
        );
        assert_eq!(
            store.get(&ada.account_id).map(|r| r.argon2id_hash.as_str()),
            Some(VALID_PHC)
        );
        assert_eq!(store.get(&grace.account_id), Some(&grace));

        let noop = store
            .set_role_by_display_name("Ada", AccountRole::Mayor)
            .expect("same role no-op");
        assert!(!noop.changed);
        assert_eq!(noop.previous, AccountRole::Mayor);

        let removed = store
            .remove_by_display_name("GRACE")
            .expect("case-insensitive removal");
        assert_eq!(removed, grace);
        assert_eq!(store.len(), 1);
        assert!(store.account_for_display_name("Grace").is_none());
        let remaining = store.get(&ada.account_id).expect("Ada remains");
        assert_eq!(remaining.role, AccountRole::Mayor);
        assert_eq!(remaining.argon2id_hash, ada.argon2id_hash);
        assert_eq!(remaining.display_name, ada.display_name);
        assert_eq!(remaining.created_at, ada.created_at);
    }

    #[test]
    fn display_name_resolution_rejects_missing_invalid_and_ambiguous() {
        let ada = record("local:aaaa1111", "Ada");
        let mut store = store_with(&[ada]);
        assert_eq!(
            store
                .resolve_by_display_name("Nobody")
                .expect_err("missing")
                .code(),
            codes::ACCOUNT_NOT_FOUND
        );
        assert_eq!(
            store
                .remove_by_display_name("Nobody")
                .expect_err("missing")
                .code(),
            codes::ACCOUNT_NOT_FOUND
        );
        assert_eq!(
            store
                .set_role_by_display_name("Nobody", AccountRole::Admin)
                .expect_err("missing")
                .code(),
            codes::ACCOUNT_NOT_FOUND
        );
        for bad in ["", "   ", "line\nbreak"] {
            assert_eq!(
                store
                    .resolve_by_display_name(bad)
                    .expect_err("invalid")
                    .code(),
                codes::ACCOUNT_NAME_INVALID
            );
        }

        // A hand-built store can hold duplicate normalized names even though
        // `insert`/`parse` reject them; lookup must refuse rather than pick one.
        let one = record("local:aaaa1111", "Ada");
        let two = record("local:bbbb2222", "ADA");
        let ambiguous = AccountStore {
            path: None,
            records: BTreeMap::from([(one.account_id.clone(), one), (two.account_id.clone(), two)]),
            names: BTreeMap::new(),
        };
        assert_eq!(
            ambiguous
                .resolve_by_display_name("ada")
                .expect_err("ambiguous")
                .code(),
            codes::ACCOUNT_AMBIGUOUS
        );
    }

    #[test]
    fn write_is_atomic_and_leaves_no_temp_file() {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|elapsed| elapsed.as_nanos())
            .unwrap_or(0);
        let dir = std::env::temp_dir().join(format!(
            "townsmith-auth-atomic-{}-{unique}",
            std::process::id()
        ));
        fs::create_dir_all(&dir).expect("temp dir");
        let path = dir.join("accounts.json");
        let mut store = store_with(&[record("local:aaaa1111", "Ada")]);
        store.write(&path).expect("first write");
        let before = fs::read(&path).expect("read first");
        assert!(!dir.join("accounts.json.tmp").exists());

        store
            .set_role_by_display_name("Ada", AccountRole::Admin)
            .expect("role change");
        store.write(&path).expect("second write");
        let after = fs::read(&path).expect("read second");
        assert_ne!(before, after);
        assert!(
            !dir.join("accounts.json.tmp").exists(),
            "temp file is renamed"
        );
        let loaded = AccountStore::load(&path).expect("load");
        assert_eq!(
            loaded
                .account_for_display_name("Ada")
                .map(|record| record.role),
            Some(AccountRole::Admin)
        );
        fs::remove_dir_all(&dir).expect("cleanup");
    }

    #[test]
    fn provisioning_is_consistent_and_hashes_are_salted() {
        let first = AccountRecord::provision("Ada", "same password", 1_796_000_000).expect("first");
        let second =
            AccountRecord::provision("Grace", "same password", 1_796_000_000).expect("second");
        assert_ne!(first.account_id, second.account_id);
        assert_ne!(
            first.argon2id_hash, second.argon2id_hash,
            "the per-account salt must differ"
        );
        assert_eq!(first.display_name, "Ada");
        assert_eq!(first.created_at, 1_796_000_000);
        assert!(!first.disabled);

        let error = AccountRecord::provision("  ", "password", 1).expect_err("empty name");
        assert_eq!(error.code(), codes::ACCOUNT_NAME_INVALID);
        let error = AccountRecord::provision("Ada", "", 1).expect_err("empty password");
        assert_eq!(error.code(), codes::AUTH_INVALID);
    }
}
