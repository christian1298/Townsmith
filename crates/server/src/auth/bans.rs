//! Server-local account ban list (D-041 remainder, `docs/83` §4.6).
//!
//! One JSON file holds every ban:
//!
//! ```json
//! {
//!   "format_version": 1,
//!   "bans": [
//!     {
//!       "account_id": "local:0f8c8f6d1c2b4a1e9d3c5b7a9e0f1234",
//!       "reason": "operator ban",
//!       "created_at": 1796000000,
//!       "expires_at": 1796003600
//!     }
//!   ],
//!   "ip_bans": {
//!     "203.0.113.7": {
//!       "reason": "connection flood",
//!       "created_at_unix": 1796000000,
//!       "expires_at_unix": 1796003600
//!     }
//!   }
//! }
//! ```
//!
//! `ip_bans` is additive in format v1: a file without it is an identity-only
//! list, and a rewrite with no IP bans omits the key, so legacy files stay
//! byte-identical. IPv4-mapped IPv6 addresses (`::ffff:203.0.113.7`) are
//! normalized to IPv4 on insert and on load, and surrounding whitespace is
//! trimmed.
//!
//! # Rules
//!
//! - The file is process configuration, not save data: it is never part of
//!   [`crate::world::ServerWorld`]'s checksum and never travels in a save.
//! - `account_id` is the same namespaced identity as the account file
//!   (`local:<id>` now, `steam:<steamid64>` later). A ban is therefore stable
//!   across display-name changes and survives account re-provisioning under the
//!   same id.
//! - `reason` is operator text: non-empty and at most
//!   [`MAX_REASON_CHARS`] characters. It is never sent to a client.
//! - Duplicate account ids are rejected rather than silently merged, so an
//!   operator editing the file sees the mistake.
//! - An identity ban is checked only after a password or token verifies, so an
//!   unauthenticated caller cannot use `auth.banned` to enumerate accounts.
//! - `expires_at` / `expires_at_unix` are optional. A record without one is
//!   permanent. An entry whose expiry has passed no longer rejects a join even
//!   before [`BanList::prune_expired`] removes it from the file.
//! - Identity and IP bans are independent. An IP ban blocks a connection from
//!   that address before any credential is checked; an identity ban is checked
//!   only after a password or token verifies.
//! - Expired entries are dropped when a list is loaded with an injected clock
//!   ([`BanList::load_at`]) and pruned again before a write
//!   ([`BanList::save_at`]). Lookups never mutate the list.
//!
//! # Persistence
//!
//! [`BanList::save`] writes a sibling `.tmp` file at mode `0600` (Unix), fsyncs
//! it, then renames it over the target. A crash leaves either the previous
//! file or the complete new one, never a truncated file.
//!
//! # Wire commands
//!
//! The listener implements Admin `ban`, `unban`, `ban_ip`, `unban_ip`, and
//! `list_bans` over protocol v1 (`crate::listen`) on top of this file. A served
//! ban is persisted before it takes effect, so a crash cannot leave a
//! remembered ban that is absent from disk or a disk ban that was never
//! authorized.
//!
//! # Listing
//!
//! [`BanList::page`] returns one bounded page in a stable order: identity bans
//! first (ascending account id), then IP bans (ascending normalized address
//! text), capped at a caller-supplied limit. [`BAN_LIST_PAGE_SIZE`] is the
//! served default. Only the stored fields are exposed; the file format has no
//! `created_by` and nothing else to leak.
//!
//! # Not implemented here
//!
//! `created_by` and network/CIDR entries. This module is the file half only;
//! it has no sockets and no protocol shapes.

use std::collections::BTreeMap;
use std::fs;
use std::io::{self, Write};
use std::net::IpAddr;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::auth::accounts::AccountId;
use crate::auth::{codes, ensure_private_mode, AuthError};

/// Ban file format version understood by this server.
pub const BAN_FILE_FORMAT_VERSION: u16 = 1;

/// Maximum accepted reason length in Unicode scalar values.
pub const MAX_REASON_CHARS: usize = 200;

/// Default bound on one served `list_bans` page, across both ban kinds.
///
/// Identity bans come first, then IP bans, each in stable key order, so the
/// page is deterministic and small enough for one frame.
pub const BAN_LIST_PAGE_SIZE: usize = 50;

/// One ban record as stored on disk.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct BanEntry {
    /// Namespaced account identity (`local:<id>`).
    pub account_id: AccountId,
    /// Operator-facing reason. Never sent to a client.
    pub reason: String,
    /// Ban time, seconds since the Unix epoch (server clock).
    pub created_at: u64,
    /// Optional expiry, seconds since the Unix epoch. `None` is permanent.
    ///
    /// Omitted from the file when absent, so a list written before expiring
    /// bans existed re-saves byte-identically.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expires_at: Option<u64>,
}

/// One IP ban record as stored on disk, keyed by normalized address text.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct IpBanRecord {
    /// Operator-facing reason. Never sent to a client.
    pub reason: String,
    /// Ban time, seconds since the Unix epoch (server clock).
    pub created_at_unix: u64,
    /// Optional expiry, seconds since the Unix epoch. `None` is permanent.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expires_at_unix: Option<u64>,
}

/// The ban file document, ready to serialize.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
struct BanFile {
    format_version: u16,
    bans: Vec<BanEntry>,
    /// Additive in format v1. Omitted when empty, so an identity-only list keeps
    /// the exact bytes it had before IP bans existed.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    ip_bans: BTreeMap<String, IpBanRecord>,
}

