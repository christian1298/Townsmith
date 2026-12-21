//! Read-only activation preview for a `.tsbp` package.
//!
//! [`preview_activation`] answers "what would happen if this package were
//! activated?" without loading the package, resolving content, touching a
//! registry, or mutating any state. It reuses [`inspect`] for the declared
//! dependencies and adds the checks that only make sense once a package could
//! contribute content: duplicate ids, cross-package id claims, a saved content
//! identity that disagrees with the world, and unreadable package bytes.
//!
//! The function is pure data in and pure data out. The caller reads the
//! package, builds the local library index, and supplies the active registry;
//! the preview itself never performs I/O and never changes its inputs.
//!
//! # Blocker codes
//!
//! | Code | Meaning |
//! |---|---|
//! | `deps.missing` | A declared mod or resource pack is absent from the active registry and the library index. |
//! | `deps.cycle` | The declared dependency graph contains a cycle and cannot be activated in order. |
//! | `id.duplicate` | The active registry defines the same `(kind, id)` with different content. |
//! | `kind.conflict` | Another package in the library claims the same definition id. |
//! | `content.mismatch` | The world records a different content hash for this package id. |
//! | `package.corrupt` | The package bytes could not be read, so activation is impossible. |
//!
//! Blockers are sorted by code (in the table order), then id, then detail, and
//! deduplicated, so the output is deterministic regardless of input order.
//! [`ActivationPreview::would_load`] is `true` only when there are no blockers
//! and every declared dependency is present.
//!
//! [`activate_with_dependencies`] is the pure load-path counterpart: it resolves
//! the declared ids into library packages, returns them in dependency-first
//! order, and forwards the same blockers. [`verify_activated`] checks a saved
//! activation set against the current library and fails closed with
//! [`ActivationError::code`] `activate.missing` when a recorded definition is
//! no longer available.

use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet, VecDeque};

use crate::dependencies::{declared, inspect, matches_id, DependencyKind, InspectionReport};
use crate::metadata::Dependencies;

/// Stable definition kind for a blueprint package's own definition.
pub const KIND_BLUEPRINT: &str = "blueprint";

/// Stable blocker code.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum BlockerCode {
    /// A declared dependency is not available.
    DependencyMissing,
    /// The declared dependency graph contains a cycle.
    DependencyCycle,
    /// The active registry already defines this definition with other content.
    IdDuplicate,
    /// Another package in the library claims the same definition id.
    KindConflict,
    /// The package's saved content identity differs from the world's.
    ContentMismatch,
    /// The package bytes could not be read.
    PackageCorrupt,
}

impl BlockerCode {
    /// Stable machine-readable code used by logs, tests, and the bridge.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::DependencyMissing => "deps.missing",
            Self::DependencyCycle => "deps.cycle",
            Self::IdDuplicate => "id.duplicate",
            Self::KindConflict => "kind.conflict",
            Self::ContentMismatch => "content.mismatch",
            Self::PackageCorrupt => "package.corrupt",
        }
    }

    /// Stable sort rank; also the display order.
    const fn rank(self) -> u8 {
        self as u8
    }
}

/// One reason a package cannot activate, in stable display order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Blocker {
    /// Stable code.
    pub code: BlockerCode,
    /// Affected definition or package id.
    pub id: String,
    /// Short machine-facing detail; the UI localizes from `code` and `id`.
    pub detail: String,
}

/// A definition a package would contribute once activated.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ActivationDefinition {
    /// Stable kind label, for example `blueprint`.
    pub kind: String,
    /// Definition id.
    pub id: String,
    /// Canonical content hash of the definition.
    pub content_hash: String,
}

impl ActivationDefinition {
    /// Build one definition.
    #[must_use]
    pub fn new(
        kind: impl Into<String>,
        id: impl Into<String>,
        content_hash: impl Into<String>,
    ) -> Self {
        Self {
            kind: kind.into(),
            id: id.into(),
            content_hash: content_hash.into(),
        }
    }

    /// The blueprint definition a `.tsbp` package contributes.
    #[must_use]
    pub fn blueprint(id: impl Into<String>, content_hash: impl Into<String>) -> Self {
        Self::new(KIND_BLUEPRINT, id, content_hash)
    }
}

/// One package as the preview sees it.
///
/// A readable package has `content_hash: Some(..)` and the definitions it
/// carries. An unreadable package has `content_hash: None`; [`preview_activation`]
/// then reports [`BlockerCode::PackageCorrupt`] and does not attempt the other
/// checks, because the declaration cannot be trusted.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ActivationPackage {
    /// Package id, for example `local:cottage`.
    pub id: String,
    /// Canonical package content hash, or `None` when the bytes are unreadable.
    pub content_hash: Option<String>,
    /// Definitions the package would contribute.
    pub definitions: Vec<ActivationDefinition>,
    /// Dependencies the package declares.
    pub dependencies: Dependencies,
    /// Optional unreadable-reason detail for diagnostics.
    pub corrupt_reason: Option<String>,
}

impl ActivationPackage {
    /// A readable package.
    #[must_use]
    pub fn readable(
        id: impl Into<String>,
        content_hash: impl Into<String>,
        dependencies: Dependencies,
        definitions: Vec<ActivationDefinition>,
    ) -> Self {
        Self {
            id: id.into(),
            content_hash: Some(content_hash.into()),
            definitions,
            dependencies,
            corrupt_reason: None,
        }
    }

    /// An unreadable package.
    #[must_use]
    pub fn corrupt(id: impl Into<String>, reason: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            content_hash: None,
            definitions: Vec::new(),
            dependencies: Dependencies::default(),
            corrupt_reason: Some(reason.into()),
        }
    }
}

/// A package already present in the local library, for cross-package checks.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LibraryPackage {
    /// Package id.
    pub id: String,
    /// Canonical package content hash, or `None` when the stored bytes are unreadable.
    pub content_hash: Option<String>,
    /// Definitions this package contributes.
    pub definitions: Vec<ActivationDefinition>,
    /// Dependencies this stored package declares.
    pub dependencies: Dependencies,
}

impl LibraryPackage {
    /// Build one library claim without declared dependencies.
    #[must_use]
    pub fn new(
        id: impl Into<String>,
        content_hash: impl Into<String>,
        definitions: Vec<ActivationDefinition>,
    ) -> Self {
        Self {
            id: id.into(),
            content_hash: Some(content_hash.into()),
            definitions,
            dependencies: Dependencies::default(),
        }
    }

    /// Build one library claim with its declared dependencies.
    #[must_use]
    pub fn with_dependencies(
        id: impl Into<String>,
        content_hash: impl Into<String>,
        dependencies: Dependencies,
        definitions: Vec<ActivationDefinition>,
    ) -> Self {
        Self {
            id: id.into(),
            content_hash: Some(content_hash.into()),
            definitions,
            dependencies,
        }
    }
}

/// The local library the package would activate into.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LibraryIndex {
    /// Every readable package in the library. Unreadable packages may be
    /// omitted; they cannot claim a definition.
    pub packages: Vec<LibraryPackage>,
    /// Definitions and identities already active in the world.
    ///
    /// [`preview_activation`] takes this context explicitly; the pure
    /// [`activate_with_dependencies`] resolver reads it from here so it can
    /// apply the same duplicate, conflict, and content-identity checks.
    pub active: ActiveRegistry,
}

/// A content identity recorded by the world save for one package id.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SavedPackage {
    /// Package id.
    pub id: String,
    /// Content hash the world recorded.
    pub content_hash: String,
}

/// Definitions and identities already active in the world.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ActiveRegistry {
    /// Active mod ids. Trimmed and matched like [`inspect`].
    pub mods: Vec<String>,
    /// Active resource-pack ids. Trimmed and matched like [`inspect`].
    pub resource_packs: Vec<String>,
    /// Definitions already active.
    pub definitions: Vec<ActivationDefinition>,
    /// Package identities recorded by the world save.
    pub saved_packages: Vec<SavedPackage>,
}

/// Read-only result of [`preview_activation`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ActivationPreview {
    /// Declared dependency statuses, in [`inspect`] order.
    pub dependencies: InspectionReport,
    /// Every reason activation would be refused, in stable order.
    pub blockers: Vec<Blocker>,
    /// Definitions the package would contribute, sorted by `(kind, id)`.
    pub adds: Vec<(String, String)>,
    /// `true` only when there are no blockers and every dependency is present.
    pub would_load: bool,
}

/// One package that activation would register.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ActivatedEntry {
    /// Package id.
    pub id: String,
    /// Canonical package content hash.
    pub content_hash: String,
    /// Definitions the package contributes.
    pub definitions: Vec<ActivationDefinition>,
}

