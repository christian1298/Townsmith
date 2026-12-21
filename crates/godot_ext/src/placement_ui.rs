//! Read-only blueprint-library enumeration for the Godot placement UI.
//!
//! The existing library API can summarize or resolve one known hash, but the
//! placement UI needs the catalog to cycle blueprints and size a ghost. This
//! module only reads metadata from already-stored packages; it never inserts,
//! rewrites, downloads, or mutates a library or world.

use core_blueprint::{
    inspect_archive, inspect_dependencies as inspect, preview_activation, resolve_dependencies,
    ActivationDefinition, ActivationPackage, ActiveRegistry, BlueprintLibrary,
    BlueprintLibraryError, Dependencies, DependencyKind, LibraryIndex, LibraryPackage,
    LibrarySummary,
};
use godot::prelude::*;

use super::{
    blueprint_library_error_pair, blueprint_library_open, blueprint_library_summary_dictionary,
};

/// One preview blocker, flattened for the GDScript catalog dictionary.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct PlacementPreviewBlocker {
    /// Stable code, for example `deps.missing`.
    pub code: &'static str,
    /// Affected definition or package id.
    pub id: String,
    /// Short machine-facing detail.
    pub detail: String,
}

/// One definition the package would add on activation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct PlacementPreviewAdd {
    /// Stable kind label, for example `blueprint`.
    pub kind: String,
    /// Definition id.
    pub id: String,
}

/// One validated library entry, in Rust form so it can be tested without Godot.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct PlacementLibraryEntry {
    /// Canonical `blake3:<hex>` content hash.
    pub hash: String,
    /// Package id, for example `base:cottage`.
    pub id: String,
    /// Display name.
    pub name: String,
    /// Stored package size in bytes.
    pub bytes: u64,
    /// Bounds in metres `[x, y, z]`.
    pub bounds_m: [f32; 3],
    /// Ground footprint `[x, z]` in metres, before rotation.
    pub footprint_m: [f32; 2],
    /// Dependencies the package declares, mods first then resource packs.
    pub dependencies: Vec<PlacementDependency>,
    /// `true` when every declared id matches a package id in this catalog.
    /// This is a read-only presence hint; it never activates content.
    pub dependencies_resolved: bool,
    /// Declared ids with no matching package id in this catalog, in declared
    /// order. Empty when the package declares nothing or every id is present.
    pub missing_dependencies: Vec<String>,
    /// `true` when the package declares nothing to resolve. A declaring
    /// package is always `false` here: the catalog reports its dependencies but
    /// cannot activate them.
    pub resolved: bool,
    /// Every read-only activation blocker, in stable code/id order.
    pub preview_blockers: Vec<PlacementPreviewBlocker>,
    /// Definitions the package would contribute once activated, sorted by
    /// `(kind, id)`.
    pub preview_adds: Vec<PlacementPreviewAdd>,
    /// `true` only when `preview_blockers` is empty and every dependency is
    /// present. Activation itself is never performed.
    pub preview_would_load: bool,
}

/// One declared dependency of a catalog entry.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct PlacementDependency {
    /// Stable kind label: `mod` or `resource_pack`.
    pub kind: &'static str,
    /// Declared content id.
    pub id: String,
    /// `true` when a package id in the same catalog matches this declaration.
    pub present: bool,
}

/// Catalog plus summary and skipped-entry count.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct PlacementLibraryCatalog {
    /// Library totals.
    pub summary: LibrarySummary,
    /// Valid entries, sorted by hash.
    pub entries: Vec<PlacementLibraryEntry>,
    /// Packages that existed but could not be read or validated.
    pub skipped: usize,
}

/// Enumerate every stored package and read its metadata without resolving
/// dependencies.
///
/// Entries are sorted by canonical hash. A package whose bytes fail the
/// existing validator, whose stored hash disagrees with its metadata, or whose
/// bounds are missing/non-finite/non-positive is skipped rather than failing
/// the whole catalog. A package that only declares dependencies is *not*
/// skipped: its declaration is reported with `resolved: false` so a read-only
/// browser can show it. The library itself is opened and summarized by the
/// caller, so root validation and stable error codes stay in one place.
pub(crate) fn collect_catalog(
    library: &BlueprintLibrary,
) -> Result<PlacementLibraryCatalog, BlueprintLibraryError> {
    collect_catalog_with_active(library, &ActiveRegistry::default())
}