/// Decoded ban file: unknown fields are rejected at both levels.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawBanFile {
    format_version: u16,
    bans: Vec<RawBanEntry>,
    #[serde(default)]
    ip_bans: BTreeMap<String, RawIpBanRecord>,
}

/// One decoded ban record. `account_id` deserializes through
/// [`AccountId::parse`], so a non-namespaced or malformed id is rejected
/// before the list is built.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawBanEntry {
    account_id: AccountId,
    reason: String,
    created_at: u64,
    /// Additive in ban format v1: an old file without it is permanent.
    #[serde(default)]
    expires_at: Option<u64>,
}

/// One decoded IP ban record.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawIpBanRecord {
    reason: String,
    created_at_unix: u64,
    #[serde(default)]
    expires_at_unix: Option<u64>,
}

/// Account ids and IP keys removed by one prune.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PrunedBans {
    /// Expired identity bans in account-id order.
    pub accounts: Vec<AccountId>,
    /// Expired IP bans in normalized address order.
    pub ips: Vec<String>,
}

impl PrunedBans {
    /// True when nothing was removed.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.accounts.is_empty() && self.ips.is_empty()
    }
}

/// One bounded listing of installed bans.
///
/// Identity bans come first in ascending account-id order, then IP bans in
/// ascending normalized-address order. Only records that fit `limit` are
/// included; `truncated` reports that more exists on disk.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct BanPage {
    /// Identity bans on this page.
    pub entries: Vec<BanEntry>,
    /// IP bans on this page, keyed by normalized address text.
    pub ip_entries: Vec<(String, IpBanRecord)>,
    /// True when either list had more records than the page holds.
    pub truncated: bool,
}

/// A validated ban list loaded from one file.
///
/// The list owns its records. A failed lookup, insert, or save cannot corrupt an
/// existing entry.
#[derive(Debug, Clone, Default)]
pub struct BanList {
    path: Option<PathBuf>,
    entries: BTreeMap<AccountId, BanEntry>,
    ip_bans: BTreeMap<String, IpBanRecord>,
}

