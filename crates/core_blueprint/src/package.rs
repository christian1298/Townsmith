//! Atomic `.tsbp` zip save/load.

use std::collections::HashSet;
use std::fs::{self, File, OpenOptions};
use std::io::{Cursor, Read, Seek, Write};
use std::path::{Path, PathBuf};

use core_voxel::volume::VoxelVolume;

use crate::dependencies::{
    self, DeclaredDependencies, DependencyIssue, DependencyKind, DependencyReason,
};
use crate::error::BlueprintError;
use crate::format::{decode_voxels, encode_voxels};
use crate::hash::compute_hash;
use crate::limits::{
    MAX_METADATA_BYTES, MAX_PACKAGE_BYTES, MAX_PACKAGE_ENTRIES, MAX_SOLID_VOXELS,
    MAX_VOXEL_STREAM_BYTES,
};
use crate::metadata::{BlueprintMetadata, PackageMetadata, FORMAT_VERSION};

const JSON_ENTRY: &str = "blueprint.json";
const VOXEL_ENTRY: &str = "voxels.bin";
const THUMBNAIL_ENTRY: &str = "thumbnail.png";

/// A loaded blueprint: metadata plus editable volume.
#[derive(Debug, Clone, PartialEq)]
pub struct Blueprint {
    /// Package metadata.
    pub metadata: BlueprintMetadata,
    /// Voxel volume.
    pub volume: VoxelVolume,
}

impl Blueprint {
    /// Create a blueprint and synchronize the derived metadata fields.
    pub fn new(mut metadata: BlueprintMetadata, volume: VoxelVolume) -> Self {
        metadata.format_version = FORMAT_VERSION;
        metadata.bounds_m = volume.config().bounds_m();
        metadata.solid_voxels = u64::from(volume.solid_count());
        Self { metadata, volume }
    }

    /// Optional curated package metadata, when the blueprint carries it.
    #[must_use]
    pub fn package_metadata(&self) -> Option<&PackageMetadata> {
        self.metadata.package_metadata()
    }

    /// Replace the optional curated package metadata.
    pub fn set_package_metadata(&mut self, metadata: Option<PackageMetadata>) {
        self.metadata.set_package_metadata(metadata);
    }

    /// Builder form of [`Self::set_package_metadata`].
    #[must_use]
    pub fn with_package_metadata(mut self, metadata: PackageMetadata) -> Self {
        self.set_package_metadata(Some(metadata));
        self
    }
}

/// Save a blueprint atomically.
///
/// The package is written to a temporary file in the destination directory,
/// synced, and renamed. A failed save never leaves a partial target. On
/// Windows an existing destination is removed before the retry, so the final
/// overwrite is not atomic.
pub fn save_tsbp(path: &Path, blueprint: &Blueprint) -> Result<(), BlueprintError> {
    save_tsbp_with_hash(path, blueprint).map(|_| ())
}

/// Save a blueprint atomically and return the content hash written to disk.
///
/// This avoids encoding the voxel stream twice when a caller needs the hash
/// (for example, the editor save result).
pub fn save_tsbp_with_hash(path: &Path, blueprint: &Blueprint) -> Result<String, BlueprintError> {
    let voxels = encode_voxels(&blueprint.volume)?;
    if voxels.len() > MAX_VOXEL_STREAM_BYTES {
        return Err(BlueprintError::TooLarge {
            what: "voxel stream",
            limit: MAX_VOXEL_STREAM_BYTES as u64,
        });
    }

    let mut metadata = blueprint.metadata.clone();
    metadata.format_version = FORMAT_VERSION;
    metadata.bounds_m = blueprint.volume.config().bounds_m();
    metadata.solid_voxels = u64::from(blueprint.volume.solid_count());
    if metadata.solid_voxels > MAX_SOLID_VOXELS {
        return Err(BlueprintError::TooLarge {
            what: "solid voxel count",
            limit: MAX_SOLID_VOXELS,
        });
    }
    // Normalize before hashing: the optional metadata is part of the hashed
    // manifest, and an empty object is dropped so legacy packages stay
    // byte-identical.
    metadata.normalize_package_metadata()?;
    validate_metadata(&metadata)?;
    let content_hash = compute_hash(&metadata, &voxels)?;
    metadata.content_hash = content_hash.clone();
    let json = serde_json::to_vec_pretty(&metadata)?;
    if json.len() > MAX_METADATA_BYTES {
        return Err(BlueprintError::TooLarge {
            what: "metadata",
            limit: MAX_METADATA_BYTES as u64,
        });
    }

    let temp = temp_path(path);
    let result = write_package(&temp, &json, &voxels);
    if let Err(error) = result {
        let _ = fs::remove_file(&temp);
        return Err(error);
    }

    if let Err(error) = fs::rename(&temp, path) {
        let _ = fs::remove_file(&temp);
        return Err(error.into());
    }
    Ok(content_hash)
}

