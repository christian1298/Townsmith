//! Authoritative server protocol v1.
//!
//! This is the Phase 6 foundation: transport framing, the first client/server
//! message set, stable validation codes, and a deterministic loopback smoke.
//! It does not change or drive the city simulation.
//!
//! Wire format: a 4-byte big-endian payload length followed by UTF-8 JSON.
//! Frames are capped at [`MAX_FRAME_LEN`] (1 MiB). Zero-length, oversized,
//! truncated, non-UTF-8, and malformed JSON frames are rejected with stable
//! codes from [`codes`].

use std::fmt;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::thread;
use std::time::Duration;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};

use crate::auth::AuthCounters;

/// Protocol revision carried by `Hello` and `Welcome`.
pub const PROTOCOL_VERSION: u16 = 1;

/// Canonical prefix of a `.tsbp` BLAKE3 content hash.
pub const BLUEPRINT_HASH_PREFIX: &str = "blake3:";

/// Maximum accepted frame payload, including the JSON body.
pub const MAX_FRAME_LEN: usize = 1024 * 1024;

/// Maximum player name length in Unicode scalar values.
pub const MAX_PLAYER_NAME_CHARS: usize = 32;
/// Longest operator-supplied kick reason, matching the ban-reason bound.
pub const MAX_KICK_REASON_CHARS: usize = 200;

/// Maximum account name length in Unicode scalar values.
pub const MAX_AUTH_ACCOUNT_CHARS: usize = 71;

/// Maximum credential length in bytes.
pub const MAX_AUTH_CREDENTIAL_CHARS: usize = 1_024;

/// Maximum chat message length in Unicode scalar values.
pub const MAX_CHAT_CHARS: usize = 280;

/// Retained chat entries per world; older lines are dropped from the poll log.
pub const CHAT_LOG_CAPACITY: usize = 64;

/// Maximum settlement records returned by one `settlement_list` page.
///
/// Requests clamp `limit` to `1..=SETTLEMENT_LIST_PAGE_CAP`; `None` returns
/// every matching record for compatibility with the pre-paging protocol.
pub const SETTLEMENT_LIST_PAGE_CAP: u32 = 256;

/// Maximum player records returned by one `player_list` page.
///
/// Requests clamp `limit` to `1..=PLAYER_LIST_PAGE_CAP`; `None` returns every
/// registered player. The registry itself caps at
/// [`core_city::player::MAX_PLAYERS`] (256), so an unlimited page is bounded.
pub const PLAYER_LIST_PAGE_CAP: u32 = 256;

/// Maximum distinct discarded command tags reported by a journal rollback.
///
/// A rollback can discard an arbitrary number of journal entries, so the
/// report carries only a bounded, deduplicated sample of their command tags in
/// first-seen order. The entry count stays exact; the tag list is advisory.
pub const JOURNAL_ROLLBACK_TAG_CAP: usize = 8;

/// Maximum placement edit entries returned by one `placement_edits` page.
///
/// Requests carry only `after_revision`; the server answers with at most this
/// many deltas newer than that revision so one response is bounded well below
/// [`MAX_FRAME_LEN`]. A client that needs more requests again.
pub const PLACEMENT_EDITS_PAGE_CAP: usize = 4_096;

/// Maximum edit operations accepted by one `edit_placement_voxels` command.
///
/// Distinct from [`PLACEMENT_EDITS_PAGE_CAP`]: the request cap is the core
/// mutation batch bound, while a response may page up to 4,096 entries.
pub const PLACEMENT_EDIT_BATCH_CAP: usize = core_city::MAX_EDITS_PER_BATCH;

/// Maximum relocation entries accepted by one `move_buildings` command.
///
/// A batch is all-or-nothing and bounded so one command stays well under
/// [`MAX_FRAME_LEN`] and cannot force unbounded validation work. Each entry
/// uses the same payload validation as `move_building`.
pub const MOVE_BATCH_CAP: usize = 64;

/// Render a core edit-log checksum as the wire's 16-hex projection.
#[must_use]
pub fn placement_edit_checksum_hex(checksum: u64) -> String {
    format!("{checksum:016x}")
}

/// Maximum number of client-provided characters echoed in a rejection message.
///
/// Rejections must always fit in one [`MAX_FRAME_LEN`] frame: a client can send
/// a ~1 MiB tag, so echoing it verbatim would make the server's own response
/// oversized and fail the write ([`crate::listen`] then ends the session). The
/// limit is applied with [`str::chars`], so truncation never splits a UTF-8
/// scalar or panics.
pub const MAX_ECHO_CHARS: usize = 64;

/// Tax rates are percentages.
pub const MAX_TAX_RATE: u16 = 100;

/// Maximum road length in grid cells (Chebyshev distance).
pub const MAX_ROAD_LENGTH: u32 = 1024;

/// Inclusive world coordinate bound for v0 road commands.
pub const MAX_WORLD_COORD: i32 = 1_000_000;

/// Hard cap on a session's interest radius, in metres.
///
/// Interest filtering is view-only in v0: a larger radius is rejected rather
/// than clamped so the client always knows the radius the server is using.
pub const MAX_INTEREST_RADIUS_M: f64 = 2_048.0;

/// Default interest radius for a fresh session, in metres (the v0 cap).
pub const DEFAULT_INTEREST_RADIUS_M: f64 = MAX_INTEREST_RADIUS_M;

/// Maximum road details carried by one [`ServerMessage::InterestView`].
///
/// The list is bounded so a viewport covering a large city can never grow the
/// response past [`MAX_FRAME_LEN`]. Roads are ordered by ascending id and
/// `truncated` marks that more roads matched than fit in the list.
pub const MAX_INTEREST_ROADS: usize = 64;

/// Maximum building details carried by one [`ServerMessage::InterestView`].
///
/// Like [`MAX_INTEREST_ROADS`], the list is bounded so a viewport covering a
/// large city can never grow the response past [`MAX_FRAME_LEN`]. Buildings are
/// ordered by ascending id and `buildings_truncated` marks that more buildings
/// matched than fit in the list.
pub const MAX_INTEREST_BUILDINGS: usize = 64;

/// Fixed seed for the deterministic loopback smoke.
pub const LOOPBACK_SEED: u64 = 0x544F_574E_534D_4954; // "TOWNSMIT"

/// Read/write timeout used by the loopback harness. No test sleeps on a clock.
pub const SESSION_IO_TIMEOUT: Duration = Duration::from_secs(5);

/// Application frames exchanged by the loopback smoke (client + server).
pub const LOOPBACK_TOTAL_FRAMES: u64 = 8;

/// Stable error codes. These are wire/API contracts; do not rename them.
pub mod codes {
    // Framing.
    pub const FRAME_ZERO_LENGTH: &str = "frame.zero_length";
    pub const FRAME_OVERSIZED: &str = "frame.oversized";
    pub const FRAME_TRUNCATED: &str = "frame.truncated";
    pub const FRAME_INVALID_UTF8: &str = "frame.invalid_utf8";
    pub const FRAME_INVALID_JSON: &str = "frame.invalid_json";
    pub const FRAME_IO: &str = "frame.io";

    // Command decoding.
    pub const COMMAND_INVALID_JSON: &str = "command.invalid_json";
    pub const COMMAND_UNKNOWN_TAG: &str = "command.unknown_tag";
    pub const COMMAND_INVALID_FIELDS: &str = "command.invalid_fields";

    // Session sequencing and hello.
    pub const PROTOCOL_VERSION_MISMATCH: &str = "protocol.version_mismatch";
    pub const HELLO_REQUIRED: &str = "hello.required";
    pub const HELLO_DUPLICATE: &str = "hello.duplicate";
    pub const PLAYER_NAME_EMPTY: &str = "player_name.empty";
    pub const PLAYER_NAME_TOO_LONG: &str = "player_name.too_long";
    pub const PLAYER_NAME_INVALID: &str = "player_name.invalid";
    /// Chat is unavailable in the transport-only session.
    pub const CHAT_UNAVAILABLE: &str = "chat.unavailable";
    /// The sender has no stable player identity (hello/resume required).
    pub const CHAT_IDENTITY: &str = "chat.identity";
    /// A chat message is empty or whitespace after trimming.
    pub const CHAT_EMPTY: &str = "chat.empty";
    /// A chat message exceeds [`MAX_CHAT_CHARS`].
    pub const CHAT_TOO_LONG: &str = "chat.too_long";
    /// A chat message contains a control character.
    pub const CHAT_INVALID: &str = "chat.invalid";
    pub const CONTENT_HASH_INVALID: &str = "content_hash.invalid";
    /// The client content hash does not match the server's pinned registry.
    pub const CONTENT_HASH_MISMATCH: &str = "content_hash.mismatch";
    /// The configured active content registry is empty or malformed.
    pub const CONTENT_INVALID_REGISTRY: &str = "content.invalid_registry";
    pub const SESSION_CLOSED: &str = "session.closed";
    /// `resume` is only implemented by the authoritative executor; the
    /// transport-only reference session rejects it.
    pub const RESUME_UNAVAILABLE: &str = "resume.unavailable";

    /// Malformed or unacceptable account credentials.
    pub const AUTH_INVALID: &str = "auth.invalid";

    // Command payloads.
    pub const TAX_RATE_OUT_OF_RANGE: &str = "tax.rate_out_of_range";
    pub const ROAD_EMPTY: &str = "road.empty";
    pub const ROAD_OUT_OF_BOUNDS: &str = "road.out_of_bounds";
    pub const ROAD_TOO_LONG: &str = "road.too_long";
    // Authoritative road-width mutation (additive `set_road_width`).
    /// `road_id` must be greater than zero.
    pub const ROAD_INVALID_ID: &str = "road.invalid_id";
    /// Width must be within the core road range 2..=24 m.
    pub const ROAD_INVALID_WIDTH: &str = "road.invalid_width";
    /// No authoritative road segment has the requested id.
    pub const ROAD_UNKNOWN_ID: &str = "road.unknown_id";
    /// The transport-only reference session keeps no authoritative road store.
    pub const ROAD_WIDTH_UNAVAILABLE: &str = "road.width_unavailable";
    // Authoritative workshop recipe mutation (additive `set_workshop_recipe`).
    /// The transport-only reference session keeps no industry store.
    pub const RECIPE_UNAVAILABLE: &str = "recipe.unavailable";
    /// `placement_id` must be greater than zero (bridge `invalid_placement`).
    pub const RECIPE_INVALID_PLACEMENT: &str = "invalid_placement";
    /// `recipe_id` is empty, too long, or contains control characters.
    pub const RECIPE_INVALID_ID: &str = "invalid_recipe";
    /// No built-in recipe has the requested id (bridge `unknown_recipe`).
    pub const RECIPE_UNKNOWN: &str = "unknown_recipe";
    /// The recipe needs a non-workshop site (bridge `recipe_not_workshop`).
    pub const RECIPE_NOT_WORKSHOP_RECIPE: &str = "recipe_not_workshop";
    /// No placement store is open (bridge `no_world`).
    pub const RECIPE_NO_WORLD: &str = "no_world";
    /// No authoritative placement has the requested id
    /// (bridge `unknown_placement`).
    pub const RECIPE_UNKNOWN_PLACEMENT: &str = "unknown_placement";
    /// The placement has no job slots, so it cannot host an industry site
    /// (bridge `no_jobs`).
    pub const RECIPE_NO_JOBS: &str = "no_jobs";
    /// No industry store is open (bridge `industry_closed`).
    pub const RECIPE_INDUSTRY_CLOSED: &str = "industry_closed";
    /// The industry store belongs to another world seed (bridge `seed_mismatch`).
    pub const RECIPE_SEED_MISMATCH: &str = "seed_mismatch";
    /// No industry site has the requested placement id (bridge `unknown_site`).
    pub const RECIPE_UNKNOWN_SITE: &str = "unknown_site";
    /// The industry site is not a workshop (bridge `not_workshop`).
    pub const RECIPE_NOT_WORKSHOP: &str = "not_workshop";
    /// The workshop already uses the requested recipe (bridge `same_recipe`).
    pub const RECIPE_SAME: &str = "same_recipe";
    /// The core industry store refused the recipe mutation
    /// (bridge `industry_failed`).
    pub const RECIPE_FAILED: &str = "industry_failed";

    // Blueprint placement (D-032). These are the stable wire codes for the
    // `place_blueprint` command and its rejections.
    /// The transport-only reference session has no package library.
    pub const PLACEMENT_UNAVAILABLE: &str = "PLACEMENT_UNAVAILABLE";
    /// The authoritative world has no blueprint library configured.
    pub const PLACEMENT_LIBRARY_UNAVAILABLE: &str = "PLACEMENT_LIBRARY_UNAVAILABLE";
    /// The requested hash is not `blake3:<64 lowercase hex>` (or bare 64 hex).
    pub const PLACEMENT_HASH_INVALID: &str = "PLACEMENT_HASH_INVALID";
    /// A valid hash that the server library does not store.
    pub const PLACEMENT_PACKAGE_MISSING: &str = "PLACEMENT_PACKAGE_MISSING";
    /// The stored package failed `.tsbp` validation or metadata checks.
    pub const PLACEMENT_PACKAGE_INVALID: &str = "PLACEMENT_PACKAGE_INVALID";

    /// A placed package's dependency activation was refused (cycle, duplicate,
    /// conflict, or content mismatch). No definition, placement, or funds
    /// changed.
    pub const PLACEMENT_ACTIVATION_BLOCKED: &str = "PLACEMENT_ACTIVATION_BLOCKED";
    /// The stored package declares a mod or resource pack that is not active
    /// on this server. This is the bridge-compatible code; the message lists
    /// the sorted missing IDs and never a filesystem path.
    pub const BLUEPRINT_MISSING_DEPENDENCY: &str = "blueprint.missing_dependency";
    /// A district policy blocks the placement; the bridge policy code is in
    /// the message.
    pub const PLACEMENT_POLICY_DENIED: &str = "PLACEMENT_POLICY_DENIED";
    /// A coordinate is non-finite or outside the world range.
    pub const PLACEMENT_OUT_OF_RANGE: &str = "PLACEMENT_OUT_OF_RANGE";
    /// The rotation is not a multiple of 90 degrees.
    pub const PLACEMENT_ROTATION_INVALID: &str = "PLACEMENT_ROTATION_INVALID";
    /// The rotated footprint overlaps an existing placement.
    pub const PLACEMENT_OVERLAP: &str = "PLACEMENT_OVERLAP";
    /// The settlement age has not unlocked the blueprint's structure.
    pub const PLACEMENT_AGE_LOCKED: &str = "PLACEMENT_AGE_LOCKED";
    /// The treasury cannot afford the first construction installment.
    pub const PLACEMENT_INSUFFICIENT_FUNDS: &str = "PLACEMENT_INSUFFICIENT_FUNDS";
    /// The placement or construction store is at capacity.
    pub const PLACEMENT_STORE_FULL: &str = "PLACEMENT_STORE_FULL";
    /// A placement or construction failure not covered by a narrower code.
    pub const PLACEMENT_REJECTED: &str = "PLACEMENT_REJECTED";

    // Authoritative building move (additive, docs/101 B-134).
    /// The transport-only reference session has no authoritative placement store.
    pub const MOVE_UNAVAILABLE: &str = "MOVE_UNAVAILABLE";
    /// No authoritative placement record has the requested id.
    pub const MOVE_UNKNOWN_PLACEMENT: &str = "MOVE_UNKNOWN_PLACEMENT";
    /// The placement still has an open (incomplete) construction site.
    pub const MOVE_NOT_COMPLETED: &str = "MOVE_NOT_COMPLETED";
    // Authoritative batch move (additive `move_buildings`).
    /// `move_buildings` carried no relocation entries.
    pub const MOVE_BATCH_EMPTY: &str = "MOVE_BATCH_EMPTY";
    /// `move_buildings` carried more than [`super::MOVE_BATCH_CAP`] entries.
    pub const MOVE_BATCH_TOO_LARGE: &str = "MOVE_BATCH_TOO_LARGE";
    /// Two entries in one `move_buildings` command name the same placement id.
    pub const MOVE_BATCH_DUPLICATE_PLACEMENT: &str = "MOVE_BATCH_DUPLICATE_PLACEMENT";

    // Time votes. The state-machine codes live in `vote::codes`; this one is
    // specific to the transport-only session, which has no vote state.
    pub const VOTE_UNAVAILABLE: &str = "vote.unavailable";

    // Interest filtering. `unavailable` is specific to the transport-only
    // session, which has no interest state.
    pub const INTEREST_UNAVAILABLE: &str = "interest.unavailable";
    pub const INTEREST_INVALID_CENTER: &str = "interest.invalid_center";
    pub const INTEREST_RADIUS_OUT_OF_RANGE: &str = "interest.radius_out_of_range";

    // Settlement commands. `unavailable` is specific to the transport-only
    // session, which has no player registry or settlement store.
    pub const SETTLEMENT_UNAVAILABLE: &str = "settlement.unavailable";
    /// The transport-only session keeps no player registry.
    pub const PLAYER_UNAVAILABLE: &str = "player.unavailable";

    // Audit query. `unavailable` is specific to the transport-only session,
    // which keeps no audit ring; `filter_invalid` covers malformed filter
    // strings (unknown but well-formed values simply match nothing).
    pub const AUDIT_UNAVAILABLE: &str = "audit.unavailable";
    /// A `tag` or `role` filter is empty, too long, or not lowercase ASCII.
    pub const AUDIT_FILTER_INVALID: &str = "audit.filter_invalid";

    // Server status read. `unavailable` is specific to the transport-only
    // session, which keeps no authoritative world to report on.
    /// Server status requires the authoritative executor.
    pub const STATUS_UNAVAILABLE: &str = "status.unavailable";
    /// Unknown content-definition kind.
    pub const CONTENT_DEFINITION_KIND: &str = "content.definition_kind";
    /// Transport-only session or no authoritative executor.
    pub const CONTENT_DEFINITION_UNAVAILABLE: &str = "content.definition_unavailable";
    /// The world was opened without its required content pack (D-035) and is
    /// read-only: saves and content-mutating commands are refused.
    pub const CONTENT_READ_ONLY: &str = "content_read_only";

    // Advisory blueprint edit locks (v0). `unavailable` is specific to the
    // transport-only session, which keeps no lock table or player identity.
    /// Blueprint locks require the authoritative executor.
    pub const BLUEPRINT_UNAVAILABLE: &str = "blueprint.unavailable";
    /// Another player holds the advisory lock. The message names the holder.
    pub const BLUEPRINT_LOCKED: &str = "blueprint.locked";
    /// `blueprint_unlock` named a hash with no advisory lock.
    pub const BLUEPRINT_LOCK_UNKNOWN: &str = "blueprint.lock_unknown";

    // D-038 authoritative placed-building voxel edits (proposed). These codes
    // are the §8 wire contract; messages are human-readable and never parsed.
    /// No editable placement exists for the requested id.
    pub const BLUEPRINT_EDIT_UNKNOWN: &str = "blueprint.edit_unknown";
    /// The global role or the settlement `build` permission denies the edit.
    pub const BLUEPRINT_EDIT_FORBIDDEN: &str = "blueprint.edit_forbidden";
    /// Another player holds the placement edit lock.
    pub const BLUEPRINT_EDIT_LOCKED: &str = "blueprint.edit_locked";
    /// The caller does not hold the placement edit lock.
    pub const BLUEPRINT_EDIT_LOCK_REQUIRED: &str = "blueprint.edit_lock_required";
    /// `expected_revision` is not the placement's current edit revision.
    pub const BLUEPRINT_REVISION_STALE: &str = "blueprint.revision_stale";
    /// `edit_placement_voxels` carried no edits.
    pub const BLUEPRINT_EDIT_BATCH_EMPTY: &str = "blueprint.edit_batch_empty";
    /// More than the 1,024-edit batch cap, or over the payload cap.
    pub const BLUEPRINT_EDIT_BATCH_TOO_LARGE: &str = "blueprint.edit_batch_too_large";
    /// A coordinate lies outside the package volume.
    pub const BLUEPRINT_EDIT_OUT_OF_BOUNDS: &str = "blueprint.edit_out_of_bounds";
    /// A material id is not in the active content registry.
    pub const BLUEPRINT_EDIT_MATERIAL_UNKNOWN: &str = "blueprint.edit_material_unknown";
    /// The batch edits the same cell more than once.
    pub const BLUEPRINT_EDIT_DUPLICATE_POSITION: &str = "blueprint.edit_duplicate_position";
    /// The resulting structure fails the structure check.
    pub const BLUEPRINT_EDIT_STRUCTURE_INVALID: &str = "blueprint.edit_structure_invalid";
    /// Transport-only session or no authoritative executor.
    pub const BLUEPRINT_EDIT_UNAVAILABLE: &str = "blueprint.edit_unavailable";

    // D-040 bounded Admin rollback. `unavailable` is returned by both the
    // transport-only session and the authoritative world evaluator; the
    // listener intercepts the two commands before they reach either.
    /// No journal, no rollback boundary ring, or no authoritative executor.
    pub const JOURNAL_UNAVAILABLE: &str = "journal.unavailable";
    /// No retained boundary exists at or before the requested sequence.
    pub const JOURNAL_BOUNDARY_MISSING: &str = "journal.boundary_missing";
    /// `expected_checksum` is not the selected boundary's world checksum.
    pub const JOURNAL_CHECKSUM_MISMATCH: &str = "journal.checksum_mismatch";
    /// More than one player is online and `confirm` was not set.
    pub const JOURNAL_CONFIRM_REQUIRED: &str = "journal.confirm_required";
    /// The selected boundary could not be applied to the live world.
    pub const JOURNAL_ROLLBACK_FAILED: &str = "journal.rollback_failed";
}

/// A framing or JSON failure. `code()` is stable for logs and tests.
#[derive(Debug)]
pub enum FrameError {
    Io(io::Error),
    ZeroLength,
    Oversized { len: usize },
    Truncated { expected: usize, actual: usize },
    InvalidUtf8 { offset: usize },
    InvalidJson { message: String },
}

impl FrameError {
    pub fn code(&self) -> &'static str {
        match self {
            FrameError::Io(_) => codes::FRAME_IO,
            FrameError::ZeroLength => codes::FRAME_ZERO_LENGTH,
            FrameError::Oversized { .. } => codes::FRAME_OVERSIZED,
            FrameError::Truncated { .. } => codes::FRAME_TRUNCATED,
            FrameError::InvalidUtf8 { .. } => codes::FRAME_INVALID_UTF8,
            FrameError::InvalidJson { .. } => codes::FRAME_INVALID_JSON,
        }
    }

    pub fn message(&self) -> String {
        match self {
            FrameError::Io(error) => error.to_string(),
            FrameError::ZeroLength => "frame payload must not be empty".to_string(),
            FrameError::Oversized { len } => {
                format!("frame payload is {len} bytes; maximum is {MAX_FRAME_LEN}")
            }
            FrameError::Truncated { expected, actual } => {
                format!("frame is truncated: expected {expected} bytes, received {actual}")
            }
            FrameError::InvalidUtf8 { offset } => {
                format!("frame payload is not valid UTF-8 at byte {offset}")
            }
            FrameError::InvalidJson { message } => message.clone(),
        }
    }
}

impl fmt::Display for FrameError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "{}: {}", self.code(), self.message())
    }
}

impl std::error::Error for FrameError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            FrameError::Io(error) => Some(error),
            _ => None,
        }
    }
}

impl From<io::Error> for FrameError {
    fn from(error: io::Error) -> Self {
        FrameError::Io(error)
    }
}

/// A validation or command-decoding rejection, ready to become `Reject`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rejection {
    pub code: &'static str,
    pub message: String,
}

impl Rejection {
    pub fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    pub fn into_message(self) -> ServerMessage {
        ServerMessage::Reject {
            code: self.code.to_string(),
            message: self.message,
        }
    }
}

/// One relocation entry in [`ClientCommand::MoveBuildings`].
///
/// Mirrors the single `move_building` payload: the wire carries only the
/// placement id and the new anchor/rotation. Coordinates and rotation are
/// validated with the same helpers as the single-move command.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MoveBuildingRequest {
    /// Placement id from `place_blueprint`.
    pub placement_id: u64,
    /// New footprint centre X in world metres.
    pub x: f64,
    /// New footprint centre Z in world metres.
    pub z: f64,
    /// New rotation around Y in degrees; must be a multiple of 90.
    pub rotation: i32,
}