impl BanList {
    /// Parse and validate a ban file's text.
    pub fn parse(text: &str) -> Result<Self, AuthError> {
        let raw: RawBanFile = serde_json::from_str(text).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                format!("ban file is not valid JSON: {error}"),
            )
        })?;
        if raw.format_version != BAN_FILE_FORMAT_VERSION {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_VERSION,
                format!(
                    "unsupported ban file format {}; expected {}",
                    raw.format_version, BAN_FILE_FORMAT_VERSION
                ),
            ));
        }
        let mut list = Self {
            path: None,
            entries: BTreeMap::new(),
            ip_bans: BTreeMap::new(),
        };
        for raw_entry in raw.bans {
            list.insert(BanEntry {
                account_id: raw_entry.account_id,
                reason: raw_entry.reason,
                created_at: raw_entry.created_at,
                expires_at: raw_entry.expires_at,
            })?;
        }
        for (raw_ip, raw_record) in raw.ip_bans {
            let ip = normalize_ip(&raw_ip)?;
            validate_reason(&raw_record.reason)?;
            let record = IpBanRecord {
                reason: raw_record.reason,
                created_at_unix: raw_record.created_at_unix,
                expires_at_unix: raw_record.expires_at_unix,
            };
            if list.ip_bans.insert(ip.clone(), record).is_some() {
                return Err(AuthError::new(
                    codes::ACCOUNT_FILE_INVALID,
                    format!("duplicate ban for IP {ip}"),
                ));
            }
        }
        Ok(list)
    }

    /// Load and validate a ban file. The recorded path is used by [`Self::save`]
    /// when the caller does not name one.
    ///
    /// On Unix the file mode is checked before the contents are read: a file
    /// with any group/other permission bit is rejected with
    /// [`codes::BAN_FILE_INSECURE`]. A missing or unreadable file is
    /// [`codes::ACCOUNT_FILE_UNREADABLE`].
    ///
    /// This variant does not prune; production callers use [`Self::load_at`]
    /// with the injected server clock.
    pub fn load(path: &Path) -> Result<Self, AuthError> {
        Self::load_at(path, 0)
    }

    /// Load, validate, and drop entries expired at or before `now`.
    pub fn load_at(path: &Path, now: u64) -> Result<Self, AuthError> {
        let metadata = fs::metadata(path).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_UNREADABLE,
                format!("cannot stat ban file: {error}"),
            )
        })?;
        ensure_private_mode(path, &metadata, codes::BAN_FILE_INSECURE, "ban file")?;
        let text = fs::read_to_string(path).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_UNREADABLE,
                format!("cannot read ban file: {error}"),
            )
        })?;
        let mut list = Self::parse(&text)?;
        list.path = Some(path.to_path_buf());
        list.prune_expired(now);
        Ok(list)
    }

    /// Load a ban file, treating a missing file as an empty list at `path`.
    ///
    /// This is the served-command path: an operator starts with `--bans
    /// PATH` before any ban exists, and the first Admin `ban` creates the
    /// file. An existing file is validated exactly like [`Self::load`], so a
    /// corrupt or insecure file still fails closed instead of being replaced.
    ///
    /// This variant does not prune; production callers use
    /// [`Self::load_or_default_at`] with the injected server clock.
    pub fn load_or_default(path: &Path) -> Result<Self, AuthError> {
        Self::load_or_default_at(path, 0)
    }

    /// Load a ban file with an injected clock, pruning expired entries.
    pub fn load_or_default_at(path: &Path, now: u64) -> Result<Self, AuthError> {
        match fs::metadata(path) {
            Ok(metadata) => {
                ensure_private_mode(path, &metadata, codes::BAN_FILE_INSECURE, "ban file")?;
                let text = fs::read_to_string(path).map_err(|error| {
                    AuthError::new(
                        codes::ACCOUNT_FILE_UNREADABLE,
                        format!("cannot read ban file: {error}"),
                    )
                })?;
                let mut list = Self::parse(&text)?;
                list.path = Some(path.to_path_buf());
                list.prune_expired(now);
                Ok(list)
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(Self {
                path: Some(path.to_path_buf()),
                entries: BTreeMap::new(),
                ip_bans: BTreeMap::new(),
            }),
            Err(error) => Err(AuthError::new(
                codes::ACCOUNT_FILE_UNREADABLE,
                format!("cannot stat ban file: {error}"),
            )),
        }
    }

    /// Insert one ban, rejecting duplicates and invalid reasons.
    pub fn insert(&mut self, entry: BanEntry) -> Result<(), AuthError> {
        self.insert_at(entry, 0)
    }

    /// Insert one ban, rejecting duplicates, invalid reasons, and an expiry
    /// that is not strictly after `now`.
    pub fn insert_at(&mut self, entry: BanEntry, now: u64) -> Result<(), AuthError> {
        validate_reason(&entry.reason)?;
        if entry.expires_at.is_some_and(|expires_at| expires_at <= now) {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                "ban expiry must be in the future",
            ));
        }
        if self.entries.contains_key(&entry.account_id) {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                format!("duplicate ban for account {}", entry.account_id),
            ));
        }
        self.entries.insert(entry.account_id.clone(), entry);
        Ok(())
    }

    /// Remove a ban. Returns whether the account was banned.
    pub fn remove(&mut self, account_id: &AccountId) -> bool {
        self.entries.remove(account_id).is_some()
    }

    /// True when `account_id` has a record, expired or not.
    #[must_use]
    pub fn contains(&self, account_id: &AccountId) -> bool {
        self.entries.contains_key(account_id)
    }

    /// True when `account_id` is banned at `now`.
    ///
    /// An entry whose `expires_at` is at or before `now` no longer rejects a
    /// join, even if it has not been pruned from the file yet.
    #[must_use]
    pub fn is_banned(&self, account_id: &AccountId, now: u64) -> bool {
        self.entries
            .get(account_id)
            .is_some_and(|entry| entry.expires_at.is_none_or(|expires_at| expires_at > now))
    }

    /// Insert one IP ban, normalizing the address and rejecting duplicates,
    /// invalid reasons, and an expiry that is not strictly after `now`.
    ///
    /// Returns the normalized address used as the map key.
    pub fn insert_ip_at(
        &mut self,
        ip: &str,
        record: IpBanRecord,
        now: u64,
    ) -> Result<String, AuthError> {
        let ip = normalize_ip(ip)?;
        validate_reason(&record.reason)?;
        if record
            .expires_at_unix
            .is_some_and(|expires_at| expires_at <= now)
        {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                "IP ban expiry must be in the future",
            ));
        }
        if self.ip_bans.contains_key(&ip) {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                format!("duplicate ban for IP {ip}"),
            ));
        }
        self.ip_bans.insert(ip.clone(), record);
        Ok(ip)
    }

    /// Remove one IP ban, normalizing the address first.
    ///
    /// A malformed address is not a ban: it returns `false` without touching
    /// the list, so an operator typo cannot rewrite the file.
    pub fn remove_ip(&mut self, ip: &str) -> bool {
        normalize_ip(ip)
            .ok()
            .is_some_and(|ip| self.ip_bans.remove(&ip).is_some())
    }

    /// True when `ip` has an IP ban record, expired or not.
    #[must_use]
    pub fn contains_ip(&self, ip: &str) -> bool {
        normalize_ip(ip)
            .ok()
            .is_some_and(|ip| self.ip_bans.contains_key(&ip))
    }

    /// The stored record for `ip`, if the address has one (expired or not).
    #[must_use]
    pub fn record_for_ip(&self, ip: &str) -> Option<&IpBanRecord> {
        normalize_ip(ip).ok().and_then(|key| self.ip_bans.get(&key))
    }

    /// True when `ip` is banned at `now`.
    ///
    /// The address is canonicalized the same way as on insert, so an
    /// IPv4-mapped IPv6 peer matches its IPv4 ban. An entry whose
    /// `expires_at_unix` is at or before `now` no longer blocks.
    #[must_use]
    pub fn is_ip_banned(&self, ip: IpAddr, now: u64) -> bool {
        let key = canonical_ip_text(ip);
        self.ip_bans.get(&key).is_some_and(|record| {
            record
                .expires_at_unix
                .is_none_or(|expires_at| expires_at > now)
        })
    }

    /// Remove every identity and IP entry that expired at or before `now`.
    ///
    /// Returns the removed keys in stable order. The caller persists the list
    /// when the result is non-empty; pruning never touches live entries.
    pub fn prune_expired(&mut self, now: u64) -> PrunedBans {
        let accounts: Vec<AccountId> = self
            .entries
            .iter()
            .filter(|(_, entry)| entry.expires_at.is_some_and(|expires_at| expires_at <= now))
            .map(|(account_id, _)| account_id.clone())
            .collect();
        for account_id in &accounts {
            self.entries.remove(account_id);
        }
        let ips: Vec<String> = self
            .ip_bans
            .iter()
            .filter(|(_, record)| {
                record
                    .expires_at_unix
                    .is_some_and(|expires_at| expires_at <= now)
            })
            .map(|(ip, _)| ip.clone())
            .collect();
        for ip in &ips {
            self.ip_bans.remove(ip);
        }
        PrunedBans { accounts, ips }
    }

    /// Number of identity bans.
    #[must_use]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Number of IP bans.
    #[must_use]
    pub fn ip_len(&self) -> usize {
        self.ip_bans.len()
    }

    /// True when no identity ban exists.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// True when neither an identity nor an IP ban exists.
    #[must_use]
    pub fn is_empty_all(&self) -> bool {
        self.entries.is_empty() && self.ip_bans.is_empty()
    }

    /// Identity bans in stable account-id order.
    pub fn iter(&self) -> impl Iterator<Item = &BanEntry> {
        self.entries.values()
    }

    /// IP bans in stable normalized-address order.
    pub fn ip_iter(&self) -> impl Iterator<Item = (&String, &IpBanRecord)> {
        self.ip_bans.iter()
    }

    /// One bounded page: identity bans first, then IP bans, each in stable key
    /// order.
    ///
    /// `limit` caps the combined count. `limit == 0` returns an empty page and
    /// sets `truncated` when anything is installed.
    #[must_use]
    pub fn page(&self, limit: usize) -> BanPage {
        let mut page = BanPage::default();
        let identity_take = limit.min(self.entries.len());
        page.entries = self.entries.values().take(identity_take).cloned().collect();
        let remaining = limit.saturating_sub(identity_take);
        page.ip_entries = self
            .ip_bans
            .iter()
            .take(remaining)
            .map(|(ip, record)| (ip.clone(), record.clone()))
            .collect();
        page.truncated =
            page.entries.len() < self.entries.len() || page.ip_entries.len() < self.ip_bans.len();
        page
    }

    /// The path this list was loaded from or last saved to, if any.
    #[must_use]
    pub fn path(&self) -> Option<&Path> {
        self.path.as_deref()
    }

    /// Serialize the list as a canonical ban file.
    pub fn to_json(&self) -> Result<String, AuthError> {
        let file = BanFile {
            format_version: BAN_FILE_FORMAT_VERSION,
            bans: self.entries.values().cloned().collect(),
            ip_bans: self.ip_bans.clone(),
        };
        serde_json::to_string_pretty(&file).map_err(|error| {
            AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                format!("cannot encode ban file: {error}"),
            )
        })
    }

    /// Write the list to `path` with mode `0600`, atomically.
    ///
    /// The bytes go to a sibling `.tmp` file first, then a rename replaces the
    /// target. `path` becomes this list's recorded path.
    pub fn save(&mut self, path: &Path) -> Result<(), AuthError> {
        let json = self.to_json()?;
        let tmp = sibling_tmp(path);
        if let Err(error) = write_private(&tmp, json.as_bytes()) {
            let _ = fs::remove_file(&tmp);
            return Err(error);
        }
        if let Err(error) = fs::rename(&tmp, path) {
            let _ = fs::remove_file(&tmp);
            return Err(write_error(&error));
        }
        self.path = Some(path.to_path_buf());
        Ok(())
    }

    /// Prune entries expired at `now`, then write the list atomically.
    ///
    /// Production callers use this instead of [`Self::save`] so a write also
    /// removes dead records. A no-op rewrite of a live list is unchanged.
    pub fn save_at(&mut self, path: &Path, now: u64) -> Result<(), AuthError> {
        self.prune_expired(now);
        self.save(path)
    }
}