fn write_package(path: &Path, json: &[u8], voxels: &[u8]) -> Result<(), BlueprintError> {
    let file = OpenOptions::new().write(true).create_new(true).open(path)?;
    let mut zip = zip::ZipWriter::new(file);
    let options = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Stored)
        .unix_permissions(0o644);

    zip.start_file(JSON_ENTRY, options)?;
    zip.write_all(json)?;
    zip.start_file(VOXEL_ENTRY, options)?;
    zip.write_all(voxels)?;
    let file = zip.finish()?;
    file.sync_all()?;
    Ok(())
}

/// Load a `.tsbp` package and verify its hash and metadata.
///
/// A file larger than [`crate::MAX_PACKAGE_BYTES`] is rejected from its stat
/// before the zip central directory is parsed. Dependencies are deny-all: a
/// package that lists any mod or resource pack other than the always-present
/// `base` namespace (or blank entries) is rejected with
/// [`BlueprintError::MissingDependency`]. Use
/// [`load_tsbp_with_dependencies`] when the active content ids are known.
pub fn load_tsbp(path: &Path) -> Result<Blueprint, BlueprintError> {
    let archive = open_package_archive(path)?;
    load_archive(archive, DependencyCheck::DenyAll, None, &mut Vec::new())
}

/// Open and size-check a `.tsbp` file before zip parsing.
///
/// The file path loaders bound the whole container, not just its entries; the
/// in-memory loader leaves the cap to its caller.
fn open_package_archive(path: &Path) -> Result<zip::ZipArchive<File>, BlueprintError> {
    let file = File::open(path)?;
    let len = file.metadata()?.len();
    if len > MAX_PACKAGE_BYTES {
        return Err(BlueprintError::TooLarge {
            what: "package",
            limit: MAX_PACKAGE_BYTES,
        });
    }
    Ok(zip::ZipArchive::new(file)?)
}

/// Load a `.tsbp` package, resolving mod dependencies against `active_ids`.
///
/// Active ids are trimmed and matched by exact id or by namespace (`mymod`
/// matches `mymod:pack`). Resource packs still fail closed because there is no
/// resource-pack registry. The hash, metadata, and voxel validation are the
/// same as [`load_tsbp`].
pub fn load_tsbp_with_dependencies(
    path: &Path,
    active_ids: &[&str],
) -> Result<Blueprint, BlueprintError> {
    load_tsbp_with_dependency_issues(path, active_ids).map_err(|error| error.error)
}

/// A package load failure that keeps the structured dependency issues.
///
/// This is [`load_tsbp_with_dependencies`] with the missing ids exposed, so a
/// caller can report every unsatisfied dependency instead of re-parsing the
/// human-readable error string. `issues` is non-empty for
/// [`BlueprintError::MissingDependency`] and empty for every other failure.
#[derive(Debug)]
pub struct BlueprintDependencyError {
    /// Underlying package error.
    pub error: BlueprintError,
    /// Unsatisfied dependencies, sorted by `(id, reason)` and deduplicated.
    pub issues: Vec<DependencyIssue>,
}