/// Enumerate every stored package with an explicit active content registry.
///
/// [`collect_catalog`] is this function with an empty registry, so placement
/// keeps its exact previous behavior. The browser passes the packages it
/// activated this session: an active id satisfies a declaration and is fed to
/// the read-only activation preview, which can then report a package as ready.
pub(crate) fn collect_catalog_with_active(
    library: &BlueprintLibrary,
    active: &ActiveRegistry,
) -> Result<PlacementLibraryCatalog, BlueprintLibraryError> {
    let summary = library.summary()?;
    let mut entries = library.list()?;
    entries.sort_by(|left, right| left.hash.cmp(&right.hash));

    let mut catalog = Vec::with_capacity(entries.len());
    let mut skipped = 0usize;
    for entry in entries {
        let inspection = match inspect_archive(&entry.path) {
            Ok(inspection) => inspection,
            Err(_) => {
                skipped += 1;
                continue;
            }
        };
        let package = &inspection.blueprint;
        if package.metadata.content_hash != entry.hash {
            skipped += 1;
            continue;
        }
        let bounds = package.metadata.bounds_m;
        if bounds
            .iter()
            .any(|value| !value.is_finite() || *value <= 0.0)
        {
            skipped += 1;
            continue;
        }
        let mut dependencies = Vec::new();
        dependencies.extend(
            inspection
                .dependencies
                .mods
                .iter()
                .map(|id| PlacementDependency {
                    kind: "mod",
                    id: id.clone(),
                    present: false,
                }),
        );
        dependencies.extend(inspection.dependencies.resource_packs.iter().map(|id| {
            PlacementDependency {
                kind: "resource_pack",
                id: id.clone(),
                present: false,
            }
        }));
        catalog.push(PlacementLibraryEntry {
            hash: entry.hash,
            id: package.metadata.id.clone(),
            name: package.metadata.name.clone(),
            bytes: entry.bytes,
            bounds_m: bounds,
            footprint_m: [bounds[0], bounds[2]],
            dependencies,
            dependencies_resolved: true,
            missing_dependencies: Vec::new(),
            resolved: inspection.dependencies.is_empty(),
            preview_blockers: Vec::new(),
            preview_adds: Vec::new(),
            preview_would_load: false,
        });
    }

    // The catalog is the browser's local index: a declared id counts as
    // present when another package in this same catalog has a matching id or
    // namespace, or when the caller activated it this session. This is
    // display-only and never resolves or loads content.
    let mut available_mods: Vec<String> = catalog.iter().map(|entry| entry.id.clone()).collect();
    available_mods.extend(active.mods.iter().cloned());
    let mut available_packs: Vec<String> = catalog.iter().map(|entry| entry.id.clone()).collect();
    available_packs.extend(active.resource_packs.iter().cloned());
    for entry in &mut catalog {
        let dependencies = entry_dependencies(entry);
        let report = inspect(&dependencies, &available_mods, &available_packs);
        for dependency in &mut entry.dependencies {
            let kind = if dependency.kind == "resource_pack" {
                DependencyKind::ResourcePack
            } else {
                DependencyKind::Mod
            };
            dependency.present = report
                .dependencies
                .iter()
                .any(|status| status.id == dependency.id && status.kind == kind && status.present);
        }
        entry.dependencies_resolved = report.resolved;
        entry.missing_dependencies = report.missing;
    }

    // Read-only activation preview. The library index is this same catalog and
    // the active registry is the caller's session set: the standalone browser
    // never loads a package, so duplicate/content checks against a live world
    // only apply when a caller supplies active definitions or saved identities.
    // Missing dependencies and cross-package id claims always apply.
    let library = LibraryIndex {
        packages: catalog
            .iter()
            .map(|entry| {
                LibraryPackage::with_dependencies(
                    entry.id.clone(),
                    entry.hash.clone(),
                    entry_dependencies(entry),
                    vec![entry_definition(entry)],
                )
            })
            .collect(),
        active: active.clone(),
    };
    for entry in &mut catalog {
        let package = ActivationPackage::readable(
            entry.id.clone(),
            entry.hash.clone(),
            entry_dependencies(entry),
            vec![entry_definition(entry)],
        );
        let preview = preview_activation(&package, &library, active);
        entry.preview_blockers = preview
            .blockers
            .into_iter()
            .map(|blocker| PlacementPreviewBlocker {
                code: blocker.code.as_str(),
                id: blocker.id,
                detail: blocker.detail,
            })
            .collect();
        entry.preview_adds = preview
            .adds
            .into_iter()
            .map(|(kind, id)| PlacementPreviewAdd { kind, id })
            .collect();
        entry.preview_would_load = preview.would_load;
    }

    Ok(PlacementLibraryCatalog {
        summary,
        entries: catalog,
        skipped,
    })
}

