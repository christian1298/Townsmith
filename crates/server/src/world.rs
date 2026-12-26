//! First authoritative command executor on protocol v1.
//!
//! [`ServerWorld`] owns the mutable server state shared by every connection:
//! the clock, static population counters, the treasury, the road store, the
//! time vote, and the online roster. Per-connection state (handshake, role,
//! reconnect window, interest viewport, rate bucket, audit ring) lives in a
//! [`SessionState`] table keyed by a process-local connection id. The legacy
//! single-session methods ([`ServerWorld::apply`] and
//! [`ServerWorld::apply_all`]) keep operating on a default session slot, so a
//! one-connection world behaves exactly as before.
//!
//! Persistence lives in [`crate::save`] and is opt-in: one world to one JSON
//! file, with atomic writes and a single `.bak` rotation. The executor itself
//! has no authentication, rollback, terrain sampling, or wall-clock loop. Time
//! advances only through `time_control` (`step`) or an explicit
//! [`ServerWorld::advance_day`] call, so transcripts are deterministic.
//!
//! Interest filtering v0 is a **per-session viewport**: [`ClientCommand::SetInterest`]
//! stores a centre and radius that narrow [`ServerMessage::Snapshot`] and add a
//! bounded [`ServerMessage::InterestView`] road list. It never mutates the
//! simulation, never advances the tick, and is excluded from
//! [`ServerWorld::checksum`].

use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::thread;

use core_blueprint::{
    activate_with_dependencies, estimate_material_cost, inspect_archive,
    load_tsbp_with_dependency_issues, load_tsbp_with_dependency_provider_issues, verify_activated,
    ActivatedEntry, ActivationDefinition, ActivationPackage, ActiveRegistry, BlueprintLibrary,
    BlueprintLibraryError, DependencyKind, LibraryIndex, LibraryPackage, MaterialPrice,
    MaterialPriceTable, SavedPackage,
};
use core_city::construction::{
    first_construction_payment, settle_first_installment, ConstructionError, ConstructionStore,
};
use core_city::content_registry::{ContentRegistryKind, ContentRegistryManifest};
use core_city::economy::{Economy, EconomyTick, DAY_SECONDS, STARTING_BALANCE};
use core_city::industry::IndustryStore;
use core_city::placement::{
    normalize_rotation, validate_placement, Placement, PlacementError, PlacementRequest,
    PlacementStore, PLACEMENT_GAP_M,
};
use core_city::player::{PlayerId, PlayerRegistry};
use core_city::policy::{policy_placement_denial, DistrictPolicyError, DistrictPolicyStore};
use core_city::progression::AgeState;
use core_city::road::{RoadError, RoadRequest, RoadSegment, RoadStore};
use core_city::settlement::{
    Settlement, SettlementPermission, SettlementRequest, SettlementRole, SettlementStore,
};
use core_city::settlement_tax::{resolve_settlement_tax, SettlementTaxSite};
use core_city::structure_age_error;
use core_city::{EditBatchError, PlacedBlueprintEdit, VoxelEdit, VoxelEditError};
use core_voxel::coords::VOXEL_SIZE_M;
use core_voxel::MaterialId;

use crate::auth::accounts::{AccountId, AccountRole};
use crate::auth::token::SessionFamily;

use crate::auth::AuthState;
use crate::protocol::{
    configure_stream, decode_client_command, frame_to_io, normalize_blueprint_hash, read_frame,
    read_json_frame, session_id_for_seed, validate_hello, validate_interest,
    validate_move_building, validate_move_buildings, validate_place_blueprint, validate_road,
    validate_set_road_width, validate_set_workshop_recipe, validate_tax_rates, write_json_frame,
    AuditLogEntry, BlueprintLockView, BuildingView, ChatEntry, ClientCommand, FrameError,
    MoveBuildingRequest, MoveBuildingsEntry, PlacementEditOp, PlacementEditView, PlacementView,
    PlayerView, Rejection, RoadView, ServerMessage, SessionConfig, SettlementMemberView,
    SettlementView, TimeAction, CHAT_LOG_CAPACITY, DEFAULT_INTEREST_RADIUS_M, LOOPBACK_SEED,
    MAX_CHAT_CHARS, MAX_INTEREST_BUILDINGS, MAX_INTEREST_ROADS, PLACEMENT_EDITS_PAGE_CAP,
    PLAYER_LIST_PAGE_CAP, PROTOCOL_VERSION, SESSION_IO_TIMEOUT, SETTLEMENT_LIST_PAGE_CAP,
};

/// Fixed road width for v0 placement commands.
pub const WORLD_ROAD_WIDTH_M: u8 = 6;

/// Fallback building footprint radius used by synthetic building records.
///
/// A render hint only: placement-backed records report half their larger
/// footprint side, and only the no-placement fixture uses this constant.
pub const INTEREST_BUILDING_RADIUS_M: f32 = 8.0;

/// Spacing between synthetic building centres, in metres.
pub const INTEREST_BUILDING_SPACING_M: f32 = 64.0;

/// Buildings per synthetic grid row.
pub const INTEREST_BUILDING_COLUMNS: u64 = 16;

/// Longest road a single `place_road` command may add, in cells.
pub const MAX_WORLD_ROAD_LENGTH: i32 = 512;

/// Placeholder flat ground height used for road validation.
///
/// The server has no terrain yet. This is above `WATER_LEVEL_M` (24 m) and
/// constant, so only geometry, bounds, and length rules can fail.
pub const PLACEHOLDER_GROUND_M: u16 = 40;

/// Crew slots in a server-created construction store.
///
/// Matches [`ConstructionStore::default`], so a server placement and a bridge
/// placement start the same site state.
pub const SERVER_CONSTRUCTION_CREW_CAPACITY: u16 = 4;

/// Material litres in a server-created construction store.
///
/// Matches [`ConstructionStore::default`].
pub const SERVER_CONSTRUCTION_MATERIALS_STOCK: u64 = 1_000_000;

/// Deterministic client commands exchanged by the authority loopback.
pub const AUTHORITY_COMMANDS: u64 = 6;

/// Application frames exchanged in both directions by the authority loopback.
pub const AUTHORITY_FRAMES: u64 = 12;

/// Client commands exchanged by the interest loopback.
pub const INTEREST_COMMANDS: u64 = 8;

/// Application frames exchanged in both directions by the interest loopback.
///
/// Eight commands yield twelve responses: `set_interest` answers with a
/// `snapshot` plus an `interest_view`.
pub const INTEREST_FRAMES: u64 = 20;

/// Sessions exercised by the role/rate-limit loopback (viewer, mayor, admin).
pub const ROLES_SESSIONS: u64 = 3;

/// Maximum audit entries retained per session.
pub const AUDIT_CAPACITY: usize = 256;

/// Entries returned by `audit_log` when the client omits `limit`.
pub const AUDIT_DEFAULT_LIMIT: usize = 64;

/// Longest accepted `audit_log` tag filter, in ASCII characters.
pub const AUDIT_TAG_FILTER_MAX_LEN: usize = 32;

/// Longest accepted `audit_log` role filter, in ASCII characters.
pub const AUDIT_ROLE_FILTER_MAX_LEN: usize = 16;

/// Advisory blueprint lock lease, in authoritative ticks.
///
/// A lock is live while `world.tick < expires_tick` and is dropped lazily at
/// the start of every lock/placement operation or on an economy tick advance.
pub const DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS: u64 = 300;

/// Smallest accepted blueprint lock lease, in ticks.
pub const MIN_BLUEPRINT_LOCK_LEASE_TICKS: u64 = 1;

/// Largest accepted blueprint lock lease, in ticks.
pub const MAX_BLUEPRINT_LOCK_LEASE_TICKS: u64 = 3_600;

/// Audit code recorded for an accepted command.
pub const AUDIT_ACCEPTED: &str = "ok";
/// Audit code for an accepted authenticated logout (D-041).
pub const AUDIT_LOGOUT: &str = "auth.logout";
/// Audit tag recorded for an accepted authenticated join (D-041).
pub const AUDIT_JOIN_TAG: &str = "auth_join";
/// Audit code for an accepted authenticated join (D-041).
pub const AUDIT_JOIN: &str = "auth.joined";
/// Audit tag recorded on the issuing Admin's ring for a targeted kick (D-041).
pub const AUDIT_KICK_TAG: &str = "auth_kick";
/// Audit code for an accepted targeted kick (D-041).
pub const AUDIT_KICK: &str = "auth.kicked";

/// Audit code for an Admin force-unlock of another player's advisory lock.
pub const AUDIT_UNLOCK_FORCED: &str = "blueprint.unlock_forced";

/// Whether an audit code records an accepted command.
#[must_use]
pub fn audit_code_accepted(code: &'static str) -> bool {
    code == AUDIT_ACCEPTED
        || code == AUDIT_UNLOCK_FORCED
        || code == AUDIT_LOGOUT
        || code == AUDIT_KICK
        || code == AUDIT_JOIN
}

/// Sustained command rate, in credits per authoritative second.
///
/// The rate is nominal: v0 has no wall-clock loop, so virtual time comes from
/// the authoritative tick and the monotonic command counter.
pub const RATE_CREDITS_PER_SECOND: u64 = 20;

/// Token-bucket burst size, in credits.
pub const RATE_BURST_CREDITS: u64 = 40;

/// Virtual milliseconds granted per authoritative tick (one nominal second).
pub const RATE_TICK_MS: u64 = 1_000;

/// Virtual milliseconds granted per applied command (a nominal 100 commands/s).
pub const RATE_COMMAND_MS: u64 = 10;

/// Thousandths of a credit; one command costs [`RATE_CREDIT_MILLI`].
const RATE_CREDIT_MILLI: u64 = 1_000;

/// One credit per second is one thousandth of a credit per millisecond.
const RATE_MILLI_CREDITS_PER_MS: u64 = RATE_CREDITS_PER_SECOND;

/// Authoritative ticks a disconnected session stays resumable.
///
/// The window is measured in ticks, never wall-clock time: a server with no
/// running simulation loop keeps the window open until the tick advances.
pub const RESUME_GRACE_TICKS: u64 = 300;

/// Fresh `hello` attempts allowed while a resume window is open before the
/// stale window is abandoned.
pub const MAX_HELLO_RESUME_ATTEMPTS: u32 = 3;

/// Stable executor error codes. These are wire/API contracts; do not rename.
pub mod codes {
    /// A non-hello command arrived before an accepted `hello`.
    pub const NOT_HELLO: &str = "not_hello";
    /// The command is not permitted for the session's role.
    pub const FORBIDDEN: &str = "role.forbidden";
    /// The deterministic command token bucket is empty.
    pub const RATE_LIMITED: &str = "rate.limited";
    /// A time action the executor does not support (speed controls).
    pub const TIME_INVALID_ACTION: &str = "time.invalid_action";
    /// Another online session already uses this player name.
    pub const PLAYER_NAME_DUPLICATE: &str = "player_name.duplicate";
    /// A player name cannot be resolved to exactly one registry identity.
    pub const PLAYER_IDENTITY: &str = "player.identity";
    /// The resume token is empty, unknown, or does not match this world.
    pub const RESUME_UNKNOWN: &str = "resume.unknown";
    /// `last_tick` is ahead of the authoritative tick.
    pub const RESUME_STALE: &str = "resume.stale";
    /// The reconnect grace window has passed.
    pub const RESUME_EXPIRED: &str = "resume.expired";
    /// A session is already active; `resume` cannot run twice.
    pub const RESUME_DUPLICATE: &str = "resume.duplicate";
    /// A fresh `hello` was sent while a disconnected session can still resume.
    pub const HELLO_RESUMABLE: &str = "hello.resumable";
    /// Road endpoints do not share an axis.
    pub const ROAD_NOT_AXIS_ALIGNED: &str = "road.not_axis_aligned";
    /// An identical road already exists.
    pub const ROAD_DUPLICATE: &str = "road.duplicate";
    /// A collinear road shares more than one cell with this one.
    pub const ROAD_OVERLAP: &str = "road.overlap";
    /// The road store is full.
    pub const ROAD_STORE_FULL: &str = "road.store_full";
    /// Road ids are exhausted.
    pub const ROAD_ID_EXHAUSTED: &str = "road.id_exhausted";
    /// A store-level rejection not covered by a narrower code.
    pub const ROAD_REJECTED: &str = "road.rejected";
    /// Time-vote commands are unavailable in the transport-only session.
    pub const VOTE_UNAVAILABLE: &str = "vote.unavailable";
    /// A settlement placement needs an authenticated player identity.
    pub const SETTLEMENT_IDENTITY: &str = "settlement.identity";
    /// The settlement containing the placement has no owner.
    pub const SETTLEMENT_UNOWNED: &str = "settlement.unowned";
    /// The player is a member but lacks [`SettlementPermission::BUILD`].
    pub const SETTLEMENT_FORBIDDEN: &str = "settlement.forbidden";
    /// The player is not a member of the settlement containing the placement.
    pub const SETTLEMENT_NOT_MEMBER: &str = "settlement.not_member";
    /// The settlement store belongs to a different world seed.
    pub const SETTLEMENT_SEED_MISMATCH: &str = "settlement.seed_mismatch";
    /// A settlement command carried an unknown or disallowed role.
    pub const SETTLEMENT_ROLE_INVALID: &str = "settlement.role_invalid";
    /// The settlement already has an owner.
    pub const SETTLEMENT_ALREADY_OWNED: &str = "settlement.already_owned";
    /// The tax rate is outside the supported range.
    pub const SETTLEMENT_TAX_OUT_OF_RANGE: &str = "settlement.tax_out_of_range";
    /// The supplied membership revision is stale.
    pub const SETTLEMENT_REVISION_CONFLICT: &str = "settlement.revision_conflict";
    /// No settlement store exists or the requested id is unknown.
    pub const SETTLEMENT_UNKNOWN: &str = "settlement.unknown";
    /// A transfer recipient is not in the server player registry.
    pub const SETTLEMENT_UNKNOWN_PLAYER: &str = "settlement.unknown_player";
    /// Sending chat needs a stable player identity (hello/resume).
    pub const CHAT_IDENTITY: &str = "chat.identity";
    /// The chat message is empty or whitespace after trimming.
    pub const CHAT_EMPTY: &str = "chat.empty";
    /// The chat message exceeds the character cap.
    pub const CHAT_TOO_LONG: &str = "chat.too_long";
    /// The chat message contains a control character.
    pub const CHAT_INVALID: &str = "chat.invalid";
}

const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

fn fnv_update(mut hash: u64, bytes: &[u8]) -> u64 {
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(FNV_PRIME);
    }
    hash
}

/// Stable checksum of the persisted activation set.
///
/// Entries are already dependency-first and each package's definitions are
/// normalized, so insertion order is part of the identity. Fields are
/// length-prefixed to avoid ambiguous concatenations.
fn activation_checksum(entries: &[ActivatedEntry]) -> u64 {
    let mut hash = FNV_OFFSET;
    for entry in entries {
        for text in [&entry.id, &entry.content_hash] {
            hash = fnv_update(hash, &(text.len() as u64).to_le_bytes());
            hash = fnv_update(hash, text.as_bytes());
        }
        for definition in &entry.definitions {
            for text in [&definition.kind, &definition.id, &definition.content_hash] {
                hash = fnv_update(hash, &(text.len() as u64).to_le_bytes());
                hash = fnv_update(hash, text.as_bytes());
            }
        }
    }
    hash
}

/// 64-bit fingerprint of a command for the D-040 journal.
///
/// It is FNV-1a-64 over `serde_json::to_vec(command)`. `ClientCommand` is a
/// tagged enum of struct variants with no maps, so the derived `Serialize`
/// order is the declaration order and the bytes are canonical for one command
/// value. The fingerprint is an integrity hint, not a signature (D-004).
///
/// Serialization for this type cannot fail (no maps, no custom serializer);
/// the fallback keeps the decision path panic-free if that ever stops being
/// true.
#[must_use]
pub fn canonical_command_checksum(command: &ClientCommand) -> u64 {
    serde_json::to_vec(command).map_or(FNV_OFFSET, |bytes| fnv_update(FNV_OFFSET, &bytes))
}

/// Whether `id` is a D-006 content namespace (`mymod`) or namespaced id
/// (`mymod:pack`): `^[a-z0-9_]+(:[a-z0-9_]+)?$`.
///
/// This mirrors the `ModManifest` id rule, so an active content registry can
/// only list ids a manifest could actually declare.
fn is_valid_content_id(id: &str) -> bool {
    fn valid_part(part: &str) -> bool {
        !part.is_empty()
            && part
                .bytes()
                .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'_')
    }

    match id.split_once(':') {
        None => valid_part(id),
        Some((namespace, pack)) => valid_part(namespace) && valid_part(pack),
    }
}

/// Player role for one protocol v0 session.
///
/// Roles are ordered `Viewer < Mayor < Admin`: a role may issue every command
/// its rank permits. v0 has no accounts or per-player permission storage; the
/// role is assigned by the server process (`--role` on the dev harness) and is
/// **not** authentication.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Default)]
pub enum ClientRole {
    /// Read-only: `hello`, `ping`, `disconnect`, and its own `set_interest`.
    #[default]
    Viewer,
    /// Viewer plus economy and placement commands (`set_tax`, `place_road`,
    /// `place_blueprint`).
    Mayor,
    /// Mayor plus `time_control`.
    Admin,
}

impl ClientRole {
    /// Every role, weakest first.
    pub const ALL: [Self; 3] = [Self::Viewer, Self::Mayor, Self::Admin];

    /// Stable lowercase name used on the wire, in logs, and in `--role`.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Viewer => "viewer",
            Self::Mayor => "mayor",
            Self::Admin => "admin",
        }
    }

    /// Parse a role name (case-insensitive). Unknown names are rejected.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        Self::ALL
            .into_iter()
            .find(|role| role.as_str().eq_ignore_ascii_case(value))
    }

    /// Minimum role required to issue a command `tag`.
    ///
    /// Unknown tags require [`Self::Admin`]: the matrix fails closed so a new
    /// command cannot become open to everyone by omission.
    #[must_use]
    pub fn required_role(tag: &str) -> Self {
        match tag {
            "hello" | "auth_join" | "resume" | "ping" | "chat" | "chat_since" | "logout"
            | "disconnect" | "time_vote" | "set_interest" | "settlement_list" | "player_list"
            | "settlement_at" | "blueprint_locks" | "server_status" | "placement_edits"
            | "content_definition" => Self::Viewer,
            "set_tax"
            | "place_road"
            | "set_road_width"
            | "set_workshop_recipe"
            | "place_blueprint"
            | "move_building"
            | "move_buildings"
            | "edit_placement_voxels"
            | "blueprint_lock"
            | "blueprint_unlock"
            | "found_settlement"
            | "settlement_invite"
            | "settlement_set_role"
            | "settlement_remove_member"
            | "settlement_claim"
            | "settlement_rename"
            | "settlement_transfer"
            | "settlement_set_tax" => Self::Mayor,
            // Time control is admin-only in D-021; unknown tags fail closed.
            // Settlement release is the Q-113 admin override; the per-session
            // audit ring and the bounded journal rollback (D-040) are
            // admin-only because they record or discard authoritative state.
            "time_control"
            | "settlement_release"
            | "audit_log"
            | "journal_rollback_preview"
            | "journal_rollback_apply"
            | "kick" => Self::Admin,
            _ => Self::Admin,
        }
    }

    /// Minimum role for a concrete command. `time_control` (pause, resume,
    /// step) is Admin per D-021; a vote cancel is Admin, while call/yes/no
    /// stay open to every role.
    #[must_use]
    pub fn required_role_for(command: &ClientCommand) -> Self {
        match command {
            ClientCommand::TimeVote {
                action: crate::protocol::VoteAction::Cancel,
                ..
            } => Self::Admin,
            other => Self::required_role(other.tag()),
        }
    }

    /// Whether this role may issue a command that requires `required`.
    #[must_use]
    pub fn allows(self, required: Self) -> bool {
        self >= required
    }
}

/// A server-granted account role is exactly a client role.
///
/// The account file stores the same three names as the executor, so the
/// mapping is total and lossless. Keeping it in one direction means the
/// executor never learns about accounts: the listener resolves the account
/// role once and hands the world a [`ClientRole`].
impl From<AccountRole> for ClientRole {
    fn from(role: AccountRole) -> Self {
        match role {
            AccountRole::Viewer => Self::Viewer,
            AccountRole::Mayor => Self::Mayor,
            AccountRole::Admin => Self::Admin,
        }
    }
}

/// One decided command, captured for the D-040 journal.
///
/// `tick`, `player_id`, and `role` are read **after** [`ServerWorld::evaluate`]
/// so a successful `hello` records the identity it just assigned and every
/// command records the role that authorized it. `player_id` is `0` for a
/// decision taken without a stable identity, matching
/// [`core_city::journal::JournalEntry`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CommandDecision {
    /// Authoritative tick after the command was decided.
    pub tick: u64,
    /// Stable save-local player id at decision time; `0` when unassigned.
    pub player_id: u64,
    /// Role held by the session when the command was decided.
    pub role: ClientRole,
    /// Protocol command tag.
    pub tag: &'static str,
    /// Stable result code from the audit path (`ok`, `role.forbidden`, …).
    pub code: &'static str,
    /// Whether the command mutated state.
    pub accepted: bool,
}

/// Deterministic token bucket for one session.
///
/// Virtual time is measured in milliseconds and comes from the authoritative
/// tick plus a monotonic command counter, never from `Instant`. One credit is
/// [`RATE_CREDIT_MILLI`] milli-credits and every command costs one credit.
#[derive(Debug, Clone)]
struct RateBucket {
    milli_credits: u64,
    clock_ms: u64,
}

impl RateBucket {
    fn full() -> Self {
        Self {
            milli_credits: RATE_BURST_CREDITS * RATE_CREDIT_MILLI,
            clock_ms: 0,
        }
    }

    /// Credits available at `now_ms`, including unapplied replenishment.
    fn credits_milli_at(&self, now_ms: u64) -> u64 {
        let gained = now_ms
            .saturating_sub(self.clock_ms)
            .saturating_mul(RATE_MILLI_CREDITS_PER_MS);
        self.milli_credits
            .saturating_add(gained)
            .min(RATE_BURST_CREDITS * RATE_CREDIT_MILLI)
    }

    /// Apply replenishment up to `now_ms` and remember the new clock.
    fn refill(&mut self, now_ms: u64) {
        if now_ms > self.clock_ms {
            self.milli_credits = self.credits_milli_at(now_ms);
            self.clock_ms = now_ms;
        }
    }

    /// Spend one credit at `now_ms`. Returns false when the bucket is empty;
    /// a failed spend never consumes a partial credit.
    fn try_consume(&mut self, now_ms: u64) -> bool {
        self.refill(now_ms);
        if self.milli_credits >= RATE_CREDIT_MILLI {
            self.milli_credits -= RATE_CREDIT_MILLI;
            true
        } else {
            false
        }
    }
}

/// Whether a command can mutate authoritative world state in read-only content
/// inspection mode (D-035). Read-only queries and session lifecycle commands
/// stay available so an operator or client can inspect the loaded world.
fn command_mutates_read_only_world(command: &ClientCommand) -> bool {
    matches!(
        command,
        ClientCommand::TimeControl { .. }
            | ClientCommand::TimeVote { .. }
            | ClientCommand::SetTax { .. }
            | ClientCommand::PlaceRoad { .. }
            | ClientCommand::SetRoadWidth { .. }
            | ClientCommand::SetWorkshopRecipe { .. }
            | ClientCommand::PlaceBlueprint { .. }
            | ClientCommand::MoveBuilding { .. }
            | ClientCommand::MoveBuildings { .. }
            | ClientCommand::FoundSettlement { .. }
            | ClientCommand::SettlementInvite { .. }
            | ClientCommand::SettlementSetRole { .. }
            | ClientCommand::SettlementRemoveMember { .. }
            | ClientCommand::SettlementClaim { .. }
            | ClientCommand::SettlementRename { .. }
            | ClientCommand::SettlementTransfer { .. }
            | ClientCommand::SettlementSetTax { .. }
            | ClientCommand::SettlementRelease { .. }
            | ClientCommand::BlueprintLock { .. }
            | ClientCommand::BlueprintUnlock { .. }
            | ClientCommand::EditPlacementVoxels { .. }
            | ClientCommand::JournalRollbackApply { .. }
    )
}

/// One entry in the bounded per-session audit ring.
///
/// Accepted commands use [`AUDIT_ACCEPTED`] as their code. The ring is
/// deliberately excluded from [`ServerWorld::checksum`] so the snapshot golden
/// stays a pure function of simulation state.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AuditEntry {
    /// Authoritative tick after the command was evaluated.
    pub tick: u64,
    /// Role the session held when the command arrived.
    pub role: ClientRole,
    /// Command tag, for example `place_road`.
    pub tag: &'static str,
    /// Rejection code, or [`AUDIT_ACCEPTED`].
    pub code: &'static str,
}

impl AuditEntry {
    /// Whether the command was accepted.
    #[must_use]
    pub fn accepted(self) -> bool {
        audit_code_accepted(self.code)
    }
}

fn audit_entry_hash(mut hash: u64, entry: &AuditEntry) -> u64 {
    hash = fnv_update(hash, &entry.tick.to_le_bytes());
    hash = fnv_update(hash, entry.role.as_str().as_bytes());
    hash = fnv_update(hash, &[0x1f]);
    hash = fnv_update(hash, entry.tag.as_bytes());
    hash = fnv_update(hash, &[0x1f]);
    hash = fnv_update(hash, entry.code.as_bytes());
    fnv_update(hash, &[0x1e])
}

/// Trim and validate one `audit_log` filter value.
///
/// Returns the trimmed value on success. A filter must be non-empty, at most
/// `max_len` ASCII bytes, and lowercase ASCII letters, digits, or underscores.
/// Unknown but well-formed values are valid and simply match nothing.
fn audit_filter(value: &str, max_len: usize) -> Option<&str> {
    let trimmed = value.trim();
    let valid = !trimmed.is_empty()
        && trimmed.len() <= max_len
        && trimmed
            .bytes()
            .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'_');
    valid.then_some(trimmed)
}

/// One advisory blueprint edit lock.
///
/// This is process-local intent, not placement ownership: it is not saved, is
/// excluded from [`ServerWorld::checksum`], and is released when the holder's
/// session ends unless the server retains locks across disconnects
/// ([`ServerWorld::retain_locks_on_disconnect`]) or another session for the
/// same player is still online. `player` is a display label snapshot;
/// `player_id` is the stable identity used for authorization.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlueprintLock {
    /// Canonical `blake3:<64 lowercase hex>` package hash.
    pub hash: String,
    /// Stable server-issued holder identity.
    pub player_id: u64,
    /// Holder display-name label at lock time.
    pub player: String,
    /// Authoritative tick of the last accepted lock/refresh.
    pub tick: u64,
    /// First tick at which the lock is expired (`tick >= expires_tick`).
    ///
    /// Computed from the tick the lock/refresh command was evaluated at plus
    /// the world's current lease; a refresh renews it. It is included in the
    /// lock-table checksum but not in the world checksum.
    pub expires_tick: u64,
}

impl BlueprintLock {
    /// Copy of this lock for the wire.
    #[must_use]
    pub fn view(&self) -> BlueprintLockView {
        BlueprintLockView {
            hash: self.hash.clone(),
            player_id: self.player_id,
            player: self.player.clone(),
            tick: self.tick,
            expires_tick: self.expires_tick,
        }
    }
}

/// Voxel edit log for one placed blueprint.
///
/// The log is authoritative process state and is persisted per placement in
/// [`crate::save::ServerSave`] as a versioned record; it stays excluded from
/// [`ServerWorld::checksum`] because the saved placement store already pins
/// the building identity.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlacementEditLog {
    log: PlacedBlueprintEdit,
    revisions: Vec<u32>,
}

impl PlacementEditLog {
    fn new(placement: &Placement) -> Self {
        Self {
            log: PlacedBlueprintEdit::new(placement.id, placement.blueprint_hash.clone(), 0),
            revisions: Vec::new(),
        }
    }

    /// Core edit record, for persistence.
    pub(crate) fn core_log(&self) -> &PlacedBlueprintEdit {
        &self.log
    }

    /// Batch revision of each retained delta, parallel to `core_log().edits`.
    pub(crate) fn revisions(&self) -> &[u32] {
        &self.revisions
    }

    /// Current accepted edit revision.
    ///
    /// Starts at `0` (no accepted batch) and advances once per accepted
    /// `edit_placement_voxels` batch. The interest view copies it per building
    /// so a client can fetch only the deltas it is missing.
    #[must_use]
    pub fn revision(&self) -> u32 {
        self.log.edit_revision
    }

    /// Rebuild a log from an already validated save record.
    pub(crate) fn from_saved(log: PlacedBlueprintEdit, revisions: Vec<u32>) -> Self {
        Self { log, revisions }
    }

    fn checksum_hex(&self) -> String {
        crate::protocol::placement_edit_checksum_hex(self.log.checksum())
    }

    fn push_batch(
        &mut self,
        expected_revision: u32,
        edits: &[PlacementEditOp],
        bounds: [u16; 3],
    ) -> Result<u32, EditBatchError> {
        let voxels: Vec<VoxelEdit> = edits
            .iter()
            .map(|edit| VoxelEdit {
                pos: edit.pos,
                material: edit.material,
            })
            .collect();
        self.log.apply_batch(expected_revision, &voxels, bounds)?;
        let revision = self.log.edit_revision;
        for _ in 0..edits.len() {
            self.revisions.push(revision);
        }
        Ok(revision)
    }

    fn page(&self, after_revision: u32, cap: usize) -> Vec<PlacementEditView> {
        self.log
            .edits
            .iter()
            .zip(self.revisions.iter())
            .filter(|(_, revision)| **revision > after_revision)
            .take(cap)
            .map(|(edit, revision)| PlacementEditView {
                revision: *revision,
                pos: edit.pos,
                material: edit.material,
            })
            .collect()
    }
}

/// In-memory reconnect record for a disconnected session.
///
/// The record is deliberately excluded from [`ServerWorld::checksum`] and is
/// not written to [`crate::save::ServerSave`]. Reconnect is process-local; a
/// loaded world always starts with no resumable session.
#[derive(Debug, Clone, PartialEq, Eq)]
struct ResumeWindow {
    /// Last authoritative tick at which `resume` is still accepted.
    deadline_tick: u64,
    /// Player name from the disconnected session, restored on resume.
    player: Option<String>,
    /// Fresh `hello` attempts rejected while this window was open. After a
    /// small bounded number the window is abandoned so a client that lost its
    /// token can never be blocked forever.
    hello_attempts: u32,
}

impl ResumeWindow {
    fn starting_at(tick: u64, player: Option<String>) -> Self {
        Self {
            deadline_tick: tick.saturating_add(RESUME_GRACE_TICKS),
            player,
            hello_attempts: 0,
        }
    }

    fn is_open_at(&self, tick: u64) -> bool {
        tick <= self.deadline_tick
    }
}

/// Per-connection session state for a shared [`ServerWorld`].
///
/// Simulation state (tick, pause, economy, roads, vote, and the online roster)
/// stays on the world and is shared by every connection. Everything a client
/// owns lives here: handshake and close flags, player name, role, reconnect
/// window, interest viewport, deterministic rate bucket, audit ring, last-seen
/// tick, and the last checksum the session observed.
///
/// A connection id is a process-local `u64`. Connection `1` keeps the
/// seed-derived session id so a single-connection world (and the legacy
/// [`ServerWorld::apply`] path) is byte-identical to previous releases; later
/// connections append `-<id>` to the token. The token still identifies a
/// session, not a player, and is **not** authentication.
#[derive(Debug, Clone)]
struct SessionState {
    hello: bool,
    auth_family: Option<SessionFamily>,
    /// Authenticated account for this session (D-041), if any.
    account: Option<AccountId>,
    player: Option<String>,
    player_id: Option<PlayerId>,
    role: ClientRole,
    closed: bool,
    resume_window: Option<ResumeWindow>,
    session_id: String,
    /// Peer address supplied by the listener, used for IP-ban checks.
    ///
    /// `None` on the legacy single-slot path and in harnesses that never set
    /// one; an absent address never matches an IP ban.
    peer_ip: Option<IpAddr>,
    interest_center: [f32; 2],
    interest_radius_m: f32,
    rate: RateBucket,
    audit: VecDeque<AuditEntry>,
    last_seen_tick: u64,
    session_checksum: String,
    commands: u64,
}

impl SessionState {
    fn new(session_id: String, role: ClientRole, tick: u64) -> Self {
        Self {
            hello: false,
            auth_family: None,
            account: None,
            player: None,
            player_id: None,
            role,
            closed: false,
            resume_window: None,
            session_id,
            peer_ip: None,
            interest_center: [0.0, 0.0],
            interest_radius_m: DEFAULT_INTEREST_RADIUS_M as f32,
            rate: RateBucket::full(),
            audit: VecDeque::with_capacity(AUDIT_CAPACITY),
            last_seen_tick: tick,
            session_checksum: String::new(),
            commands: 0,
        }
    }
}

/// Session identifier for a connection in a shared world.
///
/// Connection `1` uses [`session_id_for_seed`] unchanged so existing loopback
/// transcripts and reconnect tokens stay pinned. Every later connection gets a
/// deterministic suffix, so two online players never share a resume token.
fn session_id_for_connection(seed: u64, connection_id: u64) -> String {
    let base = session_id_for_seed(seed);
    if connection_id <= 1 {
        base
    } else {
        format!("{base}-{connection_id}")
    }
}

/// Authoritative state for one protocol v0 server process.
///
/// Simulation fields are shared by every connection. Per-connection fields
/// belong to the active [`SessionState`] slot; use [`Self::apply_session`] for
/// a multi-connection harness and [`Self::apply`] for the legacy
/// single-session path.
#[derive(Debug, Clone)]
pub struct ServerWorld {
    /// World seed; also seeds the treasury.
    pub seed: u64,
    /// Authoritative command/tick counter.
    pub tick: u64,
    /// Static population used by the economy tick.
    pub population: u32,
    /// Static employed-citizen count used by the economy tick.
    pub employed: u32,
    /// Static completed-building count used by the economy tick.
    pub buildings: u32,
    /// City treasury.
    pub economy: Economy,
    /// Road network.
    pub roads: RoadStore,
    /// Authoritative blueprint placements (D-032).
    ///
    /// `None` until the first accepted `place_blueprint` or a save/load that
    /// carries placements, so existing worlds and their checksums are
    /// untouched.
    pub placements: Option<PlacementStore>,
    /// Authoritative construction sites (D-023/D-028).
    ///
    /// `None` until the first accepted placement or a save/load that carries a
    /// construction store.
    pub construction: Option<ConstructionStore>,
    /// Save-local player address book (D-033).
    ///
    /// The registry maps stable [`PlayerId`] values to mutable display names.
    /// It starts empty and is excluded from the checksum until a name is
    /// registered, so worlds without players keep their previous goldens.
    pub players: PlayerRegistry,
    /// Optional settlement layer (D-019/D-033).
    ///
    /// `None` until a save/load carries a settlement store; a `Some` store is
    /// hashed even when it holds no settlements.
    pub settlements: Option<SettlementStore>,
    /// Optional industry store (workshops and recipes).
    ///
    /// `None` until a save/load carries an industry store or a harness seeds
    /// one, so existing worlds and checksums stay unchanged. A `Some` store is
    /// hashed and persisted via the additive optional `industry` save field;
    /// the server has no industry-site creation command yet, so loaded or
    /// harness-seeded sites are the source of `set_workshop_recipe` targets.
    pub industry: Option<IndustryStore>,
    /// Pre-seeded content-addressed package library (server config, not save
    /// data). `None` makes `place_blueprint` reject with
    /// `PLACEMENT_LIBRARY_UNAVAILABLE`.
    pub blueprint_library: Option<BlueprintLibrary>,
    /// District policy registry used by the placement gate (server config, not
    /// save data). A foreign-seed registry is never installed.
    pub policies: Option<DistrictPolicyStore>,
    /// Advisory blueprint edit locks (v0).
    ///
    /// Keyed by canonical `blake3:<64 hex>` hash, ascending hash order. Locks
    /// are in-memory only: they are not saved, are excluded from
    /// [`Self::checksum`], and are released when the holder's last live session
    /// ends: another session with the same stable player id, whether still
    /// online or parked with an open reconnect window, keeps the lock. With
    /// [`Self::retain_locks_on_disconnect`] set, even the last disconnect keeps
    /// the lock. Each lock also carries a bounded lease
    /// ([`Self::lock_lease_ticks`]) so a crashed or silent holder cannot block
    /// a package forever. Locks carry intent only and do not confer placement
    /// ownership.
    pub blueprint_locks: BTreeMap<String, BlueprintLock>,
    /// Runtime voxel edit logs for placed buildings (D-038).
    ///
    /// Keyed by placement id, ascending id order. Each log keeps the accepted
    /// delta sequence plus the batch revision that produced each delta, so a
    /// read-only `placement_edits` page can tag every delta with its revision.
    ///
    /// The logs are persisted in [`crate::save::ServerSave`] as per-placement
    /// delta records (not full volumes), keyed by placement id and validated
    /// against the placement store on load. They stay excluded from
    /// [`Self::checksum`]: edits are replicated through the interest view by
    /// revision, and the checksum pins world-scale state, not per-building
    /// volumes.
    pub placement_edits: BTreeMap<u64, PlacementEditLog>,
    /// Advisory lock lease applied to new locks and refreshes, in ticks.
    ///
    /// Server configuration, not save data. Clamped to
    /// [`MIN_BLUEPRINT_LOCK_LEASE_TICKS`]`..=`[`MAX_BLUEPRINT_LOCK_LEASE_TICKS`]
    /// and excluded from [`Self::checksum`]. Defaults to
    /// [`DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS`].
    pub lock_lease_ticks: u64,
    /// Whether a disconnect leaves the holder's advisory blueprint locks in
    /// place for a reconnect instead of releasing them.
    ///
    /// Server configuration, not save data, and excluded from
    /// [`Self::checksum`]. Defaults to `false`: the last live session for the
    /// player releases their locks, while ending one of several concurrent
    /// sessions for the same identity keeps them. When `true`, every
    /// disconnect keeps the locks, including the last one, until the lease
    /// expires; a same-player reconnect can refresh or unlock them and
    /// another player stays blocked until expiry. Locks never survive a
    /// restart: they are not written to [`crate::save::ServerSave`].
    pub retain_locks_on_disconnect: bool,
    /// Rolling save-backup window (`--save-rotate`), process configuration.
    ///
    /// `None` keeps the historical single `.bak` path; `Some(n)` saves through
    /// [`Self::save_to_rotating`] and keeps `n` numbered backups. Not save data
    /// and excluded from [`Self::checksum`].
    pub save_rotate: Option<usize>,
    /// Optional pinned content-registry hash (server config, not save data).
    ///
    /// When set, every `hello` must carry this exact 64-character lowercase
    /// hex hash or it is rejected with `content_hash.mismatch`, before any
    /// session state is mutated.
    pub content_hash: Option<String>,
    /// Saved identity of the one live content pack (D-045), if any.
    pub content: Option<crate::save::ContentIdentity>,
    /// Whether the world was opened read-only because its recorded live pack
    /// is missing or different (D-035, `--accept-missing-content`).
    ///
    /// Process state only: never saved and excluded from [`Self::checksum`].
    /// A read-only world retains `content` for diagnostics, refuses saves with
    /// `content_read_only`, and rejects content-mutating commands.
    pub content_read_only: bool,
    /// Process-only runtime content resolved from the live pack (D-045).
    ///
    /// Not saved and excluded from [`Self::checksum`].
    pub runtime_content: Option<std::sync::Arc<core_city::runtime_content::RuntimeContent>>,
    /// Active content ids used to validate blueprint dependencies (server
    /// configuration, not save data).
    ///
    /// Always includes `base`; a live pack may add its manifest id and
    /// namespace. Sorted and deduplicated by
    /// [`Self::set_active_content_ids`], and excluded from [`Self::checksum`].
    pub active_content_ids: Vec<String>,
    /// Parsed manifest entries for the active content ids (server
    /// configuration, not save data).
    ///
    /// Populated by [`Self::set_active_content_registry`] after the active ids
    /// are selected. Entries are validated and filtered to
    /// [`Self::active_content_ids`]. Excluded from [`Self::checksum`] and from
    /// [`crate::save::ServerSave`]; [`Self::restore`] starts with `None`.
    pub active_content_registry: Option<ContentRegistryManifest>,
    /// Activated package definitions from dependency-aware placement.
    ///
    /// Dependency-first and persists in [`crate::save::ServerSave::activation`]
    /// only while non-empty; a base-only world keeps the field absent and its
    /// restores the set, and configuring a blueprint library verifies every
    /// recorded package is still present (`activate.missing` fails closed). The
    /// ids are mirrored into the process content selection so later dependency
    /// checks resolve them, but the set itself is stored separately because
    /// `active_content_ids` is not save data.
    pub activated_packages: Vec<ActivatedEntry>,
    /// Per-session interest viewport centre `[x, z]` in metres.
    ///
    /// View state only: excluded from [`Self::checksum`] and not saved.
    interest_center: [f32; 2],
    /// Per-session interest radius in metres (view state only).
    interest_radius_m: f32,
    /// Whether `advance_day` is frozen.
    pub paused: bool,
    /// Deterministic time-control vote state (D-021).
    pub vote: crate::vote::TimeVote,
    /// Bounded, in-memory chat log shared by every connection.
    ///
    /// Not persisted and excluded from the world checksum. The oldest lines are
    /// dropped once [`CHAT_LOG_CAPACITY`] is reached.
    pub chat: VecDeque<ChatEntry>,
    /// Monotonic chat sequence, independent of the world tick.
    chat_seq: u64,
    /// Players currently online in this process.
    online: BTreeSet<String>,
    /// Optional authenticated-join state (D-041). Process config, not saved.
    pub auth: Option<AuthState>,
    /// Token family of the authenticated session, if any (D-041).
    auth_family: Option<SessionFamily>,
    /// Account identity of the authenticated session, if any (D-041).
    ///
    /// Session state, not save data: it is set by `auth_join`/`resume` and
    /// used to evict a live session when its account is banned.
    account: Option<AccountId>,
    /// Hello player name for the session.
    player: Option<String>,
    /// Stable player identity for the session, if one has been assigned.
    player_id: Option<PlayerId>,
    /// Checksum of the last accepted state, refreshed after each mutation.
    pub session_checksum: String,
    role: ClientRole,
    /// Role new connections receive from the server process.
    ///
    /// [`Self::set_role`] updates both this default and the active session.
    default_role: ClientRole,
    /// Monotonic count of applied commands, including rejections.
    commands: u64,
    rate: RateBucket,
    audit: VecDeque<AuditEntry>,
    hello: bool,
    closed: bool,
    resume_window: Option<ResumeWindow>,
    last_seen_tick: u64,
    session_id: String,
    /// Peer address of the active session, supplied by the listener.
    peer_ip: Option<IpAddr>,
    /// Parked per-connection state, keyed by connection id.
    ///
    /// The active connection's state lives in the fields above; it is parked
    /// here when another connection is activated. Excluded from the world
    /// checksum and from [`crate::save::ServerSave`].
    sessions: BTreeMap<u64, SessionState>,
    /// Connection id currently installed in the per-session fields.
    ///
    /// `None` is the legacy default slot used by [`Self::apply`].
    active_connection: Option<u64>,
    /// In-memory rollback counter (D-040).
    ///
    /// Starts at 0 for a fresh or loaded world and increments once per applied
    /// boundary rollback. It is process state: never saved, never part of
    /// [`Self::checksum`], and deliberately lost on restart.
    rollback_epoch: u64,
    /// Last connection id issued by [`Self::open_connection`].
    next_connection: u64,
}

impl ServerWorld {
    /// Create a session world from a seed.
    ///
    /// The default role is [`ClientRole::Viewer`]; use [`Self::with_role`] for
    /// a dev harness that needs more permissions.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self::with_population(seed, SessionConfig::for_seed(seed).population)
    }

    /// Create a session world with an explicit population and the default
    /// dev-session role (mayor). Use [`Self::with_population_and_role`] for
    /// viewer/admin sessions.
    ///
    /// `employed` is 60% of the population and `buildings` is one per 25
    /// citizens (at least one), both derived deterministically. The treasury
    /// starts at [`STARTING_BALANCE`].
    #[must_use]
    pub fn with_population(seed: u64, population: u32) -> Self {
        Self::with_population_and_role(seed, population, ClientRole::Mayor)
    }

    /// Create a session world with an explicit role and the seed population.
    #[must_use]
    pub fn with_role(seed: u64, role: ClientRole) -> Self {
        Self::with_population_and_role(seed, SessionConfig::for_seed(seed).population, role)
    }

    /// Create a session world with an explicit population and role.
    #[must_use]
    pub fn with_population_and_role(seed: u64, population: u32, role: ClientRole) -> Self {
        let population = population.max(1);
        let employed = population.saturating_mul(3) / 5;
        let buildings = (population / 25).max(1);
        let mut world = Self {
            seed,
            tick: 0,
            population,
            employed,
            buildings,
            economy: Economy::new(seed),
            roads: RoadStore::new(seed),
            placements: None,
            construction: None,
            players: PlayerRegistry::new(seed),
            settlements: None,
            industry: None,
            blueprint_library: None,
            policies: None,
            content_hash: None,
            content: None,
            content_read_only: false,
            runtime_content: None,
            active_content_ids: vec!["base".to_string()],
            active_content_registry: None,
            activated_packages: Vec::new(),
            blueprint_locks: BTreeMap::new(),
            placement_edits: BTreeMap::new(),
            lock_lease_ticks: DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS,
            retain_locks_on_disconnect: false,
            save_rotate: None,
            interest_center: [0.0, 0.0],
            interest_radius_m: DEFAULT_INTEREST_RADIUS_M as f32,
            paused: false,
            vote: crate::vote::TimeVote::default(),
            chat: VecDeque::with_capacity(CHAT_LOG_CAPACITY),
            chat_seq: 0,
            online: BTreeSet::new(),
            auth: None,
            auth_family: None,
            account: None,
            player: None,
            player_id: None,
            session_checksum: String::new(),
            role,
            default_role: role,
            commands: 0,
            rate: RateBucket::full(),
            audit: VecDeque::with_capacity(AUDIT_CAPACITY),
            hello: false,
            closed: false,
            resume_window: None,
            last_seen_tick: 0,
            session_id: session_id_for_seed(seed),
            peer_ip: None,
            sessions: BTreeMap::new(),
            active_connection: None,
            rollback_epoch: 0,
            next_connection: 0,
        };
        world.refresh_checksum();
        world
    }

    /// Dev-only role for this session. Not authentication.
    #[must_use]
    pub fn role(&self) -> ClientRole {
        self.role
    }

    /// Applied commands, including rejected ones.
    #[must_use]
    pub fn commands(&self) -> u64 {
        self.commands
    }
    /// Override the dev-session role. Not authentication.
    ///
    /// Sets the role of the active session and the default for connections
    /// opened later. Parked sessions keep the role they were assigned.
    pub fn set_role(&mut self, role: ClientRole) {
        self.role = role;
        self.default_role = role;
    }

    /// Set the advisory blueprint lock lease for new locks and refreshes.
    ///
    /// The value is clamped to
    /// [`MIN_BLUEPRINT_LOCK_LEASE_TICKS`]`..=`[`MAX_BLUEPRINT_LOCK_LEASE_TICKS`]:
    /// `0` becomes 1 and values above 3,600 become 3,600. Existing locks keep
    /// the expiry they were granted; a same-holder refresh uses the new lease.
    pub fn set_lock_lease_ticks(&mut self, ticks: u64) {
        self.lock_lease_ticks = ticks.clamp(
            MIN_BLUEPRINT_LOCK_LEASE_TICKS,
            MAX_BLUEPRINT_LOCK_LEASE_TICKS,
        );
    }

    /// Set whether a disconnect retains the holder's advisory blueprint locks.
    ///
    /// The default is `false`: the last online session for a player releases
    /// that player's locks on disconnect, preserving the v0 behavior. When
    /// `true`, the locks stay in the table and keep blocking other players
    /// until their lease expires; the same player can reconnect and refresh or
    /// unlock them. Process configuration, not save data: it is excluded from
    /// [`Self::checksum`] and reset to `false` by a load. Even with retention
    /// on, a lock is still dropped when its lease elapses, and nothing is
    /// persisted across a server restart.
    pub fn set_retain_locks_on_disconnect(&mut self, retain: bool) {
        self.retain_locks_on_disconnect = retain;
    }

    /// Configure the rolling save-backup window for this process.
    ///
    /// `None` keeps the single `.bak` path. `Some(0)` writes no backup,
    /// `Some(1)` matches the default, and `Some(n)` keeps `n` numbered
    /// backups. Process configuration: excluded from the checksum and reset by
    /// a load.
    pub fn set_save_rotate(&mut self, keep: Option<usize>) {
        self.save_rotate = keep;
    }

    /// The configured rolling save-backup window, if any.
    #[must_use]
    pub fn save_rotate(&self) -> Option<usize> {
        self.save_rotate
    }

    /// Pin the content-registry hash required from every `hello`.
    ///
    /// `None` clears the pin. The hash must be 64 lowercase hexadecimal
    /// characters; validation failure returns the same `content_hash.invalid`
    /// rejection the protocol uses. This is process configuration, not save
    /// data.
    ///
    /// # Errors
    ///
    /// Returns the stable `content_hash.invalid` rejection for a malformed
    /// hash.
    pub fn set_content_hash(&mut self, hash: Option<&str>) -> Result<(), Rejection> {
        self.content_hash = match hash {
            None => None,
            Some(value) => {
                crate::protocol::validate_content_hash(value)?;
                Some(value.to_string())
            }
        };
        Ok(())
    }

    /// Replace the active content ids used for blueprint dependency checks.
    ///
    /// Ids are trimmed, validated, sorted, and deduplicated. `base` is always
    /// accepted and normally included; an empty list or a malformed id rejects
    /// with `content.invalid_registry` and leaves the previous list untouched.
    /// This is process configuration, excluded from the save and checksum.
    ///
    /// # Errors
    ///
    /// Returns `content.invalid_registry` for an empty or malformed list.
    pub fn set_active_content_ids(&mut self, ids: &[&str]) -> Result<(), Rejection> {
        if ids.is_empty() {
            return Err(Rejection::new(
                crate::protocol::codes::CONTENT_INVALID_REGISTRY,
                "active content registry must not be empty",
            ));
        }
        let mut normalized = Vec::with_capacity(ids.len());
        for raw in ids {
            let id = raw.trim();
            if !is_valid_content_id(id) {
                return Err(Rejection::new(
                    crate::protocol::codes::CONTENT_INVALID_REGISTRY,
                    format!("invalid active content id `{id}`"),
                ));
            }
            normalized.push(id.to_string());
        }
        normalized.sort();
        normalized.dedup();
        self.active_content_ids = normalized;
        Ok(())
    }

    /// Install the parsed manifest backing [`Self::active_content_ids`].
    ///
    /// The manifest is validated first and then filtered to entries whose
    /// canonical id is active, so the stored registry never describes content
    /// the server has not selected. An invalid registry rejects with
    /// `content.invalid_registry` and leaves the previous registry untouched.
    /// This is process configuration: it is excluded from the save and the
    /// world checksum, and a restored world starts without one.
    ///
    /// # Errors
    ///
    /// Returns `content.invalid_registry` for an invalid manifest.
    pub fn set_active_content_registry(
        &mut self,
        manifest: ContentRegistryManifest,
    ) -> Result<(), Rejection> {
        manifest.validate().map_err(|error| {
            Rejection::new(
                crate::protocol::codes::CONTENT_INVALID_REGISTRY,
                error.to_string(),
            )
        })?;
        let active: BTreeSet<&str> = self.active_content_ids.iter().map(String::as_str).collect();
        let mut filtered = manifest;
        filtered
            .ids
            .retain(|entry| active.contains(entry.id.as_str()));
        self.active_content_registry = Some(filtered);
        Ok(())
    }

    /// Configure the pre-seeded content-addressed blueprint library.
    ///
    /// The root must be an absolute, existing directory without `.` or `..`
    /// components; [`BlueprintLibrary::new`] performs the validation. This is
    /// process configuration: it is not part of [`crate::save::ServerSave`] and
    /// a loaded world starts without a library.
    ///
    /// # Errors
    ///
    /// Returns the library root/open error; a failed call leaves the previous
    /// library untouched.
    pub fn set_blueprint_library(&mut self, root: PathBuf) -> Result<(), BlueprintLibraryError> {
        let library = BlueprintLibrary::new(root)?;
        self.verify_activation_in(&library)?;
        self.blueprint_library = Some(library);
        Ok(())
    }

    /// Check the saved activation set against the configured library.
    ///
    /// # Errors
    ///
    /// Returns [`BlueprintLibraryError::ActivationMissing`] with code
    /// `activate.missing` naming the first recorded package or definition the
    /// library no longer provides, and library I/O errors when the catalog
    /// cannot be read.
    pub fn verify_activation_set(&self) -> Result<(), BlueprintLibraryError> {
        let Some(library) = self.blueprint_library.as_ref() else {
            return Ok(());
        };
        self.verify_activation_in(library)
    }

    fn verify_activation_in(
        &self,
        library: &BlueprintLibrary,
    ) -> Result<(), BlueprintLibraryError> {
        if self.activated_packages.is_empty() {
            return Ok(());
        }
        let index = self.activation_library_index(library)?;
        verify_activated(&self.activated_packages, &index).map_err(|error| match error {
            core_blueprint::ActivationError::Missing { id } => {
                BlueprintLibraryError::ActivationMissing { id }
            }
        })
    }

    /// World context for activation preview and dependency resolution.
    fn activation_context(&self) -> ActiveRegistry {
        let mut mods = Vec::new();
        let mut resource_packs = Vec::new();
        for id in &self.active_content_ids {
            if id == "base" {
                continue;
            }
            let is_pack = self
                .active_content_registry
                .as_ref()
                .and_then(|manifest| manifest.exact_entry(id).ok().flatten())
                .is_some_and(|entry| entry.kind == ContentRegistryKind::ResourcePack);
            if is_pack {
                resource_packs.push(id.clone());
            } else {
                mods.push(id.clone());
            }
        }
        if let Some(content) = &self.content {
            if !mods.contains(&content.pack_id) {
                mods.push(content.pack_id.clone());
            }
        }
        for entry in &self.activated_packages {
            if !mods.contains(&entry.id) {
                mods.push(entry.id.clone());
            }
        }
        mods.sort();
        mods.dedup();
        resource_packs.sort();
        resource_packs.dedup();

        let definitions = self
            .activated_packages
            .iter()
            .flat_map(|entry| entry.definitions.iter().cloned())
            .collect();
        let saved_packages = self
            .activated_packages
            .iter()
            .map(|entry| SavedPackage {
                id: entry.id.clone(),
                content_hash: entry.content_hash.clone(),
            })
            .collect();
        ActiveRegistry {
            mods,
            resource_packs,
            definitions,
            saved_packages,
        }
    }

    /// Read the configured library into the pure activation index.
    ///
    /// Unreadable package bytes are omitted, matching [`inspect_archive`]'s
    /// read-only contract; a recorded activation package that becomes
    /// unreadable therefore fails closed as missing.
    fn activation_library_index(
        &self,
        library: &BlueprintLibrary,
    ) -> Result<LibraryIndex, BlueprintLibraryError> {
        let mut packages = Vec::new();
        for entry in library.list()? {
            let Ok(inspection) = inspect_archive(&entry.path) else {
                continue;
            };
            let metadata = &inspection.blueprint.metadata;
            if metadata.id.trim().is_empty() {
                continue;
            }
            packages.push(LibraryPackage::with_dependencies(
                metadata.id.clone(),
                entry.hash.clone(),
                metadata.dependencies.clone(),
                vec![ActivationDefinition::blueprint(
                    metadata.id.clone(),
                    entry.hash.clone(),
                )],
            ));
        }
        packages.sort_by(|left, right| {
            left.id
                .cmp(&right.id)
                .then_with(|| left.content_hash.cmp(&right.content_hash))
        });
        Ok(LibraryIndex {
            packages,
            active: self.activation_context(),
        })
    }

    /// Drop the configured blueprint library.
    ///
    /// `place_blueprint` then rejects with `PLACEMENT_LIBRARY_UNAVAILABLE`.
    /// Existing placements are untouched.
    pub fn clear_blueprint_library(&mut self) {
        self.blueprint_library = None;
    }

    /// Configure the district policy registry used by the placement gate.
    ///
    /// The registry is validated and must belong to this world's seed; a
    /// foreign-seed or invalid registry is rejected without replacing the
    /// current one. Like the library, it is process configuration and is not
    /// saved or restored.
    ///
    /// # Errors
    ///
    /// Returns [`DistrictPolicyError::SeedMismatch`] for a foreign-seed
    /// registry or the registry validation error.
    pub fn set_policy_registry(
        &mut self,
        store: DistrictPolicyStore,
    ) -> Result<(), DistrictPolicyError> {
        store.validate()?;
        if store.seed != self.seed {
            return Err(DistrictPolicyError::SeedMismatch {
                expected: self.seed,
                found: store.seed,
            });
        }
        self.policies = Some(store);
        Ok(())
    }

    /// Drop the configured policy registry; placement policy is then neutral.
    pub fn clear_policy_registry(&mut self) {
        self.policies = None;
    }

    /// Role of a connection's session. Not authentication.
    ///
    /// Activates the session to read it, which is also how a harness can seed a
    /// role before the connection's first command.
    pub fn session_role(&mut self, connection_id: u64) -> ClientRole {
        self.activate_session(connection_id);
        self.role
    }

    /// Whether a connection completed `hello`/`auth_join`/`resume`.
    pub fn session_hello(&mut self, connection_id: u64) -> bool {
        self.activate_session(connection_id);
        self.hello
    }

    /// Authenticated account id of a connection's session, if it has one.
    ///
    /// Listener-side admin moderation uses this authoritative identity for
    /// `created_by` attribution; a client-supplied display name is never read.
    pub fn session_account_id(&mut self, connection_id: u64) -> Option<AccountId> {
        self.activate_session(connection_id);
        self.account.clone()
    }

    /// Record the peer address of a connection for IP-ban checks.
    ///
    /// The listener calls this immediately after [`Self::open_connection`].
    /// It is session/process state: never saved, never part of the checksum.
    pub fn set_session_ip(&mut self, connection_id: u64, ip: IpAddr) {
        self.activate_session(connection_id);
        self.peer_ip = Some(ip);
    }

    /// True when the active session's peer address is IP-banned at the
    /// injected auth clock.
    fn peer_ip_banned(&self) -> bool {
        let (Some(ip), Some(auth)) = (self.peer_ip, self.auth.as_ref()) else {
            return false;
        };
        auth.is_ip_banned(ip, auth.now_secs())
    }

    /// Live (hello-complete) connection ids carrying `player_id`, ascending.
    #[must_use]
    pub fn connections_for_player(&self, player_id: PlayerId) -> Vec<u64> {
        let mut ids = Vec::new();
        if let Some(active) = self.active_connection {
            if self.hello && self.player_id == Some(player_id) {
                ids.push(active);
            }
        }
        for (connection_id, state) in &self.sessions {
            if state.hello && state.player_id == Some(player_id) {
                ids.push(*connection_id);
            }
        }
        ids.sort_unstable();
        ids
    }

    /// Disconnect every live connection for `player_id` and revoke its token
    /// family (D-041 Admin kick).
    ///
    /// Returns the disconnected connection ids. The caller (the listener)
    /// pushes `kicked` and closes those sockets. This is listener-authorized:
    /// the caller must have checked the Admin role on `caller`.
    pub fn kick_player(
        &mut self,
        caller: u64,
        player_id: PlayerId,
        _reason: &str,
    ) -> Result<Vec<u64>, &'static str> {
        let ids = self.connections_for_player(player_id);
        if ids.is_empty() {
            return Err(crate::auth::codes::PLAYER_UNKNOWN);
        }
        self.activate_session(caller);
        self.record_audit(AUDIT_KICK_TAG, AUDIT_KICK);
        for connection_id in &ids {
            self.activate_session(*connection_id);
            if let (Some(auth), Some(family)) = (self.auth.as_mut(), self.auth_family) {
                auth.tokens_mut().revoke_family(family);
            }
            if let Some(player) = self.player.take() {
                self.online.remove(&player);
            }
            self.hello = false;
            self.player_id = None;
            self.auth_family = None;
            self.account = None;
            self.resume_window = None;
            self.closed = true;
        }
        self.activate_session(caller);
        Ok(ids)
    }

    /// Override one connection's dev-session role. Not authentication.
    pub fn set_session_role(&mut self, connection_id: u64, role: ClientRole) {
        self.activate_session(connection_id);
        self.role = role;
    }

    /// Whether a connection's session has been closed by `disconnect`.
    pub fn session_closed(&mut self, connection_id: u64) -> bool {
        self.activate_session(connection_id);
        self.closed
    }

    /// Rebuild a world from an already validated [`crate::save::ServerSave`].
    ///
    /// The restored session is open, has not accepted a `hello`, and has **no
    /// resumable session**: reconnect state (the grace window and
    /// `last_seen_tick`) is process-local and is not part of the save. The
    /// session token is derived from the seed, so a client that knew it before
    /// the restart still needs a fresh `hello`; `resume` answers
    /// `resume.unknown` until a new session disconnects. Saved tick, paused
    /// flag, treasury, and roads resume unchanged; the checksum is recomputed
    /// from the restored state.
    pub(crate) fn restore(save: crate::save::ServerSave) -> Self {
        let players = match save.players {
            Some(players) => players,
            None => PlayerRegistry::new(save.seed),
        };
        let activated_packages = save
            .activation
            .map(crate::save::ActivationSave::into_entries)
            .unwrap_or_default();
        let mut active_content_ids = vec!["base".to_string()];
        for entry in &activated_packages {
            active_content_ids.push(entry.id.clone());
        }
        active_content_ids.sort();
        active_content_ids.dedup();
        let mut world = Self {
            seed: save.seed,
            tick: save.tick,
            population: save.population,
            employed: save.employed,
            buildings: save.buildings,
            economy: save.economy,
            roads: save.roads,
            placements: save.placements,
            construction: save.construction,
            players,
            settlements: save.settlements,
            industry: save.industry,
            // The package library and policy registry are process
            // configuration, not save data: a loaded world starts without
            // them and the caller reconfigures placement before use.
            blueprint_library: None,
            policies: None,
            content_hash: None,
            content: save.content,
            content_read_only: false,
            runtime_content: None,
            active_content_ids,
            active_content_registry: None,
            activated_packages,
            blueprint_locks: BTreeMap::new(),
            placement_edits: save
                .placement_edits
                .into_iter()
                .map(|record| {
                    let (id, log, revisions) = record.into_parts();
                    (id, PlacementEditLog::from_saved(log, revisions))
                })
                .collect(),
            lock_lease_ticks: DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS,
            retain_locks_on_disconnect: false,
            save_rotate: None,
            interest_center: [0.0, 0.0],
            interest_radius_m: DEFAULT_INTEREST_RADIUS_M as f32,
            paused: save.paused,
            vote: crate::vote::TimeVote::default(),
            chat: VecDeque::with_capacity(CHAT_LOG_CAPACITY),
            chat_seq: 0,
            online: BTreeSet::new(),
            auth: None,
            auth_family: None,
            account: None,
            player: None,
            player_id: None,
            session_checksum: String::new(),
            role: ClientRole::Mayor,
            default_role: ClientRole::Mayor,
            commands: 0,
            rate: RateBucket::full(),
            audit: VecDeque::with_capacity(AUDIT_CAPACITY),
            hello: false,
            closed: false,
            resume_window: None,
            last_seen_tick: save.tick,
            session_id: session_id_for_seed(save.seed),
            peer_ip: None,
            sessions: BTreeMap::new(),
            active_connection: None,
            rollback_epoch: 0,
            next_connection: 0,
        };
        world.refresh_checksum();
        world
    }

    /// Deterministic session identifier.
    #[must_use]
    pub fn session_id(&self) -> &str {
        &self.session_id
    }

    /// Stable reconnect token returned in `welcome`.
    ///
    /// Connection `1` derives it from the seed and keeps it equal to
    /// [`Self::session_id`]; later connections append their connection id so
    /// two players never share a token. It identifies a session; it is **not**
    /// an authentication credential.
    #[must_use]
    pub fn session_token(&self) -> &str {
        &self.session_id
    }

    /// Tick at which the current reconnect window closes, if one is open.
    #[must_use]
    pub fn resume_deadline(&self) -> Option<u64> {
        self.resume_window
            .as_ref()
            .map(|window| window.deadline_tick)
    }

    /// Whether a disconnected session can still be resumed at the current tick.
    #[must_use]
    pub fn is_resumable(&self) -> bool {
        self.resume_window
            .as_ref()
            .is_some_and(|window| window.is_open_at(self.tick))
    }

    /// Last authoritative tick at which the session was seen.
    #[must_use]
    pub fn last_seen_tick(&self) -> u64 {
        self.last_seen_tick
    }

    /// Prepare the world for a newly accepted connection.
    ///
    /// A clean `disconnect` already closed the previous session and opened the
    /// grace window. A connection that dropped without `disconnect` (EOF, read
    /// timeout, reset) is closed here and also becomes resumable. Either way
    /// the grace window survives: only [`Self::tick`] advancing past its
    /// deadline expires it.
    pub fn begin_connection(&mut self) {
        if self.hello {
            self.remember_disconnect();
        }
        self.hello = false;
        self.closed = false;
    }

    /// Issue a connection id and install a fresh per-connection session.
    ///
    /// This is the multi-connection counterpart of [`Self::begin_connection`].
    /// The first id is `1` and keeps the seed-derived session token; later ids
    /// get a deterministic suffix. Any session left in the active slot is
    /// parked in the session table first.
    pub fn open_connection(&mut self) -> u64 {
        self.next_connection = self.next_connection.saturating_add(1);
        let connection_id = self.next_connection;
        self.activate_session(connection_id);
        connection_id
    }

    /// Apply a command for one connection and return every response.
    ///
    /// The shared simulation (tick, pause, economy, roads, vote, online roster)
    /// is common to all connections. The handshake, role, interest viewport,
    /// rate bucket, audit ring, last-seen tick, and checksum are swapped in for
    /// this connection and saved back when another connection runs.
    ///
    /// This is [`Self::apply_session_decided`] with the decision discarded;
    /// transport code that feeds the D-040 journal uses the decided form so it
    /// records the tick, identity, role, and code the command was decided with.
    pub fn apply_session(
        &mut self,
        connection_id: u64,
        command: &ClientCommand,
    ) -> Vec<ServerMessage> {
        self.apply_session_decided(connection_id, command).0
    }

    /// Apply a command for one connection and return its responses and decision.
    ///
    /// The returned [`CommandDecision`] is captured after the command ran, so a
    /// successful `hello` carries the player id and role it assigned. It is
    /// process-local: it is not part of the save or the world checksum.
    pub fn apply_session_decided(
        &mut self,
        connection_id: u64,
        command: &ClientCommand,
    ) -> (Vec<ServerMessage>, CommandDecision) {
        self.activate_session(connection_id);
        self.apply_all_decided(command)
    }

    /// Finish a connection, remembering a disconnect for a later resume.
    ///
    /// A clean `disconnect` already closed the session and opened its window;
    /// this handles EOF, reset, timeout, and write failures too. Other
    /// connections keep their sessions, online roster entries, and votes.
    pub fn close_connection(&mut self, connection_id: u64) {
        self.activate_session(connection_id);
        if self.hello {
            self.remember_disconnect();
        }
        self.hello = false;
        self.closed = false;
        // A closed connection is no longer pinned in the parked table by its
        // peer address; any open resume window still keeps it for reconnect.
        self.peer_ip = None;
    }

    /// Install the state for `connection_id`, parking the previous session.
    ///
    /// The legacy [`Self::apply`] path never calls this function, so it keeps
    /// operating on the untouched default slot (`active_connection == None`).
    fn activate_session(&mut self, connection_id: u64) {
        if self.active_connection == Some(connection_id) {
            return;
        }
        self.prune_parked_sessions();
        if let Some(previous) = self.active_connection.take() {
            let state = self.take_session();
            self.sessions.insert(previous, state);
        }
        let state = self.sessions.remove(&connection_id).unwrap_or_else(|| {
            SessionState::new(
                session_id_for_connection(self.seed, connection_id),
                self.default_role,
                self.tick,
            )
        });
        self.install_session(state);
        self.active_connection = Some(connection_id);
    }

    /// Drop parked sessions that can never be resumed again.
    ///
    /// A parked session is useful only while it is live on another connection
    /// (`hello`) or while its reconnect window is open at the current tick. An
    /// auth server parks every previous session on each new connection and only
    /// [`Self::apply_auth_resume`] ever adopted them, so without this sweep the
    /// table grew for the life of the process and a stale open window could
    /// keep a player's blueprint locks from being released. The sweep runs on
    /// the deterministic connection switch, never on a timer. The active slot
    /// is not in `sessions`, so it can never be pruned here.
    fn prune_parked_sessions(&mut self) {
        let tick = self.tick;
        self.sessions.retain(|_, state| {
            // The listener assigns the peer address immediately after opening
            // a connection and clears it in `close_connection`. Keep such a
            // parked connection's state (including its peer IP) until it
            // closes: it may not have sent `hello` yet, and dropping it here
            // would let an IP-banned client bypass the address check.
            state.peer_ip.is_some()
                || state.hello
                || state
                    .resume_window
                    .as_ref()
                    .is_some_and(|window| window.is_open_at(tick))
        });
    }

    /// Move the active per-session fields into a [`SessionState`].
    ///
    /// Shared fields are left untouched; the per-session fields are reset to
    /// their defaults and immediately replaced by [`Self::install_session`].
    fn take_session(&mut self) -> SessionState {
        SessionState {
            hello: self.hello,
            auth_family: self.auth_family,
            account: self.account.clone(),
            player: self.player.take(),
            player_id: self.player_id,
            role: self.role,
            closed: self.closed,
            resume_window: self.resume_window.take(),
            session_id: std::mem::take(&mut self.session_id),
            peer_ip: self.peer_ip,
            interest_center: self.interest_center,
            interest_radius_m: self.interest_radius_m,
            rate: std::mem::replace(&mut self.rate, RateBucket::full()),
            audit: std::mem::take(&mut self.audit),
            last_seen_tick: self.last_seen_tick,
            session_checksum: std::mem::take(&mut self.session_checksum),
            commands: self.commands,
        }
    }

    /// Restore per-session fields from a [`SessionState`].
    fn install_session(&mut self, state: SessionState) {
        self.hello = state.hello;
        self.auth_family = state.auth_family;
        self.account = state.account;
        self.player = state.player;
        self.player_id = state.player_id;
        self.role = state.role;
        self.closed = state.closed;
        self.resume_window = state.resume_window;
        self.session_id = state.session_id;
        self.peer_ip = state.peer_ip;
        self.interest_center = state.interest_center;
        self.interest_radius_m = state.interest_radius_m;
        self.rate = state.rate;
        self.audit = state.audit;
        self.last_seen_tick = state.last_seen_tick;
        self.session_checksum = state.session_checksum;
        self.commands = state.commands;
    }

    /// Connection id whose session carries `token`, looking only at parked
    /// sessions. The active session is matched through [`Self::session_token`].
    fn parked_session_by_token(&self, token: &str) -> Option<u64> {
        self.sessions
            .iter()
            .find(|(_, state)| state.session_id == token)
            .map(|(connection_id, _)| *connection_id)
    }

    /// Whether a live session other than `ending_connection` belongs to
    /// `player_id`.
    ///
    /// A parked session is alive while it is still online (`hello`) or while
    /// its reconnect window is open at the current tick; an expired parked
    /// window is not. The active session is checked too unless it is the one
    /// ending. `ending_connection` is `None` on the legacy single-slot path,
    /// whose active slot is the session being closed.
    fn other_session_for_player(
        &self,
        player_id: PlayerId,
        ending_connection: Option<u64>,
    ) -> bool {
        let is_alive = |state: &SessionState| {
            state.hello
                || state
                    .resume_window
                    .as_ref()
                    .is_some_and(|window| window.is_open_at(self.tick))
        };
        if self.active_connection != ending_connection
            && self.hello
            && self.player_id == Some(player_id)
        {
            return true;
        }
        self.sessions.iter().any(|(connection_id, state)| {
            Some(*connection_id) != ending_connection
                && state.player_id == Some(player_id)
                && is_alive(state)
        })
    }

    /// Close the active session and open its reconnect window.
    ///
    /// Advisory lock release is player-scoped: with
    /// [`Self::retain_locks_on_disconnect`] off, the ending session releases
    /// the player's locks only when [`Self::other_session_for_player`] finds no
    /// other live session for the same stable identity. That keeps the locks
    /// while a concurrent connection, or a parked session whose reconnect
    /// window is still open, can resume the same player. An expired parked
    /// window does not keep them.
    ///
    /// The online roster is keyed by the exact display name, not the stable
    /// identity. Each ending session removes only its own name; a case/trim
    /// alias for the same player keeps its own entry. Exact duplicate names
    /// are rejected by the handshake guards.
    fn remember_disconnect(&mut self) {
        if let Some(player_id) = self.player_id {
            let another_session = self.other_session_for_player(player_id, self.active_connection);
            self.release_locks_on_session_end(player_id, another_session);
        }
        let player = self.player.take();
        if let Some(name) = &player {
            // The roster is keyed by the exact display name, while
            // `another_session` is identity-scoped. A case/trim alias is the
            // same player but a different roster key, so removing the incoming
            // session's own name is always correct. Exact duplicate names are
            // rejected by the handshake guards, so this cannot orphan a
            // survivor.
            self.online.remove(name);
        }
        self.last_seen_tick = self.tick;
        self.resume_window = Some(ResumeWindow::starting_at(self.tick, player));
    }

    /// Release a player's advisory locks when this session is the last one.
    ///
    /// Callers pass the [`Self::other_session_for_player`] result they already
    /// computed for their own identity. With
    /// [`Self::retain_locks_on_disconnect`] set, locks survive every session
    /// end by operator policy. Roster removal is separate and keyed by the
    /// exact display name.
    fn release_locks_on_session_end(&mut self, player_id: PlayerId, another_session: bool) {
        if !self.retain_locks_on_disconnect && !another_session {
            self.release_blueprint_locks(player_id);
        }
    }

    /// Retire parked sessions for `player_id` that a newer handshake supersedes.
    ///
    /// A successful `hello`, `auth_join`, or `resume` for an identity owns the
    /// identity from then on. Leaving an older disconnected session in the
    /// table with an open reconnect window would make
    /// [`Self::other_session_for_player`] report a phantom concurrent session:
    /// the next disconnect would keep locks after the new session ends, and
    /// the stale token could later resume into a second live session for one
    /// identity. Keep the active connection and any session that still holds
    /// an accepted handshake. This does not touch the exact-name online roster
    /// or revoke the retired session's token family.
    fn prune_superseded_sessions(&mut self, player_id: PlayerId) {
        let active = self.active_connection;
        self.sessions.retain(|connection_id, state| {
            Some(*connection_id) == active || state.player_id != Some(player_id) || state.hello
        });
    }

    /// Whether an accepted `hello` has been seen.
    #[must_use]
    pub fn hello_accepted(&self) -> bool {
        self.hello
    }

    /// Stable identity assigned to the active session, if any.
    ///
    /// The id is issued on the first successful `hello`/`resume` whose display
    /// name is registered (or newly registered) in [`Self::players`]. It is a
    /// per-save address-book id, not an authentication credential.
    #[must_use]
    pub fn player_id(&self) -> Option<PlayerId> {
        self.player_id
    }

    /// Resolve a display name to a registry id, registering it on first use.
    ///
    /// Names match case-insensitively. A malformed registry (more than one
    /// match) or a registration failure rejects with
    /// [`codes::PLAYER_IDENTITY`] instead of panicking or picking an
    /// ambiguous identity.
    fn resolve_player_id(&mut self, display_name: &str) -> Result<PlayerId, &'static str> {
        let matches = self.players.find_by_display_name(display_name);
        if matches.len() == 1 {
            return Ok(matches[0].id);
        }
        if !matches.is_empty() {
            return Err(codes::PLAYER_IDENTITY);
        }
        self.players
            .register(display_name)
            .map(|player| player.id)
            .map_err(|_| codes::PLAYER_IDENTITY)
    }

    /// Whether the client disconnected.
    #[must_use]
    pub fn is_closed(&self) -> bool {
        self.closed
    }

    /// Whole credits currently available in the command bucket.
    #[must_use]
    pub fn rate_credits(&self) -> u64 {
        self.rate.credits_milli_at(self.rate_clock_ms()) / RATE_CREDIT_MILLI
    }

    /// Audit entries, oldest first.
    #[must_use]
    pub fn audit_state(&self) -> Vec<AuditEntry> {
        self.audit.iter().copied().collect()
    }

    /// Number of retained audit entries (capped at [`AUDIT_CAPACITY`]).
    #[must_use]
    pub fn audit_len(&self) -> usize {
        self.audit.len()
    }

    /// FNV-1a checksum over the retained audit ring.
    ///
    /// This is intentionally separate from [`Self::checksum`]: auditing never
    /// changes the world snapshot golden.
    #[must_use]
    pub fn audit_checksum(&self) -> String {
        format!(
            "{:016x}",
            self.audit.iter().fold(FNV_OFFSET, audit_entry_hash)
        )
    }

    /// Virtual milliseconds elapsed for the token bucket.
    fn rate_clock_ms(&self) -> u64 {
        self.tick
            .saturating_mul(RATE_TICK_MS)
            .saturating_add(self.commands.saturating_mul(RATE_COMMAND_MS))
    }

    fn record_audit(&mut self, tag: &'static str, code: &'static str) {
        if self.audit.len() >= AUDIT_CAPACITY {
            self.audit.pop_front();
        }
        self.audit.push_back(AuditEntry {
            tick: self.tick,
            role: self.role,
            tag,
            code,
        });
    }

    /// Treasury balance rounded to whole cost units for the snapshot.
    #[must_use]
    pub fn balance_units(&self) -> i64 {
        self.economy.balance.round() as i64
    }

    /// Interest viewport centre `[x, z]` in metres (view state only).
    #[must_use]
    pub fn interest_center(&self) -> [f32; 2] {
        self.interest_center
    }

    /// Interest viewport radius in metres (view state only).
    #[must_use]
    pub fn interest_radius_m(&self) -> f32 {
        self.interest_radius_m
    }

    /// Roads whose midpoint is inside the interest circle.
    ///
    /// The circle is inclusive (`distance <= radius`). Roads are counted, not
    /// streamed: v0 has no per-entity payload. The count depends only on the
    /// authoritative road store and the session viewport, so it is
    /// deterministic and independent of iteration order.
    #[must_use]
    pub fn visible_roads(&self) -> u32 {
        let count = self
            .roads
            .roads
            .iter()
            .filter(|road| road_in_interest(road, self.interest_center, self.interest_radius_m))
            .count();
        u32::try_from(count).unwrap_or(u32::MAX)
    }

    /// Bounded road details for the current viewport, ascending by id.
    ///
    /// The filter is identical to [`Self::visible_roads`]: a road is included
    /// when its midpoint satisfies `distance <= radius`. The list is capped at
    /// [`MAX_INTEREST_ROADS`]; use [`Self::interest_view`] to learn whether
    /// more roads matched.
    #[must_use]
    pub fn interest_roads(&self) -> Vec<RoadView> {
        let mut roads = self.interest_matches();
        roads.truncate(MAX_INTEREST_ROADS);
        roads
    }

    /// Bounded building details for the current viewport, ascending by id.
    ///
    /// When the world has an authoritative placement store with at least one
    /// record, the view is placement-backed: every placement is a candidate
    /// (interest filtering does not check construction completion, so an open
    /// site is included), its centre is `[center.x, center.z]`, and its radius
    /// is half the larger rotated footprint side as a render hint. Records are
    /// filtered by the same inclusive interest circle and capped at
    /// [`MAX_INTEREST_BUILDINGS`].
    ///
    /// A world with no store, or an empty one, keeps the deterministic
    /// synthetic fixture used before D-032: [`synthetic_building`] on a fixed
    /// 64 m grid anchored at the origin, 16 per row on `z = 0`, then the next
    /// row, and so on. The approximation is stable per id but it is **not** a
    /// footprint of where the city's buildings really are.
    #[must_use]
    pub fn interest_buildings(&self) -> Vec<BuildingView> {
        let (mut buildings, _truncated) = self.interest_building_matches();
        buildings.truncate(MAX_INTEREST_BUILDINGS);
        buildings
    }

    /// Interest viewport plus the bounded road and building detail lists.
    ///
    /// `truncated` and `buildings_truncated` are true when more roads or
    /// buildings matched than the corresponding list carries. The view is a
    /// read-only copy of authoritative/view-state data: building it mutates
    /// nothing and never advances the tick.
    #[must_use]
    pub fn interest_view(&self) -> ServerMessage {
        let mut roads = self.interest_matches();
        let truncated = roads.len() > MAX_INTEREST_ROADS;
        roads.truncate(MAX_INTEREST_ROADS);
        let (mut buildings, buildings_truncated) = self.interest_building_matches();
        buildings.truncate(MAX_INTEREST_BUILDINGS);
        ServerMessage::InterestView {
            tick: self.tick,
            center: self.interest_center,
            radius_m: self.interest_radius_m,
            roads,
            truncated,
            buildings,
            buildings_truncated,
        }
    }

    /// Building matches for the inclusive interest circle, at most
    /// [`MAX_INTEREST_BUILDINGS`] entries plus a truncation flag.
    ///
    /// A non-empty placement store is authoritative and takes precedence over
    /// the synthetic fixture. An empty store is treated exactly like no store,
    /// so a world that never placed a blueprint keeps its previous view.
    fn interest_building_matches(&self) -> (Vec<BuildingView>, bool) {
        if let Some(placements) = self
            .placements
            .as_ref()
            .filter(|store| !store.placements.is_empty())
        {
            return self.placement_building_matches(&placements.placements);
        }
        self.synthetic_building_matches()
    }

    /// Placement-backed matches, ascending by id and capped with a truncation
    /// flag.
    ///
    /// A `BTreeMap` keeps only the lowest [`MAX_INTEREST_BUILDINGS`] ids, so an
    /// oversized loaded store cannot inflate one viewport query. Iteration is
    /// already in ascending id order, so the result never sorts.
    fn placement_building_matches(&self, placements: &[Placement]) -> (Vec<BuildingView>, bool) {
        let mut matches: BTreeMap<u64, usize> = BTreeMap::new();
        let mut truncated = false;
        for (index, placement) in placements.iter().enumerate() {
            if !point_in_interest(
                [placement.center[0], placement.center[2]],
                self.interest_center,
                self.interest_radius_m,
            ) {
                continue;
            }
            matches.insert(placement.id, index);
            if matches.len() > MAX_INTEREST_BUILDINGS {
                matches.pop_last();
                truncated = true;
            }
        }
        let buildings = matches
            .values()
            .map(|&index| {
                let placement = &placements[index];
                let recipe_id = self.interest_recipe_id(placement.id);
                placement_building(
                    placement,
                    self.placement_edits
                        .get(&placement.id)
                        .map_or(0, PlacementEditLog::revision),
                    recipe_id.as_deref(),
                )
            })
            .collect();
        (buildings, truncated)
    }

    /// Current built-in recipe id for a placement-backed industry workshop.
    ///
    /// Returns `None` when no industry store is open, the store belongs to a
    /// different seed, the placement has no site, or the site is not a workshop.
    fn interest_recipe_id(&self, placement_id: u64) -> Option<String> {
        let store = self.industry.as_ref()?;
        if store.seed != self.seed {
            return None;
        }
        let site = store.site(placement_id)?;
        site.recipe().map(|recipe| recipe.id.to_string())
    }

    /// Synthetic matches for the inclusive interest circle, at most
    /// [`MAX_INTEREST_BUILDINGS`] + 1 entries so truncation is observable.
    ///
    /// Candidate grid cells are derived from the circle bounds instead of
    /// iterating every possible id: an oversized loaded building count must not
    /// turn one viewport query into millions of synthesized records.
    fn synthetic_building_matches(&self) -> (Vec<BuildingView>, bool) {
        let mut buildings = Vec::new();
        let Some((row_min, row_max, column_min, column_max)) = self.building_grid_bounds() else {
            return (buildings, false);
        };

        for row in row_min..=row_max {
            for column in column_min..=column_max {
                let id = row
                    .saturating_mul(INTEREST_BUILDING_COLUMNS)
                    .saturating_add(column)
                    .saturating_add(1);
                if id > u64::from(self.buildings) {
                    continue;
                }
                let building = synthetic_building(id);
                if !point_in_interest(
                    building.center,
                    self.interest_center,
                    self.interest_radius_m,
                ) {
                    continue;
                }
                buildings.push(building);
                if buildings.len() > MAX_INTEREST_BUILDINGS {
                    return (buildings, true);
                }
            }
        }
        (buildings, false)
    }

    /// Grid rows and columns whose synthetic centres can fall inside the circle.
    ///
    /// Bounds are inclusive, clamped to the 16-column grid and to ids the
    /// static building count actually contains. Ascending row/column order
    /// matches ascending id order, so iteration never sorts.
    fn building_grid_bounds(&self) -> Option<(u64, u64, u64, u64)> {
        let buildings = u64::from(self.buildings);
        if buildings == 0 {
            return None;
        }

        let spacing = f64::from(INTEREST_BUILDING_SPACING_M);
        let center_x = f64::from(self.interest_center[0]);
        let center_z = f64::from(self.interest_center[1]);
        let radius = f64::from(self.interest_radius_m);

        let max_row = (buildings - 1) / INTEREST_BUILDING_COLUMNS;
        let (column_min, column_max) = grid_axis_bounds(
            center_x - radius,
            center_x + radius,
            spacing,
            INTEREST_BUILDING_COLUMNS - 1,
        )?;
        let (row_min, row_max) =
            grid_axis_bounds(center_z - radius, center_z + radius, spacing, max_row)?;
        Some((row_min, row_max, column_min, column_max))
    }

    /// Every road whose midpoint is inside the inclusive interest circle,
    /// ordered by ascending id.
    ///
    /// Sorting explicitly keeps the wire order stable even if a loaded save
    /// stores segments out of id order.
    fn interest_matches(&self) -> Vec<RoadView> {
        let mut roads: Vec<RoadView> = self
            .roads
            .roads
            .iter()
            .filter(|road| road_in_interest(road, self.interest_center, self.interest_radius_m))
            .map(|road| RoadView {
                id: road.id,
                start: road.start,
                end: road.end,
                width_m: road.width_m,
                one_way: road.one_way,
            })
            .collect();
        roads.sort_unstable_by_key(|road| road.id);
        roads
    }

    /// Stable FNV-1a checksum over tick, population, balance, road checksum,
    /// economy checksum, and — only when present — the placement, construction,
    /// player, and settlement checksums. No wall clock or seed is mixed in.
    ///
    /// A world without placements, construction, players, and settlements
    /// hashes exactly as it did before D-032; the optional stores are appended
    /// only when non-empty (or `Some` for settlements), so old pins stay put
    /// until the first placement or player.
    ///
    /// The interest viewport is deliberately excluded: it is per-session view
    /// state, so a client changing its camera must not move the world golden.
    #[must_use]
    pub fn checksum(&self) -> String {
        format!("{:016x}", self.checksum_units())
    }

    /// The same value [`Self::checksum`] formats, as an integer.
    ///
    /// [`Self::checksum`] renders this value as exactly 16 lowercase hex
    /// digits, so a caller that stores the number (the D-040 journal snapshot
    /// sidecar) can take it here instead of parsing hex on a per-command path.
    #[must_use]
    pub fn checksum_units(&self) -> u64 {
        let mut hash = fnv_update(FNV_OFFSET, &self.tick.to_le_bytes());
        hash = fnv_update(hash, &self.population.to_le_bytes());
        hash = fnv_update(hash, &self.balance_units().to_le_bytes());
        hash = fnv_update(hash, &self.roads.checksum().to_le_bytes());
        hash = fnv_update(hash, &self.economy.checksum().to_le_bytes());
        if let Some(placements) = &self.placements {
            hash = fnv_update(hash, &placements.checksum().to_le_bytes());
        }
        if let Some(construction) = &self.construction {
            hash = fnv_update(hash, &construction.checksum().to_le_bytes());
        }
        // The player registry is a session/identity sidecar, not world
        // gameplay state. Keep it out of the world checksum so existing
        // protocol and loopback goldens do not move when a name is registered;
        // membership changes reach the checksum through `settlements` only.
        if let Some(settlements) = &self.settlements {
            hash = fnv_update(hash, &settlements.checksum().to_le_bytes());
        }
        if let Some(industry) = &self.industry {
            hash = fnv_update(hash, &industry.checksum().to_le_bytes());
        }
        if !self.activated_packages.is_empty() {
            hash = fnv_update(
                hash,
                &activation_checksum(&self.activated_packages).to_le_bytes(),
            );
        }
        hash
    }

    /// Mutable access to the authenticated-join state.
    pub fn auth_mut(&mut self) -> Option<&mut AuthState> {
        self.auth.as_mut()
    }

    /// Enable the D-041 authenticated-join handshake.
    pub fn enable_auth(&mut self, accounts: crate::auth::accounts::AccountStore, now_secs: u64) {
        let server_id =
            crate::auth::token::ServerId::parse(&format!("townsmith-{:016x}", self.seed))
                .expect("deterministic server id");
        self.auth = Some(AuthState::new(accounts, server_id, now_secs));
    }

    /// Refresh the injected auth clock.
    pub fn set_auth_now(&mut self, now_secs: u64) {
        if let Some(auth) = self.auth.as_mut() {
            auth.set_now_secs(now_secs);
        }
    }

    /// Drop expired session-token records using the injected auth clock.
    ///
    /// The listener calls this once per decoded frame, right after refreshing
    /// the clock with [`Self::set_auth_now`], so a long-lived process does not
    /// accumulate dead records. Returns the number of token records removed;
    /// an auth-disabled world sweeps nothing.
    pub fn sweep_auth_tokens(&mut self) -> usize {
        let Some(auth) = self.auth.as_mut() else {
            return 0;
        };
        let now = auth.now_secs();
        auth.tokens_mut().sweep_expired(now)
    }

    /// Current in-memory rollback epoch (D-040).
    ///
    /// Zero on a fresh or loaded world; incremented once per applied boundary.
    #[must_use]
    pub fn rollback_epoch(&self) -> u64 {
        self.rollback_epoch
    }

    /// Whether this world is in D-035 read-only content inspection mode.
    #[must_use]
    pub const fn is_content_read_only(&self) -> bool {
        self.content_read_only
    }

    /// Set or clear the D-035 read-only content inspection flag.
    ///
    /// Process state only; it is never persisted and does not alter the
    /// recorded [`Self::content`] identity.
    pub fn set_content_read_only(&mut self, read_only: bool) {
        self.content_read_only = read_only;
    }

    /// Install or clear the process-only runtime content (D-045).
    pub fn set_runtime_content(
        &mut self,
        runtime: Option<std::sync::Arc<core_city::runtime_content::RuntimeContent>>,
    ) {
        self.runtime_content = runtime;
    }

    /// The process-only runtime content, if any.
    #[must_use]
    pub fn runtime_content(&self) -> Option<&core_city::runtime_content::RuntimeContent> {
        self.runtime_content.as_deref()
    }

    /// Build the numeric price table from the active live pack, when present.
    ///
    /// Numeric voxel material ids index the registry's authored palette:
    /// `index + 1` maps to [`core_city::runtime_content::RuntimeContent::material_palette`]
    /// order. A base-only world has no runtime content and keeps the authored
    /// package cost.
    fn live_material_prices(
        &self,
    ) -> Result<Option<MaterialPriceTable>, core_city::pricing::MaterialPriceError> {
        let Some(runtime) = self.runtime_content.as_deref() else {
            return Ok(None);
        };
        let palette = core_city::pricing::material_palette_prices(runtime)?;
        if palette.is_empty() {
            return Ok(None);
        }
        let mut table = MaterialPriceTable::new();
        for (index, (id, unit)) in palette.into_iter().enumerate() {
            let Some(material) = MaterialId::try_from(index + 1).ok() else {
                break;
            };
            table.insert(material, MaterialPrice { id, unit });
        }
        Ok(Some(table))
    }

    /// Charge price for a loaded blueprint.
    ///
    /// Base-only worlds return the authored `stats.material_cost` unchanged.
    /// A live pack must price every counted material, so a package can never
    /// substitute a client-authored low cost once the pack is active.
    fn placement_material_cost(
        &self,
        blueprint: &core_blueprint::Blueprint,
    ) -> Result<f64, String> {
        let prices = self
            .live_material_prices()
            .map_err(|error| format!("{}: {error}", error.code()))?;
        let Some(prices) = prices else {
            return Ok(blueprint.metadata.stats.material_cost);
        };
        let estimate = estimate_material_cost(blueprint, Some(&prices));
        estimate.derived.ok_or_else(|| {
            let unpriced = estimate
                .per_material
                .iter()
                .filter(|line| line.unit.is_none())
                .map(|line| line.id.as_str())
                .collect::<Vec<_>>()
                .join(", ");
            format!(
                "blueprint material cost cannot be derived from the live content registry: \
                 unpriced {unpriced}"
            )
        })
    }

    /// Active content identity hash, if the world runs a content pack.
    ///
    /// The listener passes this to [`Self::apply_rollback_save`] so a boundary
    /// captured under different content cannot be restored.
    #[must_use]
    pub fn content_hash(&self) -> Option<&str> {
        self.content_hash.as_deref()
    }

    /// Deterministic checksum a boundary save would produce.
    ///
    /// Validates the save and restores a detached world; the live world is not
    /// touched. The listener uses this for `journal_rollback_preview`.
    pub fn rollback_preview_checksum(
        save: &crate::save::ServerSave,
    ) -> Result<String, crate::save::SaveError> {
        save.validate()?;
        Ok(Self::restore(save.clone()).checksum())
    }

    /// Replace save-owned world state with a retained rollback boundary.
    ///
    /// Session and process state survives: connections, identities, roles,
    /// auth/token state, rate credits, the audit ring, blueprint locks and
    /// library, chat, vote state, the content-registry pin, read-only content
    /// mode, runtime content, save rotation, and per-session account/auth
    /// family/peer IP. The save-owned state (tick, pause, treasury, roads,
    /// placements, construction, players, settlements, placement edits) comes
    /// from `save`.
    ///
    /// `content_hash` is the boundary's registry pin; it must equal the live
    /// world's pin, otherwise the call fails with
    /// [`crate::save::codes::JOURNAL_CONTENT_MISMATCH`] and changes nothing.
    ///
    /// On success the epoch advances by one, one audited
    /// `journal.rollback_applied` record is appended, and the post-rollback
    /// checksum is returned. The client-visible checksum must equal
    /// [`Self::rollback_preview_checksum`] for the same save.
    pub fn apply_rollback_save(
        &mut self,
        save: crate::save::ServerSave,
        content_hash: Option<&str>,
    ) -> Result<String, crate::save::SaveError> {
        if content_hash != self.content_hash.as_deref() {
            return Err(crate::save::SaveError::RollbackContentMismatch);
        }
        let expected = Self::rollback_preview_checksum(&save)?;
        let next_epoch = self.rollback_epoch.saturating_add(1);
        let mut restored = Self::restore(save);
        if restored.checksum() != expected {
            return Err(crate::save::SaveError::RollbackFailed);
        }
        restored.rollback_epoch = next_epoch;
        restored.seed = self.seed;
        restored.blueprint_library = self.blueprint_library.take();
        restored.policies = self.policies.take();
        restored.blueprint_locks = std::mem::take(&mut self.blueprint_locks);
        restored.lock_lease_ticks = self.lock_lease_ticks;
        restored.retain_locks_on_disconnect = self.retain_locks_on_disconnect;
        restored.save_rotate = self.save_rotate;
        restored.content_hash = self.content_hash.clone();
        restored.content_read_only = self.content_read_only;
        restored.runtime_content = self.runtime_content.take();
        restored.active_content_ids = self.active_content_ids.clone();
        restored.active_content_registry = self.active_content_registry.take();
        restored.interest_center = self.interest_center;
        restored.interest_radius_m = self.interest_radius_m;
        restored.vote = std::mem::take(&mut self.vote);
        restored.chat = std::mem::take(&mut self.chat);
        restored.chat_seq = self.chat_seq;
        restored.online = std::mem::take(&mut self.online);
        restored.auth_family = self.auth_family;
        restored.account = self.account.clone();
        restored.player = self.player.clone();
        restored.player_id = self.player_id;
        restored.session_checksum = self.session_checksum.clone();
        restored.role = self.role;
        restored.default_role = self.default_role;
        restored.commands = self.commands;
        restored.rate = self.rate.clone();
        restored.audit = std::mem::take(&mut self.audit);
        restored.hello = self.hello;
        restored.closed = self.closed;
        restored.resume_window = self.resume_window.clone();
        restored.last_seen_tick = self.last_seen_tick;
        restored.session_id = self.session_id.clone();
        restored.peer_ip = self.peer_ip;
        restored.sessions = std::mem::take(&mut self.sessions);
        restored.active_connection = self.active_connection;
        restored.next_connection = self.next_connection;
        restored.auth = self.auth.take();
        restored.refresh_checksum();
        restored.record_audit("journal_rollback_apply", "journal.rollback_applied");
        *self = restored;
        Ok(self.checksum())
    }

    /// Number of live hello-complete player names.
    #[must_use]
    pub fn online_player_count(&self) -> usize {
        self.online.len()
    }

    /// Authoritative chat sequence watermark.
    ///
    /// Advances only when a `chat` line is accepted; it is deliberately
    /// excluded from [`Self::checksum`] and does not advance the tick. Clients
    /// use it to plan catch-up, then call `chat_since { after }` for lines.
    #[must_use]
    pub fn chat_seq(&self) -> u64 {
        self.chat_seq
    }

    /// Current authoritative snapshot.
    ///
    /// Interest fields describe this session's viewport; they are not part of
    /// the checksum and do not imply that entity or terrain streaming exists.
    #[must_use]
    pub fn snapshot(&self) -> ServerMessage {
        ServerMessage::Snapshot {
            tick: self.tick,
            population: self.population,
            balance: self.balance_units(),
            checksum: self.checksum(),
            interest_center: self.interest_center,
            interest_radius_m: self.interest_radius_m,
            visible_roads: self.visible_roads(),
            chat_seq: self.chat_seq,
            paused: self.paused,
        }
    }

    /// Validate and apply one command on the default session, returning exactly
    /// one response.
    ///
    /// This is the single-session convenience wrapper used by tests and the
    /// single-connection loopbacks. It operates on the default session slot; a
    /// multi-connection harness must use [`Self::apply_session`] instead. A
    /// successful `resume` produces two messages (`welcome`, then `snapshot`);
    /// a successful `set_interest` produces `snapshot`, then `interest_view`.
    /// This method returns the first message and drops the rest. Transport code
    /// must use [`Self::apply_all`] or [`Self::apply_session`].
    ///
    /// The batch order is fixed:
    ///
    /// 1. closed sessions reject everything;
    /// 2. `hello`/`resume` sequencing (`hello.duplicate`, `hello.resumable`,
    ///    `resume.duplicate`, then `not_hello`);
    /// 3. role authorization ([`codes::FORBIDDEN`]);
    /// 4. the deterministic token bucket ([`codes::RATE_LIMITED`]);
    /// 5. payload validation and mutation.
    ///
    /// A rejection never mutates simulation state. Every command, accepted or
    /// rejected, is recorded in the bounded audit ring.
    pub fn apply(&mut self, command: &ClientCommand) -> ServerMessage {
        self.apply_all(command)
            .into_iter()
            .next()
            .expect("every command yields at least one response")
    }

    /// Validate and apply one command, returning every response it produces.
    ///
    /// Most commands yield one message. A successful `resume` yields
    /// `welcome { resumed: true }` followed by the current `snapshot`, and a
    /// successful `set_interest` yields `snapshot` followed by the filtered
    /// `interest_view`. Rejections never mutate simulation state.
    ///
    /// This is [`Self::apply_all_decided`] with the decision discarded.
    pub fn apply_all(&mut self, command: &ClientCommand) -> Vec<ServerMessage> {
        self.apply_all_decided(command).0
    }

    /// Validate and apply one command and return its responses and decision.
    ///
    /// The batch order is the same as [`Self::apply`]. The returned
    /// [`CommandDecision`] is read after [`Self::evaluate`], so a successful
    /// `hello` records the identity it just assigned and a rejected command
    /// records the role that denied it. The decision is not stored in the
    /// world and never affects the checksum or the save bytes.
    pub fn apply_all_decided(
        &mut self,
        command: &ClientCommand,
    ) -> (Vec<ServerMessage>, CommandDecision) {
        self.commands = self.commands.saturating_add(1);
        let (messages, code) = self.evaluate(command);
        let audit_tag = if matches!(command, ClientCommand::Logout) {
            "auth_logout"
        } else {
            command.tag()
        };
        self.record_audit(audit_tag, code);
        let accepted = audit_code_accepted(code);
        if self.hello && accepted {
            self.last_seen_tick = self.tick;
        }
        let decision = CommandDecision {
            tick: self.tick,
            player_id: self.player_id.map_or(0, PlayerId::get),
            role: self.role,
            tag: command.tag(),
            code,
            accepted,
        };
        (messages, decision)
    }

    fn evaluate(&mut self, command: &ClientCommand) -> (Vec<ServerMessage>, &'static str) {
        if self.closed {
            return reject_with(
                crate::protocol::codes::SESSION_CLOSED,
                "session is already closed",
            );
        }

        // D-041: a ban installed while this session is live evicts it on its
        // next non-exit command. `disconnect`/`logout` still run so the
        // session's locks, roster entry, and resume window are cleaned up.
        // The rejection is audited like any other command and the listener
        // closes the socket after writing it.
        let auth_now = self.auth.as_ref().map_or(0, |auth| auth.now_secs());
        let banned = self.hello
            && !matches!(command, ClientCommand::Disconnect | ClientCommand::Logout)
            && (self.peer_ip_banned()
                || self.account.as_ref().is_some_and(|account| {
                    self.auth
                        .as_ref()
                        .and_then(AuthState::bans)
                        .is_some_and(|bans| bans.is_banned(account, auth_now))
                }));
        if banned {
            self.closed = true;
            if let Some(auth) = self.auth.as_mut() {
                auth.note_banned_attempt();
            }
            return reject_with(
                crate::auth::codes::AUTH_BANNED,
                "this account is banned by the operator",
            );
        }

        // Handshake sequencing comes before role and rate checks so a
        // duplicate, resumable, or pre-hello command keeps its stable code.
        self.tick_vote();
        match command {
            ClientCommand::AuthJoin { .. } => {}
            ClientCommand::Hello { .. } if self.hello => {
                return reject_with(
                    crate::protocol::codes::HELLO_DUPLICATE,
                    "hello was already accepted",
                );
            }
            ClientCommand::Hello { .. } => {
                if let Some(window) = self.resume_window.as_mut() {
                    if window.is_open_at(self.tick) {
                        window.hello_attempts = window.hello_attempts.saturating_add(1);
                        if window.hello_attempts < MAX_HELLO_RESUME_ATTEMPTS {
                            return reject_with(
                                codes::HELLO_RESUMABLE,
                                format!(
                                    "a disconnected session can resume until tick {}; \
                                     send `resume` or retry hello",
                                    window.deadline_tick
                                ),
                            );
                        }
                    }
                    // Expired, or a bounded number of fresh hellos: abandon
                    // the stale window so a client that lost its token can
                    // start a new session.
                    self.resume_window = None;
                }
            }
            ClientCommand::Resume { .. } | ClientCommand::Disconnect | ClientCommand::Logout => {}
            _ if !self.hello => {
                return reject_with(
                    codes::NOT_HELLO,
                    format!(
                        "`{}` requires a successful hello or resume first",
                        command.tag()
                    ),
                );
            }
            _ => {}
        }

        let required = ClientRole::required_role_for(command);
        if !self.role.allows(required) {
            return reject_with(
                codes::FORBIDDEN,
                format!(
                    "`{}` requires the {} role; this session is {}",
                    command.tag(),
                    required.as_str(),
                    self.role.as_str()
                ),
            );
        }

        // Handshake commands are never throttled: a client must always be able
        // to close or reclaim its session.
        let now = self.rate_clock_ms();
        if !matches!(command, ClientCommand::Disconnect | ClientCommand::Logout)
            && !self.rate.try_consume(now)
        {
            return reject_with(
                codes::RATE_LIMITED,
                format!(
                    "command rate exceeded (nominal {RATE_CREDITS_PER_SECOND} credits/s, \
                     burst {RATE_BURST_CREDITS}); wait for the next tick"
                ),
            );
        }

        // D-035: a world opened without its required pack is inspection-only.
        // Refuse commands that would mutate or reinterpret content/state before
        // any handler runs; session lifecycle and read-only queries still work.
        if self.content_read_only && command_mutates_read_only_world(command) {
            return reject_with(
                crate::protocol::codes::CONTENT_READ_ONLY,
                "this world was opened without its required content pack; restore the pack and load it again before mutating",
            );
        }

        match command {
            ClientCommand::AuthJoin {
                account,
                credential,
            } => {
                if self.hello {
                    return reject_with(
                        crate::protocol::codes::HELLO_DUPLICATE,
                        "this session is already authenticated",
                    );
                }
                // IP bans are checked before any credential work: the peer
                // address is not a secret, so this cannot enumerate accounts.
                if self.peer_ip_banned() {
                    if let Some(auth) = self.auth.as_mut() {
                        auth.note_banned_attempt();
                    }
                    return reject_with(
                        crate::auth::codes::AUTH_BANNED,
                        "this address is banned by the operator",
                    );
                }
                let Some(auth) = self.auth.as_mut() else {
                    return reject_with(
                        crate::auth::codes::AUTH_REQUIRED,
                        "this server has no account store",
                    );
                };
                let record = match auth.verify(account, credential) {
                    Ok(record) => record,
                    Err(error) => return reject_with(error.code(), error.to_string()),
                };
                // The display name is the online-roster key and the vote
                // identity, so a second live session for one account would
                // duplicate it. Reject before issuing a token.
                if self.online.contains(&record.display_name) {
                    return reject_with(
                        codes::PLAYER_NAME_DUPLICATE,
                        "another session is already using that player name",
                    );
                }
                let role = ClientRole::from(record.role);
                let player_id = match self.resolve_player_id(&record.display_name) {
                    Ok(player_id) => player_id,
                    Err(code) => {
                        return reject_with(code, "account name cannot be assigned an identity")
                    }
                };
                let issued = match self
                    .auth
                    .as_mut()
                    .expect("auth checked above")
                    .issue(record.account_id.clone())
                {
                    Ok(issued) => issued,
                    Err(error) => return reject_with(error.code(), error.to_string()),
                };
                self.auth_family = Some(issued.claims.session_family);
                self.account = Some(record.account_id.clone());
                self.hello = true;
                self.player = Some(record.display_name.clone());
                self.player_id = Some(player_id);
                self.role = role;
                self.online.insert(record.display_name.clone());
                self.prune_superseded_sessions(player_id);
                self.closed = false;
                self.resume_window = None;
                self.last_seen_tick = self.tick;
                self.refresh_checksum();
                self.record_audit(AUDIT_JOIN_TAG, AUDIT_JOIN);
                accepted(ServerMessage::AuthJoined {
                    account_id: record.account_id.to_string(),
                    player_id: player_id.get(),
                    session_token: issued.token.to_wire(),
                    expires_at: issued.claims.expires_at,
                })
            }
            ClientCommand::Hello {
                protocol_version,
                content_hash,
                player_name,
            } => {
                // D-041: an auth-enabled server never binds identity from a
                // client-chosen name. Authentication is the only entry point.
                if self.auth.is_some() {
                    return reject_with(
                        crate::auth::codes::AUTH_REQUIRED,
                        "this server requires an authenticated join",
                    );
                }
                if let Err(rejection) = validate_hello(*protocol_version, content_hash, player_name)
                {
                    return from_rejection(rejection);
                }
                if let Some(expected) = &self.content_hash {
                    if content_hash != expected {
                        return reject_with(
                            crate::protocol::codes::CONTENT_HASH_MISMATCH,
                            "client content registry does not match the server pin",
                        );
                    }
                }
                if self.online.contains(player_name) {
                    return reject_with(
                        codes::PLAYER_NAME_DUPLICATE,
                        "another session is already using that player name",
                    );
                }
                let player_id = match self.resolve_player_id(player_name) {
                    Ok(player_id) => player_id,
                    Err(code) => {
                        return reject_with(
                            code,
                            "the player name cannot be assigned a stable identity",
                        );
                    }
                };
                self.hello = true;
                self.player = Some(player_name.clone());
                self.player_id = Some(player_id);
                self.online.insert(player_name.clone());
                self.prune_superseded_sessions(player_id);
                self.closed = false;
                self.resume_window = None;
                self.last_seen_tick = self.tick;
                self.refresh_checksum();
                accepted(welcome(self, false))
            }
            ClientCommand::Resume {
                session_id,
                last_tick,
            } => self.apply_resume(session_id, *last_tick),
            ClientCommand::JournalRollbackPreview { .. }
            | ClientCommand::JournalRollbackApply { .. } => reject_with(
                crate::protocol::codes::JOURNAL_UNAVAILABLE,
                "journal rollback requires the listener boundary ring",
            ),
            ClientCommand::Kick { .. } => reject_with(
                codes::FORBIDDEN,
                "kick requires the shared listener and an authenticated admin",
            ),
            ClientCommand::Ban { .. }
            | ClientCommand::Unban { .. }
            | ClientCommand::BanIp { .. }
            | ClientCommand::UnbanIp { .. }
            | ClientCommand::ListBans => reject_with(
                codes::FORBIDDEN,
                "ban requires the shared listener and an authenticated admin",
            ),
            ClientCommand::Logout => {
                if !self.hello {
                    return reject_with(
                        crate::auth::codes::AUTH_REQUIRED,
                        "logout requires an authenticated session",
                    );
                }
                if let (Some(auth), Some(family)) = (self.auth.as_mut(), self.auth_family) {
                    auth.tokens_mut().revoke_family(family);
                }
                // An explicit logout ends the session without a resume
                // window, so the identity's locks would otherwise leak until
                // expiry. Release them under the same last-session policy the
                // disconnect path uses, before the identity is cleared.
                if let Some(player_id) = self.player_id {
                    let another_session =
                        self.other_session_for_player(player_id, self.active_connection);
                    self.release_locks_on_session_end(player_id, another_session);
                }
                if let Some(player) = self.player.take() {
                    self.online.remove(&player);
                }
                self.hello = false;
                self.player_id = None;
                self.auth_family = None;
                self.account = None;
                self.resume_window = None;
                self.closed = true;
                (vec![ServerMessage::Goodbye], AUDIT_LOGOUT)
            }
            ClientCommand::Disconnect => {
                let was_active = self.hello;
                self.closed = true;
                self.hello = false;
                if was_active {
                    self.remember_disconnect();
                }
                accepted(ServerMessage::Goodbye)
            }
            ClientCommand::Ping { nonce } => accepted(ServerMessage::Pong { nonce: *nonce }),
            ClientCommand::Chat { text } => self.apply_chat(text),
            ClientCommand::ChatSince { after } => self.apply_chat_since(*after),
            ClientCommand::TimeControl { action } => self.apply_time_control(*action),
            ClientCommand::SetTax {
                resident_rate,
                business_rate,
            } => {
                if let Err(rejection) = validate_tax_rates(*resident_rate, *business_rate) {
                    return from_rejection(rejection);
                }
                self.economy
                    .set_taxes(f64::from(*resident_rate), f64::from(*business_rate));
                self.tick = self.tick.saturating_add(1);
                self.refresh_checksum();
                accepted(self.snapshot())
            }
            ClientCommand::PlaceRoad { start, end } => self.apply_place_road(*start, *end),
            ClientCommand::SetRoadWidth { road_id, width_m } => {
                self.apply_set_road_width(*road_id, *width_m)
            }
            ClientCommand::SetWorkshopRecipe {
                placement_id,
                recipe_id,
            } => self.apply_set_workshop_recipe(*placement_id, recipe_id),
            ClientCommand::PlaceBlueprint {
                blueprint_hash,
                x,
                z,
                rotation,
            } => self.apply_place_blueprint(blueprint_hash, *x, *z, *rotation),
            ClientCommand::MoveBuilding {
                placement_id,
                x,
                z,
                rotation,
            } => self.apply_move_building(*placement_id, *x, *z, *rotation),
            ClientCommand::MoveBuildings { moves } => self.apply_move_buildings(moves),
            ClientCommand::FoundSettlement {
                name,
                x,
                z,
                radius_m,
            } => self.apply_found_settlement(name, *x, *z, *radius_m),
            ClientCommand::SettlementList { after_id, limit } => {
                self.apply_settlement_list(*after_id, *limit)
            }
            ClientCommand::PlayerList { after_id, limit } => {
                self.apply_player_list(*after_id, *limit)
            }
            ClientCommand::SettlementInvite {
                settlement_id,
                player_id,
                role,
                expected_revision,
            } => self.apply_settlement_invite(*settlement_id, *player_id, role, *expected_revision),
            ClientCommand::SettlementSetRole {
                settlement_id,
                player_id,
                role,
                expected_revision,
            } => {
                self.apply_settlement_set_role(*settlement_id, *player_id, role, *expected_revision)
            }
            ClientCommand::SettlementRemoveMember {
                settlement_id,
                player_id,
                expected_revision,
            } => {
                self.apply_settlement_remove_member(*settlement_id, *player_id, *expected_revision)
            }
            ClientCommand::SettlementClaim {
                settlement_id,
                expected_revision,
            } => self.apply_settlement_claim(*settlement_id, *expected_revision),
            ClientCommand::SettlementAt { x, z } => self.apply_settlement_at(*x, *z),
            ClientCommand::SettlementRename {
                settlement_id,
                name,
                expected_revision,
            } => self.apply_settlement_rename(*settlement_id, name, *expected_revision),
            ClientCommand::SettlementTransfer {
                settlement_id,
                player_id,
                expected_revision,
            } => self.apply_settlement_transfer(*settlement_id, *player_id, *expected_revision),
            ClientCommand::SettlementSetTax {
                settlement_id,
                rate,
            } => self.apply_settlement_set_tax(*settlement_id, *rate),
            ClientCommand::SettlementRelease {
                settlement_id,
                expected_revision,
            } => self.apply_settlement_release(*settlement_id, *expected_revision),
            ClientCommand::BlueprintLock { hash } => self.apply_blueprint_lock(hash),
            ClientCommand::BlueprintUnlock { hash } => self.apply_blueprint_unlock(hash),
            ClientCommand::BlueprintLocks => self.apply_blueprint_locks(),
            ClientCommand::EditPlacementVoxels {
                placement_id,
                expected_revision,
                edits,
            } => self.apply_edit_placement_voxels(*placement_id, *expected_revision, edits),
            ClientCommand::PlacementEdits {
                placement_id,
                after_revision,
            } => self.apply_placement_edits(*placement_id, *after_revision),
            ClientCommand::AuditLog {
                limit,
                tag,
                accepted,
                role,
            } => self.apply_audit_log(*limit, tag.as_deref(), *accepted, role.as_deref()),
            ClientCommand::ContentDefinition { kind, id } => {
                if !core_city::runtime_content::is_definition_kind(kind) {
                    return reject_with(
                        crate::protocol::codes::CONTENT_DEFINITION_KIND,
                        "kind must be materials, props, rooms, recipes, buildings, or tech",
                    );
                }
                let resolved = self.runtime_content.as_deref().and_then(|runtime| {
                    let name = runtime.definition_name_key(kind, id)?;
                    let definition = runtime.definition_value(kind, id)?;
                    Some((name.to_string(), definition))
                });
                let found = resolved.is_some();
                let (name, definition) = match resolved {
                    Some((name, definition)) => (Some(name), Some(definition)),
                    None => (None, None),
                };
                let (pack_id, pack_version) = match (found, self.content.as_ref()) {
                    (true, Some(content)) => (
                        Some(content.pack_id.clone()),
                        Some(content.pack_version.clone()),
                    ),
                    _ => (None, None),
                };
                accepted(ServerMessage::ContentDefinition {
                    kind: kind.clone(),
                    id: id.clone(),
                    found,
                    source: found.then(|| "live".to_string()),
                    name,
                    pack_id,
                    pack_version,
                    definition,
                })
            }
            ClientCommand::ServerStatus => self.apply_server_status(),
            ClientCommand::SetInterest {
                center_x,
                center_z,
                radius_m,
            } => self.apply_set_interest(*center_x, *center_z, *radius_m),
            ClientCommand::TimeVote { action, time } => self.apply_time_vote(*action, *time),
        }
    }

    fn apply_time_vote(
        &mut self,
        action: crate::protocol::VoteAction,
        time: Option<TimeAction>,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(player) = self.player.clone() else {
            return reject_with(codes::NOT_HELLO, "send `hello` before voting");
        };
        let result = match action {
            crate::protocol::VoteAction::Call => match time {
                Some(time) => self
                    .vote
                    .call(&player, time, self.online.iter().cloned(), self.tick),
                None => return reject_with(codes::VOTE_UNAVAILABLE, "`call` requires `time`"),
            },
            crate::protocol::VoteAction::Yes => self.vote.vote(&player, true, self.tick),
            crate::protocol::VoteAction::No => self.vote.vote(&player, false, self.tick),
            crate::protocol::VoteAction::Cancel => self.vote.cancel(self.tick),
        };
        if let Err(error) = result {
            let rejection = error.into_rejection();
            return reject_with(rejection.code, rejection.message);
        }
        self.tick_vote();
        accepted(self.vote_status())
    }

    fn tick_vote(&mut self) {
        // `TimeVote::tick` resolves an open vote; a ballot cast through
        // `TimeVote::vote` can resolve immediately instead, in which case
        // `tick` is already a no-op. Drain the queued outcome so a passed
        // pause/resume is applied exactly once in both paths.
        let _ = self.vote.tick(self.tick, self.online.iter().cloned());
        if let Some(outcome) = self.vote.take_outcome() {
            self.apply_vote_outcome(&outcome);
        }
    }

    fn apply_vote_outcome(&mut self, outcome: &crate::vote::VoteOutcome) {
        if outcome.result != crate::vote::VoteState::Passed {
            return;
        }
        match outcome.action {
            TimeAction::Pause => self.paused = true,
            TimeAction::Resume => self.paused = false,
            _ => return,
        }
        self.vote.mark_effect_applied();
        self.refresh_checksum();
    }

    fn vote_status(&self) -> ServerMessage {
        ServerMessage::TimeVoteStatus {
            vote_id: self.vote.vote_id(),
            state: self.vote.state().as_str().to_string(),
            action: self
                .vote
                .action
                .map(crate::vote::action_name)
                .map(str::to_string),
            initiator: self.vote.initiator.clone(),
            yes: u32::try_from(self.vote.yes.len()).unwrap_or(u32::MAX),
            no: u32::try_from(self.vote.no.len()).unwrap_or(u32::MAX),
            online: u32::try_from(self.vote.online_at_start.len()).unwrap_or(u32::MAX),
            started_tick: self.vote.started_tick,
            ends_tick: self.vote.ends_tick,
            cooldown_until: self.vote.cooldown_until,
            paused: self.paused,
            clock: self.tick,
            checksum: self.vote.checksum(),
        }
    }

    /// Validate a reconnect claim without changing simulation state.
    ///
    /// The token is checked before the grace window so a wrong token never
    /// reveals whether a session is resumable. A token can name the active
    /// session (the legacy single-slot path) or a session parked under another
    /// connection id; adopting a parked session moves only that session's
    /// player, role, viewport, audit ring, and rate bucket onto this
    /// connection. Other online players keep their sessions.
    fn apply_resume(&mut self, token: &str, last_tick: u64) -> (Vec<ServerMessage>, &'static str) {
        if self.hello {
            return reject_with(
                codes::RESUME_DUPLICATE,
                "a session is already active; only a disconnected session can resume",
            );
        }
        if token.is_empty() {
            return reject_with(codes::RESUME_UNKNOWN, "resume token must not be empty");
        }
        if self.auth.is_some() {
            return self.apply_auth_resume(token, last_tick);
        }
        if token != self.session_token() {
            return self.adopt_parked_session(token, last_tick);
        }
        let Some((deadline_tick, player)) = self
            .resume_window
            .as_ref()
            .map(|window| (window.deadline_tick, window.player.clone()))
        else {
            return reject_with(
                codes::RESUME_UNKNOWN,
                "no disconnected session is waiting to resume",
            );
        };
        if self.tick > deadline_tick {
            self.resume_window = None;
            return reject_with(
                codes::RESUME_EXPIRED,
                format!(
                    "the reconnect window closed at tick {deadline_tick}; the current tick is {}",
                    self.tick
                ),
            );
        }
        if last_tick > self.tick {
            return reject_with(
                codes::RESUME_STALE,
                format!(
                    "last_tick {last_tick} is ahead of the authoritative tick {}",
                    self.tick
                ),
            );
        }

        let player_id = match player.as_deref() {
            Some(name) => match self.resolve_player_id(name) {
                Ok(player_id) => Some(player_id),
                Err(code) => {
                    return reject_with(
                        code,
                        "the resumed player name cannot be assigned a stable identity",
                    );
                }
            },
            None => None,
        };
        self.resume_window = None;
        self.player_id = player_id;
        if let Some(player) = player {
            self.player = Some(player.clone());
            self.online.insert(player);
        }
        self.hello = true;
        self.closed = false;
        self.last_seen_tick = self.tick;
        if let Some(player_id) = player_id {
            self.prune_superseded_sessions(player_id);
            self.renew_player_locks(player_id);
        }
        accepted_all(vec![welcome(self, true), self.snapshot()])
    }

    /// Resume an auth-enabled session with a server-issued token.
    ///
    /// The token replaces the dev reconnect handle and is the only credential:
    /// it resolves the account and role server-side. The presented generation
    /// is rotated to generation + 1 with the same absolute expiry, so the old
    /// token can never be replayed. The rotated token travels back in the
    /// resumed `welcome`, matching the documented `resume` contract without a
    /// new frame type.
    fn apply_auth_resume(
        &mut self,
        token: &str,
        last_tick: u64,
    ) -> (Vec<ServerMessage>, &'static str) {
        let parsed = match crate::auth::token::SessionToken::parse(token) {
            Ok(parsed) => parsed,
            Err(error) => return reject_with(error.code(), error.to_string()),
        };
        // A banned address cannot resume either, even with a token minted
        // before the ban. The family is not revoked, so lifting the ban lets
        // the same token resume again.
        if self.peer_ip_banned() {
            if let Some(auth) = self.auth.as_mut() {
                auth.note_banned_attempt();
            }
            return reject_with(
                crate::auth::codes::AUTH_BANNED,
                "this address is banned by the operator",
            );
        }
        if last_tick > self.tick {
            return reject_with(
                codes::RESUME_STALE,
                format!(
                    "last_tick {last_tick} is ahead of the authoritative tick {}",
                    self.tick
                ),
            );
        }
        let claims = match self.auth.as_mut() {
            Some(auth) => match auth.authenticate(&parsed) {
                Ok(claims) => claims,
                Err(error) => return reject_with(error.code(), error.to_string()),
            },
            None => {
                return reject_with(
                    crate::auth::codes::AUTH_REQUIRED,
                    "this server has no account store",
                )
            }
        };
        let auth_now = self.auth.as_ref().map_or(0, |auth| auth.now_secs());
        if self
            .auth
            .as_ref()
            .and_then(AuthState::bans)
            .is_some_and(|bans| bans.is_banned(&claims.account_id, auth_now))
        {
            if let Some(auth) = self.auth.as_mut() {
                auth.note_banned_attempt();
            }
            return reject_with(
                crate::auth::codes::AUTH_BANNED,
                "this account is banned by the operator",
            );
        }
        let Some(record) = self
            .auth
            .as_ref()
            .and_then(|auth| auth.record_for(&claims.account_id))
            .cloned()
        else {
            return reject_with(
                crate::auth::codes::AUTH_INVALID,
                "the authenticated account is no longer available",
            );
        };
        if record.disabled {
            return reject_with(crate::auth::codes::ACCOUNT_DISABLED, "account is disabled");
        }
        // Resume already requires `!hello`, so a roster hit here is a
        // different live session for the same account. A rotating token must
        // not create two sessions sharing one display name.
        if self.online.contains(&record.display_name) {
            return reject_with(
                codes::PLAYER_NAME_DUPLICATE,
                "another session is already using that player name",
            );
        }
        // Auth mode keeps the same reconnect window as the dev path. It lives
        // on the active slot when the connection dropped in place, or on the
        // parked session that owns this token's family after a connection
        // switch. A token alone is not enough: without an open retained window
        // the resume is unknown, and an expired window is closed and rejected.
        let retained = match self.resume_window.as_ref() {
            Some(window) => Some((None, window.deadline_tick)),
            None => self
                .sessions
                .iter()
                .find(|(_, state)| {
                    state.auth_family == Some(claims.session_family)
                        && state.resume_window.is_some()
                })
                .map(|(connection_id, state)| {
                    (
                        Some(*connection_id),
                        state
                            .resume_window
                            .as_ref()
                            .expect("window checked above")
                            .deadline_tick,
                    )
                }),
        };
        let Some((parked_connection, deadline_tick)) = retained else {
            return reject_with(
                codes::RESUME_UNKNOWN,
                "no disconnected session is waiting to resume",
            );
        };
        if self.tick > deadline_tick {
            match parked_connection {
                Some(connection_id) => {
                    if let Some(state) = self.sessions.get_mut(&connection_id) {
                        state.resume_window = None;
                    }
                }
                None => self.resume_window = None,
            }
            return reject_with(
                codes::RESUME_EXPIRED,
                format!(
                    "the reconnect window closed at tick {deadline_tick}; the current tick is {}",
                    self.tick
                ),
            );
        }
        let role = ClientRole::from(record.role);
        let player_id = match self.resolve_player_id(&record.display_name) {
            Ok(player_id) => player_id,
            Err(code) => return reject_with(code, "account name cannot be assigned an identity"),
        };
        let rotated = match self
            .auth
            .as_mut()
            .expect("auth checked above")
            .rotate(&parsed)
        {
            Ok(rotated) => rotated,
            Err(error) => return reject_with(error.code(), error.to_string()),
        };
        self.auth_family = Some(rotated.claims.session_family);
        self.account = Some(record.account_id.clone());
        self.hello = true;
        self.player = Some(record.display_name.clone());
        self.player_id = Some(player_id);
        self.role = role;
        self.online.insert(record.display_name);
        self.prune_superseded_sessions(player_id);
        self.closed = false;
        if let Some(connection_id) = parked_connection {
            self.sessions.remove(&connection_id);
        }
        self.resume_window = None;
        self.last_seen_tick = self.tick;
        self.renew_player_locks(player_id);
        self.refresh_checksum();
        accepted_all(vec![
            welcome_with_token(self, true, &rotated.token.to_wire()),
            self.snapshot(),
        ])
    }

    /// Adopt a disconnected session parked under a different connection id.
    ///
    /// Rejections leave every session untouched except for clearing an expired
    /// window, matching the single-slot path. A successful claim removes the
    /// parked record and installs it on the calling connection, so the old
    /// connection id can no longer resume or vote as that player.
    fn adopt_parked_session(
        &mut self,
        token: &str,
        last_tick: u64,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(connection_id) = self.parked_session_by_token(token) else {
            return reject_with(
                codes::RESUME_UNKNOWN,
                "resume token does not match any session in this world",
            );
        };
        let state = self.sessions.get(&connection_id).expect("token was found");
        if state.hello {
            return reject_with(
                codes::RESUME_DUPLICATE,
                "that session is already active on another connection",
            );
        }
        let Some(deadline_tick) = state
            .resume_window
            .as_ref()
            .map(|window| window.deadline_tick)
        else {
            return reject_with(
                codes::RESUME_UNKNOWN,
                "no disconnected session is waiting to resume",
            );
        };
        if self.tick > deadline_tick {
            if let Some(state) = self.sessions.get_mut(&connection_id) {
                state.resume_window = None;
            }
            return reject_with(
                codes::RESUME_EXPIRED,
                format!(
                    "the reconnect window closed at tick {deadline_tick}; the current tick is {}",
                    self.tick
                ),
            );
        }
        if last_tick > self.tick {
            return reject_with(
                codes::RESUME_STALE,
                format!(
                    "last_tick {last_tick} is ahead of the authoritative tick {}",
                    self.tick
                ),
            );
        }

        let player = self
            .sessions
            .get(&connection_id)
            .and_then(|state| state.resume_window.as_ref())
            .and_then(|window| window.player.clone());
        let player_id = match player.as_deref() {
            Some(name) => match self.resolve_player_id(name) {
                Ok(player_id) => Some(player_id),
                Err(code) => {
                    return reject_with(
                        code,
                        "the resumed player name cannot be assigned a stable identity",
                    );
                }
            },
            None => None,
        };

        let mut state = self
            .sessions
            .remove(&connection_id)
            .expect("token was found");
        state.player_id = player_id;
        state.resume_window = None;
        state.hello = true;
        state.closed = false;
        state.last_seen_tick = self.tick;
        self.install_session(state);
        if let Some(player) = player {
            self.player = Some(player.clone());
            self.online.insert(player);
        }
        self.hello = true;
        self.closed = false;
        self.last_seen_tick = self.tick;
        if let Some(player_id) = player_id {
            self.prune_superseded_sessions(player_id);
            self.renew_player_locks(player_id);
        }
        accepted_all(vec![welcome(self, true), self.snapshot()])
    }

    fn apply_time_control(&mut self, action: TimeAction) -> (Vec<ServerMessage>, &'static str) {
        match action {
            TimeAction::Pause => self.paused = true,
            TimeAction::Resume => self.paused = false,
            TimeAction::Step => {
                self.advance_unpaused(DAY_SECONDS);
            }
            TimeAction::Speed1x | TimeAction::Speed2x | TimeAction::Speed4x => {
                return reject_with(
                    codes::TIME_INVALID_ACTION,
                    "speed controls are not supported by the v0 authority executor",
                );
            }
        }
        self.refresh_checksum();
        accepted(self.snapshot())
    }

    fn apply_place_road(
        &mut self,
        start: [i32; 2],
        end: [i32; 2],
    ) -> (Vec<ServerMessage>, &'static str) {
        if let Err(rejection) = validate_road(start, end) {
            return from_rejection(rejection);
        }

        let dx = i64::from(end[0]) - i64::from(start[0]);
        let dz = i64::from(end[1]) - i64::from(start[1]);
        if dx != 0 && dz != 0 {
            return reject_with(
                codes::ROAD_NOT_AXIS_ALIGNED,
                "road must be horizontal or vertical; diagonals are not supported",
            );
        }
        let length = dx.abs() + dz.abs();
        if length > i64::from(MAX_WORLD_ROAD_LENGTH) {
            return reject_with(
                crate::protocol::codes::ROAD_TOO_LONG,
                format!(
                    "road length {length} exceeds the v0 maximum of {MAX_WORLD_ROAD_LENGTH} cells"
                ),
            );
        }
        if let Some(code) = self.road_conflict(start, end) {
            return reject_with(code, "road duplicates or overlaps an existing segment");
        }

        let request = RoadRequest {
            start,
            end,
            width_m: WORLD_ROAD_WIDTH_M,
            one_way: false,
        };
        match self.roads.add(&request, |_, _| PLACEHOLDER_GROUND_M) {
            Ok(_) => {
                self.tick = self.tick.saturating_add(1);
                self.refresh_checksum();
                accepted(self.snapshot())
            }
            Err(error) => reject_road_error(error),
        }
    }

    /// Additive authoritative `set_road_width`.
    ///
    /// Resizes one existing road segment in place through
    /// [`core_city::road::RoadStore::set_width`]. The id, endpoints, direction
    /// flag, surface tier, and all other world state are untouched. Validation
    /// order is fixed and every rejection mutates nothing:
    ///
    /// 1. payload: `road_id > 0` and width within `2..=24` m;
    /// 2. the road id exists;
    /// 3. idempotency: setting the current width returns the same result with
    ///    `changed = false` and does not advance the tick or checksums.
    ///
    /// A changed width advances the tick once, refreshes the world checksum,
    /// and reuses the per-session token bucket, audit ring, and the shared
    /// content-read-only freeze guard. Editing is allowed while paused, per
    /// D-021. The transport-only `Session` rejects the command with
    /// `road.width_unavailable`.
    fn apply_set_road_width(
        &mut self,
        road_id: u64,
        width_m: u8,
    ) -> (Vec<ServerMessage>, &'static str) {
        if let Err(rejection) = validate_set_road_width(road_id, width_m) {
            return from_rejection(rejection);
        }
        let previous_width = match self
            .roads
            .roads
            .iter()
            .find(|road| road.id == road_id)
            .map(|road| road.width_m)
        {
            Some(width) => width,
            None => return reject_road_error(RoadError::UnknownId { id: road_id }),
        };
        let segment = match self.roads.set_width(road_id, width_m) {
            Ok(segment) => segment,
            Err(error) => return reject_road_error(error),
        };
        let changed = previous_width != width_m;
        if changed {
            self.tick = self.tick.saturating_add(1);
            self.refresh_checksum();
        }
        let road_checksum = format!("{:016x}", self.roads.checksum());
        accepted(ServerMessage::SetRoadWidthResult {
            tick: self.tick,
            road_id,
            width_m: segment.width_m,
            changed,
            road_checksum,
            world_checksum: self.checksum(),
            road: RoadView {
                id: segment.id,
                start: segment.start,
                end: segment.end,
                width_m: segment.width_m,
                one_way: segment.one_way,
            },
        })
    }

    /// Additive authoritative `set_workshop_recipe`.
    ///
    /// Mirrors the single-player bridge `world_set_workshop_recipe`: it
    /// switches one existing workshop industry site through
    /// [`core_city::IndustryStore::set_recipe`], reusing the same validation
    /// order and stable refusal codes. Every rejection mutates nothing:
    ///
    /// 1. payload: `placement_id > 0` and a non-empty bounded `recipe_id`;
    /// 2. built-in recipe lookup (`unknown_recipe`, `recipe_not_workshop`);
    /// 3. placement existence and job slots when a placement store is open
    ///    (`no_world`, `unknown_placement`, `no_jobs`);
    /// 4. industry store open and same seed (`industry_closed`);
    /// 5. industry site exists and is a workshop (`unknown_site`,
    ///    `not_workshop`);
    /// 6. the site is not already using the recipe (`same_recipe`).
    ///
    /// The repeat check follows the bridge's `same_recipe` refusal and is
    /// idempotent in state: repeating the current recipe returns the same
    /// rejection and never advances the tick or changes either checksum. An
    /// accepted switch advances the tick once, refreshes the world checksum,
    /// and returns the canonical recipe identity plus industry summary and
    /// checksums. Editing is allowed while paused (D-021), and the command
    /// reuses the shared role, rate bucket, audit ring, journal, and
    /// content-read-only freeze guards. The transport-only `Session` rejects it
    /// with `recipe.unavailable`.
    fn apply_set_workshop_recipe(
        &mut self,
        placement_id: u64,
        recipe_id: &str,
    ) -> (Vec<ServerMessage>, &'static str) {
        if let Err(rejection) = validate_set_workshop_recipe(placement_id, recipe_id) {
            return from_rejection(rejection);
        }
        let Some(recipe) = core_city::Recipe::by_id(recipe_id) else {
            return reject_with(
                crate::protocol::codes::RECIPE_UNKNOWN,
                "unknown workshop recipe",
            );
        };
        if !recipe.workshop {
            return reject_with(
                crate::protocol::codes::RECIPE_NOT_WORKSHOP_RECIPE,
                "recipe does not need a workshop",
            );
        }
        let Some(placements) = self.placements.as_ref() else {
            return reject_with(
                crate::protocol::codes::RECIPE_NO_WORLD,
                "no world placement store is open",
            );
        };
        let Some(placement) = placements
            .placements
            .iter()
            .find(|placement| placement.id == placement_id)
        else {
            return reject_with(
                crate::protocol::codes::RECIPE_UNKNOWN_PLACEMENT,
                format!("placement {placement_id} does not exist"),
            );
        };
        if placement.job_slots == 0 {
            return reject_with(
                crate::protocol::codes::RECIPE_NO_JOBS,
                "an industry site needs at least one job slot",
            );
        }
        let seed = self.seed;
        let (site_count, workshop_sites, industry_checksum) = {
            let Some(industry) = self.industry.as_mut() else {
                return reject_with(
                    crate::protocol::codes::RECIPE_INDUSTRY_CLOSED,
                    "no industry store is open",
                );
            };
            if industry.seed != seed {
                return reject_with(
                    crate::protocol::codes::RECIPE_SEED_MISMATCH,
                    "the industry store belongs to a different seed",
                );
            }
            let Some(site) = industry.site(placement_id) else {
                return reject_with(
                    crate::protocol::codes::RECIPE_UNKNOWN_SITE,
                    format!("no industry site has placement id {placement_id}"),
                );
            };
            if !site.kind.is_workshop() {
                return reject_with(
                    crate::protocol::codes::RECIPE_NOT_WORKSHOP,
                    "site is not a workshop",
                );
            }
            if site.recipe.as_deref() == Some(recipe.id) {
                return reject_with(
                    crate::protocol::codes::RECIPE_SAME,
                    "workshop site already uses that recipe",
                );
            }
            if let Err(error) = industry.set_recipe(placement_id, recipe.id) {
                return reject_with(crate::protocol::codes::RECIPE_FAILED, error.to_string());
            }
            let workshop_sites = industry
                .sites
                .values()
                .filter(|site| site.kind.is_workshop())
                .count();
            (
                industry.site_count(),
                workshop_sites,
                format!("{:016x}", industry.checksum()),
            )
        };
        self.tick = self.tick.saturating_add(1);
        self.refresh_checksum();
        accepted(ServerMessage::SetWorkshopRecipeResult {
            tick: self.tick,
            placement_id,
            recipe_id: recipe.id.to_string(),
            recipe_name: recipe.name.to_string(),
            site_count,
            workshop_sites,
            industry_checksum,
            world_checksum: self.checksum(),
        })
    }

    /// Authoritative `place_blueprint` (D-032).
    ///
    /// The validation order is fixed and nothing mutates until every check has
    /// passed:
    ///
    /// 1. payload: hash shape, finite coordinates, rotation multiple of 90;
    /// 2. D-033 settlement `build` permission at the placement centre, when a
    ///    settlement contains it;
    /// 3. server library configured, hash resolves, the stored package loads
    ///    and its metadata is consistent;
    /// 4. idempotency: an exact existing placement (same canonical hash,
    ///    centre rounded to the millimetre, and rotation) returns its result
    ///    without a second charge;
    /// 5. district policy at the placement centre, when a same-seed registry
    ///    is configured;
    /// 6. settlement age against the blueprint's declared structure;
    /// 7. terrain/geometry/overlap against the placeholder flat sampler;
    /// 8. treasury affordability of the first D-028 installment.
    ///
    /// The permission check precedes library load and idempotency, so a repeat
    /// is only acknowledged for an actor who may still build there. Only after
    /// every check are the placement, construction site, charge, tick, and
    /// checksum committed. Every rejection leaves all state unchanged,
    /// including a placement or construction store created by this call.
    fn apply_place_blueprint(
        &mut self,
        blueprint_hash: &str,
        x: f64,
        z: f64,
        rotation: i32,
    ) -> (Vec<ServerMessage>, &'static str) {
        self.expire_blueprint_locks();
        if let Err(rejection) = validate_place_blueprint(blueprint_hash, x, z, rotation) {
            return from_rejection(rejection);
        }
        let hash = normalize_blueprint_hash(blueprint_hash)
            .expect("validate_place_blueprint checked the hash");
        let Ok(rotation_deg) = normalize_rotation(i64::from(rotation)) else {
            return reject_with(
                crate::protocol::codes::PLACEMENT_ROTATION_INVALID,
                format!("placement rotation {rotation} is not a multiple of 90 degrees"),
            );
        };
        if self.role != ClientRole::Admin {
            if let Some(lock) = self.blueprint_locks.get(&hash) {
                if Some(lock.player_id) != self.player_id.map(PlayerId::get) {
                    return reject_with(
                        crate::protocol::codes::BLUEPRINT_LOCKED,
                        format!("blueprint {hash} is locked by player #{}", lock.player_id),
                    );
                }
            }
        }
        if let Some((code, message)) = self.settlement_build_denial(x, z) {
            return reject_with(code, message);
        }
        let Some(library) = self.blueprint_library.as_ref() else {
            return reject_with(
                crate::protocol::codes::PLACEMENT_LIBRARY_UNAVAILABLE,
                "no blueprint library is configured on this server",
            );
        };
        let path = match library.resolve_checked(&hash) {
            Ok(Some(path)) => path,
            Ok(None) => {
                return reject_with(
                    crate::protocol::codes::PLACEMENT_PACKAGE_MISSING,
                    format!("blueprint package {hash} is not stored on this server"),
                )
            }
            Err(_) => {
                return reject_with(
                    crate::protocol::codes::PLACEMENT_PACKAGE_INVALID,
                    format!("blueprint package {hash} could not be resolved safely"),
                )
            }
        };
        let live_pack_id = self
            .content
            .as_ref()
            .map(|content| content.pack_id.as_str());
        // Resolve the library into the pure activation context before loading:
        // a package already stored in the library satisfies a declaration and
        // is registered with the placement instead of being reported missing.
        let activation_index = match self.activation_library_index(library) {
            Ok(index) => index,
            Err(_) => {
                return reject_with(
                    crate::protocol::codes::PLACEMENT_PACKAGE_INVALID,
                    format!("blueprint library for package {hash} could not be read"),
                )
            }
        };
        let mut active_ids: Vec<&str> =
            self.active_content_ids.iter().map(String::as_str).collect();
        for package in &activation_index.packages {
            if !active_ids.contains(&package.id.as_str()) {
                active_ids.push(package.id.as_str());
            }
        }
        if let Some(pack_id) = live_pack_id {
            if !active_ids.contains(&pack_id) {
                active_ids.push(pack_id);
            }
        }
        let registry = self.active_content_registry.as_ref();
        let loaded = if registry.is_some() || live_pack_id.is_some() {
            let provider = |id: &str, kind: DependencyKind| {
                if let Some(registry) = registry {
                    if registry.provides_kind(id, content_registry_kind(kind)) {
                        return true;
                    }
                }
                kind == DependencyKind::Mod && live_pack_id == Some(id)
            };
            load_tsbp_with_dependency_provider_issues(&path, &active_ids, Some(&provider))
        } else {
            load_tsbp_with_dependency_issues(&path, &active_ids)
        };
        let blueprint = match loaded {
            Ok(blueprint) => blueprint,
            Err(error) if !error.issues.is_empty() => {
                let missing = error
                    .issues
                    .iter()
                    .map(|issue| format!("{} ({})", issue.id, issue.reason.as_str()))
                    .collect::<Vec<_>>()
                    .join(", ");
                return reject_with(
                    crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY,
                    format!("blueprint package {hash} requires missing content: {missing}"),
                );
            }
            Err(error) => {
                return reject_with(
                    crate::protocol::codes::PLACEMENT_PACKAGE_INVALID,
                    format!(
                        "blueprint package {hash} failed validation: {}",
                        error.error
                    ),
                )
            }
        };
        let metadata = &blueprint.metadata;
        let metadata_error = if metadata.content_hash != hash {
            Some("the stored package content hash does not match its library address")
        } else if metadata.id.trim().is_empty() {
            Some("the blueprint id is empty")
        } else if metadata.name.trim().is_empty() {
            Some("the blueprint name is empty")
        } else if metadata
            .bounds_m
            .iter()
            .any(|value| !value.is_finite() || *value <= 0.0)
        {
            Some("the blueprint bounds must be finite and positive")
        } else if metadata.solid_voxels == 0 {
            Some("the blueprint has no solid voxels")
        } else if !metadata.stats.material_cost.is_finite() || metadata.stats.material_cost < 0.0 {
            Some("the blueprint material cost must be finite and non-negative")
        } else {
            None
        };
        if let Some(message) = metadata_error {
            return reject_with(
                crate::protocol::codes::PLACEMENT_PACKAGE_INVALID,
                format!("blueprint package {hash} is inconsistent: {message}"),
            );
        }
        // Dependency-aware activation: only a package that declares content
        // runs the resolver, so a dependency-free placement keeps the previous
        // save shape (and byte-identical JSON) exactly.
        let declares_dependencies = metadata
            .dependencies
            .mods
            .iter()
            .chain(metadata.dependencies.resource_packs.iter())
            .any(|id| {
                let id = id.trim();
                !id.is_empty() && id != "base"
            });
        let activation = if declares_dependencies {
            let activation_package = ActivationPackage::readable(
                metadata.id.clone(),
                metadata.content_hash.clone(),
                metadata.dependencies.clone(),
                vec![ActivationDefinition::blueprint(
                    metadata.id.clone(),
                    metadata.content_hash.clone(),
                )],
            );
            let activated = activate_with_dependencies(&activation_package, &activation_index);
            if !activated.is_activated() {
                let blocker = activated
                    .blockers
                    .first()
                    .expect("a refused activation always has a blocker");
                let code = if blocker.code == core_blueprint::BlockerCode::DependencyMissing {
                    crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY
                } else {
                    crate::protocol::codes::PLACEMENT_ACTIVATION_BLOCKED
                };
                return reject_with(
                    code,
                    format!(
                        "blueprint package {hash} activation failed: {} `{}` ({})",
                        blocker.code.as_str(),
                        blocker.id,
                        blocker.detail
                    ),
                );
            }
            Some(activated)
        } else {
            None
        };

        // A live pack owns placement prices. Recompute from the voxel counts
        // and the registry; never charge the package's authored number when a
        // pack is active. Base-only worlds keep the authored cost byte-for-byte.
        let material_cost = match self.placement_material_cost(&blueprint) {
            Ok(cost) => cost,
            Err(message) => {
                return reject_with(
                    crate::protocol::codes::PLACEMENT_PACKAGE_INVALID,
                    format!("blueprint package {hash} cannot be priced: {message}"),
                )
            }
        };
        let request = PlacementRequest {
            blueprint_id: metadata.id.clone(),
            blueprint_hash: hash.clone(),
            blueprint_path: placement_package_reference(&hash),
            name: metadata.name.clone(),
            bounds_m: metadata.bounds_m,
            center_x: x as f32,
            center_z: z as f32,
            rotation_deg,
            material_cost,
            resident_capacity: metadata.stats.resident_capacity,
            job_slots: metadata.stats.job_slots,
            solid_voxels: metadata.solid_voxels,
            structure: metadata.structure,
        };

        // Idempotency comes before policy, age, terrain, and overlap: a repeat
        // of the same accepted request is a success, not a second charge.
        if let Some(store) = self.placements.as_ref() {
            if let Some(existing) = store
                .placements
                .iter()
                .find(|placement| same_placement(placement, &request))
            {
                return accepted(ServerMessage::PlaceBlueprintResult {
                    tick: self.tick,
                    placement_id: existing.id,
                    blueprint_hash: existing.blueprint_hash.clone(),
                    placement_checksum: format!("{:016x}", store.checksum()),
                    world_checksum: self.checksum(),
                    placement: placement_view(existing),
                });
            }
        }

        if let Some(policies) = self.policies.as_ref() {
            if policies.seed == self.seed {
                if let Some(policy) = policies.policy_at([request.center_x, request.center_z]) {
                    if let Some(denial) = policy_placement_denial(policy, &request.blueprint_id) {
                        return reject_with(
                            crate::protocol::codes::PLACEMENT_POLICY_DENIED,
                            format!(
                                "district policy {} blocks placing blueprint {} here ({})",
                                policy.id,
                                request.blueprint_id,
                                denial.code()
                            ),
                        );
                    }
                }
            }
        }

        if let Some(structure) = request.structure.as_ref() {
            let age = AgeState::from_population(u64::from(self.population)).age;
            if let Some((_code, message)) = structure_age_error(structure, age) {
                return reject_with(crate::protocol::codes::PLACEMENT_AGE_LOCKED, message);
            }
        }

        let height_at = |_, _| PLACEHOLDER_GROUND_M;
        let plan = match self.placements.as_ref() {
            Some(store) => store.validate(&request, height_at),
            None => validate_placement(&request, &[], height_at),
        };
        if let Err(error) = plan {
            return reject_placement_error(error);
        }

        let first_installment = first_construction_payment(request.material_cost);
        if !self.economy.can_afford(first_installment) {
            return reject_with(
                crate::protocol::codes::PLACEMENT_INSUFFICIENT_FUNDS,
                format!(
                    "the first construction installment needs {first_installment:.2} but the treasury has {:.2}",
                    self.economy.balance
                ),
            );
        }

        let created_placements = self.placements.is_none();
        let created_construction = self.construction.is_none();
        let placement = {
            let store = self
                .placements
                .get_or_insert_with(|| PlacementStore::new(self.seed));
            match store.place(&request, height_at) {
                Ok(placement) => placement,
                Err(error) => {
                    if created_placements {
                        self.placements = None;
                    }
                    return reject_placement_error(error);
                }
            }
        };
        let site = self
            .construction
            .get_or_insert_with(|| {
                ConstructionStore::new(
                    SERVER_CONSTRUCTION_CREW_CAPACITY,
                    SERVER_CONSTRUCTION_MATERIALS_STOCK,
                )
            })
            .add_priced_site(placement.id, request.solid_voxels, request.material_cost)
            .map(|_| ());
        if let Err(error) = site {
            if let Some(store) = self.placements.as_mut() {
                store.remove(placement.id);
            }
            if created_placements {
                self.placements = None;
            }
            if created_construction {
                self.construction = None;
            }
            return reject_construction_error(error);
        }
        let paid = {
            let construction = self
                .construction
                .as_mut()
                .expect("the construction site was just created");
            settle_first_installment(
                &mut self.economy,
                construction,
                placement.id,
                first_installment,
            )
        };
        if !paid {
            if let Some(construction) = self.construction.as_mut() {
                construction.remove_site(placement.id);
            }
            if let Some(store) = self.placements.as_mut() {
                store.remove(placement.id);
            }
            if created_placements {
                self.placements = None;
            }
            if created_construction {
                self.construction = None;
            }
            return reject_with(
                crate::protocol::codes::PLACEMENT_INSUFFICIENT_FUNDS,
                "the treasury changed while placing; construction was cancelled",
            );
        }

        if let Some(activated) = activation {
            for entry in activated.entries {
                if !self
                    .activated_packages
                    .iter()
                    .any(|existing| existing.id == entry.id)
                {
                    self.activated_packages.push(entry);
                }
            }
            for entry in &self.activated_packages {
                if !self.active_content_ids.contains(&entry.id) {
                    self.active_content_ids.push(entry.id.clone());
                }
            }
            self.active_content_ids.sort();
            self.active_content_ids.dedup();
        }

        self.tick = self.tick.saturating_add(1);
        self.refresh_checksum();
        let placement_checksum = self.placements.as_ref().map_or(0, PlacementStore::checksum);
        accepted(ServerMessage::PlaceBlueprintResult {
            tick: self.tick,
            placement_id: placement.id,
            blueprint_hash: placement.blueprint_hash.clone(),
            placement_checksum: format!("{placement_checksum:016x}"),
            world_checksum: self.checksum(),
            placement: placement_view(&placement),
        })
    }

    /// Additive authoritative `move_building` (docs/101 B-134).
    ///
    /// Applies the same relocation rule as the single-player bridge
    /// (`world_move_placement`): [`PlacementStore::relocate`] rewrites only
    /// `center`, `rotation_deg`, `footprint_m`, and `foundation_m`. The id,
    /// insertion order, blueprint fields, name, material cost, condition and
    /// repair stamp, occupancy, and construction site stay untouched, and the
    /// treasury is never charged (`charge = 0.0`). No package library is
    /// needed because the request is rebuilt from the stored record.
    ///
    /// Validation order is fixed and every rejection mutates nothing:
    ///
    /// 1. payload target: finite/in-range coordinates and a rotation multiple
    ///    of 90 degrees;
    /// 2. the placement id exists;
    /// 3. a live blueprint lock held by another player
    ///    ([`crate::protocol::codes::BLUEPRINT_LOCKED`], Admin bypass);
    /// 4. D-033 settlement `build` permission at the origin and destination;
    /// 5. idempotency: moving to the placement's own current anchor/rotation
    ///    returns the existing record without advancing the tick, even if its
    ///    construction site is still open;
    /// 6. construction completion: a placement with a construction site in the
    ///    world's store refuses with
    ///    [`crate::protocol::codes::MOVE_NOT_COMPLETED`] while the site is not
    ///    complete. A completed site and a placement with no matching site
    ///    (including a world without a construction store) pass;
    /// 7. district policy at the destination;
    /// 8. core geometry: bounds, terrain, structure, and overlap with other
    ///    placements (never itself).
    fn apply_move_building(
        &mut self,
        placement_id: u64,
        x: f64,
        z: f64,
        rotation: i32,
    ) -> (Vec<ServerMessage>, &'static str) {
        self.expire_blueprint_locks();
        if let Err(rejection) = validate_move_building(x, z, rotation) {
            return from_rejection(rejection);
        }
        let Ok(rotation_deg) = normalize_rotation(i64::from(rotation)) else {
            return reject_with(
                crate::protocol::codes::PLACEMENT_ROTATION_INVALID,
                format!("placement rotation {rotation} is not a multiple of 90 degrees"),
            );
        };
        let Some(placement) = self
            .placements
            .as_ref()
            .and_then(|store| {
                store
                    .placements
                    .iter()
                    .find(|placement| placement.id == placement_id)
            })
            .cloned()
        else {
            return reject_with(
                crate::protocol::codes::MOVE_UNKNOWN_PLACEMENT,
                format!("placement {placement_id} does not exist"),
            );
        };
        if self.role != ClientRole::Admin {
            if let Some(lock) = self.blueprint_locks.get(&placement.blueprint_hash) {
                if Some(lock.player_id) != self.player_id.map(PlayerId::get) {
                    return reject_with(
                        crate::protocol::codes::BLUEPRINT_LOCKED,
                        format!(
                            "blueprint {} is locked by player #{}",
                            placement.blueprint_hash, lock.player_id
                        ),
                    );
                }
            }
        }
        if let Some((code, message)) = self
            .settlement_build_denial(
                f64::from(placement.center[0]),
                f64::from(placement.center[2]),
            )
            .or_else(|| self.settlement_build_denial(x, z))
        {
            return reject_with(code, message);
        }
        // An exact move to the current anchor/rotation is a no-op success,
        // matching `place_blueprint`'s exact-placement idempotency: it consumes
        // no tick and never re-charges or re-checks policy.
        if placement.rotation_deg == rotation_deg
            && centre_mm(placement.center[0]) == centre_mm(x as f32)
            && centre_mm(placement.center[2]) == centre_mm(z as f32)
        {
            let placement_checksum = self.placements.as_ref().map_or(0, PlacementStore::checksum);
            return accepted(ServerMessage::MoveBuildingResult {
                tick: self.tick,
                placement_id,
                blueprint_hash: placement.blueprint_hash.clone(),
                placement_checksum: format!("{placement_checksum:016x}"),
                world_checksum: self.checksum(),
                charge: 0.0,
                placement: placement_view(&placement),
            });
        }
        // An open construction site blocks relocation before policy or any
        // store mutation. Completed sites and no-site placements (including a
        // world without a construction store) stay movable; the exact no-op
        // above already returned without consulting this gate.
        if let Some(site) = self
            .construction
            .as_ref()
            .and_then(|store| store.site(placement_id))
        {
            if !site.is_complete() {
                return reject_with(
                    crate::protocol::codes::MOVE_NOT_COMPLETED,
                    format!(
                        "placement {placement_id} has an incomplete construction site (phase {})",
                        site.phase.code()
                    ),
                );
            }
        }
        if let Some(policies) = self.policies.as_ref() {
            if policies.seed == self.seed {
                if let Some(policy) = policies.policy_at([x as f32, z as f32]) {
                    if let Some(denial) = policy_placement_denial(policy, &placement.blueprint_id) {
                        return reject_with(
                            crate::protocol::codes::PLACEMENT_POLICY_DENIED,
                            format!(
                                "district policy {} blocks moving blueprint {} here ({})",
                                policy.id,
                                placement.blueprint_id,
                                denial.code()
                            ),
                        );
                    }
                }
            }
        }
        let request = PlacementRequest {
            blueprint_id: placement.blueprint_id,
            blueprint_hash: placement.blueprint_hash,
            blueprint_path: placement.blueprint_path,
            name: placement.name,
            bounds_m: placement.bounds_m,
            center_x: x as f32,
            center_z: z as f32,
            rotation_deg,
            material_cost: placement.material_cost,
            resident_capacity: placement.resident_capacity,
            job_slots: placement.job_slots,
            solid_voxels: placement.solid_voxels,
            structure: placement.structure,
        };
        let height_at = |_, _| PLACEHOLDER_GROUND_M;
        let Some(store) = self.placements.as_mut() else {
            return reject_with(
                crate::protocol::codes::MOVE_UNKNOWN_PLACEMENT,
                format!("placement {placement_id} does not exist"),
            );
        };
        let previous = match store.relocate(placement_id, &request, height_at) {
            Ok(previous) => previous,
            Err(error) => return reject_placement_error(error),
        };
        debug_assert_eq!(previous.id, placement_id);
        let moved = store
            .placements
            .iter()
            .find(|placement| placement.id == placement_id)
            .cloned()
            .expect("a relocated placement stays in the store");
        let placement_checksum = format!("{:016x}", store.checksum());

        self.tick = self.tick.saturating_add(1);
        self.refresh_checksum();
        accepted(ServerMessage::MoveBuildingResult {
            tick: self.tick,
            placement_id,
            blueprint_hash: moved.blueprint_hash.clone(),
            placement_checksum,
            world_checksum: self.checksum(),
            charge: 0.0,
            placement: placement_view(&moved),
        })
    }

    /// Additive atomic batch building move (`move_buildings`).
    ///
    /// Shares single-move payload validation (`validate_move_buildings`) and
    /// record/gate rules: existence, blueprint locks, settlement `build` at the
    /// origin and destination, exact no-op idempotency, construction
    /// completion, and destination policy. Every entry is evaluated against
    /// the authoritative state before anything mutates; changed entries then
    /// compute their core geometry and apply to a cloned placement store,
    /// where final footprints are checked pairwise so moved entries may not
    /// overlap untouched, no-op, or other moved entries. Only when every check
    /// passes is the staged store committed. An accepted changed batch
    /// advances the tick exactly once, refreshes both checksums once, charges
    /// nothing, and returns entries in request order; an all-no-op repeat
    /// returns `changed = false` with the same tick and checksums.
    fn apply_move_buildings(
        &mut self,
        moves: &[MoveBuildingRequest],
    ) -> (Vec<ServerMessage>, &'static str) {
        self.expire_blueprint_locks();
        if let Err(rejection) = validate_move_buildings(moves) {
            return from_rejection(rejection);
        }

        struct BatchMovePlan {
            placement_id: u64,
            changed: bool,
            request: Option<PlacementRequest>,
        }

        let mut plans: Vec<BatchMovePlan> = Vec::with_capacity(moves.len());
        for entry in moves {
            let Some(placement) = self
                .placements
                .as_ref()
                .and_then(|store| {
                    store
                        .placements
                        .iter()
                        .find(|placement| placement.id == entry.placement_id)
                })
                .cloned()
            else {
                return reject_with(
                    crate::protocol::codes::MOVE_UNKNOWN_PLACEMENT,
                    format!("placement {} does not exist", entry.placement_id),
                );
            };
            let Ok(rotation_deg) = normalize_rotation(i64::from(entry.rotation)) else {
                return reject_with(
                    crate::protocol::codes::PLACEMENT_ROTATION_INVALID,
                    format!(
                        "placement rotation {} is not a multiple of 90 degrees",
                        entry.rotation
                    ),
                );
            };
            if self.role != ClientRole::Admin {
                if let Some(lock) = self.blueprint_locks.get(&placement.blueprint_hash) {
                    if Some(lock.player_id) != self.player_id.map(PlayerId::get) {
                        return reject_with(
                            crate::protocol::codes::BLUEPRINT_LOCKED,
                            format!(
                                "blueprint {} is locked by player #{}",
                                placement.blueprint_hash, lock.player_id
                            ),
                        );
                    }
                }
            }
            if let Some((code, message)) = self
                .settlement_build_denial(
                    f64::from(placement.center[0]),
                    f64::from(placement.center[2]),
                )
                .or_else(|| self.settlement_build_denial(entry.x, entry.z))
            {
                return reject_with(code, message);
            }
            let is_noop = placement.rotation_deg == rotation_deg
                && centre_mm(placement.center[0]) == centre_mm(entry.x as f32)
                && centre_mm(placement.center[2]) == centre_mm(entry.z as f32);
            if is_noop {
                plans.push(BatchMovePlan {
                    placement_id: placement.id,
                    changed: false,
                    request: None,
                });
                continue;
            }
            if let Some(site) = self
                .construction
                .as_ref()
                .and_then(|store| store.site(placement.id))
            {
                if !site.is_complete() {
                    return reject_with(
                        crate::protocol::codes::MOVE_NOT_COMPLETED,
                        format!(
                            "placement {} has an incomplete construction site (phase {})",
                            placement.id,
                            site.phase.code()
                        ),
                    );
                }
            }
            if let Some(policies) = self.policies.as_ref() {
                if policies.seed == self.seed {
                    if let Some(policy) = policies.policy_at([entry.x as f32, entry.z as f32]) {
                        if let Some(denial) =
                            policy_placement_denial(policy, &placement.blueprint_id)
                        {
                            return reject_with(
                                crate::protocol::codes::PLACEMENT_POLICY_DENIED,
                                format!(
                                    "district policy {} blocks moving blueprint {} here ({})",
                                    policy.id,
                                    placement.blueprint_id,
                                    denial.code()
                                ),
                            );
                        }
                    }
                }
            }
            let request = PlacementRequest {
                blueprint_id: placement.blueprint_id,
                blueprint_hash: placement.blueprint_hash,
                blueprint_path: placement.blueprint_path,
                name: placement.name,
                bounds_m: placement.bounds_m,
                center_x: entry.x as f32,
                center_z: entry.z as f32,
                rotation_deg,
                material_cost: placement.material_cost,
                resident_capacity: placement.resident_capacity,
                job_slots: placement.job_slots,
                solid_voxels: placement.solid_voxels,
                structure: placement.structure,
            };
            plans.push(BatchMovePlan {
                placement_id: placement.id,
                changed: true,
                request: Some(request),
            });
        }

        let any_changed = plans.iter().any(|plan| plan.changed);
        if any_changed {
            let Some(mut staged) = self.placements.clone() else {
                return reject_with(
                    crate::protocol::codes::MOVE_UNKNOWN_PLACEMENT,
                    format!("placement {} does not exist", moves[0].placement_id),
                );
            };
            let height_at = |_, _| PLACEHOLDER_GROUND_M;
            let changed_ids: Vec<u64> = plans
                .iter()
                .filter(|plan| plan.changed)
                .map(|plan| plan.placement_id)
                .collect();
            for plan in &plans {
                let Some(request) = plan.request.as_ref() else {
                    continue;
                };
                let plan_geometry = match validate_placement(request, &[], height_at) {
                    Ok(plan) => plan,
                    Err(error) => return reject_placement_error(error),
                };
                let Some(record) = staged
                    .placements
                    .iter_mut()
                    .find(|placement| placement.id == plan.placement_id)
                else {
                    return reject_with(
                        crate::protocol::codes::MOVE_UNKNOWN_PLACEMENT,
                        format!("placement {} does not exist", plan.placement_id),
                    );
                };
                record.center = plan_geometry.center;
                record.rotation_deg = plan_geometry.rotation_deg;
                record.footprint_m = plan_geometry.footprint_m;
                record.foundation_m = plan_geometry.foundation_m;
            }
            staged.invalidate_query_index();
            for (index, placement) in staged.placements.iter().enumerate() {
                if !changed_ids.contains(&placement.id) {
                    continue;
                }
                for (other_index, other) in staged.placements.iter().enumerate() {
                    if index == other_index {
                        continue;
                    }
                    if placement_footprints_overlap(placement, other) {
                        return reject_placement_error(PlacementError::Overlap {
                            other_id: other.id,
                        });
                    }
                }
            }
            self.placements = Some(staged);
            self.tick = self.tick.saturating_add(1);
            self.refresh_checksum();
        }

        let placement_checksum = format!(
            "{:016x}",
            self.placements.as_ref().map_or(0, PlacementStore::checksum)
        );
        let world_checksum = self.checksum();
        let mut entries = Vec::with_capacity(plans.len());
        for plan in &plans {
            let Some(placement) = self.placements.as_ref().and_then(|store| {
                store
                    .placements
                    .iter()
                    .find(|placement| placement.id == plan.placement_id)
            }) else {
                return reject_with(
                    crate::protocol::codes::MOVE_UNKNOWN_PLACEMENT,
                    format!("placement {} does not exist", plan.placement_id),
                );
            };
            entries.push(MoveBuildingsEntry {
                placement_id: placement.id,
                blueprint_hash: placement.blueprint_hash.clone(),
                changed: plan.changed,
                placement: placement_view(placement),
            });
        }
        accepted(ServerMessage::MoveBuildingsResult {
            tick: self.tick,
            changed: any_changed,
            placement_checksum,
            world_checksum,
            charge: 0.0,
            moves: entries,
        })
    }

    fn apply_found_settlement(
        &mut self,
        name: &str,
        x: i32,
        z: i32,
        radius_m: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(player_id) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "founding a settlement requires a player identity",
            );
        };
        let Some(display_name) = self
            .players
            .get(player_id)
            .map(|player| player.display_name.clone())
        else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                format!("player {player_id} is not in the server registry"),
            );
        };
        if let Some(store) = self.settlements.as_ref() {
            if store.seed != self.seed {
                return reject_with(
                    codes::SETTLEMENT_SEED_MISMATCH,
                    format!(
                        "settlement store seed {} does not match world seed {}",
                        store.seed, self.seed
                    ),
                );
            }
        }
        let request = SettlementRequest {
            name: name.to_string(),
            owner: display_name,
            center: [x, z],
            radius_m,
        };
        let outcome = {
            let store = self
                .settlements
                .get_or_insert_with(|| SettlementStore::new(self.seed));
            store.found_for_player(&request, player_id)
        };
        match outcome {
            Ok(settlement) => {
                self.refresh_checksum();
                let settlement_checksum = self
                    .settlements
                    .as_ref()
                    .map_or(0, SettlementStore::checksum);
                accepted(ServerMessage::SettlementFound {
                    tick: self.tick,
                    settlement: settlement_view(&settlement),
                    settlement_checksum: format!("{settlement_checksum:016x}"),
                    world_checksum: self.checksum(),
                })
            }
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    /// Bounded settlement list read.
    ///
    /// `after_id` is exclusive (`id > after_id`). `limit` is clamped to
    /// `1..=SETTLEMENT_LIST_PAGE_CAP`; `None` returns every matching record.
    /// Records stay ascending. `matched` counts every match before the page
    /// limit, `next_after` is the last returned id (or `after_id`/0 when the
    /// page is empty), and `has_more` reports whether records follow the page.
    /// The query never advances the tick or mutates the store.
    fn apply_settlement_list(
        &mut self,
        after_id: Option<u64>,
        limit: Option<u32>,
    ) -> (Vec<ServerMessage>, &'static str) {
        let after_id = after_id.unwrap_or(0);
        let Some(store) = self.settlements.as_ref() else {
            return accepted(ServerMessage::SettlementList {
                tick: self.tick,
                count: 0,
                matched: 0,
                next_after: after_id,
                has_more: false,
                checksum: "0000000000000000".to_string(),
                settlements: Vec::new(),
            });
        };
        if store.seed != self.seed {
            return reject_with(
                codes::SETTLEMENT_SEED_MISMATCH,
                format!(
                    "settlement store seed {} does not match world seed {}",
                    store.seed, self.seed
                ),
            );
        }
        let matched = store.settlements.iter().filter(|s| s.id > after_id).count();
        let page_cap = limit.map(|limit| limit.clamp(1, SETTLEMENT_LIST_PAGE_CAP) as usize);
        let settlements: Vec<SettlementView> = store
            .settlements
            .iter()
            .filter(|settlement| settlement.id > after_id)
            .take(page_cap.unwrap_or(usize::MAX))
            .map(settlement_view)
            .collect();
        let count = settlements.len();
        accepted(ServerMessage::SettlementList {
            tick: self.tick,
            count,
            matched: u32::try_from(matched).unwrap_or(u32::MAX),
            next_after: settlements
                .last()
                .map_or(after_id, |settlement| settlement.id),
            has_more: count < matched,
            checksum: format!("{:016x}", store.checksum()),
            settlements,
        })
    }

    /// Read the player registry as a read-only, optionally paged roster.
    ///
    /// `after_id` is exclusive; `limit` is clamped to
    /// `1..=PLAYER_LIST_PAGE_CAP` (`None` returns every match). The query never
    /// advances the tick or mutates the registry. Names are display labels
    /// only; authorization and ownership use ids.
    fn apply_player_list(
        &mut self,
        after_id: Option<u64>,
        limit: Option<u32>,
    ) -> (Vec<ServerMessage>, &'static str) {
        let after_id = after_id.unwrap_or(0);
        let matched = self
            .players
            .players
            .iter()
            .filter(|player| player.id.get() > after_id)
            .count();
        let page_cap = limit.map(|limit| limit.clamp(1, PLAYER_LIST_PAGE_CAP) as usize);
        let players: Vec<PlayerView> = self
            .players
            .players
            .iter()
            .filter(|player| player.id.get() > after_id)
            .take(page_cap.unwrap_or(usize::MAX))
            .map(|player| PlayerView {
                id: player.id.get(),
                name: player.display_name.clone(),
            })
            .collect();
        let count = players.len();
        accepted(ServerMessage::PlayerList {
            tick: self.tick,
            count,
            matched: u32::try_from(matched).unwrap_or(u32::MAX),
            next_after: players.last().map_or(after_id, |player| player.id),
            has_more: count < matched,
            checksum: format!("{:016x}", self.players.checksum()),
            players,
        })
    }

    /// Bounded, filterable read of the per-session audit ring.
    ///
    /// `limit` defaults to [`AUDIT_DEFAULT_LIMIT`] and is clamped to
    /// `1..=AUDIT_CAPACITY`. The optional `tag`, `accepted`, and `role` filters
    /// are applied in that order before the limit; `matched` reports the total
    /// match count before slicing. Entries are the newest `limit` matching
    /// records, oldest first. The reported checksum covers the ring before this
    /// query is recorded, so it is a pure function of the audited commands. The
    /// query never advances the tick or mutates the world.
    fn apply_audit_log(
        &mut self,
        limit: Option<u32>,
        tag: Option<&str>,
        accepted_filter: Option<bool>,
        role: Option<&str>,
    ) -> (Vec<ServerMessage>, &'static str) {
        let tag =
            match tag.map(|value| audit_filter(value, AUDIT_TAG_FILTER_MAX_LEN)) {
                None => None,
                Some(Some(value)) => Some(value),
                Some(None) => return reject_with(
                    crate::protocol::codes::AUDIT_FILTER_INVALID,
                    "audit tag filter must be 1-32 lowercase ASCII letters, digits, or underscores",
                ),
            };
        let role = match role.map(|value| audit_filter(value, AUDIT_ROLE_FILTER_MAX_LEN)) {
            None => None,
            Some(Some(value)) => Some(value),
            Some(None) => return reject_with(
                crate::protocol::codes::AUDIT_FILTER_INVALID,
                "audit role filter must be 1-16 lowercase ASCII letters, digits, or underscores",
            ),
        };
        let requested = limit.map_or(AUDIT_DEFAULT_LIMIT, |value| value as usize);
        let limit = requested.clamp(1, AUDIT_CAPACITY);
        let matching: Vec<&AuditEntry> = self
            .audit
            .iter()
            .filter(|entry| {
                tag.is_none_or(|filter| entry.tag == filter)
                    && accepted_filter.is_none_or(|filter| entry.accepted() == filter)
                    && role.is_none_or(|filter| entry.role.as_str() == filter)
            })
            .collect();
        let matched = matching.len() as u32;
        let entries = matching
            .iter()
            .rev()
            .take(limit)
            .rev()
            .map(|entry| AuditLogEntry {
                tick: entry.tick,
                role: entry.role.as_str().to_string(),
                tag: entry.tag.to_string(),
                code: entry.code.to_string(),
                accepted: entry.accepted(),
            })
            .collect();
        accepted(ServerMessage::AuditLog {
            tick: self.tick,
            capacity: AUDIT_CAPACITY,
            checksum: self.audit_checksum(),
            matched,
            entries,
        })
    }

    /// Release every advisory lock held by `player_id`.
    ///
    /// Locks are process-local intent and are not part of the world checksum,
    /// so this neither advances the tick nor refreshes it.
    fn release_blueprint_locks(&mut self, player_id: PlayerId) {
        self.blueprint_locks
            .retain(|_, lock| lock.player_id != player_id.get());
    }

    /// Extend every live lock held by `player_id` to a full lease from now.
    ///
    /// A reconnect installs the returning identity but carries no lock command,
    /// so a lease granted before the disconnect would otherwise keep counting
    /// down while the holder is online again and could expire mid-lease. This
    /// is the resume counterpart of a `blueprint_lock` refresh: it re-stamps
    /// `expires_tick` at `tick + lock_lease_ticks` for the resumed player's
    /// live locks only.
    ///
    /// Lazy expiry runs first, so an entry that already elapsed at [`Self::tick`]
    /// is dropped instead of revived, and another player's lock is never
    /// touched. Locks are advisory in-memory intent: renewal leaves [`Self::tick`],
    /// the world checksum, the applied-command count, and the audit/journal
    /// stream alone. The stored `tick` still means "last accepted lock command",
    /// so it is not re-stamped. Returns the number of locks renewed.
    fn renew_player_locks(&mut self, player_id: PlayerId) -> usize {
        self.expire_blueprint_locks();
        let expires_tick = self.tick.saturating_add(self.lock_lease_ticks);
        let mut renewed = 0;
        for lock in self.blueprint_locks.values_mut() {
            if lock.player_id == player_id.get() {
                lock.expires_tick = expires_tick;
                renewed += 1;
            }
        }
        renewed
    }

    /// Drop every advisory lock whose lease has elapsed at the current tick.
    ///
    /// Expiry is lazy: this runs at the start of `blueprint_lock`,
    /// `blueprint_unlock`, `blueprint_locks`, `place_blueprint`, and after an
    /// economy tick advance. There is no background task. Expiring a lock is
    /// not a command: it neither advances the tick nor emits a message, so an
    /// expired lock simply disappears from the list and checksum and stops
    /// blocking placement. Returns the number of drops.
    pub fn expire_blueprint_locks(&mut self) -> usize {
        let now = self.tick;
        let before = self.blueprint_locks.len();
        self.blueprint_locks
            .retain(|_, lock| now < lock.expires_tick);
        before - self.blueprint_locks.len()
    }

    fn apply_server_status(&mut self) -> (Vec<ServerMessage>, &'static str) {
        // Lazy lock expiry is the only mutation. Locks are in-memory advisory
        // state, excluded from the world checksum and never saved, so dropping
        // expired entries keeps the reported count honest without advancing
        // the tick or moving any simulation store.
        self.expire_blueprint_locks();
        let count = |value: usize| u32::try_from(value).unwrap_or(u32::MAX);
        accepted(ServerMessage::ServerStatus {
            tick: self.tick,
            population: self.population,
            balance: self.balance_units(),
            roads: count(self.roads.roads.len()),
            buildings: self.buildings,
            settlements: count(self.settlements.as_ref().map_or(0, SettlementStore::count)),
            placements: count(
                self.placements
                    .as_ref()
                    .map_or(0, |store| store.placements.len()),
            ),
            online: count(self.online.len()),
            chat_seq: self.chat_seq,
            locks: count(self.blueprint_locks.len()),
            paused: self.paused,
            lock_lease_ticks: self.lock_lease_ticks,
            retain_locks: self.retain_locks_on_disconnect,
            auth: self.auth.as_ref().map(AuthState::counters),
            checksum: self.checksum(),
        })
    }

    fn apply_blueprint_lock(&mut self, hash: &str) -> (Vec<ServerMessage>, &'static str) {
        self.expire_blueprint_locks();
        let hash = match normalize_blueprint_hash(hash) {
            Ok(hash) => hash,
            Err(rejection) => return from_rejection(rejection),
        };
        let Some(player_id) = self.player_id else {
            return reject_with(
                codes::PLAYER_IDENTITY,
                "a stable player identity is required before locking a blueprint",
            );
        };
        if let Some(existing) = self.blueprint_locks.get(&hash) {
            if existing.player_id != player_id.get() {
                return reject_with(
                    crate::protocol::codes::BLUEPRINT_LOCKED,
                    format!(
                        "blueprint {hash} is locked by player #{}",
                        existing.player_id
                    ),
                );
            }
        }
        let player = self
            .player
            .clone()
            .unwrap_or_else(|| format!("#{}", player_id.get()));
        // The lease starts at the tick the command was evaluated at; the
        // acceptance below advances the world tick.
        let expires_tick = self.tick.saturating_add(self.lock_lease_ticks);
        self.tick = self.tick.saturating_add(1);
        let lock = BlueprintLock {
            hash: hash.clone(),
            player_id: player_id.get(),
            player,
            tick: self.tick,
            expires_tick,
        };
        self.blueprint_locks.insert(hash, lock.clone());
        self.refresh_checksum();
        accepted(ServerMessage::BlueprintLockResult {
            tick: self.tick,
            lock: lock.view(),
            locks_count: self.blueprint_locks.len(),
            checksum: self.blueprint_locks_checksum(),
        })
    }

    fn apply_blueprint_unlock(&mut self, hash: &str) -> (Vec<ServerMessage>, &'static str) {
        self.expire_blueprint_locks();
        let hash = match normalize_blueprint_hash(hash) {
            Ok(hash) => hash,
            Err(rejection) => return from_rejection(rejection),
        };
        let Some(existing) = self.blueprint_locks.get(&hash) else {
            return reject_with(
                crate::protocol::codes::BLUEPRINT_LOCK_UNKNOWN,
                format!("no advisory lock exists for blueprint {hash}"),
            );
        };
        let holder_id = existing.player_id;
        let foreign = Some(holder_id) != self.player_id.map(PlayerId::get);
        if self.role != ClientRole::Admin && foreign {
            return reject_with(
                crate::protocol::codes::BLUEPRINT_LOCKED,
                format!("blueprint {hash} is locked by player #{holder_id}"),
            );
        }
        let forced = self.role == ClientRole::Admin && foreign;
        self.tick = self.tick.saturating_add(1);
        self.blueprint_locks.remove(&hash);
        self.refresh_checksum();
        let message = ServerMessage::BlueprintUnlockResult {
            tick: self.tick,
            hash,
            locks_count: self.blueprint_locks.len(),
            checksum: self.blueprint_locks_checksum(),
            forced,
            holder_id: forced.then_some(holder_id),
        };
        let code = if forced {
            AUDIT_UNLOCK_FORCED
        } else {
            AUDIT_ACCEPTED
        };
        (vec![message], code)
    }

    fn placement_for_edit(&self, placement_id: u64) -> Option<Placement> {
        self.placements
            .as_ref()?
            .placements
            .iter()
            .find(|placement| placement.id == placement_id)
            .cloned()
    }

    fn placement_edit_bounds(placement: &Placement) -> [u16; 3] {
        placement.bounds_m.map(|value| {
            (value / VOXEL_SIZE_M)
                .ceil()
                .clamp(0.0, f32::from(u16::MAX)) as u16
        })
    }

    fn placement_edit_code(error: EditBatchError) -> &'static str {
        match error {
            EditBatchError::EmptyBatch => crate::protocol::codes::BLUEPRINT_EDIT_BATCH_EMPTY,
            EditBatchError::TooManyEdits { .. } | EditBatchError::Overflow { .. } => {
                crate::protocol::codes::BLUEPRINT_EDIT_BATCH_TOO_LARGE
            }
            EditBatchError::StaleRevision { .. } => {
                crate::protocol::codes::BLUEPRINT_REVISION_STALE
            }
            EditBatchError::DuplicatePosition { .. } => {
                crate::protocol::codes::BLUEPRINT_EDIT_DUPLICATE_POSITION
            }
            EditBatchError::InvalidEdit(VoxelEditError::InvalidPosition { .. }) => {
                crate::protocol::codes::BLUEPRINT_EDIT_OUT_OF_BOUNDS
            }
            EditBatchError::InvalidEdit(VoxelEditError::InvalidMaterial { .. }) => {
                crate::protocol::codes::BLUEPRINT_EDIT_MATERIAL_UNKNOWN
            }
            EditBatchError::InvalidBlueprintHash | EditBatchError::RevisionMismatch { .. } => {
                crate::protocol::codes::BLUEPRINT_EDIT_UNAVAILABLE
            }
        }
    }

    fn apply_edit_placement_voxels(
        &mut self,
        placement_id: u64,
        expected_revision: u32,
        edits: &[PlacementEditOp],
    ) -> (Vec<ServerMessage>, &'static str) {
        self.expire_blueprint_locks();
        let Some(placement) = self.placement_for_edit(placement_id) else {
            return reject_with(
                crate::protocol::codes::BLUEPRINT_EDIT_UNKNOWN,
                format!("placement {placement_id} does not exist"),
            );
        };
        let Some(player_id) = self.player_id else {
            return reject_with(
                codes::PLAYER_IDENTITY,
                "a stable player identity is required before editing voxels",
            );
        };
        if self.role != ClientRole::Admin {
            let Some(lock) = self.blueprint_locks.get(&placement.blueprint_hash) else {
                return reject_with(
                    crate::protocol::codes::BLUEPRINT_EDIT_LOCK_REQUIRED,
                    format!(
                        "blueprint {} must be locked before editing",
                        placement.blueprint_hash
                    ),
                );
            };
            if lock.player_id != player_id.get() {
                return reject_with(
                    crate::protocol::codes::BLUEPRINT_EDIT_LOCKED,
                    format!(
                        "blueprint {} is locked by player #{}",
                        placement.blueprint_hash, lock.player_id
                    ),
                );
            }
        }
        let bounds = Self::placement_edit_bounds(&placement);
        let mut log = self
            .placement_edits
            .remove(&placement_id)
            .unwrap_or_else(|| PlacementEditLog::new(&placement));
        match log.push_batch(expected_revision, edits, bounds) {
            Ok(revision) => {
                let checksum = log.checksum_hex();
                self.placement_edits.insert(placement_id, log);
                self.tick = self.tick.saturating_add(1);
                self.refresh_checksum();
                accepted(ServerMessage::PlacementEditsApplied {
                    placement_id,
                    revision,
                    checksum,
                })
            }
            Err(error) => {
                self.placement_edits.insert(placement_id, log);
                reject_with(Self::placement_edit_code(error), error.to_string())
            }
        }
    }

    fn apply_placement_edits(
        &self,
        placement_id: u64,
        after_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(placement) = self.placement_for_edit(placement_id) else {
            return reject_with(
                crate::protocol::codes::BLUEPRINT_EDIT_UNKNOWN,
                format!("placement {placement_id} does not exist"),
            );
        };
        let log = self
            .placement_edits
            .get(&placement_id)
            .cloned()
            .unwrap_or_else(|| PlacementEditLog::new(&placement));
        accepted(ServerMessage::PlacementEdits {
            placement_id,
            revision: log.log.edit_revision,
            edits: log.page(after_revision, PLACEMENT_EDITS_PAGE_CAP),
            checksum: log.checksum_hex(),
        })
    }

    fn apply_blueprint_locks(&mut self) -> (Vec<ServerMessage>, &'static str) {
        self.expire_blueprint_locks();
        accepted(ServerMessage::BlueprintLockList {
            tick: self.tick,
            count: self.blueprint_locks.len(),
            checksum: self.blueprint_locks_checksum(),
            locks: self
                .blueprint_locks
                .values()
                .map(BlueprintLock::view)
                .collect(),
        })
    }

    /// Stable checksum of the advisory lock table, independent of map hashing.
    ///
    /// Expired entries are skipped even if a caller has not run
    /// [`Self::expire_blueprint_locks`], so the checksum always describes the
    /// live table at [`Self::tick`].
    #[must_use]
    pub fn blueprint_locks_checksum(&self) -> String {
        let mut hash = FNV_OFFSET;
        for lock in self
            .blueprint_locks
            .values()
            .filter(|lock| self.tick < lock.expires_tick)
        {
            hash = fnv_update(hash, lock.hash.as_bytes());
            hash = fnv_update(hash, &[0x1f]);
            hash = fnv_update(hash, &lock.player_id.to_le_bytes());
            hash = fnv_update(hash, &lock.tick.to_le_bytes());
            hash = fnv_update(hash, &lock.expires_tick.to_le_bytes());
        }
        format!("{hash:016x}")
    }

    fn settlement_store_mut(
        &mut self,
    ) -> Result<&mut SettlementStore, (Vec<ServerMessage>, &'static str)> {
        let seed = self.seed;
        let Some(store) = self.settlements.as_mut() else {
            return Err(reject_with(
                codes::SETTLEMENT_UNKNOWN,
                "no settlement store exists in this world",
            ));
        };
        if store.seed != seed {
            return Err(reject_with(
                codes::SETTLEMENT_SEED_MISMATCH,
                format!(
                    "settlement store seed {} does not match world seed {seed}",
                    store.seed
                ),
            ));
        }
        Ok(store)
    }

    fn finish_settlement_update(
        &mut self,
        settlement: Settlement,
    ) -> (Vec<ServerMessage>, &'static str) {
        self.refresh_checksum();
        let settlement_checksum = self
            .settlements
            .as_ref()
            .map_or(0, SettlementStore::checksum);
        accepted(ServerMessage::SettlementUpdated {
            tick: self.tick,
            settlement: settlement_view(&settlement),
            settlement_checksum: format!("{settlement_checksum:016x}"),
            world_checksum: self.checksum(),
        })
    }

    fn apply_settlement_invite(
        &mut self,
        settlement_id: u64,
        player_id: u64,
        role: &str,
        expected_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(actor) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "settlement membership requires a player identity",
            );
        };
        let Some(role) = parse_settlement_role(role) else {
            return reject_with(
                codes::SETTLEMENT_ROLE_INVALID,
                format!("unknown settlement role `{role}`"),
            );
        };
        let Ok(target) = PlayerId::new(player_id) else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                format!("player id {player_id} is outside the supported range"),
            );
        };
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.invite(actor, settlement_id, target, role, expected_revision)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    fn apply_settlement_set_role(
        &mut self,
        settlement_id: u64,
        player_id: u64,
        role: &str,
        expected_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(actor) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "settlement membership requires a player identity",
            );
        };
        let Some(role) = parse_settlement_role(role) else {
            return reject_with(
                codes::SETTLEMENT_ROLE_INVALID,
                format!("unknown settlement role `{role}`"),
            );
        };
        let Ok(target) = PlayerId::new(player_id) else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                format!("player id {player_id} is outside the supported range"),
            );
        };
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.set_member_role(actor, settlement_id, target, role, expected_revision)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    fn apply_settlement_remove_member(
        &mut self,
        settlement_id: u64,
        player_id: u64,
        expected_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(actor) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "settlement membership requires a player identity",
            );
        };
        let Ok(target) = PlayerId::new(player_id) else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                format!("player id {player_id} is outside the supported range"),
            );
        };
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.remove_member(actor, settlement_id, target, expected_revision)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    fn apply_settlement_claim(
        &mut self,
        settlement_id: u64,
        expected_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(actor) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "claiming a settlement requires a player identity",
            );
        };
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.claim(actor, settlement_id, expected_revision)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    fn apply_settlement_at(&mut self, x: i32, z: i32) -> (Vec<ServerMessage>, &'static str) {
        let Some(store) = self.settlements.as_ref() else {
            return accepted(ServerMessage::SettlementAt {
                tick: self.tick,
                found: false,
                settlement: None,
            });
        };
        if store.seed != self.seed {
            return reject_with(
                codes::SETTLEMENT_SEED_MISMATCH,
                format!(
                    "settlement store seed {} does not match world seed {}",
                    store.seed, self.seed
                ),
            );
        }
        let settlement = store.at(x, z).map(settlement_view);
        accepted(ServerMessage::SettlementAt {
            tick: self.tick,
            found: settlement.is_some(),
            settlement,
        })
    }

    fn apply_settlement_rename(
        &mut self,
        settlement_id: u64,
        name: &str,
        expected_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(actor) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "renaming a settlement requires a player identity",
            );
        };
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.rename(actor, settlement_id, name, expected_revision)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    fn apply_settlement_transfer(
        &mut self,
        settlement_id: u64,
        player_id: u64,
        expected_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(actor) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "transferring a settlement requires a player identity",
            );
        };
        let Ok(recipient) = PlayerId::new(player_id) else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                format!("player id {player_id} is outside the supported range"),
            );
        };
        if self.players.get(recipient).is_none() {
            return reject_with(
                codes::SETTLEMENT_UNKNOWN_PLAYER,
                format!("player {player_id} is not in the server registry"),
            );
        }
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.transfer(actor, settlement_id, recipient, expected_revision)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    fn apply_chat(&mut self, text: &str) -> (Vec<ServerMessage>, &'static str) {
        let Some(player_id) = self.player_id else {
            return reject_with(
                codes::CHAT_IDENTITY,
                "sending chat requires a player identity",
            );
        };
        let trimmed = text.trim();
        if trimmed.is_empty() {
            return reject_with(codes::CHAT_EMPTY, "chat text must not be empty");
        }
        if trimmed.chars().count() > MAX_CHAT_CHARS {
            return reject_with(
                codes::CHAT_TOO_LONG,
                format!("chat text exceeds {MAX_CHAT_CHARS} characters"),
            );
        }
        if trimmed.chars().any(char::is_control) {
            return reject_with(
                codes::CHAT_INVALID,
                "chat text must not contain control characters",
            );
        }
        let Some(display_name) = self
            .players
            .get(player_id)
            .map(|player| player.display_name.clone())
        else {
            return reject_with(
                codes::CHAT_IDENTITY,
                format!("player {player_id} is not in the server registry"),
            );
        };
        self.chat_seq = self.chat_seq.saturating_add(1);
        let entry = ChatEntry {
            seq: self.chat_seq,
            tick: self.tick,
            player_id: player_id.get(),
            player: display_name,
            text: trimmed.to_string(),
        };
        if self.chat.len() == CHAT_LOG_CAPACITY {
            self.chat.pop_front();
        }
        self.chat.push_back(entry.clone());
        accepted(ServerMessage::ChatSent {
            tick: self.tick,
            entry,
        })
    }

    fn apply_chat_since(&self, after: u64) -> (Vec<ServerMessage>, &'static str) {
        let entries = self
            .chat
            .iter()
            .filter(|entry| entry.seq > after)
            .cloned()
            .collect();
        accepted(ServerMessage::ChatLog {
            tick: self.tick,
            entries,
        })
    }

    fn apply_settlement_set_tax(
        &mut self,
        settlement_id: u64,
        rate: u16,
    ) -> (Vec<ServerMessage>, &'static str) {
        let Some(actor) = self.player_id else {
            return reject_with(
                codes::SETTLEMENT_IDENTITY,
                "setting a settlement tax requires a player identity",
            );
        };
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.set_tax_rate(actor, settlement_id, rate)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    fn apply_settlement_release(
        &mut self,
        settlement_id: u64,
        expected_revision: u32,
    ) -> (Vec<ServerMessage>, &'static str) {
        let outcome = {
            let store = match self.settlement_store_mut() {
                Ok(store) => store,
                Err(rejection) => return rejection,
            };
            store.force_release(settlement_id, expected_revision)
        };
        match outcome {
            Ok(settlement) => self.finish_settlement_update(settlement),
            Err(error) => reject_with(error.code(), error.to_string()),
        }
    }

    /// D-033 `build` permission inside a settlement.
    ///
    /// Wilderness (no settlement store, or no settlement containing the
    /// placement centre) keeps the global-role behavior and returns `None`.
    /// Inside a settlement an admin bypasses every settlement check. Otherwise
    /// the actor must be identified, the settlement must be owned, the actor
    /// must be a member, and that member must hold
    /// [`SettlementPermission::BUILD`].
    ///
    /// The placement centre is rounded to the nearest whole metre because
    /// settlement containment is metre-based. This is a pure read: a rejection
    /// leaves the settlement store untouched, and the caller audits the code.
    fn settlement_build_denial(&self, x: f64, z: f64) -> Option<(&'static str, String)> {
        if self.role == ClientRole::Admin {
            return None;
        }
        let cell_x = x.round() as i32;
        let cell_z = z.round() as i32;
        let settlement = self.settlements.as_ref()?.at(cell_x, cell_z)?;
        let Some(player) = self.player_id else {
            return Some((
                codes::SETTLEMENT_IDENTITY,
                format!(
                    "placing inside settlement {} requires a player identity",
                    settlement.name
                ),
            ));
        };
        if !settlement.is_owned() {
            return Some((
                codes::SETTLEMENT_UNOWNED,
                format!(
                    "settlement {} has no owner; only an admin may place blueprints here",
                    settlement.name
                ),
            ));
        }
        if settlement.role_of(player).is_none() {
            return Some((
                codes::SETTLEMENT_NOT_MEMBER,
                format!(
                    "player {player} is not a member of settlement {}",
                    settlement.name
                ),
            ));
        }
        if !settlement.has_permission(player, SettlementPermission::BUILD) {
            return Some((
                codes::SETTLEMENT_FORBIDDEN,
                format!(
                    "player {player} lacks the build permission in settlement {}",
                    settlement.name
                ),
            ));
        }
        None
    }

    /// Update this session's interest viewport and answer with the bounded view.
    /// The batch is `snapshot` followed by `interest_view`, so a client gets the
    /// filtered road details immediately instead of waiting for another
    /// command. This is view-only: it does not change the tick, treasury,
    /// roads, or checksum, and it is never persisted. `set_interest` still
    /// consumes a rate credit and is audited like every other command.
    fn apply_set_interest(
        &mut self,
        center_x: f64,
        center_z: f64,
        radius_m: f64,
    ) -> (Vec<ServerMessage>, &'static str) {
        if let Err(rejection) = validate_interest(center_x, center_z, radius_m) {
            return from_rejection(rejection);
        }
        self.interest_center = [center_x as f32, center_z as f32];
        self.interest_radius_m = radius_m as f32;
        let view = self.interest_view();
        accepted_all(vec![self.snapshot(), view])
    }

    /// Reject an exact duplicate or a collinear overlap of more than one cell.
    /// Roads that only share one endpoint cell (a T-junction) are allowed, as
    /// are crossings on different axes or perpendicular lines.
    fn road_conflict(&self, start: [i32; 2], end: [i32; 2]) -> Option<&'static str> {
        let along_x = start[1] == end[1];
        let (perpendicular, min, max) = if along_x {
            (
                i64::from(start[1]),
                i64::from(start[0].min(end[0])),
                i64::from(start[0].max(end[0])),
            )
        } else {
            (
                i64::from(start[0]),
                i64::from(start[1].min(end[1])),
                i64::from(start[1].max(end[1])),
            )
        };

        for road in &self.roads.roads {
            if road.runs_along_x() != along_x {
                continue;
            }
            let (road_perpendicular, road_min, road_max) = if along_x {
                (
                    i64::from(road.start[1]),
                    i64::from(road.start[0].min(road.end[0])),
                    i64::from(road.start[0].max(road.end[0])),
                )
            } else {
                (
                    i64::from(road.start[0]),
                    i64::from(road.start[1].min(road.end[1])),
                    i64::from(road.start[1].max(road.end[1])),
                )
            };
            if road_perpendicular != perpendicular {
                continue;
            }
            if road_min == min && road_max == max {
                return Some(codes::ROAD_DUPLICATE);
            }
            let shared_low = road_min.max(min);
            let shared_high = road_max.min(max);
            if shared_high > shared_low {
                return Some(codes::ROAD_OVERLAP);
            }
        }
        None
    }

    /// Advance the economy by `dt_s` seconds, capped at one day.
    ///
    /// The pop/employed/buildings counts are the world's static values and v0
    /// has no utility or civic service sites, so infrastructure upkeep is zero.
    /// Every call increments the tick, including a zero-length step. While
    /// paused this is a no-op that returns the current ledger.
    pub fn advance_day(&mut self, dt_s: f64) -> EconomyTick {
        if self.paused || self.content_read_only {
            return self.idle_tick();
        }
        self.advance_unpaused(dt_s)
    }

    /// Alias for [`Self::advance_day`].
    pub fn tick(&mut self, dt_s: f64) -> EconomyTick {
        self.advance_day(dt_s)
    }

    /// Aggregate-site approximation of the daily settlement surcharge.
    ///
    /// The server has no household/staffing model, so the lowest-id owned
    /// settlement is the home site (weighted by population) and the highest-id
    /// owned settlement is the workplace site (weighted by employment). The
    /// district multiplier is queried at each centre; a missing or foreign
    /// policy store is neutral `1.0`.
    fn settlement_tax_per_day(&self) -> f64 {
        let Some(store) = self.settlements.as_ref() else {
            return 0.0;
        };
        if store.seed != self.seed {
            return 0.0;
        }
        let owned: Vec<_> = store
            .settlements()
            .iter()
            .filter(|settlement| settlement.is_owned())
            .collect();
        let Some(home) = owned.iter().min_by_key(|settlement| settlement.id) else {
            return 0.0;
        };
        let Some(work) = owned.iter().max_by_key(|settlement| settlement.id) else {
            return 0.0;
        };
        let multiplier = |center: [i32; 2]| {
            self.policies
                .as_ref()
                .filter(|policies| policies.seed == self.seed)
                .and_then(|policies| {
                    policies.effect_at([center[0] as f32, center[1] as f32], 1.0, 1.0)
                })
                .map_or(1.0, |effect| f64::from(effect.tax_multiplier))
        };
        let sites = [
            SettlementTaxSite::home(
                home.center[0],
                home.center[1],
                multiplier(home.center),
                u64::from(self.population),
            ),
            SettlementTaxSite::workplace(
                work.center[0],
                work.center[1],
                multiplier(work.center),
                u64::from(self.employed),
            ),
        ];
        let Ok(resolved) = resolve_settlement_tax(Some(store), self.seed, &sites) else {
            return 0.0;
        };
        let amount = f64::from(self.population)
            * self.economy.tax_per_resident_per_day
            * (resolved.home.combined_multiplier - resolved.home.base_multiplier)
            + f64::from(self.employed)
                * self.economy.business_tax_per_job_per_day
                * (resolved.workplace.combined_multiplier - resolved.workplace.base_multiplier);
        if amount.is_finite() && amount > 0.0 {
            amount
        } else {
            0.0
        }
    }

    fn advance_unpaused(&mut self, dt_s: f64) -> EconomyTick {
        let dt = sanitize_dt(dt_s);
        let before_days = self.economy.days_elapsed;
        let settlement_tax = self.settlement_tax_per_day();
        if settlement_tax > 0.0 {
            let _ = self.economy.set_settlement_tax_per_day(settlement_tax);
        }
        let tick = self.economy.tick_with_infrastructure(
            dt,
            u64::from(self.population),
            u64::from(self.employed),
            u64::from(self.buildings),
            0,
            0,
        );
        if settlement_tax > 0.0 {
            let _ = self.economy.collect_settlement_tax(before_days);
        }
        self.tick = self.tick.saturating_add(1);
        self.expire_blueprint_locks();
        let now = self.rate_clock_ms();
        self.rate.refill(now);
        self.refresh_checksum();
        tick
    }

    fn idle_tick(&self) -> EconomyTick {
        EconomyTick {
            income: 0.0,
            expenses: 0.0,
            infrastructure: 0.0,
            balance: self.economy.balance,
            days_elapsed: self.economy.days_elapsed,
            loan_interest: 0.0,
            loan_principal: 0.0,
            debt: self.economy.debt(),
            bankrupt: self.economy.bankrupt,
        }
    }

    fn refresh_checksum(&mut self) {
        self.session_checksum = self.checksum();
    }
}

fn sanitize_dt(dt_s: f64) -> f64 {
    if dt_s.is_finite() {
        dt_s.clamp(0.0, DAY_SECONDS)
    } else {
        0.0
    }
}

/// Whether `point` is inside the inclusive interest circle.
///
/// The comparison is `distance <= radius`, so an exact boundary match is
/// visible. Roads, placement-backed buildings, and the synthetic fallback use
/// this predicate, which keeps aggregate counts and detail lists consistent.
fn point_in_interest(point: [f32; 2], center: [f32; 2], radius_m: f32) -> bool {
    let radius = f64::from(radius_m);
    let radius_squared = radius * radius;
    let dx = f64::from(point[0]) - f64::from(center[0]);
    let dz = f64::from(point[1]) - f64::from(center[1]);
    dx * dx + dz * dz <= radius_squared
}

/// Whether a road's midpoint is inside the inclusive interest circle.
///
/// [`ServerWorld::visible_roads`] and [`ServerWorld::interest_view`] share this
/// predicate so the aggregate count and the detail list can never disagree.
fn road_in_interest(road: &RoadSegment, center: [f32; 2], radius_m: f32) -> bool {
    point_in_interest(road.center(), center, radius_m)
}

/// Stable synthetic record for one completed building.
///
/// This is the fallback for worlds with no placement store (or an empty one):
/// [`ServerWorld`] then keeps only the static `buildings` count, so interest
/// views approximate the built city on a fixed grid anchored at the origin.
/// Ids are 1-based, 16 per row and 64 m apart, so id 1 is at `[0, 0]`, id 2 at
/// `[64, 0]`, id 17 at `[0, 64]`, and so on. The mapping is deterministic and
/// independent of population, so the same id always reports the same centre.
#[must_use]
pub fn synthetic_building(id: u64) -> BuildingView {
    let index = id.saturating_sub(1);
    let column = index % INTEREST_BUILDING_COLUMNS;
    let row = index / INTEREST_BUILDING_COLUMNS;
    BuildingView {
        id,
        center: [
            column as f32 * INTEREST_BUILDING_SPACING_M,
            row as f32 * INTEREST_BUILDING_SPACING_M,
        ],
        radius_m: INTEREST_BUILDING_RADIUS_M,
        placement_revision: 0,
        name: String::new(),
        recipe_id: None,
    }
}

/// One placement-backed building record for the interest view.
///
/// The wire shape carries a single radius, so it reports half the larger
/// rotated footprint side. A hand-built record with a non-finite or
/// non-positive footprint falls back to [`INTEREST_BUILDING_RADIUS_M`]; the
/// value is a render hint and is not revalidated against the blueprint.
/// `revision` is the accepted voxel-edit revision for this placement (`0` when
/// it has no accepted batch).
fn placement_building(
    placement: &Placement,
    revision: u32,
    recipe_id: Option<&str>,
) -> BuildingView {
    let half = placement.footprint_m[0].max(placement.footprint_m[1]) * 0.5;
    BuildingView {
        id: placement.id,
        center: [placement.center[0], placement.center[2]],
        radius_m: if half.is_finite() && half > 0.0 {
            half
        } else {
            INTEREST_BUILDING_RADIUS_M
        },
        placement_revision: revision,
        name: placement.name.clone(),
        recipe_id: recipe_id.map(ToString::to_string),
    }
}

/// Inclusive grid indices whose cell centres can lie within `low..=high`.
///
/// Returns `None` when the interval misses the grid or would start past
/// `max_index`. The result is clamped, so an extreme viewport centre can never
/// produce an out-of-grid loop bound or overflow the caller's id arithmetic.
fn grid_axis_bounds(low: f64, high: f64, spacing: f64, max_index: u64) -> Option<(u64, u64)> {
    let first = (low / spacing).ceil();
    let last = (high / spacing).floor();
    if !first.is_finite() || !last.is_finite() || last < 0.0 || first > max_index as f64 {
        return None;
    }
    let first = first.max(0.0) as u64;
    let last = last.min(max_index as f64) as u64;
    (first <= last).then_some((first, last))
}

fn welcome(world: &ServerWorld, resumed: bool) -> ServerMessage {
    welcome_with_token(world, resumed, world.session_token())
}

/// Build a welcome that carries an explicit session token.
///
/// The dev handshake uses the seed-derived token; an authenticated resume
/// passes the rotated token so the client can present it on the next resume.
fn welcome_with_token(world: &ServerWorld, resumed: bool, session_token: &str) -> ServerMessage {
    ServerMessage::Welcome {
        session_id: world.session_id().to_string(),
        session_token: session_token.to_string(),
        tick: world.tick,
        protocol_version: PROTOCOL_VERSION,
        resumed,
        chat_seq: world.chat_seq(),
    }
}

fn reject_with(
    code: &'static str,
    message: impl Into<String>,
) -> (Vec<ServerMessage>, &'static str) {
    (vec![Rejection::new(code, message).into_message()], code)
}

fn from_rejection(rejection: Rejection) -> (Vec<ServerMessage>, &'static str) {
    let code = rejection.code;
    (vec![rejection.into_message()], code)
}

fn accepted(message: ServerMessage) -> (Vec<ServerMessage>, &'static str) {
    (vec![message], AUDIT_ACCEPTED)
}

fn accepted_all(messages: Vec<ServerMessage>) -> (Vec<ServerMessage>, &'static str) {
    (messages, AUDIT_ACCEPTED)
}

fn reject_road_error(error: RoadError) -> (Vec<ServerMessage>, &'static str) {
    let code = match error {
        RoadError::TooMany => codes::ROAD_STORE_FULL,
        RoadError::IdExhausted => codes::ROAD_ID_EXHAUSTED,
        RoadError::ZeroLength => crate::protocol::codes::ROAD_EMPTY,
        RoadError::TooLong { .. } => crate::protocol::codes::ROAD_TOO_LONG,
        RoadError::CoordinateOutOfRange => crate::protocol::codes::ROAD_OUT_OF_BOUNDS,
        RoadError::InvalidWidth { .. } => crate::protocol::codes::ROAD_INVALID_WIDTH,
        RoadError::UnknownId { .. } => crate::protocol::codes::ROAD_UNKNOWN_ID,
        _ => codes::ROAD_REJECTED,
    };
    reject_with(code, error.to_string())
}

/// Stable content-addressed package reference stored in a server placement.
///
/// The canonical hash identifies the package; the server library root is
/// process configuration and must never enter a save record or checksum. The
/// `tsbp:` prefix keeps the reference distinct from the canonical
/// `blueprint_hash` field while staying stable across roots and machines.
#[must_use]
pub fn placement_package_reference(canonical_hash: &str) -> String {
    format!("tsbp:{canonical_hash}")
}

/// Map a `.tsbp` dependency kind onto its D-042 content-registry kind.
///
/// The two enums are kept separate on purpose: the package format owns
/// [`DependencyKind`], and the server manifest owns [`ContentRegistryKind`].
/// Placement only consults the registry when the active manifest is installed,
/// and this is the one place the kinds are translated.
const fn content_registry_kind(kind: DependencyKind) -> ContentRegistryKind {
    match kind {
        DependencyKind::Mod => ContentRegistryKind::Mod,
        DependencyKind::ResourcePack => ContentRegistryKind::ResourcePack,
    }
}

/// Read-only wire copy of one authoritative placement.
///
/// The server-local `blueprint_path` is deliberately omitted; a remote client
/// only needs the content hash.
#[must_use]
fn parse_settlement_role(value: &str) -> Option<SettlementRole> {
    SettlementRole::ALL
        .into_iter()
        .find(|role| role.as_str().eq_ignore_ascii_case(value))
}

/// Read-only wire copy of one settlement record.
fn settlement_view(settlement: &Settlement) -> SettlementView {
    SettlementView {
        id: settlement.id,
        name: settlement.name.clone(),
        owner: settlement.owner.clone(),
        owner_id: settlement.owner_id.map(core_city::player::PlayerId::get),
        owned: settlement.is_owned(),
        center: settlement.center,
        radius_m: settlement.radius_m,
        members: settlement
            .members
            .iter()
            .map(|member| SettlementMemberView {
                player: member.player.get(),
                role: member.role.as_str().to_string(),
                permissions: member.role.permissions().bits(),
            })
            .collect(),
        membership_revision: settlement.membership_revision,
        tax_rate: settlement.tax_rate,
    }
}

pub fn placement_view(placement: &Placement) -> PlacementView {
    PlacementView {
        id: placement.id,
        blueprint_id: placement.blueprint_id.clone(),
        blueprint_hash: placement.blueprint_hash.clone(),
        name: placement.name.clone(),
        center: placement.center,
        rotation_deg: placement.rotation_deg,
        footprint_m: placement.footprint_m,
        bounds_m: placement.bounds_m,
        foundation_m: placement.foundation_m,
        material_cost: placement.material_cost,
        resident_capacity: placement.resident_capacity,
        job_slots: placement.job_slots,
        solid_voxels: placement.solid_voxels,
    }
}

/// Whether an existing placement is the exact request, for idempotency.
///
/// The hash and rotation must match exactly and the centre must match to the
/// nearest millimetre on X and Z. The result is independent of the stored Y,
/// foundation, and cost.
fn same_placement(placement: &Placement, request: &PlacementRequest) -> bool {
    placement.blueprint_hash == request.blueprint_hash
        && placement.rotation_deg == request.rotation_deg
        && centre_mm(placement.center[0]) == centre_mm(request.center_x)
        && centre_mm(placement.center[2]) == centre_mm(request.center_z)
}

fn centre_mm(value: f32) -> i64 {
    (f64::from(value) * 1_000.0).round() as i64
}

fn placement_footprints_overlap(a: &Placement, b: &Placement) -> bool {
    let a_min_x = a.center[0] - a.footprint_m[0] * 0.5;
    let a_max_x = a.center[0] + a.footprint_m[0] * 0.5;
    let a_min_z = a.center[2] - a.footprint_m[1] * 0.5;
    let a_max_z = a.center[2] + a.footprint_m[1] * 0.5;
    let b_min_x = b.center[0] - b.footprint_m[0] * 0.5;
    let b_max_x = b.center[0] + b.footprint_m[0] * 0.5;
    let b_min_z = b.center[2] - b.footprint_m[1] * 0.5;
    let b_max_z = b.center[2] + b.footprint_m[1] * 0.5;
    a_min_x < b_max_x + PLACEMENT_GAP_M
        && b_min_x < a_max_x + PLACEMENT_GAP_M
        && a_min_z < b_max_z + PLACEMENT_GAP_M
        && b_min_z < a_max_z + PLACEMENT_GAP_M
}

fn reject_placement_error(error: PlacementError) -> (Vec<ServerMessage>, &'static str) {
    let code = match &error {
        PlacementError::Overlap { .. } => crate::protocol::codes::PLACEMENT_OVERLAP,
        PlacementError::CoordinateOutOfRange { .. } | PlacementError::InvalidCoordinate { .. } => {
            crate::protocol::codes::PLACEMENT_OUT_OF_RANGE
        }
        PlacementError::InvalidRotation { .. } => {
            crate::protocol::codes::PLACEMENT_ROTATION_INVALID
        }
        PlacementError::IdExhausted => crate::protocol::codes::PLACEMENT_STORE_FULL,
        _ => crate::protocol::codes::PLACEMENT_REJECTED,
    };
    reject_with(code, error.to_string())
}

fn reject_construction_error(error: ConstructionError) -> (Vec<ServerMessage>, &'static str) {
    let code = match &error {
        ConstructionError::TooManySites(_) => crate::protocol::codes::PLACEMENT_STORE_FULL,
        _ => crate::protocol::codes::PLACEMENT_REJECTED,
    };
    reject_with(code, error.to_string())
}

/// Result of one deterministic authority loopback run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AuthorityReport {
    /// Client commands accepted or rejected by the executor.
    pub commands: u64,
    /// Application frames exchanged in both directions.
    pub frames: u64,
    /// Final world checksum.
    pub checksum: String,
    /// Final authoritative tick.
    pub tick: u64,
    /// Final treasury balance.
    pub balance: i64,
    /// Population at the end of the run.
    pub population: u32,
    /// Deterministic session identifier.
    pub session_id: String,
}

/// Run one deterministic authority exchange over TCP loopback:
/// hello → welcome, set_tax → snapshot, place_road → snapshot, ping → pong,
/// resume → snapshot, disconnect → goodbye.
///
/// Both sides use bounded socket timeouts; the harness never sleeps.
pub fn run_authority_loopback() -> io::Result<AuthorityReport> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let address = listener.local_addr()?;

    let server = thread::spawn(move || serve_authority(listener));
    let client_result = run_authority_client(address);
    let server_result = server
        .join()
        .map_err(|_| io::Error::other("authority loopback server thread panicked"))?;

    client_result?;
    server_result
}

/// Counters for one served session.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct SessionStats {
    commands: u64,
    forbidden: u64,
    rate_limited: u64,
    resumed: bool,
}

fn response_code(response: &ServerMessage) -> Option<&str> {
    match response {
        ServerMessage::Reject { code, .. } => Some(code.as_str()),
        _ => None,
    }
}

/// Serve one accepted TCP connection with the authoritative executor.
///
/// Reads length-prefixed JSON commands until `disconnect`, EOF, or an I/O
/// error, and returns the number of application frames exchanged. A peer that
/// connects and closes without a frame is a clean session close.
pub fn serve_world_connection(stream: TcpStream, seed: u64, role: ClientRole) -> io::Result<u64> {
    serve_world_session(stream, ServerWorld::with_role(seed, role))
        .map(|(_world, frames, _stats)| frames)
}

fn serve_world_session(
    mut stream: TcpStream,
    mut world: ServerWorld,
) -> io::Result<(ServerWorld, u64, SessionStats)> {
    configure_stream(&stream)?;

    let mut frames = 0u64;
    let mut stats = SessionStats::default();

    loop {
        let payload = match read_frame(&mut stream) {
            Ok(payload) => payload,
            // EOF at the header or body boundary means the peer went away.
            Err(FrameError::Truncated { .. }) | Err(FrameError::Io(_)) => break,
            Err(error) => return Err(io::Error::other(error.to_string())),
        };
        frames += 1;
        stats.commands += 1;

        let responses = match decode_client_command(&payload) {
            Ok(command) => {
                let responses = world.apply_all(&command);
                for response in &responses {
                    match response_code(response) {
                        Some(codes::FORBIDDEN) => stats.forbidden += 1,
                        Some(codes::RATE_LIMITED) => stats.rate_limited += 1,
                        _ => {}
                    }
                    if matches!(response, ServerMessage::Welcome { resumed: true, .. }) {
                        stats.resumed = true;
                    }
                }
                responses
            }
            Err(rejection) => vec![rejection.into_message()],
        };
        for response in &responses {
            write_json_frame(&mut stream, response).map_err(frame_to_io)?;
            frames += 1;
        }

        if world.is_closed() {
            break;
        }
    }

    Ok((world, frames, stats))
}

fn serve_authority(listener: TcpListener) -> io::Result<AuthorityReport> {
    let (stream, _peer) = listener.accept()?;
    // `time_control` is admin-only, so the authority transcript runs as admin.
    let (world, frames, stats) = serve_world_session(
        stream,
        ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin),
    )?;

    Ok(AuthorityReport {
        commands: stats.commands,
        frames,
        checksum: world.checksum(),
        tick: world.tick,
        balance: world.balance_units(),
        population: world.population,
        session_id: world.session_id().to_string(),
    })
}

fn run_authority_client(address: SocketAddr) -> io::Result<()> {
    let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&stream)?;

    // A local reference world pins the exact expected responses. Any transport
    // or state divergence fails the exchange.
    let mut reference = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);
    let expected_population = SessionConfig::for_seed(LOOPBACK_SEED).population;

    let hello = ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "authority".to_string(),
    };
    match exchange(&mut stream, &mut reference, &hello)? {
        ServerMessage::Welcome {
            session_id,
            tick,
            protocol_version,
            resumed: false,
            ..
        } if tick == 0
            && protocol_version == PROTOCOL_VERSION
            && session_id == session_id_for_seed(LOOPBACK_SEED) => {}
        other => return Err(unexpected("welcome", &other)),
    }

    let tax = ClientCommand::SetTax {
        resident_rate: 12,
        business_rate: 8,
    };
    match exchange(&mut stream, &mut reference, &tax)? {
        ServerMessage::Snapshot {
            tick,
            population,
            balance,
            checksum,
            ..
        } if tick == 1
            && population == expected_population
            && balance == STARTING_BALANCE as i64
            && checksum.len() == 16 => {}
        other => return Err(unexpected("set_tax snapshot", &other)),
    }

    let road = ClientCommand::PlaceRoad {
        start: [0, 0],
        end: [8, 0],
    };
    let road_snapshot = exchange(&mut stream, &mut reference, &road)?;
    match road_snapshot {
        ServerMessage::Snapshot {
            tick,
            population,
            balance,
            checksum,
            ..
        } if tick == 2
            && population == expected_population
            && balance == STARTING_BALANCE as i64
            && checksum.len() == 16 => {}
        other => return Err(unexpected("place_road snapshot", &other)),
    }

    match exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::Ping { nonce: 7 },
    )? {
        ServerMessage::Pong { nonce: 7 } => {}
        other => return Err(unexpected("pong", &other)),
    }

    let resume = ClientCommand::TimeControl {
        action: TimeAction::Resume,
    };
    match exchange(&mut stream, &mut reference, &resume)? {
        ServerMessage::Snapshot { tick: 2, .. } => {}
        other => return Err(unexpected("resume snapshot", &other)),
    }

    match exchange(&mut stream, &mut reference, &ClientCommand::Disconnect)? {
        ServerMessage::Goodbye => {}
        other => return Err(unexpected("goodbye", &other)),
    }

    Ok(())
}

/// Result of one deterministic interest loopback run.
#[derive(Debug, Clone, PartialEq)]
pub struct InterestReport {
    /// Client commands accepted or rejected by the executor.
    pub commands: u64,
    /// Application frames exchanged in both directions.
    pub frames: u64,
    /// Final interest centre `[x, z]` in metres.
    pub center: [f32; 2],
    /// Final interest radius in metres.
    pub radius_m: f32,
    /// Roads whose midpoint was inside the final interest circle.
    pub visible_roads: u32,
    /// Road details carried by the final `interest_view`.
    pub view_roads: u32,
    /// Whether the final `interest_view` was truncated by the 64-road cap.
    pub view_truncated: bool,
    /// Building details carried by the final `interest_view`.
    pub view_buildings: u32,
    /// Whether the final `interest_view` was truncated by the 64-building cap.
    pub view_buildings_truncated: bool,
    /// Final authoritative tick (interest commands do not advance it).
    pub tick: u64,
    /// Final world checksum.
    pub checksum: String,
}

/// Run one deterministic interest exchange over TCP loopback.
///
/// Two roads are placed, one inside the final viewport and one far outside.
/// `set_interest` is then narrowed, moved, and restored; every response is
/// compared against a local reference world, including `visible_roads` and the
/// unchanged tick and checksum. Both sides use bounded socket timeouts; the
/// harness never sleeps.
pub fn run_interest_loopback() -> io::Result<InterestReport> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let address = listener.local_addr()?;

    let server = thread::spawn(move || serve_interest(listener));
    let client_result = run_interest_client(address);
    let server_result = server
        .join()
        .map_err(|_| io::Error::other("interest loopback server thread panicked"))?;

    client_result?;
    server_result
}

fn serve_interest(listener: TcpListener) -> io::Result<InterestReport> {
    let (stream, _peer) = listener.accept()?;
    // Roads need the mayor role; set_interest itself is open to viewers too.
    let (world, frames, stats) = serve_world_session(
        stream,
        ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Mayor),
    )?;

    let ServerMessage::InterestView {
        roads,
        truncated,
        buildings,
        buildings_truncated,
        ..
    } = world.interest_view()
    else {
        return Err(io::Error::other(
            "interest view built an unexpected server message",
        ));
    };

    Ok(InterestReport {
        commands: stats.commands,
        frames,
        center: world.interest_center(),
        radius_m: world.interest_radius_m(),
        visible_roads: world.visible_roads(),
        view_roads: u32::try_from(roads.len()).unwrap_or(u32::MAX),
        view_truncated: truncated,
        view_buildings: u32::try_from(buildings.len()).unwrap_or(u32::MAX),
        view_buildings_truncated: buildings_truncated,
        tick: world.tick,
        checksum: world.checksum(),
    })
}

fn run_interest_client(address: SocketAddr) -> io::Result<()> {
    let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&stream)?;

    let mut reference = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Mayor);
    expect_welcome(&exchange(
        &mut stream,
        &mut reference,
        &loopback_hello("interest"),
    )?)?;

    for (expected_tick, expected_visible, road) in
        [(1, 1, ([0, 0], [8, 0])), (2, 2, ([100, 100], [108, 100]))]
    {
        match exchange(
            &mut stream,
            &mut reference,
            &ClientCommand::PlaceRoad {
                start: road.0,
                end: road.1,
            },
        )? {
            ServerMessage::Snapshot {
                tick,
                visible_roads,
                ..
            } if tick == expected_tick && visible_roads == expected_visible => {}
            other => return Err(unexpected("interest place_road snapshot", &other)),
        }
    }
    let checksum = reference.checksum();
    // The seeded city has 131 completed buildings, so the default viewport
    // exercises the 64-building cap rather than an empty list.
    assert!(
        reference.buildings > MAX_INTEREST_BUILDINGS as u32,
        "loopback needs more than {MAX_INTEREST_BUILDINGS} buildings to exercise truncation"
    );
    let full_buildings: Vec<u64> = (1..=MAX_INTEREST_BUILDINGS as u64).collect();

    let full_view = ClientCommand::SetInterest {
        center_x: 0.0,
        center_z: 0.0,
        radius_m: 2_048.0,
    };
    expect_interest_batch(
        &exchange_all(&mut stream, &mut reference, &full_view)?,
        &checksum,
        [0.0, 0.0],
        2_048.0,
        2,
        &[
            (1, [0, 0], [8, 0], WORLD_ROAD_WIDTH_M),
            (2, [100, 100], [108, 100], WORLD_ROAD_WIDTH_M),
        ],
        false,
        &full_buildings,
        true,
    )?;

    let near_origin = ClientCommand::SetInterest {
        center_x: 0.0,
        center_z: 0.0,
        radius_m: 16.0,
    };
    expect_interest_batch(
        &exchange_all(&mut stream, &mut reference, &near_origin)?,
        &checksum,
        [0.0, 0.0],
        16.0,
        1,
        &[(1, [0, 0], [8, 0], WORLD_ROAD_WIDTH_M)],
        false,
        &[1],
        false,
    )?;

    let near_far_road = ClientCommand::SetInterest {
        center_x: 100.0,
        center_z: 100.0,
        radius_m: 16.0,
    };
    expect_interest_batch(
        &exchange_all(&mut stream, &mut reference, &near_far_road)?,
        &checksum,
        [100.0, 100.0],
        16.0,
        1,
        &[(2, [100, 100], [108, 100], WORLD_ROAD_WIDTH_M)],
        false,
        &[],
        false,
    )?;

    // Restore the small origin viewport so the reported line shows filtering.
    expect_interest_batch(
        &exchange_all(&mut stream, &mut reference, &near_origin)?,
        &checksum,
        [0.0, 0.0],
        16.0,
        1,
        &[(1, [0, 0], [8, 0], WORLD_ROAD_WIDTH_M)],
        false,
        &[1],
        false,
    )?;

    expect_goodbye(&exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::Disconnect,
    )?)
}

/// Assert one `set_interest` batch: snapshot first, filtered view second.
#[allow(clippy::too_many_arguments)]
fn expect_interest_batch(
    messages: &[ServerMessage],
    checksum: &str,
    expected_center: [f32; 2],
    expected_radius: f32,
    expected_visible: u32,
    expected_roads: &[(u64, [i32; 2], [i32; 2], u8)],
    expected_truncated: bool,
    expected_buildings: &[u64],
    expected_buildings_truncated: bool,
) -> io::Result<()> {
    match messages {
        [ServerMessage::Snapshot {
            tick: 2,
            checksum: observed,
            interest_center,
            interest_radius_m,
            visible_roads,
            ..
        }, ServerMessage::InterestView {
            tick: 2,
            center,
            radius_m,
            roads,
            truncated,
            buildings,
            buildings_truncated,
        }] if observed == checksum
            && *interest_center == expected_center
            && (*interest_radius_m - expected_radius).abs() < f32::EPSILON
            && *visible_roads == expected_visible
            && *center == expected_center
            && (*radius_m - expected_radius).abs() < f32::EPSILON
            && *truncated == expected_truncated
            && roads.len() == expected_roads.len()
            && roads.iter().zip(expected_roads).all(|(road, expected)| {
                road.id == expected.0
                    && road.start == expected.1
                    && road.end == expected.2
                    && road.width_m == expected.3
            })
            && buildings.len() == expected_buildings.len()
            && buildings
                .iter()
                .zip(expected_buildings)
                .all(|(building, id)| building == &synthetic_building(*id))
            && *buildings_truncated == expected_buildings_truncated =>
        {
            Ok(())
        }
        other => Err(io::Error::other(format!(
            "interest loopback expected snapshot + interest_view at {expected_center:?} \
             radius {expected_radius}, received {other:?}"
        ))),
    }
}

/// Result of one deterministic role/rate-limit loopback run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RolesReport {
    /// Sessions served (viewer, mayor, admin).
    pub sessions: u64,
    /// Commands denied by the role matrix.
    pub role_checks: u64,
    /// Commands rejected by the deterministic token bucket.
    pub rate_limited: u64,
    /// Retained audit entries across every session.
    pub audit: u64,
    /// FNV-1a over every audited command, in session order.
    pub checksum: String,
}

/// Run three deterministic sessions over TCP loopback:
///
/// * viewer: `set_tax`, `place_road`, and `time_control` are forbidden;
/// * mayor: `set_tax` and `place_road` succeed, `time_control` is forbidden;
/// * admin: `step` succeeds, then pings until the token bucket rate-limits one.
///
/// Both sides use bounded socket timeouts; the harness never sleeps.
pub fn run_roles_loopback() -> io::Result<RolesReport> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let address = listener.local_addr()?;

    let server = thread::spawn(move || serve_roles(listener));
    let client_result = run_roles_client(address);
    let server_result = server
        .join()
        .map_err(|_| io::Error::other("roles loopback server thread panicked"))?;

    client_result?;
    server_result
}

fn serve_roles(listener: TcpListener) -> io::Result<RolesReport> {
    let mut report = RolesReport {
        sessions: 0,
        role_checks: 0,
        rate_limited: 0,
        audit: 0,
        checksum: String::new(),
    };
    let mut hash = FNV_OFFSET;

    for role in ClientRole::ALL {
        let (stream, _peer) = listener.accept()?;
        let (world, _frames, stats) =
            serve_world_session(stream, ServerWorld::with_role(LOOPBACK_SEED, role))?;
        report.sessions += 1;
        report.role_checks += stats.forbidden;
        report.rate_limited += stats.rate_limited;
        for entry in world.audit_state() {
            report.audit += 1;
            hash = audit_entry_hash(hash, &entry);
        }
    }

    report.checksum = format!("{hash:016x}");
    Ok(report)
}

fn run_roles_client(address: SocketAddr) -> io::Result<()> {
    run_viewer_role_session(address)?;
    run_mayor_role_session(address)?;
    run_admin_role_session(address)?;
    Ok(())
}

fn role_reference(address: SocketAddr, role: ClientRole) -> io::Result<(TcpStream, ServerWorld)> {
    let stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&stream)?;
    Ok((stream, ServerWorld::with_role(LOOPBACK_SEED, role)))
}

fn loopback_hello(player_name: &str) -> ClientCommand {
    ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: player_name.to_string(),
    }
}

fn expect_welcome(message: &ServerMessage) -> io::Result<()> {
    match message {
        ServerMessage::Welcome {
            session_id,
            tick: 0,
            protocol_version,
            resumed: false,
            ..
        } if session_id == &session_id_for_seed(LOOPBACK_SEED)
            && *protocol_version == PROTOCOL_VERSION =>
        {
            Ok(())
        }
        other => Err(unexpected("welcome", other)),
    }
}

fn expect_goodbye(message: &ServerMessage) -> io::Result<()> {
    match message {
        ServerMessage::Goodbye => Ok(()),
        other => Err(unexpected("goodbye", other)),
    }
}

fn expect_forbidden(message: &ServerMessage) -> io::Result<()> {
    match message {
        ServerMessage::Reject { code, .. } if code == codes::FORBIDDEN => Ok(()),
        other => Err(unexpected("role.forbidden", other)),
    }
}

fn run_viewer_role_session(address: SocketAddr) -> io::Result<()> {
    let (mut stream, mut reference) = role_reference(address, ClientRole::Viewer)?;
    expect_welcome(&exchange(
        &mut stream,
        &mut reference,
        &loopback_hello("role"),
    )?)?;

    for command in [
        ClientCommand::SetTax {
            resident_rate: 10,
            business_rate: 10,
        },
        ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        },
        ClientCommand::TimeControl {
            action: TimeAction::Step,
        },
    ] {
        expect_forbidden(&exchange(&mut stream, &mut reference, &command)?)?;
    }

    match exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::Ping { nonce: 1 },
    )? {
        ServerMessage::Pong { nonce: 1 } => {}
        other => return Err(unexpected("viewer pong", &other)),
    }
    expect_goodbye(&exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::Disconnect,
    )?)
}

fn run_mayor_role_session(address: SocketAddr) -> io::Result<()> {
    let (mut stream, mut reference) = role_reference(address, ClientRole::Mayor)?;
    expect_welcome(&exchange(
        &mut stream,
        &mut reference,
        &loopback_hello("role"),
    )?)?;

    match exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        },
    )? {
        ServerMessage::Snapshot { tick: 1, .. } => {}
        other => return Err(unexpected("mayor set_tax snapshot", &other)),
    }
    match exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        },
    )? {
        ServerMessage::Snapshot { tick: 2, .. } => {}
        other => return Err(unexpected("mayor place_road snapshot", &other)),
    }
    expect_forbidden(&exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::TimeControl {
            action: TimeAction::Step,
        },
    )?)?;

    match exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::Ping { nonce: 2 },
    )? {
        ServerMessage::Pong { nonce: 2 } => {}
        other => return Err(unexpected("mayor pong", &other)),
    }
    expect_goodbye(&exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::Disconnect,
    )?)
}

fn run_admin_role_session(address: SocketAddr) -> io::Result<()> {
    let (mut stream, mut reference) = role_reference(address, ClientRole::Admin)?;
    expect_welcome(&exchange(
        &mut stream,
        &mut reference,
        &loopback_hello("role"),
    )?)?;

    match exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::TimeControl {
            action: TimeAction::Step,
        },
    )? {
        ServerMessage::Snapshot { tick: 1, .. } => {}
        other => return Err(unexpected("admin step snapshot", &other)),
    }

    // A full bucket plus the command-clock refill is a few dozen commands.
    let limit = RATE_BURST_CREDITS * 4;
    let mut limited = false;
    for nonce in 0..limit {
        match exchange(&mut stream, &mut reference, &ClientCommand::Ping { nonce })? {
            ServerMessage::Pong { nonce: echoed } if echoed == nonce => {}
            ServerMessage::Reject { code, .. } if code == codes::RATE_LIMITED => {
                limited = true;
                break;
            }
            other => return Err(unexpected("pong or rate.limited", &other)),
        }
    }
    if !limited {
        return Err(io::Error::other(format!(
            "rate limit was not reached within {limit} pings"
        )));
    }

    expect_goodbye(&exchange(
        &mut stream,
        &mut reference,
        &ClientCommand::Disconnect,
    )?)
}

/// Result of one deterministic reconnect loopback run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResumeReport {
    /// TCP sessions served (the initial session and the resumed one).
    pub sessions: u64,
    /// Client commands accepted or rejected by the executor.
    pub commands: u64,
    /// Application frames exchanged in both directions.
    pub frames: u64,
    /// Whether the second session resumed instead of sending `hello`.
    pub resumed: bool,
    /// Final authoritative tick.
    pub tick: u64,
    /// Final world checksum.
    pub checksum: String,
    /// Deterministic session identifier / token.
    pub session_id: String,
}

/// Run one deterministic reconnect exchange over TCP loopback.
///
/// Connection 1 runs hello, set-tax, and disconnect. Connection 2 resumes the
/// same in-memory world and receives a resumed welcome plus a snapshot before
/// disconnecting. The client compares every response against a local reference
/// world, so transport and state divergence fail the smoke. Both sides use
/// bounded socket timeouts; the harness never sleeps.
pub fn run_resume_loopback() -> io::Result<ResumeReport> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let address = listener.local_addr()?;

    let server = thread::spawn(move || serve_resume(listener));
    let client_result = run_resume_client(address);
    let server_result = server
        .join()
        .map_err(|_| io::Error::other("resume loopback server thread panicked"))?;

    client_result?;
    server_result
}

fn serve_resume(listener: TcpListener) -> io::Result<ResumeReport> {
    let (first, _peer) = listener.accept()?;
    let (mut world, first_frames, first_stats) = serve_world_session(
        first,
        ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin),
    )?;

    // The reconnect happens on a new socket against the same world.
    world.begin_connection();

    let (second, _peer) = listener.accept()?;
    let (world, second_frames, second_stats) = serve_world_session(second, world)?;

    Ok(ResumeReport {
        sessions: 2,
        commands: first_stats.commands.saturating_add(second_stats.commands),
        frames: first_frames.saturating_add(second_frames),
        resumed: first_stats.resumed || second_stats.resumed,
        tick: world.tick,
        checksum: world.checksum(),
        session_id: world.session_id().to_string(),
    })
}

fn run_resume_client(address: SocketAddr) -> io::Result<()> {
    let mut reference = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);

    let mut first = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&first)?;

    let token = match exchange(&mut first, &mut reference, &loopback_hello("resume"))? {
        ServerMessage::Welcome {
            session_token,
            resumed: false,
            ..
        } => session_token,
        other => return Err(unexpected("fresh welcome", &other)),
    };

    match exchange(
        &mut first,
        &mut reference,
        &ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        },
    )? {
        ServerMessage::Snapshot { tick: 1, .. } => {}
        other => return Err(unexpected("set_tax snapshot", &other)),
    }

    expect_goodbye(&exchange(
        &mut first,
        &mut reference,
        &ClientCommand::Disconnect,
    )?)?;
    drop(first);

    // A new connection starts from the resumable record left by `disconnect`.
    reference.begin_connection();

    let mut second = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&second)?;

    let resumed = exchange_all(
        &mut second,
        &mut reference,
        &ClientCommand::Resume {
            session_id: token.clone(),
            last_tick: 1,
        },
    )?;
    match resumed.as_slice() {
        [ServerMessage::Welcome {
            resumed: true,
            tick: 1,
            session_token,
            ..
        }, ServerMessage::Snapshot { tick: 1, .. }]
            if session_token == &token => {}
        other => {
            return Err(io::Error::other(format!(
                "resume loopback expected resumed welcome + snapshot, received {other:?}"
            )));
        }
    }

    expect_goodbye(&exchange(
        &mut second,
        &mut reference,
        &ClientCommand::Disconnect,
    )?)
}

fn exchange(
    stream: &mut TcpStream,
    reference: &mut ServerWorld,
    command: &ClientCommand,
) -> io::Result<ServerMessage> {
    exchange_all(stream, reference, command).map(|mut messages| messages.remove(0))
}

fn exchange_all(
    stream: &mut TcpStream,
    reference: &mut ServerWorld,
    command: &ClientCommand,
) -> io::Result<Vec<ServerMessage>> {
    let expected = reference.apply_all(command);
    write_json_frame(stream, command).map_err(frame_to_io)?;
    let mut actual = Vec::with_capacity(expected.len());
    for _ in 0..expected.len() {
        actual.push(read_json_frame::<_, ServerMessage>(stream).map_err(frame_to_io)?);
    }
    if actual != expected {
        return Err(io::Error::other(format!(
            "authority loopback mismatch for `{}`: expected {expected:?}, received {actual:?}",
            command.tag()
        )));
    }
    Ok(actual)
}

fn unexpected(expected: &str, actual: &ServerMessage) -> io::Error {
    io::Error::other(format!(
        "authority loopback expected {expected}, received {actual:?}"
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use core_city::economy::{
        DEFAULT_BUSINESS_TAX_PER_JOB_PER_DAY, DEFAULT_TAX_PER_RESIDENT_PER_DAY,
    };
    use core_city::population::WAGE_PER_WORKER_PER_DAY;
    use core_city::settlement::{SettlementRequest, SettlementRole};

    use crate::protocol::{codes as protocol_codes, decode_client_command, MAX_INTEREST_RADIUS_M};

    const SEED: u64 = LOOPBACK_SEED;

    fn hello() -> ClientCommand {
        ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: "mayor".to_string(),
        }
    }

    fn hello_named(player_name: &str) -> ClientCommand {
        ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: player_name.to_string(),
        }
    }

    fn first_response(messages: Vec<ServerMessage>) -> ServerMessage {
        messages
            .into_iter()
            .next()
            .expect("every command yields a response")
    }

    fn welcome_token(message: &ServerMessage) -> String {
        match message {
            ServerMessage::Welcome { session_token, .. } => session_token.clone(),
            other => panic!("expected welcome, got {other:?}"),
        }
    }

    fn vote(action: crate::protocol::VoteAction, time: Option<TimeAction>) -> ClientCommand {
        ClientCommand::TimeVote { action, time }
    }

    #[test]
    fn hello_content_hash_must_match_the_server_pin() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
        assert!(world.set_content_hash(Some("not-a-hash")).is_err());

        world
            .set_content_hash(Some(&"f".repeat(64)))
            .expect("valid pin");
        match world.apply(&hello()) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, protocol_codes::CONTENT_HASH_MISMATCH);
            }
            other => panic!("expected a content mismatch, got {other:?}"),
        }
        assert!(!world.hello_accepted());
        assert_eq!(
            world.players.count(),
            0,
            "rejection must not register a player"
        );

        world
            .set_content_hash(Some(&"0123456789abcdef".repeat(4)))
            .expect("matching pin");
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));

        world.set_content_hash(None).expect("clear pin");
        let mut unpinned = ServerWorld::with_role(SEED, ClientRole::Admin);
        assert!(matches!(
            unpinned.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
    }

    fn world_with_hello() -> ServerWorld {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        world
    }

    fn world_with_buildings(buildings: u32) -> ServerWorld {
        let mut world =
            ServerWorld::with_population_and_role(SEED, buildings * 25, ClientRole::Mayor);
        assert_eq!(world.buildings, buildings);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        world
    }

    /// One hand-built authoritative placement for interest-view tests.
    ///
    /// The interest view reads only `id`, `center`, and `footprint_m`, so the
    /// record does not need a resolvable package. Values match what a validated
    /// placement would carry.
    fn interest_placement(id: u64, x: f32, z: f32, footprint_m: [f32; 2]) -> Placement {
        Placement {
            id,
            blueprint_id: format!("local:interest_{id}"),
            blueprint_hash: format!("blake3:{id:064x}"),
            blueprint_path: format!("tsbp:blake3:{id:064x}"),
            blueprint_ref: None,
            name: format!("Interest House {id}"),
            center: [x, 40.0, z],
            rotation_deg: 0,
            footprint_m,
            bounds_m: [footprint_m[0], 8.0, footprint_m[1]],
            foundation_m: 0.0,
            material_cost: 1.0,
            resident_capacity: 1,
            job_slots: 0,
            solid_voxels: 1,
            structure: None,
            condition: 1.0,
            condition_at_s: None,
            upgrade_tier: 0,
        }
    }

    #[test]
    fn placement_edit_command_requires_lock_and_pages_by_revision() {
        let placement = interest_placement(7, 0.0, 0.0, [8.0, 8.0]);
        let mut world = world_with_placements(vec![placement.clone()]);
        let lock = ClientCommand::BlueprintLock {
            hash: placement.blueprint_hash.clone(),
        };
        assert!(matches!(
            world.apply(&lock),
            ServerMessage::BlueprintLockResult { .. }
        ));
        let edit = ClientCommand::EditPlacementVoxels {
            placement_id: 7,
            expected_revision: 0,
            edits: vec![PlacementEditOp {
                pos: [1, 2, 3],
                material: 4,
            }],
        };
        assert!(matches!(
            world.apply(&edit),
            ServerMessage::PlacementEditsApplied { revision: 1, .. }
        ));
        let list = ClientCommand::PlacementEdits {
            placement_id: 7,
            after_revision: 0,
        };
        match world.apply(&list) {
            ServerMessage::PlacementEdits {
                edits, revision, ..
            } => {
                assert_eq!(revision, 1);
                assert_eq!(edits.len(), 1);
                assert_eq!(edits[0].revision, 1);
            }
            other => panic!("expected placement_edits, got {other:?}"),
        }
    }

    #[test]
    fn interest_buildings_revision_tracks_edits() {
        let placement = interest_placement(7, 0.0, 0.0, [8.0, 8.0]);
        let mut world = world_with_placements(vec![placement.clone()]);
        let before = world
            .placement_building_matches(std::slice::from_ref(&placement))
            .0;
        assert_eq!(before[0].placement_revision, 0);
        assert!(matches!(
            world.apply(&ClientCommand::BlueprintLock {
                hash: placement.blueprint_hash.clone(),
            }),
            ServerMessage::BlueprintLockResult { .. }
        ));
        assert!(matches!(
            world.apply(&ClientCommand::EditPlacementVoxels {
                placement_id: 7,
                expected_revision: 0,
                edits: vec![PlacementEditOp {
                    pos: [1, 2, 3],
                    material: 4
                }],
            }),
            ServerMessage::PlacementEditsApplied { revision: 1, .. }
        ));
        let after = world.placement_building_matches(&[placement]).0;
        assert_eq!(after[0].placement_revision, 1);
    }

    #[test]
    fn placement_edits_round_trip_through_save() {
        let placement = interest_placement(7, 0.0, 0.0, [8.0, 8.0]);
        let mut world = world_with_placements(vec![placement]);
        let edits = vec![
            PlacementEditOp {
                pos: [1, 2, 3],
                material: 4,
            },
            PlacementEditOp {
                pos: [4, 5, 6],
                material: 5,
            },
        ];
        assert!(matches!(
            world.apply(&ClientCommand::EditPlacementVoxels {
                placement_id: 7,
                expected_revision: 0,
                edits,
            }),
            ServerMessage::PlacementEditsApplied { revision: 1, .. }
        ));
        let json = world.to_save_json_pretty().expect("save");
        assert!(json.contains("placement_edits"));
        let mut loaded = ServerWorld::from_save_json(&json).expect("load");
        assert!(matches!(
            loaded.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        match loaded.apply(&ClientCommand::PlacementEdits {
            placement_id: 7,
            after_revision: 0,
        }) {
            ServerMessage::PlacementEdits {
                revision, edits, ..
            } => {
                assert_eq!(revision, 1);
                assert_eq!(edits.len(), 2);
                assert_eq!(edits[0].revision, 1);
            }
            other => panic!("expected placement_edits, got {other:?}"),
        }
    }

    fn auth_store_json() -> String {
        let hash = crate::auth::accounts::hash_password("password123").expect("hash");
        format!(
            r#"{{"format_version":1,"accounts":[{{"account_id":"local:0f8c8f6d1c2b4a1e","display_name":"alice","argon2id_hash":"{hash}","created_at":1700000000,"disabled":false,"role":"admin"}}]}}"#
        )
    }

    fn auth_world(now: u64) -> ServerWorld {
        let store =
            crate::auth::accounts::AccountStore::parse(&auth_store_json()).expect("account store");
        let mut world = ServerWorld::new(SEED);
        world.enable_auth(store, now);
        world
    }

    fn join_as_alice(world: &mut ServerWorld) -> String {
        match world.apply(&ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "password123".to_string(),
        }) {
            ServerMessage::AuthJoined { session_token, .. } => session_token,
            other => panic!("expected auth_joined, got {other:?}"),
        }
    }

    #[test]
    fn auth_join_verifies_and_binds_operator_role() {
        let hash = crate::auth::accounts::hash_password("password123").expect("hash");
        let json = format!(
            r#"{{"format_version":1,"accounts":[{{"account_id":"local:0f8c8f6d1c2b4a1e","display_name":"alice","argon2id_hash":"{hash}","created_at":1700000000,"disabled":false,"role":"admin"}}]}}"#
        );
        let store = crate::auth::accounts::AccountStore::parse(&json).expect("store");
        let mut world = ServerWorld::new(SEED);
        world.enable_auth(store, 1_700_000_000);
        match world.apply(&ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "password123".to_string(),
        }) {
            ServerMessage::AuthJoined {
                account_id,
                player_id,
                session_token,
                expires_at,
            } => {
                assert_eq!(account_id, "local:0f8c8f6d1c2b4a1e");
                assert!(player_id >= 1);
                assert!(!session_token.is_empty());
                assert_eq!(expires_at, 1_700_086_400);
            }
            other => panic!("expected auth_joined, got {other:?}"),
        }
        assert_eq!(world.role, ClientRole::Admin);
        assert!(world.hello);
        match world.apply(&ClientCommand::AuditLog {
            limit: Some(8),
            tag: Some(AUDIT_JOIN_TAG.to_string()),
            accepted: None,
            role: None,
        }) {
            ServerMessage::AuditLog { entries, .. } => {
                assert!(
                    entries.iter().any(|entry| entry.code == AUDIT_JOIN),
                    "expected auth.joined audit entry, got {entries:?}"
                );
            }
            other => panic!("expected audit_log, got {other:?}"),
        }

        let mut world = ServerWorld::new(SEED);
        world.enable_auth(
            crate::auth::accounts::AccountStore::parse(&json).expect("store"),
            1_700_000_000,
        );
        assert!(matches!(
            world.apply(&ClientCommand::AuthJoin {
                account: "alice".to_string(),
                credential: "wrong".to_string(),
            }),
            ServerMessage::Reject { .. }
        ));
        assert!(!world.hello);
    }

    #[test]
    fn auth_status_exposes_redacted_counters() {
        let mut world = auth_world(1_700_000_000);
        assert!(matches!(
            world.apply(&ClientCommand::AuthJoin {
                account: "alice".to_string(),
                credential: "wrong password".to_string(),
            }),
            ServerMessage::Reject { .. }
        ));
        assert!(
            world
                .audit_state()
                .iter()
                .any(|entry| entry.tag == "auth_join"
                    && entry.code == crate::auth::codes::AUTH_INVALID),
            "a rejected auth_join is audited by code"
        );
        join_as_alice(&mut world);
        match world.apply(&ClientCommand::ServerStatus) {
            ServerMessage::ServerStatus {
                auth: Some(counters),
                ..
            } => {
                assert_eq!(counters.auth_ok, 1);
                assert_eq!(counters.auth_fail, 1);
                assert_eq!(counters.resume_rotated, 0);
                assert_eq!(counters.resume_reuse_detected, 0);
                assert_eq!(counters.banned_attempt, 0);
                assert_eq!(counters.rate_limited, 0);
            }
            other => panic!("expected server_status with auth counters, got {other:?}"),
        }
    }

    #[test]
    fn live_ban_eviction_counts_a_banned_attempt() {
        let mut world = auth_world(1_700_000_000);
        join_as_alice(&mut world);
        let mut bans = crate::auth::bans::BanList::parse(r#"{"format_version":1,"bans":[]}"#)
            .expect("ban list");
        bans.insert(crate::auth::bans::BanEntry {
            account_id: crate::auth::accounts::AccountId::parse("local:0f8c8f6d1c2b4a1e")
                .expect("account id"),
            reason: "test".to_string(),
            created_at: 1_700_000_000,
            expires_at: None,
            created_by: None,
        })
        .expect("insert ban");
        world.auth_mut().expect("auth").set_bans(bans);
        match world.apply(&ClientCommand::ServerStatus) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::AUTH_BANNED);
            }
            other => panic!("expected auth.banned, got {other:?}"),
        }
        assert_eq!(
            world.auth.as_ref().expect("auth").counters().banned_attempt,
            1,
            "the live eviction is counted as a banned attempt"
        );
    }

    fn ip_ban(ip: &str, now: u64, expires_at_unix: Option<u64>) -> crate::auth::bans::BanList {
        let mut bans = crate::auth::bans::BanList::default();
        bans.insert_ip_at(
            ip,
            crate::auth::bans::IpBanRecord {
                reason: "test".to_string(),
                created_at_unix: now.saturating_sub(1),
                expires_at_unix,
                created_by: None,
            },
            now.saturating_sub(1),
        )
        .expect("insert IP ban");
        bans
    }

    #[test]
    fn unexpired_ip_ban_blocks_auth_join() {
        let now = 1_700_000_000;
        let mut world = auth_world(now);
        world.set_session_ip(1, "203.0.113.7".parse().expect("ip"));
        let bans = ip_ban("203.0.113.7", now, Some(now + 60));
        world.auth_mut().expect("auth").set_bans(bans);

        match world.apply(&ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "password123".to_string(),
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::AUTH_BANNED);
            }
            other => panic!("expected auth.banned, got {other:?}"),
        }
        assert_eq!(
            world.auth.as_ref().expect("auth").counters().banned_attempt,
            1,
            "an IP rejection is counted as a banned attempt"
        );
        assert!(!world.hello_accepted(), "no session was created");
    }

    #[test]
    fn expired_ip_ban_does_not_block_auth_join() {
        let now = 1_700_000_000;
        let mut world = auth_world(now);
        world.set_session_ip(1, "203.0.113.7".parse().expect("ip"));
        // Inserted one second before its expiry, so the load-time rule accepts
        // it; at `now` it is already dead.
        let bans = ip_ban("203.0.113.7", now, Some(now));
        world.auth_mut().expect("auth").set_bans(bans);

        match world.apply(&ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "password123".to_string(),
        }) {
            ServerMessage::AuthJoined { .. } => {}
            other => panic!("expected auth_joined, got {other:?}"),
        }
        assert!(world.hello_accepted());
    }

    #[test]
    fn ip_ban_matches_an_ipv4_mapped_peer() {
        let now = 1_700_000_000;
        let mut world = auth_world(now);
        world.set_session_ip(1, "::ffff:203.0.113.7".parse().expect("mapped ip"));
        let bans = ip_ban("203.0.113.7", now, None);
        world.auth_mut().expect("auth").set_bans(bans);

        match world.apply(&ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "password123".to_string(),
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::AUTH_BANNED);
            }
            other => panic!("expected auth.banned, got {other:?}"),
        }
    }

    #[test]
    fn cidr_range_blocks_auth_join_for_covered_peers_only() {
        let now = 1_700_000_000;
        // First and last host of a v4 /24 are denied through the normal
        // admission path with the same generic code as an exact ban.
        for peer in ["192.0.2.0", "192.0.2.255"] {
            let mut world = auth_world(now);
            world.set_session_ip(1, peer.parse().expect("peer ip"));
            let bans = ip_ban("192.0.2.0/24", now, None);
            world.auth_mut().expect("auth").set_bans(bans);
            match world.apply(&ClientCommand::AuthJoin {
                account: "alice".to_string(),
                credential: "password123".to_string(),
            }) {
                ServerMessage::Reject { code, .. } => {
                    assert_eq!(code, crate::auth::codes::AUTH_BANNED, "{peer}");
                }
                other => panic!("expected auth.banned for {peer}, got {other:?}"),
            }
            assert!(!world.hello_accepted(), "{peer} must not get a session");
        }

        // Just outside the range still joins.
        for peer in ["192.0.1.255", "192.0.3.0"] {
            let mut world = auth_world(now);
            world.set_session_ip(1, peer.parse().expect("peer ip"));
            let bans = ip_ban("192.0.2.0/24", now, None);
            world.auth_mut().expect("auth").set_bans(bans);
            join_as_alice(&mut world);
            assert!(world.hello_accepted(), "{peer} is outside the range");
        }

        // A native v6 range uses the same path.
        let mut world = auth_world(now);
        world.set_session_ip(1, "2001:db8:1::dead".parse().expect("v6 peer"));
        let bans = ip_ban("2001:db8::/32", now, None);
        world.auth_mut().expect("auth").set_bans(bans);
        match world.apply(&ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "password123".to_string(),
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::AUTH_BANNED);
            }
            other => panic!("expected auth.banned for the v6 range, got {other:?}"),
        }
    }

    #[test]
    fn auth_requires_join_before_plain_hello() {
        let mut world = auth_world(1_700_000_000);
        let before = world.checksum();
        match world.apply(&hello()) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::AUTH_REQUIRED);
            }
            other => panic!("expected auth.required, got {other:?}"),
        }
        assert!(!world.hello_accepted());
        assert_eq!(
            world.players.count(),
            0,
            "rejection must not register a player"
        );
        assert_eq!(world.checksum(), before, "rejection must not move state");

        let token = join_as_alice(&mut world);
        assert!(!token.is_empty());
        assert!(world.hello_accepted());
        assert_eq!(world.role, ClientRole::Admin);
    }

    #[test]
    fn auth_logout_revokes_the_family_and_blocks_resume() {
        let mut world = auth_world(1_700_000_000);
        let token = join_as_alice(&mut world);
        let checksum = world.checksum();

        // Pre-hello logout is rejected without touching the world.
        let mut fresh = auth_world(1_700_000_000);
        let before = fresh.checksum();
        match fresh.apply(&ClientCommand::Logout) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::AUTH_REQUIRED);
            }
            other => panic!("expected auth.required, got {other:?}"),
        }
        assert_eq!(fresh.checksum(), before);

        assert!(matches!(
            world.apply(&ClientCommand::Logout),
            ServerMessage::Goodbye
        ));
        assert!(!world.hello_accepted());
        assert!(world.is_closed());
        assert_eq!(
            world.checksum(),
            checksum,
            "identity state is not checksummed"
        );

        world.begin_connection();
        match world.apply(&ClientCommand::Resume {
            session_id: token,
            last_tick: world.tick,
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, "resume.revoked");
            }
            other => panic!("expected resume.revoked, got {other:?}"),
        }
        assert!(!world.hello_accepted());
    }

    #[test]
    fn auth_resume_rotates_and_invalidates_the_old_token() {
        let mut world = auth_world(1_700_000_000);
        let first = join_as_alice(&mut world);
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();

        let responses = world.apply_all(&ClientCommand::Resume {
            session_id: first.clone(),
            last_tick: world.tick,
        });
        assert_eq!(responses.len(), 2, "welcome plus snapshot");
        assert!(matches!(
            &responses[0],
            ServerMessage::Welcome { resumed: true, .. }
        ));
        let rotated = welcome_token(&responses[0]);
        assert_ne!(rotated, first, "resume must rotate the token");
        assert!(world.hello_accepted());
        assert_eq!(world.role, ClientRole::Admin);
        assert_eq!(world.player.as_deref(), Some("alice"));

        // A stale generation revokes the whole family, including the token
        // that was issued a moment ago.
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();
        match world.apply(&ClientCommand::Resume {
            session_id: first,
            last_tick: world.tick,
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::RESUME_REVOKED);
            }
            other => panic!("expected resume.revoked, got {other:?}"),
        }
        match world.apply(&ClientCommand::Resume {
            session_id: rotated,
            last_tick: world.tick,
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::RESUME_REVOKED);
            }
            other => panic!("expected resume.revoked, got {other:?}"),
        }
        assert!(!world.hello_accepted());
    }

    #[test]
    fn auth_resume_rejects_expired_and_stale_tokens() {
        let mut world = auth_world(1_700_000_000);
        let token = join_as_alice(&mut world);
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();

        // The token lives 24 h from issue; the injected clock does not extend.
        world.set_auth_now(1_700_086_400);
        match world.apply(&ClientCommand::Resume {
            session_id: token.clone(),
            last_tick: 0,
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::auth::codes::AUTH_EXPIRED);
            }
            other => panic!("expected auth.expired, got {other:?}"),
        }
        assert!(!world.hello_accepted());

        let mut world = auth_world(1_700_000_000);
        let token = join_as_alice(&mut world);
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();
        match world.apply(&ClientCommand::Resume {
            session_id: token,
            last_tick: world.tick + 1,
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, codes::RESUME_STALE);
            }
            other => panic!("expected resume.stale, got {other:?}"),
        }
    }

    #[test]
    fn auth_resume_rejects_after_the_retained_window_closes() {
        let mut world = auth_world(1_700_000_000);
        let token = join_as_alice(&mut world);
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();
        world.tick = world
            .tick
            .saturating_add(crate::world::RESUME_GRACE_TICKS + 1);

        match world.apply(&ClientCommand::Resume {
            session_id: token,
            last_tick: world.tick,
        }) {
            ServerMessage::Reject { code, .. } => assert_eq!(code, codes::RESUME_EXPIRED),
            other => panic!("expected resume.expired, got {other:?}"),
        }
        assert!(!world.is_resumable());
        assert!(!world.hello_accepted());
    }

    #[test]
    fn auth_resume_consumes_the_parked_session_and_window() {
        let mut world = auth_world(1_700_000_000);
        let first = world.open_connection();
        let token = join_as_alice(&mut world);
        world.apply(&ClientCommand::Disconnect);
        let second = world.open_connection();
        assert!(
            world
                .sessions
                .values()
                .any(|state| state.auth_family.is_some()),
            "the disconnected session is parked with its window"
        );

        let responses = world.apply_session(
            second,
            &ClientCommand::Resume {
                session_id: token,
                last_tick: world.tick,
            },
        );
        assert_eq!(responses.len(), 2, "welcome plus snapshot");
        assert!(matches!(
            &responses[0],
            ServerMessage::Welcome { resumed: true, .. }
        ));
        assert!(world.hello_accepted());
        assert!(!world.sessions.contains_key(&first));
        assert!(
            !world
                .sessions
                .values()
                .any(|state| state.auth_family.is_some()),
            "resume removes the matching parked record"
        );
    }

    #[test]
    fn parked_unauthenticated_connection_keeps_peer_ip_until_closed() {
        let mut world = ServerWorld::new(2026);
        let peer: IpAddr = "198.51.100.23".parse().expect("peer ip");
        let first = world.open_connection();
        world.set_session_ip(first, peer);
        let second = world.open_connection();
        world.set_session_ip(second, "198.51.100.24".parse().expect("peer ip"));

        // Opening a second connection parks the first before its first frame.
        world.activate_session(first);
        assert_eq!(world.peer_ip, Some(peer));
        assert!(!world.hello_accepted());
        world.activate_session(second);
        assert!(world.sessions.contains_key(&first));

        world.close_connection(first);
        assert_eq!(world.peer_ip, None);
        world.activate_session(second);
        assert!(world.sessions.contains_key(&first));
        let third = world.open_connection();
        assert_ne!(third, first);
        assert!(
            !world.sessions.contains_key(&first),
            "closed pre-auth connection is pruneable after its peer ip is cleared"
        );
        assert!(world.sessions.contains_key(&second));
    }

    #[test]
    fn parked_auth_sessions_are_pruned_and_release_locks_on_a_later_disconnect() {
        let mut world = auth_world(1_700_000_000);
        let first = world.open_connection();
        join_as_alice(&mut world);
        let hash = format!("blake3:{}", "c".repeat(64));
        assert!(matches!(
            world.apply(&lock_command(&hash)),
            ServerMessage::BlueprintLockResult { .. }
        ));

        // Two live sessions for alice: each disconnect sees the other session
        // and keeps the blueprint lock, leaving two open parked windows.
        //
        // SRV-01 now rejects a second live AuthJoin for the same account, so
        // this test constructs the equivalent pre-guard state directly. The
        // parked-session sweep must still handle a table left by an older
        // process (or a race that predates the guard).
        let second = world.open_connection();
        world.online.remove("alice");
        join_as_alice(&mut world);
        world.apply_session(first, &ClientCommand::Disconnect);
        world.apply_session(second, &ClientCommand::Disconnect);
        // Switch once so the second disconnected session is parked too.
        world.open_connection();
        assert_eq!(
            world
                .sessions
                .values()
                .filter(|state| state.auth_family.is_some())
                .count(),
            2,
            "both disconnected auth sessions stay resumable inside the window"
        );
        assert!(world.blueprint_locks.contains_key(&hash));

        // A hundred connection switches inside the window keep the two windows
        // but sweep every hello-less placeholder parked by the churn.
        for _ in 0..100 {
            let churn = world.open_connection();
            assert!(churn > second);
            world.close_connection(churn);
        }
        assert!(
            world.sessions.len() <= 3,
            "parked table stayed bounded during churn: {}",
            world.sessions.len()
        );

        // Once the grace window closes, one activation prunes both expired
        // sessions and the leftover placeholder.
        world.tick = world
            .tick
            .saturating_add(crate::world::RESUME_GRACE_TICKS + 1);
        world.open_connection();
        assert!(
            world.sessions.len() <= 1,
            "expired parked sessions are pruned: {}",
            world.sessions.len()
        );
        assert!(!world
            .sessions
            .values()
            .any(|state| state.auth_family.is_some()));

        // A later lone disconnect still releases the lock the two stale
        // sessions used to keep alive.
        join_as_alice(&mut world);
        world.apply(&ClientCommand::Disconnect);
        assert!(world.blueprint_locks.is_empty());
    }

    #[test]
    fn rollback_preview_is_read_only_and_stable() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        });
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let save = world.to_save();
        let before = (world.tick, world.checksum(), world.rollback_epoch());

        let first = ServerWorld::rollback_preview_checksum(&save).expect("preview");
        let second = ServerWorld::rollback_preview_checksum(&save).expect("preview");
        assert_eq!(first, second);
        assert_eq!(
            (world.tick, world.checksum(), world.rollback_epoch()),
            before,
            "preview must not mutate the live world"
        );
    }

    #[test]
    fn rollback_apply_restores_boundary_and_keeps_sessions() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        world.apply(&ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        });
        let boundary = world.to_save();
        let boundary_tick = boundary.tick;
        let expected = ServerWorld::rollback_preview_checksum(&boundary).expect("preview");
        let online_before = world.online.len();

        world.apply(&ClientCommand::SetTax {
            resident_rate: 99,
            business_rate: 77,
        });
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 8],
            end: [8, 8],
        });
        assert!(world.tick > boundary_tick);
        let audit_before_apply = world.audit_len();

        let checksum = world
            .apply_rollback_save(boundary, None)
            .expect("rollback apply");
        assert_eq!(checksum, expected);
        assert_eq!(world.checksum(), expected);
        assert_eq!(world.tick, boundary_tick);
        assert_eq!(world.rollback_epoch(), 1);
        assert!(world.hello_accepted(), "session must survive a rollback");
        assert_eq!(world.online.len(), online_before);
        assert_eq!(world.audit_len(), audit_before_apply + 1);
        assert_eq!(
            world.audit_state().last().expect("rollback audit").tag,
            "journal_rollback_apply"
        );

        let replay = world.to_save();
        let again = world
            .apply_rollback_save(replay, None)
            .expect("second rollback apply");
        assert_eq!(again, expected);
        assert_eq!(world.rollback_epoch(), 2);
    }

    #[test]
    fn rollback_preserves_authenticated_session_content_mode_and_process_config() {
        let now = 1_700_000_000;
        let mut world = auth_world(now);
        let peer: std::net::IpAddr = "203.0.113.7".parse().expect("peer");
        world.set_session_ip(1, peer);
        let token = join_as_alice(&mut world);
        assert!(!token.is_empty());
        assert!(world.hello);
        assert_eq!(world.role, ClientRole::Admin);
        let family = world.auth_family.expect("auth family");
        let account = world.account.clone().expect("account");
        assert_eq!(world.peer_ip, Some(peer));
        world.set_save_rotate(Some(3));
        world.set_content_read_only(true);
        let runtime = live_runtime_content();
        world.set_runtime_content(Some(runtime.clone()));

        let boundary = world.to_save();
        let expected = ServerWorld::rollback_preview_checksum(&boundary).expect("preview");
        let checksum = world
            .apply_rollback_save(boundary, None)
            .expect("rollback apply");
        assert_eq!(checksum, expected);

        assert_eq!(world.save_rotate(), Some(3));
        assert!(world.is_content_read_only());
        assert!(
            std::sync::Arc::ptr_eq(
                world.runtime_content.as_ref().expect("runtime content"),
                &runtime
            ),
            "process runtime content must survive rollback"
        );
        assert_eq!(world.auth_family, Some(family));
        assert_eq!(world.account.as_ref(), Some(&account));
        assert_eq!(world.peer_ip, Some(peer));
        assert_eq!(world.session_account_id(1), Some(account.clone()));
        assert_eq!(
            world
                .auth
                .as_ref()
                .expect("auth")
                .tokens()
                .active_for_account(&account, now),
            1,
            "the token family stays live across rollback"
        );

        // The preserved account is still watched by live account-ban eviction.
        let mut bans = crate::auth::bans::BanList::default();
        bans.insert(crate::auth::bans::BanEntry {
            account_id: account.clone(),
            reason: "rollback ban check".to_string(),
            created_at: now.saturating_sub(1),
            expires_at: None,
            created_by: None,
        })
        .expect("account ban");
        world.auth_mut().expect("auth").set_bans(bans);
        expect_reject(
            &world.apply(&ClientCommand::ServerStatus),
            crate::auth::codes::AUTH_BANNED,
        );
    }

    #[test]
    fn rollback_preserves_peer_ip_for_ban_eviction_and_logout_revokes_family() {
        let now = 1_700_000_000;
        let mut world = auth_world(now);
        let peer: std::net::IpAddr = "203.0.113.8".parse().expect("peer");
        world.set_session_ip(1, peer);
        let _token = join_as_alice(&mut world);
        let account = world.account.clone().expect("account");
        let boundary = world.to_save();
        world
            .apply_rollback_save(boundary, None)
            .expect("rollback apply");
        assert_eq!(world.peer_ip, Some(peer));
        assert_eq!(
            world
                .auth
                .as_ref()
                .expect("auth")
                .tokens()
                .active_for_account(&account, now),
            1
        );

        // Logout after rollback invalidates the transplanted token family.
        assert!(matches!(
            world.apply(&ClientCommand::Logout),
            ServerMessage::Goodbye
        ));
        assert_eq!(
            world
                .auth
                .as_ref()
                .expect("auth")
                .tokens()
                .active_for_account(&account, now),
            0,
            "logout must revoke the surviving token family"
        );

        // A second rolled-back session proves the transplanted peer IP still
        // triggers live IP-ban eviction.
        let mut world = auth_world(now);
        world.set_session_ip(1, peer);
        let _token = join_as_alice(&mut world);
        let boundary = world.to_save();
        world
            .apply_rollback_save(boundary, None)
            .expect("rollback apply");
        let mut bans = crate::auth::bans::BanList::default();
        bans.insert_ip_at(
            "203.0.113.8",
            crate::auth::bans::IpBanRecord {
                reason: "rollback ip ban check".to_string(),
                created_at_unix: now.saturating_sub(1),
                expires_at_unix: None,
                created_by: None,
            },
            now.saturating_sub(1),
        )
        .expect("ip ban");
        world.auth_mut().expect("auth").set_bans(bans);
        expect_reject(
            &world.apply(&ClientCommand::ServerStatus),
            crate::auth::codes::AUTH_BANNED,
        );
    }

    #[test]
    fn rollback_rejects_a_mismatched_content_pin_without_mutation() {
        let mut world = world_with_hello();
        world
            .set_content_hash(Some(&"a".repeat(64)))
            .expect("valid pin");
        let save = world.to_save();
        let before = (
            world.tick,
            world.checksum(),
            world.rollback_epoch(),
            world.audit_len(),
        );

        let error = world
            .apply_rollback_save(save, Some(&"b".repeat(64)))
            .expect_err("pin mismatch");
        assert_eq!(error.code(), crate::save::codes::JOURNAL_CONTENT_MISMATCH);
        assert_eq!(
            (
                world.tick,
                world.checksum(),
                world.rollback_epoch(),
                world.audit_len()
            ),
            before
        );
    }

    #[test]
    fn rollback_commands_need_the_listener_ring() {
        let mut world = world_with_hello();
        expect_reject(
            &world.apply(&ClientCommand::JournalRollbackPreview { through_seq: 0 }),
            crate::protocol::codes::JOURNAL_UNAVAILABLE,
        );
        expect_reject(
            &world.apply(&ClientCommand::JournalRollbackApply {
                through_seq: 0,
                expected_checksum: String::new(),
                confirm: true,
            }),
            crate::protocol::codes::JOURNAL_UNAVAILABLE,
        );
    }

    #[test]
    fn placement_edit_log_tracks_revisions_and_pages() {
        let placement = interest_placement(7, 0.0, 0.0, [8.0, 8.0]);
        assert_eq!(ServerWorld::placement_edit_bounds(&placement), [80, 80, 80]);
        let mut log = PlacementEditLog::new(&placement);
        let add = [
            PlacementEditOp {
                pos: [1, 2, 3],
                material: 4,
            },
            PlacementEditOp {
                pos: [4, 5, 6],
                material: 5,
            },
        ];
        assert_eq!(log.push_batch(0, &add, [80, 80, 80]).expect("add"), 1);
        assert_eq!(log.page(0, 4).len(), 2);
        assert_eq!(log.page(0, 4)[0].revision, 1);
        assert!(log.page(1, 4).is_empty());
        let replace = [PlacementEditOp {
            pos: [1, 2, 3],
            material: 0,
        }];
        assert_eq!(
            log.push_batch(1, &replace, [80, 80, 80]).expect("remove"),
            2
        );
        assert_eq!(log.page(1, 4)[0].revision, 2);
        assert!(log.push_batch(1, &replace, [80, 80, 80]).is_err());
        assert!(log
            .push_batch(
                2,
                &[PlacementEditOp {
                    pos: [80, 0, 0],
                    material: 1
                }],
                [80, 80, 80]
            )
            .is_err());
        assert!(log
            .push_batch(
                2,
                &[PlacementEditOp {
                    pos: [1, 1, 1],
                    material: u16::MAX
                }],
                [80, 80, 80]
            )
            .is_err());
        assert_eq!(log.checksum_hex().len(), 16);
    }

    fn world_with_placements(placements: Vec<Placement>) -> ServerWorld {
        let mut world = world_with_hello();
        let mut store = PlacementStore::new(SEED);
        store.next_id = placements
            .iter()
            .map(|placement| placement.id)
            .max()
            .unwrap_or(0)
            + 1;
        store.placements = placements;
        world.placements = Some(store);
        world
    }

    fn expect_reject(message: &ServerMessage, expected_code: &str) {
        match message {
            ServerMessage::Reject { code, message: _ } => assert_eq!(code, expected_code),
            other => panic!("expected rejection `{expected_code}`, got {other:?}"),
        }
    }

    fn expect_snapshot(message: &ServerMessage) -> (u64, u32, i64, String) {
        match message {
            ServerMessage::Snapshot {
                tick,
                population,
                balance,
                checksum,
                ..
            } => (*tick, *population, *balance, checksum.clone()),
            other => panic!("expected snapshot, got {other:?}"),
        }
    }

    fn set_interest(center_x: f64, center_z: f64, radius_m: f64) -> ClientCommand {
        ClientCommand::SetInterest {
            center_x,
            center_z,
            radius_m,
        }
    }

    fn interest_building_view(world: &ServerWorld) -> (Vec<BuildingView>, bool) {
        match world.interest_view() {
            ServerMessage::InterestView {
                buildings,
                buildings_truncated,
                ..
            } => (buildings, buildings_truncated),
            other => panic!("expected interest view, got {other:?}"),
        }
    }

    #[test]
    fn new_worlds_start_with_the_full_default_viewport() {
        let world = ServerWorld::new(SEED);
        assert_eq!(world.interest_center(), [0.0, 0.0]);
        assert_eq!(world.interest_radius_m(), DEFAULT_INTEREST_RADIUS_M as f32);
        assert_eq!(world.visible_roads(), 0);

        match world.snapshot() {
            ServerMessage::Snapshot {
                interest_center,
                interest_radius_m,
                visible_roads: 0,
                ..
            } => {
                assert_eq!(interest_center, [0.0, 0.0]);
                assert_eq!(interest_radius_m, DEFAULT_INTEREST_RADIUS_M as f32);
            }
            other => panic!("expected snapshot, got {other:?}"),
        }
    }

    #[test]
    fn set_interest_updates_the_viewport_without_advancing_the_tick() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let tick = world.tick;
        let checksum = world.checksum();

        match world.apply(&set_interest(4.0, 0.0, 1.0)) {
            ServerMessage::Snapshot {
                tick: observed_tick,
                checksum: observed_checksum,
                interest_center,
                interest_radius_m,
                visible_roads,
                ..
            } => {
                assert_eq!(observed_tick, tick);
                assert_eq!(observed_checksum, checksum);
                assert_eq!(interest_center, [4.0, 0.0]);
                assert_eq!(interest_radius_m, 1.0);
                assert_eq!(visible_roads, 1);
            }
            other => panic!("expected snapshot, got {other:?}"),
        }
        assert_eq!(world.tick, tick, "set_interest is view-only");
        assert_eq!(world.interest_center(), [4.0, 0.0]);
        assert_eq!(world.interest_radius_m(), 1.0);
    }

    #[test]
    fn invalid_interest_is_rejected_without_mutation() {
        let mut world = world_with_hello();
        let before = world.checksum();

        for (command, code) in [
            (
                set_interest(f64::NAN, 0.0, 10.0),
                protocol_codes::INTEREST_INVALID_CENTER,
            ),
            (
                set_interest(0.0, f64::NEG_INFINITY, 10.0),
                protocol_codes::INTEREST_INVALID_CENTER,
            ),
            (
                set_interest(0.0, 0.0, -1.0),
                protocol_codes::INTEREST_RADIUS_OUT_OF_RANGE,
            ),
            (
                set_interest(0.0, 0.0, MAX_INTEREST_RADIUS_M + 0.1),
                protocol_codes::INTEREST_RADIUS_OUT_OF_RANGE,
            ),
            (
                set_interest(0.0, 0.0, f64::INFINITY),
                protocol_codes::INTEREST_RADIUS_OUT_OF_RANGE,
            ),
        ] {
            expect_reject(&world.apply(&command), code);
        }

        assert_eq!(world.tick, 0);
        assert_eq!(world.interest_center(), [0.0, 0.0]);
        assert_eq!(world.interest_radius_m(), DEFAULT_INTEREST_RADIUS_M as f32);
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn interest_is_excluded_from_the_world_checksum() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let before = world.checksum();

        world.apply(&set_interest(100.0, 100.0, 8.0));
        assert_eq!(world.checksum(), before);
        assert_eq!(world.session_checksum, before);

        world.apply(&set_interest(4.0, 0.0, 2_048.0));
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn viewer_role_may_set_its_own_interest() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        assert_eq!(
            ClientRole::required_role_for(&set_interest(0.0, 0.0, 32.0)),
            ClientRole::Viewer
        );

        match world.apply(&set_interest(6.0, -2.0, 32.0)) {
            ServerMessage::Snapshot {
                interest_center,
                interest_radius_m,
                ..
            } => {
                assert_eq!(interest_center, [6.0, -2.0]);
                assert_eq!(interest_radius_m, 32.0);
            }
            other => panic!("expected snapshot, got {other:?}"),
        }

        let audit = world.audit_state();
        let last = audit.last().expect("audit entry");
        assert_eq!(last.tag, "set_interest");
        assert_eq!(last.role, ClientRole::Viewer);
        assert!(last.accepted());
    }

    #[test]
    fn visible_roads_use_an_inclusive_midpoint_distance() {
        let mut world = world_with_hello();
        for (start, end) in [
            ([-3, -2], [3, -2]), // centre (0,-2): inside
            ([8, 0], [12, 0]),   // centre (10,0): exactly on the r=10 boundary
            ([11, 1], [13, 1]),  // centre (12,1): outside
        ] {
            assert!(matches!(
                world.apply(&ClientCommand::PlaceRoad { start, end }),
                ServerMessage::Snapshot { .. }
            ));
        }
        assert_eq!(world.visible_roads(), 3, "default radius sees every road");

        world.apply(&set_interest(0.0, 0.0, 10.0));
        assert_eq!(world.visible_roads(), 2, "inside plus boundary");

        world.apply(&set_interest(0.0, 0.0, 9.9));
        assert_eq!(world.visible_roads(), 1, "boundary is exclusive at 9.9 m");

        world.apply(&set_interest(10.0, 0.0, 0.0));
        assert_eq!(
            world.visible_roads(),
            1,
            "a zero radius still includes a road whose midpoint is the centre"
        );

        world.apply(&set_interest(100.0, 100.0, 10.0));
        assert_eq!(world.visible_roads(), 0);
    }

    #[test]
    fn interest_view_is_empty_when_no_road_midpoint_matches() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [10_000, 10_000],
            end: [10_008, 10_000],
        });
        let tick = world.tick;
        let checksum = world.checksum();

        assert!(world.interest_roads().is_empty());
        match world.interest_view() {
            ServerMessage::InterestView {
                tick: view_tick,
                center,
                radius_m,
                roads,
                truncated,
                ..
            } => {
                assert_eq!(view_tick, tick);
                assert_eq!(center, [0.0, 0.0]);
                assert_eq!(radius_m, DEFAULT_INTEREST_RADIUS_M as f32);
                assert!(roads.is_empty(), "the only road is outside the view");
                assert!(!truncated);
            }
            other => panic!("expected interest view, got {other:?}"),
        }

        let messages = world.apply_all(&set_interest(0.0, 0.0, 16.0));
        match messages.as_slice() {
            [ServerMessage::Snapshot {
                tick: snapshot_tick,
                visible_roads: 0,
                ..
            }, ServerMessage::InterestView {
                roads, truncated, ..
            }] => {
                assert_eq!(*snapshot_tick, tick);
                assert!(roads.is_empty());
                assert!(!truncated);
            }
            other => panic!("expected snapshot + empty interest view, got {other:?}"),
        }
        assert_eq!(world.checksum(), checksum);
    }

    #[test]
    fn interest_view_filters_by_inclusive_midpoint() {
        let mut world = world_with_hello();
        for (start, end) in [
            ([-3, -2], [3, -2]), // centre (0,-2): inside
            ([8, 0], [12, 0]),   // centre (10,0): exactly on the r=10 boundary
            ([11, 1], [13, 1]),  // centre (12,1): outside
        ] {
            world.apply(&ClientCommand::PlaceRoad { start, end });
        }

        let messages = world.apply_all(&set_interest(0.0, 0.0, 10.0));
        match messages.as_slice() {
            [ServerMessage::Snapshot { .. }, ServerMessage::InterestView {
                roads, truncated, ..
            }] => {
                assert_eq!(
                    roads.iter().map(|road| road.id).collect::<Vec<_>>(),
                    vec![1, 2],
                    "inside plus boundary, ascending id"
                );
                assert!(!truncated);
            }
            other => panic!("expected snapshot + interest view, got {other:?}"),
        }

        let messages = world.apply_all(&set_interest(0.0, 0.0, 9.9));
        match messages.as_slice() {
            [_, ServerMessage::InterestView { roads, .. }] => {
                assert_eq!(roads.len(), 1, "boundary is exclusive at 9.9 m");
            }
            other => panic!("expected snapshot + interest view, got {other:?}"),
        }

        // A zero radius still includes a road whose midpoint is the centre.
        let messages = world.apply_all(&set_interest(10.0, 0.0, 0.0));
        match messages.as_slice() {
            [_, ServerMessage::InterestView { roads, .. }] => {
                assert_eq!(roads.len(), 1);
                assert_eq!(roads[0].id, 2);
                assert_eq!(roads[0].start, [8, 0]);
                assert_eq!(roads[0].end, [12, 0]);
                assert_eq!(roads[0].width_m, WORLD_ROAD_WIDTH_M);
            }
            other => panic!("expected snapshot + interest view, got {other:?}"),
        }
    }

    #[test]
    fn interest_view_caps_at_64_and_reports_truncation() {
        let mut world = world_with_hello();
        for index in 0..70 {
            let z = index * 4;
            assert!(matches!(
                world.apply(&ClientCommand::PlaceRoad {
                    start: [10, z],
                    end: [18, z],
                }),
                ServerMessage::Snapshot { .. }
            ));
        }
        world.apply(&set_interest(14.0, 0.0, 2_048.0));
        assert_eq!(world.visible_roads(), 70);
        assert_eq!(world.interest_roads().len(), MAX_INTEREST_ROADS);
        assert_eq!(world.interest_roads()[0].id, 1);

        match world.interest_view() {
            ServerMessage::InterestView {
                roads, truncated, ..
            } => {
                assert_eq!(roads.len(), MAX_INTEREST_ROADS);
                assert!(truncated, "70 matches must mark the view truncated");
                assert_eq!(
                    roads.iter().map(|road| road.id).collect::<Vec<_>>(),
                    (1..=MAX_INTEREST_ROADS as u64).collect::<Vec<_>>(),
                    "the cap keeps the lowest ids"
                );
            }
            other => panic!("expected interest view, got {other:?}"),
        }
    }

    #[test]
    fn interest_view_is_not_truncated_at_exactly_the_cap() {
        let mut world = world_with_hello();
        for index in 0..MAX_INTEREST_ROADS {
            let z = i32::try_from(index).expect("small index") * 4;
            world.apply(&ClientCommand::PlaceRoad {
                start: [10, z],
                end: [18, z],
            });
        }
        world.apply(&set_interest(14.0, 0.0, 2_048.0));
        assert_eq!(world.visible_roads(), MAX_INTEREST_ROADS as u32);

        match world.interest_view() {
            ServerMessage::InterestView {
                roads, truncated, ..
            } => {
                assert_eq!(roads.len(), MAX_INTEREST_ROADS);
                assert!(!truncated, "exactly the cap is not truncated");
            }
            other => panic!("expected interest view, got {other:?}"),
        }
    }

    #[test]
    fn interest_view_orders_roads_by_id_even_when_the_store_is_shuffled() {
        let mut world = world_with_hello();
        for index in 0..5 {
            world.apply(&ClientCommand::PlaceRoad {
                start: [10, index * 4],
                end: [18, index * 4],
            });
        }
        world.roads.roads.reverse();
        world.roads.roads.swap(0, 2);
        world.apply(&set_interest(14.0, 0.0, 2_048.0));

        match world.interest_view() {
            ServerMessage::InterestView { roads, .. } => {
                assert_eq!(
                    roads.iter().map(|road| road.id).collect::<Vec<_>>(),
                    vec![1, 2, 3, 4, 5]
                );
            }
            other => panic!("expected interest view, got {other:?}"),
        }
    }

    #[test]
    fn interest_buildings_are_empty_without_completed_placements() {
        let mut world = world_with_hello();
        world.buildings = 0;

        let (buildings, truncated) = interest_building_view(&world);
        assert!(buildings.is_empty());
        assert!(!truncated, "an empty world cannot drop building records");
        assert!(world.interest_buildings().is_empty());
    }

    #[test]
    fn interest_buildings_carry_exact_centres_in_ascending_id_order() {
        let mut world = world_with_buildings(3);
        world.apply(&set_interest(0.0, 0.0, 200.0));

        let (buildings, truncated) = interest_building_view(&world);
        assert!(!truncated);
        assert_eq!(
            buildings,
            vec![
                BuildingView {
                    id: 1,
                    center: [0.0, 0.0],
                    radius_m: INTEREST_BUILDING_RADIUS_M,
                    placement_revision: 0,
                    name: String::new(),
                    recipe_id: None,
                },
                BuildingView {
                    id: 2,
                    center: [INTEREST_BUILDING_SPACING_M, 0.0],
                    radius_m: INTEREST_BUILDING_RADIUS_M,
                    placement_revision: 0,
                    name: String::new(),
                    recipe_id: None,
                },
                BuildingView {
                    id: 3,
                    center: [2.0 * INTEREST_BUILDING_SPACING_M, 0.0],
                    radius_m: INTEREST_BUILDING_RADIUS_M,
                    placement_revision: 0,
                    name: String::new(),
                    recipe_id: None,
                },
            ]
        );
    }

    #[test]
    fn interest_buildings_cap_at_64_and_report_truncation() {
        let mut world = world_with_buildings(100);
        world.apply(&set_interest(0.0, 0.0, DEFAULT_INTEREST_RADIUS_M));
        let (buildings, truncated) = interest_building_view(&world);

        assert_eq!(buildings.len(), MAX_INTEREST_BUILDINGS);
        assert!(truncated, "100 matches must mark the view truncated");
        assert_eq!(
            buildings
                .iter()
                .map(|building| building.id)
                .collect::<Vec<_>>(),
            (1..=MAX_INTEREST_BUILDINGS as u64).collect::<Vec<_>>(),
            "the cap keeps the lowest ids in deterministic order"
        );

        let mut exact = world_with_buildings(MAX_INTEREST_BUILDINGS as u32);
        exact.apply(&set_interest(0.0, 0.0, DEFAULT_INTEREST_RADIUS_M));
        let (buildings, truncated) = interest_building_view(&exact);
        assert_eq!(buildings.len(), MAX_INTEREST_BUILDINGS);
        assert!(!truncated, "exactly the cap is not truncated");
    }

    #[test]
    fn interest_buildings_outside_the_radius_are_excluded() {
        let mut world = world_with_buildings(10);

        world.apply(&set_interest(0.0, 0.0, 16.0));
        let (buildings, truncated) = interest_building_view(&world);
        assert_eq!(
            buildings
                .iter()
                .map(|building| building.id)
                .collect::<Vec<_>>(),
            vec![1],
            "64 m spacing leaves only the origin building inside r=16"
        );
        assert!(!truncated);

        // A zero radius still includes a building whose centre is the centre.
        world.apply(&set_interest(INTEREST_BUILDING_SPACING_M as f64, 0.0, 0.0));
        let (buildings, _) = interest_building_view(&world);
        assert_eq!(
            buildings
                .iter()
                .map(|building| building.id)
                .collect::<Vec<_>>(),
            vec![2]
        );

        world.apply(&set_interest(100.0, 100.0, 16.0));
        let (buildings, truncated) = interest_building_view(&world);
        assert!(
            buildings.is_empty(),
            "every synthetic centre is out of range"
        );
        assert!(!truncated);
    }

    #[test]
    fn interest_building_view_is_deterministic_across_calls_and_worlds() {
        let mut world = world_with_buildings(80);
        world.apply(&set_interest(32.0, 100.0, 512.0));

        let first = world.interest_view();
        let second = world.interest_view();
        assert_eq!(first, second);
        let first_json = serde_json::to_string(&first).expect("interest view serializes");
        let second_json = serde_json::to_string(&second).expect("interest view serializes");
        assert_eq!(first_json, second_json, "same view, same wire payload");
        assert!(
            first_json.contains("\"buildings\":[{"),
            "the payload actually carries building records"
        );

        let mut replay = world_with_buildings(80);
        replay.apply(&set_interest(32.0, 100.0, 512.0));
        assert_eq!(
            serde_json::to_string(&replay.interest_view()).expect("replay serializes"),
            first_json,
            "an identically seeded world produces the same building records"
        );
    }

    #[test]
    fn interest_buildings_without_a_placement_store_keep_the_synthetic_pin() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.apply(&loopback_hello("interest"));
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        world.apply(&ClientCommand::PlaceRoad {
            start: [100, 100],
            end: [108, 100],
        });
        world.apply(&set_interest(0.0, 0.0, 2_048.0));

        let (buildings, truncated) = interest_building_view(&world);
        assert_eq!(buildings.len(), MAX_INTEREST_BUILDINGS);
        assert!(truncated, "the default viewport still exercises the cap");
        assert_eq!(
            buildings,
            (1..=MAX_INTEREST_BUILDINGS as u64)
                .map(synthetic_building)
                .collect::<Vec<_>>(),
            "no placement store must keep the exact synthetic fixture"
        );
        assert_eq!(
            world.checksum(),
            "6d92be74bdbc11f5",
            "the default interest-world pin must not move"
        );
    }

    #[test]
    fn interest_buildings_use_placement_records_instead_of_the_fixture() {
        let mut world = world_with_placements(vec![interest_placement(7, 12.0, -4.0, [16.0, 9.0])]);
        assert!(
            world.buildings > 1,
            "the synthetic fixture would carry several records"
        );
        world.apply(&set_interest(0.0, 0.0, 64.0));

        let (buildings, truncated) = interest_building_view(&world);
        assert!(!truncated);
        assert_eq!(
            buildings,
            vec![BuildingView {
                id: 7,
                center: [12.0, -4.0],
                radius_m: 8.0,
                placement_revision: 0,
                name: "Interest House 7".to_string(),
                recipe_id: None,
            }]
        );
        assert_eq!(world.interest_buildings(), buildings);
    }

    #[test]
    fn interest_buildings_report_authoritative_name_and_workshop_recipe() {
        let mut workshop = interest_placement(1, 0.0, 0.0, [8.0, 8.0]);
        workshop.job_slots = 1;
        let farm = interest_placement(2, 32.0, 0.0, [8.0, 8.0]);
        let mut world = world_with_placements(vec![workshop, farm]);
        let mut industry = IndustryStore::new(SEED);
        industry
            .add_workshop_site(1, "clothing")
            .expect("workshop site");
        industry
            .add_site(2, core_city::industry::IndustryKind::Farm)
            .expect("farm site");
        world.industry = Some(industry.clone());
        world.apply(&set_interest(0.0, 0.0, 64.0));
        let checksum = world.checksum();

        let (buildings, truncated) = interest_building_view(&world);
        assert!(!truncated);
        assert_eq!(buildings.len(), 2);
        assert_eq!(buildings[0].id, 1);
        assert_eq!(buildings[0].name, "Interest House 1");
        assert_eq!(buildings[0].recipe_id.as_deref(), Some("clothing"));
        assert_eq!(buildings[1].id, 2);
        assert_eq!(buildings[1].name, "Interest House 2");
        assert_eq!(buildings[1].recipe_id, None);
        assert_eq!(world.checksum(), checksum, "interest view is view-only");

        // A recipe switch is reflected by the next authoritative view and a
        // different-seed store cannot leak a recipe into this world.
        world.set_role(ClientRole::Mayor);
        match world.apply(&ClientCommand::SetWorkshopRecipe {
            placement_id: 1,
            recipe_id: "planks".to_string(),
        }) {
            ServerMessage::SetWorkshopRecipeResult { .. } => {}
            other => panic!("expected set_workshop_recipe_result, got {other:?}"),
        }
        let (rebuilt, _) = interest_building_view(&world);
        assert_eq!(rebuilt[0].recipe_id.as_deref(), Some("planks"));
        let mut mismatched = industry.clone();
        mismatched.seed = SEED + 1;
        world.industry = Some(mismatched);
        let (other_seed, _) = interest_building_view(&world);
        assert_eq!(other_seed[0].recipe_id, None);
        assert_eq!(other_seed[0].name, "Interest House 1");
    }

    #[test]
    fn interest_buildings_filter_placements_by_the_inclusive_circle() {
        let mut world = world_with_placements(vec![
            interest_placement(2, 10.0, 0.0, [4.0, 4.0]),
            interest_placement(1, 100.0, 0.0, [20.0, 10.0]),
        ]);

        // A zero radius includes the placement whose centre is the viewport
        // centre and excludes the other one.
        world.apply(&set_interest(10.0, 0.0, 0.0));
        let (buildings, truncated) = interest_building_view(&world);
        assert!(!truncated);
        assert_eq!(
            buildings,
            vec![BuildingView {
                id: 2,
                center: [10.0, 0.0],
                radius_m: 2.0,
                placement_revision: 0,
                name: "Interest House 2".to_string(),
                recipe_id: None,
            }]
        );

        // An exact boundary match is inclusive; both placements are in range
        // and the shuffled store is reported in ascending id order.
        world.apply(&set_interest(50.0, 0.0, 50.0));
        let (buildings, truncated) = interest_building_view(&world);
        assert!(!truncated);
        assert_eq!(
            buildings,
            vec![
                BuildingView {
                    id: 1,
                    center: [100.0, 0.0],
                    radius_m: 10.0,
                    placement_revision: 0,
                    name: "Interest House 1".to_string(),
                    recipe_id: None,
                },
                BuildingView {
                    id: 2,
                    center: [10.0, 0.0],
                    radius_m: 2.0,
                    placement_revision: 0,
                    name: "Interest House 2".to_string(),
                    recipe_id: None,
                },
            ]
        );
    }

    #[test]
    fn interest_buildings_cap_placement_records_and_report_truncation() {
        let placements: Vec<Placement> = (1..=MAX_INTEREST_BUILDINGS as u64 + 1)
            .rev()
            .map(|id| interest_placement(id, id as f32, 0.0, [2.0, 2.0]))
            .collect();
        let mut world = world_with_placements(placements);
        world.apply(&set_interest(0.0, 0.0, DEFAULT_INTEREST_RADIUS_M));

        let (buildings, truncated) = interest_building_view(&world);
        assert_eq!(buildings.len(), MAX_INTEREST_BUILDINGS);
        assert!(truncated, "65 matches must mark the view truncated");
        assert_eq!(
            buildings
                .iter()
                .map(|building| building.id)
                .collect::<Vec<_>>(),
            (1..=MAX_INTEREST_BUILDINGS as u64).collect::<Vec<_>>(),
            "the cap keeps the lowest ids in ascending order"
        );

        let mut exact = world_with_placements(
            (1..=MAX_INTEREST_BUILDINGS as u64)
                .rev()
                .map(|id| interest_placement(id, id as f32, 0.0, [2.0, 2.0]))
                .collect(),
        );
        exact.apply(&set_interest(0.0, 0.0, DEFAULT_INTEREST_RADIUS_M));
        let (buildings, truncated) = interest_building_view(&exact);
        assert_eq!(buildings.len(), MAX_INTEREST_BUILDINGS);
        assert!(!truncated, "exactly the cap is not truncated");
    }

    #[test]
    fn set_interest_after_a_placement_returns_it_without_moving_the_checksum() {
        let mut world = world_with_placements(vec![interest_placement(3, 8.0, 0.0, [6.0, 6.0])]);
        let checksum = world.checksum();
        assert_eq!(
            interest_building_view(&world).0,
            vec![BuildingView {
                id: 3,
                center: [8.0, 0.0],
                radius_m: 3.0,
                placement_revision: 0,
                name: "Interest House 3".to_string(),
                recipe_id: None,
            }],
            "the default viewport already reports the placement"
        );

        let messages = world.apply_all(&set_interest(4.0, 0.0, 16.0));
        match messages.as_slice() {
            [ServerMessage::Snapshot {
                checksum: observed, ..
            }, ServerMessage::InterestView { buildings, .. }] => {
                assert_eq!(observed, &checksum);
                assert_eq!(
                    buildings,
                    &vec![BuildingView {
                        id: 3,
                        center: [8.0, 0.0],
                        radius_m: 3.0,
                        placement_revision: 0,
                        name: "Interest House 3".to_string(),
                        recipe_id: None,
                    }]
                );
            }
            other => panic!("expected snapshot + interest view, got {other:?}"),
        }
        assert_eq!(world.checksum(), checksum, "set_interest is view-only");
    }

    #[test]
    fn empty_placement_store_falls_back_to_the_synthetic_fixture() {
        let mut no_store = world_with_hello();
        no_store.apply(&set_interest(0.0, 0.0, 200.0));

        let mut empty = world_with_hello();
        empty.placements = Some(PlacementStore::new(SEED));
        empty.apply(&set_interest(0.0, 0.0, 200.0));

        let (buildings, truncated) = interest_building_view(&empty);
        assert!(
            !buildings.is_empty(),
            "the synthetic fallback still reports"
        );
        assert!(!truncated);
        assert_eq!(
            (buildings, truncated),
            interest_building_view(&no_store),
            "an empty store must behave exactly like no store"
        );
        assert_eq!(empty.interest_view(), no_store.interest_view());
    }

    #[test]
    fn placement_building_radius_is_finite_and_positive() {
        let mut placement = interest_placement(1, 0.0, 0.0, [16.0, 9.0]);
        assert_eq!(placement_building(&placement, 0, None).radius_m, 8.0);

        for footprint in [
            [0.0, 0.0],
            [-4.0, -4.0],
            [f32::NAN, f32::NAN],
            [f32::INFINITY, 4.0],
        ] {
            placement.footprint_m = footprint;
            let radius = placement_building(&placement, 0, None).radius_m;
            assert!(
                radius.is_finite() && radius > 0.0,
                "footprint {footprint:?} produced an invalid radius {radius}"
            );
        }
    }

    #[test]
    fn malformed_interest_is_rejected_without_changing_building_records() {
        let mut world = world_with_buildings(80);
        world.apply(&set_interest(32.0, 100.0, 512.0));
        let before = world.interest_view();

        for (command, code) in [
            (
                set_interest(f64::NAN, 0.0, 16.0),
                protocol_codes::INTEREST_INVALID_CENTER,
            ),
            (
                set_interest(0.0, 0.0, -1.0),
                protocol_codes::INTEREST_RADIUS_OUT_OF_RANGE,
            ),
            (
                set_interest(0.0, 0.0, MAX_INTEREST_RADIUS_M + 0.1),
                protocol_codes::INTEREST_RADIUS_OUT_OF_RANGE,
            ),
        ] {
            match world.apply_all(&command).as_slice() {
                [ServerMessage::Reject { code: actual, .. }] => {
                    assert_eq!(actual.as_str(), code);
                }
                other => panic!("expected one rejection, got {other:?}"),
            }
            assert_eq!(
                world.interest_view(),
                before,
                "a rejected request must not move the building view"
            );
        }

        let mut unopened = ServerWorld::with_population_and_role(SEED, 2_000, ClientRole::Mayor);
        assert_eq!(unopened.buildings, 80);
        expect_reject(
            &unopened.apply(&set_interest(0.0, 0.0, 16.0)),
            codes::NOT_HELLO,
        );
        assert_eq!(
            unopened.interest_radius_m(),
            DEFAULT_INTEREST_RADIUS_M as f32,
            "the rejected command must not store the viewport"
        );
    }

    #[test]
    fn set_interest_returns_snapshot_then_view_without_mutating_simulation() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let tick = world.tick;
        let checksum = world.checksum();
        let balance = world.economy.balance;
        let roads = world.roads.roads.len();
        let commands = world.commands;

        let messages = world.apply_all(&set_interest(4.0, 0.0, 16.0));
        match messages.as_slice() {
            [ServerMessage::Snapshot {
                tick: observed_tick,
                checksum: observed_checksum,
                interest_center,
                interest_radius_m,
                visible_roads,
                ..
            }, ServerMessage::InterestView {
                tick: view_tick,
                center,
                radius_m,
                roads: view_roads,
                truncated,
                buildings,
                buildings_truncated,
            }] => {
                assert_eq!(*observed_tick, tick);
                assert_eq!(observed_checksum, &checksum);
                assert_eq!(*interest_center, [4.0, 0.0]);
                assert_eq!(*interest_radius_m, 16.0);
                assert_eq!(*visible_roads, 1);
                assert_eq!(*view_tick, tick);
                assert_eq!(*center, [4.0, 0.0]);
                assert_eq!(*radius_m, 16.0);
                assert_eq!(view_roads.len(), 1);
                assert!(!truncated);
                assert_eq!(buildings.len(), 1, "only the origin building is in range");
                assert_eq!(buildings[0], synthetic_building(1));
                assert!(!buildings_truncated);
            }
            other => panic!("expected snapshot + interest view, got {other:?}"),
        }

        assert_eq!(world.tick, tick, "set_interest is view-only");
        assert_eq!(world.checksum(), checksum);
        assert_eq!(world.economy.balance, balance);
        assert_eq!(world.roads.roads.len(), roads);
        assert_eq!(world.commands, commands + 1);
        assert_eq!(
            world.audit_state().last().expect("audit").tag,
            "set_interest"
        );
        assert!(world.audit_state().last().expect("audit").accepted());
    }

    #[test]
    fn viewer_set_interest_batch_is_allowed() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        world.apply(&hello());
        let messages = world.apply_all(&set_interest(6.0, -2.0, 32.0));

        match messages.as_slice() {
            [ServerMessage::Snapshot { .. }, ServerMessage::InterestView { .. }] => {}
            other => panic!("expected snapshot + interest view, got {other:?}"),
        }
        let audit = world.audit_state();
        let last = audit.last().expect("audit entry");
        assert_eq!(last.tag, "set_interest");
        assert_eq!(last.role, ClientRole::Viewer);
        assert!(last.accepted());
    }

    #[test]
    fn rejected_interest_returns_one_rejection_and_no_view() {
        let mut world = world_with_hello();
        let before = world.checksum();
        let messages = world.apply_all(&set_interest(0.0, 0.0, -1.0));

        match messages.as_slice() {
            [ServerMessage::Reject { code, .. }] => {
                assert_eq!(code, protocol_codes::INTEREST_RADIUS_OUT_OF_RANGE);
            }
            other => panic!("expected one rejection, got {other:?}"),
        }
        assert_eq!(world.interest_radius_m(), DEFAULT_INTEREST_RADIUS_M as f32);
        assert_eq!(world.checksum(), before);
        assert_eq!(world.tick, 0);
    }

    #[test]
    fn rate_limited_interest_returns_one_rejection_and_no_view() {
        let mut world = world_with_hello();
        world.rate.milli_credits = 0;
        let messages = world.apply_all(&set_interest(0.0, 0.0, 16.0));

        match messages.as_slice() {
            [ServerMessage::Reject { code, .. }] => {
                assert_eq!(code, codes::RATE_LIMITED);
            }
            other => panic!("expected one rejection, got {other:?}"),
        }
        assert_eq!(world.interest_radius_m(), DEFAULT_INTEREST_RADIUS_M as f32);
    }

    #[test]
    fn set_interest_consumes_a_rate_credit() {
        let mut world = world_with_hello();
        world.rate.milli_credits = 0;
        expect_reject(
            &world.apply(&set_interest(0.0, 0.0, 16.0)),
            codes::RATE_LIMITED,
        );
        assert_eq!(world.interest_radius_m(), DEFAULT_INTEREST_RADIUS_M as f32);
    }

    #[test]
    fn interest_loopback_is_deterministic() {
        let first = run_interest_loopback().expect("interest loopback");
        assert_eq!(first.commands, INTEREST_COMMANDS);
        assert_eq!(first.frames, INTEREST_FRAMES);
        assert_eq!(first.center, [0.0, 0.0]);
        assert_eq!(first.radius_m, 16.0);
        assert_eq!(first.visible_roads, 1);
        assert_eq!(first.view_roads, 1);
        assert!(!first.view_truncated);
        assert_eq!(first.view_buildings, 1);
        assert!(!first.view_buildings_truncated);
        assert_eq!(first.tick, 2);
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));

        let second = run_interest_loopback().expect("second interest loopback");
        assert_eq!(first, second);
    }

    #[test]
    fn interest_loopback_snapshot_keeps_the_default_checksum_pin() {
        let report = run_interest_loopback().expect("interest loopback");
        let mut replay = ServerWorld::new(SEED);
        replay.apply(&hello());
        replay.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        replay.apply(&ClientCommand::PlaceRoad {
            start: [100, 100],
            end: [108, 100],
        });
        replay.apply(&set_interest(0.0, 0.0, 16.0));
        assert_eq!(report.checksum, replay.checksum());
        assert_eq!(report.tick, replay.tick);
    }

    #[test]
    fn commands_before_hello_are_rejected_with_not_hello() {
        let mut world = ServerWorld::new(SEED);
        let checksum = world.checksum();

        for command in [
            ClientCommand::Ping { nonce: 1 },
            ClientCommand::SetTax {
                resident_rate: 10,
                business_rate: 10,
            },
            ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [8, 0],
            },
            ClientCommand::TimeControl {
                action: TimeAction::Pause,
            },
        ] {
            expect_reject(&world.apply(&command), codes::NOT_HELLO);
        }

        assert_eq!(world.tick, 0);
        assert!(world.roads.roads.is_empty());
        assert_eq!(world.checksum(), checksum);
    }

    #[test]
    fn hello_is_required_once_and_returns_the_seed_session() {
        let mut world = ServerWorld::new(SEED);
        match world.apply(&hello()) {
            ServerMessage::Welcome {
                session_id,
                tick,
                protocol_version,
                resumed,
                ..
            } => {
                assert_eq!(session_id, session_id_for_seed(SEED));
                assert_eq!(tick, 0);
                assert_eq!(protocol_version, PROTOCOL_VERSION);
                assert!(!resumed);
            }
            other => panic!("expected welcome, got {other:?}"),
        }
        assert!(world.hello_accepted());
        expect_reject(&world.apply(&hello()), protocol_codes::HELLO_DUPLICATE);
        assert_eq!(world.tick, 0);
    }

    #[test]
    fn invalid_hello_is_rejected_and_does_not_unlock_commands() {
        let mut world = ServerWorld::new(SEED);
        let bad = ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION + 1,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: "mayor".to_string(),
        };
        expect_reject(
            &world.apply(&bad),
            protocol_codes::PROTOCOL_VERSION_MISMATCH,
        );
        assert!(!world.hello_accepted());
        expect_reject(
            &world.apply(&ClientCommand::Ping { nonce: 1 }),
            codes::NOT_HELLO,
        );
    }

    #[test]
    fn tax_bounds_are_enforced_without_mutation() {
        let mut world = world_with_hello();
        let before = world.checksum();

        expect_reject(
            &world.apply(&ClientCommand::SetTax {
                resident_rate: 101,
                business_rate: 10,
            }),
            protocol_codes::TAX_RATE_OUT_OF_RANGE,
        );
        expect_reject(
            &world.apply(&ClientCommand::SetTax {
                resident_rate: 10,
                business_rate: 101,
            }),
            protocol_codes::TAX_RATE_OUT_OF_RANGE,
        );
        assert_eq!(world.tick, 0);
        assert_eq!(world.checksum(), before);

        let mut zero = world_with_hello();
        let (tick, _, _, _) = expect_snapshot(&zero.apply(&ClientCommand::SetTax {
            resident_rate: 0,
            business_rate: 0,
        }));
        assert_eq!(tick, 1);
        assert_eq!(zero.economy.tax_per_resident_per_day, 0.0);
        assert_eq!(zero.economy.business_tax_per_job_per_day, 0.0);

        let (tick, _, _, _) = expect_snapshot(&world.apply(&ClientCommand::SetTax {
            resident_rate: 100,
            business_rate: 100,
        }));
        assert_eq!(tick, 1);
        assert_eq!(world.economy.tax_per_resident_per_day, 100.0);
        assert_eq!(world.economy.business_tax_per_job_per_day, 100.0);
    }

    #[test]
    fn set_tax_updates_the_economy_and_snapshot_checksum() {
        let mut world = world_with_hello();
        let before = world.checksum();
        let (tick, population, balance, checksum) =
            expect_snapshot(&world.apply(&ClientCommand::SetTax {
                resident_rate: 12,
                business_rate: 8,
            }));
        assert_eq!(tick, 1);
        assert_eq!(population, world.population);
        assert_eq!(balance, STARTING_BALANCE as i64);
        assert_ne!(checksum, before);
        assert_eq!(checksum, world.session_checksum);
        assert_eq!(
            world.snapshot(),
            ServerMessage::Snapshot {
                tick: 1,
                population,
                balance,
                checksum,
                interest_center: [0.0, 0.0],
                interest_radius_m: DEFAULT_INTEREST_RADIUS_M as f32,
                visible_roads: 0,
                chat_seq: 0,
                paused: false,
            }
        );
    }

    #[test]
    fn invalid_roads_are_rejected_with_stable_codes() {
        let mut world = world_with_hello();
        let before = world.checksum();

        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [0, 0],
            }),
            protocol_codes::ROAD_EMPTY,
        );
        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [4, 4],
            }),
            codes::ROAD_NOT_AXIS_ALIGNED,
        );
        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [513, 0],
            }),
            protocol_codes::ROAD_TOO_LONG,
        );
        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [1_000_001, 0],
                end: [1_000_010, 0],
            }),
            protocol_codes::ROAD_OUT_OF_BOUNDS,
        );
        assert_eq!(world.tick, 0);
        assert!(world.roads.roads.is_empty());
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn set_road_width_updates_width_checksums_interest_and_save() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let id = world.roads.roads[0].id;
        world
            .roads
            .set_tier(id, core_city::road::RoadTier::Paved)
            .expect("paved");
        world.roads.set_one_way(id, true).expect("one way");
        let before_segment = world.roads.roads[0].clone();
        let before_tick = world.tick;
        let before_checksum = world.checksum();
        let before_road_checksum = format!("{:016x}", world.roads.checksum());
        let balance_before = world.economy.balance;
        let next_id_before = world.roads.next_id;

        let message = world.apply(&ClientCommand::SetRoadWidth {
            road_id: id,
            width_m: 12,
        });
        match message {
            ServerMessage::SetRoadWidthResult {
                tick,
                road_id,
                width_m,
                changed,
                road_checksum,
                world_checksum,
                road,
            } => {
                assert_eq!(tick, before_tick + 1);
                assert_eq!(road_id, id);
                assert_eq!(width_m, 12);
                assert!(changed);
                assert_eq!(road_checksum, format!("{:016x}", world.roads.checksum()));
                assert_eq!(world_checksum, world.checksum());
                assert_eq!(
                    road,
                    RoadView {
                        id,
                        start: before_segment.start,
                        end: before_segment.end,
                        width_m: 12,
                        one_way: true,
                    }
                );
            }
            other => panic!("expected set_road_width_result, got {other:?}"),
        }
        let stored = world.roads.roads[0].clone();
        assert_eq!(stored.id, before_segment.id);
        assert_eq!(stored.start, before_segment.start);
        assert_eq!(stored.end, before_segment.end);
        assert_eq!(stored.width_m, 12);
        assert_eq!(stored.one_way, before_segment.one_way);
        assert_eq!(stored.tier, before_segment.tier);
        assert_eq!(stored.tier, core_city::road::RoadTier::Paved);
        assert!(stored.one_way);
        assert_eq!(world.roads.next_id, next_id_before);
        assert_eq!(world.economy.balance, balance_before);
        assert_ne!(world.checksum(), before_checksum);
        assert_ne!(
            format!("{:016x}", world.roads.checksum()),
            before_road_checksum
        );
        let last_audit = world.audit_state().last().cloned().expect("audit");
        assert_eq!(last_audit.tag, "set_road_width");
        assert_eq!(last_audit.code, AUDIT_ACCEPTED);

        // The interest view reports the updated width from the road store.
        match world.interest_view() {
            ServerMessage::InterestView { roads, .. } => {
                assert_eq!(roads.len(), 1);
                assert_eq!(roads[0].id, id);
                assert_eq!(roads[0].width_m, 12);
                assert!(roads[0].one_way);
            }
            other => panic!("expected interest_view, got {other:?}"),
        }

        // Save/reload keeps the new width, tier, direction, and checksum.
        let json = world.to_save_json_pretty().expect("save json");
        assert!(json.contains("\"width_m\": 12"), "{json}");
        let loaded = ServerWorld::from_save_json(&json).expect("load json");
        assert_eq!(loaded.checksum(), world.checksum());
        assert_eq!(loaded.roads, world.roads);
        let reloaded = &loaded.roads.roads[0];
        assert_eq!(reloaded.width_m, 12);
        assert_eq!(reloaded.tier, core_city::road::RoadTier::Paved);
        assert!(reloaded.one_way);
    }

    #[test]
    fn set_road_width_is_idempotent_and_preserves_default_save_bytes() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let id = world.roads.roads[0].id;
        let json_before = world.to_save_json_pretty().expect("save json");
        let tick_before = world.tick;
        let checksum_before = world.checksum();
        let road_checksum_before = format!("{:016x}", world.roads.checksum());

        for _ in 0..2 {
            match world.apply(&ClientCommand::SetRoadWidth {
                road_id: id,
                width_m: WORLD_ROAD_WIDTH_M,
            }) {
                ServerMessage::SetRoadWidthResult {
                    tick,
                    road_id,
                    width_m,
                    changed,
                    road_checksum,
                    world_checksum,
                    road,
                } => {
                    assert_eq!(tick, tick_before, "a no-op must not advance the tick");
                    assert_eq!(road_id, id);
                    assert_eq!(width_m, WORLD_ROAD_WIDTH_M);
                    assert!(!changed);
                    assert_eq!(road_checksum, road_checksum_before);
                    assert_eq!(world_checksum, checksum_before);
                    assert_eq!(road.width_m, WORLD_ROAD_WIDTH_M);
                }
                other => panic!("expected idempotent set_road_width_result, got {other:?}"),
            }
            assert_eq!(world.tick, tick_before);
            assert_eq!(world.checksum(), checksum_before);
            assert_eq!(world.to_save_json_pretty().expect("save json"), json_before);
        }
    }

    #[test]
    fn set_road_width_rejects_invalid_payload_unknown_id_and_viewer_without_mutation() {
        assert_eq!(
            ClientRole::required_role("set_road_width"),
            ClientRole::Mayor
        );
        assert_eq!(
            ClientRole::required_role_for(&ClientCommand::SetRoadWidth {
                road_id: 1,
                width_m: 8,
            }),
            ClientRole::Mayor
        );

        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let id = world.roads.roads[0].id;
        let state = |world: &ServerWorld| {
            (
                world.tick,
                world.checksum(),
                world.roads.clone(),
                world.economy.balance,
            )
        };
        let before = state(&world);
        let cases = [
            (
                ClientCommand::SetRoadWidth {
                    road_id: 0,
                    width_m: 12,
                },
                protocol_codes::ROAD_INVALID_ID,
            ),
            (
                ClientCommand::SetRoadWidth {
                    road_id: id,
                    width_m: 0,
                },
                protocol_codes::ROAD_INVALID_WIDTH,
            ),
            (
                ClientCommand::SetRoadWidth {
                    road_id: id,
                    width_m: 1,
                },
                protocol_codes::ROAD_INVALID_WIDTH,
            ),
            (
                ClientCommand::SetRoadWidth {
                    road_id: id,
                    width_m: 25,
                },
                protocol_codes::ROAD_INVALID_WIDTH,
            ),
            (
                ClientCommand::SetRoadWidth {
                    road_id: id,
                    width_m: u8::MAX,
                },
                protocol_codes::ROAD_INVALID_WIDTH,
            ),
            (
                ClientCommand::SetRoadWidth {
                    road_id: 9_999,
                    width_m: 12,
                },
                protocol_codes::ROAD_UNKNOWN_ID,
            ),
        ];
        for (command, expected) in cases {
            expect_reject(&world.apply(&command), expected);
            assert_eq!(
                state(&world),
                before,
                "rejection must not mutate {command:?}"
            );
        }

        world.set_role(ClientRole::Viewer);
        expect_reject(
            &world.apply(&ClientCommand::SetRoadWidth {
                road_id: id,
                width_m: 12,
            }),
            codes::FORBIDDEN,
        );
        assert_eq!(state(&world), before);

        // Mayor and Admin both inherit the permission.
        for role in [ClientRole::Mayor, ClientRole::Admin] {
            world.set_role(role);
            assert!(matches!(
                world.apply(&ClientCommand::SetRoadWidth {
                    road_id: id,
                    width_m: 12,
                }),
                ServerMessage::SetRoadWidthResult { changed: true, .. }
            ));
            assert!(matches!(
                world.apply(&ClientCommand::SetRoadWidth {
                    road_id: id,
                    width_m: WORLD_ROAD_WIDTH_M,
                }),
                ServerMessage::SetRoadWidthResult { changed: true, .. }
            ));
        }
    }

    #[test]
    fn set_road_width_edits_while_paused_and_honors_content_read_only() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let id = world.roads.roads[0].id;
        let (tick, _, _, _) = expect_snapshot(&world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Pause,
        }));
        assert!(world.paused);
        assert_eq!(world.tick, tick);
        let paused_tick = world.tick;
        let paused_checksum = world.checksum();

        match world.apply(&ClientCommand::SetRoadWidth {
            road_id: id,
            width_m: 14,
        }) {
            ServerMessage::SetRoadWidthResult {
                tick,
                changed,
                width_m,
                world_checksum,
                road,
                ..
            } => {
                assert!(changed);
                assert_eq!(width_m, 14);
                assert_eq!(road.width_m, 14);
                assert_eq!(tick, paused_tick + 1);
                assert_eq!(world_checksum, world.checksum());
                assert_ne!(world_checksum, paused_checksum);
            }
            other => panic!("expected paused set_road_width_result, got {other:?}"),
        }
        assert!(world.paused, "editing must not resume the paused world");

        world.set_content_read_only(true);
        let before = (world.tick, world.checksum(), world.roads.clone());
        expect_reject(
            &world.apply(&ClientCommand::SetRoadWidth {
                road_id: id,
                width_m: 16,
            }),
            protocol_codes::CONTENT_READ_ONLY,
        );
        assert_eq!((world.tick, world.checksum(), world.roads.clone()), before);
    }

    fn set_workshop_recipe(placement_id: u64, recipe_id: &str) -> ClientCommand {
        ClientCommand::SetWorkshopRecipe {
            placement_id,
            recipe_id: recipe_id.to_string(),
        }
    }

    /// Seed a world with three placements and an industry store: the first
    /// placement is a planks workshop, the second a farm (non-workshop), and
    /// the third has no industry site.
    fn workshop_recipe_world(dir: &PlacementTempDir) -> (ServerWorld, u64, u64, u64) {
        let hash = write_test_package(dir, "townsmith:recipe_world", 1_000.0, None);
        let mut world = placement_world(dir);
        let mut ids = Vec::new();
        for x in [0.0, 32.0, 64.0] {
            match world.apply(&place(&hash, x, 0.0, 0)) {
                ServerMessage::PlaceBlueprintResult { placement_id, .. } => ids.push(placement_id),
                other => panic!("expected placement, got {other:?}"),
            }
        }
        let mut industry = core_city::industry::IndustryStore::new(SEED);
        industry
            .add_workshop_site(ids[0], "planks")
            .expect("workshop site");
        industry
            .add_site(ids[1], core_city::industry::IndustryKind::Farm)
            .expect("farm site");
        world.industry = Some(industry);
        world.refresh_checksum();
        (world, ids[0], ids[1], ids[2])
    }

    fn recipe_state(
        world: &ServerWorld,
    ) -> (u64, String, Option<core_city::industry::IndustryStore>) {
        (world.tick, world.checksum(), world.industry.clone())
    }

    #[test]
    fn set_workshop_recipe_switches_recipe_checksums_and_save() {
        assert_eq!(
            ClientRole::required_role("set_workshop_recipe"),
            ClientRole::Mayor
        );
        assert_eq!(
            ClientRole::required_role_for(&set_workshop_recipe(1, "clothing")),
            ClientRole::Mayor
        );

        let dir = PlacementTempDir::new("recipe-switch");
        let (mut world, workshop_id, _, _) = workshop_recipe_world(&dir);
        let tick_before = world.tick;
        let checksum_before = world.checksum();
        let industry_before = world.industry.as_ref().expect("industry").checksum();
        let placement_before = world.placements.as_ref().expect("placements").checksum();
        let construction_before = world.construction.clone();
        let balance_before = world.economy.balance;

        let message = world.apply(&set_workshop_recipe(workshop_id, "clothing"));
        match message {
            ServerMessage::SetWorkshopRecipeResult {
                tick,
                placement_id,
                recipe_id,
                recipe_name,
                site_count,
                workshop_sites,
                industry_checksum,
                world_checksum,
            } => {
                assert_eq!(tick, tick_before + 1);
                assert_eq!(placement_id, workshop_id);
                assert_eq!(recipe_id, "clothing");
                assert_eq!(recipe_name, "Clothing");
                assert_eq!(site_count, 2);
                assert_eq!(workshop_sites, 1);
                assert_eq!(
                    industry_checksum,
                    format!(
                        "{:016x}",
                        world.industry.as_ref().expect("industry").checksum()
                    )
                );
                assert_ne!(
                    industry_checksum,
                    format!("{industry_before:016x}"),
                    "recipe change moves the industry checksum"
                );
                assert_eq!(world_checksum, world.checksum());
                assert_ne!(world_checksum, checksum_before);
            }
            other => panic!("expected set_workshop_recipe_result, got {other:?}"),
        }
        let site = world
            .industry
            .as_ref()
            .expect("industry")
            .site(workshop_id)
            .expect("workshop site");
        assert_eq!(site.recipe(), Some(core_city::Recipe::CLOTHING));
        assert_eq!(
            world.placements.as_ref().expect("placements").checksum(),
            placement_before
        );
        assert_eq!(world.construction, construction_before);
        assert_eq!(world.economy.balance, balance_before);
        let last_audit = world.audit_state().last().cloned().expect("audit");
        assert_eq!(last_audit.tag, "set_workshop_recipe");
        assert_eq!(last_audit.code, AUDIT_ACCEPTED);

        let json = world.to_save_json_pretty().expect("save json");
        assert!(json.contains("\"industry\""), "{json}");
        assert!(json.contains("\"clothing\""), "{json}");
        let loaded = ServerWorld::from_save_json(&json).expect("load json");
        assert_eq!(loaded.checksum(), world.checksum());
        assert_eq!(loaded.industry, world.industry);
        assert_eq!(
            loaded
                .industry
                .as_ref()
                .and_then(|store| store.site(workshop_id))
                .and_then(|site| site.recipe()),
            Some(core_city::Recipe::CLOTHING)
        );

        // A world without an industry store still saves without the field.
        let baseline = ServerWorld::new(SEED);
        let baseline_json = baseline.to_save_json_pretty().expect("baseline json");
        assert!(!baseline_json.contains("\"industry\""));
        assert!(baseline.industry.is_none());
    }

    #[test]
    fn set_workshop_recipe_refuses_invalid_unknown_site_and_same_without_mutation() {
        let dir = PlacementTempDir::new("recipe-refuse");
        let (mut world, workshop_id, farm_id, no_site_id) = workshop_recipe_world(&dir);
        let before = recipe_state(&world);

        let cases = [
            (
                set_workshop_recipe(workshop_id, "planks"),
                protocol_codes::RECIPE_SAME,
            ),
            (
                set_workshop_recipe(workshop_id, "nope"),
                protocol_codes::RECIPE_UNKNOWN,
            ),
            (
                set_workshop_recipe(farm_id, "clothing"),
                protocol_codes::RECIPE_NOT_WORKSHOP,
            ),
            (
                set_workshop_recipe(no_site_id, "clothing"),
                protocol_codes::RECIPE_UNKNOWN_SITE,
            ),
            (
                set_workshop_recipe(0, "clothing"),
                protocol_codes::RECIPE_INVALID_PLACEMENT,
            ),
            (
                set_workshop_recipe(workshop_id, "   "),
                protocol_codes::RECIPE_INVALID_ID,
            ),
            (
                set_workshop_recipe(9_999, "clothing"),
                protocol_codes::RECIPE_UNKNOWN_PLACEMENT,
            ),
        ];
        for (command, expected) in cases {
            expect_reject(&world.apply(&command), expected);
            assert_eq!(
                recipe_state(&world),
                before,
                "rejection for {command:?} must not mutate"
            );
        }
        // Repeating the same-recipe refusal is idempotent: same code, same
        // tick and checksums, and no partial mutation.
        for _ in 0..2 {
            expect_reject(
                &world.apply(&set_workshop_recipe(workshop_id, "planks")),
                protocol_codes::RECIPE_SAME,
            );
            assert_eq!(recipe_state(&world), before);
        }

        let mut no_placements = ServerWorld::with_role(SEED, ClientRole::Mayor);
        assert!(matches!(
            no_placements.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        expect_reject(
            &no_placements.apply(&set_workshop_recipe(1, "clothing")),
            protocol_codes::RECIPE_NO_WORLD,
        );

        let mut no_industry = placement_world(&dir);
        let hash = write_test_package(&dir, "townsmith:recipe_no_industry", 1_000.0, None);
        let placed = no_industry.apply(&place(&hash, 128.0, 0.0, 0));
        let id = match placed {
            ServerMessage::PlaceBlueprintResult { placement_id, .. } => placement_id,
            other => panic!("expected placement, got {other:?}"),
        };
        let state = recipe_state(&no_industry);
        expect_reject(
            &no_industry.apply(&set_workshop_recipe(id, "clothing")),
            protocol_codes::RECIPE_INDUSTRY_CLOSED,
        );
        assert_eq!(recipe_state(&no_industry), state);
    }

    #[test]
    fn set_workshop_recipe_requires_mayor_allows_pause_and_honors_content_read_only() {
        let dir = PlacementTempDir::new("recipe-auth");
        let (mut world, workshop_id, _, _) = workshop_recipe_world(&dir);

        world.set_role(ClientRole::Viewer);
        let before = recipe_state(&world);
        expect_reject(
            &world.apply(&set_workshop_recipe(workshop_id, "clothing")),
            codes::FORBIDDEN,
        );
        assert_eq!(recipe_state(&world), before);
        world.set_role(ClientRole::Mayor);

        // Editing continues while paused (D-021).
        world.set_role(ClientRole::Admin);
        let paused = world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Pause,
        });
        assert!(matches!(
            paused,
            ServerMessage::Snapshot { paused: true, .. }
        ));
        world.set_role(ClientRole::Mayor);
        let paused_tick = world.tick;
        let paused_checksum = world.checksum();
        match world.apply(&set_workshop_recipe(workshop_id, "clothing")) {
            ServerMessage::SetWorkshopRecipeResult {
                tick,
                placement_id,
                recipe_id,
                world_checksum,
                ..
            } => {
                assert_eq!(tick, paused_tick + 1);
                assert_eq!(placement_id, workshop_id);
                assert_eq!(recipe_id, "clothing");
                assert_eq!(world_checksum, world.checksum());
                assert_ne!(world_checksum, paused_checksum);
            }
            other => panic!("expected paused set_workshop_recipe_result, got {other:?}"),
        }
        assert!(world.paused, "editing must not resume the paused world");

        world.set_content_read_only(true);
        let before = recipe_state(&world);
        expect_reject(
            &world.apply(&set_workshop_recipe(workshop_id, "planks")),
            protocol_codes::CONTENT_READ_ONLY,
        );
        assert_eq!(recipe_state(&world), before);
    }

    #[test]
    fn set_workshop_recipe_is_rate_limited_and_audited() {
        let dir = PlacementTempDir::new("recipe-rate");
        let (mut world, workshop_id, _, _) = workshop_recipe_world(&dir);
        assert!(matches!(
            world.apply(&set_workshop_recipe(workshop_id, "clothing")),
            ServerMessage::SetWorkshopRecipeResult { .. }
        ));
        let mut limited = false;
        for _ in 0..(RATE_BURST_CREDITS * 4) {
            match world.apply(&set_workshop_recipe(workshop_id, "clothing")) {
                ServerMessage::Reject { code, .. } if code == protocol_codes::RECIPE_SAME => {}
                ServerMessage::Reject { code, .. } if code == codes::RATE_LIMITED => {
                    limited = true;
                    break;
                }
                other => panic!("unexpected response {other:?}"),
            }
        }
        assert!(
            limited,
            "recipe changes must consume the shared rate budget"
        );
        let audit = world.audit_state();
        assert!(audit
            .iter()
            .any(|entry| entry.tag == "set_workshop_recipe" && entry.code == AUDIT_ACCEPTED));
        assert!(audit
            .iter()
            .any(|entry| entry.tag == "set_workshop_recipe" && entry.code == codes::RATE_LIMITED));
    }

    #[test]
    fn maximum_road_length_is_inclusive() {
        let mut world = world_with_hello();
        let (tick, _, _, _) = expect_snapshot(&world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [MAX_WORLD_ROAD_LENGTH, 0],
        }));
        assert_eq!(tick, 1);
        assert_eq!(world.roads.roads.len(), 1);
        assert_eq!(world.roads.roads[0].width_m, WORLD_ROAD_WIDTH_M);
        assert_eq!(
            world.roads.roads[0].length_m(),
            i64::from(MAX_WORLD_ROAD_LENGTH)
        );
    }

    #[test]
    fn duplicate_roads_are_rejected_in_both_directions() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        let before = world.checksum();

        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [8, 0],
            }),
            codes::ROAD_DUPLICATE,
        );
        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [8, 0],
                end: [0, 0],
            }),
            codes::ROAD_DUPLICATE,
        );
        assert_eq!(world.roads.roads.len(), 1);
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn overlapping_roads_are_rejected_but_junctions_are_allowed() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });

        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [4, 0],
                end: [12, 0],
            }),
            codes::ROAD_OVERLAP,
        );
        expect_reject(
            &world.apply(&ClientCommand::PlaceRoad {
                start: [-4, 0],
                end: [2, 0],
            }),
            codes::ROAD_OVERLAP,
        );

        // A shared endpoint cell is a T-junction, not an overlap.
        assert!(matches!(
            world.apply(&ClientCommand::PlaceRoad {
                start: [8, 0],
                end: [16, 0],
            }),
            ServerMessage::Snapshot { .. }
        ));
        // A perpendicular crossing on the same row is fine.
        assert!(matches!(
            world.apply(&ClientCommand::PlaceRoad {
                start: [4, -4],
                end: [4, 4],
            }),
            ServerMessage::Snapshot { .. }
        ));
        assert_eq!(world.roads.roads.len(), 3);
    }

    #[test]
    fn pause_freezes_the_world_and_step_advances_one_day() {
        let mut world = world_with_hello();
        let idle = world.advance_day(DAY_SECONDS);
        assert_eq!(idle.days_elapsed, 1.0);
        assert_eq!(world.tick, 1);
        let paused_checksum = world.checksum();

        let (tick, _, _, _) = expect_snapshot(&world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Pause,
        }));
        assert_eq!(tick, 1);
        assert!(world.paused);
        assert_eq!(world.checksum(), paused_checksum);

        let frozen = world.advance_day(DAY_SECONDS);
        assert_eq!(frozen.income, 0.0);
        assert_eq!(frozen.days_elapsed, 1.0);
        assert_eq!(world.tick, 1);
        assert_eq!(world.checksum(), paused_checksum);

        let (tick, _, _, _) = expect_snapshot(&world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Step,
        }));
        assert_eq!(tick, 2);
        assert!(world.paused);
        assert_eq!(world.economy.days_elapsed, 2.0);

        let (tick, _, _, _) = expect_snapshot(&world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Resume,
        }));
        assert_eq!(tick, 2);
        assert!(!world.paused);
    }

    #[test]
    fn speed_actions_are_rejected_as_invalid_time_actions() {
        let mut world = world_with_hello();
        let before = world.checksum();
        for action in [
            TimeAction::Speed1x,
            TimeAction::Speed2x,
            TimeAction::Speed4x,
        ] {
            expect_reject(
                &world.apply(&ClientCommand::TimeControl { action }),
                codes::TIME_INVALID_ACTION,
            );
        }
        assert_eq!(world.tick, 0);
        assert!(!world.paused);
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn advance_day_uses_static_population_and_caps_dt_at_one_day() {
        let mut world = ServerWorld::with_population(SEED, 1_000);
        let population = f64::from(world.population);
        let employed = f64::from(world.employed);
        let buildings = f64::from(world.buildings);

        let tick = world.advance_day(DAY_SECONDS * 10.0);
        assert_eq!(world.tick, 1);
        assert!((tick.days_elapsed - 1.0).abs() < 1e-9);
        let income = population * DEFAULT_TAX_PER_RESIDENT_PER_DAY
            + employed * DEFAULT_BUSINESS_TAX_PER_JOB_PER_DAY;
        let expenses = employed * WAGE_PER_WORKER_PER_DAY
            + buildings * core_city::economy::DEFAULT_UPKEEP_PER_BUILDING_PER_DAY;
        assert!((tick.income - income).abs() < 1e-6);
        assert!((tick.expenses - expenses).abs() < 1e-6);
        assert!((tick.balance - (STARTING_BALANCE + income - expenses)).abs() < 1e-6);
        assert!((world.economy.balance - tick.balance).abs() < 1e-6);

        // Non-finite and negative rates clamp to zero time but still count as a
        // deterministic tick.
        let before_days = world.economy.days_elapsed;
        world.advance_day(f64::NAN);
        world.advance_day(-DAY_SECONDS);
        assert_eq!(world.economy.days_elapsed, before_days);
        assert_eq!(world.tick, 3);
    }

    #[test]
    fn snapshots_are_deterministic_across_worlds_and_ignore_rejections() {
        fn transcript() -> (Vec<ServerMessage>, ServerWorld) {
            let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
            let messages = vec![
                world.apply(&hello()),
                world.apply(&ClientCommand::SetTax {
                    resident_rate: 14,
                    business_rate: 6,
                }),
                world.apply(&ClientCommand::PlaceRoad {
                    start: [2, 3],
                    end: [10, 3],
                }),
                world.apply(&ClientCommand::PlaceRoad {
                    start: [10, 3],
                    end: [20, 3],
                }),
                world.apply(&ClientCommand::TimeControl {
                    action: TimeAction::Step,
                }),
                world.apply(&ClientCommand::Disconnect),
            ];
            (messages, world)
        }

        let (first, first_world) = transcript();
        let (second, second_world) = transcript();
        assert_eq!(first, second);
        assert_eq!(first_world.checksum(), second_world.checksum());
        assert_eq!(first_world.tick, 4);
        assert_eq!(first_world.economy.days_elapsed, 1.0);

        let mut rejected = first_world.clone();
        let before = rejected.checksum();
        rejected.apply(&ClientCommand::SetTax {
            resident_rate: 101,
            business_rate: 0,
        });
        assert_eq!(rejected.checksum(), before);
    }

    #[test]
    fn hello_registers_a_stable_player_identity() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
        assert!(world.player_id().is_none());
        assert!(matches!(
            world.apply(&hello_named("alice")),
            ServerMessage::Welcome { .. }
        ));
        let alice = world.player_id().expect("hello assigns an id");
        assert_eq!(world.players.count(), 1);

        world.apply(&ClientCommand::Disconnect);
        world.online.clear();
        world.resume_window = None;
        world.begin_connection();
        assert!(matches!(
            world.apply(&hello_named("Alice")),
            ServerMessage::Welcome { .. }
        ));
        assert_eq!(
            world.player_id(),
            Some(alice),
            "case-insensitive name reuses the id"
        );
        assert_eq!(world.players.count(), 1);

        world.apply(&ClientCommand::Disconnect);
        world.online.clear();
        world.resume_window = None;
        world.begin_connection();
        assert!(matches!(
            world.apply(&hello_named("bob")),
            ServerMessage::Welcome { .. }
        ));
        assert_ne!(world.player_id(), Some(alice));
        assert_eq!(world.players.count(), 2);
    }

    #[test]
    fn settlements_move_the_checksum_but_players_do_not() {
        let mut world = world_with_hello();
        let before = world.checksum();
        let player = world.player_id().expect("hello assigns an id");

        let mut settlements = SettlementStore::new(SEED);
        let request = SettlementRequest {
            name: "Checkum".to_string(),
            owner: "mayor".to_string(),
            center: [0, 0],
            radius_m: 64,
        };
        settlements
            .found_for_player(&request, player)
            .expect("found settlement");
        world.settlements = Some(settlements);

        assert_ne!(world.checksum(), before);
        assert_ne!(
            world.settlements.as_ref().expect("store").checksum(),
            0,
            "settlement state has a stable checksum"
        );
    }

    #[test]
    fn checksum_changes_when_roads_or_the_treasury_change() {
        let base = world_with_hello();
        let mut with_road = base.clone();
        with_road.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        assert_ne!(base.checksum(), with_road.checksum());

        let mut with_tax = base.clone();
        with_tax.economy.set_taxes(20.0, 20.0);
        assert_ne!(base.checksum(), with_tax.checksum());
        assert_ne!(with_road.checksum(), with_tax.checksum());
    }

    #[test]
    fn a_new_session_starts_from_a_clean_world() {
        let mut used = world_with_hello();
        used.apply(&ClientCommand::SetTax {
            resident_rate: 100,
            business_rate: 100,
        });
        used.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        used.advance_day(DAY_SECONDS);
        used.apply(&ClientCommand::Disconnect);
        assert!(used.is_closed());

        let mut fresh = ServerWorld::new(SEED);
        assert_eq!(fresh.tick, 0);
        assert!(fresh.roads.roads.is_empty());
        assert_eq!(fresh.economy.balance, STARTING_BALANCE);
        assert_eq!(
            fresh.economy.tax_per_resident_per_day,
            DEFAULT_TAX_PER_RESIDENT_PER_DAY
        );
        assert_eq!(
            fresh.economy.business_tax_per_job_per_day,
            DEFAULT_BUSINESS_TAX_PER_JOB_PER_DAY
        );
        assert_eq!(
            fresh.checksum(),
            ServerWorld::new(SEED).checksum(),
            "checksum is a pure function of the fresh state"
        );
        assert!(!fresh.is_closed());
        expect_reject(
            &fresh.apply(&ClientCommand::Ping { nonce: 1 }),
            codes::NOT_HELLO,
        );
    }

    #[test]
    fn closed_sessions_reject_further_commands() {
        let mut world = world_with_hello();
        assert_eq!(
            world.apply(&ClientCommand::Disconnect),
            ServerMessage::Goodbye
        );
        expect_reject(
            &world.apply(&ClientCommand::Ping { nonce: 1 }),
            protocol_codes::SESSION_CLOSED,
        );
        expect_reject(&world.apply(&hello()), protocol_codes::SESSION_CLOSED);
    }

    #[test]
    fn malformed_commands_decode_with_stable_codes() {
        assert_eq!(
            decode_client_command(br#"{"type":"place_road","start":[0,0]}"#)
                .expect_err("missing end")
                .code,
            protocol_codes::COMMAND_INVALID_FIELDS
        );
        assert_eq!(
            decode_client_command(br#"{"type":"time_control","action":"warp"}"#)
                .expect_err("bad action")
                .code,
            protocol_codes::COMMAND_INVALID_FIELDS
        );
        assert_eq!(
            decode_client_command(br#"{"type":"nuke"}"#)
                .expect_err("unknown")
                .code,
            protocol_codes::COMMAND_UNKNOWN_TAG
        );
        assert_eq!(
            decode_client_command(br#"{"#).expect_err("json").code,
            protocol_codes::COMMAND_INVALID_JSON
        );

        let world = world_with_hello();
        let before = world.checksum();
        let rejection = decode_client_command(br#"{"type":"set_tax","resident_rate":1}"#)
            .expect_err("missing business rate");
        expect_reject(
            &rejection.into_message(),
            protocol_codes::COMMAND_INVALID_FIELDS,
        );
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn authority_loopback_is_deterministic() {
        let first = run_authority_loopback().expect("authority loopback");
        assert_eq!(first.commands, AUTHORITY_COMMANDS);
        assert_eq!(first.frames, AUTHORITY_FRAMES);
        assert_eq!(first.tick, 2);
        assert_eq!(first.population, SessionConfig::for_seed(SEED).population);
        assert_eq!(first.balance, STARTING_BALANCE as i64);
        assert_eq!(first.session_id, session_id_for_seed(SEED));
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));

        let second = run_authority_loopback().expect("second authority loopback");
        assert_eq!(first, second);
    }

    #[test]
    fn resume_returns_welcome_and_snapshot() {
        let mut world = world_with_hello();
        let token = world.session_token().to_string();
        world.apply(&ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        });
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();

        let responses = world.apply_all(&ClientCommand::Resume {
            session_id: token,
            last_tick: 1,
        });
        assert!(matches!(
            responses.first(),
            Some(ServerMessage::Welcome { resumed: true, .. })
        ));
        assert!(matches!(
            responses.get(1),
            Some(ServerMessage::Snapshot { tick: 1, .. })
        ));
        assert!(world.hello_accepted());
    }

    #[test]
    fn resume_rejects_unknown_token_and_stale_tick() {
        let mut world = world_with_hello();
        let token = world.session_token().to_string();
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();

        expect_reject(
            &world.apply(&ClientCommand::Resume {
                session_id: "wrong".to_string(),
                last_tick: 0,
            }),
            codes::RESUME_UNKNOWN,
        );
        expect_reject(
            &world.apply(&ClientCommand::Resume {
                session_id: token,
                last_tick: 99,
            }),
            codes::RESUME_STALE,
        );
    }

    #[test]
    fn resume_window_expires_after_the_grace_ticks() {
        let mut world = world_with_hello();
        let token = world.session_token().to_string();
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();
        world.tick = world
            .tick
            .saturating_add(crate::world::RESUME_GRACE_TICKS + 1);
        expect_reject(
            &world.apply(&ClientCommand::Resume {
                session_id: token,
                last_tick: 0,
            }),
            codes::RESUME_EXPIRED,
        );
    }

    #[test]
    fn resume_is_rejected_while_a_session_is_active() {
        let mut world = world_with_hello();
        let token = world.session_token().to_string();
        expect_reject(
            &world.apply(&ClientCommand::Resume {
                session_id: token,
                last_tick: 0,
            }),
            codes::RESUME_DUPLICATE,
        );
    }

    #[test]
    fn role_matrix_matches_d021() {
        assert_eq!(ClientRole::required_role("time_vote"), ClientRole::Viewer);
        assert_eq!(
            ClientRole::required_role("set_interest"),
            ClientRole::Viewer
        );
        assert_eq!(
            ClientRole::required_role_for(&ClientCommand::TimeVote {
                action: crate::protocol::VoteAction::Call,
                time: Some(TimeAction::Pause),
            }),
            ClientRole::Viewer
        );
        assert_eq!(
            ClientRole::required_role_for(&ClientCommand::TimeVote {
                action: crate::protocol::VoteAction::Cancel,
                time: None,
            }),
            ClientRole::Admin
        );
        for action in [TimeAction::Pause, TimeAction::Resume, TimeAction::Step] {
            assert_eq!(
                ClientRole::required_role_for(&ClientCommand::TimeControl { action }),
                ClientRole::Admin
            );
        }
    }

    #[test]
    fn disconnect_removes_and_resume_restores_the_player() {
        let mut world = world_with_hello();
        let token = world.session_token().to_string();
        let tick = world.tick;
        assert!(matches!(
            world.apply(&ClientCommand::Disconnect),
            ServerMessage::Goodbye
        ));
        assert!(world.online.is_empty());
        world.begin_connection();
        let responses = world.apply_all(&ClientCommand::Resume {
            session_id: token,
            last_tick: tick,
        });
        assert!(matches!(
            responses.first(),
            Some(ServerMessage::Welcome { resumed: true, .. })
        ));
        assert!(world.online.contains("mayor"));
        let message = world.apply(&ClientCommand::TimeVote {
            action: crate::protocol::VoteAction::Call,
            time: Some(TimeAction::Pause),
        });
        assert!(
            !matches!(&message, ServerMessage::Reject { code, .. } if code == codes::NOT_HELLO),
            "{message:?}"
        );
    }

    #[test]
    fn bounded_hello_attempts_expire_a_stale_resume_window() {
        let mut world = world_with_hello();
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();
        for _ in 0..MAX_HELLO_RESUME_ATTEMPTS - 1 {
            expect_reject(&world.apply(&hello()), codes::HELLO_RESUMABLE);
        }
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        assert!(!world.is_resumable());
    }

    #[test]
    fn duplicate_online_player_name_is_rejected() {
        let mut world = world_with_hello();
        world.online.insert("mayor".to_string());
        world.hello = false;
        expect_reject(&world.apply(&hello()), codes::PLAYER_NAME_DUPLICATE);
    }

    #[test]
    fn resume_consumes_a_rate_credit() {
        let mut world = world_with_hello();
        let token = world.session_token().to_string();
        let tick = world.tick;
        world.apply(&ClientCommand::Disconnect);
        world.begin_connection();
        world.rate.milli_credits = 0;
        expect_reject(
            &world.apply(&ClientCommand::Resume {
                session_id: token,
                last_tick: tick,
            }),
            codes::RATE_LIMITED,
        );
    }

    #[test]
    fn loopback_checksum_matches_a_local_replay() {
        let report = run_authority_loopback().expect("authority loopback");
        let mut replay = ServerWorld::new(SEED);
        replay.apply(&hello());
        replay.apply(&ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        });
        replay.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        replay.apply(&ClientCommand::Ping { nonce: 7 });
        replay.apply(&ClientCommand::TimeControl {
            action: TimeAction::Resume,
        });
        replay.apply(&ClientCommand::Disconnect);
        assert_eq!(report.checksum, replay.checksum());
        assert_eq!(report.tick, replay.tick);
    }

    #[test]
    fn connections_hello_independently_and_reject_duplicate_names() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        let alice_connection = world.open_connection();
        let bob_connection = world.open_connection();
        assert_eq!((alice_connection, bob_connection), (1, 2));

        let alice = first_response(world.apply_session(alice_connection, &hello_named("alice")));
        let bob = first_response(world.apply_session(bob_connection, &hello_named("bob")));
        let alice_token = welcome_token(&alice);
        let bob_token = welcome_token(&bob);

        assert_eq!(
            alice_token,
            session_id_for_seed(SEED),
            "connection 1 keeps the pinned seed-derived token"
        );
        assert_ne!(alice_token, bob_token, "connections must not share a token");

        let third_connection = world.open_connection();
        expect_reject(
            &first_response(world.apply_session(third_connection, &hello_named("alice"))),
            codes::PLAYER_NAME_DUPLICATE,
        );
        assert_eq!(world.online.len(), 2);
        assert!(world.online.contains("alice"));
        assert!(world.online.contains("bob"));
    }

    #[test]
    fn per_connection_roles_interest_and_audit_are_isolated() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        // Assign the weaker role before the connection's first command so its
        // whole audit ring (including `hello`) carries that role.
        world.set_session_role(2, ClientRole::Viewer);
        first_response(world.apply_session(2, &hello_named("bob")));
        first_response(world.apply_session(1, &hello_named("alice")));
        assert_eq!(world.session_role(1), ClientRole::Mayor);
        assert_eq!(world.session_role(2), ClientRole::Viewer);

        assert!(matches!(
            first_response(world.apply_session(
                1,
                &ClientCommand::SetTax {
                    resident_rate: 12,
                    business_rate: 8,
                },
            )),
            ServerMessage::Snapshot { tick: 1, .. }
        ));
        expect_reject(
            &first_response(world.apply_session(
                2,
                &ClientCommand::SetTax {
                    resident_rate: 12,
                    business_rate: 8,
                },
            )),
            codes::FORBIDDEN,
        );

        first_response(world.apply_session(1, &set_interest(10.0, 0.0, 16.0)));
        first_response(world.apply_session(2, &set_interest(0.0, 5.0, 1.0)));

        first_response(world.apply_session(1, &ClientCommand::Ping { nonce: 1 }));
        match world.snapshot() {
            ServerMessage::Snapshot {
                interest_center,
                interest_radius_m,
                ..
            } => {
                assert_eq!(interest_center, [10.0, 0.0]);
                assert_eq!(interest_radius_m, 16.0);
            }
            other => panic!("expected snapshot, got {other:?}"),
        }
        first_response(world.apply_session(2, &ClientCommand::Ping { nonce: 2 }));
        match world.snapshot() {
            ServerMessage::Snapshot {
                interest_center,
                interest_radius_m,
                ..
            } => {
                assert_eq!(interest_center, [0.0, 5.0]);
                assert_eq!(interest_radius_m, 1.0);
            }
            other => panic!("expected snapshot, got {other:?}"),
        }

        // Activate each session and read its own audit ring.
        first_response(world.apply_session(1, &ClientCommand::Ping { nonce: 3 }));
        let alice_audit = world.audit_state();
        assert_eq!(alice_audit.len(), 5);
        assert!(alice_audit
            .iter()
            .all(|entry| entry.role == ClientRole::Mayor));
        assert!(alice_audit
            .iter()
            .any(|entry| entry.tag == "set_tax" && entry.accepted()));

        first_response(world.apply_session(2, &ClientCommand::Ping { nonce: 4 }));
        let bob_audit = world.audit_state();
        assert_eq!(bob_audit.len(), 5);
        assert!(bob_audit
            .iter()
            .all(|entry| entry.role == ClientRole::Viewer));
        assert!(bob_audit
            .iter()
            .any(|entry| entry.tag == "set_tax" && entry.code == codes::FORBIDDEN));
        assert!(!bob_audit
            .iter()
            .any(|entry| entry.tag == "set_tax" && entry.accepted()));
    }

    #[test]
    fn disconnecting_one_connection_keeps_others_online() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        first_response(world.apply_session(1, &hello_named("alice")));
        first_response(world.apply_session(2, &hello_named("bob")));

        assert_eq!(
            first_response(world.apply_session(1, &ClientCommand::Disconnect)),
            ServerMessage::Goodbye
        );
        assert!(!world.online.contains("alice"));
        assert!(world.online.contains("bob"));

        assert_eq!(
            first_response(world.apply_session(2, &ClientCommand::Ping { nonce: 9 })),
            ServerMessage::Pong { nonce: 9 }
        );
        // One player online is below the D-021 quorum; alice's departure did
        // not remove bob from the roster.
        expect_reject(
            &first_response(world.apply_session(
                2,
                &vote(crate::protocol::VoteAction::Call, Some(TimeAction::Pause)),
            )),
            crate::vote::codes::MIN_ONLINE,
        );
    }

    #[test]
    fn a_vote_is_shared_across_connections_and_counts_once() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        first_response(world.apply_session(1, &hello_named("alice")));
        first_response(world.apply_session(2, &hello_named("bob")));

        let opened = first_response(world.apply_session(
            1,
            &vote(crate::protocol::VoteAction::Call, Some(TimeAction::Pause)),
        ));
        match opened {
            ServerMessage::TimeVoteStatus {
                vote_id,
                ref state,
                yes,
                no,
                online,
                ref initiator,
                paused,
                ..
            } => {
                assert_eq!(vote_id, 1);
                assert_eq!(state, "open");
                assert_eq!((yes, no, online), (1, 0, 2));
                assert_eq!(initiator, "alice");
                assert!(!paused);
            }
            other => panic!("expected open vote status, got {other:?}"),
        }

        let passed =
            first_response(world.apply_session(2, &vote(crate::protocol::VoteAction::Yes, None)));
        match passed {
            ServerMessage::TimeVoteStatus {
                vote_id,
                ref state,
                yes,
                no,
                paused,
                ..
            } => {
                assert_eq!(vote_id, 1, "both connections see the same vote");
                assert_eq!(state, "passed");
                assert_eq!((yes, no), (2, 0));
                assert!(paused);
            }
            other => panic!("expected passed vote status, got {other:?}"),
        }
        assert!(world.paused, "a passed pause vote freezes the shared world");
        assert_eq!(
            world.vote.votes_cast(),
            1,
            "only Bob's cast was accepted; Alice's initiator ballot is shared, not a second cast"
        );

        // Alice's initiator ballot is shared, so her own second yes cannot be
        // counted; the vote is already resolved, which is the stable rejection.
        expect_reject(
            &first_response(world.apply_session(1, &vote(crate::protocol::VoteAction::Yes, None))),
            crate::vote::codes::CLOSED,
        );
    }

    #[test]
    fn resume_adopts_only_the_requested_session() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        let alice_token = welcome_token(&first_response(
            world.apply_session(1, &hello_named("alice")),
        ));
        let bob_token = welcome_token(&first_response(world.apply_session(2, &hello_named("bob"))));
        first_response(world.apply_session(1, &set_interest(10.0, 0.0, 16.0)));
        first_response(world.apply_session(1, &ClientCommand::Disconnect));
        first_response(world.apply_session(2, &ClientCommand::Ping { nonce: 1 }));

        let resumed = world.apply_session(
            3,
            &ClientCommand::Resume {
                session_id: alice_token.clone(),
                last_tick: world.tick,
            },
        );
        match resumed.as_slice() {
            [ServerMessage::Welcome {
                resumed: true,
                session_token,
                ..
            }, ServerMessage::Snapshot { .. }] => assert_eq!(session_token, &alice_token),
            other => panic!("expected resumed welcome + snapshot, got {other:?}"),
        }

        // Alice's viewport and identity moved to connection 3; Bob's session
        // was not touched and is still online.
        first_response(world.apply_session(3, &ClientCommand::Ping { nonce: 2 }));
        match world.snapshot() {
            ServerMessage::Snapshot {
                interest_center, ..
            } => assert_eq!(interest_center, [10.0, 0.0]),
            other => panic!("expected snapshot, got {other:?}"),
        }
        first_response(world.apply_session(2, &ClientCommand::Ping { nonce: 3 }));
        match world.snapshot() {
            ServerMessage::Snapshot {
                interest_center, ..
            } => assert_eq!(interest_center, [0.0, 0.0]),
            other => panic!("expected snapshot, got {other:?}"),
        }
        assert!(world.online.contains("alice"));
        assert!(world.online.contains("bob"));

        // Bob is active, so a fourth connection cannot claim his token.
        expect_reject(
            &first_response(world.apply_session(
                4,
                &ClientCommand::Resume {
                    session_id: bob_token,
                    last_tick: world.tick,
                },
            )),
            codes::RESUME_DUPLICATE,
        );
    }

    #[test]
    fn single_session_apply_path_matches_connection_one() {
        fn transcript(world: &mut ServerWorld, connection: Option<u64>) -> Vec<ServerMessage> {
            let commands = [
                hello(),
                ClientCommand::Ping { nonce: 5 },
                ClientCommand::SetTax {
                    resident_rate: 12,
                    business_rate: 8,
                },
                ClientCommand::PlaceRoad {
                    start: [0, 0],
                    end: [8, 0],
                },
                set_interest(4.0, 0.0, 16.0),
                ClientCommand::TimeControl {
                    action: TimeAction::Resume,
                },
                ClientCommand::Disconnect,
            ];
            let mut responses = Vec::new();
            for command in &commands {
                let batch = match connection {
                    Some(connection_id) => world.apply_session(connection_id, command),
                    None => world.apply_all(command),
                };
                responses.extend(batch);
            }
            responses
        }

        let mut legacy = ServerWorld::with_role(SEED, ClientRole::Admin);
        let mut connection = ServerWorld::with_role(SEED, ClientRole::Admin);
        assert_eq!(
            transcript(&mut legacy, None),
            transcript(&mut connection, Some(1)),
            "the legacy default slot and connection 1 must be byte-identical"
        );
        assert_eq!(legacy.checksum(), connection.checksum());
        assert_eq!(legacy.audit_state(), connection.audit_state());
    }

    // ---- D-032 authoritative blueprint placement ----

    use core_blueprint::{
        save_tsbp_with_hash, Blueprint, BlueprintMetadata, StructuralSystem, StructureSpec,
    };
    use core_city::construction::ConstructionPhase;
    use core_city::content_registry::{ContentRegistryEntry, CONTENT_REGISTRY_FORMAT_VERSION};
    use core_city::policy::DistrictPolicyRequest;
    use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};
    use std::path::Path;

    static PLACEMENT_TEMP_COUNTER: std::sync::atomic::AtomicU64 =
        std::sync::atomic::AtomicU64::new(0);

    struct PlacementTempDir(PathBuf);

    impl PlacementTempDir {
        fn new(label: &str) -> Self {
            let unique = PLACEMENT_TEMP_COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-server-placement-world-{label}-{}-{unique}",
                std::process::id()
            ));
            std::fs::create_dir_all(&path).expect("temp dir");
            Self(path)
        }

        fn path(&self) -> &Path {
            &self.0
        }

        fn library(&self) -> PathBuf {
            self.0.join("library")
        }
    }

    impl Drop for PlacementTempDir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn write_test_package(
        dir: &PlacementTempDir,
        id: &str,
        cost: f64,
        structure: Option<StructureSpec>,
    ) -> String {
        let library_root = dir.library();
        std::fs::create_dir_all(&library_root).expect("library root");
        let mut volume =
            VoxelVolume::new(VolumeConfig::new(1, 1, 1).expect("config")).expect("volume");
        volume
            .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(1, 1, 1), 1)
            .expect("fill");
        let mut metadata = BlueprintMetadata::new(id, "Server Test House");
        metadata.stats.material_cost = cost;
        metadata.stats.resident_capacity = 2;
        metadata.stats.job_slots = 1;
        metadata.structure = structure;
        let blueprint = Blueprint::new(metadata, volume);
        let package = dir.path().join(format!("{}.tsbp", id.replace(':', "_")));
        let hash = save_tsbp_with_hash(&package, &blueprint).expect("save package");
        BlueprintLibrary::new(&library_root)
            .expect("open library")
            .insert_file(&package)
            .expect("insert package");
        hash
    }

    /// Write a package whose volume carries `count` voxels of `material`.
    fn write_priced_package(
        dir: &PlacementTempDir,
        id: &str,
        authored_cost: f64,
        material: core_voxel::MaterialId,
        count: u32,
    ) -> String {
        let library_root = dir.library();
        std::fs::create_dir_all(&library_root).expect("library root");
        let mut volume =
            VoxelVolume::new(VolumeConfig::new(1, 1, 1).expect("config")).expect("volume");
        let mut written = 0u32;
        'fill: for z in 0..32 {
            for y in 0..32 {
                for x in 0..32 {
                    if written == count {
                        break 'fill;
                    }
                    volume
                        .set_voxel(VolumePos::new(x, y, z), material)
                        .expect("voxel");
                    written += 1;
                }
            }
        }
        assert_eq!(written, count, "the test volume holds the requested count");
        let mut metadata = BlueprintMetadata::new(id, "Priced House");
        metadata.stats.material_cost = authored_cost;
        metadata.stats.resident_capacity = 2;
        metadata.stats.job_slots = 1;
        let blueprint = Blueprint::new(metadata, volume);
        let package = dir.path().join(format!("{}.tsbp", id.replace(':', "_")));
        let hash = save_tsbp_with_hash(&package, &blueprint).expect("save package");
        BlueprintLibrary::new(&library_root)
            .expect("open library")
            .insert_file(&package)
            .expect("insert package");
        hash
    }

    fn write_dependency_package(dir: &PlacementTempDir, id: &str, mods: &[&str]) -> String {
        let library_root = dir.library();
        std::fs::create_dir_all(&library_root).expect("library root");
        let mut volume =
            VoxelVolume::new(VolumeConfig::new(1, 1, 1).expect("config")).expect("volume");
        volume
            .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(1, 1, 1), 1)
            .expect("fill");
        let mut metadata = BlueprintMetadata::new(id, "Dependency House");
        metadata.stats.material_cost = 1_000.0;
        metadata.stats.resident_capacity = 2;
        metadata.stats.job_slots = 1;
        metadata.dependencies.mods = mods.iter().map(|value| (*value).to_string()).collect();
        let blueprint = Blueprint::new(metadata, volume);
        let package = dir.path().join(format!("{}.tsbp", id.replace(':', "_")));
        let hash = save_tsbp_with_hash(&package, &blueprint).expect("save package");
        BlueprintLibrary::new(&library_root)
            .expect("open library")
            .insert_file_with_dependencies(&package, &{
                let mut active = vec!["base"];
                active.extend(mods.iter().copied());
                active
            })
            .expect("insert package");
        hash
    }

    /// Write a package with declared mod and resource-pack dependencies.
    ///
    /// The file is copied to the content-addressed library layout directly
    /// (`<root>/<hex[..2]>/<hex>.tsbp`), because
    /// [`BlueprintLibrary::insert_file_with_dependencies`] still fails closed
    /// for a declared resource pack and these tests must exercise placement
    /// rather than insertion.
    fn write_content_package(
        dir: &PlacementTempDir,
        id: &str,
        mods: &[&str],
        resource_packs: &[&str],
    ) -> String {
        let library_root = dir.library();
        std::fs::create_dir_all(&library_root).expect("library root");
        let mut volume =
            VoxelVolume::new(VolumeConfig::new(1, 1, 1).expect("config")).expect("volume");
        volume
            .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(1, 1, 1), 1)
            .expect("fill");
        let mut metadata = BlueprintMetadata::new(id, "Content House");
        metadata.stats.material_cost = 1_000.0;
        metadata.stats.resident_capacity = 2;
        metadata.stats.job_slots = 1;
        metadata.dependencies.mods = mods.iter().map(|value| (*value).to_string()).collect();
        metadata.dependencies.resource_packs = resource_packs
            .iter()
            .map(|value| (*value).to_string())
            .collect();
        let blueprint = Blueprint::new(metadata, volume);
        let package = dir.path().join(format!("{}.tsbp", id.replace(':', "_")));
        let hash = save_tsbp_with_hash(&package, &blueprint).expect("save package");
        let hex = hash.strip_prefix("blake3:").expect("canonical hash");
        let shard = library_root.join(&hex[..2]);
        std::fs::create_dir_all(&shard).expect("shard");
        std::fs::copy(&package, shard.join(format!("{hex}.tsbp"))).expect("copy package");
        hash
    }

    fn library_package_path(dir: &PlacementTempDir, hash: &str) -> PathBuf {
        let hex = hash.strip_prefix("blake3:").expect("canonical hash");
        dir.library().join(&hex[..2]).join(format!("{hex}.tsbp"))
    }

    fn registry_entry(id: &str, kind: ContentRegistryKind) -> ContentRegistryEntry {
        ContentRegistryEntry {
            id: id.to_string(),
            kind,
            namespace: Some(id.to_string()),
            checksum: Some(format!("blake3:{}", "ab".repeat(32))),
        }
    }

    fn install_registry(
        world: &mut ServerWorld,
        active_ids: &[&str],
        entries: Vec<ContentRegistryEntry>,
    ) {
        world
            .set_active_content_ids(active_ids)
            .expect("active ids");
        world
            .set_active_content_registry(ContentRegistryManifest {
                format_version: CONTENT_REGISTRY_FORMAT_VERSION,
                ids: entries,
            })
            .expect("registry");
    }

    /// The rejection tuple (code, message) for a single placement attempt.
    fn placement_rejection(world: &mut ServerWorld, hash: &str) -> (String, String) {
        match world.apply(&place(hash, 0.0, 0.0, 0)) {
            ServerMessage::Reject { code, message } => (code, message),
            other => panic!("expected reject, got {other:?}"),
        }
    }

    fn placement_world(dir: &PlacementTempDir) -> ServerWorld {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        world
    }

    fn place(hash: &str, x: f64, z: f64, rotation: i32) -> ClientCommand {
        ClientCommand::PlaceBlueprint {
            blueprint_hash: hash.to_string(),
            x,
            z,
            rotation,
        }
    }

    fn placement_state(world: &ServerWorld) -> (String, u64, i64, u64, usize, usize) {
        (
            world.checksum(),
            world.tick,
            world.balance_units(),
            world
                .placements
                .as_ref()
                .map_or(0, PlacementStore::checksum),
            world
                .placements
                .as_ref()
                .map_or(0, |store| store.placements.len()),
            world
                .construction
                .as_ref()
                .map_or(0, ConstructionStore::site_count),
        )
    }

    fn lock_command(hash: &str) -> ClientCommand {
        ClientCommand::BlueprintLock {
            hash: hash.to_string(),
        }
    }

    fn unlock_command(hash: &str) -> ClientCommand {
        ClientCommand::BlueprintUnlock {
            hash: hash.to_string(),
        }
    }

    fn rejection_code(message: &ServerMessage) -> &str {
        match message {
            ServerMessage::Reject { code, .. } => code,
            other => panic!("expected a rejection, got {other:?}"),
        }
    }

    #[test]
    fn server_status_reports_empty_stores_and_is_repeatable() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        let expected_population = world.population;
        let expected_buildings = world.buildings;
        let expected_balance = world.balance_units();
        let expected_checksum = world.checksum();

        let first = world.apply(&ClientCommand::ServerStatus);
        let second = world.apply(&ClientCommand::ServerStatus);
        assert_eq!(first, second, "a status read is repeatable");

        match first {
            ServerMessage::ServerStatus {
                tick,
                population,
                balance,
                roads,
                buildings,
                settlements,
                placements,
                online,
                chat_seq,
                locks,
                paused,
                lock_lease_ticks,
                retain_locks,
                auth,
                checksum,
            } => {
                assert_eq!(tick, 0, "status does not advance the tick");
                assert_eq!(population, expected_population);
                assert_eq!(balance, expected_balance);
                assert_eq!(roads, 0);
                assert_eq!(buildings, expected_buildings);
                assert_eq!(settlements, 0);
                assert_eq!(placements, 0);
                assert_eq!(online, 1, "the sender is online");
                assert_eq!(chat_seq, 0);
                assert_eq!(locks, 0);
                assert!(!paused);
                assert_eq!(lock_lease_ticks, 300, "documented default lease");
                assert!(!retain_locks, "locks are released on the last disconnect");
                assert!(auth.is_none(), "a non-auth world has no auth counters");
                assert_eq!(checksum, expected_checksum);
            }
            other => panic!("expected server status, got {other:?}"),
        }
        assert_eq!(world.tick, 0);
        assert_eq!(world.checksum(), expected_checksum);
    }

    #[test]
    fn pause_state_is_visible_in_snapshot_and_status() {
        fn snapshot_paused(message: &ServerMessage) -> bool {
            match message {
                ServerMessage::Snapshot { paused, .. } => *paused,
                other => panic!("expected snapshot, got {other:?}"),
            }
        }
        fn status_paused(message: &ServerMessage) -> bool {
            match message {
                ServerMessage::ServerStatus { paused, .. } => *paused,
                other => panic!("expected server_status, got {other:?}"),
            }
        }

        let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        assert!(!snapshot_paused(&world.snapshot()), "starts unpaused");
        assert!(!status_paused(&world.apply(&ClientCommand::ServerStatus)));

        let paused = world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Pause,
        });
        assert!(snapshot_paused(&paused), "pause is visible in the snapshot");
        assert!(status_paused(&world.apply(&ClientCommand::ServerStatus)));

        let resumed = world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Resume,
        });
        assert!(
            !snapshot_paused(&resumed),
            "resume is visible in the snapshot"
        );
        assert!(!status_paused(&world.apply(&ClientCommand::ServerStatus)));
    }

    #[test]
    fn server_status_counts_populated_world() {
        let mut world = world_with_placements(vec![
            interest_placement(1, 0.0, 0.0, [4.0, 4.0]),
            interest_placement(2, 20.0, 0.0, [4.0, 4.0]),
        ]);
        for (start, end) in [([0, 0], [16, 0]), ([0, 4], [16, 4])] {
            assert!(matches!(
                world.apply(&ClientCommand::PlaceRoad { start, end }),
                ServerMessage::Snapshot { .. }
            ));
        }
        let player = world.player_id().expect("hello assigns a player id");
        seed_settlement(&mut world, Some(player), "Harbour", [0, 0], 64);
        assert!(matches!(
            world.apply(&ClientCommand::Chat {
                text: "status".to_string(),
            }),
            ServerMessage::ChatSent { .. }
        ));
        assert!(matches!(
            world.apply(&lock_command(&"ab".repeat(32))),
            ServerMessage::BlueprintLockResult { .. }
        ));

        match world.apply(&ClientCommand::ServerStatus) {
            ServerMessage::ServerStatus {
                roads,
                buildings,
                settlements,
                placements,
                online,
                chat_seq,
                locks,
                ..
            } => {
                assert_eq!(roads, 2);
                assert_eq!(buildings, world.buildings);
                assert_eq!(settlements, 1);
                assert_eq!(placements, 2);
                assert_eq!(online, 1);
                assert_eq!(chat_seq, 1);
                assert_eq!(locks, 1);
            }
            other => panic!("expected server status, got {other:?}"),
        }
    }

    #[test]
    fn server_status_expires_locks_without_moving_tick_or_checksum() {
        let mut world = world_with_hello();
        assert!(matches!(
            world.apply(&lock_command(&"cd".repeat(32))),
            ServerMessage::BlueprintLockResult { locks_count: 1, .. }
        ));
        let expires_tick = world
            .blueprint_locks
            .values()
            .next()
            .expect("lock exists")
            .expires_tick;
        world.tick = expires_tick;
        let checksum_at_expiry = world.checksum();

        match world.apply(&ClientCommand::ServerStatus) {
            ServerMessage::ServerStatus {
                tick,
                locks,
                checksum,
                ..
            } => {
                assert_eq!(tick, expires_tick, "status reports the expiry tick");
                assert_eq!(locks, 0, "the expired lock is dropped before counting");
                assert_eq!(checksum, checksum_at_expiry);
            }
            other => panic!("expected server status, got {other:?}"),
        }
        assert_eq!(world.tick, expires_tick);
        assert_eq!(world.checksum(), checksum_at_expiry);
        assert!(world.blueprint_locks.is_empty());
    }

    #[test]
    fn server_status_counts_two_online_sessions() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        let alice = world.open_connection();
        first_response(world.apply_session(alice, &hello_named("alice")));
        let bob = world.open_connection();
        first_response(world.apply_session(bob, &hello_named("bob")));

        match first_response(world.apply_session(alice, &ClientCommand::ServerStatus)) {
            ServerMessage::ServerStatus {
                online,
                tick,
                roads,
                ..
            } => {
                assert_eq!(online, 2);
                assert_eq!(tick, 0);
                assert_eq!(roads, 0);
            }
            other => panic!("expected server status, got {other:?}"),
        }
    }

    #[test]
    fn blueprint_locks_are_sorted_revisioned_and_released_on_disconnect() {
        let dir = PlacementTempDir::new("lock-lifecycle");
        let hash_b = write_test_package(&dir, "townsmith:lock_b", 100.0, None);
        let hash_a = write_test_package(&dir, "townsmith:lock_a", 100.0, None);
        let mut world = world_with_hello();

        let lock_b = world.apply(&lock_command(&hash_b));
        let (lock, count, checksum) = match &lock_b {
            ServerMessage::BlueprintLockResult {
                tick,
                lock,
                locks_count,
                checksum,
            } => {
                assert_eq!(*tick, 1);
                (lock, *locks_count, checksum.clone())
            }
            other => panic!("expected lock result, got {other:?}"),
        };
        assert_eq!(count, 1);
        assert_eq!(lock.player_id, 1);
        assert_eq!(lock.hash, hash_b);

        world.apply(&lock_command(&hash_a));
        let list = world.apply(&ClientCommand::BlueprintLocks);
        let (list_tick, list_count, list_checksum, locks) = match &list {
            ServerMessage::BlueprintLockList {
                tick,
                count,
                checksum,
                locks,
            } => (*tick, *count, checksum.clone(), locks),
            other => panic!("expected lock list, got {other:?}"),
        };
        assert_eq!(list_tick, 2);
        assert_eq!(list_count, 2);
        assert!(
            locks.windows(2).all(|pair| pair[0].hash < pair[1].hash),
            "list is sorted by canonical hash"
        );
        let listed: std::collections::BTreeSet<&str> =
            locks.iter().map(|lock| lock.hash.as_str()).collect();
        assert_eq!(
            listed,
            [hash_a.as_str(), hash_b.as_str()].into_iter().collect()
        );
        assert_ne!(list_checksum, checksum);

        let before_tick = world.tick;
        world.apply(&ClientCommand::BlueprintLocks);
        assert_eq!(world.tick, before_tick, "list does not advance the tick");

        let refreshed = world.apply(&lock_command(&hash_a));
        match &refreshed {
            ServerMessage::BlueprintLockResult {
                tick,
                locks_count,
                checksum,
                ..
            } => {
                assert_eq!(*tick, 3, "a re-lock refreshes the holder tick");
                assert_eq!(*locks_count, 2);
                assert_ne!(*checksum, list_checksum);
            }
            other => panic!("expected refresh, got {other:?}"),
        }

        let unlocked = world.apply(&unlock_command(&hash_b));
        assert!(matches!(
            unlocked,
            ServerMessage::BlueprintUnlockResult { hash, locks_count: 1, .. }
                if hash == hash_b
        ));
        assert_eq!(
            rejection_code(&world.apply(&unlock_command(&hash_b))),
            "blueprint.lock_unknown"
        );

        world.apply(&ClientCommand::Disconnect);
        assert!(
            world.blueprint_locks.is_empty(),
            "disconnect releases every lock held by the player"
        );
    }

    #[test]
    fn admin_force_unlock_is_explicit_and_audited() {
        let hash = format!("blake3:{}", "a".repeat(64));
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        let alice = world.open_connection();
        let alice_id = register_actor(&mut world, alice, "alice", ClientRole::Mayor);
        let bob = world.open_connection();
        register_actor(&mut world, bob, "bob", ClientRole::Admin);
        let carol = world.open_connection();
        register_actor(&mut world, carol, "carol", ClientRole::Mayor);

        world.apply_session(alice, &lock_command(&hash));
        let holder_unlock = first_response(world.apply_session(alice, &unlock_command(&hash)));
        match holder_unlock {
            ServerMessage::BlueprintUnlockResult {
                forced, holder_id, ..
            } => {
                assert!(!forced, "the holder's own unlock is not forced");
                assert_eq!(holder_id, None);
            }
            other => panic!("expected unlock, got {other:?}"),
        }
        assert_eq!(last_audit_code(&world), AUDIT_ACCEPTED);

        world.apply_session(bob, &lock_command(&hash));
        let admin_own = first_response(world.apply_session(bob, &unlock_command(&hash)));
        assert!(matches!(
            admin_own,
            ServerMessage::BlueprintUnlockResult {
                forced: false,
                holder_id: None,
                ..
            }
        ));

        world.apply_session(alice, &lock_command(&hash));
        let foreign = first_response(world.apply_session(carol, &unlock_command(&hash)));
        assert_eq!(rejection_code(&foreign), "blueprint.locked");
        assert!(world.blueprint_locks.contains_key(&hash));
        assert!(!last_audit_code(&world).eq(AUDIT_UNLOCK_FORCED));

        let forced = first_response(world.apply_session(bob, &unlock_command(&hash)));
        match forced {
            ServerMessage::BlueprintUnlockResult {
                forced,
                holder_id,
                locks_count,
                ..
            } => {
                assert!(forced);
                assert_eq!(holder_id, Some(alice_id.get()));
                assert_eq!(locks_count, 0);
            }
            other => panic!("expected forced unlock, got {other:?}"),
        }
        assert!(!world.blueprint_locks.contains_key(&hash));
        assert_eq!(last_audit_code(&world), AUDIT_UNLOCK_FORCED);
        assert!(world.audit_state().last().expect("audit").accepted());
    }

    #[test]
    fn blueprint_lock_lease_expires_lazily_and_frees_placement() {
        let dir = PlacementTempDir::new("lock-lease-expiry");
        let hash = write_test_package(&dir, "townsmith:lease_expiry", 100.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");

        let alice = world.open_connection();
        assert!(matches!(
            world.apply_session(alice, &hello_named("alice")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let bob = world.open_connection();
        assert!(matches!(
            world.apply_session(bob, &hello_named("bob")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        assert_eq!(world.tick, 0, "hello does not advance the tick");

        let locked = world.apply_session(alice, &lock_command(&hash));
        let checksum = match &locked[0] {
            ServerMessage::BlueprintLockResult {
                tick,
                lock,
                locks_count,
                checksum,
            } => {
                assert_eq!(*tick, 1);
                assert_eq!(*locks_count, 1);
                assert_eq!(lock.tick, 1);
                assert_eq!(lock.expires_tick, 300, "evaluation tick 0 + lease 300");
                checksum.clone()
            }
            other => panic!("expected lock result, got {other:?}"),
        };

        world.tick = 299;
        let listed = world.apply_session(alice, &ClientCommand::BlueprintLocks);
        match &listed[0] {
            ServerMessage::BlueprintLockList {
                tick,
                count,
                checksum: list_checksum,
                locks,
            } => {
                assert_eq!(*tick, 299);
                assert_eq!(*count, 1);
                assert_eq!(list_checksum, &checksum, "live lock keeps the checksum");
                assert_eq!(locks.len(), 1);
            }
            other => panic!("expected lock list, got {other:?}"),
        }
        let before = placement_state(&world);
        let denied = world.apply_session(bob, &place(&hash, 0.0, 0.0, 0));
        assert_eq!(rejection_code(&denied[0]), "blueprint.locked");
        assert_eq!(placement_state(&world), before, "denial mutates nothing");

        world.tick = 300;
        let expired_list = world.apply_session(alice, &ClientCommand::BlueprintLocks);
        match &expired_list[0] {
            ServerMessage::BlueprintLockList {
                tick,
                count,
                checksum: empty_checksum,
                locks,
            } => {
                assert_eq!(*tick, 300);
                assert_eq!(*count, 0);
                assert!(locks.is_empty());
                assert_ne!(empty_checksum, &checksum);
            }
            other => panic!("expected lock list, got {other:?}"),
        }
        assert!(
            world.blueprint_locks.is_empty(),
            "the list request drops the expired lock"
        );
        assert_eq!(
            rejection_code(&world.apply_session(alice, &unlock_command(&hash))[0]),
            "blueprint.lock_unknown",
            "expired locks cannot be unlocked"
        );

        let accepted = world.apply_session(bob, &place(&hash, 0.0, 0.0, 0));
        expect_placement_result(&accepted[0]);
    }

    #[test]
    fn blueprint_lock_refresh_renews_the_lease() {
        let dir = PlacementTempDir::new("lock-lease-refresh");
        let hash = write_test_package(&dir, "townsmith:lease_refresh", 100.0, None);
        let mut world = world_with_hello();

        world.apply(&lock_command(&hash));
        world.tick = 200;
        let refreshed = world.apply(&lock_command(&hash));
        match &refreshed {
            ServerMessage::BlueprintLockResult { tick, lock, .. } => {
                assert_eq!(*tick, 201);
                assert_eq!(lock.tick, 201);
                assert_eq!(lock.expires_tick, 500, "evaluation tick 200 + lease 300");
            }
            other => panic!("expected refresh, got {other:?}"),
        }

        world.tick = 499;
        match &world.apply(&ClientCommand::BlueprintLocks) {
            ServerMessage::BlueprintLockList { count, locks, .. } => {
                assert_eq!(*count, 1);
                assert_eq!(locks[0].expires_tick, 500);
            }
            other => panic!("expected lock list, got {other:?}"),
        }
        world.tick = 500;
        match &world.apply(&ClientCommand::BlueprintLocks) {
            ServerMessage::BlueprintLockList { count, locks, .. } => {
                assert_eq!(*count, 0);
                assert!(locks.is_empty());
            }
            other => panic!("expected lock list, got {other:?}"),
        }
    }

    #[test]
    fn blueprint_lock_lease_is_clamped_and_expires_the_checksum() {
        let dir = PlacementTempDir::new("lock-lease-clamp");
        let hash = write_test_package(&dir, "townsmith:lease_clamp", 100.0, None);
        let mut world = world_with_hello();
        let empty_checksum = world.blueprint_locks_checksum();

        world.set_lock_lease_ticks(0);
        assert_eq!(world.lock_lease_ticks, MIN_BLUEPRINT_LOCK_LEASE_TICKS);
        world.set_lock_lease_ticks(3_601);
        assert_eq!(world.lock_lease_ticks, MAX_BLUEPRINT_LOCK_LEASE_TICKS);
        world.set_lock_lease_ticks(1_200);
        assert_eq!(world.lock_lease_ticks, 1_200);

        world.set_lock_lease_ticks(0);
        let locked = world.apply(&lock_command(&hash));
        match &locked {
            ServerMessage::BlueprintLockResult { lock, .. } => {
                assert_eq!(lock.expires_tick, 1);
            }
            other => panic!("expected lock result, got {other:?}"),
        }

        world.tick = 1;
        assert_eq!(
            world.blueprint_locks_checksum(),
            empty_checksum,
            "an expired lock is excluded from the checksum before cleanup"
        );
        assert_eq!(
            world.blueprint_locks.len(),
            1,
            "lazy expiry only on command"
        );
        assert_eq!(world.expire_blueprint_locks(), 1);
        assert!(world.blueprint_locks.is_empty());
    }

    #[test]
    fn blueprint_lock_disconnect_release_still_applies_with_a_lease() {
        let dir = PlacementTempDir::new("lock-lease-disconnect");
        let hash = write_test_package(&dir, "townsmith:lease_disconnect", 100.0, None);
        let mut world = world_with_hello();

        assert!(
            !world.retain_locks_on_disconnect,
            "immediate release on disconnect is the default"
        );
        world.apply(&lock_command(&hash));
        assert_eq!(world.blueprint_locks.len(), 1);
        world.apply(&ClientCommand::Disconnect);
        assert!(
            world.blueprint_locks.is_empty(),
            "disconnect still releases an unexpired leased lock"
        );
    }

    #[test]
    fn resume_renews_the_players_live_locks() {
        let dir = PlacementTempDir::new("lock-resume-renew");
        let hash = write_test_package(&dir, "townsmith:resume-renew", 100.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");
        world.set_retain_locks_on_disconnect(true);
        world.apply(&hello_named("alice"));

        match world.apply(&lock_command(&hash)) {
            ServerMessage::BlueprintLockResult { tick, lock, .. } => {
                assert_eq!(tick, 1);
                assert_eq!(lock.player_id, 1);
                assert_eq!(lock.expires_tick, 300);
            }
            other => panic!("expected lock result, got {other:?}"),
        }
        let token = world.session_token().to_string();
        world.apply(&ClientCommand::Disconnect);
        assert_eq!(world.blueprint_locks.len(), 1, "the lock is retained");

        world.tick = 250;
        let checksum = world.checksum();
        let commands = world.commands();
        world.begin_connection();
        let responses = world.apply_all(&ClientCommand::Resume {
            session_id: token,
            last_tick: 250,
        });
        assert!(matches!(
            responses.first(),
            Some(ServerMessage::Welcome { resumed: true, .. })
        ));
        assert_eq!(world.tick, 250, "resume does not advance the tick");
        assert_eq!(
            world.checksum(),
            checksum,
            "locks stay outside the checksum"
        );
        assert_eq!(world.commands(), commands + 1, "only the resume is counted");
        let lock = world
            .blueprint_locks
            .values()
            .next()
            .expect("lock is still retained");
        assert_eq!(
            lock.expires_tick, 550,
            "resume renews the lease from the resume tick"
        );
    }

    #[test]
    fn resume_never_revives_an_expired_lock_or_touches_another_player() {
        let dir = PlacementTempDir::new("lock-resume-expiry");
        let alice_hash = write_test_package(&dir, "townsmith:resume-expiry-a", 100.0, None);
        let bob_hash = write_test_package(&dir, "townsmith:resume-expiry-b", 100.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");
        world.set_retain_locks_on_disconnect(true);

        let alice = world.open_connection();
        world.apply_session(alice, &hello_named("alice"));
        world.apply_session(alice, &lock_command(&alice_hash));
        let alice_token = session_id_for_connection(SEED, alice);

        let bob = world.open_connection();
        world.apply_session(bob, &hello_named("bob"));
        world.apply_session(bob, &lock_command(&bob_hash));
        let bob_expiry = world
            .blueprint_locks
            .values()
            .find(|lock| lock.player_id == 2)
            .expect("bob lock")
            .expires_tick;

        world.close_connection(alice);
        world.tick = 300;
        world.begin_connection();
        let responses = world.apply_all(&ClientCommand::Resume {
            session_id: alice_token,
            last_tick: 0,
        });
        assert!(
            matches!(
                responses.first(),
                Some(ServerMessage::Welcome { resumed: true, .. })
            ),
            "{responses:?}"
        );
        assert_eq!(world.tick, 300);
        assert!(
            !world
                .blueprint_locks
                .values()
                .any(|lock| lock.player_id == 1),
            "an expired lock is not revived by a resume"
        );
        let bob_lock = world
            .blueprint_locks
            .values()
            .find(|lock| lock.player_id == 2)
            .expect("bob lock");
        assert_eq!(
            bob_lock.expires_tick, bob_expiry,
            "another player's lock is untouched"
        );
    }

    #[test]
    fn retained_lock_survives_reconnect_and_blocks_until_expiry() {
        let dir = PlacementTempDir::new("lock-retention");
        let hash = write_test_package(&dir, "townsmith:retention", 100.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");
        world.set_retain_locks_on_disconnect(true);
        assert!(world.retain_locks_on_disconnect);

        let alice = world.open_connection();
        assert!(matches!(
            world.apply_session(alice, &hello_named("alice")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let locked = world.apply_session(alice, &lock_command(&hash));
        let lock_checksum = match &locked[0] {
            ServerMessage::BlueprintLockResult {
                tick,
                lock,
                locks_count,
                checksum,
            } => {
                assert_eq!(*tick, 1);
                assert_eq!(*locks_count, 1);
                assert_eq!(lock.player_id, 1);
                assert_eq!(lock.tick, 1);
                assert_eq!(lock.expires_tick, 300, "evaluation tick 0 + lease 300");
                checksum.clone()
            }
            other => panic!("expected lock result, got {other:?}"),
        };

        let world_checksum = world.checksum();
        world.close_connection(alice);
        assert_eq!(
            world.tick, 1,
            "retaining or releasing locks does not advance the tick"
        );
        assert_eq!(
            world.checksum(),
            world_checksum,
            "locks stay outside the world checksum"
        );
        assert_eq!(world.blueprint_locks.len(), 1, "the lock is retained");
        assert_eq!(
            world.blueprint_locks_checksum(),
            lock_checksum,
            "a retained lock keeps its checksum"
        );

        let save = world.to_save_json_pretty().expect("save json");
        assert!(
            !save.contains("blueprint_locks")
                && !save.contains("lock_lease_ticks")
                && !save.contains("retain_locks_on_disconnect"),
            "lock state and the retention flag are not save fields"
        );
        let loaded = ServerWorld::from_save_json(&save).expect("load");
        assert_eq!(loaded.checksum(), world_checksum);
        assert!(
            !loaded.retain_locks_on_disconnect,
            "load restores the default"
        );
        assert!(
            loaded.blueprint_locks.is_empty(),
            "locks do not survive save/load"
        );

        let alice_again = world.open_connection();
        assert!(matches!(
            world
                .apply_session(alice_again, &hello_named("alice"))
                .as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        match &world.apply_session(alice_again, &ClientCommand::BlueprintLocks)[0] {
            ServerMessage::BlueprintLockList {
                tick, count, locks, ..
            } => {
                assert_eq!(*tick, 1, "listing does not advance the tick");
                assert_eq!(*count, 1);
                assert_eq!(locks.len(), 1);
                assert_eq!(locks[0].player_id, 1, "same stable identity");
                assert_eq!(locks[0].expires_tick, 300);
            }
            other => panic!("expected lock list, got {other:?}"),
        }

        world.tick = 10;
        match &world.apply_session(alice_again, &lock_command(&hash))[0] {
            ServerMessage::BlueprintLockResult {
                tick,
                lock,
                locks_count,
                ..
            } => {
                assert_eq!(*tick, 11, "a same-player re-lock refreshes the lease");
                assert_eq!(lock.tick, 11);
                assert_eq!(lock.expires_tick, 310);
                assert_eq!(*locks_count, 1);
            }
            other => panic!("expected refresh, got {other:?}"),
        }

        let bob = world.open_connection();
        assert!(matches!(
            world.apply_session(bob, &hello_named("bob")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let before = placement_state(&world);
        let denied = world.apply_session(bob, &place(&hash, 0.0, 0.0, 0));
        assert_eq!(
            rejection_code(&denied[0]),
            "blueprint.locked",
            "another player stays blocked while the retained lock is live"
        );
        assert_eq!(placement_state(&world), before, "denial mutates nothing");

        world.tick = 310;
        let accepted = world.apply_session(bob, &place(&hash, 0.0, 0.0, 0));
        expect_placement_result(&accepted[0]);
        assert!(
            world.blueprint_locks.is_empty(),
            "expiry frees the retained lock"
        );
    }

    #[test]
    fn another_online_session_for_the_same_player_keeps_locks() {
        let dir = PlacementTempDir::new("lock-retention-multi");
        let hash = write_test_package(&dir, "townsmith:retention_multi", 100.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");

        let alice = world.open_connection();
        assert!(matches!(
            world.apply_session(alice, &hello_named("alice")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let player_id = world.player_id().expect("hello assigns an identity");
        assert!(matches!(
            world.apply_session(alice, &lock_command(&hash)).as_slice(),
            [ServerMessage::BlueprintLockResult { .. }]
        ));

        // The wire rejects a duplicate display name while it is online, so a
        // second live session for the same identity cannot be created through
        // `hello` today. Seed the parked online state the multi-connection
        // world model supports and keeps correct if that restriction changes.
        let mut parked =
            SessionState::new("parked-alice".to_string(), ClientRole::Mayor, world.tick);
        parked.hello = true;
        parked.player_id = Some(player_id);
        world.sessions.insert(99, parked);

        world.close_connection(alice);
        assert_eq!(
            world.blueprint_locks.len(),
            1,
            "another online session for the same identity keeps the lock"
        );

        // The last session for that identity going away releases it because
        // the retention flag is still off. The closed session's parked resume
        // window still counts as alive, so advance past it first. Retiring the
        // injected session directly also retires the roster entry it kept, as
        // its own disconnect would.
        world.sessions.remove(&99);
        world.online.remove("alice");
        world.tick = 302;
        let alice_again = world.open_connection();
        assert!(matches!(
            world
                .apply_session(alice_again, &hello_named("alice"))
                .as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        world.close_connection(alice_again);
        assert!(
            world.blueprint_locks.is_empty(),
            "the last session's disconnect releases with retention off"
        );
    }

    #[test]
    fn two_live_sessions_for_the_same_identity_keep_the_lock_until_the_last() {
        let dir = PlacementTempDir::new("lock-retention-live");
        let hash = write_test_package(&dir, "townsmith:retention_live", 100.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");

        let first = world.open_connection();
        assert!(matches!(
            world.apply_session(first, &hello_named("alice")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let player_id = world.player_id().expect("identity");
        assert!(matches!(
            world.apply_session(first, &lock_command(&hash)).as_slice(),
            [ServerMessage::BlueprintLockResult { .. }]
        ));

        // The exact-string online roster allows the case variant; the stable
        // id resolution is case-insensitive, so this is the same player.
        let second = world.open_connection();
        assert!(matches!(
            world
                .apply_session(second, &hello_named("Alice"))
                .as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        assert_eq!(world.player_id(), Some(player_id));

        world.close_connection(first);
        assert_eq!(
            world.online_player_count(),
            1,
            "the departing exact name is removed; the alias survivor stays"
        );
        assert!(
            !world.online.contains("alice"),
            "the disconnected session's own roster key is gone"
        );
        assert!(
            world.online.contains("Alice"),
            "the live case-variant session keeps its roster key"
        );
        assert_eq!(
            world.blueprint_locks.len(),
            1,
            "the second live session keeps the lock"
        );
        assert_eq!(
            world
                .blueprint_locks
                .values()
                .next()
                .expect("lock")
                .player_id,
            player_id.get()
        );

        // The first session's parked resume window still counts as alive; let
        // it expire before the second session ends.
        world.tick = 302;
        world.close_connection(second);
        assert!(
            world.blueprint_locks.is_empty(),
            "the last live session releases when retention is off"
        );
        assert_eq!(
            world.online_player_count(),
            0,
            "the last session removes its exact roster key"
        );
        assert!(world.online.is_empty());

        // The same name can join again once the roster is empty.
        world.open_connection();
        assert!(matches!(
            world.apply(&hello_named("alice")),
            ServerMessage::Welcome { .. }
        ));
    }

    #[test]
    fn blueprint_lock_blocks_a_different_holder_but_not_the_holder_or_admin() {
        let dir = PlacementTempDir::new("lock-placement");
        let hash = write_test_package(&dir, "townsmith:lock_place", 100.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");

        let alice = world.open_connection();
        assert!(matches!(
            world.apply_session(alice, &hello_named("alice")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let bob = world.open_connection();
        assert!(matches!(
            world.apply_session(bob, &hello_named("bob")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));

        assert!(matches!(
            world.apply_session(bob, &lock_command(&hash)).as_slice(),
            [ServerMessage::BlueprintLockResult { .. }]
        ));
        let before = placement_state(&world);
        let denied = world.apply_session(alice, &place(&hash, 0.0, 0.0, 0));
        assert_eq!(rejection_code(&denied[0]), "blueprint.locked");
        assert_eq!(placement_state(&world), before, "denial mutates nothing");

        let accepted = world.apply_session(bob, &place(&hash, 0.0, 0.0, 0));
        expect_placement_result(&accepted[0]);

        world.set_role(ClientRole::Admin);
        let admin = world.apply_session(bob, &place(&hash, 10.0, 0.0, 0));
        expect_placement_result(&admin[0]);
    }

    fn expect_placement_result(message: &ServerMessage) -> (&PlacementView, u64, &str, &str) {
        match message {
            ServerMessage::PlaceBlueprintResult {
                tick,
                placement_id: _,
                placement_checksum,
                world_checksum,
                placement,
                ..
            } => (placement, *tick, placement_checksum, world_checksum),
            other => panic!("expected place_blueprint_result, got {other:?}"),
        }
    }

    #[test]
    fn blueprint_library_and_policy_builders_validate_their_inputs() {
        let dir = PlacementTempDir::new("builders");
        write_test_package(&dir, "townsmith:builders", 1_000.0, None);
        let mut world = ServerWorld::new(SEED);
        let checksum = world.checksum();

        let relative = PathBuf::from("relative-blueprints");
        assert!(world.set_blueprint_library(relative).is_err());
        assert!(world.blueprint_library.is_none());
        let missing = std::env::temp_dir().join(format!(
            "townsmith-server-placement-missing-{}-{}",
            std::process::id(),
            PLACEMENT_TEMP_COUNTER.load(std::sync::atomic::Ordering::Relaxed)
        ));
        assert!(world.set_blueprint_library(missing).is_err());
        assert!(world.blueprint_library.is_none());
        world
            .set_blueprint_library(dir.library())
            .expect("valid library");
        assert!(world.blueprint_library.is_some());

        let mut invalid = DistrictPolicyStore::new(SEED);
        invalid.next_id = 0;
        assert!(world.set_policy_registry(invalid).is_err());
        assert!(world.policies.is_none());
        assert_eq!(world.checksum(), checksum);
    }

    #[test]
    fn active_content_ids_validate_sort_and_reject_invalid() {
        let mut world = ServerWorld::new(SEED);
        assert_eq!(world.active_content_ids, vec!["base".to_string()]);
        world
            .set_active_content_ids(&[" mymod:pack ", "base", "mymod"])
            .expect("valid registry");
        assert_eq!(
            world.active_content_ids,
            vec![
                "base".to_string(),
                "mymod".to_string(),
                "mymod:pack".to_string()
            ]
        );
        let before = world.active_content_ids.clone();
        for invalid in [
            Vec::<&str>::new(),
            vec![""],
            vec!["UPPER"],
            vec!["a:b:c"],
            vec!["mymod:"],
            vec!["has space"],
        ] {
            assert_eq!(
                world.set_active_content_ids(&invalid).unwrap_err().code,
                crate::protocol::codes::CONTENT_INVALID_REGISTRY,
                "{invalid:?}"
            );
            assert_eq!(
                world.active_content_ids, before,
                "{invalid:?} mutates nothing"
            );
        }
    }

    #[test]
    fn placement_rejects_missing_content_dependencies_before_mutation() {
        let dir = PlacementTempDir::new("missing-dep");
        let hash = write_dependency_package(&dir, "townsmith:missingdep", &["mymod"]);
        let mut world = placement_world(&dir);
        let before = placement_state(&world);

        let rejected = world.apply(&place(&hash, 0.0, 0.0, 0));
        assert_eq!(
            rejection_code(&rejected),
            crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY
        );
        match &rejected {
            ServerMessage::Reject { message, .. } => {
                assert!(message.contains("mymod (missing mod)"), "{message}");
            }
            other => panic!("expected reject, got {other:?}"),
        }
        assert_eq!(placement_state(&world), before, "rejection mutates nothing");
    }

    #[test]
    fn placement_accepts_active_mod_and_namespace_dependencies() {
        let dir = PlacementTempDir::new("active-dep");
        let exact = write_dependency_package(&dir, "townsmith:exact", &["mymod"]);
        let namespace = write_dependency_package(&dir, "townsmith:namespace", &["mymod:pack"]);

        let mut exact_world = placement_world(&dir);
        exact_world
            .set_active_content_ids(&["base", "mymod"])
            .expect("registry");
        let exact_result = exact_world.apply(&place(&exact, 0.0, 0.0, 0));
        expect_placement_result(&exact_result);

        let mut namespace_world = placement_world(&dir);
        namespace_world
            .set_active_content_ids(&["base", "mymod"])
            .expect("registry");
        let namespace_result = namespace_world.apply(&place(&namespace, 8.0, 0.0, 0));
        expect_placement_result(&namespace_result);
    }

    #[test]
    fn placement_with_a_registry_accepts_a_resource_pack_dependency() {
        let dir = PlacementTempDir::new("registry-pack");
        let hash = write_content_package(&dir, "townsmith:packdep", &[], &["mymod:pack"]);
        let mut world = placement_world(&dir);
        install_registry(
            &mut world,
            &["base", "mymod:pack"],
            vec![registry_entry(
                "mymod:pack",
                ContentRegistryKind::ResourcePack,
            )],
        );

        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, ..) = expect_placement_result(&placed);
        assert_eq!(view.blueprint_hash, hash);
        assert_eq!(
            world
                .placements
                .as_ref()
                .map_or(0, |store| store.placements.len()),
            1
        );
    }

    #[test]
    fn placement_with_a_registry_accepts_a_mod_dependency_with_the_legacy_tuple() {
        let dir = PlacementTempDir::new("registry-mod");
        let hash = write_content_package(&dir, "townsmith:moddep", &["mymod"], &[]);

        // The legacy no-registry path stays byte-identical for a satisfied mod.
        let mut legacy = placement_world(&dir);
        legacy
            .set_active_content_ids(&["base", "mymod"])
            .expect("active ids");
        let legacy_result = legacy.apply(&place(&hash, 0.0, 0.0, 0));
        let (_, legacy_tick, legacy_placement_sum, legacy_world_sum) =
            expect_placement_result(&legacy_result);

        let mut registry_world = placement_world(&dir);
        install_registry(
            &mut registry_world,
            &["base", "mymod"],
            vec![registry_entry("mymod", ContentRegistryKind::Mod)],
        );
        let registry_result = registry_world.apply(&place(&hash, 0.0, 0.0, 0));
        let (_, registry_tick, registry_placement_sum, registry_world_sum) =
            expect_placement_result(&registry_result);

        assert_eq!(
            (legacy_tick, legacy_placement_sum, legacy_world_sum),
            (registry_tick, registry_placement_sum, registry_world_sum),
            "an agreeing registry must not perturb the placement result"
        );
        assert_eq!(placement_state(&legacy), placement_state(&registry_world));
    }

    #[test]
    fn placement_with_a_registry_rejects_a_wrong_kind_mod_dependency() {
        let dir = PlacementTempDir::new("wrong-kind-mod");
        let hash = write_content_package(&dir, "townsmith:wrongkindmod", &["mymod"], &[]);
        let mut world = placement_world(&dir);
        install_registry(
            &mut world,
            &["base", "mymod"],
            vec![registry_entry("mymod", ContentRegistryKind::ResourcePack)],
        );
        let before = placement_state(&world);

        let (code, message) = placement_rejection(&mut world, &hash);
        assert_eq!(code, crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY);
        assert!(message.contains("mymod (missing mod)"), "{message}");
        assert_eq!(placement_state(&world), before, "rejection mutates nothing");
    }

    #[test]
    fn placement_with_a_registry_rejects_a_wrong_kind_resource_pack_dependency() {
        let dir = PlacementTempDir::new("wrong-kind-pack");
        let hash = write_content_package(&dir, "townsmith:wrongkindpack", &[], &["mymod:pack"]);
        let mut world = placement_world(&dir);
        install_registry(
            &mut world,
            &["base", "mymod:pack"],
            vec![registry_entry("mymod:pack", ContentRegistryKind::Mod)],
        );
        let before = placement_state(&world);

        let (code, message) = placement_rejection(&mut world, &hash);
        assert_eq!(code, crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY);
        assert!(
            message.contains("mymod:pack (missing resource pack)"),
            "{message}"
        );
        assert_eq!(placement_state(&world), before, "rejection mutates nothing");
    }

    fn live_runtime_content() -> std::sync::Arc<core_city::runtime_content::RuntimeContent> {
        let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods");
        let packs = core_city::content_loader::discover_packs(&root).expect("packs");
        let pack = packs
            .into_iter()
            .find(|pack| pack.id == "copper:age")
            .expect("copper pack");
        let merged = core_city::content_merge::merge_content_documents(&[pack]).expect("merge");
        std::sync::Arc::new(
            core_city::runtime_content::RuntimeContent::build(
                &core_city::content_docs::ContentDocuments::empty(),
                Some(&merged.content_documents()),
            )
            .expect("runtime content"),
        )
    }

    fn install_live_runtime_content(
        world: &mut ServerWorld,
        core: &std::sync::Arc<core_city::runtime_content::RuntimeContent>,
    ) {
        world.content = Some(crate::save::ContentIdentity {
            pack_id: "copper:age".to_string(),
            pack_version: "0.1.0".to_string(),
            documents_checksum: core.documents_checksum(),
        });
        world.set_runtime_content(Some(std::sync::Arc::clone(core)));
    }

    #[test]
    fn content_definition_reads_live_pack() {
        let mut world = ServerWorld::new(SEED);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        let before = world.checksum();
        let tick = world.tick;
        let core = live_runtime_content();
        let expected_definition = core
            .definition_value("buildings", "copper:smelter_house")
            .expect("core building definition");
        install_live_runtime_content(&mut world, &core);
        let after_install = world.checksum();
        assert_eq!(
            after_install, before,
            "installing runtime content is not saved"
        );
        match world.apply(&ClientCommand::ContentDefinition {
            kind: "buildings".to_string(),
            id: "copper:smelter_house".to_string(),
        }) {
            ServerMessage::ContentDefinition {
                found,
                source,
                name,
                pack_id,
                pack_version,
                definition,
                ..
            } => {
                assert!(found);
                assert_eq!(source.as_deref(), Some("live"));
                assert_eq!(name.as_deref(), Some("content.building.smelter_house"));
                assert_eq!(pack_id.as_deref(), Some("copper:age"));
                assert_eq!(pack_version.as_deref(), Some("0.1.0"));
                assert_eq!(definition, Some(expected_definition));
            }
            other => panic!("expected content_definition, got {other:?}"),
        }
        match world.apply(&ClientCommand::ContentDefinition {
            kind: "materials".to_string(),
            id: "copper:absent".to_string(),
        }) {
            ServerMessage::ContentDefinition {
                found,
                source,
                name,
                pack_id,
                pack_version,
                definition,
                ..
            } => {
                assert!(!found);
                assert!(source.is_none());
                assert!(name.is_none());
                assert!(pack_id.is_none());
                assert!(pack_version.is_none());
                assert!(definition.is_none());
            }
            other => panic!("expected content_definition, got {other:?}"),
        }
        match world.apply(&ClientCommand::ContentDefinition {
            kind: "unknown".to_string(),
            id: "copper:smelter_house".to_string(),
        }) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, crate::protocol::codes::CONTENT_DEFINITION_KIND);
            }
            other => panic!("expected reject, got {other:?}"),
        }
        assert_eq!(world.tick, tick);
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn content_definition_is_read_only_for_a_viewer_and_matches_bridge_shape() {
        let mut world = ServerWorld::with_role(SEED, crate::world::ClientRole::Viewer);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        let core = live_runtime_content();
        let before = world.checksum();
        let tick = world.tick;
        install_live_runtime_content(&mut world, &core);
        let expected = core
            .definition_value("materials", "copper:copper_ingot")
            .expect("core material definition");
        match world.apply(&ClientCommand::ContentDefinition {
            kind: "materials".to_string(),
            id: "copper:copper_ingot".to_string(),
        }) {
            ServerMessage::ContentDefinition {
                kind,
                id,
                found,
                source,
                name,
                pack_id,
                pack_version,
                definition,
            } => {
                assert_eq!(kind, "materials");
                assert_eq!(id, "copper:copper_ingot");
                assert!(found);
                assert_eq!(source.as_deref(), Some("live"));
                assert_eq!(name.as_deref(), Some("content.material.copper_ingot"));
                assert_eq!(pack_id.as_deref(), Some("copper:age"));
                assert_eq!(pack_version.as_deref(), Some("0.1.0"));
                let structured = definition.expect("structured definition");
                assert_eq!(structured, expected);
                assert_eq!(structured["id"], "copper:copper_ingot");
                assert_eq!(structured["name_key"], "content.material.copper_ingot");
                assert_eq!(structured["category"], "metal");
                assert_eq!(structured["density_kg_m3"], 8960.0);
                assert_eq!(structured["cost_per_litre"], 0.3);
                assert_eq!(structured["draft"], true);
                assert!(structured["color"].is_array());
                assert!(structured["tags"].is_array());
            }
            other => panic!("expected content_definition, got {other:?}"),
        }
        assert_eq!(world.tick, tick);
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn content_definition_summaries_agree_with_core_helpers_for_all_six_kinds() {
        let mut world = ServerWorld::new(SEED);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        let core = live_runtime_content();
        let cases = [
            (
                "materials",
                "copper:copper_ingot",
                "content.material.copper_ingot",
            ),
            (
                "props",
                "copper:smelting_furnace",
                "content.prop.smelting_furnace",
            ),
            (
                "rooms",
                "copper:smelter_floor",
                "content.room.smelter_floor",
            ),
            (
                "recipes",
                "copper:smelt_copper_ingot",
                "content.recipe.smelt_copper_ingot",
            ),
            (
                "buildings",
                "copper:smelter_house",
                "content.building.smelter_house",
            ),
            (
                "tech",
                "copper:copper_smelting",
                "content.tech.copper_smelting",
            ),
        ];
        install_live_runtime_content(&mut world, &core);
        let before = world.checksum();
        let tick = world.tick;
        for (kind, id, name_key) in cases {
            assert_eq!(core.definition_name_key(kind, id), Some(name_key));
            let value = core.definition_value(kind, id).expect("core definition");
            assert_eq!(value["id"], id);
            assert_eq!(value["name_key"], name_key);
            match world.apply(&ClientCommand::ContentDefinition {
                kind: kind.to_string(),
                id: id.to_string(),
            }) {
                ServerMessage::ContentDefinition {
                    kind: got_kind,
                    id: got_id,
                    found,
                    source,
                    name,
                    pack_id,
                    pack_version,
                    definition,
                } => {
                    assert_eq!(got_kind, kind);
                    assert_eq!(got_id, id);
                    assert!(found);
                    assert_eq!(source.as_deref(), Some("live"));
                    assert_eq!(name.as_deref(), Some(name_key));
                    assert_eq!(pack_id.as_deref(), Some("copper:age"));
                    assert_eq!(pack_version.as_deref(), Some("0.1.0"));
                    assert_eq!(definition, Some(value));
                }
                other => panic!("expected content_definition, got {other:?}"),
            }
            match world.apply(&ClientCommand::ContentDefinition {
                kind: kind.to_string(),
                id: "copper:absent".to_string(),
            }) {
                ServerMessage::ContentDefinition {
                    found,
                    source,
                    name,
                    pack_id,
                    pack_version,
                    definition,
                    ..
                } => {
                    assert!(!found);
                    assert!(source.is_none());
                    assert!(name.is_none());
                    assert!(pack_id.is_none());
                    assert!(pack_version.is_none());
                    assert!(definition.is_none());
                }
                other => panic!("expected missing content_definition, got {other:?}"),
            }
        }
        assert_eq!(
            core.definition_value("unknown", "copper:smelter_house"),
            None
        );
        assert_eq!(world.tick, tick);
        assert_eq!(world.checksum(), before);
    }

    #[test]
    fn content_definition_without_live_pack_is_not_found() {
        let mut world = ServerWorld::new(SEED);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        match world.apply(&ClientCommand::ContentDefinition {
            kind: "buildings".to_string(),
            id: "copper:smelter_house".to_string(),
        }) {
            ServerMessage::ContentDefinition {
                found,
                source,
                name,
                pack_id,
                pack_version,
                definition,
                ..
            } => {
                assert!(!found);
                assert!(source.is_none());
                assert!(name.is_none());
                assert!(pack_id.is_none());
                assert!(pack_version.is_none());
                assert!(definition.is_none());
            }
            other => panic!("expected content_definition, got {other:?}"),
        }
    }

    #[test]
    fn placement_accepts_live_pack_id_as_a_mod_provider() {
        let dir = PlacementTempDir::new("live-provider");
        let hash = write_content_package(&dir, "townsmith:liveprovider", &["mymod"], &[]);

        let mut legacy = placement_world(&dir);
        let legacy_before = placement_state(&legacy);
        let rejection = placement_rejection(&mut legacy, &hash);
        assert_eq!(
            rejection.0,
            crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY
        );
        assert_eq!(placement_state(&legacy), legacy_before);

        let mut live = placement_world(&dir);
        live.content = Some(crate::save::ContentIdentity {
            pack_id: "mymod".to_string(),
            pack_version: "0.1.0".to_string(),
            documents_checksum: format!("blake3:{}", "0".repeat(64)),
        });
        let result = live.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _tick, _placement_sum, _world_sum) = expect_placement_result(&result);
        assert!(view.id >= 1);
    }

    #[test]
    fn placement_with_a_registry_keeps_the_missing_dependency_message_and_state() {
        let dir = PlacementTempDir::new("registry-missing");
        let hash = write_content_package(&dir, "townsmith:registrymissing", &["absentmod"], &[]);

        let mut legacy = placement_world(&dir);
        legacy
            .set_active_content_ids(&["base", "mymod"])
            .expect("active ids");
        let legacy_before = placement_state(&legacy);
        let legacy_rejection = placement_rejection(&mut legacy, &hash);
        assert_eq!(
            legacy_rejection.0,
            crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY
        );
        assert_eq!(placement_state(&legacy), legacy_before);

        let mut registry_world = placement_world(&dir);
        install_registry(
            &mut registry_world,
            &["base", "mymod"],
            vec![registry_entry("mymod", ContentRegistryKind::Mod)],
        );
        let registry_before = placement_state(&registry_world);
        let registry_rejection = placement_rejection(&mut registry_world, &hash);
        assert_eq!(
            registry_rejection, legacy_rejection,
            "the message shape is identical with and without a registry"
        );
        assert_eq!(
            placement_state(&registry_world),
            registry_before,
            "rejection mutates nothing"
        );

        // The server text is still the deterministic legacy issue list.
        let path = library_package_path(&dir, &hash);
        let legacy_error =
            load_tsbp_with_dependency_issues(&path, &["base", "mymod"]).expect_err("missing");
        let issue = legacy_error.issues.first().expect("one issue");
        assert_eq!(
            registry_rejection.1,
            format!(
                "blueprint package {hash} requires missing content: {} ({})",
                issue.id,
                issue.reason.as_str()
            )
        );
    }

    #[test]
    fn placement_with_a_registry_rejects_an_active_id_absent_from_the_registry() {
        let dir = PlacementTempDir::new("registry-unknown");
        let hash = write_content_package(&dir, "townsmith:registryunknown", &["othermod"], &[]);
        let mut world = placement_world(&dir);
        // `othermod` is active but has no registry entry, so the provider
        // cannot satisfy it and the id stays rejected.
        install_registry(
            &mut world,
            &["base", "mymod", "othermod"],
            vec![registry_entry("mymod", ContentRegistryKind::Mod)],
        );
        assert_eq!(
            world
                .active_content_registry
                .as_ref()
                .expect("registry")
                .ids
                .iter()
                .map(|entry| entry.id.as_str())
                .collect::<Vec<_>>(),
            vec!["mymod"],
            "the registry is filtered to the active ids"
        );
        let before = placement_state(&world);

        let (code, message) = placement_rejection(&mut world, &hash);
        assert_eq!(code, crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY);
        assert!(message.contains("othermod (missing mod)"), "{message}");
        assert_eq!(placement_state(&world), before, "rejection mutates nothing");
    }

    #[test]
    fn placement_with_a_registry_rejects_an_ambiguous_hand_built_registry() {
        let dir = PlacementTempDir::new("registry-ambiguous");
        let hash = write_content_package(&dir, "townsmith:registryambiguous", &["mymod"], &[]);
        let mut world = placement_world(&dir);
        world
            .set_active_content_ids(&["base", "mymod"])
            .expect("active ids");
        let mut first = registry_entry("mymod", ContentRegistryKind::Mod);
        first.namespace = None;
        let mut second = registry_entry("mymod", ContentRegistryKind::Mod);
        second.namespace = None;
        // A hand-built manifest bypasses `set_active_content_registry`, so the
        // duplicate claims reach placement exactly as a corrupt in-process
        // registry would.
        world.active_content_registry = Some(ContentRegistryManifest {
            format_version: CONTENT_REGISTRY_FORMAT_VERSION,
            ids: vec![first, second],
        });
        let before = placement_state(&world);

        let (code, message) = placement_rejection(&mut world, &hash);
        assert_eq!(code, crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY);
        assert!(message.contains("mymod (missing mod)"), "{message}");
        assert_eq!(placement_state(&world), before, "rejection mutates nothing");
    }

    #[test]
    fn placement_without_a_registry_keeps_the_legacy_kind_agnostic_rules() {
        let dir = PlacementTempDir::new("legacy-kind");
        let pack = write_content_package(&dir, "townsmith:legacypack", &[], &["mymod:pack"]);

        let mut world = placement_world(&dir);
        world
            .set_active_content_ids(&["base", "mymod:pack"])
            .expect("active ids");
        let before = placement_state(&world);
        let (code, message) = placement_rejection(&mut world, &pack);
        assert_eq!(code, crate::protocol::codes::BLUEPRINT_MISSING_DEPENDENCY);
        assert!(
            message.contains("mymod:pack (missing resource pack)"),
            "{message}"
        );
        assert_eq!(placement_state(&world), before, "rejection mutates nothing");

        // A declared mod still resolves against the short-form id list.
        let r#mod = write_content_package(&dir, "townsmith:legacymod", &["mymod"], &[]);
        let mut mod_world = placement_world(&dir);
        mod_world
            .set_active_content_ids(&["base", "mymod"])
            .expect("active ids");
        let placed = mod_world.apply(&place(&r#mod, 0.0, 0.0, 0));
        expect_placement_result(&placed);
    }

    #[test]
    fn active_content_registry_filters_to_the_active_ids() {
        let mut world = ServerWorld::new(SEED);
        install_registry(
            &mut world,
            &["base", "mymod"],
            vec![
                registry_entry("mymod", ContentRegistryKind::Mod),
                registry_entry("mymod:pack", ContentRegistryKind::ResourcePack),
                registry_entry("other", ContentRegistryKind::Mod),
            ],
        );
        let stored: Vec<&str> = world
            .active_content_registry
            .as_ref()
            .expect("registry")
            .ids
            .iter()
            .map(|entry| entry.id.as_str())
            .collect();
        assert_eq!(
            stored,
            vec!["mymod"],
            "entries are filtered to the active ids"
        );
        assert_eq!(
            world.active_content_ids,
            vec!["base".to_string(), "mymod".to_string()]
        );
    }

    #[test]
    fn active_content_registry_rejects_duplicates_kinds_and_bad_version_without_mutation() {
        let mut world = ServerWorld::new(SEED);
        install_registry(
            &mut world,
            &["base", "mymod"],
            vec![registry_entry("mymod", ContentRegistryKind::Mod)],
        );
        let registry_before = world.active_content_registry.clone();
        let state_before = placement_state(&world);

        let duplicate_id = ContentRegistryManifest {
            format_version: CONTENT_REGISTRY_FORMAT_VERSION,
            ids: vec![
                registry_entry("mymod", ContentRegistryKind::Mod),
                registry_entry("mymod", ContentRegistryKind::Mod),
            ],
        };
        let mut shared_namespace_first = registry_entry("alpha", ContentRegistryKind::Mod);
        shared_namespace_first.namespace = Some("shared".to_string());
        let mut shared_namespace_second = registry_entry("beta", ContentRegistryKind::Mod);
        shared_namespace_second.namespace = Some("shared".to_string());
        let duplicate_namespace = ContentRegistryManifest {
            format_version: CONTENT_REGISTRY_FORMAT_VERSION,
            ids: vec![shared_namespace_first, shared_namespace_second],
        };
        let mut mod_claim = registry_entry("mymod", ContentRegistryKind::Mod);
        mod_claim.namespace = None;
        let mut pack_claim = registry_entry("mymod", ContentRegistryKind::ResourcePack);
        pack_claim.namespace = None;
        let cross_kind = ContentRegistryManifest {
            format_version: CONTENT_REGISTRY_FORMAT_VERSION,
            ids: vec![mod_claim, pack_claim],
        };
        let unsupported_version = ContentRegistryManifest {
            format_version: CONTENT_REGISTRY_FORMAT_VERSION + 1,
            ids: vec![registry_entry("mymod", ContentRegistryKind::Mod)],
        };
        let explicit_base = ContentRegistryManifest {
            format_version: CONTENT_REGISTRY_FORMAT_VERSION,
            ids: vec![registry_entry("base", ContentRegistryKind::Mod)],
        };
        let mut malformed_checksum = registry_entry("mymod", ContentRegistryKind::Mod);
        malformed_checksum.checksum = Some("blake3:not-hex".to_string());
        let mut missing_checksum = registry_entry("mymod", ContentRegistryKind::Mod);
        missing_checksum.checksum = None;
        let bad_checksums = [
            ContentRegistryManifest {
                format_version: CONTENT_REGISTRY_FORMAT_VERSION,
                ids: vec![malformed_checksum],
            },
            ContentRegistryManifest {
                format_version: CONTENT_REGISTRY_FORMAT_VERSION,
                ids: vec![missing_checksum],
            },
        ];

        let mut invalid = vec![
            ("duplicate id", duplicate_id),
            ("duplicate namespace", duplicate_namespace),
            ("cross kind", cross_kind),
            ("version 2", unsupported_version),
            ("explicit base", explicit_base),
        ];
        invalid.extend(
            bad_checksums
                .into_iter()
                .map(|manifest| ("bad checksum", manifest)),
        );

        for (label, manifest) in invalid {
            let error = world
                .set_active_content_registry(manifest)
                .expect_err(label);
            assert_eq!(
                error.code,
                crate::protocol::codes::CONTENT_INVALID_REGISTRY,
                "{label}"
            );
            assert_eq!(
                world.active_content_registry, registry_before,
                "{label} leaves the previous registry unchanged"
            );
            assert_eq!(
                placement_state(&world),
                state_before,
                "{label} mutates nothing"
            );
        }
    }

    #[test]
    fn active_content_registry_keeps_mod_and_pack_kinds_and_provides_kind_agrees() {
        let dir = PlacementTempDir::new("registry-both-kinds");
        let r#mod = write_content_package(&dir, "townsmith:bothmod", &["mymod"], &[]);
        let pack = write_content_package(&dir, "townsmith:bothpack", &[], &["mymod:pack"]);
        let mut world = placement_world(&dir);
        install_registry(
            &mut world,
            &["base", "mymod", "mymod:pack"],
            vec![
                registry_entry("mymod", ContentRegistryKind::Mod),
                registry_entry("mymod:pack", ContentRegistryKind::ResourcePack),
            ],
        );
        let registry = world.active_content_registry.as_ref().expect("registry");
        let stored: Vec<(&str, ContentRegistryKind)> = registry
            .ids
            .iter()
            .map(|entry| (entry.id.as_str(), entry.kind))
            .collect();
        assert_eq!(
            stored,
            vec![
                ("mymod", ContentRegistryKind::Mod),
                ("mymod:pack", ContentRegistryKind::ResourcePack),
            ],
            "both kinds are retained"
        );

        assert!(registry.provides_kind("mymod", ContentRegistryKind::Mod));
        assert!(!registry.provides_kind("mymod", ContentRegistryKind::ResourcePack));
        assert!(registry.provides_kind("mymod:pack", ContentRegistryKind::ResourcePack));
        assert!(!registry.provides_kind("mymod:pack", ContentRegistryKind::Mod));
        assert!(registry.provides_kind("base", ContentRegistryKind::Mod));
        assert!(registry.provides_kind("base", ContentRegistryKind::ResourcePack));
        assert!(!registry.provides_kind("absent", ContentRegistryKind::Mod));

        let placed_mod = world.apply(&place(&r#mod, 0.0, 0.0, 0));
        expect_placement_result(&placed_mod);
        let placed_pack = world.apply(&place(&pack, 8.0, 0.0, 0));
        expect_placement_result(&placed_pack);
        assert_eq!(
            world
                .placements
                .as_ref()
                .map_or(0, |store| store.placements.len()),
            2,
            "a matching registry accepts both dependency kinds"
        );
    }

    #[test]
    fn active_content_registry_absent_is_none_and_placement_is_legacy() {
        let dir = PlacementTempDir::new("registry-absent");
        let hash = write_content_package(&dir, "townsmith:absentmod", &["mymod"], &[]);
        let mut world = placement_world(&dir);
        assert!(
            world.active_content_registry.is_none(),
            "a world starts without a registry"
        );
        world
            .set_active_content_ids(&["base", "mymod"])
            .expect("active ids");
        assert!(world.active_content_registry.is_none());

        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        expect_placement_result(&placed);
    }

    #[test]
    fn active_content_registry_is_process_only() {
        let mut world = ServerWorld::new(SEED);
        let checksum = world.checksum();
        install_registry(
            &mut world,
            &["base", "mymod", "mymod:pack"],
            vec![
                registry_entry("mymod", ContentRegistryKind::Mod),
                registry_entry("mymod:pack", ContentRegistryKind::ResourcePack),
            ],
        );
        assert_eq!(world.checksum(), checksum, "installing is not checksummed");

        let save = world.to_save_json_pretty().expect("save json");
        assert!(
            !save.contains("active_content_registry")
                && !save.contains("content_registry")
                && !save.contains("resource_pack")
                && !save.contains("mymod"),
            "the registry is not a save field"
        );
        let loaded = ServerWorld::from_save_json(&save).expect("load");
        assert!(
            loaded.active_content_registry.is_none(),
            "a restored world starts without a registry"
        );
        assert_eq!(loaded.checksum(), checksum, "the checksum round-trips");
    }

    #[test]
    fn base_only_placement_keeps_the_authored_cost_and_checksum() {
        let dir = PlacementTempDir::new("base-pricing");
        let hash = write_priced_package(&dir, "townsmith:base_price", 1_000.0, 1, 5);

        let mut world = placement_world(&dir);
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _, _, _) = expect_placement_result(&placed);
        assert_eq!(view.material_cost, 1_000.0);
        let checksum = world.checksum();

        let save = world.to_save_json_pretty().expect("save json");
        let reloaded = ServerWorld::from_save_json(&save).expect("load");
        assert_eq!(
            reloaded.checksum(),
            checksum,
            "base-only checksum is stable"
        );
        assert_eq!(
            reloaded.placements.as_ref().expect("placements").placements[0].material_cost,
            1_000.0,
            "the authored package cost survives a base-only save"
        );
    }

    #[test]
    fn an_empty_runtime_registry_keeps_the_authored_cost() {
        let dir = PlacementTempDir::new("empty-pricing");
        let hash = write_priced_package(&dir, "townsmith:empty_price", 1_000.0, 1, 5);
        let mut world = placement_world(&dir);
        world.set_runtime_content(Some(std::sync::Arc::new(
            core_city::runtime_content::RuntimeContent::default(),
        )));
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _, _, _) = expect_placement_result(&placed);
        assert_eq!(view.material_cost, 1_000.0);
    }

    #[test]
    fn a_live_pack_overrides_a_forged_low_authored_cost() {
        let dir = PlacementTempDir::new("live-pricing");
        // The package claims a thousandth of a unit; the pack's first material
        // (copper:copper_ingot) costs 0.3 per litre and the volume has 1,000 L.
        let hash = write_priced_package(&dir, "townsmith:forged_price", 0.001, 1, 1_000);
        let mut world = placement_world(&dir);
        world.set_runtime_content(Some(live_runtime_content()));

        let starting_balance = world.economy.balance;
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _, _, _) = expect_placement_result(&placed);
        assert_eq!(
            view.material_cost, 300.0,
            "the server recomputes 1,000 × 0.3"
        );
        assert_ne!(
            view.material_cost, 0.001,
            "the forged authored cost is never charged"
        );
        let expected = first_construction_payment(300.0);
        assert!((starting_balance - world.economy.balance - expected).abs() < 1e-9);

        let checksum = world.checksum();
        let save = world.to_save_json_pretty().expect("save json");
        let reloaded = ServerWorld::from_save_json(&save).expect("load");
        assert_eq!(reloaded.checksum(), checksum, "derived cost round-trips");
        assert_eq!(
            reloaded.placements.as_ref().expect("placements").placements[0].material_cost,
            300.0,
            "the saved placement keeps the derived cost"
        );
    }

    #[test]
    fn a_live_pack_rejects_an_unpriced_blueprint_material() {
        let dir = PlacementTempDir::new("live-unpriced");
        let hash = write_priced_package(&dir, "townsmith:unpriced", 1_000.0, 9, 1);
        let mut world = placement_world(&dir);
        world.set_runtime_content(Some(live_runtime_content()));

        let (code, message) = placement_rejection(&mut world, &hash);
        assert_eq!(code, crate::protocol::codes::PLACEMENT_PACKAGE_INVALID);
        assert!(
            message.contains("unpriced material:9"),
            "the rejection names the unpriced material: {message}"
        );
        assert!(
            world
                .placements
                .as_ref()
                .is_none_or(|store| store.placements.is_empty()),
            "a rejected placement stores nothing"
        );
    }

    #[test]
    fn place_blueprint_requires_the_mayor_role() {
        assert_eq!(
            ClientRole::required_role("place_blueprint"),
            ClientRole::Mayor
        );
        assert_eq!(
            ClientRole::required_role_for(&place("blake3:00", 0.0, 0.0, 0)),
            ClientRole::Mayor
        );

        let mut world = ServerWorld::with_role(SEED, ClientRole::Viewer);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        let checksum = world.checksum();
        let message = world.apply(&place("blake3:00", 0.0, 0.0, 0));
        expect_reject(&message, codes::FORBIDDEN);
        assert_eq!(world.checksum(), checksum);
    }

    #[test]
    fn place_blueprint_is_rate_limited_and_audited() {
        let dir = PlacementTempDir::new("rate");
        let hash = write_test_package(&dir, "townsmith:rate", 1_000.0, None);
        let mut world = placement_world(&dir);

        let mut limited = false;
        for _ in 0..(RATE_BURST_CREDITS * 4) {
            match world.apply(&place(&hash, 0.0, 0.0, 0)) {
                ServerMessage::PlaceBlueprintResult { .. } => {
                    // The first command is accepted and every repeat is the
                    // idempotent success; both consume a credit.
                }
                ServerMessage::Reject { code, .. } if code == codes::RATE_LIMITED => {
                    limited = true;
                    break;
                }
                other => panic!("unexpected response {other:?}"),
            }
        }
        assert!(limited, "placement must consume the shared rate budget");
        let audit = world.audit_state();
        assert!(audit
            .iter()
            .any(|entry| entry.tag == "place_blueprint" && entry.code == AUDIT_ACCEPTED));
        assert!(audit
            .iter()
            .any(|entry| entry.tag == "place_blueprint" && entry.code == codes::RATE_LIMITED));
    }

    #[test]
    fn place_blueprint_rejects_without_a_configured_library() {
        let dir = PlacementTempDir::new("no-library");
        let hash = write_test_package(&dir, "townsmith:no_library", 1_000.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        let before = placement_state(&world);
        expect_reject(
            &world.apply(&place(&hash, 0.0, 0.0, 0)),
            protocol_codes::PLACEMENT_LIBRARY_UNAVAILABLE,
        );
        assert_eq!(placement_state(&world), before);
        assert!(world.placements.is_none() && world.construction.is_none());

        // The same world still rejects after the library is cleared again.
        world.set_blueprint_library(dir.library()).expect("library");
        world.clear_blueprint_library();
        expect_reject(
            &world.apply(&place(&hash, 0.0, 0.0, 0)),
            protocol_codes::PLACEMENT_LIBRARY_UNAVAILABLE,
        );
        assert_eq!(placement_state(&world), before);
    }

    #[test]
    fn place_blueprint_rejects_invalid_hashes_and_missing_packages() {
        let dir = PlacementTempDir::new("hash");
        write_test_package(&dir, "townsmith:hash", 1_000.0, None);
        let mut world = placement_world(&dir);
        let before = placement_state(&world);

        let uppercase = "AB".repeat(32);
        for bad in ["", "nope", "blake3:abc", uppercase.as_str()] {
            expect_reject(
                &world.apply(&place(bad, 0.0, 0.0, 0)),
                protocol_codes::PLACEMENT_HASH_INVALID,
            );
        }
        let missing = format!("blake3:{}", "a".repeat(64));
        expect_reject(
            &world.apply(&place(&missing, 0.0, 0.0, 0)),
            protocol_codes::PLACEMENT_PACKAGE_MISSING,
        );
        assert_eq!(placement_state(&world), before);
    }

    #[test]
    fn place_blueprint_rejects_a_corrupt_stored_package() {
        let dir = PlacementTempDir::new("corrupt");
        let hash = write_test_package(&dir, "townsmith:corrupt", 1_000.0, None);
        let hex = hash.strip_prefix("blake3:").expect("canonical hash");
        let stored = dir.library().join(&hex[..2]).join(format!("{hex}.tsbp"));
        std::fs::write(&stored, b"not a package").expect("corrupt package");
        let mut world = placement_world(&dir);
        let before = placement_state(&world);
        expect_reject(
            &world.apply(&place(&hash, 0.0, 0.0, 0)),
            protocol_codes::PLACEMENT_PACKAGE_INVALID,
        );
        assert_eq!(placement_state(&world), before);
    }

    #[test]
    fn place_blueprint_applies_the_district_policy_gate() {
        let dir = PlacementTempDir::new("policy");
        let hash = write_test_package(&dir, "townsmith:policy", 1_000.0, None);
        let mut world = placement_world(&dir);
        let mut policies = DistrictPolicyStore::new(SEED);
        policies
            .create(&DistrictPolicyRequest {
                name: "No Build".to_string(),
                center: [0.0, 0.0],
                radius_m: 16.0,
                tax_multiplier: 1.0,
                service_funding: 1.0,
                construction_allowed: false,
                blueprint_allowlist: BTreeSet::new(),
            })
            .expect("policy");
        world.set_policy_registry(policies).expect("registry");
        let before = placement_state(&world);

        match world.apply(&place(&hash, 0.0, 0.0, 0)) {
            ServerMessage::Reject { code, message } => {
                assert_eq!(code, protocol_codes::PLACEMENT_POLICY_DENIED);
                assert!(message.contains("policy_construction_disabled"));
            }
            other => panic!("expected policy denial, got {other:?}"),
        }
        assert_eq!(placement_state(&world), before);

        // The same place outside the denying circle succeeds.
        assert!(matches!(
            world.apply(&place(&hash, 64.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
    }

    #[test]
    fn place_blueprint_rejects_a_foreign_seed_policy_registry() {
        let dir = PlacementTempDir::new("foreign-policy");
        let hash = write_test_package(&dir, "townsmith:foreign", 1_000.0, None);
        let mut world = placement_world(&dir);
        let before = placement_state(&world);
        let error = world
            .set_policy_registry(DistrictPolicyStore::new(SEED + 1))
            .expect_err("foreign registry");
        assert!(error.to_string().contains("does not match"));
        assert!(world.policies.is_none());
        assert_eq!(placement_state(&world), before);
        // A neutral world still places.
        assert!(matches!(
            world.apply(&place(&hash, 0.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
    }

    #[test]
    fn place_blueprint_rejects_a_structure_locked_by_age() {
        let dir = PlacementTempDir::new("age");
        let brick = StructureSpec::new(StructuralSystem::LoadBearingBrick, 1, 3.2, 0.0);
        let hash = write_test_package(&dir, "townsmith:brick", 1_000.0, Some(brick));
        let mut world = ServerWorld::with_population_and_role(SEED, 10, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");
        assert!(matches!(
            world.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        assert_eq!(
            core_city::progression::AgeState::from_population(u64::from(world.population)).age,
            core_city::progression::Age::Wood
        );
        let before = placement_state(&world);
        match world.apply(&place(&hash, 0.0, 0.0, 0)) {
            ServerMessage::Reject { code, message } => {
                assert_eq!(code, protocol_codes::PLACEMENT_AGE_LOCKED);
                assert!(message.contains("masonry age"));
            }
            other => panic!("expected age lock, got {other:?}"),
        }
        assert_eq!(placement_state(&world), before);

        // A late-age city unlocks the same package.
        let mut late = ServerWorld::with_population_and_role(SEED, 300, ClientRole::Mayor);
        late.set_blueprint_library(dir.library()).expect("library");
        assert!(matches!(
            late.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        assert!(matches!(
            late.apply(&place(&hash, 0.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
    }

    #[test]
    fn place_blueprint_rejects_out_of_range_and_bad_rotation() {
        let dir = PlacementTempDir::new("bounds");
        let hash = write_test_package(&dir, "townsmith:bounds", 1_000.0, None);
        let mut world = placement_world(&dir);
        let before = placement_state(&world);

        expect_reject(
            &world.apply(&place(&hash, 1_000_001.0, 0.0, 0)),
            protocol_codes::PLACEMENT_OUT_OF_RANGE,
        );
        expect_reject(
            &world.apply(&place(&hash, 0.0, f64::NEG_INFINITY, 0)),
            protocol_codes::PLACEMENT_OUT_OF_RANGE,
        );
        expect_reject(
            &world.apply(&place(&hash, 0.0, 0.0, 45)),
            protocol_codes::PLACEMENT_ROTATION_INVALID,
        );
        assert_eq!(placement_state(&world), before);
    }

    #[test]
    fn place_blueprint_rejects_overlap_and_insufficient_funds_without_mutation() {
        let dir = PlacementTempDir::new("overlap");
        let hash = write_test_package(&dir, "townsmith:overlap", 1_000.0, None);
        let mut world = placement_world(&dir);
        assert!(matches!(
            world.apply(&place(&hash, 0.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
        let after_first = placement_state(&world);

        match world.apply(&place(&hash, 2.0, 0.0, 0)) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, protocol_codes::PLACEMENT_OVERLAP)
            }
            other => panic!("expected overlap, got {other:?}"),
        }
        assert_eq!(placement_state(&world), after_first);

        let balance = world.economy.balance;
        world.economy.balance = 1.0;
        match world.apply(&place(&hash, 32.0, 0.0, 0)) {
            ServerMessage::Reject { code, .. } => {
                assert_eq!(code, protocol_codes::PLACEMENT_INSUFFICIENT_FUNDS)
            }
            other => panic!("expected insufficient funds, got {other:?}"),
        }
        world.economy.balance = balance;
        assert_eq!(placement_state(&world), after_first);
    }

    #[test]
    fn place_blueprint_charges_the_first_installment_and_creates_a_site() {
        let dir = PlacementTempDir::new("accept");
        let hash = write_test_package(&dir, "townsmith:accept", 1_000.0, None);
        let mut world = placement_world(&dir);
        let before = placement_state(&world);

        let message = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, tick, placement_checksum, world_checksum) = expect_placement_result(&message);
        assert_eq!(tick, 1);
        assert_eq!(view.id, 1);
        assert_eq!(view.blueprint_id, "townsmith:accept");
        assert_eq!(view.blueprint_hash, hash);
        assert_eq!(view.center, [0.0, 40.0, 0.0]);
        assert_eq!(view.rotation_deg, 0);
        assert_eq!(view.footprint_m, [3.2, 3.2]);
        assert_eq!(view.material_cost, 1_000.0);
        assert_eq!(view.solid_voxels, 1);
        assert_eq!(placement_checksum.len(), 16);
        assert_eq!(world_checksum, world.checksum());
        assert_ne!(world.checksum(), before.0);

        let installment = first_construction_payment(1_000.0);
        assert!((world.economy.balance - (STARTING_BALANCE - installment)).abs() < 1.0e-9);
        let placements = world.placements.as_ref().expect("placements");
        assert_eq!(placements.placements.len(), 1);
        let stored = &placements.placements[0];
        assert_eq!(stored.blueprint_path, placement_package_reference(&hash));
        assert!(!stored.blueprint_path.contains('/'));
        let construction = world.construction.as_ref().expect("construction");
        let site = construction.site(1).expect("site");
        assert!((site.cost_total - 1_000.0).abs() < 1.0e-9);
        assert!((site.cost_paid - installment).abs() < 1.0e-9);
        assert_eq!(site.phase, ConstructionPhase::Survey);
    }

    #[test]
    fn place_blueprint_is_idempotent_for_an_exact_repeat() {
        let dir = PlacementTempDir::new("idempotent");
        let hash = write_test_package(&dir, "townsmith:idempotent", 1_000.0, None);
        let mut world = placement_world(&dir);

        let first = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _, placement_checksum, world_checksum) = expect_placement_result(&first);
        let placement_id = view.id;
        let tick = world.tick;
        let balance = world.economy.balance;

        for _ in 0..3 {
            let repeat = world.apply(&place(&hash, 0.0, 0.0, 0));
            let (repeat_view, repeat_tick, repeat_placement, repeat_world) =
                expect_placement_result(&repeat);
            assert_eq!(repeat_view.id, placement_id);
            assert_eq!(repeat_tick, tick);
            assert_eq!(repeat_placement, placement_checksum);
            assert_eq!(repeat_world, world_checksum);
            assert_eq!(world.economy.balance, balance);
            assert_eq!(world.tick, tick);
            assert_eq!(world.placements.as_ref().unwrap().placements.len(), 1);
            assert_eq!(world.construction.as_ref().unwrap().site_count(), 1);
        }

        // A different centre is a new placement, not a duplicate.
        assert!(matches!(
            world.apply(&place(&hash, 16.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
        assert_eq!(world.placements.as_ref().unwrap().placements.len(), 2);
    }

    fn move_building(placement_id: u64, x: f64, z: f64, rotation: i32) -> ClientCommand {
        ClientCommand::MoveBuilding {
            placement_id,
            x,
            z,
            rotation,
        }
    }

    /// Mark one placement's construction site complete for tests that need a
    /// movable (completed) placement without simulating the build loop.
    fn complete_construction_site(world: &mut ServerWorld, placement_id: u64) {
        let site = world
            .construction
            .as_mut()
            .and_then(|store| store.site_mut(placement_id))
            .expect("construction site exists");
        site.phase = ConstructionPhase::Complete;
        site.phase_progress = 1.0;
        site.crew_required = 0;
        site.crew_assigned = 0;
        site.completed_at_s = Some(0.0);
    }

    fn expect_move_result(message: &ServerMessage) -> (&PlacementView, u64, &str, &str, f64) {
        match message {
            ServerMessage::MoveBuildingResult {
                tick,
                placement_id: _,
                blueprint_hash: _,
                placement_checksum,
                world_checksum,
                charge,
                placement,
            } => (
                placement,
                *tick,
                placement_checksum,
                world_checksum,
                *charge,
            ),
            other => panic!("expected move_building_result, got {other:?}"),
        }
    }

    #[test]
    fn move_building_relocates_without_charge_or_record_loss() {
        let dir = PlacementTempDir::new("move-basic");
        let hash = write_test_package(&dir, "townsmith:move_basic", 1_000.0, None);
        let mut world = placement_world(&dir);
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _, _, _) = expect_placement_result(&placed);
        let id = view.id;
        complete_construction_site(&mut world, id);
        {
            let store = world.placements.as_mut().expect("placements");
            let record = store
                .placements
                .iter_mut()
                .find(|placement| placement.id == id)
                .expect("placed record");
            record.condition = 0.45;
            record.condition_at_s = Some(120.0);
            record.upgrade_tier = 2;
        }
        let site_before = world
            .construction
            .as_ref()
            .and_then(|store| store.site(id))
            .cloned()
            .expect("site");
        let balance_before = world.economy.balance;
        let tick_before = world.tick;
        let checksum_before = world.checksum();
        let placement_checksum_before = format!(
            "{:016x}",
            world.placements.as_ref().expect("placements").checksum()
        );

        let moved_message = world.apply(&move_building(id, 64.0, 0.0, 90));
        let (moved, tick, placement_checksum, world_checksum, charge) =
            expect_move_result(&moved_message);
        assert_eq!(charge, 0.0);
        assert_eq!(tick, tick_before + 1);
        assert_eq!(moved.id, id);
        assert_eq!(moved.blueprint_hash, hash);
        assert_eq!(moved.blueprint_id, view.blueprint_id);
        assert_eq!(moved.name, view.name);
        assert_eq!(moved.center[0], 64.0);
        assert_eq!(moved.center[1], view.center[1]);
        assert_eq!(moved.center[2], 0.0);
        assert_eq!(moved.rotation_deg, 90);
        assert_eq!(moved.bounds_m, view.bounds_m);
        assert_eq!(moved.footprint_m, [view.bounds_m[2], view.bounds_m[0]]);
        assert_eq!(moved.material_cost, view.material_cost);
        assert_eq!(moved.resident_capacity, view.resident_capacity);
        assert_eq!(moved.job_slots, view.job_slots);
        assert_eq!(moved.solid_voxels, view.solid_voxels);
        assert_eq!(world.economy.balance, balance_before, "moves are free");
        assert_eq!(world.placement_edits.len(), 0);
        assert_eq!(
            world
                .construction
                .as_ref()
                .and_then(|store| store.site(id))
                .cloned(),
            Some(site_before),
            "the construction site is untouched"
        );
        let stored = world
            .placements
            .as_ref()
            .expect("placements")
            .placements
            .iter()
            .find(|placement| placement.id == id)
            .expect("moved record");
        assert_eq!(stored.blueprint_path, placement_package_reference(&hash));
        assert_eq!(stored.condition, 0.45);
        assert_eq!(stored.condition_at_s, Some(120.0));
        assert_eq!(stored.upgrade_tier, 2);
        assert_eq!(stored.structure, None);
        assert_eq!(
            placement_checksum,
            format!("{:016x}", world.placements.as_ref().unwrap().checksum())
        );
        assert_ne!(placement_checksum, placement_checksum_before);
        assert_eq!(world_checksum, world.checksum());
        assert_ne!(world.checksum(), checksum_before);

        // Round-trip the moved record through a save without changing shape.
        let saved = world.to_save_json_pretty().expect("save json");
        let loaded = ServerWorld::from_save_json(&saved).expect("load json");
        assert_eq!(loaded.checksum(), world.checksum());
        assert_eq!(loaded.placements, world.placements);
        assert_eq!(loaded.construction, world.construction);
        assert_eq!(loaded.economy, world.economy);
        let reloaded = loaded
            .placements
            .as_ref()
            .and_then(|store| store.placements.iter().find(|p| p.id == id))
            .expect("reloaded record");
        assert_eq!(reloaded.center[0], 64.0);
        assert_eq!(reloaded.center[2], 0.0);
        assert_eq!(reloaded.rotation_deg, 90);
        assert_eq!(reloaded.condition, 0.45);
        assert_eq!(reloaded.condition_at_s, Some(120.0));
    }

    #[test]
    fn move_building_is_idempotent_at_the_target() {
        let dir = PlacementTempDir::new("move-idempotent");
        let hash = write_test_package(&dir, "townsmith:move_idempotent", 1_000.0, None);
        let mut world = placement_world(&dir);
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, ..) = expect_placement_result(&placed);
        let id = view.id;
        complete_construction_site(&mut world, id);

        let first = world.apply(&move_building(id, 64.0, 0.0, 90));
        let (_, tick, placement_checksum, world_checksum, _) = expect_move_result(&first);
        let balance = world.economy.balance;
        for rotation in [90, 90, -270, 450] {
            let repeat = world.apply(&move_building(id, 64.0, 0.0, rotation));
            let (repeat_view, repeat_tick, repeat_placement, repeat_world, repeat_charge) =
                expect_move_result(&repeat);
            assert_eq!(repeat_view.id, id);
            assert_eq!(repeat_view.center[0], 64.0);
            assert_eq!(repeat_view.rotation_deg, 90);
            assert_eq!(repeat_charge, 0.0);
            assert_eq!(repeat_tick, tick, "a no-op move must not advance tick");
            assert_eq!(repeat_placement, placement_checksum);
            assert_eq!(repeat_world, world_checksum);
            assert_eq!(world.tick, tick);
            assert_eq!(world.economy.balance, balance);
            assert_eq!(world.checksum(), world_checksum);
        }
    }

    #[test]
    fn move_building_refuses_open_construction_site_without_mutation() {
        let dir = PlacementTempDir::new("move-incomplete");
        let hash = write_test_package(&dir, "townsmith:move_incomplete", 1_000.0, None);
        let mut world = placement_world(&dir);
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, ..) = expect_placement_result(&placed);
        let id = view.id;
        assert_eq!(
            world
                .construction
                .as_ref()
                .and_then(|store| store.site(id))
                .map(|site| site.phase),
            Some(ConstructionPhase::Survey)
        );
        // A denying destination policy must not mask the completion refusal.
        let mut policies = DistrictPolicyStore::new(SEED);
        policies
            .create(&DistrictPolicyRequest {
                name: "No Move".to_string(),
                center: [256.0, 0.0],
                radius_m: 32.0,
                tax_multiplier: 1.0,
                service_funding: 1.0,
                construction_allowed: false,
                blueprint_allowlist: BTreeSet::new(),
            })
            .expect("policy");
        world.set_policy_registry(policies).expect("registry");

        let before = placement_state(&world);
        let rejected = world.apply(&move_building(id, 64.0, 0.0, 0));
        assert_eq!(
            rejection_code(&rejected),
            protocol_codes::MOVE_NOT_COMPLETED,
            "an open site must refuse with the stable code: {rejected:?}"
        );
        assert_eq!(placement_state(&world), before);
        let stored = world
            .placements
            .as_ref()
            .and_then(|store| store.placements.iter().find(|p| p.id == id))
            .expect("stored placement");
        assert_eq!(stored.center[0], 0.0);
        assert_eq!(stored.rotation_deg, 0);
        let audit = world.audit_state();
        let last = audit.last().expect("move audit entry");
        assert_eq!(last.tag, "move_building");
        assert_eq!(last.code, protocol_codes::MOVE_NOT_COMPLETED);
        assert!(!last.accepted());
        assert!(!audit
            .iter()
            .any(|entry| entry.tag == "move_building" && entry.code == AUDIT_ACCEPTED));

        // The gate runs before destination policy.
        let policy_probe = world.apply(&move_building(id, 256.0, 0.0, 0));
        assert_eq!(
            rejection_code(&policy_probe),
            protocol_codes::MOVE_NOT_COMPLETED
        );
        assert_eq!(placement_state(&world), before);

        // An exact no-op stays an idempotent success even while incomplete.
        let noop = world.apply(&move_building(id, 0.0, 0.0, 0));
        let (noop_view, noop_tick, noop_placement, noop_world, noop_charge) =
            expect_move_result(&noop);
        assert_eq!(noop_view.id, id);
        assert_eq!(noop_view.center[0], 0.0);
        assert_eq!(noop_view.rotation_deg, 0);
        assert_eq!(noop_tick, before.1);
        assert_eq!(noop_charge, 0.0);
        assert_eq!(noop_placement, format!("{:016x}", before.3));
        assert_eq!(noop_world, before.0);
        assert_eq!(placement_state(&world), before);

        // A completed site becomes movable and the site stays untouched.
        complete_construction_site(&mut world, id);
        let site_before = world
            .construction
            .as_ref()
            .and_then(|store| store.site(id))
            .cloned()
            .expect("site");
        let balance_before = world.economy.balance;
        let tick_before = world.tick;
        let moved = world.apply(&move_building(id, 128.0, 0.0, 90));
        let (moved_view, tick, placement_checksum, world_checksum, charge) =
            expect_move_result(&moved);
        assert_eq!(charge, 0.0);
        assert_eq!(tick, tick_before + 1);
        assert_eq!(moved_view.id, id);
        assert_eq!(moved_view.center[0], 128.0);
        assert_eq!(moved_view.center[2], 0.0);
        assert_eq!(moved_view.rotation_deg, 90);
        assert_eq!(moved_view.blueprint_hash, hash);
        assert_eq!(moved_view.blueprint_id, view.blueprint_id);
        assert_eq!(moved_view.name, view.name);
        assert_eq!(moved_view.material_cost, view.material_cost);
        assert_eq!(moved_view.resident_capacity, view.resident_capacity);
        assert_eq!(moved_view.job_slots, view.job_slots);
        assert_eq!(moved_view.solid_voxels, view.solid_voxels);
        assert_eq!(moved_view.footprint_m, [view.bounds_m[2], view.bounds_m[0]]);
        assert_eq!(world.economy.balance, balance_before);
        assert_eq!(
            world
                .construction
                .as_ref()
                .and_then(|store| store.site(id))
                .cloned(),
            Some(site_before)
        );
        assert_eq!(
            placement_checksum,
            format!("{:016x}", world.placements.as_ref().unwrap().checksum())
        );
        assert_eq!(world_checksum, world.checksum());
    }

    #[test]
    fn move_building_allows_no_site_placements_and_keeps_existing_gates() {
        let dir = PlacementTempDir::new("move-no-site");
        let hash = write_test_package(&dir, "townsmith:move_no_site", 1_000.0, None);
        let mut world = placement_world(&dir);
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, ..) = expect_placement_result(&placed);
        let id = view.id;

        // A placement with no matching construction-site entry stays movable.
        assert!(world
            .construction
            .as_mut()
            .expect("construction")
            .remove_site(id));
        let tick_before = world.tick;
        let balance_before = world.economy.balance;
        let moved = world.apply(&move_building(id, 64.0, 0.0, 0));
        let (moved_view, tick, _, _, charge) = expect_move_result(&moved);
        assert_eq!(charge, 0.0);
        assert_eq!(tick, tick_before + 1);
        assert_eq!(moved_view.center[0], 64.0);
        assert_eq!(world.economy.balance, balance_before);
        assert!(world.construction.as_ref().unwrap().site(id).is_none());

        // A world without a construction store also passes the gate.
        world.construction = None;
        let tick_before = world.tick;
        let moved = world.apply(&move_building(id, 128.0, 0.0, 0));
        let (moved_view, tick, _, _, charge) = expect_move_result(&moved);
        assert_eq!(charge, 0.0);
        assert_eq!(tick, tick_before + 1);
        assert_eq!(moved_view.center[0], 128.0);
        assert!(world.construction.is_none());

        // Placement, lock, role, and read-only behavior stay unchanged for a
        // no-site placement.
        let mut policies = DistrictPolicyStore::new(SEED);
        policies
            .create(&DistrictPolicyRequest {
                name: "No Move".to_string(),
                center: [256.0, 0.0],
                radius_m: 32.0,
                tax_multiplier: 1.0,
                service_funding: 1.0,
                construction_allowed: false,
                blueprint_allowlist: BTreeSet::new(),
            })
            .expect("policy");
        world.set_policy_registry(policies).expect("registry");
        let before = placement_state(&world);
        let denied = world.apply(&move_building(id, 256.0, 0.0, 0));
        assert_eq!(
            rejection_code(&denied),
            protocol_codes::PLACEMENT_POLICY_DENIED
        );
        assert_eq!(placement_state(&world), before);

        world.set_content_read_only(true);
        let denied = world.apply(&move_building(id, 192.0, 0.0, 0));
        assert_eq!(rejection_code(&denied), protocol_codes::CONTENT_READ_ONLY);
        assert_eq!(placement_state(&world), before);
        world.set_content_read_only(false);

        world.set_role(ClientRole::Viewer);
        let denied = world.apply(&move_building(id, 192.0, 0.0, 0));
        assert_eq!(rejection_code(&denied), codes::FORBIDDEN);
        assert_eq!(placement_state(&world), before);
        world.set_role(ClientRole::Mayor);
    }

    #[test]
    fn move_building_rejects_unknown_invalid_overlap_and_policy_without_mutation() {
        let dir = PlacementTempDir::new("move-reject");
        let hash = write_test_package(&dir, "townsmith:move_reject", 1_000.0, None);
        let mut world = placement_world(&dir);
        let first = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (first_view, ..) = expect_placement_result(&first);
        let id = first_view.id;
        complete_construction_site(&mut world, id);
        assert!(matches!(
            world.apply(&place(&hash, 16.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
        let mut policies = DistrictPolicyStore::new(SEED);
        policies
            .create(&DistrictPolicyRequest {
                name: "No Move".to_string(),
                center: [256.0, 0.0],
                radius_m: 32.0,
                tax_multiplier: 1.0,
                service_funding: 1.0,
                construction_allowed: false,
                blueprint_allowlist: BTreeSet::new(),
            })
            .expect("policy");
        world.set_policy_registry(policies).expect("registry");
        let before = placement_state(&world);

        let cases = [
            (
                move_building(9_999, 64.0, 0.0, 0),
                protocol_codes::MOVE_UNKNOWN_PLACEMENT,
            ),
            (
                move_building(id, f64::NAN, 0.0, 0),
                protocol_codes::PLACEMENT_OUT_OF_RANGE,
            ),
            (
                move_building(id, 1_000_001.0, 0.0, 0),
                protocol_codes::PLACEMENT_OUT_OF_RANGE,
            ),
            (
                move_building(id, 64.0, 0.0, 45),
                protocol_codes::PLACEMENT_ROTATION_INVALID,
            ),
            (
                move_building(id, 16.0, 0.0, 0),
                protocol_codes::PLACEMENT_OVERLAP,
            ),
            (
                move_building(id, 256.0, 0.0, 0),
                protocol_codes::PLACEMENT_POLICY_DENIED,
            ),
        ];
        for (command, code) in cases {
            let rejected = world.apply(&command);
            assert_eq!(
                rejection_code(&rejected),
                code,
                "command {command:?} rejected with {rejected:?}"
            );
            assert_eq!(
                placement_state(&world),
                before,
                "rejection for {command:?} must not mutate"
            );
        }

        // A denied move is accepted once the policy no longer blocks it, with
        // zero charge even when the treasury is empty.
        world.economy.balance = 0.0;
        let accepted = world.apply(&move_building(id, 128.0, 0.0, 0));
        let (moved, ..) = expect_move_result(&accepted);
        assert_eq!(moved.center[0], 128.0);
        assert_eq!(world.economy.balance, 0.0, "an empty treasury is enough");
    }

    #[test]
    fn move_building_requires_mayor_and_honors_locks_and_settlement_build() {
        assert_eq!(
            ClientRole::required_role("move_building"),
            ClientRole::Mayor
        );
        assert_eq!(
            ClientRole::required_role_for(&move_building(1, 0.0, 0.0, 0)),
            ClientRole::Mayor
        );

        let dir = PlacementTempDir::new("move-auth");
        let hash = write_test_package(&dir, "townsmith:move_auth", 1_000.0, None);
        let mut world = placement_world(&dir);
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, ..) = expect_placement_result(&placed);
        let id = view.id;
        complete_construction_site(&mut world, id);

        // Viewer cannot move and nothing mutates.
        world.set_role(ClientRole::Viewer);
        let before = placement_state(&world);
        expect_reject(
            &world.apply(&move_building(id, 64.0, 0.0, 0)),
            codes::FORBIDDEN,
        );
        assert_eq!(placement_state(&world), before);
        world.set_role(ClientRole::Mayor);

        // The content-read-only freeze still refuses a completed move.
        world.set_content_read_only(true);
        let before = placement_state(&world);
        expect_reject(
            &world.apply(&move_building(id, 64.0, 0.0, 0)),
            protocol_codes::CONTENT_READ_ONLY,
        );
        assert_eq!(placement_state(&world), before);
        world.set_content_read_only(false);

        // Another player's live blueprint lock blocks the move.
        let alice = world.open_connection();
        assert!(matches!(
            world.apply_session(alice, &hello_named("alice")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let bob = world.open_connection();
        assert!(matches!(
            world.apply_session(bob, &hello_named("bob")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        assert!(matches!(
            world.apply_session(bob, &lock_command(&hash)).as_slice(),
            [ServerMessage::BlueprintLockResult { .. }]
        ));
        let before = placement_state(&world);
        let denied = world.apply_session(alice, &move_building(id, 64.0, 0.0, 0));
        assert_eq!(rejection_code(&denied[0]), protocol_codes::BLUEPRINT_LOCKED);
        assert_eq!(placement_state(&world), before);

        // An Admin bypasses the lock.
        world.set_session_role(alice, ClientRole::Admin);
        let unlocked = world.apply_session(alice, &move_building(id, 64.0, 0.0, 0));
        let (moved, ..) = expect_move_result(&unlocked[0]);
        assert_eq!(moved.center[0], 64.0);

        // D-033 settlement build permission blocks moving into an unowned
        // settlement without mutating the placement.
        assert!(matches!(
            world.apply_session(bob, &unlock_command(&hash)).as_slice(),
            [ServerMessage::BlueprintUnlockResult { .. }]
        ));
        seed_settlement(&mut world, None, "Unowned", [32, 0], 32);
        world.set_session_role(alice, ClientRole::Mayor);
        let before = placement_state(&world);
        let denied = world.apply_session(alice, &move_building(id, 32.0, 0.0, 0));
        assert_eq!(rejection_code(&denied[0]), codes::SETTLEMENT_UNOWNED);
        assert_eq!(placement_state(&world), before);
    }

    #[test]
    fn move_building_is_rate_limited_and_audited() {
        let dir = PlacementTempDir::new("move-rate");
        let hash = write_test_package(&dir, "townsmith:move_rate", 1_000.0, None);
        let mut world = placement_world(&dir);
        let placed = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, ..) = expect_placement_result(&placed);
        let id = view.id;
        complete_construction_site(&mut world, id);

        let mut limited = false;
        for _ in 0..(RATE_BURST_CREDITS * 4) {
            match world.apply(&move_building(id, 0.0, 0.0, 0)) {
                ServerMessage::MoveBuildingResult { .. } => {}
                ServerMessage::Reject { code, .. } if code == codes::RATE_LIMITED => {
                    limited = true;
                    break;
                }
                other => panic!("unexpected response {other:?}"),
            }
        }
        assert!(limited, "moving must consume the shared rate budget");
        let audit = world.audit_state();
        assert!(audit
            .iter()
            .any(|entry| entry.tag == "move_building" && entry.code == AUDIT_ACCEPTED));
        assert!(audit
            .iter()
            .any(|entry| entry.tag == "move_building" && entry.code == codes::RATE_LIMITED));
    }

    fn batch_requests(moves: &[(u64, f64, f64, i32)]) -> Vec<MoveBuildingRequest> {
        moves
            .iter()
            .map(|&(placement_id, x, z, rotation)| MoveBuildingRequest {
                placement_id,
                x,
                z,
                rotation,
            })
            .collect()
    }

    fn move_batch(moves: &[(u64, f64, f64, i32)]) -> ClientCommand {
        ClientCommand::MoveBuildings {
            moves: batch_requests(moves),
        }
    }

    fn expect_batch_move_result(
        message: &ServerMessage,
    ) -> (u64, bool, String, String, f64, Vec<MoveBuildingsEntry>) {
        match message {
            ServerMessage::MoveBuildingsResult {
                tick,
                changed,
                placement_checksum,
                world_checksum,
                charge,
                moves,
            } => (
                *tick,
                *changed,
                placement_checksum.clone(),
                world_checksum.clone(),
                *charge,
                moves.clone(),
            ),
            other => panic!("expected move_buildings_result, got {other:?}"),
        }
    }

    fn assert_batch_rejected(
        world: &mut ServerWorld,
        moves: Vec<MoveBuildingRequest>,
        expected: &str,
    ) {
        let before_state = placement_state(world);
        let before_sites = world.construction.clone();
        let before_audit = world.audit_len();
        let message = world.apply(&ClientCommand::MoveBuildings { moves });
        assert_eq!(
            rejection_code(&message),
            expected,
            "batch rejection expected {expected}, got {message:?}"
        );
        assert_eq!(
            placement_state(world),
            before_state,
            "rejected batch must not mutate placement/tick/economy state"
        );
        assert_eq!(
            world.construction, before_sites,
            "rejected batch must not mutate construction sites"
        );
        let audit = world.audit_state();
        assert_eq!(audit.len(), before_audit + 1);
        let last = audit.last().expect("reject audit entry");
        assert_eq!(last.tag, "move_buildings");
        assert_eq!(last.code, expected);
        assert!(!last.accepted());
    }

    #[test]
    fn move_buildings_relocates_all_entries_with_one_tick_and_persists() {
        let dir = PlacementTempDir::new("batch-basic");
        let hash = write_test_package(&dir, "townsmith:batch_basic", 1_000.0, None);
        let mut world = placement_world(&dir);
        let mut ids = Vec::new();
        for x in [0.0, 32.0, 64.0] {
            let placed = world.apply(&place(&hash, x, 0.0, 0));
            let (view, ..) = expect_placement_result(&placed);
            complete_construction_site(&mut world, view.id);
            ids.push(view.id);
        }
        let (id1, id2, id3) = (ids[0], ids[1], ids[2]);
        {
            let store = world.placements.as_mut().expect("placements");
            let record = store
                .placements
                .iter_mut()
                .find(|placement| placement.id == id1)
                .expect("first record");
            record.condition = 0.6;
            record.condition_at_s = Some(120.0);
            record.upgrade_tier = 1;
        }
        let sites_before = world.construction.clone();
        let balance_before = world.economy.balance;
        let tick_before = world.tick;
        let checksum_before = world.checksum();
        let audit_before = world.audit_len();
        let placement_checksum_before = world
            .placements
            .as_ref()
            .map(PlacementStore::checksum)
            .unwrap_or(0);
        let before_views: Vec<PlacementView> = world
            .placements
            .as_ref()
            .expect("placements")
            .placements
            .iter()
            .map(placement_view)
            .collect();

        let batch_moves = [
            (id1, 0.0, 64.0, 90),
            (id2, 32.0, 64.0, 0),
            (id3, 64.0, 64.0, 180),
        ];
        let batch = move_batch(&batch_moves);
        let message = world.apply(&batch);
        let (tick, changed, placement_checksum, world_checksum, charge, entries) =
            expect_batch_move_result(&message);
        assert_eq!(tick, tick_before + 1, "one tick for the whole batch");
        assert!(changed);
        assert_eq!(charge, 0.0);
        assert_eq!(
            placement_checksum,
            format!("{:016x}", world.placements.as_ref().unwrap().checksum())
        );
        assert_ne!(
            placement_checksum,
            format!("{placement_checksum_before:016x}")
        );
        assert_eq!(world_checksum, world.checksum());
        assert_ne!(world_checksum, checksum_before);
        assert_eq!(world.economy.balance, balance_before, "batch move is free");
        assert_eq!(world.construction, sites_before, "sites stay untouched");
        assert!(world.placement_edits.is_empty());
        assert_eq!(entries.len(), 3);
        for (entry, (expected_id, x, z, rotation)) in entries.iter().zip(batch_moves) {
            assert_eq!(entry.placement_id, expected_id);
            assert!(entry.changed);
            assert_eq!(entry.blueprint_hash, hash);
            assert_eq!(entry.placement.id, expected_id);
            assert_eq!(entry.placement.blueprint_hash, hash);
            assert_eq!(entry.placement.center[0], x as f32);
            assert_eq!(entry.placement.center[2], z as f32);
            assert_eq!(entry.placement.rotation_deg, rotation as u16);
            let original = before_views
                .iter()
                .find(|view| view.id == expected_id)
                .expect("original view");
            assert_eq!(entry.placement.name, original.name);
            assert_eq!(entry.placement.blueprint_id, original.blueprint_id);
            assert_eq!(entry.placement.bounds_m, original.bounds_m);
            assert_eq!(entry.placement.material_cost, original.material_cost);
            assert_eq!(
                entry.placement.resident_capacity,
                original.resident_capacity
            );
            assert_eq!(entry.placement.job_slots, original.job_slots);
            assert_eq!(entry.placement.solid_voxels, original.solid_voxels);
        }
        let stored = world
            .placements
            .as_ref()
            .expect("placements")
            .placements
            .iter()
            .find(|placement| placement.id == id1)
            .expect("moved record");
        assert_eq!(stored.condition, 0.6);
        assert_eq!(stored.condition_at_s, Some(120.0));
        assert_eq!(stored.upgrade_tier, 1);
        let audit = world.audit_state();
        assert_eq!(audit.len(), audit_before + 1, "one audit per batch");
        let last = audit.last().expect("batch audit entry");
        assert_eq!(last.tag, "move_buildings");
        assert_eq!(last.code, AUDIT_ACCEPTED);
        assert!(last.accepted());

        // An identical repeat is an all-no-op success: same tick/checksums,
        // changed=false, one accepted audit entry, one rate credit for the
        // whole three-entry batch.
        let repeat_state = placement_state(&world);
        let repeat_audit = world.audit_len();
        let credits_before = world.rate_credits();
        let repeat = world.apply(&batch);
        let (rtick, rchanged, rplacement, rworld, rcharge, rentries) =
            expect_batch_move_result(&repeat);
        assert_eq!(rtick, tick);
        assert!(!rchanged);
        assert_eq!(rplacement, placement_checksum);
        assert_eq!(rworld, world_checksum);
        assert_eq!(rcharge, 0.0);
        assert_eq!(rentries.len(), entries.len());
        for (repeat_entry, entry) in rentries.iter().zip(&entries) {
            assert!(!repeat_entry.changed);
            assert_eq!(repeat_entry.placement_id, entry.placement_id);
            assert_eq!(repeat_entry.blueprint_hash, entry.blueprint_hash);
            assert_eq!(repeat_entry.placement, entry.placement);
        }
        assert_eq!(placement_state(&world), repeat_state);
        let audit = world.audit_state();
        assert_eq!(audit.len(), repeat_audit + 1);
        let last = audit.last().expect("repeat audit entry");
        assert_eq!(last.tag, "move_buildings");
        assert_eq!(last.code, AUDIT_ACCEPTED);
        assert_eq!(
            world.rate_credits(),
            credits_before.saturating_sub(1),
            "one rate credit per batch, not per entry"
        );

        // A mixed batch advances once and marks only the changed entry.
        let mixed = move_batch(&[
            (id2, 32.0, 64.0, 0),
            (id1, 0.0, 128.0, 90),
            (id3, 64.0, 64.0, 180),
        ]);
        let mixed_message = world.apply(&mixed);
        let (mtick, mchanged, _, _, mcharge, mentries) = expect_batch_move_result(&mixed_message);
        assert_eq!(mtick, tick + 1);
        assert!(mchanged);
        assert_eq!(mcharge, 0.0);
        assert_eq!(
            mentries
                .iter()
                .map(|entry| entry.changed)
                .collect::<Vec<_>>(),
            vec![false, true, false]
        );
        assert_eq!(mentries[1].placement.center[2], 128.0);

        // Save/reload preserves the moved state and checksum; a loaded world
        // needs no blueprint library to relocate the stored records again.
        let saved = world.to_save_json_pretty().expect("save json");
        let mut loaded = ServerWorld::from_save_json(&saved).expect("load json");
        assert_eq!(loaded.checksum(), world.checksum());
        assert_eq!(loaded.placements, world.placements);
        assert_eq!(loaded.construction, world.construction);
        assert_eq!(loaded.economy, world.economy);
        assert!(matches!(
            loaded.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        let reload_batch = move_batch(&[(id1, 0.0, 192.0, 0), (id3, 64.0, 128.0, 90)]);
        let reload_message = loaded.apply(&reload_batch);
        let (reload_tick, reload_changed, _, reload_world_checksum, reload_charge, reload_entries) =
            expect_batch_move_result(&reload_message);
        assert!(reload_changed);
        assert_eq!(reload_charge, 0.0);
        assert_eq!(reload_tick, loaded.tick);
        assert_eq!(reload_world_checksum, loaded.checksum());
        assert_eq!(reload_entries[0].placement.center[2], 192.0);
        assert_eq!(reload_entries[1].placement.center[2], 128.0);
    }

    #[test]
    fn move_buildings_rejects_every_invalid_batch_atomically() {
        let dir = PlacementTempDir::new("batch-reject");
        let hash = write_test_package(&dir, "townsmith:batch_reject", 1_000.0, None);
        let mut world = placement_world(&dir);
        let mut ids = Vec::new();
        for x in [0.0, 32.0, 64.0, 96.0] {
            let placed = world.apply(&place(&hash, x, 0.0, 0));
            let (view, ..) = expect_placement_result(&placed);
            ids.push(view.id);
        }
        let (id1, id2, id3, id4) = (ids[0], ids[1], ids[2], ids[3]);
        for id in [id1, id2, id3] {
            complete_construction_site(&mut world, id);
        }
        // id4 keeps its open Survey site.

        assert_batch_rejected(&mut world, Vec::new(), protocol_codes::MOVE_BATCH_EMPTY);
        let too_many: Vec<MoveBuildingRequest> = (1..=65u64)
            .map(|id| MoveBuildingRequest {
                placement_id: id,
                x: id as f64 * 16.0,
                z: 0.0,
                rotation: 0,
            })
            .collect();
        assert_batch_rejected(&mut world, too_many, protocol_codes::MOVE_BATCH_TOO_LARGE);
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (id1, 0.0, 80.0, 0)]),
            protocol_codes::MOVE_BATCH_DUPLICATE_PLACEMENT,
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (id2, f64::NAN, 0.0, 0)]),
            protocol_codes::PLACEMENT_OUT_OF_RANGE,
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (id2, 32.0, 64.0, 45)]),
            protocol_codes::PLACEMENT_ROTATION_INVALID,
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (9_999, 0.0, 0.0, 0)]),
            protocol_codes::MOVE_UNKNOWN_PLACEMENT,
        );
        // A second-entry incomplete site rolls the first completed move back.
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (id4, 96.0, 64.0, 0)]),
            protocol_codes::MOVE_NOT_COMPLETED,
        );

        let mut policies = DistrictPolicyStore::new(SEED);
        policies
            .create(&DistrictPolicyRequest {
                name: "No Batch Move".to_string(),
                center: [512.0, 0.0],
                radius_m: 64.0,
                tax_multiplier: 1.0,
                service_funding: 1.0,
                construction_allowed: false,
                blueprint_allowlist: BTreeSet::new(),
            })
            .expect("policy");
        world.set_policy_registry(policies).expect("registry");
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (id2, 512.0, 0.0, 0)]),
            protocol_codes::PLACEMENT_POLICY_DENIED,
        );

        // Overlap with a stationary placement, same-destination collision,
        // partial overlap between two batch entries, and overlap with a no-op
        // entry all refuse the whole batch without mutation.
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (id2, 64.0, 0.0, 0)]),
            protocol_codes::PLACEMENT_OVERLAP,
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 128.0, 0.0, 0), (id2, 128.0, 0.0, 0)]),
            protocol_codes::PLACEMENT_OVERLAP,
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 160.0, 0.0, 0), (id2, 160.1, 0.0, 0)]),
            protocol_codes::PLACEMENT_OVERLAP,
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id4, 96.0, 0.0, 0), (id1, 96.0, 0.0, 0)]),
            protocol_codes::PLACEMENT_OVERLAP,
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 32.0, 0.0, 0), (id2, 32.1, 0.0, 0)]),
            protocol_codes::PLACEMENT_OVERLAP,
        );
    }

    #[test]
    fn move_buildings_validates_final_state_for_swaps_chains_and_paused_edits() {
        let dir = PlacementTempDir::new("batch-final-state");
        let hash = write_test_package(&dir, "townsmith:batch_final", 1_000.0, None);
        let mut world = placement_world(&dir);
        let mut ids = Vec::new();
        for x in [0.0, 32.0, 64.0] {
            let placed = world.apply(&place(&hash, x, 0.0, 0));
            let (view, ..) = expect_placement_result(&placed);
            complete_construction_site(&mut world, view.id);
            ids.push(view.id);
        }
        let (id1, id2, id3) = (ids[0], ids[1], ids[2]);

        // Swap two placements simultaneously: neither intermediate state is
        // valid on its own, but the final footprints do not overlap.
        let tick_before = world.tick;
        let swap = world.apply(&move_batch(&[(id1, 32.0, 0.0, 0), (id2, 0.0, 0.0, 0)]));
        let (tick, changed, _, _, charge, entries) = expect_batch_move_result(&swap);
        assert!(changed);
        assert_eq!(charge, 0.0);
        assert_eq!(tick, tick_before + 1);
        assert_eq!(entries[0].placement.center[0], 32.0);
        assert_eq!(entries[1].placement.center[0], 0.0);

        // A chain moving onto another entry's origin is accepted when the
        // origin vacates and the final footprints stay disjoint.
        let chain = world.apply(&move_batch(&[(id1, 64.0, 0.0, 0), (id3, 96.0, 0.0, 0)]));
        let (chain_tick, chain_changed, _, _, _, chain_entries) = expect_batch_move_result(&chain);
        assert!(chain_changed);
        assert_eq!(chain_tick, tick + 1);
        assert_eq!(
            chain_entries
                .iter()
                .map(|entry| (entry.placement_id, entry.placement.center[0]))
                .collect::<Vec<_>>(),
            vec![(id1, 64.0), (id3, 96.0)]
        );

        // Paused editing continues under D-021 and stays paused.
        world.paused = true;
        let paused = world.apply(&move_batch(&[(id2, 0.0, 64.0, 90)]));
        let (paused_tick, paused_changed, _, _, _, paused_entries) =
            expect_batch_move_result(&paused);
        assert!(paused_changed);
        assert_eq!(paused_tick, chain_tick + 1);
        assert_eq!(paused_entries[0].placement.center[2], 64.0);
        assert_eq!(paused_entries[0].placement.rotation_deg, 90);
        assert!(world.paused, "batch editing must not resume a paused world");
    }

    #[test]
    fn move_buildings_honors_role_lock_settlement_and_read_only_gates() {
        let dir = PlacementTempDir::new("batch-gates");
        let hash = write_test_package(&dir, "townsmith:batch_gates", 1_000.0, None);
        let mut world = placement_world(&dir);
        let first = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (first_view, ..) = expect_placement_result(&first);
        let id1 = first_view.id;
        complete_construction_site(&mut world, id1);
        let second = world.apply(&place(&hash, 32.0, 0.0, 0));
        let (second_view, ..) = expect_placement_result(&second);
        let id2 = second_view.id;
        complete_construction_site(&mut world, id2);

        world.set_role(ClientRole::Viewer);
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0)]),
            codes::FORBIDDEN,
        );
        world.set_role(ClientRole::Mayor);

        world.set_content_read_only(true);
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0)]),
            protocol_codes::CONTENT_READ_ONLY,
        );
        world.set_content_read_only(false);

        // Another player's live lock blocks the whole batch; Admin bypasses it.
        world.blueprint_locks.insert(
            hash.clone(),
            BlueprintLock {
                hash: hash.clone(),
                player_id: 9_999,
                player: "other".to_string(),
                tick: world.tick,
                expires_tick: world.tick + 100,
            },
        );
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 64.0, 0), (id2, 32.0, 64.0, 0)]),
            protocol_codes::BLUEPRINT_LOCKED,
        );
        world.set_role(ClientRole::Admin);
        let admin = world.apply(&move_batch(&[(id1, 0.0, 64.0, 0)]));
        let (_, changed, _, _, _, entries) = expect_batch_move_result(&admin);
        assert!(changed);
        assert_eq!(entries[0].placement.center[2], 64.0);
        world.set_role(ClientRole::Mayor);
        world.blueprint_locks.clear();

        // Destination and origin settlement build permission both gate the batch.
        seed_settlement(&mut world, None, "Batch Dest", [320, 0], 32);
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 320.0, 0.0, 0)]),
            codes::SETTLEMENT_UNOWNED,
        );
        seed_settlement(&mut world, None, "Batch Origin", [0, 64], 16);
        assert_batch_rejected(
            &mut world,
            batch_requests(&[(id1, 0.0, 128.0, 0)]),
            codes::SETTLEMENT_UNOWNED,
        );
    }

    #[test]
    fn move_buildings_allows_incomplete_noops_and_applies_completion_gate_per_entry() {
        let dir = PlacementTempDir::new("batch-incomplete-noop");
        let hash = write_test_package(&dir, "townsmith:batch_noop", 1_000.0, None);
        let mut world = placement_world(&dir);
        let first = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (first_view, ..) = expect_placement_result(&first);
        let id1 = first_view.id;
        complete_construction_site(&mut world, id1);
        let second = world.apply(&place(&hash, 32.0, 0.0, 0));
        let (second_view, ..) = expect_placement_result(&second);
        let open_id = second_view.id;

        // An exact no-op batch on an open site succeeds without tick change.
        let state_before = placement_state(&world);
        let noop = world.apply(&move_batch(&[(open_id, 32.0, 0.0, 0)]));
        let (tick, changed, _, _, charge, entries) = expect_batch_move_result(&noop);
        assert!(!changed);
        assert_eq!(charge, 0.0);
        assert_eq!(tick, state_before.1);
        assert!(!entries[0].changed);
        assert_eq!(placement_state(&world), state_before);

        // A completed move combined with an open-site no-op succeeds.
        let mixed = world.apply(&move_batch(&[(open_id, 32.0, 0.0, 0), (id1, 0.0, 64.0, 0)]));
        let (mixed_tick, mixed_changed, _, _, _, mixed_entries) = expect_batch_move_result(&mixed);
        assert!(mixed_changed);
        assert_eq!(mixed_tick, state_before.1 + 1);
        assert_eq!(
            mixed_entries
                .iter()
                .map(|entry| (entry.placement_id, entry.changed))
                .collect::<Vec<_>>(),
            vec![(open_id, false), (id1, true)]
        );

        // A no-site placement passes the completion gate too.
        assert!(world
            .construction
            .as_mut()
            .expect("construction")
            .remove_site(open_id));
        let no_site = world.apply(&move_batch(&[(open_id, 32.0, 64.0, 0)]));
        let (_, no_site_changed, _, _, _, no_site_entries) = expect_batch_move_result(&no_site);
        assert!(no_site_changed);
        assert_eq!(no_site_entries[0].placement.center[2], 64.0);
        assert!(world.construction.as_ref().unwrap().site(open_id).is_none());
    }

    #[test]
    fn move_buildings_is_rate_limited_once_per_batch_and_audited() {
        let dir = PlacementTempDir::new("batch-rate");
        let hash = write_test_package(&dir, "townsmith:batch_rate", 1_000.0, None);
        let mut world = placement_world(&dir);
        let mut ids = Vec::new();
        for x in [0.0, 32.0] {
            let placed = world.apply(&place(&hash, x, 0.0, 0));
            let (view, ..) = expect_placement_result(&placed);
            complete_construction_site(&mut world, view.id);
            ids.push(view.id);
        }
        let (id1, id2) = (ids[0], ids[1]);
        let batch_moves = [(id1, 0.0, 64.0, 0), (id2, 32.0, 64.0, 0)];
        let first = world.apply(&move_batch(&batch_moves));
        let (_, changed, _, _, _, _) = expect_batch_move_result(&first);
        assert!(changed);
        let audit_before = world.audit_len();
        let mut accepted_repeats = 0usize;
        let mut limited = false;
        for _ in 0..(RATE_BURST_CREDITS * 4) {
            match world.apply(&move_batch(&batch_moves)) {
                ServerMessage::MoveBuildingsResult { changed, .. } => {
                    assert!(!changed);
                    accepted_repeats += 1;
                }
                ServerMessage::Reject { code, .. } if code == codes::RATE_LIMITED => {
                    limited = true;
                    break;
                }
                other => panic!("unexpected response {other:?}"),
            }
        }
        assert!(
            limited,
            "repeated batches must consume the shared rate budget"
        );
        // One credit per two-entry batch allows at least the full 40-credit
        // burst (plus partial replenishment), not one credit per entry.
        assert!(
            accepted_repeats >= RATE_BURST_CREDITS as usize,
            "expected one credit per batch, accepted {accepted_repeats}"
        );
        let audit = world.audit_state();
        let new_entries: Vec<_> = audit
            .iter()
            .rev()
            .take(audit.len().saturating_sub(audit_before))
            .collect();
        assert_eq!(new_entries.len(), accepted_repeats + 1);
        assert!(new_entries
            .iter()
            .all(|entry| entry.tag == "move_buildings"));
        assert_eq!(new_entries[0].code, codes::RATE_LIMITED);
        assert!(new_entries[1..]
            .iter()
            .all(|entry| entry.code == AUDIT_ACCEPTED));
    }

    // ---- D-033 settlement build permission ----

    /// Hello one connection and return its stable player identity.
    fn register_actor(
        world: &mut ServerWorld,
        connection: u64,
        name: &str,
        role: ClientRole,
    ) -> PlayerId {
        world.set_session_role(connection, role);
        let messages = world.apply_session(connection, &hello_named(name));
        assert!(
            matches!(messages.first(), Some(ServerMessage::Welcome { .. })),
            "expected welcome for {name}, got {messages:?}"
        );
        world
            .players
            .find_by_display_name(name)
            .first()
            .map(|player| player.id)
            .expect("registered actor")
    }

    /// Seed one settlement, owned by `owner` or unowned when `None`.
    #[test]
    fn settlement_tax_is_neutral_without_a_rate() {
        let mut world = world_with_hello();
        seed_settlement(
            &mut world,
            Some(PlayerId::new(7).expect("player")),
            "Alpha",
            [0, 0],
            64,
        );
        world.advance_day(DAY_SECONDS);
        assert_eq!(world.economy.settlement_tax_collected(), 0.0);
        assert_eq!(world.economy.settlement_tax_pending(), 0.0);
    }

    #[test]
    fn settlement_tax_collects_once_per_whole_day() {
        let mut world = world_with_hello();
        let owner = PlayerId::new(7).expect("player");
        let id = seed_settlement(&mut world, Some(owner), "Alpha", [0, 0], 64);
        let mut store = world.settlements.take().expect("settlements");
        store.set_tax_rate(owner, id, 10).expect("tax");
        world.settlements = Some(store);
        world.advance_day(DAY_SECONDS);
        let first = world.economy.settlement_tax_collected();
        assert!(first > 0.0, "a taxed owned settlement collects");
        world.advance_day(DAY_SECONDS * 0.5);
        assert_eq!(
            world.economy.settlement_tax_collected(),
            first,
            "half a day carries"
        );
    }

    #[test]
    fn unowned_settlement_tax_is_neutral() {
        let mut world = world_with_hello();
        seed_settlement(&mut world, None, "Unowned", [0, 0], 64);
        world.advance_day(DAY_SECONDS);
        assert_eq!(world.economy.settlement_tax_collected(), 0.0);
        assert_eq!(world.economy.settlement_tax_pending(), 0.0);
    }

    fn seed_settlement(
        world: &mut ServerWorld,
        owner: Option<PlayerId>,
        name: &str,
        center: [i32; 2],
        radius_m: u32,
    ) -> u64 {
        let mut store = world
            .settlements
            .take()
            .unwrap_or_else(|| SettlementStore::new(SEED));
        let request = SettlementRequest {
            name: name.to_string(),
            owner: "settlement-label".to_string(),
            center,
            radius_m,
        };
        let settlement = match owner {
            Some(owner) => store.found_for_player(&request, owner),
            None => store.found(&request),
        }
        .expect("seed settlement");
        world.settlements = Some(store);
        settlement.id
    }

    /// Invite one member using the settlement's current revision.
    fn invite_actor(
        world: &mut ServerWorld,
        owner: PlayerId,
        settlement_id: u64,
        player: PlayerId,
        role: SettlementRole,
    ) {
        let revision = world
            .settlements
            .as_ref()
            .and_then(|store| store.get(settlement_id))
            .expect("settlement")
            .membership_revision;
        world
            .settlements
            .as_mut()
            .expect("settlement store")
            .invite(owner, settlement_id, player, role, revision)
            .expect("invite member");
    }

    fn settlement_checksum(world: &ServerWorld) -> Option<u64> {
        world.settlements.as_ref().map(SettlementStore::checksum)
    }

    fn last_audit_code(world: &ServerWorld) -> &'static str {
        world.audit_state().last().expect("audit entry").code
    }

    #[test]
    fn settlement_owner_places_inside_the_owned_settlement() {
        let dir = PlacementTempDir::new("settlement-owner");
        let hash = write_test_package(&dir, "townsmith:settlement_owner", 1_000.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");
        let owner = register_actor(&mut world, 1, "owner", ClientRole::Mayor);
        seed_settlement(&mut world, Some(owner), "Ownerstead", [0, 0], 64);

        let message = first_response(world.apply_session(1, &place(&hash, 12.0, -8.0, 0)));
        let (view, tick, _, _) = expect_placement_result(&message);
        assert_eq!(view.id, 1);
        assert_eq!(tick, 1);
        assert_eq!(view.center, [12.0, 40.0, -8.0]);
        assert_eq!(last_audit_code(&world), AUDIT_ACCEPTED);
    }

    fn found_settlement(name: &str, x: i32, z: i32, radius_m: u32) -> ClientCommand {
        ClientCommand::FoundSettlement {
            name: name.to_string(),
            x,
            z,
            radius_m,
        }
    }

    #[test]
    fn chat_seq_watermark_tracks_chat_and_appears_in_welcome_and_snapshots() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
        let checksum = world.checksum();
        let welcome_message = world.apply(&hello());
        assert!(
            matches!(welcome_message, ServerMessage::Welcome { chat_seq: 0, .. }),
            "fresh welcome should report watermark 0, got {welcome_message:?}"
        );
        assert!(matches!(
            world.snapshot(),
            ServerMessage::Snapshot { chat_seq: 0, .. }
        ));

        world.apply(&ClientCommand::Chat {
            text: "one".to_string(),
        });
        assert_eq!(world.chat_seq(), 1);
        assert!(matches!(
            world.snapshot(),
            ServerMessage::Snapshot { chat_seq: 1, .. }
        ));

        world.apply(&ClientCommand::Chat {
            text: "two".to_string(),
        });
        assert_eq!(world.chat_seq(), 2);
        assert!(matches!(
            welcome(&world, true),
            ServerMessage::Welcome {
                chat_seq: 2,
                resumed: true,
                ..
            }
        ));

        world.apply(&ClientCommand::Ping { nonce: 7 });
        let interest = world.apply_all(&ClientCommand::SetInterest {
            center_x: 16.0,
            center_z: 32.0,
            radius_m: 48.0,
        });
        assert!(
            matches!(
                interest.first(),
                Some(ServerMessage::Snapshot { chat_seq: 2, .. })
            ),
            "interest snapshot should keep the watermark, got {interest:?}"
        );
        assert!(
            interest
                .iter()
                .any(|message| matches!(message, ServerMessage::InterestView { .. })),
            "set_interest should still return the interest view, got {interest:?}"
        );
        assert_eq!(world.checksum(), checksum, "watermark is not world state");
    }

    #[test]
    fn chat_is_trimmed_bounded_and_pollable_without_moving_the_checksum() {
        let mut world = world_with_hello();
        let checksum = world.checksum();
        let tick = world.tick;

        let sent = world.apply(&ClientCommand::Chat {
            text: "  hello  ".to_string(),
        });
        let ServerMessage::ChatSent {
            tick: sent_tick,
            entry,
        } = sent
        else {
            panic!("expected chat_sent, got {sent:?}");
        };
        assert_eq!(sent_tick, tick);
        assert_eq!(entry.seq, 1);
        assert_eq!(entry.tick, tick);
        assert_eq!(entry.player_id, 1);
        assert_eq!(entry.player, "mayor");
        assert_eq!(entry.text, "hello");
        assert_eq!(world.tick, tick, "chat does not advance the tick");
        assert_eq!(world.checksum(), checksum, "chat is not world state");

        let log = world.apply(&ClientCommand::ChatSince { after: 0 });
        let ServerMessage::ChatLog { entries, .. } = log else {
            panic!("expected chat_log, got {log:?}");
        };
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0], entry);

        let empty = world.apply(&ClientCommand::ChatSince { after: 1 });
        assert!(matches!(
            empty,
            ServerMessage::ChatLog { ref entries, .. } if entries.is_empty()
        ));

        let bob = world.players.register("bob").expect("bob");
        world.player_id = Some(bob.id);
        let bob_sent = world.apply(&ClientCommand::Chat {
            text: "hi from bob".to_string(),
        });
        let ServerMessage::ChatSent { entry, .. } = bob_sent else {
            panic!("expected chat_sent, got {bob_sent:?}");
        };
        assert_eq!(entry.player_id, bob.id.get());
        assert_eq!(entry.player, "bob");

        let before_reject = world.chat.len();
        for (text, code) in [
            ("   ".to_string(), codes::CHAT_EMPTY),
            ("x".repeat(MAX_CHAT_CHARS + 1), codes::CHAT_TOO_LONG),
            ("line\nbreak".to_string(), codes::CHAT_INVALID),
        ] {
            let rejected = world.apply(&ClientCommand::Chat { text });
            assert!(
                matches!(rejected, ServerMessage::Reject { code: ref found, .. } if found == code),
                "expected {code}, got {rejected:?}"
            );
        }
        assert_eq!(world.chat.len(), before_reject);

        for index in 0..(CHAT_LOG_CAPACITY + 10) {
            world.rate = RateBucket::full();
            let sent = world.apply(&ClientCommand::Chat {
                text: format!("line {index}"),
            });
            assert!(matches!(sent, ServerMessage::ChatSent { .. }));
        }
        assert_eq!(world.chat.len(), CHAT_LOG_CAPACITY);
        let all = world.apply(&ClientCommand::ChatSince { after: 0 });
        let ServerMessage::ChatLog { entries, .. } = all else {
            panic!("expected chat_log, got {all:?}");
        };
        assert_eq!(entries.len(), CHAT_LOG_CAPACITY);
        assert_eq!(entries.first().expect("first").seq, entry.seq + 11);
    }

    #[test]
    fn settlement_found_assigns_the_calling_player_as_owner() {
        let mut world = world_with_hello();
        let player = world.player_id().expect("hello assigns a player id");
        let checksum_before = world.checksum();

        let found = world.apply(&found_settlement("Harbour", 10, -20, 64));
        let ServerMessage::SettlementFound {
            tick,
            settlement,
            settlement_checksum,
            world_checksum,
        } = found
        else {
            panic!("expected settlement_found, got {found:?}");
        };
        assert_eq!(tick, 0);
        assert_eq!(settlement.id, 1);
        assert_eq!(settlement.name, "Harbour");
        assert_eq!(settlement.center, [10, -20]);
        assert_eq!(settlement.radius_m, 64);
        assert_eq!(settlement.owner_id, Some(player.get()));
        assert!(settlement.owned);
        assert_eq!(settlement.members.len(), 1);
        assert_eq!(settlement.members[0].player, player.get());
        assert_eq!(settlement.members[0].role, "owner");
        assert_eq!(settlement.members[0].permissions, 15);
        assert_eq!(settlement.membership_revision, 1);
        assert_eq!(settlement_checksum.len(), 16);
        assert_ne!(world_checksum, checksum_before);
        assert_eq!(world_checksum, world.checksum());

        let list = world.apply(&ClientCommand::SettlementList {
            after_id: None,
            limit: None,
        });
        let ServerMessage::SettlementList {
            count,
            checksum,
            settlements,
            ..
        } = list
        else {
            panic!("expected settlement_list, got {list:?}");
        };
        assert_eq!(count, 1);
        assert_eq!(settlements.len(), 1);
        assert_eq!(settlements[0], settlement);
        assert_eq!(checksum, settlement_checksum);
    }

    #[test]
    fn settlement_found_rejects_duplicates_and_invalid_payloads_without_mutation() {
        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 10, 20, 64));
        let checksum = world.checksum();

        let duplicate = world.apply(&found_settlement("harbour", 30, 40, 32));
        assert!(matches!(
            duplicate,
            ServerMessage::Reject { ref code, .. } if code == "duplicate_name"
        ));
        assert_eq!(world.checksum(), checksum);

        let invalid_radius = world.apply(&found_settlement("Docks", 0, 0, 4));
        assert!(matches!(
            invalid_radius,
            ServerMessage::Reject { ref code, .. } if code == "invalid_radius"
        ));
        assert_eq!(world.checksum(), checksum);
        assert_eq!(world.settlements.as_ref().expect("store").count(), 1);
    }

    #[test]
    fn settlement_list_pages_with_an_exclusive_cursor_and_page_cap() {
        type ListPage = (u64, usize, u32, u64, bool, Vec<u64>, String);
        fn page(world: &mut ServerWorld, after_id: Option<u64>, limit: Option<u32>) -> ListPage {
            let ServerMessage::SettlementList {
                tick,
                count,
                matched,
                next_after,
                has_more,
                checksum,
                settlements,
            } = world.apply(&ClientCommand::SettlementList { after_id, limit })
            else {
                panic!("expected settlement_list");
            };
            assert_eq!(count, settlements.len(), "count is the page length");
            assert!(
                settlements.windows(2).all(|pair| pair[0].id < pair[1].id),
                "a page stays ascending"
            );
            (
                tick,
                count,
                matched,
                next_after,
                has_more,
                settlements.iter().map(|settlement| settlement.id).collect(),
                checksum,
            )
        }

        let mut world = world_with_hello();
        let tick = world.tick;

        // No store: every request is an empty page with a stable tick.
        for after_id in [None, Some(7)] {
            let (page_tick, count, matched, next_after, has_more, ids, store_checksum) =
                page(&mut world, after_id, Some(2));
            assert_eq!(page_tick, tick);
            assert_eq!(count, 0);
            assert_eq!(matched, 0);
            assert_eq!(next_after, after_id.unwrap_or(0));
            assert!(!has_more);
            assert!(ids.is_empty());
            assert_eq!(store_checksum, "0000000000000000");
        }

        let mut ids = Vec::new();
        for (name, x) in [("Harbour", 0), ("Docks", 100), ("Mills", 200)] {
            let found = world.apply(&found_settlement(name, x, 0, 32));
            let ServerMessage::SettlementFound { settlement, .. } = found else {
                panic!("expected settlement_found, got {found:?}");
            };
            ids.push(settlement.id);
        }
        assert_eq!(ids, vec![1, 2, 3]);
        let store_checksum = format!(
            "{:016x}",
            world.settlements.as_ref().expect("store").checksum()
        );
        let checksum = world.checksum();

        let assert_page = |result: ListPage,
                           expected_count: usize,
                           expected_matched: u32,
                           expected_next: u64,
                           expected_more: bool,
                           expected_ids: &[u64]| {
            let (page_tick, count, matched, next_after, has_more, page_ids, checksum) = result;
            assert_eq!(page_tick, tick, "paging never advances the tick");
            assert_eq!(count, expected_count);
            assert_eq!(matched, expected_matched);
            assert_eq!(next_after, expected_next);
            assert_eq!(has_more, expected_more);
            assert_eq!(page_ids, expected_ids);
            assert_eq!(checksum, store_checksum, "the store checksum is unchanged");
        };

        // No cursor, no limit: the pre-paging all-records behavior.
        assert_page(page(&mut world, None, None), 3, 3, 3, false, &ids);
        // Explicit limits clamp to 1..=256; 3 records fit under the cap.
        assert_page(page(&mut world, None, Some(1)), 1, 3, 1, true, &[1]);
        assert_page(page(&mut world, None, Some(2)), 2, 3, 2, true, &[1, 2]);
        assert_page(page(&mut world, None, Some(256)), 3, 3, 3, false, &ids);
        assert_page(page(&mut world, None, Some(0)), 1, 3, 1, true, &[1]);
        assert_page(page(&mut world, None, Some(10_000)), 3, 3, 3, false, &ids);

        // `after_id` is exclusive at the first, middle, and last record.
        assert_page(page(&mut world, Some(1), None), 2, 2, 3, false, &[2, 3]);
        assert_page(page(&mut world, Some(2), None), 1, 1, 3, false, &[3]);
        assert_page(page(&mut world, Some(3), None), 0, 0, 3, false, &[]);
        // Unknown and beyond-last cursors return an empty page that echoes it.
        assert_page(page(&mut world, Some(999), Some(2)), 0, 0, 999, false, &[]);
        assert_page(page(&mut world, Some(0), Some(1)), 1, 3, 1, true, &[1]);

        // Cursor plus page size walks the list without gaps or repeats.
        assert_page(page(&mut world, Some(1), Some(1)), 1, 2, 2, true, &[2]);
        assert_page(page(&mut world, Some(2), Some(1)), 1, 1, 3, false, &[3]);

        assert_eq!(world.tick, tick);
        assert_eq!(world.checksum(), checksum);
    }

    #[test]
    fn settlement_commands_require_hello_and_the_mayor_role() {
        let mut viewer = ServerWorld::with_role(SEED, ClientRole::Viewer);
        first_response(viewer.apply_all(&hello()));
        let denied = viewer.apply(&found_settlement("Harbour", 0, 0, 64));
        assert!(matches!(
            denied,
            ServerMessage::Reject { ref code, .. } if code == codes::FORBIDDEN
        ));

        let list = viewer.apply(&ClientCommand::SettlementList {
            after_id: None,
            limit: None,
        });
        assert!(matches!(
            list,
            ServerMessage::SettlementList { count: 0, .. }
        ));
        let paged = viewer.apply(&ClientCommand::SettlementList {
            after_id: Some(7),
            limit: Some(1),
        });
        assert!(matches!(
            paged,
            ServerMessage::SettlementList {
                count: 0,
                matched: 0,
                next_after: 7,
                has_more: false,
                ..
            }
        ));

        let mut unopened = ServerWorld::with_role(SEED, ClientRole::Mayor);
        let rejected = unopened.apply(&found_settlement("Harbour", 0, 0, 64));
        assert!(matches!(
            rejected,
            ServerMessage::Reject { ref code, .. } if code == codes::NOT_HELLO
        ));
    }

    #[test]
    fn player_list_pages_the_registry_without_moving_world_state() {
        type ListPage = (u64, usize, u32, u64, bool, Vec<(u64, String)>, String);
        fn page(world: &mut ServerWorld, after_id: Option<u64>, limit: Option<u32>) -> ListPage {
            let ServerMessage::PlayerList {
                tick,
                count,
                matched,
                next_after,
                has_more,
                checksum,
                players,
            } = world.apply(&ClientCommand::PlayerList { after_id, limit })
            else {
                panic!("expected player_list");
            };
            assert_eq!(count, players.len(), "count is the page length");
            assert!(
                players.windows(2).all(|pair| pair[0].id < pair[1].id),
                "a page stays ascending"
            );
            (
                tick,
                count,
                matched,
                next_after,
                has_more,
                players
                    .into_iter()
                    .map(|player| (player.id, player.name))
                    .collect(),
                checksum,
            )
        }

        let mut world = world_with_hello();
        let tick = world.tick;
        let world_checksum = world.checksum();
        const SEED_PLAYER: u64 = 1;
        assert_eq!(world.players.players.len(), 1);
        assert_eq!(world.players.players[0].id.get(), SEED_PLAYER);
        let registry_checksum = format!("{:016x}", world.players.checksum());

        // Register two more names; world checksum stays a gameplay-only golden.
        world.players.register("Builder").expect("register");
        world.players.register("Auditor").expect("register");
        assert_eq!(world.checksum(), world_checksum);

        let all = page(&mut world, None, None);
        assert_eq!(all.0, tick);
        assert_eq!(all.1, 3);
        assert_eq!(all.2, 3);
        assert_eq!(all.3, 3);
        assert!(!all.4);
        assert_eq!(
            all.5,
            vec![
                (1, "mayor".to_string()),
                (2, "Builder".to_string()),
                (3, "Auditor".to_string())
            ]
        );
        assert_eq!(all.6, format!("{:016x}", world.players.checksum()));

        let first = page(&mut world, None, Some(2));
        assert_eq!(first.1, 2);
        assert_eq!(first.2, 3);
        assert_eq!(first.3, 2);
        assert!(first.4);
        assert_eq!(first.5.len(), 2);
        let second = page(&mut world, Some(first.3), Some(2));
        assert_eq!(second.1, 1);
        assert_eq!(second.2, 1);
        assert_eq!(second.3, 3);
        assert!(!second.4);

        // Zero and oversized limits clamp; an empty page echoes the cursor.
        assert_eq!(page(&mut world, None, Some(0)).1, 1);
        assert_eq!(page(&mut world, None, Some(999)).1, 3);
        let empty = page(&mut world, Some(99), Some(8));
        assert_eq!(empty.1, 0);
        assert_eq!(empty.2, 0);
        assert_eq!(empty.3, 99);
        assert!(!empty.4);

        assert_eq!(world.tick, tick, "the roster never advances the tick");
        assert_eq!(world.checksum(), world_checksum);
        assert_ne!(
            format!("{:016x}", world.players.checksum()),
            registry_checksum,
            "new registrations change the registry checksum"
        );
    }

    #[test]
    fn settlement_list_starts_empty_and_found_state_survives_save_load() {
        let mut world = world_with_hello();
        let empty = world.apply(&ClientCommand::SettlementList {
            after_id: None,
            limit: None,
        });
        assert!(matches!(
            empty,
            ServerMessage::SettlementList {
                count: 0,
                ref checksum,
                ..
            } if checksum == "0000000000000000"
        ));

        world.apply(&found_settlement("Harbour", 10, 20, 64));
        let json = world.to_save_json_pretty().expect("save");
        let mut loaded = ServerWorld::from_save_json(&json).expect("load");
        first_response(loaded.apply_all(&hello()));
        let list = loaded.apply(&ClientCommand::SettlementList {
            after_id: None,
            limit: None,
        });
        let ServerMessage::SettlementList {
            count, settlements, ..
        } = list
        else {
            panic!("expected settlement_list, got {list:?}");
        };
        assert_eq!(count, 1);
        assert_eq!(settlements[0].name, "Harbour");
        assert_eq!(
            settlements[0].owner_id,
            world.player_id().map(PlayerId::get)
        );
    }

    fn settlement_invite(
        settlement_id: u64,
        player_id: u64,
        role: &str,
        expected_revision: u32,
    ) -> ClientCommand {
        ClientCommand::SettlementInvite {
            settlement_id,
            player_id,
            role: role.to_string(),
            expected_revision,
        }
    }

    fn settlement_set_role(
        settlement_id: u64,
        player_id: u64,
        role: &str,
        expected_revision: u32,
    ) -> ClientCommand {
        ClientCommand::SettlementSetRole {
            settlement_id,
            player_id,
            role: role.to_string(),
            expected_revision,
        }
    }

    fn settlement_remove_member(
        settlement_id: u64,
        player_id: u64,
        expected_revision: u32,
    ) -> ClientCommand {
        ClientCommand::SettlementRemoveMember {
            settlement_id,
            player_id,
            expected_revision,
        }
    }

    #[test]
    fn settlement_owner_invites_changes_roles_and_removes_members() {
        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 10, 20, 64));
        let before = world.checksum();
        let bob = world.players.register("bob").expect("bob").id.get();

        let invited = world.apply(&settlement_invite(1, bob, "builder", 1));
        let ServerMessage::SettlementUpdated {
            settlement,
            settlement_checksum,
            world_checksum,
            ..
        } = invited
        else {
            panic!("expected settlement_updated, got {invited:?}");
        };
        assert_eq!(settlement.membership_revision, 2);
        assert_eq!(settlement.members.len(), 2);
        assert_eq!(settlement.members[1].player, bob);
        assert_eq!(settlement.members[1].role, "builder");
        assert_eq!(settlement.members[1].permissions, 1);
        assert_ne!(world_checksum, before);
        assert_eq!(world_checksum, world.checksum());
        assert_eq!(settlement_checksum.len(), 16);

        let promoted = world.apply(&settlement_set_role(1, bob, "manager", 2));
        let ServerMessage::SettlementUpdated { settlement, .. } = promoted else {
            panic!("expected settlement_updated, got {promoted:?}");
        };
        assert_eq!(settlement.membership_revision, 3);
        assert_eq!(settlement.members[1].role, "manager");
        assert_eq!(settlement.members[1].permissions, 15);

        let removed = world.apply(&settlement_remove_member(1, bob, 3));
        let ServerMessage::SettlementUpdated { settlement, .. } = removed else {
            panic!("expected settlement_updated, got {removed:?}");
        };
        assert_eq!(settlement.membership_revision, 4);
        assert_eq!(settlement.members.len(), 1);
        assert_eq!(settlement.members[0].role, "owner");
    }

    #[test]
    fn settlement_membership_requires_members_permission_and_revision() {
        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 0, 0, 64));
        let bob = world.players.register("bob").expect("bob").id;
        let carol = world.players.register("carol").expect("carol").id.get();
        world.apply(&settlement_invite(1, bob.get(), "builder", 1));
        let checksum = world.checksum();

        world.player_id = Some(bob);
        let denied = world.apply(&settlement_invite(1, carol, "member", 2));
        assert!(matches!(
            denied,
            ServerMessage::Reject { ref code, .. } if code == "settlement.forbidden"
        ));
        assert_eq!(world.checksum(), checksum);

        world.player_id = Some(PlayerId::new(1).expect("owner"));
        let stale = world.apply(&settlement_invite(1, carol, "member", 1));
        assert!(matches!(
            stale,
            ServerMessage::Reject { ref code, .. } if code == "settlement.revision_conflict"
        ));
        let invalid_role = world.apply(&settlement_invite(1, carol, "emperor", 2));
        assert!(matches!(
            invalid_role,
            ServerMessage::Reject { ref code, .. } if code == codes::SETTLEMENT_ROLE_INVALID
        ));
        let unknown = world.apply(&settlement_invite(99, carol, "member", 2));
        assert!(matches!(
            unknown,
            ServerMessage::Reject { ref code, .. } if code == "settlement.unknown"
        ));
        let owner_remove = world.apply(&settlement_remove_member(1, 1, 2));
        assert!(matches!(
            owner_remove,
            ServerMessage::Reject { ref code, .. } if code == "settlement.owner_required"
        ));
        assert_eq!(world.checksum(), checksum);
    }

    #[test]
    fn settlement_membership_requires_the_mayor_role_and_survives_save_load() {
        let mut viewer = ServerWorld::with_role(SEED, ClientRole::Viewer);
        first_response(viewer.apply_all(&hello()));
        let denied = viewer.apply(&settlement_invite(1, 2, "member", 1));
        assert!(matches!(
            denied,
            ServerMessage::Reject { ref code, .. } if code == codes::FORBIDDEN
        ));

        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 0, 0, 64));
        let bob = world.players.register("bob").expect("bob").id.get();
        world.apply(&settlement_invite(1, bob, "builder", 1));
        let json = world.to_save_json_pretty().expect("save");
        let mut loaded = ServerWorld::from_save_json(&json).expect("load");
        first_response(loaded.apply_all(&hello()));
        let list = loaded.apply(&ClientCommand::SettlementList {
            after_id: None,
            limit: None,
        });
        let ServerMessage::SettlementList { settlements, .. } = list else {
            panic!("expected settlement_list, got {list:?}");
        };
        assert_eq!(settlements[0].members.len(), 2);
        assert_eq!(settlements[0].membership_revision, 2);
        assert_eq!(settlements[0].members[1].player, bob);
    }

    #[test]
    fn settlement_claim_takes_an_unowned_settlement_once() {
        let mut world = world_with_hello();
        let player = world.player_id().expect("player id");
        let id = seed_settlement(&mut world, None, "Old Town", [10, 10], 64);
        let before = world.checksum();

        let claimed = world.apply(&ClientCommand::SettlementClaim {
            settlement_id: id,
            expected_revision: 0,
        });
        let ServerMessage::SettlementUpdated { settlement, .. } = claimed else {
            panic!("expected settlement_updated, got {claimed:?}");
        };
        assert_eq!(settlement.owner_id, Some(player.get()));
        assert_eq!(settlement.membership_revision, 1);
        assert_eq!(settlement.members.len(), 1);
        assert_eq!(settlement.members[0].player, player.get());
        assert_eq!(settlement.members[0].role, "owner");
        assert_ne!(world.checksum(), before);

        let again = world.apply(&ClientCommand::SettlementClaim {
            settlement_id: id,
            expected_revision: 1,
        });
        assert!(matches!(
            again,
            ServerMessage::Reject { ref code, .. } if code == "settlement.already_owned"
        ));
        let stale = world.apply(&ClientCommand::SettlementClaim {
            settlement_id: id,
            expected_revision: 0,
        });
        assert!(matches!(
            stale,
            ServerMessage::Reject { ref code, .. } if code == "settlement.revision_conflict"
        ));
    }

    #[test]
    fn settlement_at_finds_the_nearest_containing_record() {
        let mut world = world_with_hello();
        let outside = world.apply(&ClientCommand::SettlementAt { x: 500, z: 500 });
        assert!(matches!(
            outside,
            ServerMessage::SettlementAt {
                found: false,
                settlement: None,
                ..
            }
        ));

        seed_settlement(&mut world, None, "Old Town", [10, 10], 64);
        let inside = world.apply(&ClientCommand::SettlementAt { x: 12, z: 12 });
        let ServerMessage::SettlementAt {
            found,
            settlement: Some(settlement),
            ..
        } = inside
        else {
            panic!("expected a containing settlement, got {inside:?}");
        };
        assert!(found);
        assert_eq!(settlement.id, 1);
        assert_eq!(settlement.name, "Old Town");

        let outside = world.apply(&ClientCommand::SettlementAt { x: 300, z: 300 });
        assert!(matches!(
            outside,
            ServerMessage::SettlementAt {
                found: false,
                settlement: None,
                ..
            }
        ));
    }

    #[test]
    fn settlement_claim_requires_mayor_but_at_is_viewer_readable() {
        let mut viewer = ServerWorld::with_role(SEED, ClientRole::Viewer);
        first_response(viewer.apply_all(&hello()));
        let denied = viewer.apply(&ClientCommand::SettlementClaim {
            settlement_id: 1,
            expected_revision: 0,
        });
        assert!(matches!(
            denied,
            ServerMessage::Reject { ref code, .. } if code == codes::FORBIDDEN
        ));
        let at = viewer.apply(&ClientCommand::SettlementAt { x: 0, z: 0 });
        assert!(matches!(
            at,
            ServerMessage::SettlementAt {
                found: false,
                settlement: None,
                ..
            }
        ));
    }

    #[test]
    fn settlement_rename_requires_manage_and_a_unique_name() {
        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 0, 0, 64));
        world.apply(&found_settlement("Docks", 200, 0, 64));
        let bob = world.players.register("bob").expect("bob").id.get();

        let renamed = world.apply(&ClientCommand::SettlementRename {
            settlement_id: 1,
            name: "  Old Harbour  ".to_string(),
            expected_revision: 1,
        });
        let ServerMessage::SettlementUpdated { settlement, .. } = renamed else {
            panic!("expected settlement_updated, got {renamed:?}");
        };
        assert_eq!(settlement.name, "Old Harbour");
        assert_eq!(settlement.membership_revision, 2);

        let duplicate = world.apply(&ClientCommand::SettlementRename {
            settlement_id: 1,
            name: "docks".to_string(),
            expected_revision: 2,
        });
        assert!(matches!(
            duplicate,
            ServerMessage::Reject { ref code, .. } if code == "duplicate_name"
        ));
        let stale = world.apply(&ClientCommand::SettlementRename {
            settlement_id: 1,
            name: "Harbour".to_string(),
            expected_revision: 1,
        });
        assert!(matches!(
            stale,
            ServerMessage::Reject { ref code, .. } if code == "settlement.revision_conflict"
        ));

        world.apply(&settlement_invite(1, bob, "builder", 2));
        world.player_id = Some(PlayerId::new(bob).expect("bob"));
        let forbidden = world.apply(&ClientCommand::SettlementRename {
            settlement_id: 1,
            name: "Bob's Dock".to_string(),
            expected_revision: 3,
        });
        assert!(matches!(
            forbidden,
            ServerMessage::Reject { ref code, .. } if code == "settlement.forbidden"
        ));
    }

    #[test]
    fn settlement_tax_rate_requires_tax_and_stays_in_range() {
        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 0, 0, 64));

        let set = world.apply(&ClientCommand::SettlementSetTax {
            settlement_id: 1,
            rate: 25,
        });
        let ServerMessage::SettlementUpdated { settlement, .. } = set else {
            panic!("expected settlement_updated, got {set:?}");
        };
        assert_eq!(settlement.tax_rate, 25);
        assert_eq!(settlement.membership_revision, 1, "tax is data-only");

        let before = world.checksum();
        let out_of_range = world.apply(&ClientCommand::SettlementSetTax {
            settlement_id: 1,
            rate: 101,
        });
        assert!(matches!(
            out_of_range,
            ServerMessage::Reject { ref code, .. } if code == "settlement.tax_out_of_range"
        ));
        assert_eq!(
            world.checksum(),
            before,
            "a rejected tax change mutates nothing"
        );

        let unowned = seed_settlement(&mut world, None, "Unowned", [200, 0], 64);
        let unowned_reject = world.apply(&ClientCommand::SettlementSetTax {
            settlement_id: unowned,
            rate: 10,
        });
        assert!(matches!(
            unowned_reject,
            ServerMessage::Reject { ref code, .. } if code == "settlement.unowned"
        ));

        let bob = world.players.register("bob").expect("bob").id.get();
        world.apply(&settlement_invite(1, bob, "builder", 1));
        world.player_id = Some(PlayerId::new(bob).expect("bob"));
        let forbidden = world.apply(&ClientCommand::SettlementSetTax {
            settlement_id: 1,
            rate: 30,
        });
        assert!(matches!(
            forbidden,
            ServerMessage::Reject { ref code, .. } if code == "settlement.forbidden"
        ));

        world.player_id = Some(PlayerId::new(1).expect("owner"));
        world.apply(&settlement_set_role(1, bob, "manager", 2));
        world.player_id = Some(PlayerId::new(bob).expect("bob"));
        let manager_set = world.apply(&ClientCommand::SettlementSetTax {
            settlement_id: 1,
            rate: 30,
        });
        let ServerMessage::SettlementUpdated { settlement, .. } = manager_set else {
            panic!("expected settlement_updated, got {manager_set:?}");
        };
        assert_eq!(settlement.tax_rate, 30);

        let unknown = world.apply(&ClientCommand::SettlementSetTax {
            settlement_id: 999,
            rate: 5,
        });
        assert!(matches!(
            unknown,
            ServerMessage::Reject { ref code, .. } if code == "settlement.unknown"
        ));
    }

    #[test]
    fn settlement_transfer_assigns_a_known_recipient_as_owner() {
        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 0, 0, 64));
        let bob = world.players.register("bob").expect("bob").id.get();
        let owner = world.player_id().expect("owner id").get();

        let transferred = world.apply(&ClientCommand::SettlementTransfer {
            settlement_id: 1,
            player_id: bob,
            expected_revision: 1,
        });
        let ServerMessage::SettlementUpdated { settlement, .. } = transferred else {
            panic!("expected settlement_updated, got {transferred:?}");
        };
        assert_eq!(settlement.owner_id, Some(bob));
        assert_eq!(settlement.membership_revision, 2);
        assert_eq!(settlement.members.len(), 2);
        assert_eq!(settlement.members[0].player, owner);
        assert_eq!(settlement.members[0].role, "manager");
        assert_eq!(settlement.members[1].player, bob);
        assert_eq!(settlement.members[1].role, "owner");

        let unknown = world.apply(&ClientCommand::SettlementTransfer {
            settlement_id: 1,
            player_id: 999,
            expected_revision: 2,
        });
        assert!(matches!(
            unknown,
            ServerMessage::Reject { ref code, .. } if code == codes::SETTLEMENT_UNKNOWN_PLAYER
        ));

        world.player_id = Some(PlayerId::new(owner).expect("owner"));
        let stale = world.apply(&ClientCommand::SettlementTransfer {
            settlement_id: 1,
            player_id: owner,
            expected_revision: 1,
        });
        assert!(matches!(
            stale,
            ServerMessage::Reject { ref code, .. } if code == "settlement.revision_conflict"
        ));
    }

    #[test]
    fn admin_release_clears_a_dead_owner_settlement() {
        let mut world = world_with_hello();
        world.apply(&found_settlement("Harbour", 0, 0, 64));
        let before = world.checksum();

        let released = world.apply(&ClientCommand::SettlementRelease {
            settlement_id: 1,
            expected_revision: 1,
        });
        let ServerMessage::SettlementUpdated { settlement, .. } = released else {
            panic!("expected settlement_updated, got {released:?}");
        };
        assert_eq!(settlement.owner_id, None);
        assert!(!settlement.owned);
        assert!(settlement.members.is_empty());
        assert_eq!(settlement.membership_revision, 2);
        assert_ne!(world.checksum(), before);

        let again = world.apply(&ClientCommand::SettlementRelease {
            settlement_id: 1,
            expected_revision: 2,
        });
        assert!(matches!(
            again,
            ServerMessage::Reject { ref code, .. } if code == "settlement.unowned"
        ));
        let stale = world.apply(&ClientCommand::SettlementRelease {
            settlement_id: 1,
            expected_revision: 0,
        });
        assert!(matches!(
            stale,
            ServerMessage::Reject { ref code, .. } if code == "settlement.revision_conflict"
        ));
    }

    #[test]
    fn settlement_release_is_admin_only() {
        let mut mayor = ServerWorld::with_role(SEED, ClientRole::Mayor);
        first_response(mayor.apply_all(&hello()));
        mayor.apply(&found_settlement("Harbour", 0, 0, 64));
        let denied = mayor.apply(&ClientCommand::SettlementRelease {
            settlement_id: 1,
            expected_revision: 1,
        });
        assert!(matches!(
            denied,
            ServerMessage::Reject { ref code, .. } if code == codes::FORBIDDEN
        ));
        assert_eq!(
            mayor
                .settlements
                .as_ref()
                .expect("store")
                .get(1)
                .expect("settlement")
                .owner_id
                .map(PlayerId::get),
            mayor.player_id().map(PlayerId::get),
            "denied release leaves ownership unchanged"
        );
    }

    #[test]
    fn settlement_members_need_the_build_permission() {
        let dir = PlacementTempDir::new("settlement-roles");
        let hash = write_test_package(&dir, "townsmith:settlement_roles", 1_000.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");

        let owner = register_actor(&mut world, 1, "owner", ClientRole::Mayor);
        let builder = register_actor(&mut world, 2, "builder", ClientRole::Mayor);
        let member = register_actor(&mut world, 3, "member", ClientRole::Mayor);
        let _outsider = register_actor(&mut world, 4, "outsider", ClientRole::Mayor);

        let id = seed_settlement(&mut world, Some(owner), "Guildstead", [0, 0], 64);
        invite_actor(&mut world, owner, id, builder, SettlementRole::Builder);
        invite_actor(&mut world, owner, id, member, SettlementRole::Member);
        let settlements = settlement_checksum(&world);

        // A builder member may place.
        let message = first_response(world.apply_session(2, &place(&hash, 16.0, 0.0, 0)));
        let (view, _, _, _) = expect_placement_result(&message);
        assert_eq!(view.id, 1);

        // A plain member is a member without BUILD.
        let before = placement_state(&world);
        let denied = first_response(world.apply_session(3, &place(&hash, -16.0, 0.0, 0)));
        expect_reject(&denied, codes::SETTLEMENT_FORBIDDEN);
        assert_eq!(last_audit_code(&world), codes::SETTLEMENT_FORBIDDEN);
        assert_eq!(placement_state(&world), before);
        assert_eq!(settlement_checksum(&world), settlements);

        // An outsider is not a member at all.
        let denied = first_response(world.apply_session(4, &place(&hash, 0.0, 16.0, 0)));
        expect_reject(&denied, codes::SETTLEMENT_NOT_MEMBER);
        assert_eq!(last_audit_code(&world), codes::SETTLEMENT_NOT_MEMBER);
        assert_eq!(placement_state(&world), before);
        assert_eq!(settlement_checksum(&world), settlements);

        // Idempotency does not bypass the permission check: repeating the
        // builder's accepted request as a plain member is still rejected and
        // does not acknowledge the existing placement.
        let denied = first_response(world.apply_session(3, &place(&hash, 16.0, 0.0, 0)));
        expect_reject(&denied, codes::SETTLEMENT_FORBIDDEN);
        assert_eq!(
            world
                .placements
                .as_ref()
                .expect("placements")
                .placements
                .len(),
            1
        );
        assert_eq!(placement_state(&world), before);
    }

    #[test]
    fn unowned_settlement_rejects_non_admins() {
        let dir = PlacementTempDir::new("settlement-unowned");
        let hash = write_test_package(&dir, "townsmith:settlement_unowned", 1_000.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        world.set_blueprint_library(dir.library()).expect("library");
        register_actor(&mut world, 1, "mayor", ClientRole::Mayor);
        seed_settlement(&mut world, None, "Freehold", [0, 0], 64);
        let before = placement_state(&world);
        let settlements = settlement_checksum(&world);

        let denied = first_response(world.apply_session(1, &place(&hash, 4.0, 4.0, 0)));
        expect_reject(&denied, codes::SETTLEMENT_UNOWNED);
        assert_eq!(last_audit_code(&world), codes::SETTLEMENT_UNOWNED);
        assert_eq!(placement_state(&world), before);
        assert_eq!(settlement_checksum(&world), settlements);
    }

    #[test]
    fn settlement_identity_is_required_for_non_admins() {
        let dir = PlacementTempDir::new("settlement-identity");
        let hash = write_test_package(&dir, "townsmith:settlement_identity", 1_000.0, None);
        let mut world = placement_world(&dir);
        let owner = world.player_id().expect("hello assigns an id");
        seed_settlement(&mut world, Some(owner), "Ownerstead", [0, 0], 64);
        // Simulate a legacy session without a registered identity.
        world.player_id = None;
        let before = placement_state(&world);

        let denied = world.apply(&place(&hash, 0.0, 0.0, 0));
        expect_reject(&denied, codes::SETTLEMENT_IDENTITY);
        assert_eq!(last_audit_code(&world), codes::SETTLEMENT_IDENTITY);
        assert_eq!(placement_state(&world), before);
    }

    #[test]
    fn admin_bypasses_every_settlement_check() {
        let dir = PlacementTempDir::new("settlement-admin");
        let hash = write_test_package(&dir, "townsmith:settlement_admin", 1_000.0, None);
        let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
        world.set_blueprint_library(dir.library()).expect("library");
        assert!(matches!(
            world.apply(&hello_named("admin")),
            ServerMessage::Welcome { .. }
        ));
        let owner = world.players.register("owner").expect("register owner").id;
        seed_settlement(&mut world, Some(owner), "Walled", [0, 0], 64);
        seed_settlement(&mut world, None, "Freehold", [128, 0], 64);
        // An admin bypasses even the identity check.
        world.player_id = None;

        let message = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _, _, _) = expect_placement_result(&message);
        assert_eq!(view.id, 1, "admin places in a settlement it does not own");

        let message = world.apply(&place(&hash, 128.0, 0.0, 0));
        let (view, _, _, _) = expect_placement_result(&message);
        assert_eq!(view.id, 2, "admin places in an unowned settlement");
    }

    #[test]
    fn place_blueprint_stores_two_sequential_placements() {
        let dir = PlacementTempDir::new("sequential");
        let hash = write_test_package(&dir, "townsmith:sequential", 1_000.0, None);
        let mut world = placement_world(&dir);
        let installment = first_construction_payment(1_000.0);

        for (x, expected_id) in [(0.0, 1), (16.0, 2)] {
            match world.apply(&place(&hash, x, 0.0, 0)) {
                ServerMessage::PlaceBlueprintResult {
                    placement_id,
                    placement,
                    ..
                } => {
                    assert_eq!(placement_id, expected_id);
                    assert_eq!(placement.id, expected_id);
                }
                other => panic!("expected placement {expected_id}, got {other:?}"),
            }
        }
        assert_eq!(world.placements.as_ref().unwrap().placements.len(), 2);
        assert_eq!(world.construction.as_ref().unwrap().site_count(), 2);
        assert!((world.economy.balance - (STARTING_BALANCE - 2.0 * installment)).abs() < 1.0e-9);
        assert_eq!(world.tick, 2);
    }

    #[test]
    fn restore_without_library_rejects_placement_until_reconfigured() {
        let dir = PlacementTempDir::new("restore");
        let hash = write_test_package(&dir, "townsmith:restore", 1_000.0, None);
        let mut world = placement_world(&dir);
        let first = world.apply(&place(&hash, 0.0, 0.0, 0));
        let (view, _, _, _) = expect_placement_result(&first);
        let placement_id = view.id;
        let checksum = world.checksum();

        let json = world.to_save_json_pretty().expect("json");
        let mut loaded = ServerWorld::from_save_json(&json).expect("load");
        assert!(loaded.blueprint_library.is_none());
        assert!(loaded.policies.is_none());
        assert_eq!(loaded.checksum(), checksum);
        assert!(matches!(
            loaded.apply(&hello()),
            ServerMessage::Welcome { .. }
        ));
        expect_reject(
            &loaded.apply(&place(&hash, 0.0, 0.0, 0)),
            protocol_codes::PLACEMENT_LIBRARY_UNAVAILABLE,
        );
        assert_eq!(loaded.checksum(), checksum);

        loaded
            .set_blueprint_library(dir.library())
            .expect("library");
        let repeat = loaded.apply(&place(&hash, 0.0, 0.0, 0));
        let (repeat_view, _, _, repeat_world) = expect_placement_result(&repeat);
        assert_eq!(repeat_view.id, placement_id);
        assert_eq!(repeat_world, checksum);
    }

    #[test]
    fn placement_stores_move_the_checksum_only_when_present() {
        let dir = PlacementTempDir::new("checksum");
        let hash = write_test_package(&dir, "townsmith:checksum", 1_000.0, None);
        let mut world = placement_world(&dir);
        let without = world.checksum();

        assert!(matches!(
            world.apply(&place(&hash, 0.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
        let with = world.checksum();
        assert_ne!(with, without);

        // A fresh world with the same state but no placement store hashes the
        // old way; the optional fields are appended only when present.
        let mut fresh = placement_world(&dir);
        assert_eq!(fresh.checksum(), without);
        assert!(matches!(
            fresh.apply(&place(&hash, 0.0, 0.0, 0)),
            ServerMessage::PlaceBlueprintResult { .. }
        ));
        assert_eq!(fresh.checksum(), with);
    }

    #[test]
    fn placement_checksums_are_root_independent_and_path_free() {
        let first = PlacementTempDir::new("root-a");
        let second = PlacementTempDir::new("root-b");
        let hash = write_test_package(&first, "townsmith:root_independent", 1_000.0, None);
        assert_eq!(
            hash,
            write_test_package(&second, "townsmith:root_independent", 1_000.0, None)
        );

        let mut world_a = placement_world(&first);
        let mut world_b = placement_world(&second);
        let message_a = world_a.apply(&place(&hash, 0.0, 0.0, 0));
        let message_b = world_b.apply(&place(&hash, 0.0, 0.0, 0));
        let (view_a, _, placement_checksum_a, world_checksum_a) =
            expect_placement_result(&message_a);
        let (view_b, _, placement_checksum_b, world_checksum_b) =
            expect_placement_result(&message_b);
        assert_eq!(placement_checksum_a, placement_checksum_b);
        assert_eq!(world_checksum_a, world_checksum_b);
        assert_eq!(world_a.checksum(), world_b.checksum());
        assert_eq!(view_a, view_b);

        let json = world_a.to_save_json_pretty().expect("save json");
        assert!(!json.contains(first.path().to_string_lossy().as_ref()));
        assert!(!json.contains(second.path().to_string_lossy().as_ref()));
        assert!(!json.contains("/tmp"));
        assert!(!json.contains("/media"));
        let value: serde_json::Value = serde_json::from_str(&json).expect("save value");
        let stored = value["placements"]["placements"][0]["blueprint_path"]
            .as_str()
            .expect("stored reference");
        assert_eq!(stored, placement_package_reference(&hash));
        assert!(!stored.contains('/'));

        for message in [&message_a, &message_b] {
            let wire = serde_json::to_string(message).expect("wire json");
            assert!(!wire.contains("blueprint_path"));
            assert!(!wire.contains("/tmp"));
            assert!(!wire.contains("/media"));
        }
    }

    #[test]
    fn admin_audit_log_returns_the_session_ring_without_mutation() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Admin);
        assert!(matches!(
            world.apply(&hello_named("audit-admin")),
            ServerMessage::Welcome { .. }
        ));
        world.apply(&ClientCommand::SetTax {
            resident_rate: 10,
            business_rate: 20,
        });
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [4, 0],
        });
        world.apply(&ClientCommand::SetTax {
            resident_rate: 101,
            business_rate: 0,
        });

        let tick = world.tick;
        let world_checksum = world.checksum();
        let retained = world.audit_len();
        let audit_checksum = world.audit_checksum();

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: None,
            accepted: None,
            role: None,
        });
        let ServerMessage::AuditLog {
            tick: message_tick,
            capacity,
            checksum,
            matched,
            entries,
        } = &message
        else {
            panic!("expected audit_log, got {message:?}");
        };

        assert_eq!(*message_tick, tick);
        assert_eq!(*capacity, AUDIT_CAPACITY);
        assert_eq!(*checksum, audit_checksum);
        assert_eq!(retained, 4, "hello plus three commands");
        assert_eq!(*matched, 4, "no filters: all retained entries match");
        assert_eq!(entries.len(), retained);
        assert_eq!(entries[0].tag, "hello");
        assert_eq!(entries[1].tag, "set_tax");
        assert_eq!(entries[1].code, AUDIT_ACCEPTED);
        assert!(entries[1].accepted);
        assert_eq!(entries[2].tag, "place_road");
        assert_eq!(entries[3].tag, "set_tax");
        assert_eq!(entries[3].code, protocol_codes::TAX_RATE_OUT_OF_RANGE);
        assert!(!entries[3].accepted);
        assert!(entries.iter().all(|entry| entry.role == "admin"));

        // The query is audited, never advances the tick, never moves the
        // world checksum, and carries no player identity.
        assert_eq!(world.tick, tick);
        assert_eq!(world.checksum(), world_checksum);
        let audit = world.audit_state();
        assert_eq!(audit.len(), retained + 1);
        let last = audit.last().expect("audit entry");
        assert_eq!(last.tag, "audit_log");
        assert!(last.accepted());
        let json = serde_json::to_string(&message).expect("wire json");
        assert!(!json.contains("audit-admin"));
        assert!(!json.contains("player_name"));
    }

    #[test]
    fn audit_log_limit_defaults_and_clamps() {
        let mut world = world_with_hello();
        while world.audit.len() < AUDIT_CAPACITY {
            world.audit.push_back(AuditEntry {
                tick: world.tick,
                role: ClientRole::Admin,
                tag: "synthetic",
                code: AUDIT_ACCEPTED,
            });
        }
        assert_eq!(world.audit_len(), AUDIT_CAPACITY);

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: None,
            accepted: None,
            role: None,
        });
        let ServerMessage::AuditLog { entries, .. } = &message else {
            panic!("expected audit_log, got {message:?}");
        };
        assert_eq!(entries.len(), AUDIT_DEFAULT_LIMIT);
        assert_eq!(
            entries.first().map(|entry| entry.tag.as_str()),
            Some("synthetic")
        );
        assert_eq!(
            entries.last().map(|entry| entry.tag.as_str()),
            Some("synthetic")
        );

        let message = world.apply(&ClientCommand::AuditLog {
            limit: Some(0),
            tag: None,
            accepted: None,
            role: None,
        });
        let ServerMessage::AuditLog { entries, .. } = &message else {
            panic!("expected audit_log, got {message:?}");
        };
        assert_eq!(entries.len(), 1, "limit 0 clamps up to one entry");
        assert_eq!(entries[0].tag, "audit_log", "the newest retained entry");

        let message = world.apply(&ClientCommand::AuditLog {
            limit: Some(u32::MAX),
            tag: None,
            accepted: None,
            role: None,
        });
        let ServerMessage::AuditLog { entries, .. } = &message else {
            panic!("expected audit_log, got {message:?}");
        };
        assert_eq!(
            entries.len(),
            AUDIT_CAPACITY,
            "oversized limit clamps to capacity"
        );
        assert_eq!(
            entries.last().map(|entry| entry.tag.as_str()),
            Some("audit_log")
        );
    }

    #[test]
    fn audit_log_requires_admin_and_rejects_lower_roles() {
        assert_eq!(
            ClientRole::required_role_for(&ClientCommand::AuditLog {
                limit: None,
                tag: None,
                accepted: None,
                role: None
            }),
            ClientRole::Admin
        );
        assert_eq!(ClientRole::required_role("audit_log"), ClientRole::Admin);

        for role in [ClientRole::Viewer, ClientRole::Mayor] {
            let mut world = ServerWorld::with_role(SEED, role);
            assert!(matches!(
                world.apply(&hello()),
                ServerMessage::Welcome { .. }
            ));
            let tick = world.tick;
            let checksum = world.checksum();
            let message = world.apply(&ClientCommand::AuditLog {
                limit: None,
                tag: None,
                accepted: None,
                role: None,
            });
            expect_reject(&message, codes::FORBIDDEN);
            assert_eq!(world.tick, tick);
            assert_eq!(world.checksum(), checksum);
            assert_eq!(last_audit_code(&world), codes::FORBIDDEN);
            assert_eq!(
                world.audit_state().last().map(|entry| entry.role),
                Some(role)
            );
        }
    }

    fn seed_audit(world: &mut ServerWorld) {
        world.audit.clear();
        let entries = [
            (ClientRole::Admin, "alpha", AUDIT_ACCEPTED),
            (
                ClientRole::Admin,
                "beta",
                protocol_codes::TAX_RATE_OUT_OF_RANGE,
            ),
            (ClientRole::Mayor, "alpha", AUDIT_ACCEPTED),
            (ClientRole::Mayor, "beta", AUDIT_ACCEPTED),
            (
                ClientRole::Viewer,
                "alpha",
                protocol_codes::TAX_RATE_OUT_OF_RANGE,
            ),
        ];
        for (index, (role, tag, code)) in entries.into_iter().enumerate() {
            world.audit.push_back(AuditEntry {
                tick: index as u64,
                role,
                tag,
                code,
            });
        }
    }

    fn audit_slice(message: &ServerMessage) -> (&[AuditLogEntry], u32) {
        match message {
            ServerMessage::AuditLog {
                entries, matched, ..
            } => (entries, *matched),
            other => panic!("expected audit_log, got {other:?}"),
        }
    }

    #[test]
    fn audit_log_filters_by_tag_accepted_and_role() {
        let mut world = world_with_hello();
        seed_audit(&mut world);

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: Some("alpha".to_string()),
            accepted: None,
            role: None,
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(matched, 3);
        assert_eq!(entries.len(), 3);
        assert!(entries.iter().all(|entry| entry.tag == "alpha"));

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: None,
            accepted: Some(true),
            role: None,
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(
            matched, 4,
            "three seeded entries plus the prior audit_log query"
        );
        assert!(entries.iter().all(|entry| entry.accepted));

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: None,
            accepted: None,
            role: Some("mayor".to_string()),
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(matched, 2);
        assert!(entries.iter().all(|entry| entry.role == "mayor"));

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: Some("alpha".to_string()),
            accepted: Some(true),
            role: Some("admin".to_string()),
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(matched, 1);
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].role, "admin");
        assert!(entries[0].accepted);

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: Some("missing".to_string()),
            accepted: None,
            role: None,
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(matched, 0);
        assert!(entries.is_empty());
    }

    #[test]
    fn audit_log_filters_apply_before_the_limit() {
        let mut world = world_with_hello();
        world.audit.clear();
        for index in 0..20 {
            world.audit.push_back(AuditEntry {
                tick: index,
                role: ClientRole::Admin,
                tag: if index % 2 == 0 { "alpha" } else { "beta" },
                code: AUDIT_ACCEPTED,
            });
        }

        let message = world.apply(&ClientCommand::AuditLog {
            limit: Some(3),
            tag: Some("alpha".to_string()),
            accepted: None,
            role: None,
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(matched, 10, "all alpha entries, before the limit");
        assert_eq!(entries.len(), 3);
        assert_eq!(
            entries.iter().map(|entry| entry.tick).collect::<Vec<_>>(),
            vec![14, 16, 18],
            "newest three matches, oldest first inside the slice"
        );
    }

    #[test]
    fn audit_log_rejects_malformed_filters_without_mutation() {
        let mut world = world_with_hello();
        seed_audit(&mut world);
        let tick = world.tick;
        let checksum = world.checksum();
        let retained = world.audit_len();

        for tag in [
            "".to_string(),
            "   ".to_string(),
            "UPPER".to_string(),
            "with space".to_string(),
            "hyphen-tag".to_string(),
            "a".repeat(AUDIT_TAG_FILTER_MAX_LEN + 1),
            "café".to_string(),
        ] {
            let message = world.apply(&ClientCommand::AuditLog {
                limit: None,
                tag: Some(tag),
                accepted: None,
                role: None,
            });
            expect_reject(&message, protocol_codes::AUDIT_FILTER_INVALID);
        }

        for role in [
            "".to_string(),
            "ADMIN".to_string(),
            "with space".to_string(),
            "a".repeat(AUDIT_ROLE_FILTER_MAX_LEN + 1),
            "café".to_string(),
        ] {
            let message = world.apply(&ClientCommand::AuditLog {
                limit: None,
                tag: None,
                accepted: None,
                role: Some(role),
            });
            expect_reject(&message, protocol_codes::AUDIT_FILTER_INVALID);
        }

        assert_eq!(world.tick, tick);
        assert_eq!(world.checksum(), checksum);
        assert_eq!(world.audit_len(), retained + 12, "rejections are audited");

        let message = world.apply(&ClientCommand::AuditLog {
            limit: None,
            tag: Some("  alpha  ".to_string()),
            accepted: None,
            role: None,
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(matched, 3, "padded filters are trimmed and match");
        assert!(entries.iter().all(|entry| entry.tag == "alpha"));
    }

    #[test]
    fn audit_log_filters_leave_the_world_and_ring_prefix_unchanged() {
        let mut world = world_with_hello();
        seed_audit(&mut world);
        let tick = world.tick;
        let world_checksum = world.checksum();
        let ring_before = world.audit_state();
        let ring_checksum = world.audit_checksum();

        let message = world.apply(&ClientCommand::AuditLog {
            limit: Some(1),
            tag: Some("alpha".to_string()),
            accepted: Some(false),
            role: Some("viewer".to_string()),
        });
        let (entries, matched) = audit_slice(&message);
        assert_eq!(matched, 1);
        assert_eq!(entries.len(), 1);
        assert_eq!(*entries[0].tag, *"alpha");

        match &message {
            ServerMessage::AuditLog { checksum, .. } => assert_eq!(checksum, &ring_checksum),
            other => panic!("expected audit_log, got {other:?}"),
        }
        assert_eq!(world.tick, tick);
        assert_eq!(world.checksum(), world_checksum);
        let ring_after = world.audit_state();
        assert_eq!(ring_after.len(), ring_before.len() + 1);
        assert_eq!(&ring_after[..ring_before.len()], ring_before.as_slice());
        assert_eq!(ring_after.last().map(|entry| entry.tag), Some("audit_log"));
    }

    #[test]
    fn auth_join_rejects_a_second_live_session_for_one_account() {
        let mut world = auth_world(1_700_000_000);
        let first = world.open_connection();
        let second = world.open_connection();
        let join = || ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "password123".to_string(),
        };

        assert!(matches!(
            world.apply_session(first, &join()).as_slice(),
            [ServerMessage::AuthJoined { .. }]
        ));
        assert_eq!(world.online.len(), 1);

        let duplicate = world.apply_session(second, &join());
        assert_eq!(
            rejection_code(&duplicate[0]),
            super::codes::PLAYER_NAME_DUPLICATE
        );
        assert!(!world.hello, "the rejected session is not authenticated");
        assert_eq!(world.online.len(), 1, "the roster keeps one entry");
        assert_eq!(
            world.player_id, None,
            "the rejected session has no identity"
        );
    }

    #[test]
    fn disconnect_keeps_the_roster_and_vote_for_another_live_session() {
        let mut world = ServerWorld::with_role(SEED, ClientRole::Mayor);
        let alice = world.open_connection();
        let bob = world.open_connection();
        assert!(matches!(
            world.apply_session(alice, &hello_named("alice")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let alice_id = world.player_id().expect("alice identity");
        assert!(matches!(
            world.apply_session(bob, &hello_named("bob")).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        assert!(matches!(
            world
                .apply_session(
                    alice,
                    &vote(crate::protocol::VoteAction::Call, Some(TimeAction::Pause)),
                )
                .as_slice(),
            [ServerMessage::TimeVoteStatus { .. }]
        ));

        // A second live session for one display name is rejected by the
        // handshake guard. The surviving live session can only differ by a
        // case/trim alias, so seed that alias and its roster entry.
        let mut parked =
            SessionState::new("parked-alice".to_string(), ClientRole::Mayor, world.tick);
        parked.hello = true;
        parked.player = Some("Alice".to_string());
        parked.player_id = Some(alice_id);
        world.sessions.insert(99, parked);
        world.online.insert("Alice".to_string());

        world.close_connection(alice);
        assert!(
            !world.online.contains("alice"),
            "the departing exact name is removed"
        );
        assert!(
            world.online.contains("Alice"),
            "the surviving live session keeps its own roster entry"
        );
        assert_eq!(world.online.len(), 2);

        // A command from bob drains the vote. With alice still counted online
        // the vote stays open; a wrongly removed entry would cancel it.
        let pong = world.apply_session(bob, &ClientCommand::Ping { nonce: 1 });
        assert!(matches!(pong.as_slice(), [ServerMessage::Pong { .. }]));
        assert_eq!(world.vote.state(), crate::vote::VoteState::Open);
        assert_eq!(world.vote.cancelled_count, 0);
    }

    #[test]
    fn logout_releases_locks_unless_retention_is_requested() {
        let dir = PlacementTempDir::new("logout-lock-release");
        let hash = write_test_package(&dir, "townsmith:logout_lock", 100.0, None);
        for retain in [false, true] {
            let mut world = auth_world(1_700_000_000);
            world.set_blueprint_library(dir.library()).expect("library");
            world.set_retain_locks_on_disconnect(retain);
            let conn = world.open_connection();
            assert!(matches!(
                world
                    .apply_session(
                        conn,
                        &ClientCommand::AuthJoin {
                            account: "alice".to_string(),
                            credential: "password123".to_string(),
                        },
                    )
                    .as_slice(),
                [ServerMessage::AuthJoined { .. }]
            ));
            assert!(matches!(
                world.apply_session(conn, &lock_command(&hash)).as_slice(),
                [ServerMessage::BlueprintLockResult { .. }]
            ));
            assert_eq!(world.blueprint_locks.len(), 1);

            assert!(matches!(
                world.apply_session(conn, &ClientCommand::Logout).as_slice(),
                [ServerMessage::Goodbye]
            ));
            assert_eq!(
                world.blueprint_locks.len(),
                usize::from(retain),
                "retain={retain}"
            );
            assert!(!world.hello);
            assert_eq!(world.player_id, None);
            assert!(
                world.resume_window.is_none(),
                "logout opens no resume window"
            );
        }
    }
}