/// Load a `.tsbp` package, resolving dependencies against `active_ids` and
/// returning the structured issues on failure.
///
/// The validation, matching, and hash rules are exactly
/// [`load_tsbp_with_dependencies`]. A caller that must fail closed before a
/// mutation can inspect [`BlueprintDependencyError::issues`]; the list is
/// non-empty whenever `error` is [`BlueprintError::MissingDependency`].
pub fn load_tsbp_with_dependency_issues(
    path: &Path,
    active_ids: &[&str],
) -> Result<Blueprint, BlueprintDependencyError> {
    load_tsbp_with_dependency_provider_issues(path, active_ids, None)
}

/// Load a `.tsbp` package, resolving dependencies against `active_ids` with a
/// kind provider.
///
/// This is [`load_tsbp_with_dependencies`] plus the kind-aware check of
/// [`crate::dependencies::validate_with`]. `provider` is called as
/// `provider(active_id, required_kind)` for each normalized active id that
/// matches a requirement, and the requirement is satisfied only when one such
/// call returns `true`.
///
/// - `None` behaves exactly like [`load_tsbp_with_dependencies`]: a required
///   mod matches by id or namespace, and any non-empty `resource_packs` entry
///   fails closed as [`BlueprintError::MissingDependency`].
/// - `Some(provider)` lets a declared resource pack resolve when the provider
///   reports [`DependencyKind::ResourcePack`] for the matching active id, and
///   rejects a declared mod or pack whose live kind does not match. A mismatch
///   keeps the declaration's reason (`MissingMod` for mods,
///   `MissingResourcePack` for packs), and the provider never adds ids, so an
///   id absent from `active_ids` still fails.
///
/// The hash, metadata, and voxel validation are identical to every other
/// loader, and the error message keeps the deterministic
/// `mods: a; resource packs: b` form.
#[allow(clippy::type_complexity)]
pub fn load_tsbp_with_dependency_provider(
    path: &Path,
    active_ids: &[&str],
    provider: Option<&dyn Fn(&str, DependencyKind) -> bool>,
) -> Result<Blueprint, BlueprintError> {
    load_tsbp_with_dependency_provider_issues(path, active_ids, provider)
        .map_err(|error| error.error)
}

/// Load a `.tsbp` package with a kind provider, returning the structured
/// issues on failure.
///
/// This is [`load_tsbp_with_dependency_provider`] with the unsatisfied
/// dependencies exposed, and the provider-aware counterpart of
/// [`load_tsbp_with_dependency_issues`]. Validation, matching, hash, bounds,
/// and solid-count rules are identical to
/// [`load_tsbp_with_dependency_provider`]; the only difference is the error
/// type.
///
/// - `issues` holds every unsatisfied dependency, sorted by `(id, reason)` and
///   deduplicated, with the declaration's reason kept on a kind mismatch
///   (`MissingMod` for a declared mod, `MissingResourcePack` for a declared
///   resource pack). The provider never adds ids, so an id absent from
///   `active_ids` still fails.
/// - `error` is [`BlueprintError::MissingDependency`] carrying the same
///   deterministic `mods: a; resource packs: b` text as the other loaders, so
///   a caller that only reports the message is unaffected.
/// - `issues` is non-empty whenever `error` is
///   [`BlueprintError::MissingDependency`], including the deny-all path, and
///   empty for every other failure (bad zip, JSON, hash, bounds, or voxel
///   stream), exactly like [`load_tsbp_with_dependency_issues`]; callers can
///   branch on `issues.is_empty()` rather than on the error text.
///
/// A consumer that must fail closed before a mutation (for example a server
/// mapping a stable missing-dependency code) uses this variant so it can name
/// each missing id and its [`DependencyReason`].
///
/// # Errors
///
/// Returns [`BlueprintDependencyError`] for any package or dependency failure.
#[allow(clippy::type_complexity)]
pub fn load_tsbp_with_dependency_provider_issues(
    path: &Path,
    active_ids: &[&str],
    provider: Option<&dyn Fn(&str, DependencyKind) -> bool>,
) -> Result<Blueprint, BlueprintDependencyError> {
    let mut issues = Vec::new();
    let loaded = open_package_archive(path).and_then(|archive| {
        load_archive(
            archive,
            DependencyCheck::Active(active_ids),
            provider,
            &mut issues,
        )
    });
    loaded.map_err(|error| BlueprintDependencyError { error, issues })
}

