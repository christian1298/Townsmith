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
//!     },
//!     "192.0.2.0/24": {
//!       "reason": "datacenter range",
//!       "created_at_unix": 1796000000
//!     }
//!   }
//! }
//! ```
//!
//! `ip_bans` is additive in format v1: a file without it is an identity-only
//! list, and a rewrite with no IP bans omits the key, so legacy files stay
//! byte-identical. Every key is a network: a bare IPv4/IPv6 address is
//! normalized to a host route (`/32` or `/128`) internally and serialized
//! without the suffix, while a range keeps canonical `address/prefix` text.
//! IPv4-mapped IPv6 addresses (`::ffff:203.0.113.7`) and mapped ranges
//! (`::ffff:192.0.2.0/120`) are normalized to IPv4 on insert and on load, and
//! surrounding whitespace is trimmed.
//!
//! # CIDR ranges
//!
//! A range is rejected with [`codes::BAN_CIDR_INVALID`] unless the host bits
//! are zero, the prefix length fits the address family, and the prefix is not
//! wider than `/8` for IPv4 or `/16` for IPv6. Host routes use the same
//! matching path as ranges: a peer matches when it is inside the network and
//! the record has not expired. Overlapping ranges are allowed; a peer is
//! denied if any active record covers it, independent of insertion order.
//!
//! Exact and range records are separate keys. Removing an exact host
//! (`--ban-remove-ip 192.0.2.5`) does not remove a covering range
//! (`192.0.2.0/24`), and removing that range does not remove exact hosts
//! inside it. Operators remove each key they want gone.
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
//! - Identity and IP bans are independent. An IP ban (exact host or range)
//!   blocks a connection from a covered address before any credential is
//!   checked; an identity ban is checked only after a password or token
//!   verifies.
//! - Expired entries are dropped when a list is loaded with an injected clock
//!   ([`BanList::load_at`]) and pruned again before a write
//!   ([`BanList::save_at`]). Lookups never mutate the list.
//! - The denial is the same generic `auth.banned` for a covered address and an
//!   exact ban. No response reveals whether or why the peer matched a record.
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
//! served default. Only the stored fields are exposed, including the optional
//! operator `created_by` actor id (never a secret); nothing else is leaked.
//!
//! # Created-by attribution
//!
//! `created_by` is optional metadata on both identity and IP ban records. A
//! served Admin command records the session's authenticated account id (or the
//! stable [`ADMIN_CREATED_BY`] role marker if a harness has no account), and
//! the offline CLI records [`CLI_CREATED_BY`]. The field is trimmed, bounded
//! to [`MAX_CREATED_BY_CHARS`] printable ASCII characters, and rejected when
//! empty or invalid, matching `reason` validation. Files written before the
//! field existed still load unchanged and re-save without it; new records
//! always carry an explicit actor.
//!
//! This module is the file half only; it has no sockets and no protocol
//! shapes.

use std::collections::BTreeMap;
use std::fmt;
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

/// Maximum accepted `created_by` actor identifier length in ASCII characters.
pub const MAX_CREATED_BY_CHARS: usize = 128;

/// Explicit actor marker recorded for bans issued through the offline CLI.
pub const CLI_CREATED_BY: &str = "cli";

/// Stable actor marker for a served Admin command when the session has no
/// authenticated account id (for example a harness that seeds only a role).
pub const ADMIN_CREATED_BY: &str = "admin";

/// Default bound on one served `list_bans` page, across both ban kinds.
///
/// Identity bans come first, then IP bans, each in stable key order, so the
/// page is deterministic and small enough for one frame.
pub const BAN_LIST_PAGE_SIZE: usize = 50;
/// Widest IPv4 network accepted as a ban (`/8`).
pub const MIN_IPV4_PREFIX_LEN: u8 = 8;

/// Widest IPv6 network accepted as a ban (`/16`).
pub const MIN_IPV6_PREFIX_LEN: u8 = 16;

/// The IPv6 prefix at or above which an IPv4-mapped network folds to IPv4.
const IPV4_MAPPED_PREFIX_LEN: u8 = 96;

/// One IP ban key: a canonical IPv4/IPv6 network.
///
/// A single address is stored as its host route (`/32` or `/128`), so exact
/// hosts and CIDR ranges share one matching path. The invariant is that
/// `address` has every host bit clear.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct IpBanNetwork {
    address: IpAddr,
    prefix_len: u8,
}