/// Fold an IPv4-mapped IPv6 address back to IPv4.
fn canonical_ip(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(v6) => v6.to_ipv4_mapped().map_or(IpAddr::V6(v6), IpAddr::V4),
        other => other,
    }
}

/// Normalized text used as the IP-ban map key.
fn canonical_ip_text(ip: IpAddr) -> String {
    canonical_ip(ip).to_string()
}

/// Trim and canonicalize an operator-supplied IP address.
///
/// `::ffff:1.2.3.4` and ` 1.2.3.4 ` both normalize to `1.2.3.4`; a malformed
/// address is [`codes::BAN_IP_INVALID`].
pub fn normalize_ip(raw: &str) -> Result<String, AuthError> {
    let trimmed = raw.trim();
    let ip: IpAddr = trimmed.parse().map_err(|_| {
        AuthError::new(
            codes::BAN_IP_INVALID,
            format!("invalid IP address {trimmed:?}"),
        )
    })?;
    Ok(canonical_ip_text(ip))
}

/// Parse a ban duration (`30m`, `24h`, `7d`, `never`) into an absolute Unix
/// expiry at `now`. `None` means permanent.
///
/// Whole units only and non-zero, case-insensitive `never`; an unknown suffix,
/// a missing amount, or an overflow is [`codes::BAN_DURATION_INVALID`]. This is
/// the one parser behind both the offline `--for` option and served `ban_ip`,
/// so the two paths cannot drift.
pub fn parse_ban_duration(raw: &str, now: u64) -> Result<Option<u64>, AuthError> {
    let invalid = |message: String| AuthError::new(codes::BAN_DURATION_INVALID, message);
    let trimmed = raw.trim();
    if trimmed.eq_ignore_ascii_case("never") {
        return Ok(None);
    }
    let (number, seconds_per_unit) = if let Some(number) = trimmed.strip_suffix('m') {
        (number, 60_u64)
    } else if let Some(number) = trimmed.strip_suffix('h') {
        (number, 60_u64 * 60)
    } else if let Some(number) = trimmed.strip_suffix('d') {
        (number, 60_u64 * 60 * 24)
    } else {
        return Err(invalid(format!(
            "duration must be 30m, 24h, 7d, or never; got {trimmed:?}"
        )));
    };
    let amount: u64 = number
        .parse()
        .map_err(|_| invalid(format!("duration has no numeric amount: {trimmed:?}")))?;
    if amount == 0 {
        return Err(invalid("duration must be greater than zero".to_string()));
    }
    let delta = amount
        .checked_mul(seconds_per_unit)
        .ok_or_else(|| invalid("duration is too large".to_string()))?;
    let expires_at = now
        .checked_add(delta)
        .ok_or_else(|| invalid("duration expiry overflows the clock".to_string()))?;
    Ok(Some(expires_at))
}