/// Commands a client may send.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ClientCommand {
    Hello {
        protocol_version: u16,
        content_hash: String,
        player_name: String,
    },
    /// Authenticate a local operator account.
    ///
    /// Carries no role: the server resolves the role from the account record.
    AuthJoin {
        account: String,
        credential: String,
    },
    /// Reconnect to a session that disconnected within the grace window.
    ///
    /// `session_id` carries the token the server returned in `welcome`. v0
    /// has no authentication: the token identifies a session, it does not
    /// prove ownership.
    Resume {
        session_id: String,
        last_tick: u64,
    },
    Ping {
        nonce: u64,
    },
    /// Send one text chat line to the world log.
    Chat {
        /// Trimmed message, 1–[`MAX_CHAT_CHARS`] characters.
        text: String,
    },
    /// Read chat entries newer than `after` (a sequence number).
    ChatSince {
        /// Last sequence the client has seen; 0 reads from the oldest retained.
        after: u64,
    },
    TimeControl {
        action: TimeAction,
    },
    /// D-021 multiplayer time vote: call, cast yes/no, or cancel.
    ///
    /// `time` is required for [`VoteAction::Call`] and rejected for the other
    /// actions. `cancel` requires the admin role; `call`/`yes`/`no` are open to
    /// every role because `time.vote` defaults to all players. The vote rules
    /// live in [`crate::vote`].
    TimeVote {
        action: VoteAction,
        time: Option<TimeAction>,
    },
    SetTax {
        resident_rate: u16,
        business_rate: u16,
    },
    PlaceRoad {
        start: [i32; 2],
        end: [i32; 2],
    },
    /// Additive authoritative road-width mutation.
    ///
    /// Resizes one existing road segment in place without moving it or
    /// changing its id, endpoints, direction flag, surface tier, or build
    /// charge. `road_id` must be positive and `width_m` within the core road
    /// range 2..=24 m. Requires the Mayor role and is allowed while paused
    /// (D-021 editing continues). Repeating the current width is an idempotent
    /// no-op success with `changed = false` and no tick advance.
    SetRoadWidth {
        /// Existing road id from `place_road`.
        road_id: u64,
        /// New road width in metres, 2..=24.
        width_m: u8,
    },
    /// Additive authoritative workshop recipe mutation.
    ///
    /// Switches one existing workshop industry site to another built-in
    /// recipe through `core_city::IndustryStore::set_recipe`. Requires the
    /// Mayor role and is allowed while paused (D-021 editing continues).
    /// `placement_id` names the placed workshop site and `recipe_id` names
    /// the built-in recipe (`planks` or `clothing`). Repeating the current
    /// recipe refuses with `same_recipe` without advancing the tick.
    SetWorkshopRecipe {
        /// Existing placement id owned by the workshop industry site.
        placement_id: u64,
        /// Built-in recipe id.
        recipe_id: String,
    },
    /// Per-session viewport used by interest filtering.
    ///
    /// This never changes the authoritative simulation: it only narrows what
    /// the next snapshot reports. `radius_m` must be finite and within
    /// `0..=MAX_INTEREST_RADIUS_M`; the centre must be finite. A successful
    /// command is answered with [`ServerMessage::Snapshot`] followed by
    /// [`ServerMessage::InterestView`] so the client gets the filtered road
    /// details immediately, without a second round trip.
    SetInterest {
        center_x: f64,
        center_z: f64,
        radius_m: f64,
    },
    /// D-032 authoritative blueprint placement.
    ///
    /// The wire carries only the content-addressed package hash, the rotated
    /// footprint centre in metres, and a rotation in degrees. The package path
    /// never crosses the wire: the server resolves the hash in its own
    /// pre-seeded content-addressed library. Requires the Mayor role.
    PlaceBlueprint {
        /// `blake3:<64 lowercase hex>` or bare 64 lowercase hex. Normalized to
        /// the canonical prefixed form before lookup.
        blueprint_hash: String,
        /// Footprint centre X in world metres.
        x: f64,
        /// Footprint centre Z in world metres.
        z: f64,
        /// Rotation around Y in degrees; must be a multiple of 90.
        rotation: i32,
    },
    /// Additive authoritative move of one existing placement (docs/101 B-134).
    ///
    /// Relocates one existing placement in place. The wire carries only the
    /// placement id from `place_blueprint`, the new rotated footprint centre in
    /// metres, and a rotation in degrees. Only the geometry fields move: the
    /// id, blueprint, name, material cost, condition/repair stamp, occupancy,
    /// and construction site are untouched, and the move is free. A placement
    /// whose construction site is still open is refused with
    /// [`codes::MOVE_NOT_COMPLETED`]; an exact no-op and placements without a
    /// site stay accepted. Requires the Mayor role.
    MoveBuilding {
        /// Placement id from `place_blueprint`.
        placement_id: u64,
        /// New footprint centre X in world metres.
        x: f64,
        /// New footprint centre Z in world metres.
        z: f64,
        /// New rotation around Y in degrees; must be a multiple of 90.
        rotation: i32,
    },
    /// Additive atomic batch of building relocations (`move_buildings`).
    ///
    /// All entries share the single-move payload validation and the same
    /// lock, settlement, completion, policy, and geometry gates. The batch is
    /// all-or-nothing: validation evaluates every entry and the final combined
    /// footprint state before committing, so an accepted batch advances the
    /// tick once and a rejected batch mutates nothing. Entries are unique by
    /// `placement_id` and bounded by [`MOVE_BATCH_CAP`]. Requires the Mayor
    /// role.
    MoveBuildings {
        /// Relocation entries, 1–[`MOVE_BATCH_CAP`] unique placement ids.
        moves: Vec<MoveBuildingRequest>,
    },
    /// Found a settlement owned by the calling player (D-033).
    ///
    /// The server assigns the id, uses the caller's stable `player_id` as the
    /// owner, and derives the legacy `owner` display label from the player
    /// registry. Requires the Mayor role and a successful hello/resume.
    FoundSettlement {
        /// Player-facing name, trimmed to 1–48 characters.
        name: String,
        /// Centre X in whole world metres.
        x: i32,
        /// Centre Z in whole world metres.
        z: i32,
        /// Soft boundary radius in metres, 16–2000.
        radius_m: u32,
    },
    /// Read-only, optionally paged settlement list for the current world.
    ///
    /// Records are ascending by id. `after_id` is exclusive (`id > after_id`);
    /// `limit` is clamped to `1..=SETTLEMENT_LIST_PAGE_CAP`, while `None`
    /// returns every matching record (the pre-paging behavior). Paging is
    /// transport-only: the tick, the settlement store checksum, and the world
    /// checksum are unchanged.
    SettlementList {
        /// Return records with an id strictly greater than this.
        #[serde(default)]
        after_id: Option<u64>,
        /// Page size; `None` returns all matching records.
        #[serde(default)]
        limit: Option<u32>,
    },
    /// Read-only, optionally paged player registry roster (Viewer and above).
    ///
    /// Records are ascending by `id`. `after_id` is an exclusive cursor
    /// (`id > after_id`, with `0`/`None` starting at the first record);
    /// `limit` is clamped to `1..=PLAYER_LIST_PAGE_CAP`, while `None` returns
    /// every registered player. The query is transport-only: it neither
    /// advances the tick nor mutates the world or the registry. Names are
    /// display labels only; authorization and ownership use ids.
    PlayerList {
        /// Return records with an id strictly greater than this.
        #[serde(default)]
        after_id: Option<u64>,
        /// Page size; `None` returns all registered players.
        #[serde(default)]
        limit: Option<u32>,
    },
    /// Read one runtime content definition (D-045).
    ///
    /// `kind` is `materials|props|rooms|recipes|buildings|tech`; the lookup is
    /// read-only and never advances the tick or changes the checksum.
    ContentDefinition {
        /// Definition kind.
        kind: String,
        /// Namespaced content id.
        id: String,
    },
    /// Read-only authoritative status summary (Viewer and above).
    ///
    /// Reports the current tick, treasury, store and roster counts, and the
    /// world checksum. It never advances the tick, mutates a store, or changes
    /// the world checksum. Advisory blueprint locks are lazily expired before
    /// counting, so `locks` matches `blueprint_locks` without being saved.
    ServerStatus,
    /// Invite a player to a settlement (D-033).
    ///
    /// The actor needs the `members` permission via the owner or manager role.
    /// `expected_revision` must match the current `membership_revision`.
    SettlementInvite {
        /// Settlement id from `settlement_list`.
        settlement_id: u64,
        /// Stable server-issued player id to invite.
        player_id: u64,
        /// `manager`, `builder`, or `member`; `owner` is rejected.
        role: String,
        /// Revision the client believes is current.
        expected_revision: u32,
    },
    /// Change one settlement member's role (D-033).
    SettlementSetRole {
        /// Settlement id.
        settlement_id: u64,
        /// Member to change; the owner cannot be demoted.
        player_id: u64,
        /// New role: `manager`, `builder`, or `member`.
        role: String,
        /// Revision the client believes is current.
        expected_revision: u32,
    },
    /// Remove one settlement member (D-033); the owner cannot be removed.
    SettlementRemoveMember {
        /// Settlement id.
        settlement_id: u64,
        /// Member to remove.
        player_id: u64,
        /// Revision the client believes is current.
        expected_revision: u32,
    },
    /// Claim an unowned settlement (D-033, Q-112).
    SettlementClaim {
        /// Settlement id from `settlement_list`.
        settlement_id: u64,
        /// Revision the client believes is current.
        expected_revision: u32,
    },
    /// Read the settlement containing a world cell, nearest centre first.
    SettlementAt {
        /// World cell X in metres.
        x: i32,
        /// World cell Z in metres.
        z: i32,
    },
    /// Rename a settlement (D-033).
    SettlementRename {
        /// Settlement id.
        settlement_id: u64,
        /// New player-facing name, trimmed to 1–48 characters.
        name: String,
        /// Revision the client believes is current.
        expected_revision: u32,
    },
    /// Transfer settlement ownership to a known player (D-033, Q-113).
    SettlementTransfer {
        /// Settlement id.
        settlement_id: u64,
        /// Registered recipient player id.
        player_id: u64,
        /// Revision the client believes is current.
        expected_revision: u32,
    },
    /// Set the settlement tax rate (D-033).
    ///
    /// The actor needs the `tax` permission via the owner or manager role.
    /// The rate is data-only: it does not change the membership revision.
    SettlementSetTax {
        /// Settlement id from `settlement_list`.
        settlement_id: u64,
        /// Rate in whole percent, 0–100.
        rate: u16,
    },
    /// Admin override: release ownership and clear members (D-033, Q-113).
    ///
    /// This is the dead-owner recovery path. It requires the Admin role and
    /// does not accept an owner actor.
    SettlementRelease {
        /// Settlement id.
        settlement_id: u64,
        /// Revision the client believes is current.
        expected_revision: u32,
    },
    /// Take or refresh an advisory blueprint edit lock (v0).
    ///
    /// Requires a hello/resume identity and the Mayor role. Re-locking the same
    /// hash as the same player is accepted and refreshes the holder label and
    /// tick; another player's lock rejects with [`codes::BLUEPRINT_LOCKED`].
    /// Locks are in-memory, are not saved, and do not affect placement
    /// ownership.
    BlueprintLock {
        /// Package hash, canonical or bare 64 lowercase hex.
        hash: String,
    },
    /// Release an advisory blueprint edit lock (v0).
    ///
    /// The holder or an Admin may unlock; an unknown hash rejects with
    /// [`codes::BLUEPRINT_LOCK_UNKNOWN`] and another holder with
    /// [`codes::BLUEPRINT_LOCKED`].
    BlueprintUnlock {
        /// Package hash, canonical or bare 64 lowercase hex.
        hash: String,
    },
    /// Read the advisory lock table in ascending hash order (Viewer).
    BlueprintLocks,
    /// Apply one bounded voxel edit batch to a placed building (D-038).
    ///
    /// `placement_id` selects a server-owned placement; the client never sends
    /// a package hash or a volume. `expected_revision` must equal the
    /// placement's current edit revision, otherwise the batch is rejected as
    /// [`codes::BLUEPRINT_REVISION_STALE`] and nothing is applied. The batch is
    /// capped at 1,024 edits. Requires the Mayor role.
    EditPlacementVoxels {
        /// Placement id from `place_blueprint`.
        placement_id: u64,
        /// Edit revision the client believes is current.
        expected_revision: u32,
        /// Add/remove/replace operations, applied in supplied order.
        edits: Vec<PlacementEditOp>,
    },
    /// Read the placement edit log newer than a revision (Viewer).
    ///
    /// The response is [`ServerMessage::PlacementEdits`], capped at
    /// [`PLACEMENT_EDITS_PAGE_CAP`] entries. Transport-only: the query never
    /// advances the tick or mutates the world.
    PlacementEdits {
        /// Placement id from `place_blueprint`.
        placement_id: u64,
        /// Return deltas recorded after this edit revision; 0 reads from the
        /// oldest retained delta.
        after_revision: u32,
    },
    /// Bounded read of this session's audit ring (Admin only).
    ///
    /// The ring is per-session and in-memory: it is neither shared between
    /// connections nor written to a save. `limit` selects the newest entries,
    /// defaults to 64, and is clamped to `1..=AUDIT_CAPACITY`. The optional
    /// `tag`, `accepted`, and `role` filters are applied before the limit;
    /// unknown but well-formed values simply match nothing. The query never
    /// advances the tick or mutates the world; like every command it is itself
    /// audited.
    AuditLog {
        /// Newest matching entries to return; `None` uses the default of 64.
        #[serde(default)]
        limit: Option<u32>,
        /// Exact command-tag filter, trimmed, 1–32 lowercase ASCII
        /// letters/digits/underscores.
        #[serde(default)]
        tag: Option<String>,
        /// Accept/reject filter.
        #[serde(default)]
        accepted: Option<bool>,
        /// Exact session-role filter, trimmed, 1–16 lowercase ASCII
        /// letters/digits/underscores.
        #[serde(default)]
        role: Option<String>,
    },
    /// Preview a bounded Admin rollback to a journal boundary (D-040).
    ///
    /// The listener selects the newest retained boundary whose `last_seq` is
    /// at or before `through_seq`. The query is read-only: it does not advance
    /// the tick, restore a save, write the journal, or change the world
    /// checksum. Admin only.
    JournalRollbackPreview {
        /// Roll back through at most this journal sequence.
        through_seq: u64,
    },
    /// Apply a bounded Admin rollback to a verified journal boundary (D-040).
    ///
    /// `expected_checksum` must equal the preview's `checksum`, and `confirm`
    /// must be set whenever more than one player is online. The listener
    /// restores the boundary's saved world fields while preserving sessions,
    /// rates, audit rings, locks, libraries, chat, and vote state; it audits
    /// the operation and increments the in-memory rollback epoch. Journal
    /// entries are never deleted. Admin only.
    JournalRollbackApply {
        /// Roll back through at most this journal sequence.
        through_seq: u64,
        /// World checksum returned by `journal_rollback_preview`.
        expected_checksum: String,
        /// Explicit confirmation when more than one player is online.
        #[serde(default)]
        confirm: bool,
    },
    /// End the authenticated session and revoke its token family (D-041).
    ///
    /// The listener closes the connection after `goodbye`. Unlike `disconnect`,
    /// no reconnect window opens: every generation of the session token is
    /// revoked, so `resume` is rejected with `resume.revoked`.
    Logout,
    /// Disconnect another player and revoke every generation of their session
    /// token (Admin only, D-041). The target receives `kicked` and its socket
    /// is closed; no resume window opens.
    Kick {
        /// Stable player identity to disconnect.
        player_id: u64,
        /// Optional operator note echoed to the target and the audit ring.
        #[serde(default)]
        reason: Option<String>,
    },
    /// Ban one account (Admin only, D-041). Persisted before it takes effect.
    ///
    /// `account_id` is the namespaced identity from the account store
    /// (`local:<id>`). A live session for that account is evicted immediately,
    /// every token family is revoked, and the ban survives a restart when the
    /// server was started with `--bans`.
    Ban {
        /// Namespaced account identity.
        account_id: String,
        /// Optional operator reason, 1–[`MAX_BAN_REASON_CHARS`] characters.
        #[serde(default)]
        reason: Option<String>,
        /// Optional lifetime in minutes (1..=525_600). `None` is permanent.
        #[serde(default)]
        duration_minutes: Option<u32>,
    },
    /// Remove one account from the ban list (Admin only, D-041).
    Unban {
        /// Namespaced account identity.
        account_id: String,
    },
    /// Ban one peer address (Admin only, D-041). Persisted before it takes
    /// effect and normalized like the offline `--ban-ip` option.
    ///
    /// IPv4-mapped IPv6 (`::ffff:203.0.113.7`) and surrounding whitespace
    /// collapse to the IPv4 key. The ban blocks `auth_join` and `resume`
    /// before any credential work, and evicts a live session on its next
    /// non-exit command.
    BanIp {
        /// IPv4 or IPv6 literal to ban.
        ip: String,
        /// Optional operator reason, 1–[`MAX_BAN_REASON_CHARS`] characters.
        #[serde(default)]
        reason: Option<String>,
        /// Optional lifetime: `30m`, `24h`, `7d`, or `never`. `None` is also
        /// permanent.
        #[serde(default)]
        duration: Option<String>,
    },
    /// Remove one peer address from the IP ban list (Admin only, D-041).
    UnbanIp {
        /// IPv4 or IPv6 literal; normalized before lookup.
        ip: String,
    },
    /// List installed bans (Admin only, D-041).
    ///
    /// Read-only and never journaled. One bounded page: identity bans first,
    /// then IP bans, each in stable order; expired entries are pruned before
    /// the page is reported.
    ListBans,
    Disconnect,
}

impl ClientCommand {
    pub fn tag(&self) -> &'static str {
        match self {
            ClientCommand::Hello { .. } => "hello",
            ClientCommand::AuthJoin { .. } => "auth_join",
            ClientCommand::Resume { .. } => "resume",
            ClientCommand::Ping { .. } => "ping",
            ClientCommand::Chat { .. } => "chat",
            ClientCommand::ChatSince { .. } => "chat_since",
            ClientCommand::TimeControl { .. } => "time_control",
            ClientCommand::TimeVote { .. } => "time_vote",
            ClientCommand::SetTax { .. } => "set_tax",
            ClientCommand::PlaceRoad { .. } => "place_road",
            ClientCommand::SetRoadWidth { .. } => "set_road_width",
            ClientCommand::SetWorkshopRecipe { .. } => "set_workshop_recipe",
            ClientCommand::SetInterest { .. } => "set_interest",
            ClientCommand::PlaceBlueprint { .. } => "place_blueprint",
            ClientCommand::MoveBuilding { .. } => "move_building",
            ClientCommand::MoveBuildings { .. } => "move_buildings",
            ClientCommand::FoundSettlement { .. } => "found_settlement",
            ClientCommand::SettlementList { .. } => "settlement_list",
            ClientCommand::PlayerList { .. } => "player_list",
            ClientCommand::SettlementInvite { .. } => "settlement_invite",
            ClientCommand::SettlementSetRole { .. } => "settlement_set_role",
            ClientCommand::SettlementRemoveMember { .. } => "settlement_remove_member",
            ClientCommand::SettlementClaim { .. } => "settlement_claim",
            ClientCommand::SettlementAt { .. } => "settlement_at",
            ClientCommand::SettlementRename { .. } => "settlement_rename",
            ClientCommand::SettlementTransfer { .. } => "settlement_transfer",
            ClientCommand::SettlementSetTax { .. } => "settlement_set_tax",
            ClientCommand::SettlementRelease { .. } => "settlement_release",
            ClientCommand::BlueprintLock { .. } => "blueprint_lock",
            ClientCommand::BlueprintUnlock { .. } => "blueprint_unlock",
            ClientCommand::BlueprintLocks => "blueprint_locks",
            ClientCommand::EditPlacementVoxels { .. } => "edit_placement_voxels",
            ClientCommand::PlacementEdits { .. } => "placement_edits",
            ClientCommand::AuditLog { .. } => "audit_log",
            ClientCommand::JournalRollbackPreview { .. } => "journal_rollback_preview",
            ClientCommand::JournalRollbackApply { .. } => "journal_rollback_apply",
            ClientCommand::ContentDefinition { .. } => "content_definition",
            ClientCommand::ServerStatus => "server_status",
            ClientCommand::Logout => "logout",
            ClientCommand::Kick { .. } => "kick",
            ClientCommand::Ban { .. } => "ban",
            ClientCommand::Unban { .. } => "unban",
            ClientCommand::BanIp { .. } => "ban_ip",
            ClientCommand::UnbanIp { .. } => "unban_ip",
            ClientCommand::ListBans => "list_bans",
            ClientCommand::Disconnect => "disconnect",
        }
    }
}

/// One installed ban in a [`ServerMessage::BanListReport`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BanListEntry {
    /// Namespaced account identity.
    pub account_id: String,
    /// Operator reason; never sent to a kicked client.
    pub reason: String,
    /// Ban time, seconds since the Unix epoch.
    pub created_at: u64,
    /// Expiry, seconds since the Unix epoch; `None` is permanent.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expires_at: Option<u64>,
    /// Optional acting admin account id or stable actor marker (`cli`/`admin`).
    /// Omitted for legacy records; never contains a secret.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub created_by: Option<String>,
}

/// One installed IP ban in a [`ServerMessage::BanListReport`].
///
/// Deliberately carries nothing beyond the stored file fields: the normalized
/// address, the operator reason, the two timestamps, and the optional
/// `created_by` actor id.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct IpBanListEntry {
    /// Normalized address text (IPv4-mapped IPv6 folded to IPv4).
    pub ip: String,
    /// Operator reason; never sent to a banned client.
    pub reason: String,
    /// Ban time, seconds since the Unix epoch.
    pub created_at: u64,
    /// Expiry, seconds since the Unix epoch; `None` is permanent.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expires_at: Option<u64>,
    /// Optional acting admin account id or stable actor marker (`cli`/`admin`).
    /// Omitted for legacy records; never contains a secret.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub created_by: Option<String>,
}

/// Time control actions accepted in v0.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TimeAction {
    Pause,
    Resume,
    /// Advance exactly one game day; the authority executor supports this,
    /// the transport-only session treats it as one command tick.
    Step,
    #[serde(rename = "speed_1x")]
    Speed1x,
    #[serde(rename = "speed_2x")]
    Speed2x,
    #[serde(rename = "speed_4x")]
    Speed4x,
}

/// Vote actions for [`ClientCommand::TimeVote`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VoteAction {
    /// Start a vote for the `time` target (pause/resume in v0).
    Call,
    /// Vote yes.
    Yes,
    /// Vote no.
    No,
    /// Admin-only cancel.
    Cancel,
}

/// One road detail in [`ServerMessage::InterestView`].
///
/// This is a read-only copy of the authoritative segment, limited to the
/// geometry a client needs to draw the road. It carries no cost, ownership, or
/// simulation state.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct RoadView {
    /// Stable road id within the world.
    pub id: u64,
    /// Start centreline cell `[x, z]`.
    pub start: [i32; 2],
    /// End centreline cell `[x, z]`.
    pub end: [i32; 2],
    /// Road width in metres.
    pub width_m: u8,
    /// Directed travel: the segment may only be used from `start` to `end`.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub one_way: bool,
}

/// One building detail in [`ServerMessage::InterestView`].
///
/// v0 has no per-building placement store in [`crate::world::ServerWorld`], so
/// this record is synthesized deterministically from the world's static
/// completed-building count (see [`crate::world::ServerWorld::interest_buildings`]).
/// It is a stable viewport approximation for previews, not a live footprint or
/// an authoritative placement record. It carries no ownership, blueprint, cost,
/// or simulation state.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BuildingView {
    /// Stable building id within the world (1-based).
    pub id: u64,
    /// Building centre `[x, z]` in metres.
    pub center: [f32; 2],
    /// Building footprint radius in metres (a render hint, not authoritative).
    pub radius_m: f32,
    /// Accepted voxel-edit revision for this building.
    ///
    /// `0` means no accepted edit batch. A synthetic record (no authoritative
    /// placement) always reports `0`. An older payload without the field
    /// decodes as `0`, so revision-aware clients see "no edits" instead of
    /// failing the frame. The field is a per-building number; there is no
    /// separate revision list in the interest view.
    #[serde(default)]
    pub placement_revision: u32,
    /// Authoritative placement display name when the record is placement-backed.
    ///
    /// Synthetic fixtures and older payloads omit this field (empty string).
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub name: String,
    /// Current built-in workshop recipe id when the placement is an industry
    /// workshop site, for example `planks` or `clothing`.
    ///
    /// Non-workshop sites, synthetic fixtures, and older payloads omit the
    /// field; clients must show it as absent rather than inventing a recipe.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub recipe_id: Option<String>,
}