/// Load and verify a `.tsbp` package from bytes already held in memory.
///
/// This is the same validation as [`load_tsbp`], used by the local blueprint
/// library so the bytes it hashes and stores are exactly the bytes it
/// validated. The caller owns the size cap; this function does not copy the
/// input.
pub(crate) fn load_tsbp_bytes(bytes: &[u8]) -> Result<Blueprint, BlueprintError> {
    let archive = zip::ZipArchive::new(Cursor::new(bytes))?;
    load_archive(archive, DependencyCheck::DenyAll, None, &mut Vec::new())
}

/// Load and verify a `.tsbp` package from bytes, resolving dependencies
/// against `active_ids`.
///
/// This is the in-memory counterpart of [`load_tsbp_with_dependencies`].
pub(crate) fn load_tsbp_bytes_with_dependencies(
    bytes: &[u8],
    active_ids: &[&str],
) -> Result<Blueprint, BlueprintError> {
    let archive = zip::ZipArchive::new(Cursor::new(bytes))?;
    load_archive(
        archive,
        DependencyCheck::Active(active_ids),
        None,
        &mut Vec::new(),
    )
}

/// How a package load treats the dependencies its metadata declares.
///
/// The variant only selects the dependency step; every other check (entry
/// whitelist, metadata, voxels, bounds, hash) is identical for all of them.
#[derive(Clone, Copy)]
enum DependencyCheck<'a> {
    /// Fail when any dependency outside `base` is declared.
    DenyAll,
    /// Resolve declared dependencies against these active content ids.
    Active(&'a [&'a str]),
    /// Keep every other check but do not resolve dependencies.
    ///
    /// Used by read-only consumers (the blueprint browser) that list packages
    /// it cannot activate yet and report the declared ids instead.
    Inspect,
}

/// A verified package plus the dependencies it declares, without resolving them.
///
/// Produced by [`inspect_archive`]. The embedded [`Blueprint`] passed every
/// validation a normal load performs, so the hash, bounds, and voxel stream are
/// trustworthy; only the dependency check was skipped.
#[derive(Debug, Clone)]
pub struct PackageInspection {
    /// The validated package.
    pub blueprint: Blueprint,
    /// Declared dependencies, sorted and deduplicated.
    pub dependencies: DeclaredDependencies,
}

/// Open and validate a `.tsbp` package without resolving its dependencies.
///
/// This is the read-only counterpart of [`load_tsbp`]. It enforces the same
/// container cap, entry whitelist, duplicate check, metadata, voxel, bounds,
/// solid-count, and hash rules, and then returns the package together with the
/// dependencies it declares instead of failing on them.
///
/// # Errors
///
/// Returns the same [`BlueprintError`] values as [`load_tsbp`] for every
/// validation failure. It never returns [`BlueprintError::MissingDependency`].
pub fn inspect_archive(path: &Path) -> Result<PackageInspection, BlueprintError> {
    let mut issues = Vec::new();
    let blueprint = open_package_archive(path)
        .and_then(|archive| load_archive(archive, DependencyCheck::Inspect, None, &mut issues))?;
    Ok(PackageInspection {
        dependencies: dependencies::declared(&blueprint.metadata.dependencies),
        blueprint,
    })
}