impl IpBanNetwork {
    /// Parse an operator-supplied address or CIDR range.
    ///
    /// A bare address becomes a host route. IPv4-mapped IPv6 input folds to
    /// IPv4 (`::ffff:192.0.2.0/120` becomes `192.0.2.0/24`). A malformed
    /// address is [`codes::BAN_IP_INVALID`]; a bad mask, set host bits, or a
    /// prefix wider than the documented minimum is
    /// [`codes::BAN_CIDR_INVALID`].
    pub fn parse(raw: &str) -> Result<Self, AuthError> {
        let trimmed = raw.trim();
        let (address_text, prefix_text) = match trimmed.split_once('/') {
            Some((address, prefix)) => (address, Some(prefix)),
            None => (trimmed, None),
        };
        let parsed: IpAddr = address_text.parse().map_err(|_| {
            AuthError::new(
                codes::BAN_IP_INVALID,
                format!("invalid IP address {address_text:?}"),
            )
        })?;
        let bits = address_bits(&parsed);
        let prefix_len = match prefix_text {
            None => bits,
            Some(text) => text
                .parse::<u8>()
                .map_err(|_| cidr_invalid(format!("invalid CIDR prefix length {text:?}")))?,
        };
        if prefix_len > bits {
            return Err(cidr_invalid(format!(
                "CIDR prefix /{prefix_len} exceeds the {bits}-bit address family"
            )));
        }
        if !host_bits_are_zero(&parsed, prefix_len) {
            return Err(cidr_invalid(format!(
                "CIDR {trimmed:?} has host bits set; use the network address instead"
            )));
        }

        // Fold IPv4-mapped IPv6 to IPv4 only when the whole mapped prefix can
        // be represented, matching how a single mapped address normalizes.
        if let IpAddr::V6(v6) = parsed {
            if v6.to_ipv4_mapped().is_some() {
                if prefix_len < IPV4_MAPPED_PREFIX_LEN {
                    return Err(cidr_invalid(format!(
                        "IPv4-mapped CIDR {trimmed:?} is wider than /{IPV4_MAPPED_PREFIX_LEN}; use native IPv6 syntax"
                    )));
                }
                let prefix_len = prefix_len - IPV4_MAPPED_PREFIX_LEN;
                check_minimum_prefix(prefix_len, IpAddr::V4(v6.to_ipv4_mapped().expect("mapped")))?;
                return Ok(Self {
                    address: canonical_ip(parsed),
                    prefix_len,
                });
            }
        }
        check_minimum_prefix(prefix_len, parsed)?;
        Ok(Self {
            address: parsed,
            prefix_len,
        })
    }

    /// The canonical network base address.
    #[must_use]
    pub const fn address(self) -> IpAddr {
        self.address
    }

    /// The prefix length (`32`/`128` for an exact host).
    #[must_use]
    pub const fn prefix_len(self) -> u8 {
        self.prefix_len
    }

    /// True when this key is an exact host route.
    #[must_use]
    pub fn is_host(self) -> bool {
        self.prefix_len == address_bits(&self.address)
    }

    /// True when `ip` lies inside this network.
    ///
    /// An IPv4-mapped IPv6 peer is folded to IPv4 first, so it matches an
    /// IPv4 range and an IPv4 host route.
    #[must_use]
    pub fn contains(self, ip: IpAddr) -> bool {
        match (self.address, canonical_ip(ip)) {
            (IpAddr::V4(network), IpAddr::V4(peer)) => {
                let mask = ipv4_mask(self.prefix_len);
                u32::from(peer) & mask == u32::from(network)
            }
            (IpAddr::V6(network), IpAddr::V6(peer)) => {
                let mask = ipv6_mask(self.prefix_len);
                u128::from(peer) & mask == u128::from(network)
            }
            _ => false,
        }
    }
}

impl fmt::Display for IpBanNetwork {
    /// Host routes print as a bare address; ranges print `address/prefix`.
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.is_host() {
            write!(formatter, "{}", self.address)
        } else {
            write!(formatter, "{}/{}", self.address, self.prefix_len)
        }
    }
}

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
    /// Optional acting admin/account/session identity, or [`CLI_CREATED_BY`].
    ///
    /// Additive: absent in legacy files and omitted on serialization when
    /// `None`, so an untouched pre-attribution file keeps its exact bytes.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub created_by: Option<String>,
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
    /// Optional acting admin/account/session identity, or [`CLI_CREATED_BY`].
    ///
    /// Additive: absent in legacy files and omitted on serialization when
    /// `None`, so an untouched pre-attribution file keeps its exact bytes.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub created_by: Option<String>,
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
    /// Additive in ban format v1: an old file without it has no actor.
    #[serde(default)]
    created_by: Option<String>,
}

/// One decoded IP ban record.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawIpBanRecord {
    reason: String,
    created_at_unix: u64,
    #[serde(default)]
    expires_at_unix: Option<u64>,
    /// Additive in ban format v1: an old file without it has no actor.
    #[serde(default)]
    created_by: Option<String>,
}