/// One relocated placement in [`ServerMessage::MoveBuildingsResult`].
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MoveBuildingsEntry {
    /// Id of the relocated (or idempotent) placement.
    pub placement_id: u64,
    /// Canonical `blake3:<hex>` hash of the placement.
    pub blueprint_hash: String,
    /// True when this entry changed the stored anchor/rotation.
    #[serde(default)]
    pub changed: bool,
    /// Copy of the final placement without any server filesystem path.
    pub placement: PlacementView,
}

/// One authoritative placement returned by `place_blueprint`.
///
/// The view is a copy of the server-owned [`core_city::placement::Placement`]
/// record without the server-local `blueprint_path`. A remote client never
/// receives a filesystem path.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PlacementView {
    /// Stable placement id within the world save.
    pub id: u64,
    /// Stable blueprint id.
    pub blueprint_id: String,
    /// Canonical `blake3:<hex>` content hash.
    pub blueprint_hash: String,
    /// Human-readable blueprint name.
    pub name: String,
    /// Building base centre; `y` is the foundation top.
    pub center: [f32; 3],
    /// Normalized rotation around Y, 0/90/180/270.
    pub rotation_deg: u16,
    /// Rotated footprint: x, z.
    pub footprint_m: [f32; 2],
    /// Full volume bounds: width, height, depth.
    pub bounds_m: [f32; 3],
    /// Vertical distance from the lowest sampled terrain to `center.y`.
    pub foundation_m: f32,
    /// Blueprint material cost.
    pub material_cost: f64,
    /// Blueprint resident capacity.
    pub resident_capacity: u32,
    /// Blueprint job slots.
    pub job_slots: u32,
    /// Blueprint solid voxels, used as construction material litres.
    pub solid_voxels: u64,
}

/// One voxel edit operation in [`ClientCommand::EditPlacementVoxels`] (D-038).
///
/// `pos` is a cell coordinate inside the placed package volume; `material` is
/// the target material id, where the empty id removes the cell and any other id
/// replaces it. Unknown fields are rejected so a typo cannot silently apply a
/// default.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PlacementEditOp {
    /// Cell coordinate inside the package volume: x, y, z.
    pub pos: [u16; 3],
    /// Target material id; the empty id removes the cell.
    pub material: u16,
}

/// One recorded voxel edit delta in [`ServerMessage::PlacementEdits`] (D-038).
///
/// `revision` is the placement edit revision the delta produced, so a client
/// can resume from the highest revision it has applied. The record is a
/// read-only copy of the authoritative delta.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlacementEditView {
    /// Edit revision this delta produced (1-based, monotonic).
    pub revision: u32,
    /// Cell coordinate inside the package volume: x, y, z.
    pub pos: [u16; 3],
    /// Material id written to the cell; the empty id removes it.
    pub material: u16,
}

/// One settlement member in [`SettlementView`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SettlementMemberView {
    /// Stable server-issued player id.
    pub player: u64,
    /// Snake_case role preset.
    pub role: String,
    /// Effective permission bits (`build`=1, `manage`=2, `tax`=4, `members`=8).
    pub permissions: u8,
}

/// One player in the read-only [`ServerMessage::PlayerList`] roster.
///
/// Names are display labels only; authorization and ownership use `id`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlayerView {
    /// Stable server-issued player id.
    pub id: u64,
    /// Current display name.
    pub name: String,
}

/// Read-only settlement record returned by the settlement commands.
///
/// This is a copy of the authoritative [`core_city::settlement::Settlement`]
/// without any server-local state. `owner` stays the legacy display label;
/// `owner_id` is the authoritative identity when the record is owned.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SettlementView {
    /// Stable settlement id within the world.
    pub id: u64,
    /// Player-facing name.
    pub name: String,
    /// Legacy owner display label.
    pub owner: String,
    /// Authoritative owner identity, when owned.
    pub owner_id: Option<u64>,
    /// Whether the settlement has an owner.
    pub owned: bool,
    /// Centre `[x, z]` in metres.
    pub center: [i32; 2],
    /// Soft boundary radius in metres.
    pub radius_m: u32,
    /// Members in ascending player id, including the owner.
    pub members: Vec<SettlementMemberView>,
    /// Membership/ownership revision.
    pub membership_revision: u32,
    /// Settlement tax rate in whole percent, 0–100.
    pub tax_rate: u16,
}

/// One advisory blueprint edit lock on the wire.
///
/// This is a copy of the server's in-memory lock record. It is not saved and
/// does not confer placement ownership: it only signals intent to edit or
/// place a blueprint. `checksum` values that cover the lock table are separate
/// from the world checksum.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BlueprintLockView {
    /// Canonical `blake3:<64 hex>` package hash.
    pub hash: String,
    /// Stable server-issued holder identity.
    pub player_id: u64,
    /// Holder display-name label at lock time.
    pub player: String,
    /// Authoritative tick of the last accepted lock/refresh.
    pub tick: u64,
    /// First tick at which this lock is expired (`world.tick >= expires_tick`).
    pub expires_tick: u64,
}

/// One entry in [`ServerMessage::AuditLog`].
///
/// This is a copy of the server's [`crate::world::AuditEntry`] without any
/// player identity: the wire carries only the evaluated tick, the session role
/// at evaluation time, the command tag, the stable code, and whether the
/// command was accepted.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuditLogEntry {
    /// Authoritative tick after the command was evaluated.
    pub tick: u64,
    /// Snake_case role the session held when the command arrived.
    pub role: String,
    /// Command tag, for example `place_road`.
    pub tag: String,
    /// Rejection code, or `ok` when the command was accepted.
    pub code: String,
    /// Whether the command was accepted.
    pub accepted: bool,
}

/// One retained chat line.
///
/// `seq` is a per-world monotonic sequence; clients pass the last seen value to
/// `chat_since`. The display name is a snapshot, not an identity claim.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ChatEntry {
    /// Monotonic sequence, starting at 1.
    pub seq: u64,
    /// Authoritative tick when the line was accepted.
    pub tick: u64,
    /// Stable server-issued player id.
    pub player_id: u64,
    /// Display-name label at send time.
    pub player: String,
    /// Trimmed message text.
    pub text: String,
}

/// Messages the authoritative server sends.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ServerMessage {
    Welcome {
        session_id: String,
        /// Stable reconnect token for this world/session.
        ///
        /// v0 derives it from the seed and sets it to the same value as
        /// `session_id`. A future authenticated revision can rotate it without
        /// changing the `resume` command shape.
        #[serde(default)]
        session_token: String,
        tick: u64,
        protocol_version: u16,
        /// True when this `welcome` answers a successful `resume`.
        #[serde(default)]
        resumed: bool,
        /// Authoritative chat sequence at send time.
        ///
        /// A watermark only: clients still call `chat_since { after }` to fetch
        /// retained lines. It is excluded from the world checksum and does not
        /// advance the tick.
        #[serde(default)]
        chat_seq: u64,
    },
    /// Successful local-account authentication.
    AuthJoined {
        account_id: String,
        player_id: u64,
        session_token: String,
        expires_at: u64,
    },
    Pong {
        nonce: u64,
    },
    /// Accepted chat line, echoed to the sender.
    ChatSent {
        tick: u64,
        entry: ChatEntry,
    },
    /// Retained chat lines newer than the requested sequence.
    ChatLog {
        tick: u64,
        entries: Vec<ChatEntry>,
    },
    Snapshot {
        tick: u64,
        population: u32,
        balance: i64,
        checksum: String,
        /// Interest viewport centre for this session, `[x, z]` in metres.
        ///
        /// Part of the snapshot envelope, **not** of `checksum`.
        #[serde(default)]
        interest_center: [f32; 2],
        /// Interest viewport radius in metres. View-only; not in `checksum`.
        #[serde(default = "default_interest_radius")]
        interest_radius_m: f32,
        /// Roads whose midpoint is inside the interest circle.
        ///
        /// Aggregate count only; the authoritative road store is unchanged.
        /// [`ServerMessage::InterestView`] carries the bounded per-road detail
        /// for the same viewport, so this count can exceed `roads.len()`.
        #[serde(default)]
        visible_roads: u32,
        /// Authoritative chat sequence at send time.
        ///
        /// A watermark only, like the field on [`ServerMessage::Welcome`].
        /// Excluded from `checksum`; fetch retained lines with `chat_since`.
        #[serde(default)]
        chat_seq: u64,
        /// Authoritative pause state at send time.
        ///
        /// Part of the snapshot envelope, **not** of `checksum`. Older
        /// payloads without the field decode as paused (`false`).
        #[serde(default)]
        paused: bool,
    },
    /// One runtime content definition (D-045), read-only.
    ///
    /// The structured fields mirror the bridge's `content_definition_json`
    /// payload (`pack_id`, `pack_version`, and the full authored `definition`
    /// for all six kinds) and are additive: older payloads without them decode
    /// with `found`/`source`/`name` only and null structured fields.
    ContentDefinition {
        /// Requested definition kind.
        kind: String,
        /// Requested namespaced id.
        id: String,
        /// Whether the live runtime content defines it.
        found: bool,
        /// Source label; `"live"` when found.
        #[serde(default)]
        source: Option<String>,
        /// Definition name key, or `None` when not found.
        #[serde(default)]
        name: Option<String>,
        /// Pack id of the live pack that defines the id, or `None`.
        #[serde(default)]
        pack_id: Option<String>,
        /// Pack version of the live pack that defines the id, or `None`.
        #[serde(default)]
        pack_version: Option<String>,
        /// Full authored definition serialized from the shared core helper,
        /// with deterministic sorted keys, or `None` when not found.
        #[serde(default)]
        definition: Option<serde_json::Value>,
    },
    /// Read-only authoritative server status for connected clients.
    ///
    /// Sent in answer to `server_status`. `checksum` is the world checksum at
    /// `tick`; the read does not advance the tick, mutate a simulation store,
    /// or change that checksum. Advisory blueprint locks are lazily expired
    /// before counting (they are excluded from the world checksum and are not
    /// saved), so `locks` matches `blueprint_locks`. Counts are authoritative
    /// store/roster sizes, not interest-viewport figures.
    ServerStatus {
        /// Authoritative tick the status was read at (never advanced).
        tick: u64,
        /// Population used by the economy tick.
        population: u32,
        /// Treasury in the same units as `snapshot.balance`.
        balance: i64,
        /// Authoritative road segments.
        roads: u32,
        /// Completed buildings.
        buildings: u32,
        /// Stored settlements; 0 when the world has no settlement layer.
        settlements: u32,
        /// Stored blueprint placements; 0 when the world has no placement store.
        placements: u32,
        /// Players currently online in this process.
        online: u32,
        /// Authoritative chat sequence watermark.
        chat_seq: u64,
        /// Live advisory blueprint locks after lazy expiry.
        locks: u32,
        /// Authoritative pause state at read time.
        ///
        /// Not part of the world checksum. Older payloads without the field
        /// decode as paused (`false`).
        #[serde(default)]
        paused: bool,
        /// Configured advisory blueprint lock lease in ticks.
        ///
        /// Read-only operator visibility into the server configuration that
        /// new locks and refreshes use (default
        /// [`DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS`]). Server configuration, not
        /// save data, so it is excluded from the world checksum. Older
        /// payloads without the field decode with the documented default.
        ///
        /// [`DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS`]: crate::world::DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS
        #[serde(default = "default_lock_lease_ticks")]
        lock_lease_ticks: u64,
        /// Whether a disconnect retains the holder's advisory blueprint locks.
        ///
        /// Read-only operator visibility into the server configuration
        /// (default `false`: the last session for a player releases their
        /// locks). Server configuration, not save data, so it is excluded from
        /// the world checksum. Older payloads without the field decode as
        /// `false`.
        #[serde(default)]
        retain_locks: bool,
        /// Process-local auth counters, or `null` when this server has no
        /// account store. Not save data and excluded from the world checksum.
        #[serde(default)]
        auth: Option<AuthCounters>,
        /// World checksum at `tick`.
        checksum: String,
    },
    /// Bounded road and building details for the current interest viewport.
    ///
    /// Sent after the matching [`ServerMessage::Snapshot`] whenever
    /// `set_interest` succeeds. This is the first filtered snapshot payload: it
    /// is a view-only copy, never a mutation. Roads are filtered by their
    /// midpoint against the inclusive circle, ordered by ascending id, and
    /// capped at [`MAX_INTEREST_ROADS`]; `truncated` is true when more roads
    /// matched than the list carries. Buildings use the same inclusive
    /// circle over their centres, ascending id, and are capped separately at
    /// [`MAX_INTEREST_BUILDINGS`].
    InterestView {
        /// Authoritative tick the view was built from.
        tick: u64,
        /// Viewport centre `[x, z]` in metres.
        center: [f32; 2],
        /// Viewport radius in metres.
        radius_m: f32,
        /// Matching roads, ascending by id, at most [`MAX_INTEREST_ROADS`].
        roads: Vec<RoadView>,
        /// True when more roads matched than fit in `roads`.
        truncated: bool,
        /// Matching buildings, ascending by id, at most
        /// [`MAX_INTEREST_BUILDINGS`].
        ///
        /// Defaults to an empty list for older payloads that predate the
        /// building list.
        #[serde(default)]
        buildings: Vec<BuildingView>,
        /// True when more buildings matched than fit in `buildings`.
        ///
        /// Defaults to false for older payloads that predate the building list.
        #[serde(default)]
        buildings_truncated: bool,
    },
    Reject {
        code: String,
        message: String,
    },
    /// Accepted authoritative blueprint placement (D-032).
    ///
    /// Sent only when the whole command succeeded: the package resolved and
    /// validated, policy/age/terrain passed, and the treasury accepted the
    /// first D-028 installment. `placement_checksum` covers the placement store
    /// and `world_checksum` covers the whole world, both as stable hex.
    PlaceBlueprintResult {
        /// Authoritative tick after the accepted placement.
        tick: u64,
        /// Id of the stored placement.
        placement_id: u64,
        /// Canonical `blake3:<hex>` hash that was placed.
        blueprint_hash: String,
        /// Stable checksum of the server placement store.
        placement_checksum: String,
        /// Stable checksum of the whole world.
        world_checksum: String,
        /// Copy of the stored placement without any server filesystem path.
        placement: PlacementView,
    },
    /// Accepted authoritative building move (additive).
    ///
    /// Sent only when an existing placement was relocated. `charge` is always
    /// `0.0`; `placement_checksum` and `world_checksum` are the post-move
    /// stable hex values, and `placement` is the moved record.
    MoveBuildingResult {
        /// Authoritative tick after the accepted move.
        tick: u64,
        /// Id of the relocated placement.
        placement_id: u64,
        /// Canonical `blake3:<hex>` hash of the relocated placement.
        blueprint_hash: String,
        /// Stable checksum of the server placement store.
        placement_checksum: String,
        /// Stable checksum of the whole world.
        world_checksum: String,
        /// Always `0.0`: relocating a building is free.
        charge: f64,
        /// Copy of the moved placement without any server filesystem path.
        placement: PlacementView,
    },
    /// Accepted atomic batch of building relocations (`move_buildings`).
    ///
    /// `tick` advances by one when any entry changed; an all-no-op repeat
    /// returns `changed = false` with the same tick and checksums. `charge` is
    /// always `0.0`, and `moves` preserves request order with one final
    /// placement record per entry.
    MoveBuildingsResult {
        /// Authoritative tick after the accepted batch (or unchanged on no-op).
        tick: u64,
        /// True when at least one entry relocated (and the tick advanced once).
        #[serde(default)]
        changed: bool,
        /// Stable 16-hex checksum of the server placement store.
        placement_checksum: String,
        /// Stable 16-hex checksum of the whole world.
        world_checksum: String,
        /// Always `0.0`: relocating buildings is free.
        charge: f64,
        /// Final placement records in request order.
        moves: Vec<MoveBuildingsEntry>,
    },
    /// Accepted authoritative road-width mutation (additive).
    ///
    /// Sent only when `set_road_width` succeeded. `changed` is true when the
    /// stored width actually changed (and the tick advanced); repeating the
    /// current width returns the same success shape with `changed = false`,
    /// the same tick, and unchanged checksums. `road_checksum` is the stable
    /// 16-hex checksum of the road store, `world_checksum` is the world
    /// checksum at `tick`, and `road` is the updated authoritative segment.
    SetRoadWidthResult {
        /// Authoritative tick after the accepted command.
        tick: u64,
        /// Id of the resized segment.
        road_id: u64,
        /// Width now stored on the segment, in metres.
        width_m: u8,
        /// True when the width changed; false for an idempotent repeat.
        changed: bool,
        /// Stable 16-hex checksum of the road store.
        road_checksum: String,
        /// Stable 16-hex checksum of the whole world.
        world_checksum: String,
        /// Copy of the updated authoritative road segment.
        road: RoadView,
    },
    /// Accepted authoritative workshop recipe mutation (additive).
    ///
    /// Sent only when `set_workshop_recipe` switched one existing workshop
    /// industry site. `recipe_id` and `recipe_name` are the canonical
    /// built-in recipe identity, `site_count` and `workshop_sites` summarise
    /// the industry store, `industry_checksum` is its stable 16-hex checksum,
    /// and `world_checksum` is the world checksum at `tick`.
    SetWorkshopRecipeResult {
        /// Authoritative tick after the accepted command.
        tick: u64,
        /// Placement id of the switched workshop site.
        placement_id: u64,
        /// Canonical built-in recipe id now stored on the site.
        recipe_id: String,
        /// English display name of the recipe.
        recipe_name: String,
        /// Total industry sites in the store after the switch.
        site_count: usize,
        /// Number of workshop sites in the store after the switch.
        workshop_sites: usize,
        /// Stable 16-hex checksum of the industry store.
        industry_checksum: String,
        /// Stable 16-hex checksum of the whole world.
        world_checksum: String,
    },
    /// Accepted advisory blueprint lock or refresh (v0).
    ///
    /// `checksum` is a stable 16-hex FNV over the lock table's sorted
    /// `hash`+`player_id`+`tick`+`expires_tick` records. It is not the world
    /// checksum, which deliberately excludes locks. Expired locks are omitted.
    BlueprintLockResult {
        /// Authoritative tick after the accepted lock.
        tick: u64,
        /// The stored lock, including its refreshed holder label and tick.
        lock: BlueprintLockView,
        /// Number of locks currently held on the server.
        locks_count: usize,
        /// Stable checksum of the whole advisory lock table.
        checksum: String,
    },
    /// Accepted advisory blueprint unlock (v0).
    BlueprintUnlockResult {
        /// Authoritative tick after the accepted unlock.
        tick: u64,
        /// Canonical hash that was released.
        hash: String,
        /// Number of locks still held on the server.
        locks_count: usize,
        /// Stable checksum of the whole advisory lock table.
        checksum: String,
        /// True when an Admin released a lock held by another player.
        #[serde(default)]
        forced: bool,
        /// Player id of the overridden holder when `forced` is true.
        #[serde(default)]
        holder_id: Option<u64>,
    },
    /// Read-only advisory blueprint lock list (v0), ascending hash.
    BlueprintLockList {
        /// Authoritative tick the query was evaluated at (never advanced).
        tick: u64,
        /// Number of retained locks.
        count: usize,
        /// Stable checksum of the whole advisory lock table.
        checksum: String,
        /// Retained locks in ascending canonical hash order.
        locks: Vec<BlueprintLockView>,
    },
    /// One page of recorded placed-building voxel edits (D-038).
    ///
    /// `edits` holds at most [`PLACEMENT_EDITS_PAGE_CAP`] deltas newer than the
    /// request's `after_revision`, in ascending revision order. `revision` is
    /// the placement's current edit revision, so a client can tell whether it
    /// is caught up. `checksum` is the stable placement edit-log checksum.
    PlacementEdits {
        /// Placement id the deltas belong to.
        placement_id: u64,
        /// Current edit revision of the placement.
        revision: u32,
        /// Deltas newer than the request's `after_revision`.
        edits: Vec<PlacementEditView>,
        /// Stable checksum of the placement edit log.
        checksum: String,
    },
    /// Accepted placed-building voxel edit batch (D-038).
    PlacementEditsApplied {
        /// Placement id the batch was applied to.
        placement_id: u64,
        /// Edit revision after the batch.
        revision: u32,
        /// Stable checksum of the placement edit log.
        checksum: String,
    },
    /// Accepted authoritative settlement creation (D-033).
    SettlementFound {
        /// Authoritative tick after the accepted command.
        tick: u64,
        /// Stored settlement record.
        settlement: SettlementView,
        /// Stable checksum of the server settlement store.
        settlement_checksum: String,
        /// Stable checksum of the whole world.
        world_checksum: String,
    },
    /// Accepted settlement membership mutation (D-033).
    SettlementUpdated {
        /// Authoritative tick after the accepted command.
        tick: u64,
        /// Updated settlement record.
        settlement: SettlementView,
        /// Stable checksum of the server settlement store.
        settlement_checksum: String,
        /// Stable checksum of the whole world.
        world_checksum: String,
    },
    /// Settlement containing a world cell, when one exists.
    SettlementAt {
        /// Authoritative tick.
        tick: u64,
        /// Whether a settlement contains the cell.
        found: bool,
        /// The nearest containing settlement, or `null` when `found` is false.
        settlement: Option<SettlementView>,
    },
    /// Read-only settlement list.
    ///
    /// `settlements` holds at most one page in ascending id order. `matched`
    /// is the total number of records with `id > after_id` before the page
    /// limit; `next_after` is the last returned id, or the request's
    /// `after_id` (0 when absent) for an empty page; `has_more` reports
    /// whether records remain after the page. `count` is the page length.
    SettlementList {
        /// Authoritative tick.
        tick: u64,
        /// Number of records in this page.
        count: usize,
        /// Total matching records before the page limit (saturating `u32`).
        matched: u32,
        /// Exclusive cursor for the next page: the last returned id, or the
        /// request's `after_id`/0 when the page is empty.
        next_after: u64,
        /// Whether more matching records follow this page.
        has_more: bool,
        /// Stable checksum of the server settlement store, or `"0000000000000000"` when absent.
        checksum: String,
        /// Records in ascending id order.
        settlements: Vec<SettlementView>,
    },
    /// Read-only player registry roster.
    ///
    /// `players` holds at most one page in ascending id order. `matched` is
    /// the total number of records with `id > after_id` before the page limit;
    /// `next_after` is the last returned id, or the request's `after_id` (0
    /// when absent) for an empty page; `has_more` reports whether records
    /// remain after the page. `count` is the page length. Names are display
    /// labels only; authorization uses ids.
    PlayerList {
        /// Authoritative tick.
        tick: u64,
        /// Number of records in this page.
        count: usize,
        /// Total matching records before the page limit (saturating `u32`).
        matched: u32,
        /// Exclusive cursor for the next page: the last returned id, or the
        /// request's `after_id`/0 when the page is empty.
        next_after: u64,
        /// Whether more matching records follow this page.
        has_more: bool,
        /// Stable checksum of the player registry (16 hex).
        checksum: String,
        /// Records in ascending id order.
        players: Vec<PlayerView>,
    },
    /// Bounded per-session audit ring (Admin only).
    ///
    /// `entries` are the retained ring, oldest first, truncated to the newest
    /// `limit` entries that match the optional filters. The envelope `checksum`
    /// covers the whole retained ring *before* this query was recorded, so it
    /// stays a pure function of the audited commands. The ring is per-session,
    /// in-memory, and not saved.
    AuditLog {
        /// Authoritative tick the query was evaluated at.
        tick: u64,
        /// Maximum entries the session ring retains.
        capacity: usize,
        /// FNV-1a checksum over the retained ring before this query.
        checksum: String,
        /// Total entries that matched the filters, before `limit` was applied.
        matched: u32,
        /// Matching entries, oldest first, at most `limit`.
        entries: Vec<AuditLogEntry>,
    },
    /// Read-only preview of a bounded Admin journal rollback (D-040).
    ///
    /// The listener selects the newest retained boundary whose `last_seq` is at
    /// or before `through_seq`. `boundary_tick` and `boundary_last_seq` identify
    /// that boundary; when no boundary applies they stay `None`/`0` and the
    /// preview is rejected with [`codes::JOURNAL_BOUNDARY_MISSING`]. `checksum`
    /// is the deterministic post-rollback world checksum the apply step must
    /// echo back, and `epoch` is the current journal epoch. A preview mutates
    /// nothing: it does not advance the tick, restore a save, or write the
    /// journal.
    JournalRollbackPreview {
        /// Requested journal sequence bound.
        through_seq: u64,
        /// Tick of the selected boundary, if one was found.
        boundary_tick: Option<u64>,
        /// Journal sequence of the selected boundary.
        boundary_last_seq: u64,
        /// Entries that would be discarded after the boundary (exact count).
        discarded_entries: u64,
        /// Distinct discarded command tags, first-seen order, at most
        /// [`JOURNAL_ROLLBACK_TAG_CAP`].
        discarded_tags: Vec<String>,
        /// Deterministic preview checksum over the proposed world state.
        checksum: String,
        /// Journal epoch the preview was evaluated in.
        epoch: u64,
    },
    /// Accepted bounded Admin journal rollback (D-040).
    ///
    /// The report names the boundary that was applied, how many journal entries
    /// were discarded from the active replay path (entries are retained for
    /// audit), the post-rollback world checksum, and the incremented journal
    /// epoch.
    JournalRollbackApplied {
        /// Requested journal sequence bound.
        through_seq: u64,
        /// Tick of the applied boundary.
        boundary_tick: u64,
        /// Journal sequence of the applied boundary.
        boundary_last_seq: u64,
        /// Entries discarded from the active replay path (exact count).
        discarded_entries: u64,
        /// World checksum after the rollback, matching the preview.
        checksum: String,
        /// Journal epoch after the rollback.
        epoch: u64,
    },
    /// Vote snapshot/status, sent after every accepted vote command.
    ///
    /// `online` is the roster snapshot at vote start (the denominator), `clock`
    /// is the server clock in seconds, and `checksum` is the vote-state golden.
    TimeVoteStatus {
        vote_id: u64,
        state: String,
        action: Option<String>,
        initiator: String,
        yes: u32,
        no: u32,
        online: u32,
        started_tick: u64,
        ends_tick: u64,
        cooldown_until: u64,
        paused: bool,
        clock: u64,
        checksum: String,
    },
    /// Targeted disconnect sent to a kicked player before the socket closes
    /// (D-041). The player must authenticate again; no resume window opens.
    Kicked {
        /// Operator-supplied or default reason.
        reason: String,
    },
    /// Result reported to the Admin that issued `kick`.
    KickReport {
        /// Target player identity.
        player_id: u64,
        /// Live connections that were disconnected.
        disconnected: u32,
        /// Reason echoed from the command.
        reason: String,
    },
    /// Result of an Admin `ban`/`unban` (D-041).
    ///
    /// `banned` is the resulting state for the account, `changed` whether the
    /// list actually moved, and `bans` the size of the persisted list. Nothing
    /// here is journaled or part of the world checksum.
    BanReport {
        /// Namespaced account identity.
        account_id: String,
        /// Whether the account is banned after the command.
        banned: bool,
        /// Whether this command changed the persisted list.
        changed: bool,
        /// Bans currently installed.
        bans: u32,
        /// Expiry in seconds since the Unix epoch; `None` is permanent.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        expires_at: Option<u64>,
    },
    /// Result of an Admin `ban_ip`/`unban_ip` (D-041).
    ///
    /// Mirrors [`ServerMessage::BanReport`] for the address list. Nothing here
    /// is journaled or part of the world checksum.
    IpBanReport {
        /// Normalized address text.
        ip: String,
        /// Whether the address is banned after the command.
        banned: bool,
        /// Whether this command changed the persisted list.
        changed: bool,
        /// IP bans currently installed.
        ip_bans: u32,
        /// Expiry in seconds since the Unix epoch; `None` is permanent.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        expires_at: Option<u64>,
    },
    /// Bounded ban registry snapshot (Admin only, D-041).
    ///
    /// Identity bans first, then IP bans, each in stable order. Older clients
    /// that only read `bans`/`count` remain valid because the additive fields
    /// (`ip_bans`, `ip_count`, `truncated`, and per-record `created_by`) have
    /// serde defaults.
    BanListReport {
        /// Installed identity bans on this page, ascending by account id.
        bans: Vec<BanListEntry>,
        /// Number of identity entries; equals `bans.len()`.
        count: u32,
        /// Installed IP bans on this page, ascending by normalized-address text.
        #[serde(default)]
        ip_bans: Vec<IpBanListEntry>,
        /// Number of IP entries; equals `ip_bans.len()`.
        #[serde(default)]
        ip_count: u32,
        /// True when more records exist than fit on this page.
        #[serde(default)]
        truncated: bool,
    },
    Goodbye,
}