/// Declared dependencies of one catalog entry, in declaration order.
fn entry_dependencies(entry: &PlacementLibraryEntry) -> Dependencies {
    Dependencies {
        mods: entry
            .dependencies
            .iter()
            .filter(|dependency| dependency.kind == "mod")
            .map(|dependency| dependency.id.clone())
            .collect(),
        resource_packs: entry
            .dependencies
            .iter()
            .filter(|dependency| dependency.kind == "resource_pack")
            .map(|dependency| dependency.id.clone())
            .collect(),
        ..Dependencies::default()
    }
}

/// The one blueprint definition a `.tsbp` package contributes.
fn entry_definition(entry: &PlacementLibraryEntry) -> ActivationDefinition {
    ActivationDefinition::blueprint(entry.id.clone(), entry.hash.clone())
}

/// Build the GDScript dictionary for a validated library root.
pub(crate) fn blueprint_library_entries_from_arg(
    raw_root: &str,
) -> Result<VarDictionary, (&'static str, String)> {
    blueprint_library_entries_from_arg_with_active(raw_root, &[], &[])
}

/// Build the GDScript catalog dictionary with this session's active ids.
///
/// Empty active lists are exactly [`blueprint_library_entries_from_arg`].
pub(crate) fn blueprint_library_entries_from_arg_with_active(
    raw_root: &str,
    active_mods: &[String],
    active_packs: &[String],
) -> Result<VarDictionary, (&'static str, String)> {
    let library = blueprint_library_open(raw_root)?;
    let active = ActiveRegistry {
        mods: active_mods.to_vec(),
        resource_packs: active_packs.to_vec(),
        ..ActiveRegistry::default()
    };
    let catalog = if active_mods.is_empty() && active_packs.is_empty() {
        collect_catalog(&library)
    } else {
        collect_catalog_with_active(&library, &active)
    }
    .map_err(|error| blueprint_library_error_pair(&error))?;
    Ok(catalog_dictionary(&catalog))
}

/// Serialize one catalog for the browser. Pure: the caller already read the
/// library.
fn catalog_dictionary(catalog: &PlacementLibraryCatalog) -> VarDictionary {
    let mut array = VarArray::new();
    for entry in &catalog.entries {
        let mut item = VarDictionary::new();
        item.set("hash", &GString::from(entry.hash.as_str()));
        item.set("id", &GString::from(entry.id.as_str()));
        item.set("name", &GString::from(entry.name.as_str()));
        item.set("bytes", i64::try_from(entry.bytes).unwrap_or(i64::MAX));
        let mut bounds = VarArray::new();
        for value in entry.bounds_m {
            bounds.push(value);
        }
        item.set("bounds_m", &bounds);
        let mut footprint = VarArray::new();
        for value in entry.footprint_m {
            footprint.push(value);
        }
        item.set("footprint_m", &footprint);
        let mut dependencies = VarArray::new();
        for dependency in &entry.dependencies {
            let mut declared = VarDictionary::new();
            declared.set("kind", &GString::from(dependency.kind));
            declared.set("id", &GString::from(dependency.id.as_str()));
            declared.set("present", dependency.present);
            dependencies.push(&declared);
        }
        item.set("dependencies", &dependencies);
        let mut missing = VarArray::new();
        for dependency in &entry.missing_dependencies {
            missing.push(&GString::from(dependency.as_str()));
        }
        item.set("dependencies_resolved", entry.dependencies_resolved);
        item.set("missing_dependencies", &missing);
        item.set("resolved", entry.resolved);
        let mut preview_blockers = VarArray::new();
        for blocker in &entry.preview_blockers {
            let mut declared = VarDictionary::new();
            declared.set("code", &GString::from(blocker.code));
            declared.set("id", &GString::from(blocker.id.as_str()));
            declared.set("detail", &GString::from(blocker.detail.as_str()));
            preview_blockers.push(&declared);
        }
        item.set("preview_blockers", &preview_blockers);
        let mut preview_adds = VarArray::new();
        for add in &entry.preview_adds {
            let mut declared = VarDictionary::new();
            declared.set("kind", &GString::from(add.kind.as_str()));
            declared.set("id", &GString::from(add.id.as_str()));
            preview_adds.push(&declared);
        }
        item.set("preview_adds", &preview_adds);
        item.set("preview_would_load", entry.preview_would_load);
        array.push(&item);
    }

    let mut result = blueprint_library_summary_dictionary(&catalog.summary);
    result.set(
        "entry_count",
        i64::try_from(catalog.entries.len()).unwrap_or(i64::MAX),
    );
    result.set(
        "skipped",
        i64::try_from(catalog.skipped).unwrap_or(i64::MAX),
    );
    result.set("entries", &array);
    result
}