#[allow(clippy::type_complexity)]
fn load_archive<R: Read + Seek>(
    mut archive: zip::ZipArchive<R>,
    check: DependencyCheck<'_>,
    provider: Option<&dyn Fn(&str, DependencyKind) -> bool>,
    issues: &mut Vec<DependencyIssue>,
) -> Result<Blueprint, BlueprintError> {
    // The v1 whitelist is exactly `blueprint.json`, `voxels.bin`, and the
    // optional `thumbnail.png`. Reject a larger central directory before
    // iterating it so entry parsing work stays constant.
    if archive.len() > MAX_PACKAGE_ENTRIES {
        return Err(BlueprintError::TooLarge {
            what: "package entries",
            limit: MAX_PACKAGE_ENTRIES as u64,
        });
    }
    if archive.has_duplicate_names() {
        return Err(BlueprintError::DuplicateEntry(
            "duplicate package entry".to_string(),
        ));
    }

    let mut names = HashSet::new();
    for index in 0..archive.len() {
        let entry = archive.by_index(index)?;
        let name = entry.name()?.into_owned();
        if entry.is_dir() {
            return Err(BlueprintError::UnknownEntry(name));
        }
        if !names.insert(name.clone()) {
            return Err(BlueprintError::DuplicateEntry(name));
        }
        if name != JSON_ENTRY && name != VOXEL_ENTRY && name != THUMBNAIL_ENTRY {
            return Err(BlueprintError::UnknownEntry(name));
        }
    }

    let json = read_entry(&mut archive, JSON_ENTRY, MAX_METADATA_BYTES as u64)?;
    let metadata: BlueprintMetadata = serde_json::from_slice(&json)?;
    if metadata.format_version != FORMAT_VERSION {
        return Err(BlueprintError::UnsupportedVersion(metadata.format_version));
    }
    if metadata.content_hash.is_empty() {
        return Err(BlueprintError::Format(
            "blueprint is missing content_hash".to_string(),
        ));
    }
    validate_metadata(&metadata)?;

    let voxels = read_entry(&mut archive, VOXEL_ENTRY, MAX_VOXEL_STREAM_BYTES as u64)?;
    let decoded = decode_voxels(&voxels)?;
    if decoded.solid_voxels > MAX_SOLID_VOXELS {
        return Err(BlueprintError::TooLarge {
            what: "solid voxel count",
            limit: MAX_SOLID_VOXELS,
        });
    }
    if decoded.solid_voxels != metadata.solid_voxels {
        return Err(BlueprintError::Format(format!(
            "metadata declares {} solid voxels, stream has {}",
            metadata.solid_voxels, decoded.solid_voxels
        )));
    }

    let expected_bounds = decoded.volume.config().bounds_m();
    for (index, (expected, actual)) in expected_bounds
        .iter()
        .zip(metadata.bounds_m.iter())
        .enumerate()
    {
        if (expected - actual).abs() > 0.001 {
            return Err(BlueprintError::Format(format!(
                "metadata bounds axis {index} is {actual}, expected {expected}"
            )));
        }
    }

    let actual_hash = compute_hash(&metadata, &voxels)?;
    if actual_hash != metadata.content_hash {
        return Err(BlueprintError::HashMismatch {
            expected: metadata.content_hash.clone(),
            actual: actual_hash,
        });
    }

    match check {
        // Deny-all: no active ids means every declared dependency except the
        // always-present `base` namespace (and blank entries) is missing, and
        // the provider is never consulted. Delegate the check to `validate` so
        // this path agrees with the active-id loaders about `base`, and so a
        // reported failure always carries the non-empty issue list.
        DependencyCheck::DenyAll => {
            if let Err(unsatisfied) = dependencies::validate(&metadata.dependencies, &[]) {
                *issues = unsatisfied;
                return Err(BlueprintError::MissingDependency(describe_issues(
                    issues.as_slice(),
                )));
            }
        }
        DependencyCheck::Active(active) => {
            if let Err(unsatisfied) =
                dependencies::validate_with(&metadata.dependencies, active, provider)
            {
                *issues = unsatisfied;
                return Err(BlueprintError::MissingDependency(describe_issues(
                    issues.as_slice(),
                )));
            }
        }
        // Read-only inspection: the declaration is reported, not resolved, and
        // every other check above has already passed.
        DependencyCheck::Inspect => {}
    }

    Ok(Blueprint {
        metadata,
        volume: decoded.volume,
    })
}

/// Deterministic dependency error detail: `mods: a, b; resource packs: c`.
fn describe_issues(issues: &[DependencyIssue]) -> String {
    let mut mods = Vec::new();
    let mut packs = Vec::new();
    for issue in issues {
        match issue.reason {
            DependencyReason::MissingMod => mods.push(issue.id.as_str()),
            DependencyReason::MissingResourcePack => packs.push(issue.id.as_str()),
        }
    }
    let mut parts = Vec::new();
    if !mods.is_empty() {
        parts.push(format!("mods: {}", mods.join(", ")));
    }
    if !packs.is_empty() {
        parts.push(format!("resource packs: {}", packs.join(", ")));
    }
    parts.join("; ")
}