/// Result of [`activate_with_dependencies`].
///
/// A successful result carries the packages to register in dependency-first
/// order, with the requested package last. A refused result carries the same
/// deterministic blockers as [`preview_activation`] and an empty `entries`, so
/// a caller can never partially register a failed activation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ActivatedPackage {
    /// Id of the package that was requested.
    pub requested: String,
    /// Packages to register, dependencies first; empty when refused.
    pub entries: Vec<ActivatedEntry>,
    /// Every reason activation would be refused, in stable order.
    pub blockers: Vec<Blocker>,
}

impl ActivatedPackage {
    /// `true` when the package and every resolved dependency can activate.
    #[must_use]
    pub fn is_activated(&self) -> bool {
        self.blockers.is_empty()
    }

    /// Activation order as package ids, dependencies first.
    #[must_use]
    pub fn order(&self) -> Vec<&str> {
        self.entries.iter().map(|entry| entry.id.as_str()).collect()
    }

    /// The first stable blocker code, if activation was refused.
    #[must_use]
    pub fn blocker_code(&self) -> Option<&'static str> {
        self.blockers.first().map(|blocker| blocker.code.as_str())
    }
}

/// A saved activation set no longer matches the current library.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ActivationError {
    /// A recorded package or definition is absent from the library.
    Missing {
        /// Package id named by the missing record.
        id: String,
    },
}

impl ActivationError {
    /// Stable machine-readable code used by logs, tests, and the bridge.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Missing { .. } => "activate.missing",
        }
    }
}

impl std::fmt::Display for ActivationError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Missing { id } => write!(
                formatter,
                "saved activation package `{id}` is missing from the blueprint library"
            ),
        }
    }
}

impl std::error::Error for ActivationError {}

/// Preview what activating `package` would do.
///
/// This is pure: it reads only its arguments, performs no I/O, and mutates
/// nothing. The caller supplies the package description (read elsewhere), the
/// local [`LibraryIndex`], and the [`ActiveRegistry`].
///
/// Dependency presence is decided by [`inspect`] against the union of the
/// active mods/packs and the library package ids, so a package already in the
/// library satisfies a declaration even when it is not active yet. The
/// `package` itself is excluded from the cross-package conflict scan by
/// content hash.
#[must_use]
pub fn preview_activation(
    package: &ActivationPackage,
    library: &LibraryIndex,
    active: &ActiveRegistry,
) -> ActivationPreview {
    let adds = package_adds(package);

    let Some(package_hash) = package.content_hash.as_deref() else {
        let detail = package
            .corrupt_reason
            .clone()
            .unwrap_or_else(|| "package bytes are unreadable".to_string());
        return ActivationPreview {
            dependencies: InspectionReport::default(),
            blockers: vec![Blocker {
                code: BlockerCode::PackageCorrupt,
                id: package.id.clone(),
                detail,
            }],
            adds,
            would_load: false,
        };
    };

    // Available ids include the library so a declaration already satisfied by
    // a stored package is not reported missing before activation.
    let mut available: Vec<String> = active
        .mods
        .iter()
        .chain(active.resource_packs.iter())
        .chain(library.packages.iter().map(|entry| &entry.id))
        .cloned()
        .collect();
    available.sort();
    available.dedup();
    let dependencies = inspect(&package.dependencies, &available, &available);

    let mut blockers = Vec::new();

    for status in &dependencies.dependencies {
        if status.present {
            continue;
        }
        blockers.push(Blocker {
            code: BlockerCode::DependencyMissing,
            id: status.id.clone(),
            detail: format!("missing {}", status.kind.as_str()),
        });
    }

    for definition in &package.definitions {
        if active.definitions.iter().any(|active_definition| {
            active_definition.kind == definition.kind
                && active_definition.id == definition.id
                && active_definition.content_hash != definition.content_hash
        }) {
            blockers.push(Blocker {
                code: BlockerCode::IdDuplicate,
                id: definition.id.clone(),
                detail: format!(
                    "active {} definition has different content",
                    definition.kind
                ),
            });
        }
    }

    for other in &library.packages {
        if other.content_hash.as_deref() == Some(package_hash) {
            continue;
        }
        for definition in &package.definitions {
            if other
                .definitions
                .iter()
                .any(|candidate| candidate.id == definition.id)
            {
                blockers.push(Blocker {
                    code: BlockerCode::KindConflict,
                    id: definition.id.clone(),
                    detail: format!("also claimed by package {}", other.id),
                });
            }
        }
    }

    for saved in &active.saved_packages {
        if saved.id == package.id && saved.content_hash != package_hash {
            blockers.push(Blocker {
                code: BlockerCode::ContentMismatch,
                id: package.id.clone(),
                detail: format!("world records content {}", saved.content_hash),
            });
        }
    }

    blockers.sort_by(|left, right| {
        left.code
            .rank()
            .cmp(&right.code.rank())
            .then_with(|| left.id.cmp(&right.id))
            .then_with(|| left.detail.cmp(&right.detail))
    });
    blockers.dedup();

    let would_load = blockers.is_empty() && dependencies.resolved;

    ActivationPreview {
        dependencies,
        blockers,
        adds,
        would_load,
    }
}

/// Sort and deduplicate blockers in the documented display order.
fn sort_blockers(blockers: &mut Vec<Blocker>) {
    blockers.sort_by(|left, right| {
        left.code
            .rank()
            .cmp(&right.code.rank())
            .then_with(|| left.id.cmp(&right.id))
            .then_with(|| left.detail.cmp(&right.detail))
    });
    blockers.dedup();
}

/// A package node in the dependency resolution graph.
struct ActivationNode {
    content_hash: String,
    definitions: Vec<ActivationDefinition>,
    dependencies: Dependencies,
    /// Resolved package ids this node depends on, deduplicated and sorted.
    edges: Vec<String>,
}

/// Resolve declared dependencies into library packages and return the
/// activation order.
///
/// The function is pure: it reads only `package` and `library`, performs no
/// I/O, and mutates nothing. `library.active` supplies the world context used
/// by [`preview_activation`] for duplicate, conflict, and content-identity
/// blockers.
///
/// Resolution walks the declarations of the requested package and of every
/// library package it pulls in. A declaration already satisfied by
/// `library.active` is not registered again. A declaration is matched against
/// library package ids exactly like [`inspect`]: exact id first, then
/// namespace equality (`mymod` vs `mymod:pack`); ties are broken by package id
/// and content hash. The result is a stable topological order with the
/// requested package last and a lexicographic tie-break by id.
///
/// A missing declaration, a dependency cycle (`deps.cycle`), or any blocker
/// from [`preview_activation`] refuses the whole activation: `entries` stays
/// empty and `blockers` is sorted and deduplicated exactly like the preview.
#[must_use]
pub fn activate_with_dependencies(
    package: &ActivationPackage,
    library: &LibraryIndex,
) -> ActivatedPackage {
    let mut blockers = preview_activation(package, library, &library.active).blockers;
    let Some(root_hash) = package.content_hash.as_deref() else {
        return ActivatedPackage {
            requested: package.id.clone(),
            entries: Vec::new(),
            blockers,
        };
    };

    let mut nodes: BTreeMap<String, ActivationNode> = BTreeMap::new();
    nodes.insert(
        package.id.clone(),
        ActivationNode {
            content_hash: root_hash.to_string(),
            definitions: normalized_definitions(&package.definitions),
            dependencies: package.dependencies.clone(),
            edges: Vec::new(),
        },
    );

    // Discover the transitive dependency closure. The requested package is
    // already present, so a declaration that resolves back to it becomes a
    // self-edge and is reported as a cycle below.
    let mut queue: Vec<String> = vec![package.id.clone()];
    while let Some(id) = queue.pop() {
        let Some(node) = nodes.get(&id) else {
            continue;
        };
        for (required, kind) in declared_pairs(&node.dependencies) {
            if active_contains(&library.active, &required, kind) {
                continue;
            }
            let Some(found) = find_library_package(library, &required) else {
                continue;
            };
            if nodes.contains_key(&found.id) {
                continue;
            }
            let Some(hash) = found.content_hash.clone() else {
                continue;
            };
            let found_id = found.id.clone();
            nodes.insert(
                found_id.clone(),
                ActivationNode {
                    content_hash: hash,
                    definitions: normalized_definitions(&found.definitions),
                    dependencies: found.dependencies.clone(),
                    edges: Vec::new(),
                },
            );
            queue.push(found_id);
        }
    }

    // Resolve one edge list per node now that the closure is known.
    let ids: Vec<String> = nodes.keys().cloned().collect();
    for id in &ids {
        let Some(node) = nodes.get(id) else {
            continue;
        };
        let dependencies = node.dependencies.clone();
        let mut edges = Vec::new();
        for (required, kind) in declared_pairs(&dependencies) {
            if active_contains(&library.active, &required, kind) {
                continue;
            }
            if let Some(found) = find_library_package(library, &required) {
                edges.push(found.id.clone());
            }
        }
        edges.sort();
        edges.dedup();
        if let Some(node) = nodes.get_mut(id) {
            node.edges = edges;
        }
    }

    // Preview every package in the closure, not only the requested one, so a
    // dependency's own duplicate or conflict is refused before registration.
    for (id, node) in &nodes {
        if id == &package.id {
            continue;
        }
        let dependency_package = ActivationPackage::readable(
            id.clone(),
            node.content_hash.clone(),
            node.dependencies.clone(),
            node.definitions.clone(),
        );
        blockers.extend(preview_activation(&dependency_package, library, &library.active).blockers);
    }

    if let Some(cycle) = find_cycle(&nodes) {
        let min_id = cycle.iter().min().cloned().unwrap_or_default();
        blockers.push(Blocker {
            code: BlockerCode::DependencyCycle,
            id: min_id,
            detail: cycle.join(" -> "),
        });
    }

    sort_blockers(&mut blockers);
    if !blockers.is_empty() {
        return ActivatedPackage {
            requested: package.id.clone(),
            entries: Vec::new(),
            blockers,
        };
    }

    let order = topological_order(&nodes);
    if order.len() != nodes.len() {
        // Kahn's algorithm only leaves nodes behind on a cycle; the cycle
        // check above already recorded the blocker, so this is defensive.
        blockers.push(Blocker {
            code: BlockerCode::DependencyCycle,
            id: package.id.clone(),
            detail: "dependency order is cyclic".to_string(),
        });
        sort_blockers(&mut blockers);
        return ActivatedPackage {
            requested: package.id.clone(),
            entries: Vec::new(),
            blockers,
        };
    }

    let entries = order
        .into_iter()
        .filter_map(|id| {
            nodes.get(&id).map(|node| ActivatedEntry {
                id,
                content_hash: node.content_hash.clone(),
                definitions: node.definitions.clone(),
            })
        })
        .collect();

    ActivatedPackage {
        requested: package.id.clone(),
        entries,
        blockers,
    }
}