/// Default radius used when a peer omits `interest_radius_m` (older payloads).
fn default_interest_radius() -> f32 {
    DEFAULT_INTEREST_RADIUS_M as f32
}

/// Serde default for the additive `server_status.lock_lease_ticks` field.
///
/// Mirrors [`crate::world::DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS`]; kept local so
/// this wire type does not depend on the world module.
fn default_lock_lease_ticks() -> u64 {
    300
}

/// Write one length-prefixed frame.
pub fn write_frame<W: Write>(writer: &mut W, payload: &[u8]) -> Result<(), FrameError> {
    if payload.is_empty() {
        return Err(FrameError::ZeroLength);
    }
    if payload.len() > MAX_FRAME_LEN {
        return Err(FrameError::Oversized { len: payload.len() });
    }
    let length =
        u32::try_from(payload.len()).map_err(|_| FrameError::Oversized { len: payload.len() })?;
    writer.write_all(&length.to_be_bytes())?;
    writer.write_all(payload)?;
    writer.flush()?;
    Ok(())
}

/// Read one length-prefixed frame. A clean EOF at the header boundary is
/// reported as `frame.truncated` in v0; callers with a known frame count
/// (the loopback harness) never rely on an EOF sentinel.
pub fn read_frame<R: Read>(reader: &mut R) -> Result<Vec<u8>, FrameError> {
    let mut header = [0u8; 4];
    let header_read = read_fully(reader, &mut header)?;
    if header_read < header.len() {
        return Err(FrameError::Truncated {
            expected: header.len(),
            actual: header_read,
        });
    }

    let length = u32::from_be_bytes(header) as usize;
    if length == 0 {
        return Err(FrameError::ZeroLength);
    }
    if length > MAX_FRAME_LEN {
        return Err(FrameError::Oversized { len: length });
    }

    let mut payload = vec![0u8; length];
    let payload_read = read_fully(reader, &mut payload)?;
    if payload_read < length {
        return Err(FrameError::Truncated {
            expected: length,
            actual: payload_read,
        });
    }
    Ok(payload)
}

/// Serialize a message to a JSON payload.
pub fn encode_json<T: Serialize>(message: &T) -> Result<Vec<u8>, FrameError> {
    serde_json::to_vec(message).map_err(|error| FrameError::InvalidJson {
        message: error.to_string(),
    })
}

/// Deserialize a JSON payload as UTF-8.
pub fn decode_json<T: DeserializeOwned>(payload: &[u8]) -> Result<T, FrameError> {
    let text = std::str::from_utf8(payload).map_err(|error| FrameError::InvalidUtf8 {
        offset: error.valid_up_to(),
    })?;
    serde_json::from_str(text).map_err(|error| FrameError::InvalidJson {
        message: error.to_string(),
    })
}

/// Write a message as one JSON frame.
pub fn write_json_frame<W: Write, T: Serialize>(
    writer: &mut W,
    message: &T,
) -> Result<(), FrameError> {
    let payload = encode_json(message)?;
    write_frame(writer, &payload)
}

/// Read one frame and decode it as JSON.
pub fn read_json_frame<R: Read, T: DeserializeOwned>(reader: &mut R) -> Result<T, FrameError> {
    let payload = read_frame(reader)?;
    decode_json(&payload)
}

/// Decode a client command with stable errors for unknown tags and bad fields.
pub fn decode_client_command(payload: &[u8]) -> Result<ClientCommand, Rejection> {
    let text = std::str::from_utf8(payload).map_err(|error| {
        Rejection::new(
            codes::COMMAND_INVALID_JSON,
            format!("payload is not UTF-8 at byte {}", error.valid_up_to()),
        )
    })?;

    let value: serde_json::Value = serde_json::from_str(text)
        .map_err(|error| Rejection::new(codes::COMMAND_INVALID_JSON, error.to_string()))?;

    let tag = value
        .get("type")
        .and_then(serde_json::Value::as_str)
        .ok_or_else(|| {
            Rejection::new(
                codes::COMMAND_INVALID_FIELDS,
                "command object requires a string `type` field",
            )
        })?;

    const KNOWN_TAGS: &[&str] = &[
        "hello",
        "auth_join",
        "resume",
        "ping",
        "chat",
        "chat_since",
        "time_control",
        "time_vote",
        "set_tax",
        "place_road",
        "set_road_width",
        "set_workshop_recipe",
        "set_interest",
        "place_blueprint",
        "move_building",
        "move_buildings",
        "found_settlement",
        "settlement_list",
        "player_list",
        "settlement_invite",
        "settlement_set_role",
        "settlement_remove_member",
        "settlement_claim",
        "settlement_at",
        "settlement_rename",
        "settlement_transfer",
        "settlement_set_tax",
        "settlement_release",
        "blueprint_lock",
        "blueprint_unlock",
        "blueprint_locks",
        "edit_placement_voxels",
        "placement_edits",
        "audit_log",
        "journal_rollback_preview",
        "journal_rollback_apply",
        "content_definition",
        "server_status",
        "logout",
        "kick",
        "ban",
        "unban",
        "ban_ip",
        "unban_ip",
        "list_bans",
        "disconnect",
    ];
    if !KNOWN_TAGS.contains(&tag) {
        return Err(Rejection::new(
            codes::COMMAND_UNKNOWN_TAG,
            format!("unknown command tag `{}`", truncate_for_message(tag)),
        ));
    }

    if tag == "auth_join" {
        validate_auth_join_fields(&value)?;
    }
    if tag == "kick" {
        validate_kick_fields(&value)?;
    }

    serde_json::from_value(value)
        .map_err(|error| Rejection::new(codes::COMMAND_INVALID_FIELDS, error.to_string()))
}

/// Reject unknown fields and malformed account credentials before serde.
fn validate_auth_join_fields(value: &serde_json::Value) -> Result<(), Rejection> {
    let Some(object) = value.as_object() else {
        return Err(Rejection::new(
            codes::COMMAND_INVALID_FIELDS,
            "auth_join must be an object",
        ));
    };
    if object.len() != 3
        || !object.contains_key("type")
        || !object.contains_key("account")
        || !object.contains_key("credential")
    {
        return Err(Rejection::new(
            codes::COMMAND_INVALID_FIELDS,
            "auth_join accepts exactly type, account, and credential",
        ));
    }
    let account = object["account"].as_str().unwrap_or("");
    let credential = object["credential"].as_str().unwrap_or("");
    if account.trim().is_empty()
        || account.chars().count() > MAX_AUTH_ACCOUNT_CHARS
        || account.chars().any(char::is_control)
    {
        return Err(Rejection::new(
            codes::AUTH_INVALID,
            "account is empty, too long, or contains control characters",
        ));
    }
    if credential.is_empty()
        || credential.len() > MAX_AUTH_CREDENTIAL_CHARS
        || credential.chars().any(char::is_control)
    {
        return Err(Rejection::new(
            codes::AUTH_INVALID,
            "credential is empty, too long, or contains control characters",
        ));
    }
    Ok(())
}

/// Bound the optional operator-supplied kick reason before it is echoed,
/// audited, and broadcast to the target.
fn validate_kick_fields(value: &serde_json::Value) -> Result<(), Rejection> {
    let Some(object) = value.as_object() else {
        return Err(Rejection::new(
            codes::COMMAND_INVALID_FIELDS,
            "kick must be an object",
        ));
    };
    let Some(reason) = object.get("reason").and_then(serde_json::Value::as_str) else {
        return Ok(());
    };
    if reason.chars().count() > MAX_KICK_REASON_CHARS || reason.chars().any(char::is_control) {
        return Err(Rejection::new(
            codes::COMMAND_INVALID_FIELDS,
            format!(
                "kick reason must be at most {MAX_KICK_REASON_CHARS} characters and contain no control characters"
            ),
        ));
    }
    Ok(())
}

/// Bound client-provided text before it is echoed in a rejection message.
///
/// The input is sliced on character boundaries, so multi-byte text is never
/// split; the appended ellipsis marks that the tag was shortened.
fn truncate_for_message(value: &str) -> String {
    let mut source = value.chars();
    let truncated: String = source.by_ref().take(MAX_ECHO_CHARS).collect();
    if source.next().is_some() {
        format!("{truncated}…")
    } else {
        truncated
    }
}

/// Validate a hello payload. Version is checked before content.
pub fn validate_hello(
    protocol_version: u16,
    content_hash: &str,
    player_name: &str,
) -> Result<(), Rejection> {
    if protocol_version != PROTOCOL_VERSION {
        return Err(Rejection::new(
            codes::PROTOCOL_VERSION_MISMATCH,
            format!(
                "protocol version {protocol_version} is not supported; server speaks {PROTOCOL_VERSION}"
            ),
        ));
    }
    validate_player_name(player_name)?;
    validate_content_hash(content_hash)?;
    Ok(())
}

pub fn validate_player_name(player_name: &str) -> Result<(), Rejection> {
    if player_name.trim().is_empty() {
        return Err(Rejection::new(
            codes::PLAYER_NAME_EMPTY,
            "player name must not be empty",
        ));
    }
    if player_name.chars().count() > MAX_PLAYER_NAME_CHARS {
        return Err(Rejection::new(
            codes::PLAYER_NAME_TOO_LONG,
            format!("player name must be at most {MAX_PLAYER_NAME_CHARS} characters"),
        ));
    }
    if player_name.chars().any(|character| character.is_control()) {
        return Err(Rejection::new(
            codes::PLAYER_NAME_INVALID,
            "player name must not contain control characters",
        ));
    }
    Ok(())
}

pub fn validate_content_hash(content_hash: &str) -> Result<(), Rejection> {
    let valid = content_hash.len() == 64
        && content_hash
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte));
    if !valid {
        return Err(Rejection::new(
            codes::CONTENT_HASH_INVALID,
            "content hash must be 64 lowercase hexadecimal characters",
        ));
    }
    Ok(())
}

pub fn validate_tax_rates(resident_rate: u16, business_rate: u16) -> Result<(), Rejection> {
    if resident_rate > MAX_TAX_RATE || business_rate > MAX_TAX_RATE {
        return Err(Rejection::new(
            codes::TAX_RATE_OUT_OF_RANGE,
            format!(
                "tax rates must be within 0..={MAX_TAX_RATE} (resident={resident_rate}, business={business_rate})"
            ),
        ));
    }
    Ok(())
}

pub fn validate_road(start: [i32; 2], end: [i32; 2]) -> Result<(), Rejection> {
    for coordinate in [start[0], start[1], end[0], end[1]] {
        if !(-MAX_WORLD_COORD..=MAX_WORLD_COORD).contains(&coordinate) {
            return Err(Rejection::new(
                codes::ROAD_OUT_OF_BOUNDS,
                format!("road coordinate {coordinate} is outside ±{MAX_WORLD_COORD}"),
            ));
        }
    }

    let dx = (i64::from(end[0]) - i64::from(start[0])).abs();
    let dy = (i64::from(end[1]) - i64::from(start[1])).abs();
    if dx == 0 && dy == 0 {
        return Err(Rejection::new(
            codes::ROAD_EMPTY,
            "road start and end must differ",
        ));
    }
    if dx.max(dy) > i64::from(MAX_ROAD_LENGTH) {
        return Err(Rejection::new(
            codes::ROAD_TOO_LONG,
            format!(
                "road length {} exceeds the maximum of {MAX_ROAD_LENGTH} cells",
                dx.max(dy)
            ),
        ));
    }
    Ok(())
}

/// Validate a `set_road_width` payload before the executor touches a store.
///
/// The road id must be positive and the width must be within the core road
/// range (`MIN_ROAD_WIDTH_M..=MAX_ROAD_WIDTH_M`, i.e. 2..=24 m). Store
/// lookup of `road_id` happens later and reports [`codes::ROAD_UNKNOWN_ID`].
pub fn validate_set_road_width(road_id: u64, width_m: u8) -> Result<(), Rejection> {
    if road_id == 0 {
        return Err(Rejection::new(
            codes::ROAD_INVALID_ID,
            "road_id must be greater than zero",
        ));
    }
    let min = core_city::road::MIN_ROAD_WIDTH_M;
    let max = core_city::road::MAX_ROAD_WIDTH_M;
    if !(min..=max).contains(&width_m) {
        return Err(Rejection::new(
            codes::ROAD_INVALID_WIDTH,
            format!("road width {width_m} m is outside {min}..={max} m"),
        ));
    }
    Ok(())
}

/// Validate a `set_workshop_recipe` payload before the executor touches a
/// store.
///
/// `placement_id` must be positive; `recipe_id` must be 1–64 printable
/// characters after trimming. Built-in recipe lookup happens later and reports
/// [`codes::RECIPE_UNKNOWN`] / [`codes::RECIPE_NOT_WORKSHOP_RECIPE`], and site
/// lookup reports the bridge-compatible site codes.
pub fn validate_set_workshop_recipe(placement_id: u64, recipe_id: &str) -> Result<(), Rejection> {
    if placement_id == 0 {
        return Err(Rejection::new(
            codes::RECIPE_INVALID_PLACEMENT,
            "placement_id must be greater than zero",
        ));
    }
    let trimmed = recipe_id.trim();
    if trimmed.is_empty() || trimmed.chars().count() > 64 || trimmed.chars().any(char::is_control) {
        return Err(Rejection::new(
            codes::RECIPE_INVALID_ID,
            "recipe_id must be 1..=64 printable characters",
        ));
    }
    Ok(())
}

/// Validate a set-interest payload.
///
/// The centre must be finite and representable as `f32` (the executor stores
/// it that way); the radius must be finite and within
/// `0..=MAX_INTEREST_RADIUS_M`. Out-of-range radii are rejected, never
/// clamped, so a client cannot believe it has a larger view than it does.
pub fn validate_interest(center_x: f64, center_z: f64, radius_m: f64) -> Result<(), Rejection> {
    if !center_x.is_finite()
        || !center_z.is_finite()
        || !(center_x as f32).is_finite()
        || !(center_z as f32).is_finite()
    {
        return Err(Rejection::new(
            codes::INTEREST_INVALID_CENTER,
            "interest centre must be finite",
        ));
    }
    if !radius_m.is_finite() || !(0.0..=MAX_INTEREST_RADIUS_M).contains(&radius_m) {
        return Err(Rejection::new(
            codes::INTEREST_RADIUS_OUT_OF_RANGE,
            format!("interest radius must be within 0..={MAX_INTEREST_RADIUS_M} m"),
        ));
    }
    Ok(())
}

/// Normalize a `place_blueprint` package hash.
///
/// Accepts the canonical `blake3:<64 lowercase hex>` form used by the library
/// and the bare 64-lowercase-hex form for convenience. Uppercase hex, paths,
/// traversal, and any other shape are rejected. The returned string is the
/// canonical prefixed form used as the library address.
pub fn normalize_blueprint_hash(hash: &str) -> Result<String, Rejection> {
    let hex = hash.strip_prefix(BLUEPRINT_HASH_PREFIX).unwrap_or(hash);
    let valid = hex.len() == 64
        && hex
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte));
    if !valid {
        return Err(Rejection::new(
            codes::PLACEMENT_HASH_INVALID,
            "blueprint hash must be `blake3:` followed by 64 lowercase hexadecimal characters",
        ));
    }
    Ok(format!("{BLUEPRINT_HASH_PREFIX}{hex}"))
}

/// Validate a `place_blueprint` payload before the executor touches a store.
///
/// The package hash is normalized; coordinates must be finite, fit in `f32`,
/// and stay within [`MAX_WORLD_COORD`]; the rotation must be a multiple of 90
/// degrees. Payload validation is store-independent, so it runs before the
/// library lookup.
pub fn validate_place_blueprint(
    blueprint_hash: &str,
    x: f64,
    z: f64,
    rotation: i32,
) -> Result<(), Rejection> {
    normalize_blueprint_hash(blueprint_hash)?;
    validate_placement_target(x, z, rotation)
}

/// Validate a `move_building` target before the executor touches a store.
///
/// The placement id is checked against the world's store (an unknown id is
/// [`codes::MOVE_UNKNOWN_PLACEMENT`]); the target coordinates must be finite,
/// fit in `f32`, and stay within [`MAX_WORLD_COORD`], and the rotation must be
/// a multiple of 90 degrees. Store-independent, so it runs first.
pub fn validate_move_building(x: f64, z: f64, rotation: i32) -> Result<(), Rejection> {
    validate_placement_target(x, z, rotation)
}

/// Validate a `move_buildings` batch before the executor touches a store.
///
/// Structural checks run first in a fixed order: an empty batch rejects
/// [`codes::MOVE_BATCH_EMPTY`], a batch larger than [`MOVE_BATCH_CAP`] rejects
/// [`codes::MOVE_BATCH_TOO_LARGE`], and a repeated `placement_id` rejects
/// [`codes::MOVE_BATCH_DUPLICATE_PLACEMENT`] (the second occurrence in request
/// order names the id). Every entry then shares [`validate_move_building`]
/// coordinates/rotation validation in request order. Entity existence, locks,
/// settlements, completion, policy, and final overlap checks are executor-owned.
pub fn validate_move_buildings(moves: &[MoveBuildingRequest]) -> Result<(), Rejection> {
    if moves.is_empty() {
        return Err(Rejection::new(
            codes::MOVE_BATCH_EMPTY,
            "move_buildings requires at least one move",
        ));
    }
    if moves.len() > MOVE_BATCH_CAP {
        return Err(Rejection::new(
            codes::MOVE_BATCH_TOO_LARGE,
            format!(
                "move_buildings accepts at most {MOVE_BATCH_CAP} moves; got {}",
                moves.len()
            ),
        ));
    }
    for (index, entry) in moves.iter().enumerate() {
        if moves[..index]
            .iter()
            .any(|previous| previous.placement_id == entry.placement_id)
        {
            return Err(Rejection::new(
                codes::MOVE_BATCH_DUPLICATE_PLACEMENT,
                format!(
                    "placement {} appears more than once in move_buildings",
                    entry.placement_id
                ),
            ));
        }
    }
    for entry in moves {
        validate_move_building(entry.x, entry.z, entry.rotation)?;
    }
    Ok(())
}

fn validate_placement_target(x: f64, z: f64, rotation: i32) -> Result<(), Rejection> {
    for (axis, value) in [("x", x), ("z", z)] {
        if !value.is_finite() || !(value as f32).is_finite() {
            return Err(Rejection::new(
                codes::PLACEMENT_OUT_OF_RANGE,
                format!("placement {axis} must be finite"),
            ));
        }
        if value.abs() > f64::from(MAX_WORLD_COORD) {
            return Err(Rejection::new(
                codes::PLACEMENT_OUT_OF_RANGE,
                format!("placement {axis} {value} is outside ±{MAX_WORLD_COORD} m"),
            ));
        }
    }
    if rotation.rem_euclid(90) != 0 {
        return Err(Rejection::new(
            codes::PLACEMENT_ROTATION_INVALID,
            format!("placement rotation {rotation} is not a multiple of 90 degrees"),
        ));
    }
    Ok(())
}

/// Seed-derived configuration for a server session.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SessionConfig {
    pub seed: u64,
    pub population: u32,
    pub starting_balance: i64,
}

impl SessionConfig {
    pub fn for_seed(seed: u64) -> Self {
        let mixed = mix64(seed);
        Self {
            seed,
            population: 1_000 + (mixed % 9_001) as u32,
            starting_balance: 250_000,
        }
    }
}

