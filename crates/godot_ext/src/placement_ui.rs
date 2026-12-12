//! Read-only blueprint-library enumeration for the Godot placement UI.
//!
//! The existing library API can summarize or resolve one known hash, but the
//! placement UI needs the catalog to cycle blueprints and size a ghost. This
//! module only reads metadata from already-stored packages; it never inserts,
//! rewrites, downloads, or mutates a library or world.

use core_blueprint::{
    inspect_archive, inspect_dependencies as inspect, BlueprintLibrary, BlueprintLibraryError,
    Dependencies, DependencyKind, LibrarySummary,
};
use godot::prelude::*;

use super::{
    blueprint_library_error_pair, blueprint_library_open, blueprint_library_summary_dictionary,
};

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
        });
    }

    // The catalog is the browser's local index: a declared id counts as
    // present when another package in this same catalog has a matching id or
    // namespace. This is display-only and never resolves or loads content.
    let available: Vec<String> = catalog.iter().map(|entry| entry.id.clone()).collect();
    for entry in &mut catalog {
        let dependencies = Dependencies {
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
        };
        let report = inspect(&dependencies, &available, &available);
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

    Ok(PlacementLibraryCatalog {
        summary,
        entries: catalog,
        skipped,
    })
}

/// Build the GDScript dictionary for a validated library root.
pub(crate) fn blueprint_library_entries_from_arg(
    raw_root: &str,
) -> Result<VarDictionary, (&'static str, String)> {
    let library = blueprint_library_open(raw_root)?;
    let catalog =
        collect_catalog(&library).map_err(|error| blueprint_library_error_pair(&error))?;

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

        let plain = catalog
            .entries
            .iter()
            .find(|entry| entry.id == "base:plain")
            .expect("plain entry");
        assert!(plain.dependencies.is_empty());
        assert!(plain.resolved);
        assert!(plain.dependencies_resolved);
        assert!(plain.missing_dependencies.is_empty());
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