/// Check a saved activation set against the current library.
///
/// Every recorded package must still exist with the same content hash and the
/// same definitions. The first missing record fails closed with
/// [`ActivationError::Missing`] and [`ActivationError::code`] `activate.missing`;
/// definitions are never silently dropped.
///
/// # Errors
///
/// Returns [`ActivationError::Missing`] naming the package id when the package
/// or one of its recorded definitions is absent from `library`.
pub fn verify_activated(
    entries: &[ActivatedEntry],
    library: &LibraryIndex,
) -> Result<(), ActivationError> {
    for entry in entries {
        let package = library.packages.iter().find(|candidate| {
            candidate.id == entry.id
                && candidate.content_hash.as_deref() == Some(entry.content_hash.as_str())
        });
        let Some(package) = package else {
            return Err(ActivationError::Missing {
                id: entry.id.clone(),
            });
        };
        for definition in &entry.definitions {
            if !package.definitions.iter().any(|candidate| {
                candidate.kind == definition.kind
                    && candidate.id == definition.id
                    && candidate.content_hash == definition.content_hash
            }) {
                return Err(ActivationError::Missing {
                    id: entry.id.clone(),
                });
            }
        }
    }
    Ok(())
}

/// Stable code for a dependency-resolution failure.
///
/// Codes are part of the browser and bridge contract: a UI localizes from the
/// code and never parses `detail`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum ResolutionCode {
    /// A declared id has no active id and no readable library package.
    Missing,
    /// The resolved dependency graph contains a cycle.
    Cycle,
    /// More than one readable library package claims the exact declared id.
    Duplicate,
    /// More than one readable library package matches the declared namespace.
    Ambiguous,
    /// The declared game version constraint is incompatible or unparseable.
    Version,
    /// The requested package bytes are unreadable.
    Corrupt,
}

impl ResolutionCode {
    /// Stable machine-readable code used by logs, tests, and the bridge.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Missing => "deps.missing",
            Self::Cycle => "deps.cycle",
            Self::Duplicate => "deps.duplicate",
            Self::Ambiguous => "deps.ambiguous",
            Self::Version => "deps.version",
            Self::Corrupt => "package.corrupt",
        }
    }

    /// Stable sort rank; also the documented display order.
    const fn rank(self) -> u8 {
        self as u8
    }
}

/// State of one declared dependency in a [`DependencyResolution`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum ResolutionState {
    /// An active id already satisfies the declaration; nothing to activate.
    Satisfied,
    /// A library package provides the declaration; it would be activated.
    Available,
    /// Nothing satisfies the declaration.
    Missing,
    /// Two library packages claim the same exact id.
    Duplicate,
    /// Several library packages match the declared namespace.
    Ambiguous,
}

impl ResolutionState {
    /// Stable machine-readable state used by the browser.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Satisfied => "satisfied",
            Self::Available => "available",
            Self::Missing => "missing",
            Self::Duplicate => "duplicate",
            Self::Ambiguous => "ambiguous",
        }
    }
}

/// One declared dependency of the requested package, resolved.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedDependency {
    /// Declared content id, trimmed.
    pub id: String,
    /// Kind the package declares for this id.
    pub kind: DependencyKind,
    /// Resolution state.
    pub state: ResolutionState,
    /// Library package id that provides the declaration, when
    /// [`ResolutionState::Available`].
    pub provider: Option<String>,
}

/// One library package that activation would register.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedPackage {
    /// Package id.
    pub id: String,
    /// Canonical package content hash.
    pub content_hash: String,
    /// Declaration kinds that pulled this package in, sorted. A package can
    /// be required as both a mod and a resource pack.
    pub kinds: Vec<DependencyKind>,
}

/// One reason a dependency closure cannot be activated.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolutionBlocker {
    /// Stable code.
    pub code: ResolutionCode,
    /// Affected declared id or package id.
    pub id: String,
    /// Short machine-facing detail; the UI localizes from `code` and `id`.
    pub detail: String,
}

/// Read-only result of [`resolve_dependencies`].
///
/// `order` is dependency-first and excludes the requested package and every
/// declaration already satisfied by the active registry. A refused resolution
/// has empty `order`, so a caller can never partially activate.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DependencyResolution {
    /// Id of the package that was resolved.
    pub requested: String,
    /// Direct declarations of the requested package, in declared order.
    pub dependencies: Vec<ResolvedDependency>,
    /// Packages to activate, dependencies first; empty when refused.
    pub order: Vec<ResolvedPackage>,
    /// Declared ids already satisfied by the active registry, sorted.
    pub satisfied: Vec<String>,
    /// Every reason the closure cannot activate, in stable code/id order.
    pub blockers: Vec<ResolutionBlocker>,
}

impl DependencyResolution {
    /// `true` when the whole closure resolved with no blockers.
    #[must_use]
    pub fn is_resolved(&self) -> bool {
        self.blockers.is_empty()
    }

    /// Activation order as package ids, dependencies first.
    #[must_use]
    pub fn order_ids(&self) -> Vec<&str> {
        self.order
            .iter()
            .map(|package| package.id.as_str())
            .collect()
    }

    /// The first stable blocker code, if the resolution was refused.
    #[must_use]
    pub fn blocker_code(&self) -> Option<&'static str> {
        self.blockers.first().map(|blocker| blocker.code.as_str())
    }

    /// Number of direct declarations already satisfied.
    #[must_use]
    pub fn satisfied_count(&self) -> usize {
        self.dependencies
            .iter()
            .filter(|dependency| dependency.state == ResolutionState::Satisfied)
            .count()
    }
}

/// One package node in the resolution graph.
struct ResolveNode {
    content_hash: String,
    /// Declaration kinds that required this node.
    kinds: BTreeSet<DependencyKind>,
    dependencies: Dependencies,
    /// Resolved package ids this node depends on.
    edges: BTreeSet<String>,
}