impl Default for SessionConfig {
    fn default() -> Self {
        Self::for_seed(LOOPBACK_SEED)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct HelloState {
    content_hash: String,
    player_name: String,
}

/// Authoritative state for one client connection in protocol v0.
#[derive(Debug, Clone)]
pub struct Session {
    config: SessionConfig,
    session_id: String,
    hello: Option<HelloState>,
    tick: u64,
    population: u32,
    balance: i64,
    resident_rate: u16,
    business_rate: u16,
    roads: u32,
    paused: bool,
    speed: u8,
    closed: bool,
}

impl Session {
    pub fn new(seed: u64) -> Self {
        Self::with_config(SessionConfig::for_seed(seed))
    }

    pub fn with_config(config: SessionConfig) -> Self {
        let session_id = session_id_for_seed(config.seed);
        Self {
            population: config.population,
            balance: config.starting_balance,
            config,
            session_id,
            hello: None,
            tick: 0,
            resident_rate: 10,
            business_rate: 10,
            roads: 0,
            paused: false,
            speed: 1,
            closed: false,
        }
    }

    pub fn session_id(&self) -> &str {
        &self.session_id
    }

    pub fn tick(&self) -> u64 {
        self.tick
    }

    pub fn is_closed(&self) -> bool {
        self.closed
    }

    /// Deterministic checksum of the authoritative aggregate state.
    pub fn checksum(&self) -> String {
        let mut hash = fnv_update(FNV_OFFSET, &self.config.seed.to_le_bytes());
        hash = fnv_update(hash, &self.tick.to_le_bytes());
        hash = fnv_update(hash, &self.population.to_le_bytes());
        hash = fnv_update(hash, &self.balance.to_le_bytes());
        hash = fnv_update(hash, &self.resident_rate.to_le_bytes());
        hash = fnv_update(hash, &self.business_rate.to_le_bytes());
        hash = fnv_update(hash, &self.roads.to_le_bytes());
        hash = fnv_update(hash, &[u8::from(self.paused), self.speed]);
        if let Some(hello) = &self.hello {
            hash = fnv_update(hash, hello.content_hash.as_bytes());
            hash = fnv_update(hash, hello.player_name.as_bytes());
        }
        format!("{hash:016x}")
    }

    /// Validate and apply one command. Rejections never mutate state and never
    /// panic.
    pub fn handle(&mut self, command: ClientCommand) -> Vec<ServerMessage> {
        if self.closed {
            return reject(codes::SESSION_CLOSED, "session is already closed");
        }

        match command {
            ClientCommand::AuthJoin { .. } => reject(
                crate::auth::codes::AUTH_REQUIRED,
                "authentication is not available on the transport-only session",
            ),
            ClientCommand::Hello {
                protocol_version,
                content_hash,
                player_name,
            } => {
                if self.hello.is_some() {
                    return reject(codes::HELLO_DUPLICATE, "hello was already accepted");
                }
                if let Err(rejection) =
                    validate_hello(protocol_version, &content_hash, &player_name)
                {
                    return vec![rejection.into_message()];
                }
                self.hello = Some(HelloState {
                    content_hash,
                    player_name,
                });
                vec![ServerMessage::Welcome {
                    session_id: self.session_id.clone(),
                    session_token: self.session_id.clone(),
                    tick: self.tick,
                    protocol_version: PROTOCOL_VERSION,
                    resumed: false,
                    // The transport-only session has no chat log.
                    chat_seq: 0,
                }]
            }
            ClientCommand::Resume { .. } => reject(
                codes::RESUME_UNAVAILABLE,
                "resume is not supported by the transport-only session",
            ),
            ClientCommand::Logout => reject(
                crate::auth::codes::AUTH_REQUIRED,
                "this server has no account store",
            ),
            ClientCommand::Disconnect => {
                self.closed = true;
                vec![ServerMessage::Goodbye]
            }
            _ if self.hello.is_none() => reject(
                codes::HELLO_REQUIRED,
                format!("`{}` requires a successful hello first", command.tag()),
            ),
            ClientCommand::Ping { nonce } => vec![ServerMessage::Pong { nonce }],
            ClientCommand::TimeControl { action } => {
                match action {
                    TimeAction::Pause => self.paused = true,
                    TimeAction::Resume => {
                        self.paused = false;
                        self.speed = 1;
                    }
                    TimeAction::Step => {}
                    TimeAction::Speed1x => {
                        self.paused = false;
                        self.speed = 1;
                    }
                    TimeAction::Speed2x => {
                        self.paused = false;
                        self.speed = 2;
                    }
                    TimeAction::Speed4x => {
                        self.paused = false;
                        self.speed = 4;
                    }
                }
                self.tick = self.tick.saturating_add(1);
                vec![self.snapshot()]
            }
            ClientCommand::TimeVote { .. } => reject(
                codes::VOTE_UNAVAILABLE,
                "time votes require the authoritative executor, not the transport-only session",
            ),
            ClientCommand::SetTax {
                resident_rate,
                business_rate,
            } => {
                if let Err(rejection) = validate_tax_rates(resident_rate, business_rate) {
                    return vec![rejection.into_message()];
                }
                self.resident_rate = resident_rate;
                self.business_rate = business_rate;
                self.tick = self.tick.saturating_add(1);
                vec![self.snapshot()]
            }
            ClientCommand::PlaceRoad { start, end } => {
                if let Err(rejection) = validate_road(start, end) {
                    return vec![rejection.into_message()];
                }
                self.roads = self.roads.saturating_add(1);
                self.tick = self.tick.saturating_add(1);
                vec![self.snapshot()]
            }
            ClientCommand::SetRoadWidth { .. } => reject(
                codes::ROAD_WIDTH_UNAVAILABLE,
                "road width changes require the authoritative executor with a road store, not the transport-only session",
            ),
            ClientCommand::SetWorkshopRecipe { .. } => reject(
                codes::RECIPE_UNAVAILABLE,
                "workshop recipe changes require the authoritative executor with an industry store, not the transport-only session",
            ),
            ClientCommand::SetInterest { .. } => reject(
                codes::INTEREST_UNAVAILABLE,
                "interest filtering requires the authoritative executor, not the transport-only session",
            ),
            ClientCommand::Ban { .. }
            | ClientCommand::Unban { .. }
            | ClientCommand::BanIp { .. }
            | ClientCommand::UnbanIp { .. }
            | ClientCommand::ListBans => reject(
                crate::world::codes::FORBIDDEN,
                "ban requires the shared listener and an authenticated admin",
            ),
            ClientCommand::PlaceBlueprint { .. } => reject(
                codes::PLACEMENT_UNAVAILABLE,
                "blueprint placement requires the authoritative executor with a package library, not the transport-only session",
            ),
            ClientCommand::MoveBuilding { .. } => reject(
                codes::MOVE_UNAVAILABLE,
                "building moves require the authoritative executor with a placement store, not the transport-only session",
            ),
            ClientCommand::MoveBuildings { .. } => reject(
                codes::MOVE_UNAVAILABLE,
                "batch building moves require the authoritative executor with a placement store, not the transport-only session",
            ),
            ClientCommand::PlayerList { .. } => reject(
                codes::PLAYER_UNAVAILABLE,
                "player roster requires the authoritative executor with a player registry, not the transport-only session",
            ),
            ClientCommand::FoundSettlement { .. }
            | ClientCommand::SettlementList { .. }
            | ClientCommand::SettlementInvite { .. }
            | ClientCommand::SettlementSetRole { .. }
            | ClientCommand::SettlementRemoveMember { .. }
            | ClientCommand::SettlementClaim { .. }
            | ClientCommand::SettlementAt { .. }
            | ClientCommand::SettlementRename { .. }
            | ClientCommand::SettlementTransfer { .. }
            | ClientCommand::SettlementSetTax { .. }
            | ClientCommand::SettlementRelease { .. } => reject(
                codes::SETTLEMENT_UNAVAILABLE,
                "settlements require the authoritative executor with a player registry, not the transport-only session",
            ),
            ClientCommand::Chat { .. } | ClientCommand::ChatSince { .. } => reject(
                codes::CHAT_UNAVAILABLE,
                "chat requires the authoritative executor with a player registry, not the transport-only session",
            ),
            ClientCommand::AuditLog { .. } => reject(
                codes::AUDIT_UNAVAILABLE,
                "audit queries require the authoritative executor, not the transport-only session",
            ),
            ClientCommand::JournalRollbackPreview { .. }
            | ClientCommand::JournalRollbackApply { .. } => reject(
                codes::JOURNAL_UNAVAILABLE,
                "journal rollback requires a configured journal boundary ring, not the transport-only session",
            ),
            ClientCommand::Kick { .. } => reject(
                crate::auth::codes::AUTH_REQUIRED,
                "kick requires the authenticated listener, not the transport-only session",
            ),
            ClientCommand::ContentDefinition { .. } => reject(
                codes::CONTENT_DEFINITION_UNAVAILABLE,
                "content definition reads require the authoritative executor, not the transport-only session",
            ),
            ClientCommand::ServerStatus => reject(
                codes::STATUS_UNAVAILABLE,
                "server status requires the authoritative executor, not the transport-only session",
            ),
            ClientCommand::BlueprintLock { .. }
            | ClientCommand::BlueprintUnlock { .. }
            | ClientCommand::BlueprintLocks => reject(
                codes::BLUEPRINT_UNAVAILABLE,
                "blueprint locks require the authoritative executor with a player identity, not the transport-only session",
            ),
            ClientCommand::EditPlacementVoxels { .. } | ClientCommand::PlacementEdits { .. } => reject(
                codes::BLUEPRINT_EDIT_UNAVAILABLE,
                "placed-building voxel edits require an authoritative placement edit log, not the transport-only session",
            ),
        }
    }

    fn snapshot(&self) -> ServerMessage {
        ServerMessage::Snapshot {
            tick: self.tick,
            population: self.population,
            balance: self.balance,
            checksum: self.checksum(),
            // The transport-only session has no interest state; it answers
            // with the default viewport and its aggregate road count.
            interest_center: [0.0, 0.0],
            interest_radius_m: default_interest_radius(),
            visible_roads: self.roads,
            // The transport-only session has no chat log.
            chat_seq: 0,
            // The transport-only session has no time control, so it is never
            // paused.
            paused: false,
        }
    }
}

/// Result of a successful loopback smoke run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LoopbackReport {
    /// Application frames exchanged in both directions.
    pub frames: u64,
    pub checksum: String,
    pub session_id: String,
}

/// Run one deterministic client/server exchange over TCP loopback:
/// hello → welcome, ping → pong, set_tax → snapshot, disconnect → goodbye.
///
/// Both sides use bounded socket timeouts; the harness never sleeps.
pub fn run_loopback_smoke() -> io::Result<LoopbackReport> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let address = listener.local_addr()?;

    let server = thread::spawn(move || serve_loopback(listener));
    let client_result = run_loopback_client(address);
    let server_result = server
        .join()
        .map_err(|_| io::Error::other("loopback server thread panicked"))?;

    client_result?;
    server_result
}

fn serve_loopback(listener: TcpListener) -> io::Result<LoopbackReport> {
    let (stream, _peer) = listener.accept()?;
    let (session, frames) = serve_stream(stream, LOOPBACK_SEED)?;

    Ok(LoopbackReport {
        frames,
        checksum: session.checksum(),
        session_id: session.session_id().to_string(),
    })
}

/// Serve one accepted TCP connection until the peer closes or sends
/// `disconnect`, and return the number of application frames exchanged.
///
/// A peer that connects and closes without sending a frame is a clean session
/// close, not an error: port probes and cancelled clients rely on this.
pub fn serve_connection(stream: TcpStream, seed: u64) -> io::Result<u64> {
    serve_stream(stream, seed).map(|(_session, frames)| frames)
}

fn serve_stream(mut stream: TcpStream, seed: u64) -> io::Result<(Session, u64)> {
    configure_stream(&stream)?;

    let mut session = Session::new(seed);
    let mut frames = 0u64;

    loop {
        let payload = match read_frame(&mut stream) {
            Ok(payload) => payload,
            // EOF at the header or body boundary means the peer went away.
            Err(FrameError::Truncated { .. }) | Err(FrameError::Io(_)) => break,
            Err(error) => return Err(io::Error::other(error.to_string())),
        };
        frames += 1;

        let mut closing = false;
        let messages = match decode_client_command(&payload) {
            Ok(command) => {
                closing = matches!(command, ClientCommand::Disconnect | ClientCommand::Logout);
                session.handle(command)
            }
            Err(rejection) => vec![rejection.into_message()],
        };

        for message in &messages {
            write_json_frame(&mut stream, message).map_err(frame_to_io)?;
            frames += 1;
        }

        if closing || session.is_closed() {
            break;
        }
    }

    Ok((session, frames))
}

fn run_loopback_client(address: SocketAddr) -> io::Result<()> {
    let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&stream)?;

    let content_hash = "0123456789abcdef".repeat(4);
    write_json_frame(
        &mut stream,
        &ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash,
            player_name: "loopback".to_string(),
        },
    )
    .map_err(frame_to_io)?;

    match read_json_frame::<_, ServerMessage>(&mut stream).map_err(frame_to_io)? {
        ServerMessage::Welcome {
            session_id,
            tick,
            protocol_version,
            resumed,
            ..
        } if protocol_version == PROTOCOL_VERSION
            && tick == 0
            && !resumed
            && session_id == session_id_for_seed(LOOPBACK_SEED) => {}
        other => return Err(unexpected("welcome", &other)),
    }

    write_json_frame(&mut stream, &ClientCommand::Ping { nonce: 7 }).map_err(frame_to_io)?;
    match read_json_frame::<_, ServerMessage>(&mut stream).map_err(frame_to_io)? {
        ServerMessage::Pong { nonce: 7 } => {}
        other => return Err(unexpected("pong", &other)),
    }

    write_json_frame(
        &mut stream,
        &ClientCommand::SetTax {
            resident_rate: 10,
            business_rate: 15,
        },
    )
    .map_err(frame_to_io)?;
    match read_json_frame::<_, ServerMessage>(&mut stream).map_err(frame_to_io)? {
        ServerMessage::Snapshot {
            tick: 1,
            population,
            balance,
            checksum,
            ..
        } if population > 0 && balance > 0 && checksum.len() == 16 => {}
        other => return Err(unexpected("snapshot", &other)),
    }

    write_json_frame(&mut stream, &ClientCommand::Disconnect).map_err(frame_to_io)?;
    match read_json_frame::<_, ServerMessage>(&mut stream).map_err(frame_to_io)? {
        ServerMessage::Goodbye => {}
        other => return Err(unexpected("goodbye", &other)),
    }

    Ok(())
}

pub(crate) fn configure_stream(stream: &TcpStream) -> io::Result<()> {
    stream.set_read_timeout(Some(SESSION_IO_TIMEOUT))?;
    stream.set_write_timeout(Some(SESSION_IO_TIMEOUT))?;
    stream.set_nodelay(true)?;
    Ok(())
}

fn unexpected(expected: &str, actual: &ServerMessage) -> io::Error {
    io::Error::other(format!("loopback expected {expected}, received {actual:?}"))
}

pub(crate) fn frame_to_io(error: FrameError) -> io::Error {
    io::Error::other(error.to_string())
}

fn read_fully<R: Read>(reader: &mut R, buffer: &mut [u8]) -> Result<usize, io::Error> {
    let mut filled = 0;
    while filled < buffer.len() {
        match reader.read(&mut buffer[filled..]) {
            Ok(0) => break,
            Ok(count) => filled += count,
            Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
            Err(error) => return Err(error),
        }
    }
    Ok(filled)
}

fn reject(code: &'static str, message: impl Into<String>) -> Vec<ServerMessage> {
    vec![Rejection::new(code, message).into_message()]
}