/// Resolve one stored package's declared dependency closure for the browser.
///
/// Read-only: the library is opened and enumerated, and the core resolver is
/// pure. `active_mods`/`active_packs` are the ids the browser activated this
/// session, so a second request reports already-present packages as satisfied
/// instead of listing them again. `game_version` empty skips the version check.
#[allow(clippy::type_complexity)]
pub(crate) fn blueprint_library_resolve_dependencies_from_arg(
    raw_root: &str,
    hash: &str,
    active_mods: &[String],
    active_packs: &[String],
    game_version: &str,
) -> Result<VarDictionary, (&'static str, String)> {
    let library = blueprint_library_open(raw_root)?;
    BlueprintLibrary::validate_hash(hash).map_err(|error| blueprint_library_error_pair(&error))?;
    let active = ActiveRegistry {
        mods: active_mods.to_vec(),
        resource_packs: active_packs.to_vec(),
        ..ActiveRegistry::default()
    };
    let catalog = collect_catalog_with_active(&library, &active)
        .map_err(|error| blueprint_library_error_pair(&error))?;
    let entry = catalog
        .entries
        .iter()
        .find(|entry| entry.hash == hash)
        .ok_or_else(|| {
            (
                "blueprint_library_missing_file",
                format!("no stored package {hash}"),
            )
        })?;

    let index = LibraryIndex {
        packages: catalog
            .entries
            .iter()
            .map(|entry| {
                LibraryPackage::with_dependencies(
                    entry.id.clone(),
                    entry.hash.clone(),
                    entry_dependencies(entry),
                    vec![entry_definition(entry)],
                )
            })
            .collect(),
        active: active.clone(),
    };
    let package = ActivationPackage::readable(
        entry.id.clone(),
        entry.hash.clone(),
        entry_dependencies(entry),
        vec![entry_definition(entry)],
    );
    let version = game_version.trim();
    let plan = resolve_dependencies(
        &package,
        &index,
        if version.is_empty() {
            None
        } else {
            Some(version)
        },
    );

    let mut result = VarDictionary::new();
    result.set("ok", true);
    result.set("requested", &GString::from(plan.requested.as_str()));
    result.set("resolved", plan.is_resolved());
    let mut order = VarArray::new();
    for package in &plan.order {
        let mut item = VarDictionary::new();
        item.set("id", &GString::from(package.id.as_str()));
        item.set("hash", &GString::from(package.content_hash.as_str()));
        let mut kinds = VarArray::new();
        for kind in &package.kinds {
            kinds.push(&GString::from(kind.as_str()));
        }
        item.set("kinds", &kinds);
        order.push(&item);
    }
    result.set("order", &order);
    let mut satisfied = VarArray::new();
    for id in &plan.satisfied {
        satisfied.push(&GString::from(id.as_str()));
    }
    result.set("satisfied", &satisfied);
    let mut dependencies = VarArray::new();
    for dependency in &plan.dependencies {
        let mut item = VarDictionary::new();
        item.set("kind", &GString::from(dependency.kind.as_str()));
        item.set("id", &GString::from(dependency.id.as_str()));
        item.set("state", &GString::from(dependency.state.as_str()));
        item.set(
            "provider",
            &GString::from(dependency.provider.as_deref().unwrap_or("")),
        );
        dependencies.push(&item);
    }
    result.set("dependencies", &dependencies);
    let mut blockers = VarArray::new();
    for blocker in &plan.blockers {
        let mut item = VarDictionary::new();
        item.set("code", &GString::from(blocker.code.as_str()));
        item.set("id", &GString::from(blocker.id.as_str()));
        item.set("detail", &GString::from(blocker.detail.as_str()));
        blockers.push(&item);
    }
    result.set("blockers", &blockers);
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use core_blueprint::{save_tsbp_with_hash, Blueprint, BlueprintMetadata, Dependencies};
    use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};
    use std::fs;
    use std::path::{Path, PathBuf};
    use std::sync::atomic::{AtomicU64, Ordering};

    static NEXT: AtomicU64 = AtomicU64::new(1);

    struct TempDir(PathBuf);

    impl TempDir {
        fn new() -> Self {
            let path = std::env::temp_dir().join(format!(
                "townsmith-placement-ui-{}-{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("create temp dir");
            Self(path)
        }

        fn path(&self) -> &Path {
            &self.0
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn write_package(path: &Path, id: &str, width: u32) {
        let mut volume =
            VoxelVolume::new(VolumeConfig::new(1, 1, 1).expect("config")).expect("volume");
        volume
            .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(width, 1, 3), 1)
            .expect("fill box");
        let blueprint = Blueprint::new(BlueprintMetadata::new(id, "UI House"), volume);
        save_tsbp_with_hash(path, &blueprint).expect("save package");
    }

    fn write_dependency_package(path: &Path, id: &str, mods: &[&str]) {
        let mut volume =
            VoxelVolume::new(VolumeConfig::new(1, 1, 1).expect("config")).expect("volume");
        volume
            .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(4, 1, 3), 1)
            .expect("fill box");
        let mut metadata = BlueprintMetadata::new(id, "UI Deps Box");
        metadata.dependencies = Dependencies {
            mods: mods.iter().map(|id| (*id).to_string()).collect(),
            ..Dependencies::default()
        };
        let blueprint = Blueprint::new(metadata, volume);
        save_tsbp_with_hash(path, &blueprint).expect("save dependency package");
    }

    #[test]
    fn catalog_reports_declared_dependencies_as_unresolved() {
        let temp = TempDir::new();
        let root = temp.path().join("library");
        fs::create_dir_all(&root).expect("root");
        let library = BlueprintLibrary::new(&root).expect("library");

        write_package(&temp.path().join("plain.tsbp"), "base:plain", 4);
        library
            .insert_file(&temp.path().join("plain.tsbp"))
            .expect("insert plain");

        // Deny-all insertion rejects a declarer, so the library is seeded with
        // an explicit active mod id; the catalog then reports it unresolved.
        write_dependency_package(&temp.path().join("deps.tsbp"), "local:deps", &["mymod"]);
        library
            .insert_file_with_dependencies(&temp.path().join("deps.tsbp"), &["mymod"])
            .expect("insert dependency package");

        let catalog = collect_catalog(&library).expect("catalog");
        assert_eq!(catalog.entries.len(), 2);
        assert_eq!(catalog.skipped, 0);

        let declared = catalog
            .entries
            .iter()
            .find(|entry| entry.id == "local:deps")
            .expect("dependency entry is listed, not skipped");
        assert_eq!(
            declared.dependencies,
            vec![PlacementDependency {
                kind: "mod",
                id: "mymod".to_string(),
                present: false,
            }]
        );
        assert!(!declared.resolved);
        assert!(!declared.dependencies_resolved);
        assert_eq!(declared.missing_dependencies, vec!["mymod".to_string()]);
        assert!(!declared.dependencies.is_empty());
        assert!(!declared.preview_would_load);
        assert_eq!(
            declared.preview_adds,
            vec![PlacementPreviewAdd {
                kind: "blueprint".to_string(),
                id: "local:deps".to_string(),
            }]
        );
        assert_eq!(
            declared.preview_blockers,
            vec![PlacementPreviewBlocker {
                code: "deps.missing",
                id: "mymod".to_string(),
                detail: "missing mod".to_string(),
            }]
        );

        let plain = catalog
            .entries
            .iter()
            .find(|entry| entry.id == "base:plain")
            .expect("plain entry");
        assert!(plain.dependencies.is_empty());
        assert!(plain.resolved);
        assert!(plain.dependencies_resolved);
        assert!(plain.missing_dependencies.is_empty());
        assert!(plain.preview_blockers.is_empty());
        assert!(plain.preview_would_load);
        assert_eq!(
            plain.preview_adds,
            vec![PlacementPreviewAdd {
                kind: "blueprint".to_string(),
                id: "base:plain".to_string(),
            }]
        );
    }

    #[test]
    fn catalog_marks_dependencies_present_against_the_local_index() {
        let temp = TempDir::new();
        let root = temp.path().join("library");
        fs::create_dir_all(&root).expect("root");
        let library = BlueprintLibrary::new(&root).expect("library");

        write_package(&temp.path().join("plain.tsbp"), "base:plain", 4);
        library
            .insert_file(&temp.path().join("plain.tsbp"))
            .expect("insert plain");

        write_dependency_package(
            &temp.path().join("deps.tsbp"),
            "local:deps",
            &["base", "base:plain", "mymod"],
        );
        library
            .insert_file_with_dependencies(&temp.path().join("deps.tsbp"), &["base:plain", "mymod"])
            .expect("insert dependency package");

        let catalog = collect_catalog(&library).expect("catalog");
        let declared = catalog
            .entries
            .iter()
            .find(|entry| entry.id == "local:deps")
            .expect("dependency entry");
        assert_eq!(
            declared.dependencies,
            vec![
                PlacementDependency {
                    kind: "mod",
                    id: "base:plain".to_string(),
                    present: true,
                },
                PlacementDependency {
                    kind: "mod",
                    id: "mymod".to_string(),
                    present: false,
                },
            ],
            "base is dropped, the local package id is present, mymod is missing"
        );
        assert_eq!(declared.missing_dependencies, vec!["mymod".to_string()]);
        assert!(!declared.dependencies_resolved);
        assert!(!declared.resolved, "declarations still block activation");
    }

    #[test]
    fn catalog_is_sorted_and_skips_broken_packages() {
        let temp = TempDir::new();
        let root = temp.path().join("library");
        fs::create_dir_all(&root).expect("root");
        let library = BlueprintLibrary::new(&root).expect("library");

        write_package(&temp.path().join("one.tsbp"), "base:one", 4);
        write_package(&temp.path().join("two.tsbp"), "base:two", 6);
        library
            .insert_file(&temp.path().join("one.tsbp"))
            .expect("insert one");
        library
            .insert_file(&temp.path().join("two.tsbp"))
            .expect("insert two");

        // A corrupt shard is skipped, not surfaced as a catalog failure.
        let broken_shard = root.join("ff");
        fs::create_dir_all(&broken_shard).expect("broken shard");
        let broken_name = format!("{}.tsbp", "f".repeat(64));
        fs::write(broken_shard.join(broken_name), b"not a package").expect("broken package");

        let catalog = collect_catalog(&library).expect("catalog");
        assert_eq!(catalog.entries.len(), 2);
        assert_eq!(catalog.skipped, 1);
        assert!(catalog
            .entries
            .windows(2)
            .all(|pair| pair[0].hash < pair[1].hash));
        assert!(catalog
            .entries
            .iter()
            .any(|entry| entry.id == "base:one" && entry.footprint_m == [3.2, 3.2]));
        assert!(catalog.entries.iter().any(|entry| entry.id == "base:two"));
    }

    #[test]
    fn catalog_reports_a_cross_package_id_conflict() {
        let temp = TempDir::new();
        let root = temp.path().join("library");
        fs::create_dir_all(&root).expect("root");
        let library = BlueprintLibrary::new(&root).expect("library");

        // Same blueprint id, different voxel content: two stored packages claim
        // the same definition id, so neither can activate cleanly.
        write_package(&temp.path().join("one.tsbp"), "local:shared", 4);
        write_package(&temp.path().join("two.tsbp"), "local:shared", 8);
        library
            .insert_file(&temp.path().join("one.tsbp"))
            .expect("insert one");
        library
            .insert_file(&temp.path().join("two.tsbp"))
            .expect("insert two");

        let catalog = collect_catalog(&library).expect("catalog");
        assert_eq!(catalog.entries.len(), 2);
        for entry in &catalog.entries {
            assert_eq!(
                entry.preview_blockers,
                vec![PlacementPreviewBlocker {
                    code: "kind.conflict",
                    id: "local:shared".to_string(),
                    detail: "also claimed by package local:shared".to_string(),
                }]
            );
            assert!(!entry.preview_would_load);
        }
    }

    #[test]
    fn catalog_reports_library_summary() {
        let temp = TempDir::new();
        let root = temp.path().join("library");
        fs::create_dir_all(&root).expect("root");
        let library = BlueprintLibrary::new(&root).expect("library");
        write_package(&temp.path().join("one.tsbp"), "base:one", 4);
        library
            .insert_file(&temp.path().join("one.tsbp"))
            .expect("insert");

        let catalog = collect_catalog(&library).expect("catalog");
        assert_eq!(catalog.summary.count, 1);
        assert!(catalog.summary.total_bytes > 0);
        assert_eq!(catalog.entries.len(), 1);
        assert_eq!(
            catalog.entries[0].hash,
            catalog.entries[0].hash.to_lowercase()
        );
    }
}
