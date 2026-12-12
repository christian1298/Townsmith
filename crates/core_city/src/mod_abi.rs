//! Proposed host ABI v0 for sandboxed content scripts (D-046).
//!
//! This module is a **specification and validator**, not a runtime. It names the
//! host calls a future sandbox may expose, their shapes, and their replay
//! properties, and it can validate a declared import list against that table.
//! Nothing here executes a module, allocates a store, or touches a file or
//! socket.
//!
//! The sandbox validator ([`crate::mod_sandbox`]) keeps
//! [`crate::mod_sandbox::ALLOWED_HOST_IMPORTS`] empty, so a pack still cannot
//! declare any import. Adopting this ABI means moving these names into that
//! list in the same change that lands the runtime, behind an explicit opt-in,
//! with the fuel/memory limits already documented for scripts.
//!
//! # Content view (D-047)
//!
//! [`env.read_definition`](HOST_CALLS) reads from a closed allowlist of six
//! content kinds, each with a pinned schema version ([`DEFINITION_KINDS`]).
//! [`DefinitionView`] captures the world's single live-pack identity when the
//! script host is constructed, so a pack change mid-session is invisible until
//! the host is rebuilt. Unknown kinds and IDs return a typed
//! [`ReadDefinitionError`] with no partial read, and the same pinned pack and ID
//! always yield identical bytes.
//!
//! # Event bounds (D-048)
//!
//! [`env.emit_event`](HOST_CALLS) feeds [`EventQueue`], a FIFO bounded to
//! [`MAX_EVENTS_PER_INSTANCE_PER_TICK`] per script instance and
//! [`MAX_EVENTS_PER_TICK`] across the tick. Overflow drops the **newest** event,
//! increments the instance counter, and never fails the tick. Drain order is
//! deterministic by `(script id, emission index)`.
//!
//! # Shapes
//!
//! Parameters and results use WASM32 value types only: `i32`/`i64` are numbers
//! or `(ptr, len)` pairs into the module's own linear memory, never host
//! pointers. A call that copies bytes takes an explicit capacity and returns
//! the written length or a negative error code, so the host never overruns the
//! module's memory.
//!
//! # Determinism
//!
//! Every call is either deterministic for a given script instance and tick, or
//! explicitly marked non-deterministic. `rng_next` is deterministic because the
//! host seeds one stream per script instance from the world seed, which keeps
//! headless replay and cohort validation byte-identical. No call may read wall
//! clock time, filesystem state, or network state.

use crate::content_docs::DocumentKind;
use crate::registry::is_valid_id;

/// Host ABI version understood by this specification.
pub const ABI_VERSION: u16 = 0;

/// Schema version of every content kind exposed by `read_definition` in ABI v0.
///
/// This mirrors [`crate::content_docs::CONTENT_DOC_FORMAT_VERSION`]. A kind may
/// bump its own version later without moving the others.
pub const READ_DEFINITION_SCHEMA_VERSION: u32 = 1;

/// Maximum events one script instance may queue in one tick (D-048).
pub const MAX_EVENTS_PER_INSTANCE_PER_TICK: usize = 256;

/// Maximum events every script instance may queue together in one tick (D-048).
pub const MAX_EVENTS_PER_TICK: usize = 4096;

/// Maximum host imports one module may declare.
pub const MAX_HOST_IMPORTS: usize = 8;

/// Maximum bytes one structured host call may copy in each direction.
pub const MAX_CALL_BYTES: u32 = 4096;

/// One host call in the proposed ABI.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HostCallSpec {
    /// Fully qualified import name (`env.<name>`).
    pub name: &'static str,
    /// Parameter list in WASM32 order, as `(name, type)` pairs.
    pub params: &'static [(&'static str, &'static str)],
    /// Result type list (usually one `i32` status).
    pub returns: &'static [&'static str],
    /// Whether the result is reproducible for a given instance and tick.
    pub deterministic: bool,
    /// Per-call byte budget for copied payloads.
    pub max_bytes: u32,
}