/// Deterministic session identifier for a seed.
pub fn session_id_for_seed(seed: u64) -> String {
    format!("session-{:016x}", mix64(seed ^ 0xA5A5_5A5A_0123_4567))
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

fn mix64(mut value: u64) -> u64 {
    value = value.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut mixed = value;
    mixed = (mixed ^ (mixed >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    mixed = (mixed ^ (mixed >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    mixed ^ (mixed >> 31)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn valid_hash() -> String {
        "0123456789abcdef".repeat(4)
    }

    fn hello() -> ClientCommand {
        ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: valid_hash(),
            player_name: "mayor".to_string(),
        }
    }

    fn expect_reject(messages: &[ServerMessage], expected_code: &str) {
        match messages {
            [ServerMessage::Reject { code, message: _ }] => assert_eq!(code, expected_code),
            other => panic!("expected one rejection `{expected_code}`, got {other:?}"),
        }
    }

    fn expect_snapshot(messages: &[ServerMessage]) -> &ServerMessage {
        match messages {
            [snapshot @ ServerMessage::Snapshot { .. }] => snapshot,
            other => panic!("expected one snapshot, got {other:?}"),
        }
    }

    #[test]
    fn frame_round_trip_preserves_message() {
        let message = hello();
        let mut buffer = Vec::new();
        write_json_frame(&mut buffer, &message).unwrap();

        let payload_len = u32::from_be_bytes(buffer[..4].try_into().unwrap()) as usize;
        assert_eq!(payload_len, buffer.len() - 4);

        let decoded: ClientCommand = read_json_frame(&mut buffer.as_slice()).unwrap();
        assert_eq!(decoded, message);
    }

    #[test]
    fn rejects_zero_length_frames() {
        assert_eq!(
            write_frame(&mut Vec::new(), &[]).unwrap_err().code(),
            codes::FRAME_ZERO_LENGTH
        );

        let frame = 0u32.to_be_bytes();
        assert_eq!(
            read_frame(&mut frame.as_slice()).unwrap_err().code(),
            codes::FRAME_ZERO_LENGTH
        );
    }

    #[test]
    fn rejects_oversized_frames() {
        let oversized = vec![b' '; MAX_FRAME_LEN + 1];
        assert_eq!(
            write_frame(&mut Vec::new(), &oversized).unwrap_err().code(),
            codes::FRAME_OVERSIZED
        );

        let length = u32::try_from(MAX_FRAME_LEN + 1).unwrap().to_be_bytes();
        assert_eq!(
            read_frame(&mut length.as_slice()).unwrap_err().code(),
            codes::FRAME_OVERSIZED
        );
    }

    #[test]
    fn rejects_truncated_header_and_body() {
        let partial_header = [0u8, 0, 2];
        assert_eq!(
            read_frame(&mut partial_header.as_slice())
                .unwrap_err()
                .code(),
            codes::FRAME_TRUNCATED
        );

        let mut frame = Vec::new();
        frame.extend_from_slice(&10u32.to_be_bytes());
        frame.extend_from_slice(b"abc");
        assert_eq!(
            read_frame(&mut frame.as_slice()).unwrap_err().code(),
            codes::FRAME_TRUNCATED
        );
    }

    #[test]
    fn rejects_non_utf8_and_malformed_json() {
        let mut invalid_utf8 = Vec::new();
        write_frame(&mut invalid_utf8, &[0xff]).unwrap();
        assert_eq!(
            read_json_frame::<_, ClientCommand>(&mut invalid_utf8.as_slice())
                .unwrap_err()
                .code(),
            codes::FRAME_INVALID_UTF8
        );

        let mut malformed = Vec::new();
        write_frame(&mut malformed, b"{").unwrap();
        assert_eq!(
            read_json_frame::<_, ClientCommand>(&mut malformed.as_slice())
                .unwrap_err()
                .code(),
            codes::FRAME_INVALID_JSON
        );
    }

    #[test]
    fn rejects_unknown_command_tag() {
        let rejection = decode_client_command(br#"{"type":"launch_missiles"}"#).unwrap_err();
        assert_eq!(rejection.code, codes::COMMAND_UNKNOWN_TAG);
        assert_eq!(rejection.message, "unknown command tag `launch_missiles`");
    }

    #[test]
    fn oversized_unknown_tags_are_truncated_to_a_bounded_rejection() {
        // The largest frame the transport accepts must still produce a
        // rejection that fits in a single response frame.
        let tag = "x".repeat(MAX_FRAME_LEN - 16);
        let payload = format!(r#"{{"type":"{tag}"}}"#);
        assert!(payload.len() <= MAX_FRAME_LEN);

        let rejection = decode_client_command(payload.as_bytes()).unwrap_err();
        assert_eq!(rejection.code, codes::COMMAND_UNKNOWN_TAG);
        assert!(
            rejection.message.chars().count() <= MAX_ECHO_CHARS + 40,
            "rejection echoes too much client input: {} chars",
            rejection.message.chars().count()
        );
        assert!(rejection.message.contains('…'));

        let message = rejection.into_message();
        let encoded = encode_json(&message).expect("rejection encodes");
        assert!(
            encoded.len() < MAX_FRAME_LEN,
            "rejection encodes to {} bytes",
            encoded.len()
        );
        let mut frame = Vec::new();
        write_json_frame(&mut frame, &message).expect("rejection fits one frame");
    }

    #[test]
    fn tag_truncation_is_char_safe() {
        // Multi-byte scalars must not be split; each `€` is three UTF-8 bytes.
        let tag = "€".repeat(MAX_ECHO_CHARS + 10);
        let payload = format!(r#"{{"type":"{tag}"}}"#);
        let rejection = decode_client_command(payload.as_bytes()).unwrap_err();
        assert_eq!(rejection.code, codes::COMMAND_UNKNOWN_TAG);
        assert_eq!(
            truncate_for_message(&tag),
            format!("{}…", "€".repeat(MAX_ECHO_CHARS))
        );
        assert!(rejection.message.is_char_boundary(rejection.message.len()));
        // A tag at or under the limit is echoed verbatim.
        let short = "y".repeat(MAX_ECHO_CHARS);
        assert_eq!(truncate_for_message(&short), short);
    }

    #[test]
    fn rejects_command_without_required_fields() {
        let rejection = decode_client_command(br#"{"type":"ping"}"#).unwrap_err();
        assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
    }

    #[test]
    fn hello_validation_covers_version_name_and_hash() {
        let hash = valid_hash();
        assert_eq!(
            validate_hello(PROTOCOL_VERSION + 1, &hash, "mayor")
                .unwrap_err()
                .code,
            codes::PROTOCOL_VERSION_MISMATCH
        );
        assert_eq!(
            validate_hello(PROTOCOL_VERSION, &hash, "   ")
                .unwrap_err()
                .code,
            codes::PLAYER_NAME_EMPTY
        );
        assert_eq!(
            validate_hello(
                PROTOCOL_VERSION,
                &hash,
                &"a".repeat(MAX_PLAYER_NAME_CHARS + 1)
            )
            .unwrap_err()
            .code,
            codes::PLAYER_NAME_TOO_LONG
        );
        assert_eq!(
            validate_hello(PROTOCOL_VERSION, &hash, "bad\nname")
                .unwrap_err()
                .code,
            codes::PLAYER_NAME_INVALID
        );
        assert_eq!(
            validate_hello(PROTOCOL_VERSION, "deadbeef", "mayor")
                .unwrap_err()
                .code,
            codes::CONTENT_HASH_INVALID
        );
        assert_eq!(
            validate_hello(PROTOCOL_VERSION, &valid_hash().to_uppercase(), "mayor")
                .unwrap_err()
                .code,
            codes::CONTENT_HASH_INVALID
        );
        assert!(
            validate_hello(PROTOCOL_VERSION, &hash, &"a".repeat(MAX_PLAYER_NAME_CHARS)).is_ok()
        );
    }

    #[test]
    fn place_blueprint_decodes_and_validates_its_payload() {
        let hash = format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32));
        let payload = format!(
            r#"{{"type":"place_blueprint","blueprint_hash":"{hash}","x":16.5,"z":-4.0,"rotation":-90}}"#
        );
        let decoded = decode_client_command(payload.as_bytes()).expect("place_blueprint decodes");
        assert_eq!(
            decoded,
            ClientCommand::PlaceBlueprint {
                blueprint_hash: hash.clone(),
                x: 16.5,
                z: -4.0,
                rotation: -90,
            }
        );
        assert_eq!(decoded.tag(), "place_blueprint");
        assert!(validate_place_blueprint(&hash, 16.5, -4.0, -90).is_ok());

        // Bare lowercase hex is accepted and normalized to the canonical form.
        let bare = "ab".repeat(32);
        assert_eq!(normalize_blueprint_hash(&bare).expect("bare hash"), hash);
        assert_eq!(normalize_blueprint_hash(&hash).expect("prefixed"), hash);

        // Non-JSON fields are a decode error.
        let rejection = decode_client_command(
            br#"{"type":"place_blueprint","blueprint_hash":1,"x":0,"z":0,"rotation":0}"#,
        )
        .expect_err("numeric hash must not decode");
        assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
    }

    #[test]
    fn place_blueprint_rejects_malformed_hashes_and_rotations() {
        let valid = format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32));
        let bad_hashes = [
            String::new(),
            "blake3:".to_string(),
            "ab".to_string(),
            "AB".repeat(32),
            format!("blake3:{}", "AB".repeat(32)),
            format!("{valid}/../x"),
            format!("sha256:{}", "ab".repeat(32)),
        ];
        for bad in &bad_hashes {
            assert_eq!(
                validate_place_blueprint(bad, 0.0, 0.0, 0).unwrap_err().code,
                codes::PLACEMENT_HASH_INVALID,
                "hash `{bad}` must be rejected"
            );
        }

        for rotation in [1, 45, 89, 91, -45, i32::MAX] {
            assert_eq!(
                validate_place_blueprint(&valid, 0.0, 0.0, rotation)
                    .unwrap_err()
                    .code,
                codes::PLACEMENT_ROTATION_INVALID,
                "rotation {rotation} must be rejected"
            );
        }
        for rotation in [0, 90, 180, 270, -90, 360, -270] {
            assert!(
                validate_place_blueprint(&valid, 0.0, 0.0, rotation).is_ok(),
                "rotation {rotation} must be accepted"
            );
        }
    }

    #[test]
    fn place_blueprint_rejects_non_finite_and_out_of_range_coordinates() {
        let valid = format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32));
        for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX] {
            assert_eq!(
                validate_place_blueprint(&valid, value, 0.0, 0)
                    .unwrap_err()
                    .code,
                codes::PLACEMENT_OUT_OF_RANGE
            );
            assert_eq!(
                validate_place_blueprint(&valid, 0.0, value, 0)
                    .unwrap_err()
                    .code,
                codes::PLACEMENT_OUT_OF_RANGE
            );
        }
        assert_eq!(
            validate_place_blueprint(&valid, 1_000_001.0, 0.0, 0)
                .unwrap_err()
                .code,
            codes::PLACEMENT_OUT_OF_RANGE
        );
        assert!(validate_place_blueprint(&valid, -1_000_000.0, 1_000_000.0, 0).is_ok());
    }

    #[test]
    fn move_building_decodes_and_validates_its_payload() {
        let payload =
            r#"{"type":"move_building","placement_id":7,"x":16.5,"z":-4.0,"rotation":-90}"#;
        let decoded = decode_client_command(payload.as_bytes()).expect("move_building decodes");
        assert_eq!(
            decoded,
            ClientCommand::MoveBuilding {
                placement_id: 7,
                x: 16.5,
                z: -4.0,
                rotation: -90,
            }
        );
        assert_eq!(decoded.tag(), "move_building");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Mayor
        );
        assert!(validate_move_building(16.5, -4.0, -90).is_ok());

        let rejection = decode_client_command(
            br#"{"type":"move_building","placement_id":"7","x":0,"z":0,"rotation":0}"#,
        )
        .expect_err("string id must not decode");
        assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
        let rejection =
            decode_client_command(br#"{"type":"move_building","placement_id":7,"x":0,"z":0}"#)
                .expect_err("missing rotation must not decode");
        assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
        let rejection = decode_client_command(
            br#"{"type":"move_building","placement_id":-1,"x":0,"z":0,"rotation":0}"#,
        )
        .expect_err("negative id must not decode");
        assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
    }

    #[test]
    fn move_building_rejects_bad_targets_like_placement() {
        for rotation in [1, 45, 89, 91, -45, i32::MAX] {
            assert_eq!(
                validate_move_building(0.0, 0.0, rotation).unwrap_err().code,
                codes::PLACEMENT_ROTATION_INVALID,
                "rotation {rotation} must be rejected"
            );
        }
        for rotation in [0, 90, 180, 270, -90, 360, -270] {
            assert!(validate_move_building(0.0, 0.0, rotation).is_ok());
        }
        for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX] {
            assert_eq!(
                validate_move_building(value, 0.0, 0).unwrap_err().code,
                codes::PLACEMENT_OUT_OF_RANGE
            );
            assert_eq!(
                validate_move_building(0.0, value, 0).unwrap_err().code,
                codes::PLACEMENT_OUT_OF_RANGE
            );
        }
        assert_eq!(
            validate_move_building(1_000_001.0, 0.0, 0)
                .unwrap_err()
                .code,
            codes::PLACEMENT_OUT_OF_RANGE
        );
        assert!(validate_move_building(-1_000_000.0, 1_000_000.0, 0).is_ok());
    }

    #[test]
    fn move_building_result_round_trips() {
        let message = ServerMessage::MoveBuildingResult {
            tick: 5,
            placement_id: 1,
            blueprint_hash: format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32)),
            placement_checksum: "0123456789abcdef".to_string(),
            world_checksum: "fedcba9876543210".to_string(),
            charge: 0.0,
            placement: PlacementView {
                id: 1,
                blueprint_id: "local:move".to_string(),
                blueprint_hash: format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32)),
                name: "Move House".to_string(),
                center: [64.0, 40.0, 0.0],
                rotation_deg: 90,
                footprint_m: [3.2, 3.2],
                bounds_m: [3.2, 3.2, 3.2],
                foundation_m: 0.0,
                material_cost: 1_000.0,
                resident_capacity: 2,
                job_slots: 1,
                solid_voxels: 1,
            },
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"move_building_result\""));
        assert!(json.contains("\"charge\":0.0"));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message
        );
    }

    #[test]
    fn move_not_completed_code_is_stable() {
        assert_eq!(codes::MOVE_NOT_COMPLETED, "MOVE_NOT_COMPLETED");
        assert_ne!(codes::MOVE_NOT_COMPLETED, codes::MOVE_UNKNOWN_PLACEMENT);
        assert_ne!(codes::MOVE_NOT_COMPLETED, codes::MOVE_UNAVAILABLE);
    }

    #[test]
    fn move_buildings_decodes_and_validates_its_payload() {
        let payload = r#"{"type":"move_buildings","moves":[{"placement_id":1,"x":64,"z":0,"rotation":90},{"placement_id":2,"x":-16.5,"z":4,"rotation":-270}]}"#;
        let decoded = decode_client_command(payload.as_bytes()).expect("move_buildings decodes");
        assert_eq!(
            decoded,
            ClientCommand::MoveBuildings {
                moves: vec![
                    MoveBuildingRequest {
                        placement_id: 1,
                        x: 64.0,
                        z: 0.0,
                        rotation: 90,
                    },
                    MoveBuildingRequest {
                        placement_id: 2,
                        x: -16.5,
                        z: 4.0,
                        rotation: -270,
                    },
                ],
            }
        );
        assert_eq!(decoded.tag(), "move_buildings");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Mayor
        );
        assert!(validate_move_buildings(&[MoveBuildingRequest {
            placement_id: 1,
            x: 16.5,
            z: -4.0,
            rotation: -90,
        }])
        .is_ok());

        for payload in [
            br#"{"type":"move_buildings"}"#.as_slice(),
            br#"{"type":"move_buildings","moves":{}}"#.as_slice(),
            br#"{"type":"move_buildings","moves":[7]}"#.as_slice(),
            br#"{"type":"move_buildings","moves":[{"placement_id":"1","x":0,"z":0,"rotation":0}]}"#
                .as_slice(),
            br#"{"type":"move_buildings","moves":[{"placement_id":1,"x":0,"z":0}]}"#.as_slice(),
            br#"{"type":"move_buildings","moves":[{"placement_id":-1,"x":0,"z":0,"rotation":0}]}"#
                .as_slice(),
        ] {
            let rejection = decode_client_command(payload).expect_err("strict decode must refuse");
            assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
        }
    }

    #[test]
    fn move_buildings_validation_shares_single_move_rules_and_batch_limits() {
        let entry = |id, x, z, rotation| MoveBuildingRequest {
            placement_id: id,
            x,
            z,
            rotation,
        };

        let rejection = validate_move_buildings(&[]).unwrap_err();
        assert_eq!(rejection.code, codes::MOVE_BATCH_EMPTY);

        let full: Vec<_> = (1..=MOVE_BATCH_CAP as u64)
            .map(|id| entry(id, id as f64 * 16.0, 0.0, 0))
            .collect();
        assert!(validate_move_buildings(&full).is_ok());
        let mut too_many = full.clone();
        too_many.push(entry(MOVE_BATCH_CAP as u64 + 1, 0.0, 0.0, 0));
        assert_eq!(
            validate_move_buildings(&too_many).unwrap_err().code,
            codes::MOVE_BATCH_TOO_LARGE
        );

        let duplicate = [entry(7, 0.0, 0.0, 0), entry(7, 16.0, 0.0, 0)];
        assert_eq!(
            validate_move_buildings(&duplicate).unwrap_err().code,
            codes::MOVE_BATCH_DUPLICATE_PLACEMENT
        );

        let bad_target = [entry(1, 0.0, 0.0, 0), entry(2, f64::NAN, 0.0, 0)];
        for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX] {
            let batch = [entry(1, 0.0, 0.0, 0), entry(2, value, 0.0, 0)];
            assert_eq!(
                validate_move_buildings(&batch).unwrap_err().code,
                codes::PLACEMENT_OUT_OF_RANGE
            );
        }
        assert_eq!(
            validate_move_buildings(&bad_target).unwrap_err().code,
            codes::PLACEMENT_OUT_OF_RANGE
        );
        assert_eq!(
            validate_move_buildings(&[entry(1, 0.0, 0.0, 0), entry(2, 0.0, 0.0, 45)])
                .unwrap_err()
                .code,
            codes::PLACEMENT_ROTATION_INVALID
        );
        // Structural checks win before per-entry target validation.
        assert_eq!(
            validate_move_buildings(&[entry(1, f64::NAN, 0.0, 0), entry(1, 0.0, 0.0, 0)])
                .unwrap_err()
                .code,
            codes::MOVE_BATCH_DUPLICATE_PLACEMENT
        );
    }

    #[test]
    fn move_buildings_result_round_trips() {
        let placement = PlacementView {
            id: 1,
            blueprint_id: "local:batch".to_string(),
            blueprint_hash: format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32)),
            name: "Batch House".to_string(),
            center: [64.0, 40.0, 0.0],
            rotation_deg: 90,
            footprint_m: [3.2, 3.2],
            bounds_m: [3.2, 3.2, 3.2],
            foundation_m: 0.0,
            material_cost: 1_000.0,
            resident_capacity: 2,
            job_slots: 1,
            solid_voxels: 1,
        };
        let message = ServerMessage::MoveBuildingsResult {
            tick: 5,
            changed: true,
            placement_checksum: "0123456789abcdef".to_string(),
            world_checksum: "fedcba9876543210".to_string(),
            charge: 0.0,
            moves: vec![MoveBuildingsEntry {
                placement_id: 1,
                blueprint_hash: placement.blueprint_hash.clone(),
                changed: true,
                placement,
            }],
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"move_buildings_result\""));
        assert!(json.contains("\"charge\":0.0"));
        assert!(json.contains("\"changed\":true"));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message
        );
    }

    #[test]
    fn batch_move_codes_are_stable_and_distinct() {
        assert_eq!(codes::MOVE_BATCH_EMPTY, "MOVE_BATCH_EMPTY");
        assert_eq!(codes::MOVE_BATCH_TOO_LARGE, "MOVE_BATCH_TOO_LARGE");
        assert_eq!(
            codes::MOVE_BATCH_DUPLICATE_PLACEMENT,
            "MOVE_BATCH_DUPLICATE_PLACEMENT"
        );
        assert_ne!(codes::MOVE_BATCH_EMPTY, codes::MOVE_BATCH_TOO_LARGE);
        assert_ne!(
            codes::MOVE_BATCH_EMPTY,
            codes::MOVE_BATCH_DUPLICATE_PLACEMENT
        );
        assert_ne!(codes::MOVE_BATCH_EMPTY, codes::MOVE_NOT_COMPLETED);
    }

    #[test]
    fn set_road_width_decodes_and_validates_its_payload() {
        let payload = r#"{"type":"set_road_width","road_id":7,"width_m":12}"#;
        let decoded = decode_client_command(payload.as_bytes()).expect("set_road_width decodes");
        assert_eq!(
            decoded,
            ClientCommand::SetRoadWidth {
                road_id: 7,
                width_m: 12,
            }
        );
        assert_eq!(decoded.tag(), "set_road_width");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Mayor
        );
        assert!(validate_set_road_width(1, 2).is_ok());
        assert!(validate_set_road_width(u64::MAX, 24).is_ok());

        for (road_id, width, expected) in [
            (0, 8, codes::ROAD_INVALID_ID),
            (1, 0, codes::ROAD_INVALID_WIDTH),
            (1, 1, codes::ROAD_INVALID_WIDTH),
            (1, 25, codes::ROAD_INVALID_WIDTH),
            (1, u8::MAX, codes::ROAD_INVALID_WIDTH),
            (0, 1, codes::ROAD_INVALID_ID),
        ] {
            assert_eq!(
                validate_set_road_width(road_id, width).unwrap_err().code,
                expected,
                "road_id={road_id} width={width}"
            );
        }

        for payload in [
            br#"{"type":"set_road_width","road_id":"7","width_m":12}"#.as_slice(),
            br#"{"type":"set_road_width","road_id":7}"#.as_slice(),
            br#"{"type":"set_road_width","width_m":12}"#.as_slice(),
            br#"{"type":"set_road_width","road_id":-1,"width_m":12}"#.as_slice(),
            br#"{"type":"set_road_width","road_id":7,"width_m":256}"#.as_slice(),
            br#"{"type":"set_road_width","road_id":7,"width_m":12.5}"#.as_slice(),
        ] {
            let rejection = decode_client_command(payload).expect_err("strict decode must refuse");
            assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
        }
    }

    #[test]
    fn set_road_width_result_round_trips() {
        let message = ServerMessage::SetRoadWidthResult {
            tick: 5,
            road_id: 1,
            width_m: 12,
            changed: true,
            road_checksum: "0123456789abcdef".to_string(),
            world_checksum: "fedcba9876543210".to_string(),
            road: RoadView {
                id: 1,
                start: [0, 0],
                end: [8, 0],
                width_m: 12,
                one_way: false,
            },
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"set_road_width_result\""));
        assert!(json.contains("\"changed\":true"));
        assert!(json.contains("\"width_m\":12"));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message
        );
    }

    #[test]
    fn transport_session_rejects_set_road_width_without_mutation() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let checksum = session.checksum();
        let messages = session.handle(ClientCommand::SetRoadWidth {
            road_id: 1,
            width_m: 12,
        });
        expect_reject(&messages, codes::ROAD_WIDTH_UNAVAILABLE);
        assert_eq!(session.tick(), tick);
        assert_eq!(session.checksum(), checksum);
    }

    #[test]
    fn set_workshop_recipe_decodes_and_validates_its_payload() {
        let payload = r#"{"type":"set_workshop_recipe","placement_id":7,"recipe_id":"clothing"}"#;
        let decoded =
            decode_client_command(payload.as_bytes()).expect("set_workshop_recipe decodes");
        assert_eq!(
            decoded,
            ClientCommand::SetWorkshopRecipe {
                placement_id: 7,
                recipe_id: "clothing".to_string(),
            }
        );
        assert_eq!(decoded.tag(), "set_workshop_recipe");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Mayor
        );
        assert!(validate_set_workshop_recipe(1, "planks").is_ok());
        assert!(validate_set_workshop_recipe(u64::MAX, "clothing").is_ok());
        assert_eq!(
            validate_set_workshop_recipe(0, "planks").unwrap_err().code,
            codes::RECIPE_INVALID_PLACEMENT
        );
        let long = "a".repeat(65);
        for recipe in ["", "   ", long.as_str(), "bad\nrecipe"] {
            assert_eq!(
                validate_set_workshop_recipe(1, recipe).unwrap_err().code,
                codes::RECIPE_INVALID_ID,
                "recipe={recipe:?}"
            );
        }
        for payload in [
            br#"{"type":"set_workshop_recipe","placement_id":"7","recipe_id":"clothing"}"#
                .as_slice(),
            br#"{"type":"set_workshop_recipe","placement_id":7}"#.as_slice(),
            br#"{"type":"set_workshop_recipe","recipe_id":"clothing"}"#.as_slice(),
            br#"{"type":"set_workshop_recipe","placement_id":-1,"recipe_id":"clothing"}"#
                .as_slice(),
            br#"{"type":"set_workshop_recipe","placement_id":7,"recipe_id":12}"#.as_slice(),
        ] {
            let rejection = decode_client_command(payload).expect_err("strict decode must refuse");
            assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
        }
    }

    #[test]
    fn set_workshop_recipe_result_round_trips() {
        let message = ServerMessage::SetWorkshopRecipeResult {
            tick: 5,
            placement_id: 7,
            recipe_id: "clothing".to_string(),
            recipe_name: "Clothing".to_string(),
            site_count: 3,
            workshop_sites: 1,
            industry_checksum: "0123456789abcdef".to_string(),
            world_checksum: "fedcba9876543210".to_string(),
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"set_workshop_recipe_result\""));
        assert!(json.contains("\"recipe_id\":\"clothing\""));
        assert!(json.contains("\"recipe_name\":\"Clothing\""));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message
        );
    }

    #[test]
    fn transport_session_rejects_set_workshop_recipe_without_mutation() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let checksum = session.checksum();
        let messages = session.handle(ClientCommand::SetWorkshopRecipe {
            placement_id: 1,
            recipe_id: "clothing".to_string(),
        });
        expect_reject(&messages, codes::RECIPE_UNAVAILABLE);
        assert_eq!(session.tick(), tick);
        assert_eq!(session.checksum(), checksum);
    }

    #[test]
    fn place_blueprint_result_round_trips_without_a_server_path() {
        let message = ServerMessage::PlaceBlueprintResult {
            tick: 7,
            placement_id: 3,
            blueprint_hash: format!("{BLUEPRINT_HASH_PREFIX}{}", "cd".repeat(32)),
            placement_checksum: "0123456789abcdef".to_string(),
            world_checksum: "fedcba9876543210".to_string(),
            placement: PlacementView {
                id: 3,
                blueprint_id: "townsmith:villa".to_string(),
                blueprint_hash: format!("{BLUEPRINT_HASH_PREFIX}{}", "cd".repeat(32)),
                name: "Villa".to_string(),
                center: [16.0, 41.0, 32.0],
                rotation_deg: 90,
                footprint_m: [8.0, 12.0],
                bounds_m: [12.0, 9.6, 8.0],
                foundation_m: 1.0,
                material_cost: 38_028.8,
                resident_capacity: 2,
                job_slots: 2,
                solid_voxels: 64_224,
            },
        };
        let mut buffer = Vec::new();
        write_json_frame(&mut buffer, &message).expect("encode");
        let decoded: ServerMessage = read_json_frame(&mut buffer.as_slice()).expect("decode");
        assert_eq!(decoded, message);

        let json = serde_json::to_string(&message).expect("json");
        assert!(!json.contains("blueprint_path"));
        assert!(json.contains("\"type\":\"place_blueprint_result\""));
    }

    #[test]
    fn settlement_commands_decode_and_map_to_roles() {
        let payload =
            br#"{"type":"found_settlement","name":"Harbour","x":10,"z":-20,"radius_m":64}"#;
        let decoded = decode_client_command(payload).expect("found_settlement decodes");
        assert_eq!(
            decoded,
            ClientCommand::FoundSettlement {
                name: "Harbour".to_string(),
                x: 10,
                z: -20,
                radius_m: 64,
            }
        );
        assert_eq!(decoded.tag(), "found_settlement");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Mayor
        );

        let list = decode_client_command(br#"{"type":"settlement_list"}"#)
            .expect("legacy settlement_list decodes");
        assert_eq!(
            list,
            ClientCommand::SettlementList {
                after_id: None,
                limit: None,
            },
            "an old payload keeps the all-records default"
        );
        assert_eq!(list.tag(), "settlement_list");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&list),
            crate::world::ClientRole::Viewer
        );

        let paged = decode_client_command(br#"{"type":"settlement_list","after_id":7,"limit":32}"#)
            .expect("paged settlement_list decodes");
        assert_eq!(
            paged,
            ClientCommand::SettlementList {
                after_id: Some(7),
                limit: Some(32),
            }
        );
        assert_eq!(
            crate::world::ClientRole::required_role_for(&paged),
            crate::world::ClientRole::Viewer
        );
    }

    #[test]
    fn settlement_membership_commands_decode_and_map_to_mayor() {
        let payload = br#"{"type":"settlement_invite","settlement_id":1,"player_id":9,"role":"builder","expected_revision":2}"#;
        let decoded = decode_client_command(payload).expect("settlement_invite decodes");
        assert_eq!(
            decoded,
            ClientCommand::SettlementInvite {
                settlement_id: 1,
                player_id: 9,
                role: "builder".to_string(),
                expected_revision: 2,
            }
        );
        assert_eq!(decoded.tag(), "settlement_invite");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Mayor
        );

        for (tag, expected) in [
            (
                r#"{"type":"settlement_set_role","settlement_id":1,"player_id":9,"role":"manager","expected_revision":2}"#,
                "settlement_set_role",
            ),
            (
                r#"{"type":"settlement_remove_member","settlement_id":1,"player_id":9,"expected_revision":2}"#,
                "settlement_remove_member",
            ),
        ] {
            let decoded = decode_client_command(tag.as_bytes()).expect("membership command");
            assert_eq!(decoded.tag(), expected);
            assert_eq!(
                crate::world::ClientRole::required_role_for(&decoded),
                crate::world::ClientRole::Mayor
            );
        }
    }

    #[test]
    fn chat_commands_decode_and_map_to_viewer() {
        let send =
            decode_client_command(br#"{"type":"chat","text":"hello"}"#).expect("chat decodes");
        assert_eq!(
            send,
            ClientCommand::Chat {
                text: "hello".to_string()
            }
        );
        assert_eq!(send.tag(), "chat");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&send),
            crate::world::ClientRole::Viewer
        );

        let since = decode_client_command(br#"{"type":"chat_since","after":4}"#)
            .expect("chat_since decodes");
        assert_eq!(since, ClientCommand::ChatSince { after: 4 });
        assert_eq!(since.tag(), "chat_since");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&since),
            crate::world::ClientRole::Viewer
        );

        let entry = ChatEntry {
            seq: 1,
            tick: 2,
            player_id: 3,
            player: "mayor".to_string(),
            text: "hello".to_string(),
        };
        let message = ServerMessage::ChatSent {
            tick: 2,
            entry: entry.clone(),
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message
        );
        let log = ServerMessage::ChatLog {
            tick: 2,
            entries: vec![entry],
        };
        let json = String::from_utf8(encode_json(&log).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"chat_log\""));
    }

    #[test]
    fn settlement_claim_and_at_decode_and_map_to_roles() {
        let claim = decode_client_command(
            br#"{"type":"settlement_claim","settlement_id":1,"expected_revision":0}"#,
        )
        .expect("settlement_claim decodes");
        assert_eq!(
            claim,
            ClientCommand::SettlementClaim {
                settlement_id: 1,
                expected_revision: 0,
            }
        );
        assert_eq!(claim.tag(), "settlement_claim");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&claim),
            crate::world::ClientRole::Mayor
        );

        let at = decode_client_command(br#"{"type":"settlement_at","x":10,"z":-20}"#)
            .expect("settlement_at decodes");
        assert_eq!(at, ClientCommand::SettlementAt { x: 10, z: -20 });
        assert_eq!(at.tag(), "settlement_at");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&at),
            crate::world::ClientRole::Viewer
        );
    }

    #[test]
    fn settlement_rename_and_transfer_decode_and_map_to_mayor() {
        let rename = decode_client_command(
            br#"{"type":"settlement_rename","settlement_id":1,"name":"Harbour","expected_revision":2}"#,
        )
        .expect("settlement_rename decodes");
        assert_eq!(
            rename,
            ClientCommand::SettlementRename {
                settlement_id: 1,
                name: "Harbour".to_string(),
                expected_revision: 2,
            }
        );
        assert_eq!(rename.tag(), "settlement_rename");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&rename),
            crate::world::ClientRole::Mayor
        );

        let transfer = decode_client_command(
            br#"{"type":"settlement_transfer","settlement_id":1,"player_id":9,"expected_revision":2}"#,
        )
        .expect("settlement_transfer decodes");
        assert_eq!(
            transfer,
            ClientCommand::SettlementTransfer {
                settlement_id: 1,
                player_id: 9,
                expected_revision: 2,
            }
        );
        assert_eq!(transfer.tag(), "settlement_transfer");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&transfer),
            crate::world::ClientRole::Mayor
        );
    }

    #[test]
    fn settlement_set_tax_decodes_and_maps_to_mayor() {
        let command =
            decode_client_command(br#"{"type":"settlement_set_tax","settlement_id":1,"rate":25}"#)
                .expect("settlement_set_tax decodes");
        assert_eq!(
            command,
            ClientCommand::SettlementSetTax {
                settlement_id: 1,
                rate: 25,
            }
        );
        assert_eq!(command.tag(), "settlement_set_tax");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&command),
            crate::world::ClientRole::Mayor
        );
    }

    #[test]
    fn settlement_release_decodes_and_requires_admin() {
        let release = decode_client_command(
            br#"{"type":"settlement_release","settlement_id":1,"expected_revision":2}"#,
        )
        .expect("settlement_release decodes");
        assert_eq!(
            release,
            ClientCommand::SettlementRelease {
                settlement_id: 1,
                expected_revision: 2,
            }
        );
        assert_eq!(release.tag(), "settlement_release");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&release),
            crate::world::ClientRole::Admin
        );
    }

    #[test]
    fn audit_log_decodes_defaults_and_requires_admin() {
        let decoded =
            decode_client_command(br#"{"type":"audit_log","limit":4}"#).expect("audit_log decodes");
        assert_eq!(
            decoded,
            ClientCommand::AuditLog {
                limit: Some(4),
                tag: None,
                accepted: None,
                role: None
            }
        );
        assert_eq!(decoded.tag(), "audit_log");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Admin
        );

        let default = decode_client_command(br#"{"type":"audit_log"}"#)
            .expect("audit_log defaults the limit");
        assert_eq!(
            default,
            ClientCommand::AuditLog {
                limit: None,
                tag: None,
                accepted: None,
                role: None
            }
        );
        assert_eq!(
            crate::world::ClientRole::required_role("audit_log"),
            crate::world::ClientRole::Admin
        );
    }

    #[test]
    fn audit_log_round_trips_on_the_wire() {
        let message = ServerMessage::AuditLog {
            tick: 7,
            capacity: 256,
            checksum: "0123456789abcdef".to_string(),
            matched: 1,
            entries: vec![AuditLogEntry {
                tick: 6,
                role: "admin".to_string(),
                tag: "set_tax".to_string(),
                code: crate::world::AUDIT_ACCEPTED.to_string(),
                accepted: true,
            }],
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"audit_log\""));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message
        );
    }

    #[test]
    fn ban_list_created_by_is_optional_and_round_trips() {
        // Legacy payloads omit `created_by`; an unknown future field is still
        // tolerated on the additive server message.
        let legacy = r#"{"type":"ban_list_report","bans":[{"account_id":"local:aaaa1111","reason":"r","created_at":1}],"count":1,"ip_bans":[{"ip":"203.0.113.7","reason":"r","created_at":2}],"ip_count":1,"truncated":false,"future_field":true}"#;
        let decoded: ServerMessage =
            serde_json::from_str(legacy).expect("legacy ban list report decodes");
        match &decoded {
            ServerMessage::BanListReport { bans, ip_bans, .. } => {
                assert_eq!(bans[0].created_by, None);
                assert_eq!(ip_bans[0].created_by, None);
            }
            other => panic!("expected ban_list_report, got {other:?}"),
        }

        let unattributed = ServerMessage::BanListReport {
            bans: vec![BanListEntry {
                account_id: "local:aaaa1111".to_string(),
                reason: "r".to_string(),
                created_at: 1,
                expires_at: None,
                created_by: None,
            }],
            count: 1,
            ip_bans: vec![IpBanListEntry {
                ip: "203.0.113.7".to_string(),
                reason: "r".to_string(),
                created_at: 2,
                expires_at: None,
                created_by: None,
            }],
            ip_count: 1,
            truncated: false,
        };
        let json = String::from_utf8(encode_json(&unattributed).expect("encode")).expect("utf8");
        assert!(!json.contains("created_by"), "{json}");
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            unattributed
        );

        let attributed = ServerMessage::BanListReport {
            bans: vec![BanListEntry {
                account_id: "local:aaaa1111".to_string(),
                reason: "r".to_string(),
                created_at: 1,
                expires_at: Some(60),
                created_by: Some("local:admin0001".to_string()),
            }],
            count: 1,
            ip_bans: vec![IpBanListEntry {
                ip: "203.0.113.7".to_string(),
                reason: "r".to_string(),
                created_at: 2,
                expires_at: Some(70),
                created_by: Some("cli".to_string()),
            }],
            ip_count: 1,
            truncated: false,
        };
        let json = String::from_utf8(encode_json(&attributed).expect("encode")).expect("utf8");
        assert!(
            json.contains("\"created_by\":\"local:admin0001\""),
            "{json}"
        );
        assert!(json.contains("\"created_by\":\"cli\""), "{json}");
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            attributed
        );

        // A client cannot supply `created_by` on the command: the unknown field
        // is ignored and the listener attributes the server-known actor.
        let forged = decode_client_command(
            br#"{"type":"ban","account_id":"local:aaaa1111","created_by":"forged"}"#,
        )
        .expect("forged field is ignored");
        assert_eq!(
            forged,
            ClientCommand::Ban {
                account_id: "local:aaaa1111".to_string(),
                reason: None,
                duration_minutes: None,
            }
        );
    }

    #[test]
    fn content_definition_message_round_trips_structured_fields_and_decodes_legacy() {
        let structured = ServerMessage::ContentDefinition {
            kind: "buildings".to_string(),
            id: "copper:smelter_house".to_string(),
            found: true,
            source: Some("live".to_string()),
            name: Some("content.building.smelter_house".to_string()),
            pack_id: Some("copper:age".to_string()),
            pack_version: Some("0.1.0".to_string()),
            definition: Some(serde_json::json!({
                "id": "copper:smelter_house",
                "name_key": "content.building.smelter_house",
                "footprint": [3, 4],
                "stories": 1,
                "rooms": ["copper:smelter_floor", "copper:ingot_store"],
                "materials": [
                    {"material": "copper:copper_ingot", "quantity": 40}
                ]
            })),
        };
        let json = String::from_utf8(encode_json(&structured).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"content_definition\""), "{json}");
        assert!(json.contains("\"pack_id\":\"copper:age\""), "{json}");
        assert!(json.contains("\"definition\":{"), "{json}");
        let decoded: ServerMessage = serde_json::from_str(&json).expect("structured decode");
        assert_eq!(decoded, structured);

        // Legacy payloads from before the structured fields decode with nulls;
        // missing source/name also default rather than failing the frame.
        let legacy = r#"{"type":"content_definition","kind":"materials","id":"copper:absent","found":false}"#;
        let decoded: ServerMessage = serde_json::from_str(legacy).expect("legacy decode");
        match decoded {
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
                assert_eq!(id, "copper:absent");
                assert!(!found);
                assert!(source.is_none());
                assert!(name.is_none());
                assert!(pack_id.is_none());
                assert!(pack_version.is_none());
                assert!(definition.is_none());
            }
            other => panic!("expected content_definition, got {other:?}"),
        }

        // Older summary payloads that include source/name still decode; the
        // additive fields default to None and never change existing fields.
        let summary = r#"{"type":"content_definition","kind":"tech","id":"copper:copper_smelting","found":true,"source":"live","name":"content.tech.copper_smelting"}"#;
        let decoded: ServerMessage = serde_json::from_str(summary).expect("summary decode");
        match decoded {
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
                assert_eq!(name.as_deref(), Some("content.tech.copper_smelting"));
                assert!(pack_id.is_none());
                assert!(pack_version.is_none());
                assert!(definition.is_none());
            }
            other => panic!("expected content_definition, got {other:?}"),
        }
    }

    #[test]
    fn server_status_decodes_and_requires_only_viewer() {
        let decoded =
            decode_client_command(br#"{"type":"server_status"}"#).expect("server_status decodes");
        assert_eq!(decoded, ClientCommand::ServerStatus);
        assert_eq!(decoded.tag(), "server_status");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&decoded),
            crate::world::ClientRole::Viewer,
            "status is a Viewer read, not a Mayor/Admin command"
        );
    }

    #[test]
    fn transport_session_rejects_server_status_as_unavailable() {
        let mut session = Session::new(LOOPBACK_SEED);
        assert!(matches!(
            session.handle(hello()).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        expect_reject(
            &session.handle(ClientCommand::ServerStatus),
            codes::STATUS_UNAVAILABLE,
        );
    }

    #[test]
    fn transport_session_rejects_audit_log_as_unavailable() {
        let mut session = Session::new(LOOPBACK_SEED);
        assert!(matches!(
            session.handle(hello()).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        expect_reject(
            &session.handle(ClientCommand::AuditLog {
                limit: None,
                tag: None,
                accepted: None,
                role: None,
            }),
            codes::AUDIT_UNAVAILABLE,
        );
    }

    #[test]
    fn transport_session_rejects_blueprint_locks_as_unavailable() {
        let mut session = Session::new(LOOPBACK_SEED);
        assert!(matches!(
            session.handle(hello()).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        let hash = format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32));
        expect_reject(
            &session.handle(ClientCommand::BlueprintLock { hash: hash.clone() }),
            codes::BLUEPRINT_UNAVAILABLE,
        );
        expect_reject(
            &session.handle(ClientCommand::BlueprintUnlock { hash }),
            codes::BLUEPRINT_UNAVAILABLE,
        );
        expect_reject(
            &session.handle(ClientCommand::BlueprintLocks),
            codes::BLUEPRINT_UNAVAILABLE,
        );
    }

    #[test]
    fn transport_session_rejects_chat_as_unavailable() {
        let mut session = Session::new(LOOPBACK_SEED);
        assert!(matches!(
            session.handle(hello()).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        expect_reject(
            &session.handle(ClientCommand::Chat {
                text: "hello".to_string(),
            }),
            codes::CHAT_UNAVAILABLE,
        );
        expect_reject(
            &session.handle(ClientCommand::ChatSince { after: 0 }),
            codes::CHAT_UNAVAILABLE,
        );
    }

    #[test]
    fn settlement_at_round_trips_with_and_without_a_record() {
        for settlement in [
            None,
            Some(SettlementView {
                id: 1,
                name: "Harbour".to_string(),
                owner: "mayor".to_string(),
                owner_id: Some(1),
                owned: true,
                center: [0, 0],
                radius_m: 64,
                members: vec![SettlementMemberView {
                    player: 1,
                    role: "owner".to_string(),
                    permissions: 15,
                }],
                membership_revision: 1,
                tax_rate: 0,
            }),
        ] {
            let message = ServerMessage::SettlementAt {
                tick: 2,
                found: settlement.is_some(),
                settlement,
            };
            let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
            assert!(json.contains("\"type\":\"settlement_at\""));
            assert_eq!(
                serde_json::from_str::<ServerMessage>(&json).expect("decode"),
                message
            );
        }
    }

    #[test]
    fn settlement_updated_round_trips_on_the_wire() {
        let message = ServerMessage::SettlementUpdated {
            tick: 5,
            settlement: SettlementView {
                id: 1,
                name: "Harbour".to_string(),
                owner: "mayor".to_string(),
                owner_id: Some(1),
                owned: true,
                center: [0, 0],
                radius_m: 64,
                members: vec![
                    SettlementMemberView {
                        player: 1,
                        role: "owner".to_string(),
                        permissions: 15,
                    },
                    SettlementMemberView {
                        player: 9,
                        role: "builder".to_string(),
                        permissions: 1,
                    },
                ],
                membership_revision: 2,
                tax_rate: 10,
            },
            settlement_checksum: "0123456789abcdef".to_string(),
            world_checksum: "fedcba9876543210".to_string(),
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"settlement_updated\""));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message
        );
    }

    #[test]
    fn settlement_views_round_trip_on_the_wire() {
        let view = SettlementView {
            id: 3,
            name: "Harbour".to_string(),
            owner: "mayor".to_string(),
            owner_id: Some(7),
            owned: true,
            center: [10, -20],
            radius_m: 64,
            members: vec![SettlementMemberView {
                player: 7,
                role: "owner".to_string(),
                permissions: 15,
            }],
            membership_revision: 1,
            tax_rate: 0,
        };
        let found = ServerMessage::SettlementFound {
            tick: 4,
            settlement: view.clone(),
            settlement_checksum: "0123456789abcdef".to_string(),
            world_checksum: "fedcba9876543210".to_string(),
        };
        let json = String::from_utf8(encode_json(&found).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"settlement_found\""));
        assert!(
            !json.contains(":\\/"),
            "paths never appear in a settlement view"
        );
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            found,
            "settlement_found round-trips"
        );

        let list = ServerMessage::SettlementList {
            tick: 4,
            count: 1,
            matched: 3,
            next_after: 9,
            has_more: true,
            checksum: "0123456789abcdef".to_string(),
            settlements: vec![view],
        };
        let json = String::from_utf8(encode_json(&list).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"settlement_list\""));
        assert!(json.contains("\"has_more\":true"));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            list,
            "settlement_list round-trips"
        );
    }

    #[test]
    fn transport_session_rejects_settlement_list_with_paging_as_unavailable() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let messages = session.handle(ClientCommand::SettlementList {
            after_id: Some(1),
            limit: Some(1),
        });
        expect_reject(&messages, codes::SETTLEMENT_UNAVAILABLE);
        assert_eq!(session.tick(), tick);
    }

    #[test]
    fn player_list_decodes_pages_and_maps_to_viewer() {
        let list = decode_client_command(br#"{"type":"player_list"}"#)
            .expect("legacy player_list decodes");
        assert_eq!(
            list,
            ClientCommand::PlayerList {
                after_id: None,
                limit: None,
            },
            "an old payload keeps the all-records default"
        );
        assert_eq!(list.tag(), "player_list");
        assert_eq!(
            crate::world::ClientRole::required_role_for(&list),
            crate::world::ClientRole::Viewer
        );

        let paged = decode_client_command(br#"{"type":"player_list","after_id":7,"limit":32}"#)
            .expect("paged player_list decodes");
        assert_eq!(
            paged,
            ClientCommand::PlayerList {
                after_id: Some(7),
                limit: Some(32),
            }
        );
        assert_eq!(
            crate::world::ClientRole::required_role_for(&paged),
            crate::world::ClientRole::Viewer
        );
    }

    #[test]
    fn player_list_round_trips_and_transport_rejects_it() {
        let message = ServerMessage::PlayerList {
            tick: 4,
            count: 1,
            matched: 3,
            next_after: 9,
            has_more: true,
            checksum: "0123456789abcdef".to_string(),
            players: vec![PlayerView {
                id: 9,
                name: "Mayor".to_string(),
            }],
        };
        let json = String::from_utf8(encode_json(&message).expect("encode")).expect("utf8");
        assert!(json.contains("\"type\":\"player_list\""));
        assert!(json.contains("\"has_more\":true"));
        assert_eq!(
            serde_json::from_str::<ServerMessage>(&json).expect("decode"),
            message,
            "player_list round-trips"
        );

        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let messages = session.handle(ClientCommand::PlayerList {
            after_id: Some(1),
            limit: Some(1),
        });
        expect_reject(&messages, codes::PLAYER_UNAVAILABLE);
        assert_eq!(session.tick(), tick);
    }

    #[test]
    fn transport_session_rejects_place_blueprint_without_mutation() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let checksum = session.checksum();
        let messages = session.handle(ClientCommand::PlaceBlueprint {
            blueprint_hash: format!("{BLUEPRINT_HASH_PREFIX}{}", "ab".repeat(32)),
            x: 0.0,
            z: 0.0,
            rotation: 0,
        });
        expect_reject(&messages, codes::PLACEMENT_UNAVAILABLE);
        assert_eq!(session.tick(), tick);
        assert_eq!(session.checksum(), checksum);
    }

    #[test]
    fn transport_session_rejects_move_building_without_mutation() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let checksum = session.checksum();
        let messages = session.handle(ClientCommand::MoveBuilding {
            placement_id: 1,
            x: 0.0,
            z: 0.0,
            rotation: 0,
        });
        expect_reject(&messages, codes::MOVE_UNAVAILABLE);
        assert_eq!(session.tick(), tick);
        assert_eq!(session.checksum(), checksum);
    }

    #[test]
    fn transport_session_rejects_move_buildings_without_mutation() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let checksum = session.checksum();
        for moves in [
            vec![MoveBuildingRequest {
                placement_id: 1,
                x: 0.0,
                z: 0.0,
                rotation: 0,
            }],
            Vec::new(),
        ] {
            let messages = session.handle(ClientCommand::MoveBuildings { moves });
            expect_reject(&messages, codes::MOVE_UNAVAILABLE);
            assert_eq!(session.tick(), tick);
            assert_eq!(session.checksum(), checksum);
        }
    }

    #[test]
    fn tax_validation_enforces_range() {
        assert!(validate_tax_rates(0, 0).is_ok());
        assert!(validate_tax_rates(MAX_TAX_RATE, MAX_TAX_RATE).is_ok());
        assert_eq!(
            validate_tax_rates(MAX_TAX_RATE + 1, 10).unwrap_err().code,
            codes::TAX_RATE_OUT_OF_RANGE
        );
        assert_eq!(
            validate_tax_rates(10, MAX_TAX_RATE + 1).unwrap_err().code,
            codes::TAX_RATE_OUT_OF_RANGE
        );
    }

    #[test]
    fn set_interest_decodes_and_enforces_the_radius_bound() {
        let decoded = decode_client_command(
            br#"{"type":"set_interest","center_x":1.5,"center_z":-2.5,"radius_m":64}"#,
        )
        .expect("set_interest decodes");
        assert_eq!(
            decoded,
            ClientCommand::SetInterest {
                center_x: 1.5,
                center_z: -2.5,
                radius_m: 64.0,
            }
        );
        assert_eq!(decoded.tag(), "set_interest");

        for radius in [0.0, 1.0, MAX_INTEREST_RADIUS_M] {
            assert!(
                validate_interest(0.0, 0.0, radius).is_ok(),
                "radius {radius} must be accepted"
            );
        }
        for radius in [
            -1.0,
            MAX_INTEREST_RADIUS_M + 0.1,
            f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
        ] {
            assert_eq!(
                validate_interest(0.0, 0.0, radius).unwrap_err().code,
                codes::INTEREST_RADIUS_OUT_OF_RANGE,
                "radius {radius} must be rejected"
            );
        }
    }

    #[test]
    fn set_interest_rejects_non_finite_centres() {
        for center in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX] {
            assert_eq!(
                validate_interest(center, 0.0, 10.0).unwrap_err().code,
                codes::INTEREST_INVALID_CENTER
            );
            assert_eq!(
                validate_interest(0.0, center, 10.0).unwrap_err().code,
                codes::INTEREST_INVALID_CENTER
            );
        }
        assert!(validate_interest(-1_000_000.0, 1_000_000.0, 2_048.0).is_ok());
    }

    #[test]
    fn transport_session_rejects_set_interest_without_state_change() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let checksum = session.checksum();

        expect_reject(
            &session.handle(ClientCommand::SetInterest {
                center_x: 10.0,
                center_z: -5.0,
                radius_m: 32.0,
            }),
            codes::INTEREST_UNAVAILABLE,
        );
        assert_eq!(session.tick(), tick);
        assert_eq!(session.checksum(), checksum);
    }

    #[test]
    fn interest_view_round_trips_with_bounded_road_details() {
        let message = ServerMessage::InterestView {
            tick: 7,
            center: [4.0, -2.0],
            radius_m: 64.0,
            roads: vec![RoadView {
                id: 1,
                start: [0, 0],
                end: [8, 0],
                width_m: 6,
                one_way: false,
            }],
            truncated: true,
            buildings: vec![BuildingView {
                id: 1,
                center: [0.0, 0.0],
                radius_m: 8.0,
                placement_revision: 3,
                name: "Workshop".to_string(),
                recipe_id: Some("planks".to_string()),
            }],
            buildings_truncated: true,
        };

        let payload = encode_json(&message).expect("interest view encodes");
        let value: serde_json::Value = serde_json::from_slice(&payload).expect("valid JSON");
        assert_eq!(value["type"], "interest_view");
        assert_eq!(value["roads"][0]["id"], 1);
        assert_eq!(value["roads"][0]["start"][0], 0);
        assert_eq!(value["roads"][0]["width_m"], 6);
        assert_eq!(value["truncated"], true);
        assert_eq!(value["buildings"][0]["id"], 1);
        assert_eq!(value["buildings"][0]["center"][1], 0.0);
        assert_eq!(value["buildings"][0]["radius_m"], 8.0);
        assert_eq!(value["buildings"][0]["placement_revision"], 3);
        assert_eq!(value["buildings"][0]["name"], "Workshop");
        assert_eq!(value["buildings"][0]["recipe_id"], "planks");
        assert_eq!(value["buildings_truncated"], true);

        let decoded: ServerMessage = decode_json(&payload).expect("interest view decodes");
        assert_eq!(decoded, message);
    }

    #[test]
    fn interest_view_defaults_building_fields_for_older_payloads() {
        // A v0 payload written before the building list existed must still
        // decode: both building fields default rather than failing the frame.
        let legacy = br#"{
            "type": "interest_view",
            "tick": 2,
            "center": [0.0, 0.0],
            "radius_m": 16.0,
            "roads": [],
            "truncated": false
        }"#;

        match decode_json::<ServerMessage>(legacy).expect("legacy interest view decodes") {
            ServerMessage::InterestView {
                tick: 2,
                roads,
                truncated: false,
                buildings,
                buildings_truncated,
                ..
            } => {
                assert!(roads.is_empty());
                assert!(buildings.is_empty());
                assert!(!buildings_truncated);
            }
            other => panic!("expected interest view, got {other:?}"),
        }
    }

    #[test]
    fn interest_building_list_is_bounded_by_the_wire_cap() {
        assert_eq!(MAX_INTEREST_BUILDINGS, 64);

        let buildings: Vec<BuildingView> = (1..=MAX_INTEREST_BUILDINGS as u64)
            .map(|id| BuildingView {
                id,
                center: [(id as f32) * 64.0, 0.0],
                radius_m: 8.0,
                placement_revision: 0,
                name: String::new(),
                recipe_id: None,
            })
            .collect();
        let message = ServerMessage::InterestView {
            tick: 0,
            center: [0.0, 0.0],
            radius_m: 2_048.0,
            roads: Vec::new(),
            truncated: false,
            buildings,
            buildings_truncated: true,
        };
        let encoded = encode_json(&message).expect("bounded building list encodes");
        assert!(
            encoded.len() < MAX_FRAME_LEN,
            "interest view with a full building list must fit one frame"
        );
    }

    #[test]
    fn transport_session_rejects_set_interest_and_never_emits_a_view() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let tick = session.tick();
        let checksum = session.checksum();

        let messages = session.handle(ClientCommand::SetInterest {
            center_x: 4.0,
            center_z: 0.0,
            radius_m: 16.0,
        });
        expect_reject(&messages, codes::INTEREST_UNAVAILABLE);
        assert!(
            !messages
                .iter()
                .any(|message| matches!(message, ServerMessage::InterestView { .. })),
            "the transport-only session has no road view"
        );
        assert_eq!(session.tick(), tick);
        assert_eq!(session.checksum(), checksum);
    }

    #[test]
    fn road_validation_covers_empty_bounds_and_length() {
        assert_eq!(
            validate_road([2, 3], [2, 3]).unwrap_err().code,
            codes::ROAD_EMPTY
        );
        assert_eq!(
            validate_road([MAX_WORLD_COORD + 1, 0], [0, 0])
                .unwrap_err()
                .code,
            codes::ROAD_OUT_OF_BOUNDS
        );
        assert_eq!(
            validate_road([0, 0], [0, -MAX_WORLD_COORD - 1])
                .unwrap_err()
                .code,
            codes::ROAD_OUT_OF_BOUNDS
        );
        assert_eq!(
            validate_road([0, 0], [MAX_ROAD_LENGTH as i32 + 1, 0])
                .unwrap_err()
                .code,
            codes::ROAD_TOO_LONG
        );
        assert!(validate_road([0, 0], [MAX_ROAD_LENGTH as i32, 0]).is_ok());
        assert!(validate_road([-1, -1], [0, 0]).is_ok());
    }

    #[test]
    fn commands_before_hello_are_rejected() {
        let mut session = Session::new(LOOPBACK_SEED);
        for command in [
            ClientCommand::Ping { nonce: 1 },
            ClientCommand::SetTax {
                resident_rate: 10,
                business_rate: 10,
            },
            ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [1, 0],
            },
            ClientCommand::TimeControl {
                action: TimeAction::Pause,
            },
        ] {
            expect_reject(&session.handle(command), codes::HELLO_REQUIRED);
        }

        match session.handle(hello()).as_slice() {
            [ServerMessage::Welcome {
                protocol_version, ..
            }] => assert_eq!(*protocol_version, PROTOCOL_VERSION),
            other => panic!("expected welcome, got {other:?}"),
        }
        assert_eq!(
            session.handle(ClientCommand::Ping { nonce: 9 }),
            vec![ServerMessage::Pong { nonce: 9 }]
        );
    }

    #[test]
    fn duplicate_hello_is_rejected_without_state_change() {
        let mut session = Session::new(LOOPBACK_SEED);
        assert!(matches!(
            session.handle(hello()).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
        expect_reject(&session.handle(hello()), codes::HELLO_DUPLICATE);
        assert_eq!(session.tick(), 0);
    }

    #[test]
    fn rejected_hello_does_not_block_a_later_valid_hello() {
        let mut session = Session::new(LOOPBACK_SEED);
        expect_reject(
            &session.handle(ClientCommand::Hello {
                protocol_version: PROTOCOL_VERSION + 1,
                content_hash: valid_hash(),
                player_name: "mayor".to_string(),
            }),
            codes::PROTOCOL_VERSION_MISMATCH,
        );
        assert!(matches!(
            session.handle(hello()).as_slice(),
            [ServerMessage::Welcome { .. }]
        ));
    }

    #[test]
    fn disconnect_before_hello_closes_the_session() {
        let mut session = Session::new(LOOPBACK_SEED);
        assert_eq!(
            session.handle(ClientCommand::Disconnect),
            vec![ServerMessage::Goodbye]
        );
        assert!(session.is_closed());
        expect_reject(
            &session.handle(ClientCommand::Ping { nonce: 1 }),
            codes::SESSION_CLOSED,
        );
    }

    #[test]
    fn invalid_payloads_do_not_advance_the_tick() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());

        expect_reject(
            &session.handle(ClientCommand::SetTax {
                resident_rate: 101,
                business_rate: 10,
            }),
            codes::TAX_RATE_OUT_OF_RANGE,
        );
        expect_reject(
            &session.handle(ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [0, 0],
            }),
            codes::ROAD_EMPTY,
        );
        assert_eq!(session.tick(), 0);

        let messages = session.handle(ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        });
        match expect_snapshot(&messages) {
            ServerMessage::Snapshot { tick, .. } => assert_eq!(*tick, 1),
            _ => unreachable!(),
        }
        assert_eq!(session.tick(), 1);
    }

    #[test]
    fn time_control_updates_the_snapshot() {
        let mut session = Session::new(LOOPBACK_SEED);
        session.handle(hello());
        let messages = session.handle(ClientCommand::TimeControl {
            action: TimeAction::Pause,
        });
        match expect_snapshot(&messages) {
            ServerMessage::Snapshot { tick, .. } => assert_eq!(*tick, 1),
            _ => unreachable!(),
        }
        assert_eq!(session.tick(), 1);
    }

    #[test]
    fn transport_snapshot_is_never_paused() {
        let mut paused_session = Session::new(LOOPBACK_SEED);
        // Even with the internal bit set, the transport snapshot reports the
        // wire contract: there is no authoritative time control here.
        paused_session.paused = true;
        for session in [Session::new(LOOPBACK_SEED), paused_session] {
            match session.snapshot() {
                ServerMessage::Snapshot { paused, .. } => {
                    assert!(!paused, "the transport session has no time control");
                }
                other => panic!("expected snapshot, got {other:?}"),
            }
        }
    }

    #[test]
    fn transport_checksum_covers_the_pause_bit() {
        // The authoritative world checksum deliberately excludes `paused`,
        // but the transport-only session mixes it in. Set the field directly
        // so tick and speed match and only the pause bit can move the digest.
        let unpaused = Session::new(LOOPBACK_SEED);
        let mut paused = Session::new(LOOPBACK_SEED);
        paused.paused = true;
        assert_ne!(unpaused.checksum(), paused.checksum());
    }

    #[test]
    fn snapshots_are_deterministic_for_a_seed() {
        fn transcript() -> Vec<ServerMessage> {
            let mut session = Session::new(LOOPBACK_SEED);
            let mut messages = session.handle(hello());
            messages.extend(session.handle(ClientCommand::Ping { nonce: 3 }));
            messages.extend(session.handle(ClientCommand::PlaceRoad {
                start: [0, 0],
                end: [8, 4],
            }));
            messages.extend(session.handle(ClientCommand::SetTax {
                resident_rate: 11,
                business_rate: 7,
            }));
            messages.extend(session.handle(ClientCommand::Disconnect));
            messages
        }

        let first = transcript();
        let second = transcript();
        assert_eq!(first, second);
        match first.first() {
            Some(ServerMessage::Welcome { session_id, .. }) => {
                assert_eq!(session_id, &session_id_for_seed(LOOPBACK_SEED));
            }
            other => panic!("expected welcome, got {other:?}"),
        }
        assert_ne!(
            session_id_for_seed(LOOPBACK_SEED),
            session_id_for_seed(LOOPBACK_SEED + 1)
        );
    }

    #[test]
    fn loopback_handshake_is_deterministic() {
        let first = run_loopback_smoke().expect("loopback smoke");
        assert_eq!(first.frames, LOOPBACK_TOTAL_FRAMES);
        assert_eq!(first.session_id, session_id_for_seed(LOOPBACK_SEED));
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));

        let second = run_loopback_smoke().expect("second loopback smoke");
        assert_eq!(first, second);
    }

    // --- Malformed-frame corpus -------------------------------------------
    //
    // Deterministic, in-memory cases only: no sockets, no randomness, no
    // proptest. The corpus covers every truncation of a valid frame, every
    // one-byte mutation of that frame, the length-prefix boundaries, and the
    // decode-time payload classes. If a production change makes the frame
    // layout or an error code drift, these tests fail with the exact case.

    /// Read one JSON frame as a command, keeping the reader position explicit.
    fn read_command(bytes: &[u8]) -> Result<ClientCommand, FrameError> {
        let mut reader = bytes;
        read_json_frame(&mut reader)
    }

    /// Write a raw payload as one frame; the caller guarantees it fits.
    fn framed_payload(payload: &[u8]) -> Vec<u8> {
        let mut frame = Vec::new();
        write_frame(&mut frame, payload).expect("payload fits in one frame");
        frame
    }

    /// Reader that serves one four-byte header and then reports EOF, counting
    /// any read that would consume the claimed body.
    #[derive(Default)]
    struct HeaderOnlyReader {
        header: [u8; 4],
        offset: usize,
        body_reads: usize,
    }

    impl HeaderOnlyReader {
        fn new(length: u32) -> Self {
            Self {
                header: length.to_be_bytes(),
                offset: 0,
                body_reads: 0,
            }
        }
    }

    impl Read for HeaderOnlyReader {
        fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
            if self.offset < self.header.len() {
                let count = (self.header.len() - self.offset).min(buffer.len());
                buffer[..count].copy_from_slice(&self.header[self.offset..self.offset + count]);
                self.offset += count;
                return Ok(count);
            }
            self.body_reads += 1;
            Ok(0)
        }
    }

    fn assert_bounded_frame_message(error: &FrameError) {
        // serde's unknown-variant error lists every supported tag and is the
        // largest fixed message in the corpus; client input is never echoed.
        assert!(
            error.message().len() <= 1024,
            "frame error is unexpectedly large ({} bytes): {}",
            error.message().len(),
            error.message()
        );
    }

    fn assert_bounded_rejection(rejection: &Rejection) {
        assert!(
            rejection.message.len() <= 1024,
            "rejection is unexpectedly large ({} bytes)",
            rejection.message.len()
        );
    }

    #[test]
    fn malformed_corpus_truncated_hello_never_decodes() {
        let mut frame = Vec::new();
        write_json_frame(&mut frame, &hello()).expect("hello frames");
        let payload_len = frame.len() - 4;
        assert!(payload_len > 8);

        let mut cases = 0usize;
        for len in 0..frame.len() {
            let error = read_command(&frame[..len])
                .expect_err("a truncated frame must never produce a command");
            cases += 1;
            assert_eq!(error.code(), codes::FRAME_TRUNCATED);
            match (&error, len) {
                (FrameError::Truncated { expected, actual }, 0..=3) => {
                    assert_eq!((*expected, *actual), (4, len), "header prefix {len}");
                }
                (FrameError::Truncated { expected, actual }, _) => {
                    assert_eq!(
                        (*expected, *actual),
                        (payload_len, len - 4),
                        "payload prefix {len}"
                    );
                }
                (other, _) => panic!("truncation {len}: expected truncation, got {other:?}"),
            }
            assert_bounded_frame_message(&error);
        }

        assert_eq!(cases, frame.len(), "every strict prefix is covered");
        let decoded = read_command(&frame).expect("the complete frame decodes");
        assert_eq!(decoded, hello());
    }

    #[test]
    fn malformed_corpus_byte_mutations_are_typed_and_lossless() {
        let mut original = Vec::new();
        write_json_frame(&mut original, &hello()).expect("hello frames");
        let payload_len = original.len() - 4;
        assert!(payload_len > 8);

        let mut framing_errors = 0usize;
        let mut decode_errors = 0usize;
        let mut accepted = 0usize;
        let mut accepted_header_mutations = 0usize;

        for offset in 0..original.len() {
            for mask in [0xff_u8, 0x01_u8] {
                let mut mutated = original.clone();
                mutated[offset] ^= mask;

                let mut reader = mutated.as_slice();
                match read_frame(&mut reader) {
                    Err(error) => {
                        framing_errors += 1;
                        assert!(
                            matches!(
                                error,
                                FrameError::ZeroLength
                                    | FrameError::Oversized { .. }
                                    | FrameError::Truncated { .. }
                            ),
                            "mutation at {offset} mask {mask:#04x}: unexpected {error:?}"
                        );
                        assert_bounded_frame_message(&error);
                    }
                    Ok(payload) => match decode_json::<ClientCommand>(&payload) {
                        Ok(command) => {
                            accepted += 1;
                            if offset < 4 {
                                accepted_header_mutations += 1;
                            }
                            // Accepted bytes are lossless: re-encoding the
                            // decoded command reproduces the exact payload,
                            // and the command layer agrees.
                            assert_eq!(
                                encode_json(&command).expect("accepted command encodes"),
                                payload,
                                "mutation at {offset} mask {mask:#04x} is not lossless"
                            );
                            assert_eq!(
                                decode_client_command(&payload),
                                Ok(command),
                                "mutation at {offset} mask {mask:#04x} decoders disagree"
                            );
                        }
                        Err(error) => {
                            decode_errors += 1;
                            let expected = if std::str::from_utf8(&payload).is_ok() {
                                codes::FRAME_INVALID_JSON
                            } else {
                                codes::FRAME_INVALID_UTF8
                            };
                            assert_eq!(
                                error.code(),
                                expected,
                                "mutation at {offset} mask {mask:#04x}"
                            );
                            assert_bounded_frame_message(&error);

                            // A payload that reaches the command layer must be
                            // rejected with a typed rejection, never a panic.
                            let rejection = decode_client_command(&payload)
                                .expect_err("the command layer rejects a frame decode error");
                            assert!(
                                matches!(
                                    rejection.code,
                                    codes::COMMAND_INVALID_JSON
                                        | codes::COMMAND_INVALID_FIELDS
                                        | codes::COMMAND_UNKNOWN_TAG
                                ),
                                "mutation at {offset} mask {mask:#04x}: {rejection:?}"
                            );
                            assert_bounded_rejection(&rejection);
                        }
                    },
                }
            }
        }

        // One mask per byte, both masks for every offset.
        assert_eq!(
            framing_errors + decode_errors + accepted,
            original.len() * 2
        );
        // A shorter claimed length can still frame, but the shortened Hello
        // is never valid JSON; no header mutation yields a command.
        assert_eq!(accepted_header_mutations, 0);
        assert!(decode_errors > 0, "the corpus must include typed failures");
        assert!(accepted > 0, "some 0x01 value mutations remain valid JSON");
    }

    #[test]
    fn malformed_corpus_length_prefixes_reject_before_body_read() {
        let cap = u32::try_from(MAX_FRAME_LEN).expect("cap fits u32");
        let cases: [(u32, &str, bool); 5] = [
            (0, codes::FRAME_ZERO_LENGTH, false),
            (1, codes::FRAME_TRUNCATED, true),
            (cap, codes::FRAME_TRUNCATED, true),
            (cap + 1, codes::FRAME_OVERSIZED, false),
            (u32::MAX, codes::FRAME_OVERSIZED, false),
        ];

        for (claimed, expected_code, reads_body) in cases {
            let mut reader = HeaderOnlyReader::new(claimed);
            let error = read_frame(&mut reader).expect_err("header alone cannot make a frame");
            assert_eq!(error.code(), expected_code, "length {claimed}");
            assert_eq!(
                reader.body_reads > 0,
                reads_body,
                "length {claimed} body-read classification"
            );
            let len = usize::try_from(claimed).expect("usize fits the target");
            match error {
                FrameError::ZeroLength => {
                    assert_eq!(error.message(), "frame payload must not be empty");
                }
                FrameError::Oversized { len: reported } => {
                    assert_eq!(reported, len);
                    assert_eq!(
                        error.message(),
                        format!("frame payload is {reported} bytes; maximum is {MAX_FRAME_LEN}")
                    );
                }
                FrameError::Truncated { expected, actual } => {
                    assert_eq!(expected, len);
                    assert_eq!(actual, 0);
                    assert_eq!(
                        error.message(),
                        format!("frame is truncated: expected {expected} bytes, received 0")
                    );
                }
                other => panic!("length {claimed}: unexpected {other:?}"),
            }
        }

        // The cap itself is a legal claim: the reader allocates at most
        // MAX_FRAME_LEN and immediately observes EOF. Anything above it is
        // rejected before a body buffer is even considered.
        assert!(cap as usize == MAX_FRAME_LEN);
    }

    #[test]
    fn malformed_corpus_invalid_utf8_and_deep_nesting_are_typed() {
        let prefix = br#"{"type":"ping","nonce":1}"#;
        let mut invalid_utf8 = prefix.to_vec();
        invalid_utf8.push(0xff);
        let error = read_command(&framed_payload(&invalid_utf8))
            .expect_err("invalid UTF-8 must not decode");
        assert_eq!(error.code(), codes::FRAME_INVALID_UTF8);
        assert_eq!(
            error.message(),
            format!("frame payload is not valid UTF-8 at byte {}", prefix.len())
        );
        assert_bounded_frame_message(&error);

        // Nesting beyond serde_json's recursion budget fails closed as a typed
        // JSON error; it must not overflow the stack or exhaust memory.
        let deep = format!(
            r#"{{"type":"ping","nonce":{}{}}}"#,
            "[".repeat(512),
            "]".repeat(512)
        );
        assert!(deep.len() < MAX_FRAME_LEN);
        let error = read_command(&framed_payload(deep.as_bytes()))
            .expect_err("unbounded nesting must not decode");
        assert_eq!(error.code(), codes::FRAME_INVALID_JSON);
        assert!(
            error.message().contains("recursion limit"),
            "unexpected nesting error: {}",
            error.message()
        );
        assert_bounded_frame_message(&error);
        let rejection = decode_client_command(deep.as_bytes())
            .expect_err("the command layer also bounds nesting");
        assert_eq!(rejection.code, codes::COMMAND_INVALID_JSON);
        assert_bounded_rejection(&rejection);

        // Nesting inside the budget is accepted as JSON, then rejected by the
        // command's field type, so the bound is not an accidental parse loss.
        let shallow = format!(
            r#"{{"type":"ping","nonce":{}{}}}"#,
            "[".repeat(64),
            "]".repeat(64)
        );
        let rejection =
            decode_client_command(shallow.as_bytes()).expect_err("an array is not a u64 nonce");
        assert_eq!(rejection.code, codes::COMMAND_INVALID_FIELDS);
        assert_bounded_rejection(&rejection);
    }

    #[test]
    fn malformed_corpus_one_mib_strings_are_bounded_by_the_cap() {
        // A 1 MiB string cannot fit inside a 1 MiB JSON payload. Encoding is
        // bounded by the message, but framing refuses it and writes nothing.
        let huge = ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: valid_hash(),
            player_name: "x".repeat(MAX_FRAME_LEN),
        };
        let mut frame = Vec::new();
        let error = write_json_frame(&mut frame, &huge).expect_err("1 MiB string cannot frame");
        assert_eq!(error.code(), codes::FRAME_OVERSIZED);
        match &error {
            FrameError::Oversized { len } => assert!(*len > MAX_FRAME_LEN),
            other => panic!("expected oversized, got {other:?}"),
        }
        assert_bounded_frame_message(&error);
        assert!(
            frame.is_empty(),
            "write_frame must not emit a partial frame"
        );

        // The largest string that still fits the cap round-trips exactly; the
        // reader never grows past one payload buffer.
        let text = "x".repeat(MAX_FRAME_LEN - 64);
        let chat = ClientCommand::Chat { text: text.clone() };
        let mut frame = Vec::new();
        write_json_frame(&mut frame, &chat).expect("the chat fits under the cap");
        assert!(frame.len() <= MAX_FRAME_LEN + 4);
        let decoded = read_command(&frame).expect("the capped frame decodes");
        match decoded {
            ClientCommand::Chat { text: decoded_text } => {
                assert_eq!(decoded_text.len(), text.len());
                assert_eq!(decoded_text, text);
            }
            other => panic!("expected chat, got {other:?}"),
        }
    }

    #[test]
    fn kick_reason_is_bounded_and_control_free() {
        let valid = format!(
            r#"{{"type":"kick","player_id":7,"reason":"{}"}}"#,
            "x".repeat(MAX_KICK_REASON_CHARS)
        );
        assert!(matches!(
            decode_client_command(valid.as_bytes()).expect("bounded reason"),
            ClientCommand::Kick { player_id: 7, .. }
        ));

        let too_long = format!(
            r#"{{"type":"kick","player_id":7,"reason":"{}"}}"#,
            "x".repeat(MAX_KICK_REASON_CHARS + 1)
        );
        let error = decode_client_command(too_long.as_bytes()).expect_err("too long");
        assert_eq!(error.code, codes::COMMAND_INVALID_FIELDS);

        let control = br#"{"type":"kick","player_id":7,"reason":"line\nbreak"}"#;
        let error = decode_client_command(control).expect_err("control character");
        assert_eq!(error.code, codes::COMMAND_INVALID_FIELDS);
    }

    #[test]
    fn malformed_corpus_command_fields_are_typed() {
        // Duplicate non-tag fields are collapsed by the JSON value pass; the
        // last occurrence wins deterministically. Pinned here so a parser or
        // serde upgrade that changes this is a visible test failure.
        let duplicate_nonce = decode_client_command(br#"{"type":"ping","nonce":1,"nonce":2}"#)
            .expect("duplicate non-tag fields resolve deterministically");
        assert_eq!(duplicate_nonce, ClientCommand::Ping { nonce: 2 });

        // A duplicate tag also resolves last-wins, then normal field
        // validation applies.
        let duplicate_tag =
            decode_client_command(br#"{"type":"ping","type":"hello"}"#).unwrap_err();
        assert_eq!(duplicate_tag.code, codes::COMMAND_INVALID_FIELDS);
        assert_bounded_rejection(&duplicate_tag);

        let unknown = decode_client_command(br#"{"type":"launch_missiles"}"#).unwrap_err();
        assert_eq!(unknown.code, codes::COMMAND_UNKNOWN_TAG);
        assert_eq!(unknown.message, "unknown command tag `launch_missiles`");
        assert_bounded_rejection(&unknown);

        let missing = decode_client_command(br#"{"type":"ping"}"#).expect_err("nonce is required");
        assert_eq!(missing.code, codes::COMMAND_INVALID_FIELDS);
        assert!(
            missing.message.contains("missing field `nonce`"),
            "unexpected missing-field message: {}",
            missing.message
        );
        assert_bounded_rejection(&missing);

        let wrong_type = decode_client_command(br#"{"type":"ping","nonce":"1"}"#)
            .expect_err("nonce must be a number");
        assert_eq!(wrong_type.code, codes::COMMAND_INVALID_FIELDS);
        assert!(
            wrong_type.message.contains("invalid type"),
            "unexpected wrong-type message: {}",
            wrong_type.message
        );
        assert_bounded_rejection(&wrong_type);

        // A non-object root has no string `type` field.
        let not_an_object = decode_client_command(b"[]").expect_err("array root");
        assert_eq!(not_an_object.code, codes::COMMAND_INVALID_FIELDS);
        assert_bounded_rejection(&not_an_object);

        // Trailing bytes survive framing (the prefix length is honest) and are
        // rejected by the JSON decoder.
        let trailing = framed_payload(br#"{"type":"ping","nonce":1} trailing"#);
        let error = read_command(&trailing).expect_err("trailing bytes must not decode");
        assert_eq!(error.code(), codes::FRAME_INVALID_JSON);
        assert!(
            error.message().contains("trailing characters"),
            "unexpected trailing-bytes message: {}",
            error.message()
        );
        assert_bounded_frame_message(&error);

        // JSON whitespace around one value is accepted; whitespace alone is
        // not a command.
        let whitespace = framed_payload(b"\r\n\t {\"type\":\"ping\",\"nonce\":7}\r\n\t");
        let decoded = read_command(&whitespace).expect("JSON whitespace is accepted");
        assert_eq!(decoded, ClientCommand::Ping { nonce: 7 });
        let blank = read_command(&framed_payload(b" \r\n\t ")).expect_err("blank payload");
        assert_eq!(blank.code(), codes::FRAME_INVALID_JSON);
        assert_bounded_frame_message(&blank);
    }

    #[test]
    fn malformed_corpus_two_frame_stream_keeps_position() {
        let mut first = Vec::new();
        write_json_frame(&mut first, &hello()).expect("hello frames");
        let second_message = ClientCommand::Ping { nonce: 0xfeed };
        let mut second = Vec::new();
        write_json_frame(&mut second, &second_message).expect("ping frames");
        let second_payload_len = second.len() - 4;

        let mut stream = first.clone();
        stream.extend_from_slice(&second[..second.len() - 3]);
        let mut reader = stream.as_slice();

        let decoded: ClientCommand = read_json_frame(&mut reader).expect("first frame decodes");
        assert_eq!(decoded, hello());
        assert_eq!(
            reader.len(),
            stream.len() - first.len(),
            "the reader stops exactly at the frame boundary"
        );

        let error = read_json_frame::<_, ClientCommand>(&mut reader)
            .expect_err("the truncated second frame must fail");
        match &error {
            FrameError::Truncated { expected, actual } => {
                assert_eq!(*expected, second_payload_len);
                assert_eq!(*actual, second_payload_len - 3);
            }
            other => panic!("expected truncation, got {other:?}"),
        }
        assert!(reader.is_empty(), "a truncated body is consumed to EOF");
        assert_bounded_frame_message(&error);

        // The complete stream yields both commands in order.
        let mut complete = first.clone();
        complete.extend_from_slice(&second);
        let mut complete_reader = complete.as_slice();
        let first_decoded: ClientCommand =
            read_json_frame(&mut complete_reader).expect("first decodes");
        let second_decoded: ClientCommand =
            read_json_frame(&mut complete_reader).expect("second decodes");
        assert_eq!(first_decoded, hello());
        assert_eq!(second_decoded, second_message);
        assert!(complete_reader.is_empty());
    }

    #[test]
    fn serve_connection_treats_an_empty_peer_close_as_clean() {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let address = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (stream, _peer) = listener.accept().unwrap();
            serve_connection(stream, LOOPBACK_SEED)
        });

        // A port probe that connects and immediately drops writes no frame.
        drop(TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT).unwrap());
        assert_eq!(server.join().unwrap().unwrap(), 0);
    }
}