/// Resolve a package's declared dependencies against a library.
///
/// This is the read-only pass behind the blueprint browser's dependency
/// activation. It walks the declarations of `package` and of every library
/// package the closure pulls in, and returns the packages to activate in a
/// deterministic dependency-first order. The order is Kahn's algorithm with an
/// ascending package-id tie-break, so it does not depend on library order.
///
/// Resolution rules, all deterministic:
///
/// - A declaration already satisfied by `library.active` is reported as
///   [`ResolutionState::Satisfied`] and is not registered again. Resolving the
///   same package twice with the first result marked active is therefore
///   idempotent: the second result has an empty `order`.
/// - Otherwise the library is searched for readable packages whose id matches
///   the declaration exactly or shares its namespace (`mymod` vs
///   `mymod:pack`). An exact id match wins over namespace matches.
/// - No candidate is [`ResolutionCode::Missing`]. Several candidates with the
///   same id (different content) are [`ResolutionCode::Duplicate`]. Several
///   candidates with different ids are [`ResolutionCode::Ambiguous`]. Both
///   fail closed instead of picking one silently.
/// - A cycle in the resolved graph is [`ResolutionCode::Cycle`].
/// - `.tsbp` packages carry no per-package version, so the only version a
///   package declares is `dependencies.game`. When `game_version` is supplied,
///   every package's expression is checked (space-separated comparators with
///   `>=`, `>`, `<=`, `<`, `=`, or a bare exact version). An incompatible or
///   unparseable expression is [`ResolutionCode::Version`]; `None` skips the
///   check because the caller has no authoritative version.
///
/// Blockers are sorted by code (the [`ResolutionCode`] order), then id, then
/// detail, and deduplicated. The function is pure: no I/O and no mutation of
/// its inputs.
#[must_use]
pub fn resolve_dependencies(
    package: &ActivationPackage,
    library: &LibraryIndex,
    game_version: Option<&str>,
) -> DependencyResolution {
    let mut blockers: Vec<ResolutionBlocker> = Vec::new();
    let mut dependencies: Vec<ResolvedDependency> = Vec::new();
    let mut satisfied: BTreeSet<String> = BTreeSet::new();

    let Some(root_hash) = package.content_hash.as_deref() else {
        blockers.push(ResolutionBlocker {
            code: ResolutionCode::Corrupt,
            id: package.id.clone(),
            detail: package
                .corrupt_reason
                .clone()
                .unwrap_or_else(|| "package bytes are unreadable".to_string()),
        });
        return DependencyResolution {
            requested: package.id.clone(),
            dependencies,
            order: Vec::new(),
            satisfied: Vec::new(),
            blockers,
        };
    };

    let mut nodes: BTreeMap<String, ResolveNode> = BTreeMap::new();
    nodes.insert(
        package.id.clone(),
        ResolveNode {
            content_hash: root_hash.to_string(),
            kinds: BTreeSet::new(),
            dependencies: package.dependencies.clone(),
            edges: BTreeSet::new(),
        },
    );
    let mut queue: VecDeque<String> = VecDeque::from([package.id.clone()]);

    while let Some(id) = queue.pop_front() {
        let Some(node_dependencies) = nodes.get(&id).map(|node| node.dependencies.clone()) else {
            continue;
        };
        for (required, kind) in declared_pairs(&node_dependencies) {
            if active_satisfies(&library.active, &required, kind) {
                satisfied.insert(required.clone());
                if id == package.id {
                    dependencies.push(ResolvedDependency {
                        id: required,
                        kind,
                        state: ResolutionState::Satisfied,
                        provider: None,
                    });
                }
                continue;
            }

            let mut candidates = matching_library_packages(library, &required);
            if candidates.iter().any(|candidate| candidate.id == required) {
                candidates.retain(|candidate| candidate.id == required);
            }

            match candidates.len() {
                0 => {
                    blockers.push(ResolutionBlocker {
                        code: ResolutionCode::Missing,
                        id: required.clone(),
                        detail: format!("missing {}", kind.as_str()),
                    });
                    if id == package.id {
                        dependencies.push(ResolvedDependency {
                            id: required,
                            kind,
                            state: ResolutionState::Missing,
                            provider: None,
                        });
                    }
                }
                1 => {
                    let found = candidates[0];
                    let provider_id = found.id.clone();
                    let provider_hash = found.content_hash.clone().unwrap_or_default();
                    let provider_dependencies = found.dependencies.clone();
                    if let Some(node) = nodes.get_mut(&id) {
                        node.edges.insert(provider_id.clone());
                    }
                    if let Some(node) = nodes.get_mut(&provider_id) {
                        node.kinds.insert(kind);
                    } else {
                        nodes.insert(
                            provider_id.clone(),
                            ResolveNode {
                                content_hash: provider_hash,
                                kinds: BTreeSet::from([kind]),
                                dependencies: provider_dependencies,
                                edges: BTreeSet::new(),
                            },
                        );
                        queue.push_back(provider_id.clone());
                    }
                    if id == package.id {
                        dependencies.push(ResolvedDependency {
                            id: required,
                            kind,
                            state: ResolutionState::Available,
                            provider: Some(provider_id),
                        });
                    }
                }
                _ => {
                    let mut provider_ids: Vec<String> = candidates
                        .iter()
                        .map(|candidate| candidate.id.clone())
                        .collect();
                    provider_ids.sort();
                    provider_ids.dedup();
                    let duplicate = provider_ids.len() == 1;
                    let state = if duplicate {
                        ResolutionState::Duplicate
                    } else {
                        ResolutionState::Ambiguous
                    };
                    blockers.push(ResolutionBlocker {
                        code: if duplicate {
                            ResolutionCode::Duplicate
                        } else {
                            ResolutionCode::Ambiguous
                        },
                        id: required.clone(),
                        detail: format!("matches {}", provider_ids.join(", ")),
                    });
                    if id == package.id {
                        dependencies.push(ResolvedDependency {
                            id: required,
                            kind,
                            state,
                            provider: None,
                        });
                    }
                }
            }
        }
    }

    let graph: BTreeMap<String, ActivationNode> = nodes
        .iter()
        .map(|(id, node)| {
            (
                id.clone(),
                ActivationNode {
                    content_hash: node.content_hash.clone(),
                    definitions: Vec::new(),
                    dependencies: node.dependencies.clone(),
                    edges: node.edges.iter().cloned().collect(),
                },
            )
        })
        .collect();

    if let Some(cycle) = find_cycle(&graph) {
        let min_id = cycle.iter().min().cloned().unwrap_or_default();
        blockers.push(ResolutionBlocker {
            code: ResolutionCode::Cycle,
            id: min_id,
            detail: cycle.join(" -> "),
        });
    }

    if let Some(game_version) = game_version.map(str::trim).filter(|v| !v.is_empty()) {
        for (id, node) in &nodes {
            let expression = node.dependencies.game.trim();
            if expression.is_empty() {
                continue;
            }
            match game_constraint_matches(expression, game_version) {
                Ok(true) => {}
                Ok(false) => blockers.push(ResolutionBlocker {
                    code: ResolutionCode::Version,
                    id: id.clone(),
                    detail: format!("requires {expression}, running {game_version}"),
                }),
                Err(()) => blockers.push(ResolutionBlocker {
                    code: ResolutionCode::Version,
                    id: id.clone(),
                    detail: format!("unsupported version expression {expression}"),
                }),
            }
        }
    }

    blockers.sort_by(|left, right| {
        left.code
            .rank()
            .cmp(&right.code.rank())
            .then_with(|| left.id.cmp(&right.id))
            .then_with(|| left.detail.cmp(&right.detail))
    });
    blockers.dedup();

    if !blockers.is_empty() {
        return DependencyResolution {
            requested: package.id.clone(),
            dependencies,
            order: Vec::new(),
            satisfied: satisfied.into_iter().collect(),
            blockers,
        };
    }

    let order = topological_order(&graph)
        .into_iter()
        .filter(|id| id != &package.id)
        .filter_map(|id| {
            nodes.get(&id).map(|node| ResolvedPackage {
                id,
                content_hash: node.content_hash.clone(),
                kinds: node.kinds.iter().copied().collect(),
            })
        })
        .collect();

    DependencyResolution {
        requested: package.id.clone(),
        dependencies,
        order,
        satisfied: satisfied.into_iter().collect(),
        blockers,
    }
}

/// Readable library packages matching one declaration, sorted by id and hash
/// with identical `(id, hash)` pairs collapsed.
fn matching_library_packages<'a>(
    library: &'a LibraryIndex,
    required: &str,
) -> Vec<&'a LibraryPackage> {
    let mut candidates: Vec<&LibraryPackage> = library
        .packages
        .iter()
        .filter(|package| {
            package.content_hash.is_some()
                && !package.id.trim().is_empty()
                && matches_id(package.id.trim(), required)
        })
        .collect();
    candidates.sort_by(|left, right| {
        left.id
            .cmp(&right.id)
            .then_with(|| left.content_hash.cmp(&right.content_hash))
    });
    candidates
        .dedup_by(|left, right| left.id == right.id && left.content_hash == right.content_hash);
    candidates
}