/// Validate an operator reason before it is stored.
fn validate_reason(reason: &str) -> Result<(), AuthError> {
    let trimmed = reason.trim();
    if trimmed.is_empty() {
        return Err(AuthError::new(
            codes::ACCOUNT_FILE_INVALID,
            "ban reason must not be empty",
        ));
    }
    if trimmed.chars().count() > MAX_REASON_CHARS {
        return Err(AuthError::new(
            codes::ACCOUNT_FILE_INVALID,
            format!("ban reason is longer than {MAX_REASON_CHARS} characters"),
        ));
    }
    Ok(())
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

fn write_error(error: &io::Error) -> AuthError {
    AuthError::new(
        codes::ACCOUNT_FILE_UNREADABLE,
        format!("cannot write ban file: {error}"),
    )
}

/// Create (or truncate) `path` at mode `0600` and write `bytes`.
#[cfg(unix)]
fn write_private(path: &Path, bytes: &[u8]) -> Result<(), AuthError> {
    use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};

    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true).mode(0o600);
    let mut file = options.open(path).map_err(|error| write_error(&error))?;
    // `mode` only applies on creation; force it for a leftover file too.
    file.set_permissions(fs::Permissions::from_mode(0o600))
        .map_err(|error| write_error(&error))?;
    file.write_all(bytes).map_err(|error| write_error(&error))?;
    file.sync_all().map_err(|error| write_error(&error))?;
    Ok(())
}