/// The proposed v0 host calls, in stable declaration order.
pub const HOST_CALLS: [HostCallSpec; 5] = [
    HostCallSpec {
        name: "env.log",
        params: &[("level", "i32"), ("ptr", "i32"), ("len", "i32")],
        returns: &[],
        deterministic: true,
        max_bytes: 1024,
    },
    HostCallSpec {
        name: "env.get_tick",
        params: &[],
        returns: &["i64"],
        deterministic: true,
        max_bytes: 0,
    },
    HostCallSpec {
        name: "env.read_definition",
        params: &[
            ("kind_ptr", "i32"),
            ("kind_len", "i32"),
            ("id_ptr", "i32"),
            ("id_len", "i32"),
            ("out_ptr", "i32"),
            ("out_cap", "i32"),
        ],
        returns: &["i32"],
        deterministic: true,
        max_bytes: MAX_CALL_BYTES,
    },
    HostCallSpec {
        name: "env.emit_event",
        params: &[
            ("topic_ptr", "i32"),
            ("topic_len", "i32"),
            ("payload_ptr", "i32"),
            ("payload_len", "i32"),
        ],
        returns: &["i32"],
        deterministic: true,
        max_bytes: MAX_CALL_BYTES,
    },
    HostCallSpec {
        name: "env.rng_next",
        params: &[],
        returns: &["i64"],
        deterministic: true,
        max_bytes: 0,
    },
];

/// A rejected host import.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AbiError {
    /// The import name is not in [`HOST_CALLS`].
    Unknown {
        /// Rejected name.
        name: String,
    },
    /// More imports were declared than [`MAX_HOST_IMPORTS`].
    TooMany {
        /// Declared count.
        count: usize,
    },
    /// The same import was declared twice.
    Duplicate {
        /// Repeated name.
        name: String,
    },
}

impl AbiError {
    /// Stable diagnostic code.
    #[must_use]
    pub fn code(&self) -> &'static str {
        match self {
            Self::Unknown { .. } => "abi.unknown_import",
            Self::TooMany { .. } => "abi.too_many_imports",
            Self::Duplicate { .. } => "abi.duplicate_import",
        }
    }
}

/// Look up one host call by its fully qualified import name.
#[must_use]
pub fn host_call(name: &str) -> Option<&'static HostCallSpec> {
    HOST_CALLS.iter().find(|call| call.name == name)
}

/// Every fully qualified import name, in declaration order.
#[must_use]
pub fn host_call_names() -> Vec<&'static str> {
    HOST_CALLS.iter().map(|call| call.name).collect()
}

/// Validate a module's declared import list against the proposed ABI.
///
/// The check is order-preserving and rejects unknown names, duplicates, and an
/// oversized list. It says nothing about the module body; the sandbox validator
/// still owns every other rule.
///
/// # Errors
///
/// Returns the first structural problem in declaration order.
pub fn validate_imports(names: &[&str]) -> Result<&'static [HostCallSpec], AbiError> {
    if names.len() > MAX_HOST_IMPORTS {
        return Err(AbiError::TooMany { count: names.len() });
    }
    for (index, name) in names.iter().enumerate() {
        if host_call(name).is_none() {
            return Err(AbiError::Unknown {
                name: (*name).to_string(),
            });
        }
        if names[..index].contains(name) {
            return Err(AbiError::Duplicate {
                name: (*name).to_string(),
            });
        }
    }
    Ok(&HOST_CALLS)
}

// ---------------------------------------------------------------------------
// Content view (D-047)
// ---------------------------------------------------------------------------

/// One content kind exposed by `read_definition`.
///
/// The wire name is the plural document section (`materials`, `buildings`, …)
/// so it matches the pack JSON and the bridge `content_definition` call.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ContentKind {
    /// Wire name accepted by `read_definition`.
    pub kind: &'static str,
    /// Canonical document kind behind the wire name.
    pub document: DocumentKind,
    /// Schema version returned with every read of this kind.
    pub schema_version: u32,
}