/// Whether one `dependencies.game` expression accepts `running`.
///
/// Space-separated comparators are ANDed, matching the common semver-range
/// notation (`>=0.1.0 <0.2.0`). Numeric dotted versions are compared
/// component-wise with missing components padded by zero.
fn game_constraint_matches(expression: &str, running: &str) -> Result<bool, ()> {
    let running = parse_version(running).ok_or(())?;
    for comparator in expression.split_whitespace() {
        if !comparator_matches(comparator, &running)? {
            return Ok(false);
        }
    }
    Ok(true)
}

fn comparator_matches(comparator: &str, running: &[u64]) -> Result<bool, ()> {
    let (operator, version) = if let Some(rest) = comparator.strip_prefix(">=") {
        (">=", rest)
    } else if let Some(rest) = comparator.strip_prefix("<=") {
        ("<=", rest)
    } else if let Some(rest) = comparator.strip_prefix("==") {
        ("=", rest)
    } else if let Some(rest) = comparator.strip_prefix('>') {
        (">", rest)
    } else if let Some(rest) = comparator.strip_prefix('<') {
        ("<", rest)
    } else if let Some(rest) = comparator.strip_prefix('=') {
        ("=", rest)
    } else {
        ("=", comparator)
    };
    let required = parse_version(version).ok_or(())?;
    Ok(match operator {
        ">=" => compare_versions(running, &required) != Ordering::Less,
        ">" => compare_versions(running, &required) == Ordering::Greater,
        "<=" => compare_versions(running, &required) != Ordering::Greater,
        "<" => compare_versions(running, &required) == Ordering::Less,
        _ => compare_versions(running, &required) == Ordering::Equal,
    })
}

fn parse_version(text: &str) -> Option<Vec<u64>> {
    let text = text.trim();
    if text.is_empty() {
        return None;
    }
    let mut parts = Vec::new();
    for part in text.split('.') {
        if part.is_empty() || !part.bytes().all(|byte| byte.is_ascii_digit()) {
            return None;
        }
        parts.push(part.parse::<u64>().ok()?);
    }
    Some(parts)
}

fn compare_versions(left: &[u64], right: &[u64]) -> Ordering {
    let len = left.len().max(right.len());
    for index in 0..len {
        let left = left.get(index).copied().unwrap_or(0);
        let right = right.get(index).copied().unwrap_or(0);
        match left.cmp(&right) {
            Ordering::Equal => {}
            other => return other,
        }
    }
    Ordering::Equal
}

/// Normalize one package's definitions for stable output and comparison.
fn normalized_definitions(definitions: &[ActivationDefinition]) -> Vec<ActivationDefinition> {
    let mut out = definitions.to_vec();
    out.sort_by(|left, right| {
        left.kind
            .cmp(&right.kind)
            .then_with(|| left.id.cmp(&right.id))
            .then_with(|| left.content_hash.cmp(&right.content_hash))
    });
    out.dedup();
    out
}

/// Declared ids with their kind, in [`declared`] order.
fn declared_pairs(dependencies: &Dependencies) -> Vec<(String, DependencyKind)> {
    let declared = declared(dependencies);
    let mut out = Vec::with_capacity(declared.len());
    for id in declared.mods {
        out.push((id, DependencyKind::Mod));
    }
    for id in declared.resource_packs {
        out.push((id, DependencyKind::ResourcePack));
    }
    out
}

/// Whether an already-active list satisfies one declaration.
fn active_contains(active: &ActiveRegistry, required: &str, kind: DependencyKind) -> bool {
    let ids = match kind {
        DependencyKind::Mod => &active.mods,
        DependencyKind::ResourcePack => &active.resource_packs,
    };
    let required = required.trim();
    ids.iter().any(|id| {
        let id = id.trim();
        !id.is_empty() && id != "base" && matches_id(id, required)
    })
}

/// Stricter active matching for the dependency resolver.
///
/// [`active_contains`] treats `local:alpha` and `local:beta` as matching
/// because they share the `local` namespace, which is the documented rule for
/// bare mod ids (`mymod` vs `mymod:pack`). For a namespaced declaration that is
/// too loose: activating one `local:*` package must not satisfy every other one.
/// An active id satisfies here only when it is the declaration itself, the
/// declaration's namespace, or namespaced under the declaration.
fn active_satisfies(active: &ActiveRegistry, required: &str, kind: DependencyKind) -> bool {
    let ids = match kind {
        DependencyKind::Mod => &active.mods,
        DependencyKind::ResourcePack => &active.resource_packs,
    };
    let required = required.trim();
    if required.is_empty() {
        return false;
    }
    ids.iter().any(|id| {
        let id = id.trim();
        !id.is_empty()
            && id != "base"
            && (id == required
                || id == crate::dependencies::namespace(required)
                || required == crate::dependencies::namespace(id))
    })
}

/// Pick one library package for a declaration: exact id first, then namespace;
/// ties break by id and content hash.
fn find_library_package<'a>(
    library: &'a LibraryIndex,
    required: &str,
) -> Option<&'a LibraryPackage> {
    let readable = || {
        library
            .packages
            .iter()
            .filter(|package| package.content_hash.is_some() && !package.id.trim().is_empty())
    };
    readable()
        .filter(|package| package.id == required)
        .min_by(|left, right| {
            left.id
                .cmp(&right.id)
                .then_with(|| left.content_hash.cmp(&right.content_hash))
        })
        .or_else(|| {
            readable()
                .filter(|package| matches_id(&package.id, required))
                .min_by(|left, right| {
                    left.id
                        .cmp(&right.id)
                        .then_with(|| left.content_hash.cmp(&right.content_hash))
                })
        })
}

/// Deterministic dependency-first order; nodes left behind are cyclic.
fn topological_order(nodes: &BTreeMap<String, ActivationNode>) -> Vec<String> {
    let mut indegree: BTreeMap<&str, usize> = nodes.keys().map(|id| (id.as_str(), 0)).collect();
    let mut dependents: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (id, node) in nodes {
        for dependency in &node.edges {
            if let Some(degree) = indegree.get_mut(id.as_str()) {
                *degree += 1;
            }
            dependents
                .entry(dependency.as_str())
                .or_default()
                .push(id.as_str());
        }
    }
    let mut ready: BTreeSet<&str> = indegree
        .iter()
        .filter_map(|(id, degree)| (*degree == 0).then_some(*id))
        .collect();
    let mut order = Vec::with_capacity(nodes.len());
    while let Some(id) = ready.pop_first() {
        order.push(id.to_string());
        if let Some(children) = dependents.get(id) {
            for child in children {
                if let Some(degree) = indegree.get_mut(child) {
                    *degree -= 1;
                    if *degree == 0 {
                        ready.insert(child);
                    }
                }
            }
        }
    }
    order
}

/// Find one cycle in the dependency graph, normalized to start at its smallest
/// id so the diagnostic is deterministic.
fn find_cycle(nodes: &BTreeMap<String, ActivationNode>) -> Option<Vec<String>> {
    fn visit<'a>(
        id: &'a str,
        nodes: &'a BTreeMap<String, ActivationNode>,
        state: &mut BTreeMap<&'a str, u8>,
        stack: &mut Vec<&'a str>,
    ) -> Option<Vec<String>> {
        state.insert(id, 1);
        stack.push(id);
        if let Some(node) = nodes.get(id) {
            for dependency in &node.edges {
                match state.get(dependency.as_str()).copied().unwrap_or(0) {
                    0 => {
                        if let Some(cycle) = visit(dependency.as_str(), nodes, state, stack) {
                            return Some(cycle);
                        }
                    }
                    1 => {
                        let start = stack
                            .iter()
                            .position(|entry| *entry == dependency.as_str())
                            .unwrap_or(0);
                        return Some(
                            stack[start..]
                                .iter()
                                .map(|entry| (*entry).to_string())
                                .collect(),
                        );
                    }
                    _ => {}
                }
            }
        }
        stack.pop();
        state.insert(id, 2);
        None
    }

    let mut state: BTreeMap<&str, u8> = BTreeMap::new();
    for id in nodes.keys() {
        if state.get(id.as_str()).copied().unwrap_or(0) == 0 {
            let mut stack = Vec::new();
            if let Some(mut cycle) = visit(id.as_str(), nodes, &mut state, &mut stack) {
                if let Some(min_position) = cycle
                    .iter()
                    .enumerate()
                    .min_by(|(_, left), (_, right)| left.cmp(right))
                    .map(|(index, _)| index)
                {
                    cycle.rotate_left(min_position);
                }
                return Some(cycle);
            }
        }
    }
    None
}