fn validate_metadata(metadata: &BlueprintMetadata) -> Result<(), BlueprintError> {
    if metadata.id.trim().is_empty() {
        return Err(BlueprintError::Format("blueprint id is empty".to_string()));
    }
    if metadata.name.trim().is_empty() {
        return Err(BlueprintError::Format(
            "blueprint name is empty".to_string(),
        ));
    }
    if metadata.bounds_m.iter().any(|value| !value.is_finite()) {
        return Err(BlueprintError::Format(
            "blueprint bounds contain a non-finite value".to_string(),
        ));
    }
    for room in &metadata.rooms {
        if !room.area_m2.is_finite() || !room.volume_m3.is_finite() {
            return Err(BlueprintError::Format(format!(
                "room {} contains a non-finite area or volume",
                room.id
            )));
        }
    }
    if metadata.props.len() > crate::limits::MAX_PROPS {
        return Err(BlueprintError::TooLarge {
            what: "props",
            limit: crate::limits::MAX_PROPS as u64,
        });
    }
    for prop in &metadata.props {
        if prop.position.iter().any(|value| !value.is_finite()) || !prop.rotation.is_finite() {
            return Err(BlueprintError::Format(format!(
                "prop {} contains a non-finite transform",
                prop.id
            )));
        }
        if let Some(door) = &prop.door {
            if door.axis != "x" && door.axis != "z" {
                return Err(BlueprintError::Format(format!(
                    "prop {} has an invalid door axis",
                    prop.id
                )));
            }
            if door.hinge != "left" && door.hinge != "right" {
                return Err(BlueprintError::Format(format!(
                    "prop {} has an invalid door hinge",
                    prop.id
                )));
            }
        }
    }
    if !metadata.stats.material_cost.is_finite() || metadata.stats.material_cost < 0.0 {
        return Err(BlueprintError::Format(
            "stats.material_cost must be finite and non-negative".to_string(),
        ));
    }
    metadata.validate_package_metadata()?;
    if let Some(structure) = &metadata.structure {
        // Drafts may exceed material limits; placement and load revalidate
        // the full structure. Fields and volume height must still be sane.
        structure
            .validate_declared_against_bounds(metadata.bounds_m)
            .map_err(|error| BlueprintError::Format(format!("structure: {error}")))?;
    }
    Ok(())
}

fn read_entry<R: Read + Seek>(
    archive: &mut zip::ZipArchive<R>,
    name: &'static str,
    limit: u64,
) -> Result<Vec<u8>, BlueprintError> {
    let mut entry = match archive.by_name(name) {
        Ok(entry) => entry,
        Err(zip::result::ZipError::FileNotFound) => {
            return Err(BlueprintError::MissingEntry(name));
        }
        Err(error) => return Err(error.into()),
    };
    let mut data = Vec::new();
    entry.by_ref().take(limit + 1).read_to_end(&mut data)?;
    if data.len() as u64 > limit {
        return Err(BlueprintError::TooLarge { what: name, limit });
    }
    Ok(data)
}

fn temp_path(path: &Path) -> PathBuf {
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    let name = path
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("blueprint.tsbp");
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |duration| duration.as_nanos());
    parent.join(format!(".{name}.{}-{stamp}.tmp", std::process::id()))
}

#[cfg(test)]
mod tests {
    use std::io::{Cursor, Write};