/// The closed, ordered allowlist of kinds `read_definition` may return.
///
/// It is exactly [`DocumentKind::ALL`]. Jobs, district policies, and locale
/// strings are code-defined (D-018/D-023/D-030/D-031/D-022) and have no content
/// document schema, so they are deliberately absent (D-047).
pub const DEFINITION_KINDS: [ContentKind; 6] = [
    ContentKind {
        kind: "materials",
        document: DocumentKind::Material,
        schema_version: READ_DEFINITION_SCHEMA_VERSION,
    },
    ContentKind {
        kind: "props",
        document: DocumentKind::Prop,
        schema_version: READ_DEFINITION_SCHEMA_VERSION,
    },
    ContentKind {
        kind: "rooms",
        document: DocumentKind::Room,
        schema_version: READ_DEFINITION_SCHEMA_VERSION,
    },
    ContentKind {
        kind: "recipes",
        document: DocumentKind::Recipe,
        schema_version: READ_DEFINITION_SCHEMA_VERSION,
    },
    ContentKind {
        kind: "buildings",
        document: DocumentKind::Building,
        schema_version: READ_DEFINITION_SCHEMA_VERSION,
    },
    ContentKind {
        kind: "tech",
        document: DocumentKind::Tech,
        schema_version: READ_DEFINITION_SCHEMA_VERSION,
    },
];

/// Look up one exposed content kind by its wire name.
#[must_use]
pub fn definition_kind(kind: &str) -> Option<&'static ContentKind> {
    DEFINITION_KINDS.iter().find(|spec| spec.kind == kind)
}

/// Every exposed kind wire name, in declaration order.
#[must_use]
pub fn definition_kind_names() -> Vec<&'static str> {
    DEFINITION_KINDS.iter().map(|spec| spec.kind).collect()
}

/// Content identity a script host's definition view is pinned to (D-047).
///
/// A live world carries one pack identity (D-045); a base-only world pins the
/// base registry identity. The pin is captured once at host construction and is
/// never updated by a read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DefinitionViewPin {
    pack_id: Option<String>,
    pack_version: u32,
    documents_checksum: String,
}

impl DefinitionViewPin {
    /// A world with one live content pack.
    #[must_use]
    pub fn live(
        pack_id: impl Into<String>,
        pack_version: u32,
        documents_checksum: impl Into<String>,
    ) -> Self {
        Self {
            pack_id: Some(pack_id.into()),
            pack_version,
            documents_checksum: documents_checksum.into(),
        }
    }

    /// A base-only world.
    #[must_use]
    pub fn base_only(documents_checksum: impl Into<String>) -> Self {
        Self {
            pack_id: None,
            pack_version: 0,
            documents_checksum: documents_checksum.into(),
        }
    }

    /// Live pack ID, or `None` for base-only.
    #[must_use]
    pub fn pack_id(&self) -> Option<&str> {
        self.pack_id.as_deref()
    }

    /// Pack version, or `0` for base-only.
    #[must_use]
    pub fn pack_version(&self) -> u32 {
        self.pack_version
    }

    /// Canonical documents checksum captured with the pin.
    #[must_use]
    pub fn documents_checksum(&self) -> &str {
        &self.documents_checksum
    }
}

/// One successful `read_definition` result.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DefinitionRead {
    /// Schema version of the kind that produced these bytes.
    pub schema_version: u32,
    /// Canonical bytes for the definition.
    pub bytes: Vec<u8>,
}

/// A rejected `read_definition` call.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ReadDefinitionError {
    /// The kind is not in [`DEFINITION_KINDS`].
    UnknownKind {
        /// Rejected kind.
        kind: String,
    },
    /// The ID does not match the namespaced v1 pattern (D-006).
    InvalidId {
        /// Accepted kind wire name.
        kind: &'static str,
        /// Rejected ID.
        id: String,
    },
    /// The ID is well formed but absent from the pinned view.
    UnknownId {
        /// Accepted kind wire name.
        kind: &'static str,
        /// Missing ID.
        id: String,
    },
}

