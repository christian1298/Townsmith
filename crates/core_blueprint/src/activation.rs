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
//! | `id.duplicate` | The active registry defines the same `(kind, id)` with different content. |
//! | `kind.conflict` | Another package in the library claims the same definition id. |
//! | `content.mismatch` | The world records a different content hash for this package id. |
//! | `package.corrupt` | The package bytes could not be read, so activation is impossible. |
//!
//! Blockers are sorted by code (in the table order), then id, then detail, and
//! deduplicated, so the output is deterministic regardless of input order.
//! [`ActivationPreview::would_load`] is `true` only when there are no blockers
//! and every declared dependency is present.

use std::collections::BTreeSet;

use crate::dependencies::{inspect, InspectionReport};
use crate::metadata::Dependencies;

/// Stable definition kind for a blueprint package's own definition.
pub const KIND_BLUEPRINT: &str = "blueprint";

/// Stable blocker code.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum BlockerCode {
    /// A declared dependency is not available.
    DependencyMissing,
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
}

impl LibraryPackage {
    /// Build one library claim.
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
        }
    }
}

/// The local library the package would activate into.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LibraryIndex {
    /// Every readable package in the library. Unreadable packages may be
    /// omitted; they cannot claim a definition.
    pub packages: Vec<LibraryPackage>,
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
        preview_activation, ActivationDefinition, ActivationPackage, ActiveRegistry, BlockerCode,
        LibraryIndex, LibraryPackage, SavedPackage, KIND_BLUEPRINT,
    };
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
        LibraryIndex { packages: entries }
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
}