    use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};

    use super::*;
    use crate::metadata::Dependencies;

    /// A valid v1 package with `mods` set, hashed exactly like `save_tsbp`.
    fn package_bytes(mods: &[&str]) -> Vec<u8> {
        let mut volume = VoxelVolume::new(VolumeConfig::new(1, 1, 1).unwrap()).unwrap();
        volume.set_voxel(VolumePos::new(0, 0, 0), 1).unwrap();

        let mut metadata = BlueprintMetadata::new("local:deps", "Dependencies");
        metadata.dependencies = Dependencies {
            mods: mods.iter().map(|id| (*id).to_string()).collect(),
            ..Dependencies::default()
        };
        let mut blueprint = Blueprint::new(metadata, volume);
        let voxels = encode_voxels(&blueprint.volume).unwrap();
        blueprint.metadata.content_hash = compute_hash(&blueprint.metadata, &voxels).unwrap();
        let json = serde_json::to_vec(&blueprint.metadata).unwrap();

        let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
        let options = zip::write::SimpleFileOptions::default()
            .compression_method(zip::CompressionMethod::Stored);
        zip.start_file(JSON_ENTRY, options).unwrap();
        zip.write_all(&json).unwrap();
        zip.start_file(VOXEL_ENTRY, options).unwrap();
        zip.write_all(&voxels).unwrap();
        zip.finish().unwrap().into_inner()
    }

    fn load_deny_all(bytes: &[u8]) -> (Result<Blueprint, BlueprintError>, Vec<DependencyIssue>) {
        let archive = zip::ZipArchive::new(Cursor::new(bytes)).unwrap();
        let mut issues = Vec::new();
        let loaded = load_archive(archive, DependencyCheck::DenyAll, None, &mut issues);
        (loaded, issues)
    }

    #[test]
    fn inspect_reports_declared_dependencies_without_resolving_them() {
        let dir = std::env::temp_dir().join(format!("tsbp-inspect-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("declared.tsbp");

        let mut volume = VoxelVolume::new(VolumeConfig::new(1, 1, 1).unwrap()).unwrap();
        volume.set_voxel(VolumePos::new(0, 0, 0), 1).unwrap();
        let mut metadata = BlueprintMetadata::new("local:declared", "Declared");
        metadata.dependencies = Dependencies {
            mods: vec![
                "mymod".to_string(),
                " base ".to_string(),
                "".to_string(),
                "mymod".to_string(),
            ],
            resource_packs: vec!["mypack:hud".to_string()],
            ..Dependencies::default()
        };
        save_tsbp(&path, &Blueprint::new(metadata, volume)).unwrap();

        let inspection = inspect_archive(&path).unwrap();
        assert_eq!(inspection.dependencies.mods, vec!["mymod".to_string()]);
        assert_eq!(
            inspection.dependencies.resource_packs,
            vec!["mypack:hud".to_string()]
        );
        assert_eq!(inspection.dependencies.len(), 2);
        assert!(!inspection.dependencies.is_empty());
        assert_eq!(inspection.blueprint.metadata.id, "local:declared");

        // The read-only path does not weaken any other loader.
        assert!(matches!(
            load_tsbp(&path).unwrap_err(),
            BlueprintError::MissingDependency(_)
        ));
        assert!(load_tsbp_with_dependencies(&path, &["mymod"]).is_err());

        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn inspect_still_rejects_a_corrupt_package() {
        let dir = std::env::temp_dir().join(format!("tsbp-inspect-bad-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("broken.tsbp");
        fs::write(&path, b"not a zip").unwrap();
        assert!(inspect_archive(&path).is_err());
        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn deny_all_accepts_base_only_and_reports_every_missing_dependency() {
        // `base` is always available and must not fail the deny-all path.
        let (loaded, issues) = load_deny_all(&package_bytes(&["base"]));
        assert!(loaded.is_ok(), "base-only must load: {:?}", loaded.err());
        assert!(issues.is_empty(), "{issues:?}");

        // Every other declared id fails with a populated issue list, so a
        // caller keying off `issues.is_empty()` cannot misclassify the error.
        let (loaded, issues) = load_deny_all(&package_bytes(&["mymod"]));
        match loaded {
            Err(BlueprintError::MissingDependency(message)) => {
                assert_eq!(message, "mods: mymod");
            }
            other => panic!("expected MissingDependency, got {other:?}"),
        }
        assert_eq!(
            issues,
            vec![DependencyIssue {
                id: "mymod".to_string(),
                reason: DependencyReason::MissingMod,
            }]
        );
    }
}