impl ReadDefinitionError {
    /// Stable diagnostic code.
    #[must_use]
    pub fn code(&self) -> &'static str {
        match self {
            Self::UnknownKind { .. } => "abi.unknown_kind",
            Self::InvalidId { .. } => "abi.invalid_id",
            Self::UnknownId { .. } => "abi.unknown_id",
        }
    }
}

/// A pinned, read-only view of one world's content for a script host.
///
/// `lookup` is the host's canonical serializer: it returns the same bytes for
/// the same `(kind, id)` in the same pinned pack, or `None` when the ID is
/// absent. The view never falls back to another kind, pack, or the base layer.
pub struct DefinitionView<F> {
    pin: DefinitionViewPin,
    lookup: F,
}

impl<F> DefinitionView<F>
where
    F: Fn(DocumentKind, &str) -> Option<Vec<u8>>,
{
    /// Pin a view to one content identity.
    #[must_use]
    pub fn new(pin: DefinitionViewPin, lookup: F) -> Self {
        Self { pin, lookup }
    }

    /// The identity this view was constructed with.
    #[must_use]
    pub fn pin(&self) -> &DefinitionViewPin {
        &self.pin
    }

    /// Validate and execute one `read_definition` call.
    ///
    /// # Errors
    ///
    /// Returns [`ReadDefinitionError::UnknownKind`] for a kind outside the
    /// allowlist, [`ReadDefinitionError::InvalidId`] for a malformed ID, and
    /// [`ReadDefinitionError::UnknownId`] when the pinned view does not hold it.
    /// No error returns partial bytes.
    pub fn read_definition(
        &self,
        kind: &str,
        id: &str,
    ) -> Result<DefinitionRead, ReadDefinitionError> {
        let spec = definition_kind(kind).ok_or_else(|| ReadDefinitionError::UnknownKind {
            kind: kind.to_string(),
        })?;
        if !is_valid_id(id) {
            return Err(ReadDefinitionError::InvalidId {
                kind: spec.kind,
                id: id.to_string(),
            });
        }
        let bytes =
            (self.lookup)(spec.document, id).ok_or_else(|| ReadDefinitionError::UnknownId {
                kind: spec.kind,
                id: id.to_string(),
            })?;
        Ok(DefinitionRead {
            schema_version: spec.schema_version,
            bytes,
        })
    }
}

// ---------------------------------------------------------------------------
// Event bounds (D-048)
// ---------------------------------------------------------------------------

/// Why `emit_event` dropped the newest event.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DropReason {
    /// The emitting instance reached [`MAX_EVENTS_PER_INSTANCE_PER_TICK`].
    InstanceCap,
    /// The tick reached [`MAX_EVENTS_PER_TICK`] across all instances.
    GlobalCap,
}

/// The result of one `emit_event` push.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PushOutcome {
    /// Queued at this per-instance emission index.
    Accepted {
        /// Monotonic index within the instance and tick.
        index: u64,
    },
    /// Dropped-newest; earlier queued events are unchanged.
    Dropped {
        /// Which cap rejected it.
        reason: DropReason,
    },
}

/// The tick-wide event budget shared by every script instance.
#[derive(Debug, Clone)]
pub struct EventBudget {
    capacity: usize,
    used: usize,
}

impl EventBudget {
    /// A budget with the default [`MAX_EVENTS_PER_TICK`] cap.
    #[must_use]
    pub fn new() -> Self {
        Self::with_capacity(MAX_EVENTS_PER_TICK)
    }

    /// A budget with an explicit cap, for tests and smaller host ticks.
    #[must_use]
    pub fn with_capacity(capacity: usize) -> Self {
        Self { capacity, used: 0 }
    }

    /// Configured cap.
    #[must_use]
    pub fn capacity(&self) -> usize {
        self.capacity
    }

    /// Events accepted so far this tick.
    #[must_use]
    pub fn used(&self) -> usize {
        self.used
    }