/// Sorted, deduplicated `(kind, id)` pairs the package would add.
fn package_adds(package: &ActivationPackage) -> Vec<(String, String)> {
    let mut adds = BTreeSet::new();
    for definition in &package.definitions {
        adds.insert((definition.kind.clone(), definition.id.clone()));
    }
    adds.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::{
        activate_with_dependencies, preview_activation, resolve_dependencies, verify_activated,
        ActivatedEntry, ActivationDefinition, ActivationPackage, ActiveRegistry, BlockerCode,
        LibraryIndex, LibraryPackage, ResolutionState, SavedPackage, KIND_BLUEPRINT,
    };
    use crate::dependencies::DependencyKind;
    use crate::metadata::Dependencies;

    fn dependencies(mods: &[&str], resource_packs: &[&str]) -> Dependencies {
        Dependencies {
            mods: mods.iter().map(|id| (*id).to_string()).collect(),
            resource_packs: resource_packs.iter().map(|id| (*id).to_string()).collect(),
            ..Dependencies::default()
        }
    }

    fn blueprint_definition(id: &str, hash: &str) -> ActivationDefinition {
        ActivationDefinition::blueprint(id, hash)
    }

    fn package(id: &str, hash: &str, deps: Dependencies) -> ActivationPackage {
        ActivationPackage::readable(id, hash, deps, vec![blueprint_definition(id, hash)])
    }

    fn library(entries: Vec<LibraryPackage>) -> LibraryIndex {
        LibraryIndex {
            packages: entries,
            ..LibraryIndex::default()
        }
    }

    fn library_package(id: &str, hash: &str) -> LibraryPackage {
        LibraryPackage::new(id, hash, vec![blueprint_definition(id, hash)])
    }

    #[test]
    fn missing_dependency_blocks_activation() {
        let preview = preview_activation(
            &package("local:house", "blake3:house", dependencies(&["mymod"], &[])),
            &LibraryIndex::default(),
            &ActiveRegistry::default(),
        );
        assert_eq!(preview.blockers.len(), 1);
        assert_eq!(preview.blockers[0].code, BlockerCode::DependencyMissing);
        assert_eq!(preview.blockers[0].code.as_str(), "deps.missing");
        assert_eq!(preview.blockers[0].id, "mymod");
        assert!(!preview.would_load);
        assert!(!preview.dependencies.resolved);
        assert_eq!(
            preview.adds,
            vec![(KIND_BLUEPRINT.to_string(), "local:house".to_string())]
        );
    }

    #[test]
    fn duplicate_id_in_active_registry_blocks_activation() {
        let package = package("local:house", "blake3:house", Dependencies::default());
        let active = ActiveRegistry {
            definitions: vec![blueprint_definition("local:house", "blake3:other")],
            ..ActiveRegistry::default()
        };
        let preview = preview_activation(&package, &LibraryIndex::default(), &active);
        assert_eq!(preview.blockers.len(), 1);
        assert_eq!(preview.blockers[0].code, BlockerCode::IdDuplicate);
        assert_eq!(preview.blockers[0].code.as_str(), "id.duplicate");
        assert_eq!(preview.blockers[0].id, "local:house");
        assert!(!preview.would_load);
        assert!(preview.dependencies.resolved);
    }

    #[test]
    fn identical_active_definition_is_not_a_duplicate() {
        let package = package("local:house", "blake3:house", Dependencies::default());
        let active = ActiveRegistry {
            definitions: vec![blueprint_definition("local:house", "blake3:house")],
            ..ActiveRegistry::default()
        };
        let preview = preview_activation(&package, &LibraryIndex::default(), &active);
        assert!(preview.blockers.is_empty(), "{:?}", preview.blockers);
        assert!(preview.would_load);
    }

    #[test]
    fn two_library_packages_claiming_the_same_id_conflict() {
        let package = package("local:house", "blake3:house", Dependencies::default());
        let library = library(vec![
            library_package("local:house", "blake3:house"),
            library_package("local:house", "blake3:copy"),
        ]);
        let preview = preview_activation(&package, &library, &ActiveRegistry::default());
        assert_eq!(preview.blockers.len(), 1);
        assert_eq!(preview.blockers[0].code, BlockerCode::KindConflict);
        assert_eq!(preview.blockers[0].code.as_str(), "kind.conflict");
        assert_eq!(preview.blockers[0].id, "local:house");
        assert!(!preview.would_load);
    }

    #[test]
    fn content_identity_mismatch_blocks_activation() {
        let package = package("local:house", "blake3:house", Dependencies::default());
        let active = ActiveRegistry {
            saved_packages: vec![SavedPackage {
                id: "local:house".to_string(),
                content_hash: "blake3:saved".to_string(),
            }],
            ..ActiveRegistry::default()
        };
        let preview = preview_activation(&package, &LibraryIndex::default(), &active);
        assert_eq!(preview.blockers.len(), 1);
        assert_eq!(preview.blockers[0].code, BlockerCode::ContentMismatch);
        assert_eq!(preview.blockers[0].code.as_str(), "content.mismatch");
        assert_eq!(preview.blockers[0].id, "local:house");
        assert!(!preview.would_load);
    }

    #[test]
    fn unreadable_bytes_block_activation() {
        let corrupt = ActivationPackage::corrupt("local:house", "not a zip");
        let preview = preview_activation(
            &corrupt,
            &LibraryIndex::default(),
            &ActiveRegistry::default(),
        );
        assert_eq!(preview.blockers.len(), 1);
        assert_eq!(preview.blockers[0].code, BlockerCode::PackageCorrupt);
        assert_eq!(preview.blockers[0].code.as_str(), "package.corrupt");
        assert_eq!(preview.blockers[0].id, "local:house");
        assert_eq!(preview.blockers[0].detail, "not a zip");
        assert!(preview.adds.is_empty());
        assert!(!preview.would_load);
    }

    #[test]
    fn every_dependency_present_and_no_conflicts_is_ready() {
        let package = package(
            "local:house",
            "blake3:house",
            dependencies(&["mymod"], &["terrain"]),
        );
        let active = ActiveRegistry {
            mods: vec!["mymod".to_string()],
            resource_packs: vec!["terrain".to_string()],
            ..ActiveRegistry::default()
        };
        let preview = preview_activation(&package, &LibraryIndex::default(), &active);
        assert!(preview.blockers.is_empty(), "{:?}", preview.blockers);
        assert!(preview.dependencies.resolved);
        assert!(preview.would_load);
        assert_eq!(
            preview.adds,
            vec![(KIND_BLUEPRINT.to_string(), "local:house".to_string())]
        );
    }

    #[test]
    fn dependencies_present_but_an_id_collision_still_blocks() {
        let package = package("local:house", "blake3:house", dependencies(&["mymod"], &[]));
        let active = ActiveRegistry {
            mods: vec!["mymod".to_string()],
            definitions: vec![blueprint_definition("local:house", "blake3:other")],
            ..ActiveRegistry::default()
        };
        let preview = preview_activation(&package, &LibraryIndex::default(), &active);
        assert!(preview.dependencies.resolved);
        assert_eq!(preview.blockers.len(), 1);
        assert_eq!(preview.blockers[0].code, BlockerCode::IdDuplicate);
        assert!(!preview.would_load);
    }

    #[test]
    fn blockers_are_sorted_by_code_then_id_and_deduplicated() {
        let package = package(
            "local:house",
            "blake3:house",
            dependencies(&["zeta", "alpha"], &[]),
        );
        let active = ActiveRegistry {
            definitions: vec![blueprint_definition("local:house", "blake3:other")],
            saved_packages: vec![SavedPackage {
                id: "local:house".to_string(),
                content_hash: "blake3:saved".to_string(),
            }],
            ..ActiveRegistry::default()
        };
        let library = library(vec![
            library_package("local:house", "blake3:house"),
            library_package("local:house", "blake3:copy"),
        ]);

        let preview = preview_activation(&package, &library, &active);
        let actual: Vec<(&str, &str)> = preview
            .blockers
            .iter()
            .map(|blocker| (blocker.code.as_str(), blocker.id.as_str()))
            .collect();
        assert_eq!(
            actual,
            vec![
                ("deps.missing", "alpha"),
                ("deps.missing", "zeta"),
                ("id.duplicate", "local:house"),
                ("kind.conflict", "local:house"),
                ("content.mismatch", "local:house"),
            ]
        );

        // Reversing every input list must not change the output.
        let reversed_active = ActiveRegistry {
            mods: active.mods.iter().rev().cloned().collect(),
            resource_packs: active.resource_packs.iter().rev().cloned().collect(),
            definitions: active.definitions.iter().rev().cloned().collect(),
            saved_packages: active.saved_packages.iter().rev().cloned().collect(),
        };
        let reversed_library = LibraryIndex {
            packages: library.packages.iter().rev().cloned().collect(),
            ..LibraryIndex::default()
        };
        assert_eq!(
            preview_activation(&package, &reversed_library, &reversed_active),
            preview
        );
    }

    #[test]
    fn adds_are_sorted_and_deduplicated() {
        let mut package = package("local:house", "blake3:house", Dependencies::default());
        package.definitions = vec![
            ActivationDefinition::new("room", "base:kitchen", "blake3:kitchen"),
            blueprint_definition("local:house", "blake3:house"),
            blueprint_definition("local:house", "blake3:house"),
            ActivationDefinition::new("material", "base:stone", "blake3:stone"),
        ];
        let preview = preview_activation(
            &package,
            &LibraryIndex::default(),
            &ActiveRegistry::default(),
        );
        assert_eq!(
            preview.adds,
            vec![
                ("blueprint".to_string(), "local:house".to_string()),
                ("material".to_string(), "base:stone".to_string()),
                ("room".to_string(), "base:kitchen".to_string()),
            ]
        );
        assert!(preview.would_load);
    }

    #[test]
    fn dependency_statuses_reuse_the_inspect_order() {
        let package = package(
            "local:house",
            "blake3:house",
            dependencies(&["zeta", "alpha"], &["terrain"]),
        );
        let active = ActiveRegistry {
            mods: vec!["alpha".to_string()],
            resource_packs: vec!["terrain".to_string()],
            ..ActiveRegistry::default()
        };
        let preview = preview_activation(&package, &LibraryIndex::default(), &active);
        let order: Vec<(&str, bool)> = preview
            .dependencies
            .dependencies
            .iter()
            .map(|status| (status.id.as_str(), status.present))
            .collect();
        assert_eq!(
            order,
            vec![("alpha", true), ("zeta", false), ("terrain", true)]
        );
    }

    fn library_package_with_deps(id: &str, hash: &str, deps: Dependencies) -> LibraryPackage {
        LibraryPackage::with_dependencies(id, hash, deps, vec![blueprint_definition(id, hash)])
    }

    #[test]
    fn activation_orders_dependencies_first_with_id_tie_break() {
        let root = package(
            "local:house",
            "blake3:house",
            dependencies(&["local:dep_b", "local:dep_a"], &[]),
        );
        let library = library(vec![
            library_package_with_deps(
                "local:dep_a",
                "blake3:dep_a",
                dependencies(&["local:dep_c"], &[]),
            ),
            library_package("local:dep_b", "blake3:dep_b"),
            library_package("local:dep_c", "blake3:dep_c"),
        ]);

        let activated = activate_with_dependencies(&root, &library);
        assert!(activated.is_activated(), "{:?}", activated.blockers);
        assert_eq!(
            activated.order(),
            vec!["local:dep_b", "local:dep_c", "local:dep_a", "local:house"]
        );
        assert_eq!(activated.requested, "local:house");
        assert_eq!(activated.entries.last().unwrap().id, "local:house");
    }

    #[test]
    fn activation_order_is_independent_of_library_order() {
        let root = package(
            "local:house",
            "blake3:house",
            dependencies(&["local:dep_a", "local:dep_b"], &[]),
        );
        let packages = vec![
            library_package_with_deps(
                "local:dep_a",
                "blake3:dep_a",
                dependencies(&["local:dep_c"], &[]),
            ),
            library_package("local:dep_b", "blake3:dep_b"),
            library_package("local:dep_c", "blake3:dep_c"),
        ];
        let forward = activate_with_dependencies(&root, &library(packages.clone()));
        let mut reversed_packages = packages;
        reversed_packages.reverse();
        let reversed = activate_with_dependencies(&root, &library(reversed_packages));
        assert_eq!(forward, reversed);
    }

    #[test]
    fn dependency_cycle_is_rejected() {
        let root = package(
            "local:house",
            "blake3:house",
            dependencies(&["local:a"], &[]),
        );
        let library = library(vec![
            library_package_with_deps("local:a", "blake3:a", dependencies(&["local:b"], &[])),
            library_package_with_deps("local:b", "blake3:b", dependencies(&["local:a"], &[])),
        ]);
        let activated = activate_with_dependencies(&root, &library);
        assert!(!activated.is_activated());
        assert!(activated.entries.is_empty());
        let blocker = activated
            .blockers
            .iter()
            .find(|blocker| blocker.code == BlockerCode::DependencyCycle)
            .expect("cycle blocker");
        assert_eq!(blocker.code.as_str(), "deps.cycle");
        assert_eq!(blocker.id, "local:a");
        assert_eq!(blocker.detail, "local:a -> local:b");
    }

    #[test]
    fn missing_dependency_forwarded_and_no_entries() {
        let root = package(
            "local:house",
            "blake3:house",
            dependencies(&["missing_mod"], &[]),
        );
        let activated = activate_with_dependencies(&root, &LibraryIndex::default());
        assert!(!activated.is_activated());
        assert!(activated.entries.is_empty());
        assert_eq!(activated.blocker_code(), Some("deps.missing"));
        assert_eq!(activated.blockers[0].id, "missing_mod");
    }

    #[test]
    fn duplicate_and_conflict_blockers_are_forwarded() {
        let root = package("local:house", "blake3:house", dependencies(&[], &[]));
        let active = ActiveRegistry {
            definitions: vec![blueprint_definition("local:house", "blake3:other")],
            ..ActiveRegistry::default()
        };
        let mut active_library = library(vec![library_package("local:house", "blake3:house")]);
        active_library.active = active;
        let duplicate = activate_with_dependencies(&root, &active_library);
        assert!(!duplicate.is_activated());
        assert_eq!(duplicate.blocker_code(), Some("id.duplicate"));
        assert!(duplicate.entries.is_empty());

        let conflicting = library(vec![
            library_package("local:house", "blake3:house"),
            library_package("local:house", "blake3:copy"),
        ]);
        let conflict = activate_with_dependencies(&root, &conflicting);
        assert!(!conflict.is_activated());
        assert_eq!(conflict.blocker_code(), Some("kind.conflict"));
        assert!(conflict.entries.is_empty());
    }

    #[test]
    fn already_active_dependency_is_not_registered_twice() {
        let root = package("local:house", "blake3:house", dependencies(&["mymod"], &[]));
        let mut library = library(vec![library_package("mymod", "blake3:mymod")]);
        library.active = ActiveRegistry {
            mods: vec!["mymod".to_string()],
            ..ActiveRegistry::default()
        };
        let activated = activate_with_dependencies(&root, &library);
        assert!(activated.is_activated(), "{:?}", activated.blockers);
        assert_eq!(activated.order(), vec!["local:house"]);
    }

    #[test]
    fn verify_activated_fails_closed_with_a_named_missing_id() {
        let root = package(
            "local:house",
            "blake3:house",
            dependencies(&["local:dep"], &[]),
        );
        let full_library = library(vec![
            library_package("local:dep", "blake3:dep"),
            library_package("local:house", "blake3:house"),
        ]);
        let activated = activate_with_dependencies(&root, &full_library);
        assert!(activated.is_activated(), "{:?}", activated.blockers);
        verify_activated(&activated.entries, &full_library).expect("recorded set resolves");

        let without_dependency = library(vec![library_package("local:house", "blake3:house")]);
        let error =
            verify_activated(&activated.entries, &without_dependency).expect_err("missing dep");
        assert_eq!(error.code(), "activate.missing");
        assert_eq!(
            error,
            super::ActivationError::Missing {
                id: "local:dep".to_string()
            }
        );
        assert!(error.to_string().contains("local:dep"));
    }

    #[test]
    fn verify_activated_rejects_a_changed_content_hash() {
        let entries = vec![ActivatedEntry {
            id: "local:house".to_string(),
            content_hash: "blake3:house".to_string(),
            definitions: vec![blueprint_definition("local:house", "blake3:house")],
        }];
        let changed = library(vec![library_package("local:house", "blake3:new")]);
        let error = verify_activated(&entries, &changed).expect_err("hash changed");
        assert_eq!(error.code(), "activate.missing");
        assert_eq!(
            error,
            super::ActivationError::Missing {
                id: "local:house".to_string()
            }
        );
    }

    #[test]
    fn resolution_orders_transitive_dependencies_first() {
        let root = package("local:top", "blake3:top", dependencies(&["local:mid"], &[]));
        let library = library(vec![
            library_package_with_deps(
                "local:mid",
                "blake3:mid",
                dependencies(&["local:base"], &[]),
            ),
            library_package("local:base", "blake3:base"),
            library_package("local:unrelated", "blake3:unrelated"),
        ]);

        let plan = resolve_dependencies(&root, &library, None);
        assert!(plan.is_resolved(), "{:?}", plan.blockers);
        assert_eq!(plan.requested, "local:top");
        assert_eq!(plan.order_ids(), vec!["local:base", "local:mid"]);
        assert_eq!(plan.order[0].kinds, vec![DependencyKind::Mod]);
        assert_eq!(plan.dependencies.len(), 1);
        assert_eq!(plan.dependencies[0].state, ResolutionState::Available);
        assert_eq!(plan.dependencies[0].provider.as_deref(), Some("local:mid"));
        assert!(plan.satisfied.is_empty());
    }

    #[test]
    fn resolution_is_independent_of_library_order() {
        let root = package(
            "local:top",
            "blake3:top",
            dependencies(&["local:alpha", "local:beta"], &[]),
        );
        let packages = vec![
            library_package("local:alpha", "blake3:alpha"),
            library_package_with_deps(
                "local:beta",
                "blake3:beta",
                dependencies(&["local:gamma"], &[]),
            ),
            library_package("local:gamma", "blake3:gamma"),
        ];
        let forward = resolve_dependencies(&root, &library(packages.clone()), None);
        let mut reversed_packages = packages;
        reversed_packages.reverse();
        let reversed = resolve_dependencies(&root, &library(reversed_packages), None);
        assert_eq!(forward, reversed);
        assert_eq!(
            forward.order_ids(),
            vec!["local:alpha", "local:gamma", "local:beta"]
        );
    }

    #[test]
    fn resolution_reports_a_missing_dependency() {
        let root = package(
            "local:top",
            "blake3:top",
            dependencies(&["zzz_missing"], &[]),
        );
        let plan = resolve_dependencies(&root, &LibraryIndex::default(), None);
        assert!(!plan.is_resolved());
        assert!(plan.order.is_empty());
        assert_eq!(plan.blocker_code(), Some("deps.missing"));
        assert_eq!(plan.blockers[0].id, "zzz_missing");
        assert_eq!(plan.dependencies[0].state, ResolutionState::Missing);
    }

    #[test]
    fn resolution_reports_a_cycle() {
        let root = package("local:top", "blake3:top", dependencies(&["local:a"], &[]));
        let library = library(vec![
            library_package_with_deps("local:a", "blake3:a", dependencies(&["local:b"], &[])),
            library_package_with_deps("local:b", "blake3:b", dependencies(&["local:a"], &[])),
        ]);
        let plan = resolve_dependencies(&root, &library, None);
        assert!(!plan.is_resolved());
        assert!(plan.order.is_empty());
        let blocker = plan
            .blockers
            .iter()
            .find(|blocker| blocker.code.as_str() == "deps.cycle")
            .expect("cycle blocker");
        assert_eq!(blocker.id, "local:a");
        assert_eq!(blocker.detail, "local:a -> local:b");
    }

    #[test]
    fn resolution_reports_a_duplicate_id() {
        let root = package(
            "local:user",
            "blake3:user",
            dependencies(&["local:dup"], &[]),
        );
        let library = library(vec![
            library_package("local:dup", "blake3:one"),
            library_package("local:dup", "blake3:two"),
        ]);
        let plan = resolve_dependencies(&root, &library, None);
        assert!(!plan.is_resolved());
        assert!(plan.order.is_empty());
        assert_eq!(plan.blocker_code(), Some("deps.duplicate"));
        assert_eq!(plan.dependencies[0].state, ResolutionState::Duplicate);
    }

    #[test]
    fn resolution_reports_an_ambiguous_namespace() {
        let root = package("local:user", "blake3:user", dependencies(&["mymod"], &[]));
        let library = library(vec![
            library_package("mymod:furniture", "blake3:furniture"),
            library_package("mymod:roofs", "blake3:roofs"),
        ]);
        let plan = resolve_dependencies(&root, &library, None);
        assert!(!plan.is_resolved());
        assert!(plan.order.is_empty());
        assert_eq!(plan.blocker_code(), Some("deps.ambiguous"));
        assert_eq!(plan.dependencies[0].state, ResolutionState::Ambiguous);
    }

    #[test]
    fn resolution_prefers_an_exact_id_over_namespace_matches() {
        let root = package("local:user", "blake3:user", dependencies(&["mymod"], &[]));
        let library = library(vec![
            library_package("mymod", "blake3:exact"),
            library_package("mymod:extra", "blake3:extra"),
        ]);
        let plan = resolve_dependencies(&root, &library, None);
        assert!(plan.is_resolved(), "{:?}", plan.blockers);
        assert_eq!(plan.order_ids(), vec!["mymod"]);
        assert_eq!(plan.order[0].content_hash, "blake3:exact");
    }

    #[test]
    fn resolution_checks_the_game_version_when_supplied() {
        let mut root = package("local:top", "blake3:top", Dependencies::default());
        root.dependencies.game = ">=0.2.0 <0.3.0".to_string();
        let library = LibraryIndex::default();
        let incompatible = resolve_dependencies(&root, &library, Some("0.1.9"));
        assert_eq!(incompatible.blocker_code(), Some("deps.version"));
        assert_eq!(incompatible.blockers[0].id, "local:top");
        assert!(
            resolve_dependencies(&root, &library, Some("0.2.7")).is_resolved(),
            "a version inside the range passes"
        );
        assert!(
            resolve_dependencies(&root, &library, None).is_resolved(),
            "no supplied version skips the check"
        );
        root.dependencies.game = "not a version".to_string();
        let unparseable = resolve_dependencies(&root, &library, Some("0.2.0"));
        assert_eq!(unparseable.blocker_code(), Some("deps.version"));
    }

    #[test]
    fn resolution_is_idempotent_once_activated() {
        let root = package(
            "local:top",
            "blake3:top",
            dependencies(&["local:base"], &[]),
        );
        let mut library = library(vec![library_package("local:base", "blake3:base")]);
        let first = resolve_dependencies(&root, &library, None);
        assert_eq!(first.order_ids(), vec!["local:base"]);
        library.active = ActiveRegistry {
            mods: first
                .order
                .iter()
                .map(|package| package.id.clone())
                .collect(),
            ..ActiveRegistry::default()
        };
        let second = resolve_dependencies(&root, &library, None);
        assert!(second.is_resolved());
        assert!(second.order.is_empty(), "nothing is registered twice");
        assert_eq!(second.satisfied, vec!["local:base".to_string()]);
        assert_eq!(second.dependencies[0].state, ResolutionState::Satisfied);
        assert_eq!(second.satisfied_count(), 1);
    }

    #[test]
    fn resolution_does_not_treat_a_shared_namespace_as_active() {
        let root = package(
            "local:top",
            "blake3:top",
            dependencies(&["local:dep_a"], &[]),
        );
        let mut index = library(vec![library_package("local:dep_a", "blake3:a")]);
        index.active = ActiveRegistry {
            mods: vec!["local:other".to_string()],
            ..ActiveRegistry::default()
        };
        let plan = resolve_dependencies(&root, &index, None);
        assert!(plan.is_resolved(), "{:?}", plan.blockers);
        assert_eq!(
            plan.order_ids(),
            vec!["local:dep_a"],
            "an unrelated local package does not satisfy the declaration"
        );

        // A bare requirement still matches a namespaced active id, the
        // documented `mymod` vs `mymod:pack` rule.
        let bare = package("local:top", "blake3:top", dependencies(&["mymod"], &[]));
        let mut index = library(vec![]);
        index.active = ActiveRegistry {
            mods: vec!["mymod:pack".to_string()],
            ..ActiveRegistry::default()
        };
        let plan = resolve_dependencies(&bare, &index, None);
        assert!(plan.is_resolved());
        assert!(plan.order.is_empty());
        assert_eq!(plan.satisfied, vec!["mymod".to_string()]);
    }

    #[test]
    fn resolution_deduplicates_identical_library_entries() {
        let root = package(
            "local:user",
            "blake3:user",
            dependencies(&["local:dup"], &[]),
        );
        let library = library(vec![
            library_package("local:dup", "blake3:same"),
            library_package("local:dup", "blake3:same"),
        ]);
        let plan = resolve_dependencies(&root, &library, None);
        assert!(plan.is_resolved(), "{:?}", plan.blockers);
        assert_eq!(plan.order_ids(), vec!["local:dup"]);
    }
}