/// Non-Unix builds have no mode bits to set.
#[cfg(not(unix))]
fn write_private(path: &Path, bytes: &[u8]) -> Result<(), AuthError> {
    let mut file = fs::File::create(path).map_err(|error| write_error(&error))?;
    file.write_all(bytes).map_err(|error| write_error(&error))?;
    file.sync_all().map_err(|error| write_error(&error))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(value: &str) -> AccountId {
        AccountId::parse(value).expect("valid account id")
    }

    fn entry(account: &str, reason: &str, created_at: u64) -> BanEntry {
        BanEntry {
            expires_at: None,
            account_id: id(account),
            reason: reason.to_owned(),
            created_at,
        }
    }

    fn list_with(entries: &[BanEntry]) -> BanList {
        let mut list = BanList::default();
        for entry in entries {
            list.insert(entry.clone()).expect("insert");
        }
        list
    }

    fn temp_dir(label: &str) -> PathBuf {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|elapsed| elapsed.as_nanos())
            .unwrap_or(0);
        let dir = std::env::temp_dir().join(format!(
            "townsmith-auth-bans-{label}-{}-{unique}",
            std::process::id()
        ));
        fs::create_dir_all(&dir).expect("temp dir");
        dir
    }

    #[test]
    fn legacy_file_without_expiry_resaves_byte_identically() {
        let text = r#"{"format_version":1,"bans":[{"account_id":"local:abc","reason":"r","created_at":10}]}"#;
        let list = BanList::parse(text).expect("legacy file");
        assert_eq!(list.len(), 1);
        assert!(list.iter().next().expect("entry").expires_at.is_none());
        // `skip_serializing_if` keeps the absent field absent.
        let rendered = list.to_json().expect("serialize");
        assert!(!rendered.contains("expires_at"), "{rendered}");
        let reparsed = BanList::parse(&rendered).expect("reparse");
        assert_eq!(reparsed.len(), 1);
        assert_eq!(
            reparsed.iter().next().expect("entry").created_at,
            10,
            "the legacy fields survive the round-trip"
        );
    }

    #[test]
    fn insert_at_rejects_a_past_expiry_and_accepts_a_future_one() {
        let mut list = BanList::default();
        let mut past = entry("local:abc", "r", 10);
        past.expires_at = Some(10);
        assert!(list.insert_at(past, 10).is_err());
        assert!(list.is_empty());

        let mut future = entry("local:abc", "r", 10);
        future.expires_at = Some(70);
        list.insert_at(future, 10).expect("future expiry");
        assert_eq!(list.len(), 1);
    }

    #[test]
    fn is_banned_honours_expiry_and_prune_removes_only_expired() {
        let now = 1_000;
        let mut alive = entry("local:abc", "r", 10);
        alive.expires_at = Some(now + 60);
        let mut dead = entry("local:def", "r", 10);
        dead.expires_at = Some(now);
        let permanent = entry("local:ghi", "r", 10);
        let mut list = list_with(&[alive, dead, permanent]);

        assert!(list.is_banned(&id("local:abc"), now));
        assert!(!list.is_banned(&id("local:def"), now));
        assert!(list.is_banned(&id("local:ghi"), now));
        // Raw membership still sees the expired record until it is pruned.
        assert!(list.contains(&id("local:def")));

        let removed = list.prune_expired(now);
        assert_eq!(removed.accounts, vec![id("local:def")]);
        assert!(removed.ips.is_empty());
        assert_eq!(list.len(), 2);
        assert!(!list.contains(&id("local:def")));
        assert!(list.prune_expired(now).is_empty());
    }

    #[test]
    fn ip_bans_round_trip_and_normalize_mapped_addresses() {
        let now = 1_000;
        let mut list = BanList::default();
        let ip = list
            .insert_ip_at(
                "  ::ffff:203.0.113.7 ",
                IpBanRecord {
                    reason: "connection flood".to_string(),
                    created_at_unix: 10,
                    expires_at_unix: Some(now + 60),
                },
                now,
            )
            .expect("insert normalized IP ban");
        assert_eq!(ip, "203.0.113.7");
        assert!(list.is_ip_banned("203.0.113.7".parse().expect("v4"), now));
        assert!(list.is_ip_banned("::ffff:203.0.113.7".parse().expect("mapped v6"), now));
        assert!(!list.is_ip_banned("203.0.113.8".parse().expect("other"), now));
        assert!(list.contains_ip("::ffff:203.0.113.7"));
        assert_eq!(list.ip_len(), 1);
        assert!(list.is_empty(), "IP bans do not inflate the identity count");

        let json = list.to_json().expect("encode");
        assert!(json.contains("\"ip_bans\""), "{json}");
        assert!(json.contains("\"203.0.113.7\""), "{json}");
        let parsed = BanList::parse(&json).expect("parse");
        assert_eq!(parsed.ip_len(), 1);
        assert_eq!(parsed.to_json().expect("re-encode"), json);

        assert_eq!(
            list.insert_ip_at(
                "::ffff:203.0.113.7",
                IpBanRecord {
                    reason: "again".to_string(),
                    created_at_unix: 10,
                    expires_at_unix: None,
                },
                now,
            )
            .expect_err("duplicate")
            .code(),
            codes::ACCOUNT_FILE_INVALID
        );
        let invalid = BanList::default()
            .insert_ip_at(
                "not an ip",
                IpBanRecord {
                    reason: "x".to_string(),
                    created_at_unix: 1,
                    expires_at_unix: None,
                },
                now,
            )
            .expect_err("invalid address");
        assert_eq!(invalid.code(), codes::BAN_IP_INVALID);

        assert!(list.remove_ip("::ffff:203.0.113.7"));
        assert!(!list.remove_ip("203.0.113.7"));
        assert_eq!(list.ip_len(), 0);
    }

    #[test]
    fn ip_ban_expiry_blocks_until_expired_then_prune_removes_it() {
        let now = 1_000;
        let mut list = BanList::default();
        list.insert_ip_at(
            "198.51.100.9",
            IpBanRecord {
                reason: "expiring".to_string(),
                created_at_unix: 10,
                expires_at_unix: Some(now),
            },
            now - 1,
        )
        .expect("insert past expiry at an earlier clock");
        let ip = "198.51.100.9".parse().expect("ip");
        assert!(
            !list.is_ip_banned(ip, now),
            "at the expiry instant the ban no longer blocks"
        );
        assert!(list.contains_ip("198.51.100.9"), "read never mutates");
        assert_eq!(list.ip_len(), 1);

        let removed = list.prune_expired(now);
        assert_eq!(removed.ips, vec!["198.51.100.9".to_string()]);
        assert!(removed.accounts.is_empty());
        assert!(!list.contains_ip("198.51.100.9"));
    }

    #[test]
    fn permanent_ip_ban_never_expires() {
        let mut list = BanList::default();
        list.insert_ip_at(
            "2001:db8::1",
            IpBanRecord {
                reason: "permanent".to_string(),
                created_at_unix: 10,
                expires_at_unix: None,
            },
            10,
        )
        .expect("insert");
        let ip = "2001:db8::1".parse().expect("v6");
        assert!(list.is_ip_banned(ip, u64::MAX));
        assert!(list.prune_expired(u64::MAX).is_empty());
        assert!(list.contains_ip("2001:db8::1"));
    }

    #[test]
    fn legacy_file_without_ip_bans_saves_byte_identically() {
        let dir = temp_dir("legacy-ip");
        let path = dir.join("bans.json");
        // Canonical pretty output of the pre-IP format, including the optional
        // expiry absent.
        let legacy = "{\n  \"format_version\": 1,\n  \"bans\": [\n    {\n      \"account_id\": \"local:abc\",\n      \"reason\": \"r\",\n      \"created_at\": 10\n    }\n  ]\n}";
        fs::write(&path, legacy).expect("write legacy file");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).expect("mode");
        }
        let mut list = BanList::load(&path).expect("load legacy file");
        assert_eq!(list.ip_len(), 0);
        list.save(&path).expect("no-op rewrite");
        assert_eq!(
            fs::read_to_string(&path).expect("read"),
            legacy,
            "a file with no IP bans keeps its exact bytes"
        );
        fs::remove_dir_all(&dir).expect("cleanup");
    }

    #[test]
    fn load_at_prunes_expired_identity_and_ip_entries() {
        let dir = temp_dir("prune-load");
        let path = dir.join("bans.json");
        let text = r#"{
          "format_version": 1,
          "bans": [
            {"account_id":"local:dead","reason":"old","created_at":1,"expires_at":50}
          ],
          "ip_bans": {
            "198.51.100.1": {"reason":"old","created_at_unix":1,"expires_at_unix":50}
          }
        }"#;
        fs::write(&path, text).expect("write fixture");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).expect("mode");
        }
        let list = BanList::load_at(&path, 50).expect("load and prune");
        assert_eq!(list.len(), 0);
        assert_eq!(list.ip_len(), 0);
        assert!(list.is_empty_all());

        let live = BanList::load_at(&path, 49).expect("load before expiry");
        assert_eq!(live.len(), 1);
        assert_eq!(live.ip_len(), 1);
        fs::remove_dir_all(&dir).expect("cleanup");
    }

    #[test]
    fn load_rejects_group_or_other_access() {
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;

            let dir = temp_dir("mode");
            let path = dir.join("bans.json");
            list_with(&[entry("local:aaaa1111", "griefing spawn", 1_796_000_000)])
                .save(&path)
                .expect("save");

            fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).expect("mode");
            // Some filesystems (overlay/network mounts) ignore chmod; skip
            // rather than fail falsely when the mode was not applied.
            let mode = fs::metadata(&path).expect("stat").permissions().mode() & 0o777;
            if mode & 0o077 == 0 {
                return;
            }
            let error = BanList::load(&path).expect_err("insecure ban file");
            assert_eq!(error.code(), codes::BAN_FILE_INSECURE);

            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).expect("mode");
            let loaded = BanList::load(&path).expect("private ban file loads");
            assert_eq!(loaded.len(), 1);
        }
    }

    #[test]
    fn round_trips_through_json_and_the_file() {
        let dir = temp_dir("roundtrip");
        let path = dir.join("bans.json");
        let mut list = list_with(&[
            entry("local:aaaa1111", "griefing spawn", 1_796_000_000),
            entry("steam:76561198000000000", "operator ban", 1_796_000_100),
        ]);

        let json = list.to_json().expect("encode");
        let parsed = BanList::parse(&json).expect("parse");
        assert_eq!(parsed.len(), 2);
        assert!(parsed.contains(&id("local:aaaa1111")));
        assert!(!parsed.contains(&id("local:bbbb2222")));
        assert_eq!(
            parsed.iter().next().map(|entry| entry.reason.as_str()),
            Some("griefing spawn"),
            "stable account-id order"
        );

        list.save(&path).expect("save");
        let loaded = BanList::load(&path).expect("load");
        assert_eq!(loaded.len(), 2);
        assert_eq!(loaded.path(), Some(path.as_path()));
        assert_eq!(loaded.to_json().expect("encode"), json);

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            // Some filesystems (overlay/network mounts) ignore chmod; only
            // assert the mode when the filesystem actually honors it.
            let probe = dir.join("probe");
            fs::write(&probe, b"probe").expect("probe");
            fs::set_permissions(&probe, fs::Permissions::from_mode(0o644)).expect("probe mode");
            let honors = fs::metadata(&probe)
                .expect("stat probe")
                .permissions()
                .mode()
                & 0o777
                == 0o644;
            if honors {
                let mode = fs::metadata(&path).expect("stat").permissions().mode() & 0o777;
                assert_eq!(mode, 0o600, "ban file must be saved 0600");
            }
        }

        assert!(!dir.join("bans.json.tmp").exists(), "temp file is renamed");
        fs::remove_dir_all(&dir).expect("cleanup");
    }

    #[test]
    fn rejects_duplicates_unknown_fields_and_bad_versions() {
        let duplicate = r#"{"format_version":1,"bans":[
            {"account_id":"local:aaaa1111","reason":"first","created_at":1},
            {"account_id":"local:aaaa1111","reason":"second","created_at":2}
        ]}"#;
        let error = BanList::parse(duplicate).expect_err("duplicate");
        assert_eq!(error.code(), codes::ACCOUNT_FILE_INVALID);

        let unknown_file_field = r#"{"format_version":1,"bans":[],"expires_at":1}"#;
        let error = BanList::parse(unknown_file_field).expect_err("unknown file field");
        assert_eq!(error.code(), codes::ACCOUNT_FILE_INVALID);

        let unknown_entry_field = r#"{"format_version":1,"bans":[{"account_id":"local:aaaa1111","reason":"x","created_at":1,"created_by":"admin"}]}"#;
        let error = BanList::parse(unknown_entry_field).expect_err("unknown entry field");
        assert_eq!(error.code(), codes::ACCOUNT_FILE_INVALID);

        let bad_version = r#"{"format_version":2,"bans":[]}"#;
        assert_eq!(
            BanList::parse(bad_version).expect_err("version").code(),
            codes::ACCOUNT_FILE_VERSION
        );

        let bad_id =
            r#"{"format_version":1,"bans":[{"account_id":"admin","reason":"x","created_at":1}]}"#;
        assert_eq!(
            BanList::parse(bad_id).expect_err("id").code(),
            codes::ACCOUNT_FILE_INVALID,
            "a non-namespaced id must fail the whole load"
        );

        let mut list = list_with(&[entry("local:aaaa1111", "first", 1)]);
        assert_eq!(
            list.insert(entry("local:aaaa1111", "second", 2))
                .expect_err("duplicate insert")
                .code(),
            codes::ACCOUNT_FILE_INVALID
        );
        assert_eq!(list.len(), 1, "a rejected insert leaves the entry alone");
    }

    #[test]
    fn rejects_empty_and_oversized_reasons() {
        for reason in ["", "   ", &"r".repeat(MAX_REASON_CHARS + 1)] {
            let error = BanList::default()
                .insert(entry("local:aaaa1111", reason, 1))
                .expect_err("bad reason");
            assert_eq!(
                error.code(),
                codes::ACCOUNT_FILE_INVALID,
                "reason {reason:?}"
            );
        }
        let mut list = BanList::default();
        list.insert(entry("local:aaaa1111", &"r".repeat(MAX_REASON_CHARS), 1))
            .expect("the limit itself is accepted");
        assert_eq!(list.len(), 1);
    }

    #[test]
    fn load_or_default_tolerates_a_missing_file_but_not_a_bad_one() {
        let dir = temp_dir("missing-default");
        let path = dir.join("bans.json");
        let list = BanList::load_or_default(&path).expect("missing file is an empty list");
        assert!(list.is_empty());
        assert_eq!(list.path(), Some(path.as_path()));
        assert!(!path.exists(), "loading never creates the file");

        let mut list = list;
        list.insert(entry("local:aaaa1111", "first ban", 1))
            .expect("insert");
        list.save(&path).expect("save");
        assert_eq!(
            BanList::load_or_default(&path)
                .expect("existing file")
                .len(),
            1
        );

        fs::write(&path, b"not json").expect("corrupt file");
        assert_eq!(
            BanList::load_or_default(&path)
                .expect_err("corrupt file fails closed")
                .code(),
            codes::ACCOUNT_FILE_INVALID
        );
        fs::remove_dir_all(&dir).expect("cleanup");
    }

    #[test]
    fn page_orders_identity_before_ip_and_reports_truncation() {
        let now = 1_000;
        let mut list = list_with(&[
            entry("local:cccc3333", "third", 3),
            entry("local:aaaa1111", "first", 1),
            entry("local:bbbb2222", "second", 2),
        ]);
        list.insert_ip_at(
            "203.0.113.9",
            IpBanRecord {
                reason: "ip nine".to_string(),
                created_at_unix: 9,
                expires_at_unix: None,
            },
            now,
        )
        .expect("insert ip");
        list.insert_ip_at(
            "203.0.113.2",
            IpBanRecord {
                reason: "ip two".to_string(),
                created_at_unix: 2,
                expires_at_unix: Some(now + 60),
            },
            now,
        )
        .expect("insert ip");

        let page = list.page(4);
        assert_eq!(
            page.entries
                .iter()
                .map(|entry| entry.account_id.to_string())
                .collect::<Vec<_>>(),
            vec!["local:aaaa1111", "local:bbbb2222", "local:cccc3333"],
            "identity bans keep account-id order and come first"
        );
        assert_eq!(
            page.ip_entries
                .iter()
                .map(|(ip, _)| ip.as_str())
                .collect::<Vec<_>>(),
            vec!["203.0.113.2"],
            "IP bans follow identity bans in address order"
        );
        assert!(page.truncated, "the second IP ban does not fit");

        let page = list.page(5);
        assert_eq!(page.entries.len(), 3);
        assert_eq!(
            page.ip_entries
                .iter()
                .map(|(ip, _)| ip.as_str())
                .collect::<Vec<_>>(),
            vec!["203.0.113.2", "203.0.113.9"]
        );
        assert!(!page.truncated);

        let empty = list.page(0);
        assert!(empty.entries.is_empty());
        assert!(empty.ip_entries.is_empty());
        assert!(empty.truncated, "a zero page hides installed records");

        let nothing = BanList::default().page(50);
        assert!(!nothing.truncated);
        assert!(nothing.entries.is_empty() && nothing.ip_entries.is_empty());
    }

    #[test]
    fn page_honours_the_served_default_of_fifty() {
        let mut list = BanList::default();
        for index in 0..60_u32 {
            list.insert(entry(&format!("local:{index:08x}"), "r", 1))
                .expect("insert");
        }
        let page = list.page(BAN_LIST_PAGE_SIZE);
        assert_eq!(page.entries.len(), BAN_LIST_PAGE_SIZE);
        assert!(page.ip_entries.is_empty());
        assert!(page.truncated);
    }

    #[test]
    fn duration_parser_accepts_the_documented_forms_only() {
        let now = 1_796_000_000;
        assert_eq!(parse_ban_duration("30m", now), Ok(Some(now + 1_800)));
        assert_eq!(parse_ban_duration("24h", now), Ok(Some(now + 86_400)));
        assert_eq!(parse_ban_duration("7d", now), Ok(Some(now + 604_800)));
        assert_eq!(parse_ban_duration(" NEVER ", now), Ok(None));
        for raw in ["", "0m", "30", "30s", "abc", "-1h", "1.5h"] {
            let error = parse_ban_duration(raw, now).expect_err("invalid duration");
            assert_eq!(error.code(), codes::BAN_DURATION_INVALID, "{raw:?}");
        }
        assert_eq!(
            parse_ban_duration("18446744073709551615d", now)
                .expect_err("overflow")
                .code(),
            codes::BAN_DURATION_INVALID
        );
    }

    #[test]
    fn remove_reports_whether_the_account_was_banned() {
        let mut list = list_with(&[entry("local:aaaa1111", "reason", 1)]);
        assert!(list.remove(&id("local:aaaa1111")));
        assert!(!list.remove(&id("local:aaaa1111")));
        assert!(!list.contains(&id("local:aaaa1111")));
        assert!(list.is_empty());

        let dir = temp_dir("missing");
        let missing = dir.join("missing.json");
        assert_eq!(
            BanList::load(&missing).expect_err("missing").code(),
            codes::ACCOUNT_FILE_UNREADABLE
        );
        fs::remove_dir_all(&dir).expect("cleanup");
    }
}