    /// Events still available this tick.
    #[must_use]
    pub fn remaining(&self) -> usize {
        self.capacity.saturating_sub(self.used)
    }

    /// Reserve one slot, or report that the tick budget is exhausted.
    fn try_accept(&mut self) -> bool {
        if self.used < self.capacity {
            self.used += 1;
            true
        } else {
            false
        }
    }
}

impl Default for EventBudget {
    fn default() -> Self {
        Self::new()
    }
}

/// One warning for the session when an instance first overflows.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EventOverflow {
    /// Script instance that overflowed.
    pub instance: String,
    /// Total events dropped by this instance since host construction.
    pub dropped_total: u64,
}

/// One script instance's per-tick FIFO of emitted events.
///
/// Create one queue per instance for the session, call [`Self::begin_tick`] at
/// every tick boundary, and push into a shared [`EventBudget`]. The queue keeps
/// the per-session overflow warning latch across ticks; counters reset per tick.
#[derive(Debug)]
pub struct EventQueue<T> {
    instance: String,
    capacity: usize,
    events: Vec<T>,
    emission: u64,
    dropped: u64,
    dropped_total: u64,
    warned: bool,
}

impl<T> EventQueue<T> {
    /// A queue for one instance with the default per-instance cap.
    #[must_use]
    pub fn new(instance: impl Into<String>) -> Self {
        Self::with_capacity(instance, MAX_EVENTS_PER_INSTANCE_PER_TICK)
    }

    /// A queue with an explicit cap, for tests and smaller host ticks.
    #[must_use]
    pub fn with_capacity(instance: impl Into<String>, capacity: usize) -> Self {
        Self {
            instance: instance.into(),
            capacity,
            events: Vec::new(),
            emission: 0,
            dropped: 0,
            dropped_total: 0,
            warned: false,
        }
    }

    /// Stable script identifier used for deterministic drain ordering.
    #[must_use]
    pub fn instance(&self) -> &str {
        &self.instance
    }

    /// Per-instance cap.
    #[must_use]
    pub fn capacity(&self) -> usize {
        self.capacity
    }

    /// Events currently queued this tick.
    #[must_use]
    pub fn len(&self) -> usize {
        self.events.len()
    }

    /// Whether the current tick queued no events.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.events.is_empty()
    }

    /// Events dropped in the current tick.
    #[must_use]
    pub fn dropped(&self) -> u64 {
        self.dropped
    }

    /// Events dropped since host construction.
    #[must_use]
    pub fn dropped_total(&self) -> u64 {
        self.dropped_total
    }

    /// Start a new tick: clear the queue and per-tick counters, keep the
    /// session warning latch.
    pub fn begin_tick(&mut self) {
        self.events.clear();
        self.emission = 0;
        self.dropped = 0;
    }

    /// Offer one event to the queue.
    ///
    /// Overflow drops the **newest** event: queued events keep their order and
    /// nothing fails. Every call consumes the next emission index, accepted or
    /// dropped, so accepted events keep stable indices.
    pub fn push(&mut self, budget: &mut EventBudget, event: T) -> PushOutcome {
        let index = self.emission;
        self.emission += 1;
        if self.events.len() >= self.capacity {
            self.note_drop();
            return PushOutcome::Dropped {
                reason: DropReason::InstanceCap,
            };
        }
        if !budget.try_accept() {
            self.note_drop();
            return PushOutcome::Dropped {
                reason: DropReason::GlobalCap,
            };
        }
        self.events.push(event);
        PushOutcome::Accepted { index }
    }

    /// Take the one-per-session overflow warning, if this instance overflowed.
    ///
    /// Returns `Some` at most once for the life of the queue.
    pub fn take_warning(&mut self) -> Option<EventOverflow> {
        if self.warned || self.dropped_total == 0 {
            return None;
        }
        self.warned = true;
        Some(EventOverflow {
            instance: self.instance.clone(),
            dropped_total: self.dropped_total,
        })
    }

    /// Remove and return the current tick's events in emission order.
    pub fn drain(&mut self) -> Vec<T> {
        std::mem::take(&mut self.events)
    }

    fn note_drop(&mut self) {
        self.dropped += 1;
        self.dropped_total += 1;
    }
}