/// Account ids and IP keys removed by one prune.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PrunedBans {
    /// Expired identity bans in account-id order.
    pub accounts: Vec<AccountId>,
    /// Expired IP bans as normalized network keys in canonical order.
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
    ip_bans: BTreeMap<IpBanNetwork, IpBanRecord>,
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
                created_by: raw_entry.created_by,
            })?;
        }
        for (raw_ip, raw_record) in raw.ip_bans {
            let network = IpBanNetwork::parse(&raw_ip)?;
            validate_reason(&raw_record.reason)?;
            let record = IpBanRecord {
                reason: raw_record.reason,
                created_at_unix: raw_record.created_at_unix,
                expires_at_unix: raw_record.expires_at_unix,
                created_by: normalize_created_by(raw_record.created_by)?,
            };
            if list.ip_bans.insert(network, record).is_some() {
                return Err(AuthError::new(
                    codes::ACCOUNT_FILE_INVALID,
                    format!("duplicate ban for network {network}"),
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

    /// Insert one ban, rejecting duplicates, invalid reasons or `created_by`,
    /// and an expiry that is not strictly after `now`.
    pub fn insert_at(&mut self, mut entry: BanEntry, now: u64) -> Result<(), AuthError> {
        validate_reason(&entry.reason)?;
        entry.created_by = normalize_created_by(entry.created_by)?;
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

    /// Insert one IP ban (address or CIDR range), normalizing the network and
    /// rejecting duplicates, invalid reasons or `created_by`, and an expiry
    /// that is not strictly after `now`.
    ///
    /// Returns the normalized key text (`address` for a host route,
    /// `address/prefix` for a range).
    pub fn insert_ip_at(
        &mut self,
        ip: &str,
        mut record: IpBanRecord,
        now: u64,
    ) -> Result<String, AuthError> {
        let network = IpBanNetwork::parse(ip)?;
        validate_reason(&record.reason)?;
        record.created_by = normalize_created_by(record.created_by)?;
        if record
            .expires_at_unix
            .is_some_and(|expires_at| expires_at <= now)
        {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                "IP ban expiry must be in the future",
            ));
        }
        if self.ip_bans.contains_key(&network) {
            return Err(AuthError::new(
                codes::ACCOUNT_FILE_INVALID,
                format!("duplicate ban for network {network}"),
            ));
        }
        self.ip_bans.insert(network, record);
        Ok(network.to_string())
    }

    /// Remove one exact IP/network key, normalizing the input first.
    ///
    /// This is exact-key removal, not containment: removing `192.0.2.5` does
    /// not remove `192.0.2.0/24`, and removing the range does not remove hosts
    /// inside it. A malformed address is not a ban: it returns `false` without
    /// touching the list, so an operator typo cannot rewrite the file.
    pub fn remove_ip(&mut self, ip: &str) -> bool {
        IpBanNetwork::parse(ip)
            .ok()
            .is_some_and(|network| self.ip_bans.remove(&network).is_some())
    }

    /// True when `ip` names an exact stored key, expired or not.
    ///
    /// A range does not contain its hosts for this lookup; use
    /// [`Self::is_ip_banned`] for containment.
    #[must_use]
    pub fn contains_ip(&self, ip: &str) -> bool {
        IpBanNetwork::parse(ip)
            .ok()
            .is_some_and(|network| self.ip_bans.contains_key(&network))
    }

    /// The stored record for `ip`, if the address has one (expired or not).
    #[must_use]
    pub fn record_for_ip(&self, ip: &str) -> Option<&IpBanRecord> {
        IpBanNetwork::parse(ip)
            .ok()
            .and_then(|key| self.ip_bans.get(&key))
    }

    /// True when `ip` is covered by an active record at `now`.
    ///
    /// Exact hosts and ranges share this path. The address is canonicalized
    /// the same way as on insert, so an IPv4-mapped IPv6 peer matches its IPv4
    /// record. Overlapping records are allowed: the peer is denied when any
    /// active record contains it, independent of insertion order. An entry
    /// whose `expires_at_unix` is at or before `now` no longer blocks.
    #[must_use]
    pub fn is_ip_banned(&self, ip: IpAddr, now: u64) -> bool {
        self.ip_bans.iter().any(|(network, record)| {
            record
                .expires_at_unix
                .is_none_or(|expires_at| expires_at > now)
                && network.contains(ip)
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
            .map(|(network, _)| network.to_string())
            .collect();
        let expired: Vec<IpBanNetwork> = self
            .ip_bans
            .iter()
            .filter(|(_, record)| {
                record
                    .expires_at_unix
                    .is_some_and(|expires_at| expires_at <= now)
            })
            .map(|(network, _)| *network)
            .collect();
        for network in &expired {
            self.ip_bans.remove(network);
        }
        PrunedBans { accounts, ips }
    }

    /// Number of identity bans.
    #[must_use]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Number of IP bans, exact hosts and ranges together.
    #[must_use]
    pub fn ip_len(&self) -> usize {
        self.ip_bans.len()
    }

    /// Number of IP bans that are CIDR ranges rather than exact hosts.
    #[must_use]
    pub fn ip_range_len(&self) -> usize {
        self.ip_bans
            .keys()
            .filter(|network| !network.is_host())
            .count()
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

    /// IP bans in stable canonical-network order.
    pub fn ip_iter(&self) -> impl Iterator<Item = (&IpBanNetwork, &IpBanRecord)> {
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
            .map(|(ip, record)| (ip.to_string(), record.clone()))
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
            // Host routes serialize as a bare address so a legacy single-IP
            // file keeps its exact keys; ranges add the `/prefix` suffix.
            ip_bans: self
                .ip_bans
                .iter()
                .map(|(network, record)| (network.to_string(), record.clone()))
                .collect(),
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

/// Bit width of an address family.
const fn address_bits(ip: &IpAddr) -> u8 {
    match ip {
        IpAddr::V4(_) => 32,
        IpAddr::V6(_) => 128,
    }
}

/// A CIDR error with its stable code.
fn cidr_invalid(message: impl Into<String>) -> AuthError {
    AuthError::new(codes::BAN_CIDR_INVALID, message)
}

/// Reject a prefix wider than the documented per-family minimum.
fn check_minimum_prefix(prefix_len: u8, address: IpAddr) -> Result<(), AuthError> {
    let (minimum, family) = match canonical_ip(address) {
        IpAddr::V4(_) => (MIN_IPV4_PREFIX_LEN, "IPv4"),
        IpAddr::V6(_) => (MIN_IPV6_PREFIX_LEN, "IPv6"),
    };
    if prefix_len < minimum {
        return Err(cidr_invalid(format!(
            "{family} CIDR prefix /{prefix_len} is wider than the supported minimum /{minimum}"
        )));
    }
    Ok(())
}

/// True when every bit below `prefix_len` is clear.
fn host_bits_are_zero(address: &IpAddr, prefix_len: u8) -> bool {
    match address {
        IpAddr::V4(v4) => u32::from(*v4) & !ipv4_mask(prefix_len) == 0,
        IpAddr::V6(v6) => u128::from(*v6) & !ipv6_mask(prefix_len) == 0,
    }
}

/// IPv4 network mask for a validated prefix length (`0..=32`).
fn ipv4_mask(prefix_len: u8) -> u32 {
    if prefix_len == 0 {
        0
    } else {
        u32::MAX << (32 - u32::from(prefix_len))
    }
}

/// IPv6 network mask for a validated prefix length (`0..=128`).
fn ipv6_mask(prefix_len: u8) -> u128 {
    if prefix_len == 0 {
        0
    } else {
        u128::MAX << (128 - u32::from(prefix_len))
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

/// Trim and validate optional `created_by` attribution before it is stored.
///
/// `None` stays `None`. A present value is trimmed, must be 1..=
/// [`MAX_CREATED_BY_CHARS`] printable ASCII characters with no whitespace, and
/// is rejected with [`codes::ACCOUNT_FILE_INVALID`] otherwise.
fn normalize_created_by(created_by: Option<String>) -> Result<Option<String>, AuthError> {
    let Some(raw) = created_by else {
        return Ok(None);
    };
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(AuthError::new(
            codes::ACCOUNT_FILE_INVALID,
            "ban created_by must not be empty",
        ));
    }
    if trimmed.chars().count() > MAX_CREATED_BY_CHARS {
        return Err(AuthError::new(
            codes::ACCOUNT_FILE_INVALID,
            format!("ban created_by is longer than {MAX_CREATED_BY_CHARS} characters"),
        ));
    }
    if trimmed
        .chars()
        .any(|character| !character.is_ascii_graphic())
    {
        return Err(AuthError::new(
            codes::ACCOUNT_FILE_INVALID,
            "ban created_by must contain only printable ASCII characters without whitespace",
        ));
    }
    Ok(Some(trimmed.to_string()))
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
            created_by: None,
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
        let entry = list.iter().next().expect("entry");
        assert!(entry.expires_at.is_none());
        assert!(entry.created_by.is_none());
        // `skip_serializing_if` keeps the absent fields absent.
        let rendered = list.to_json().expect("serialize");
        assert!(!rendered.contains("expires_at"), "{rendered}");
        assert!(!rendered.contains("created_by"), "{rendered}");
        let reparsed = BanList::parse(&rendered).expect("reparse");
        assert_eq!(reparsed.len(), 1);
        assert_eq!(
            reparsed.iter().next().expect("entry").created_at,
            10,
            "the legacy fields survive the round-trip"
        );
    }

    #[test]
    fn legacy_file_without_created_by_round_trips_without_adding_it() {
        let legacy = "{\n  \"format_version\": 1,\n  \"bans\": [\n    {\n      \"account_id\": \"local:abc\",\n      \"reason\": \"r\",\n      \"created_at\": 10\n    }\n  ],\n  \"ip_bans\": {\n    \"203.0.113.7\": {\n      \"reason\": \"ip r\",\n      \"created_at_unix\": 11\n    }\n  }\n}";
        let list = BanList::parse(legacy).expect("legacy file");
        assert_eq!(list.len(), 1);
        assert_eq!(list.ip_len(), 1);
        assert!(list.iter().next().expect("entry").created_by.is_none());
        assert!(list
            .record_for_ip("203.0.113.7")
            .expect("ip entry")
            .created_by
            .is_none());
        assert_eq!(
            list.to_json().expect("serialize"),
            legacy,
            "an untouched pre-attribution file stays byte-identical"
        );
    }

    #[test]
    fn created_by_persists_for_identity_and_ip_bans() {
        let dir = temp_dir("created-by");
        let path = dir.join("bans.json");
        let now = 1_000;
        let mut list = BanList::default();
        let mut identity = entry("local:aaaa1111", "attributed", 10);
        identity.created_by = Some("  local:admin0001  ".to_string());
        list.insert_at(identity, now).expect("insert identity");
        list.insert_ip_at(
            "203.0.113.7",
            IpBanRecord {
                reason: "attributed ip".to_string(),
                created_at_unix: 10,
                expires_at_unix: None,
                created_by: Some("local:admin0001".to_string()),
            },
            now,
        )
        .expect("insert ip");

        assert_eq!(
            list.iter().next().expect("identity").created_by.as_deref(),
            Some("local:admin0001"),
            "stored created_by is trimmed"
        );
        let json = list.to_json().expect("encode");
        assert!(
            json.contains("\"created_by\": \"local:admin0001\""),
            "{json}"
        );
        let parsed = BanList::parse(&json).expect("parse");
        assert_eq!(
            parsed
                .iter()
                .next()
                .expect("identity")
                .created_by
                .as_deref(),
            Some("local:admin0001")
        );
        assert_eq!(
            parsed
                .record_for_ip("203.0.113.7")
                .expect("ip")
                .created_by
                .as_deref(),
            Some("local:admin0001")
        );

        list.save(&path).expect("save");
        let loaded = BanList::load(&path).expect("load");
        assert_eq!(
            loaded
                .iter()
                .next()
                .expect("identity")
                .created_by
                .as_deref(),
            Some("local:admin0001")
        );
        assert_eq!(
            loaded
                .record_for_ip("203.0.113.7")
                .expect("ip")
                .created_by
                .as_deref(),
            Some("local:admin0001")
        );
        assert_eq!(loaded.to_json().expect("re-encode"), json);
        fs::remove_dir_all(&dir).expect("cleanup");
    }

    #[test]
    fn created_by_keeps_expiry_and_removal_semantics() {
        let now = 1_000;
        let mut list = BanList::default();
        let mut identity = entry("local:aaaa1111", "expiring", 10);
        identity.expires_at = Some(now);
        identity.created_by = Some("cli".to_string());
        list.insert_at(identity, now - 1).expect("insert identity");
        list.insert_ip_at(
            "198.51.100.9",
            IpBanRecord {
                reason: "expiring ip".to_string(),
                created_at_unix: 10,
                expires_at_unix: Some(now),
                created_by: Some("cli".to_string()),
            },
            now - 1,
        )
        .expect("insert ip");
        assert!(!list.is_banned(&id("local:aaaa1111"), now));
        assert!(!list.is_ip_banned("198.51.100.9".parse().expect("ip"), now));
        let pruned = list.prune_expired(now);
        assert_eq!(pruned.accounts, vec![id("local:aaaa1111")]);
        assert_eq!(pruned.ips, vec!["198.51.100.9".to_string()]);
        assert!(list.is_empty_all());

        let mut identity = entry("local:bbbb2222", "live", 10);
        identity.created_by = Some("local:admin0001".to_string());
        list.insert_at(identity, now).expect("insert identity");
        list.insert_ip_at(
            "203.0.113.7",
            IpBanRecord {
                reason: "live ip".to_string(),
                created_at_unix: 10,
                expires_at_unix: None,
                created_by: Some("local:admin0001".to_string()),
            },
            now,
        )
        .expect("insert ip");
        assert!(list.remove(&id("local:bbbb2222")));
        assert!(list.remove_ip("203.0.113.7"));
        assert!(list.is_empty_all());
    }

    #[test]
    fn rejects_empty_invalid_and_oversized_created_by() {
        let too_long = "a".repeat(MAX_CREATED_BY_CHARS + 1);
        for raw in [
            "",
            "   ",
            "admin actor",
            "bad\nactor",
            "caf\u{e9}",
            too_long.as_str(),
        ] {
            let mut identity = entry("local:aaaa1111", "r", 1);
            identity.created_by = Some(raw.to_string());
            let error = BanList::default()
                .insert(identity)
                .expect_err("bad identity created_by");
            assert_eq!(error.code(), codes::ACCOUNT_FILE_INVALID, "{raw:?}");

            let error = BanList::default()
                .insert_ip_at(
                    "203.0.113.7",
                    IpBanRecord {
                        reason: "r".to_string(),
                        created_at_unix: 1,
                        expires_at_unix: None,
                        created_by: Some(raw.to_string()),
                    },
                    1,
                )
                .expect_err("bad ip created_by");
            assert_eq!(error.code(), codes::ACCOUNT_FILE_INVALID, "{raw:?}");
        }

        let mut identity = entry("local:aaaa1111", "r", 1);
        identity.created_by = Some("a".repeat(MAX_CREATED_BY_CHARS));
        BanList::default()
            .insert(identity)
            .expect("the created_by limit itself is accepted");
        let parsed = BanList::parse(
            r#"{"format_version":1,"bans":[{"account_id":"local:aaaa1111","reason":"r","created_at":1,"created_by":"local:admin0001"}]}"#,
        )
        .expect("explicit created_by parses");
        assert_eq!(
            parsed.iter().next().expect("entry").created_by.as_deref(),
            Some("local:admin0001")
        );
        for fixture in [
            r#"{"format_version":1,"bans":[{"account_id":"local:aaaa1111","reason":"r","created_at":1,"created_by":1}]}"#,
            r#"{"format_version":1,"bans":[{"account_id":"local:aaaa1111","reason":"r","created_at":1,"created_by":"bad actor"}]}"#,
            r#"{"format_version":1,"bans":[],"ip_bans":{"203.0.113.7":{"reason":"r","created_at_unix":1,"created_by":"bad\nactor"}}}"#,
        ] {
            assert_eq!(
                BanList::parse(fixture)
                    .expect_err("invalid created_by fixture")
                    .code(),
                codes::ACCOUNT_FILE_INVALID,
                "{fixture}"
            );
        }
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
                    created_by: None,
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
                    created_by: None,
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
                    created_by: None,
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
                created_by: None,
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
                created_by: None,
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

        let unknown_entry_field = r#"{"format_version":1,"bans":[{"account_id":"local:aaaa1111","reason":"x","created_at":1,"role":"admin"}]}"#;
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

    fn network(raw: &str) -> IpBanNetwork {
        IpBanNetwork::parse(raw).unwrap_or_else(|error| panic!("{raw}: {error}"))
    }

    #[test]
    fn cidr_parse_normalizes_host_routes_ranges_and_mapped_input() {
        for (raw, expected) in [
            ("192.0.2.7", "192.0.2.7"),
            (" 192.0.2.0/24 ", "192.0.2.0/24"),
            ("2001:db8::1", "2001:db8::1"),
            ("2001:db8::/32", "2001:db8::/32"),
            ("0.0.0.0/8", "0.0.0.0/8"),
            ("::/16", "::/16"),
            ("::ffff:192.0.2.7", "192.0.2.7"),
            ("::ffff:192.0.2.0/120", "192.0.2.0/24"),
        ] {
            let parsed = network(raw);
            assert_eq!(parsed.to_string(), expected, "raw {raw:?}");
            assert_eq!(
                parsed.is_host(),
                !expected.contains('/'),
                "host-route flag for {raw:?}"
            );
        }
        assert_eq!(network("192.0.2.7").prefix_len(), 32);
        assert_eq!(network("2001:db8::1").prefix_len(), 128);
        assert_eq!(network("192.0.2.0/24").prefix_len(), 24);
        assert_eq!(network("2001:db8::/32").prefix_len(), 32);
    }

    #[test]
    fn cidr_matches_first_last_and_just_outside_for_both_families() {
        let v4 = network("192.0.2.0/24");
        for inside in ["192.0.2.0", "192.0.2.1", "192.0.2.254", "192.0.2.255"] {
            assert!(v4.contains(inside.parse().expect("v4")), "{inside}");
        }
        for outside in ["192.0.1.255", "192.0.3.0", "203.0.113.7"] {
            assert!(!v4.contains(outside.parse().expect("v4")), "{outside}");
        }
        // An IPv4-mapped peer follows the same folded path as a v4 exact ban.
        assert!(v4.contains("::ffff:192.0.2.200".parse().expect("mapped")));
        let mapped = network("::ffff:192.0.2.0/120");
        assert!(mapped.contains("192.0.2.255".parse().expect("v4")));
        assert!(mapped.contains("::ffff:192.0.2.255".parse().expect("mapped")));

        let v6 = network("2001:db8::/32");
        for inside in [
            "2001:db8::",
            "2001:db8::1",
            "2001:db8:ffff:ffff:ffff:ffff:ffff:ffff",
        ] {
            assert!(v6.contains(inside.parse().expect("v6")), "{inside}");
        }
        for outside in [
            "2001:db7:ffff:ffff:ffff:ffff:ffff:ffff",
            "2001:db7::",
            "2001:db9::",
        ] {
            assert!(!v6.contains(outside.parse().expect("v6")), "{outside}");
        }
    }

    #[test]
    fn cidr_rejects_bad_masks_host_bits_and_oversized_ranges() {
        for raw in [
            "192.0.2.0/33",
            "2001:db8::/129",
            "192.0.2.0/7",
            "2001:db8::/15",
            "192.0.2.5/24",
            "2001:db8::1/32",
            "192.0.2.0/abc",
            "192.0.2.0/",
            "192.0.2.0/24/8",
            "::ffff:192.0.2.0/95",
        ] {
            assert_eq!(
                IpBanNetwork::parse(raw).expect_err(raw).code(),
                codes::BAN_CIDR_INVALID,
                "raw {raw:?}"
            );
        }
        assert_eq!(
            IpBanNetwork::parse("not-an-ip/24")
                .expect_err("bad address")
                .code(),
            codes::BAN_IP_INVALID
        );
        assert_eq!(
            IpBanNetwork::parse("192.0.2.0/24")
                .expect("valid range")
                .to_string(),
            "192.0.2.0/24",
            "the boundary prefixes themselves are accepted"
        );
        assert_eq!(
            IpBanNetwork::parse("0.0.0.0/8")
                .expect("exactly the widest v4")
                .to_string(),
            "0.0.0.0/8"
        );
        assert_eq!(
            IpBanNetwork::parse("::/16")
                .expect("exactly the widest v6")
                .to_string(),
            "::/16"
        );
    }

    #[test]
    fn ban_file_load_rejects_a_malformed_range() {
        let text = r#"{
          "format_version": 1,
          "bans": [],
          "ip_bans": {
            "192.0.2.5/24": {"reason":"bad","created_at_unix":1}
          }
        }"#;
        assert_eq!(
            BanList::parse(text).expect_err("host bits").code(),
            codes::BAN_CIDR_INVALID
        );
    }

    #[test]
    fn cidr_expiry_blocks_until_expired_then_prune_removes_it() {
        let now = 1_000;
        let mut list = BanList::default();
        list.insert_ip_at(
            "192.0.2.0/24",
            IpBanRecord {
                reason: "expiring range".to_string(),
                created_at_unix: 10,
                expires_at_unix: Some(now),
                created_by: None,
            },
            now - 1,
        )
        .expect("insert past expiry at an earlier clock");
        let ip = "192.0.2.7".parse().expect("ip");
        assert!(!list.is_ip_banned(ip, now));
        assert!(list.contains_ip("192.0.2.0/24"), "read never mutates");
        assert_eq!(list.ip_len(), 1);

        let removed = list.prune_expired(now);
        assert_eq!(removed.ips, vec!["192.0.2.0/24".to_string()]);
        assert!(!list.contains_ip("192.0.2.0/24"));
        assert_eq!(list.ip_range_len(), 0);

        list.insert_ip_at(
            "2001:db8::/32",
            IpBanRecord {
                reason: "permanent range".to_string(),
                created_at_unix: 10,
                expires_at_unix: None,
                created_by: None,
            },
            now,
        )
        .expect("insert permanent range");
        assert!(list.is_ip_banned("2001:db8::1".parse().expect("v6"), u64::MAX));
        assert!(list.prune_expired(u64::MAX).is_empty());
        assert_eq!(list.ip_range_len(), 1);
    }

    #[test]
    fn exact_and_range_removal_are_independent() {
        let now = 100;
        let exact = "192.0.2.5";
        let range = "192.0.2.0/24";
        let record = |reason: &str| IpBanRecord {
            reason: reason.to_string(),
            created_at_unix: 10,
            expires_at_unix: None,
            created_by: None,
        };
        let mut list = BanList::default();
        list.insert_ip_at(exact, record("exact"), now)
            .expect("exact");
        list.insert_ip_at(range, record("range"), now)
            .expect("range");

        // Removing the host leaves the covering range active.
        assert!(list.remove_ip("192.0.2.5"));
        assert!(!list.contains_ip("192.0.2.5"));
        assert!(list.is_ip_banned("192.0.2.5".parse().expect("ip"), now));
        assert!(list.is_ip_banned("192.0.2.6".parse().expect("ip"), now));
        assert!(list.remove_ip("192.0.2.0/24"));
        assert!(!list.is_ip_banned("192.0.2.6".parse().expect("ip"), now));

        // Removing the range leaves an exact host inside it active.
        let mut list = BanList::default();
        list.insert_ip_at(range, record("range"), now)
            .expect("range");
        list.insert_ip_at(exact, record("exact"), now)
            .expect("exact");
        assert!(list.remove_ip("192.0.2.0/24"));
        assert!(list.is_ip_banned("192.0.2.5".parse().expect("ip"), now));
        assert!(!list.is_ip_banned("192.0.2.6".parse().expect("ip"), now));
        assert!(list.contains_ip("192.0.2.5"));
    }

    #[test]
    fn overlapping_ranges_are_deterministic_and_order_independent() {
        let now = 100;
        let raw = [
            ("10.0.0.0/8", "wide"),
            ("10.1.0.0/16", "middle"),
            ("10.1.0.0/24", "narrow"),
            ("10.1.2.3", "exact"),
        ];
        let build = |order: [usize; 4]| {
            let mut list = BanList::default();
            for index in order {
                let (network, reason) = raw[index];
                list.insert_ip_at(
                    network,
                    IpBanRecord {
                        reason: reason.to_string(),
                        created_at_unix: 10,
                        expires_at_unix: None,
                        created_by: None,
                    },
                    now,
                )
                .expect("insert");
            }
            list
        };
        let forward = build([0, 1, 2, 3]);
        let reverse = build([3, 2, 1, 0]);
        for address in ["10.0.0.1", "10.1.2.3", "10.1.99.1", "10.255.255.255"] {
            let ip = address.parse().expect("ip");
            assert!(forward.is_ip_banned(ip, now), "{address}");
            assert!(reverse.is_ip_banned(ip, now), "{address}");
        }
        assert!(!forward.is_ip_banned("11.0.0.1".parse().expect("ip"), now));
        assert!(!reverse.is_ip_banned("11.0.0.1".parse().expect("ip"), now));
        assert_eq!(
            forward.to_json().expect("forward json"),
            reverse.to_json().expect("reverse json"),
            "serialization is canonical regardless of insertion order"
        );
        assert_eq!(forward.ip_len(), 4);
        assert_eq!(forward.ip_range_len(), 3);
    }

    #[test]
    fn cidr_bans_round_trip_through_json_and_the_file() {
        let dir = temp_dir("cidr-roundtrip");
        let path = dir.join("bans.json");
        let now = 1_000;
        let mut list = BanList::default();
        for (raw, reason) in [
            ("192.0.2.0/24", "v4 range"),
            ("198.51.100.7", "v4 exact"),
            ("2001:db8::/32", "v6 range"),
        ] {
            list.insert_ip_at(
                raw,
                IpBanRecord {
                    reason: reason.to_string(),
                    created_at_unix: 10,
                    expires_at_unix: None,
                    created_by: None,
                },
                now,
            )
            .expect("insert");
        }
        let json = list.to_json().expect("encode");
        assert!(json.contains("\"192.0.2.0/24\""), "{json}");
        assert!(json.contains("\"198.51.100.7\""), "{json}");
        assert!(json.contains("\"2001:db8::/32\""), "{json}");
        assert!(
            !json.contains("198.51.100.7/32"),
            "a host route serializes without /32: {json}"
        );

        list.save(&path).expect("save");
        let loaded = BanList::load(&path).expect("load");
        assert_eq!(loaded.ip_len(), 3);
        assert_eq!(loaded.ip_range_len(), 2);
        assert!(loaded.is_ip_banned("192.0.2.42".parse().expect("ip"), now));
        assert!(loaded.is_ip_banned("2001:db8:1::1".parse().expect("v6"), now));
        assert!(!loaded.is_ip_banned("198.51.100.8".parse().expect("ip"), now));
        assert_eq!(loaded.to_json().expect("re-encode"), json);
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
                created_by: None,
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
                created_by: None,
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