/// Drain every instance queue in deterministic `(script id, emission index)`
/// order.
///
/// Queues are sorted by [`EventQueue::instance`] and each queue is drained
/// FIFO, so the result is reproducible regardless of host storage order.
pub fn drain_in_order<T>(queues: &mut [EventQueue<T>]) -> Vec<T> {
    let mut order: Vec<usize> = (0..queues.len()).collect();
    order.sort_by(|left, right| queues[*left].instance.cmp(&queues[*right].instance));
    let mut drained = Vec::new();
    for index in order {
        drained.extend(queues[index].drain());
    }
    drained
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_and_limits_are_pinned() {
        assert_eq!(ABI_VERSION, 0);
        assert_eq!(MAX_HOST_IMPORTS, 8);
        assert_eq!(MAX_CALL_BYTES, 4096);
        assert_eq!(READ_DEFINITION_SCHEMA_VERSION, 1);
        assert_eq!(MAX_EVENTS_PER_INSTANCE_PER_TICK, 256);
        assert_eq!(MAX_EVENTS_PER_TICK, 4096);
    }

    #[test]
    fn every_name_is_unique_and_resolvable() {
        let names = host_call_names();
        assert_eq!(names.len(), HOST_CALLS.len());
        for (index, name) in names.iter().enumerate() {
            assert!(!names[..index].contains(name), "duplicate host call {name}");
            let spec = host_call(name).expect("declared call resolves");
            assert_eq!(spec.name, *name);
            assert!(
                spec.name.starts_with("env."),
                "host calls are namespaced under env."
            );
        }
    }

    #[test]
    fn every_call_declares_shapes_and_a_byte_budget() {
        for spec in &HOST_CALLS {
            assert!(
                !spec.params.is_empty()
                    || spec.name == "env.get_tick"
                    || spec.name == "env.rng_next",
                "{} must declare parameters unless it is a nullary getter",
                spec.name
            );
            assert!(
                !spec.returns.is_empty() || spec.name == "env.log",
                "{} needs a result unless it is a fire-and-forget log",
                spec.name
            );
            assert!(
                spec.max_bytes <= MAX_CALL_BYTES,
                "{} exceeds the call budget",
                spec.name
            );
            for (param, ty) in spec.params {
                assert!(!param.is_empty());
                assert!(
                    matches!(*ty, "i32" | "i64"),
                    "{} uses a host type",
                    spec.name
                );
            }
            for ty in spec.returns {
                assert!(matches!(*ty, "i32" | "i64"));
            }
        }
    }

    #[test]
    fn rng_is_seeded_and_no_call_is_wall_clock_dependent() {
        let rng = host_call("env.rng_next").expect("rng");
        assert!(
            rng.deterministic,
            "rng_next is seeded per instance, so replay stays reproducible"
        );
        for spec in &HOST_CALLS {
            assert!(
                spec.deterministic,
                "{} must not read wall clock, files, or network state",
                spec.name
            );
        }
    }

    #[test]
    fn validate_accepts_a_known_list_and_rejects_bad_ones() {
        assert!(validate_imports(&["env.log", "env.get_tick"]).is_ok());
        assert_eq!(
            validate_imports(&["env.log", "env.log"]),
            Err(AbiError::Duplicate {
                name: "env.log".to_string()
            })
        );
        assert_eq!(
            validate_imports(&["env.network"]),
            Err(AbiError::Unknown {
                name: "env.network".to_string()
            })
        );
        let too_many: Vec<&str> = std::iter::repeat_n("env.log", MAX_HOST_IMPORTS + 1).collect();
        assert_eq!(
            validate_imports(&too_many),
            Err(AbiError::TooMany {
                count: MAX_HOST_IMPORTS + 1
            })
        );
    }

    #[test]
    fn stable_codes_are_distinct() {
        let codes = [
            AbiError::Unknown {
                name: "x".to_string(),
            }
            .code(),
            AbiError::TooMany { count: 9 }.code(),
            AbiError::Duplicate {
                name: "x".to_string(),
            }
            .code(),
        ];
        assert_eq!(codes.len(), 3);
        assert!(codes.iter().all(|code| code.starts_with("abi.")));
        assert_ne!(codes[0], codes[1]);
        assert_ne!(codes[1], codes[2]);
        assert_ne!(codes[0], codes[2]);
    }

    fn test_view(
        pin: DefinitionViewPin,
    ) -> DefinitionView<impl Fn(DocumentKind, &str) -> Option<Vec<u8>>> {
        DefinitionView::new(pin, |kind, id| {
            (kind == DocumentKind::Building && id == "test:hut")
                .then(|| br#"{"id":"test:hut"}"#.to_vec())
        })
    }

    #[test]
    fn definition_kinds_are_exactly_the_six_document_kinds() {
        let names = definition_kind_names();
        assert_eq!(
            names,
            [
                "materials",
                "props",
                "rooms",
                "recipes",
                "buildings",
                "tech"
            ]
        );
        assert_eq!(DEFINITION_KINDS.len(), DocumentKind::ALL.len());
        for (spec, document) in DEFINITION_KINDS.iter().zip(DocumentKind::ALL) {
            assert_eq!(spec.document, document);
            assert_eq!(spec.schema_version, READ_DEFINITION_SCHEMA_VERSION);
            assert_eq!(
                spec.schema_version,
                crate::content_docs::CONTENT_DOC_FORMAT_VERSION,
                "{} must track the document schema version",
                spec.kind
            );
            assert!(definition_kind(spec.kind).is_some());
        }
        assert!(definition_kind("jobs").is_none());
        assert!(definition_kind("policies").is_none());
        assert!(definition_kind("locales").is_none());
    }

    #[test]
    fn read_definition_returns_schema_version_and_stable_bytes() {
        let view = test_view(DefinitionViewPin::live("copper:age", 1, "blake3:aa"));
        let first = view
            .read_definition("buildings", "test:hut")
            .expect("known definition");
        assert_eq!(first.schema_version, READ_DEFINITION_SCHEMA_VERSION);
        assert_eq!(first.bytes, br#"{"id":"test:hut"}"#.to_vec());
        let second = view
            .read_definition("buildings", "test:hut")
            .expect("known definition");
        assert_eq!(first, second, "same pinned pack and id are byte-identical");
        assert_eq!(view.pin().pack_id(), Some("copper:age"));
        assert_eq!(view.pin().pack_version(), 1);
        assert_eq!(view.pin().documents_checksum(), "blake3:aa");
    }

    #[test]
    fn read_definition_rejects_unknown_kind_and_ids_without_partial_reads() {
        let view = test_view(DefinitionViewPin::base_only("blake3:bb"));
        assert_eq!(
            view.read_definition("blueprints", "test:hut"),
            Err(ReadDefinitionError::UnknownKind {
                kind: "blueprints".to_string()
            })
        );
        assert_eq!(
            view.read_definition("buildings", "hut"),
            Err(ReadDefinitionError::InvalidId {
                kind: "buildings",
                id: "hut".to_string()
            })
        );
        assert_eq!(
            view.read_definition("buildings", "test:absent"),
            Err(ReadDefinitionError::UnknownId {
                kind: "buildings",
                id: "test:absent".to_string()
            })
        );
        let codes = [
            ReadDefinitionError::UnknownKind {
                kind: "x".to_string(),
            }
            .code(),
            ReadDefinitionError::InvalidId {
                kind: "buildings",
                id: "x".to_string(),
            }
            .code(),
            ReadDefinitionError::UnknownId {
                kind: "buildings",
                id: "x".to_string(),
            }
            .code(),
        ];
        assert_eq!(
            codes,
            ["abi.unknown_kind", "abi.invalid_id", "abi.unknown_id"]
        );
    }

    #[test]
    fn definition_view_pin_is_fixed_at_construction() {
        let view = test_view(DefinitionViewPin::live("copper:age", 1, "blake3:aa"));
        let pinned = view.pin().clone();
        let later = DefinitionViewPin::live("copper:age", 2, "blake3:bb");
        assert_ne!(pinned, later);
        assert_eq!(
            view.pin(),
            &pinned,
            "a pack change is invisible until the host is rebuilt"
        );
    }

    #[test]
    fn event_queue_accepts_up_to_the_instance_cap_then_drops_newest() {
        let mut queue = EventQueue::with_capacity("script:a", 2);
        let mut budget = EventBudget::new();
        assert_eq!(
            queue.push(&mut budget, "one"),
            PushOutcome::Accepted { index: 0 }
        );
        assert_eq!(
            queue.push(&mut budget, "two"),
            PushOutcome::Accepted { index: 1 }
        );
        assert_eq!(
            queue.push(&mut budget, "three"),
            PushOutcome::Dropped {
                reason: DropReason::InstanceCap
            }
        );
        assert_eq!(queue.len(), 2, "the newest event is the one dropped");
        assert_eq!(queue.dropped(), 1);
        assert_eq!(queue.dropped_total(), 1);
        assert_eq!(queue.drain(), ["one", "two"]);
        assert_eq!(budget.used(), 2, "a dropped event consumes no global slot");
    }

    #[test]
    fn event_queue_honours_the_global_tick_cap() {
        let mut budget = EventBudget::with_capacity(1);
        let mut first = EventQueue::new("script:a");
        let mut second = EventQueue::new("script:b");
        assert_eq!(
            first.push(&mut budget, "a"),
            PushOutcome::Accepted { index: 0 }
        );
        assert_eq!(
            second.push(&mut budget, "b"),
            PushOutcome::Dropped {
                reason: DropReason::GlobalCap
            }
        );
        assert_eq!(second.dropped(), 1);
        assert_eq!(budget.remaining(), 0);
    }

    #[test]
    fn event_queue_warns_once_per_instance_per_session() {
        let mut queue = EventQueue::with_capacity("script:a", 1);
        let mut budget = EventBudget::new();
        queue.push(&mut budget, "one");
        assert!(queue.take_warning().is_none(), "no overflow yet");
        queue.push(&mut budget, "two");
        let warning = queue.take_warning().expect("first overflow warns");
        assert_eq!(warning.instance, "script:a");
        assert_eq!(warning.dropped_total, 1);
        queue.push(&mut budget, "three");
        assert!(
            queue.take_warning().is_none(),
            "one warn log per instance per session"
        );
        assert_eq!(queue.dropped_total(), 2);
        queue.begin_tick();
        assert_eq!(queue.dropped(), 0, "per-tick counters reset");
        assert!(queue.take_warning().is_none(), "the latch survives a tick");
    }

    #[test]
    fn event_queue_drains_in_script_then_emission_order() {
        let mut later = EventQueue::new("script:z");
        let mut earlier = EventQueue::new("script:a");
        let mut budget = EventBudget::new();
        later.push(&mut budget, "z1");
        later.push(&mut budget, "z2");
        earlier.push(&mut budget, "a1");
        earlier.push(&mut budget, "a2");
        let mut queues = [later, earlier];
        assert_eq!(
            drain_in_order(&mut queues),
            ["a1", "a2", "z1", "z2"],
            "ordering is (script id, emission index)"
        );
        assert!(queues.iter().all(EventQueue::is_empty));
    }

    #[test]
    fn begin_tick_resets_emission_and_order() {
        let mut queue = EventQueue::with_capacity("script:a", 2);
        let mut budget = EventBudget::new();
        queue.push(&mut budget, "one");
        queue.begin_tick();
        assert_eq!(
            queue.push(&mut budget, "two"),
            PushOutcome::Accepted { index: 0 },
            "emission indices restart each tick"
        );
        assert_eq!(queue.len(), 1);
    }
}
