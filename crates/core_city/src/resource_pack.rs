//! Presentation-only resource-pack discovery and override stacking (v1).
//!
//! Resource packs replace presentation assets — textures, sounds, fonts, UI
//! icons — without changing gameplay content ([[D-006|Data-first content]]).
//! This module is the core-side half of that contract: it discovers pack
//! directories, validates each `resource_pack.json`, resolves every override to
//! a real file inside the pack root, and computes which pack supplies each
//! logical key.
//!
//! # Manifest v1
//!
//! ```json
//! {
//!   "format_version": 1,
//!   "id": "copper:ui",
//!   "version": "0.1.0",
//!   "namespace": "copper",
//!   "name": "Copper UI",
//!   "overrides": {
//!     "ui/icon_roof": "textures/roof.png",
//!     "audio/click": "audio/click.ogg"
//!   }
//! }
//! ```
//!
//! | Field | Required | Rule |
//! |---|---|---|
//! | `format_version` | yes | Must be [`crate::manifest::MOD_FORMAT_VERSION`] |
//! | `id` | yes | Existing mod-ID grammar (`mymod` or `mymod:pack`) |
//! | `version` | yes | Semver-like, compared exactly |
//! | `namespace` | yes | Bare namespace, equal to the part before `:` in `id` |
//! | `name` | yes | Non-empty, not whitespace only |
//! | `overrides` | yes | Non-empty logical key → pack-relative asset path, at most [`MAX_RESOURCE_OVERRIDES`] |
//!
//! Unknown fields are rejected. Override keys are presentation IDs such as
//! `ui/icon_roof`; they are not content IDs. Values are relative paths using
//! `/`, and every value must name an existing regular file inside the pack root.
//! Absolute paths, `.`/`..` components, empty components, and symlinks that
//! resolve outside the pack root are rejected.
//!
//! # Discovery and precedence
//!
//! [`discover_resource_packs`] reads every child directory of a packs root in
//! sorted path order. Every child directory must contain `resource_pack.json`;
//! the returned packs are sorted by ID. [`resolve_resource_stack`] sorts packs
//! by ID, rejects duplicate IDs, and lets the last pack in ID order win each
//! logical key. The stack keeps both the winning source ([`ResourceStack::effective`])
//! and every supplier ([`ResourceStack::winners`]), so a UI can report
//! conflicts.
//!
//! # What v1 does not do
//!
//! - It does not apply overrides at runtime or swap assets in a renderer.
//! - It does not read image/audio formats, decode files, or validate contents.
//! - It does not touch Godot, `res://` paths, shaders, fonts, or localization.
//! - It does not load gameplay content, scripts, or server state.
//! - It does not hash packs or publish a multiplayer manifest.
//!
//! # Example
//!
//! ```
//! use std::collections::BTreeMap;
//! use std::path::PathBuf;
//!
//! use core_city::resource_pack::{resolve_resource_stack, ResourcePack};
//!
//! let pack = ResourcePack {
//!     id: "copper:ui".to_owned(),
//!     version: "0.1.0".to_owned(),
//!     namespace: "copper".to_owned(),
//!     name: "Copper UI".to_owned(),
//!     path: PathBuf::from("packs/copper"),
//!     overrides: BTreeMap::from([(
//!         "ui/icon_roof".to_owned(),
//!         PathBuf::from("textures/roof.png"),
//!     )]),
//! };
//!
//! let stack = resolve_resource_stack(&[pack]).expect("valid stack");
//! assert_eq!(stack.winners["ui/icon_roof"], ["copper:ui"]);
//! assert_eq!(
//!     stack.effective["ui/icon_roof"].path,
//!     PathBuf::from("packs/copper/textures/roof.png"),
//! );
//! ```

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Component, Path, PathBuf};

use serde::de::{self, MapAccess, Visitor};
use serde::{Deserialize, Deserializer};

use crate::bounded_read::{read_capped, BoundedRead};
use crate::manifest::{is_semver_like, is_valid_mod_id, MOD_FORMAT_VERSION};

/// Manifest file name inside every resource-pack directory.
pub const RESOURCE_PACK_MANIFEST_FILE: &str = "resource_pack.json";

/// Maximum override entries accepted in one manifest.
pub const MAX_RESOURCE_OVERRIDES: usize = 2_048;

/// Maximum bytes accepted for one `resource_pack.json` manifest.
///
/// The manifest is read through a size-capped reader, so a broken or hostile
/// pack cannot force an unbounded allocation before parsing. The limit is
/// generous for [`MAX_RESOURCE_OVERRIDES`] entries.
pub const MAX_RESOURCE_PACK_MANIFEST_BYTES: u64 = 1024 * 1024;

/// One validated resource pack and its resolved presentation overrides.
///
/// Build packs with [`discover_resource_packs`] (or parse a manifest via the
/// private path used by discovery). The fields are public for inspection, but a
/// manually constructed pack is re-checked by [`resolve_resource_stack`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResourcePack {
    /// Pack ID in the existing mod-ID grammar (`mymod` or `mymod:pack`).
    pub id: String,
    /// Semver-like pack version.
    pub version: String,
    /// Presentation namespace owned by this pack.
    pub namespace: String,
    /// Human-readable pack name.
    pub name: String,
    /// Pack directory the manifest was read from.
    pub path: PathBuf,
    /// Logical presentation key to resolved asset path.
    ///
    /// Discovery stores absolute, canonical paths. Manually constructed packs
    /// may use paths relative to [`Self::path`]; the stack joins them.
    pub overrides: BTreeMap<String, PathBuf>,
}

/// One logical key's winning asset.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AssetSource {
    /// ID of the pack that supplies the asset.
    pub pack_id: String,
    /// Asset path, absolute after discovery.
    pub path: PathBuf,
}

/// Effective overrides and the packs that supplied each key.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ResourceStack {
    /// Winning source per logical key.
    pub effective: BTreeMap<String, AssetSource>,
    /// Every supplier per logical key, sorted by pack ID.
    pub winners: BTreeMap<String, Vec<String>>,
}

/// Discover every resource-pack directory directly under `dir`.
///
/// Child entries are read in sorted path order; files and other non-directories
/// are skipped. Each child directory must contain exactly one
/// `resource_pack.json`. Every override is resolved to an existing regular file
/// inside that pack root, and canonical paths are checked so a symlink cannot
/// escape it. The returned packs are sorted by ID.
///
/// # Errors
///
/// Returns [`ResourcePackError::DirectoryMissing`],
/// [`ResourcePackError::NotADirectory`], or [`ResourcePackError::Io`] for the
/// root, [`ResourcePackError::ManifestMissing`] or
/// [`ResourcePackError::InvalidManifest`] for a child,
/// [`ResourcePackError::AssetMissing`] or
/// [`ResourcePackError::AssetUnsafe`] for an override, and
/// [`ResourcePackError::DuplicateId`] when two directories declare the same ID.
pub fn discover_resource_packs(dir: &Path) -> Result<Vec<ResourcePack>, ResourcePackError> {
    let metadata = fs::metadata(dir).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            ResourcePackError::DirectoryMissing {
                path: dir.to_path_buf(),
            }
        } else {
            ResourcePackError::Io {
                path: dir.to_path_buf(),
                source,
            }
        }
    })?;
    if !metadata.is_dir() {
        return Err(ResourcePackError::NotADirectory {
            path: dir.to_path_buf(),
        });
    }

    let entries = fs::read_dir(dir).map_err(|source| ResourcePackError::Io {
        path: dir.to_path_buf(),
        source,
    })?;
    let mut pack_dirs = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|source| ResourcePackError::Io {
            path: dir.to_path_buf(),
            source,
        })?;
        let path = entry.path();
        let metadata = fs::metadata(&path).map_err(|source| ResourcePackError::Io {
            path: path.clone(),
            source,
        })?;
        if metadata.is_dir() {
            pack_dirs.push(path);
        }
    }
    pack_dirs.sort();

    let mut packs = Vec::with_capacity(pack_dirs.len());
    let mut by_id: BTreeMap<String, PathBuf> = BTreeMap::new();
    for pack_dir in pack_dirs {
        let pack = load_pack(&pack_dir)?;
        if by_id.insert(pack.id.clone(), pack.path.clone()).is_some() {
            return Err(ResourcePackError::DuplicateId { id: pack.id });
        }
        packs.push(pack);
    }
    packs.sort_by(|left, right| {
        left.id
            .cmp(&right.id)
            .then_with(|| left.path.cmp(&right.path))
    });
    Ok(packs)
}

/// Resolve which pack supplies each logical key.
///
/// Packs are sorted by ID and never by input order. A key supplied by multiple
/// packs resolves to the last pack in ID order. [`ResourceStack::winners`]
/// records every supplier for that key, sorted by pack ID.
///
/// Paths in a discovered pack are already absolute and existing. When a pack
/// was built by hand, a relative override is joined to the pack directory; this
/// function does not stat it.
///
/// # Errors
///
/// Returns [`ResourcePackError::DuplicateId`] for a repeated pack ID,
/// [`ResourcePackError::InvalidManifest`] when a pack's fields or logical keys
/// are invalid, and [`ResourcePackError::AssetUnsafe`] when an override path
/// contains `..`, an empty component, or is otherwise not a plain relative or
/// absolute path.
pub fn resolve_resource_stack(packs: &[ResourcePack]) -> Result<ResourceStack, ResourcePackError> {
    let mut ordered: Vec<&ResourcePack> = packs.iter().collect();
    ordered.sort_by(|left, right| {
        left.id
            .cmp(&right.id)
            .then_with(|| left.path.cmp(&right.path))
    });

    for pair in ordered.windows(2) {
        if pair[0].id == pair[1].id {
            return Err(ResourcePackError::DuplicateId {
                id: pair[0].id.clone(),
            });
        }
    }

    let mut stack = ResourceStack::default();
    for pack in ordered {
        validate_pack(pack)?;
        for (key, value) in &pack.overrides {
            if let Err(reason) = validate_stack_path(value) {
                return Err(ResourcePackError::AssetUnsafe {
                    pack: pack.id.clone(),
                    key: key.clone(),
                    path: value.clone(),
                    reason,
                });
            }
            let path = if value.is_absolute() {
                value.clone()
            } else {
                pack.path.join(value)
            };
            stack.effective.insert(
                key.clone(),
                AssetSource {
                    pack_id: pack.id.clone(),
                    path,
                },
            );
            stack
                .winners
                .entry(key.clone())
                .or_default()
                .push(pack.id.clone());
        }
    }
    Ok(stack)
}

/// Stable failures from resource-pack discovery and stacking.
#[derive(Debug)]
pub enum ResourcePackError {
    /// A filesystem operation failed.
    Io {
        /// Path involved in the failure.
        path: PathBuf,
        /// Underlying error.
        source: io::Error,
    },
    /// The packs root does not exist.
    DirectoryMissing {
        /// Missing path.
        path: PathBuf,
    },
    /// A path exists but is not a directory.
    NotADirectory {
        /// Rejected path.
        path: PathBuf,
    },
    /// A pack directory has no `resource_pack.json`.
    ManifestMissing {
        /// Pack directory.
        path: PathBuf,
    },
    /// A manifest exceeds [`MAX_RESOURCE_PACK_MANIFEST_BYTES`].
    ManifestTooLarge {
        /// Manifest path.
        path: PathBuf,
        /// Bytes observed, capped at the limit plus one.
        bytes: u64,
        /// Maximum accepted size.
        limit: u64,
    },
    /// A manifest is malformed or fails validation.
    InvalidManifest {
        /// Pack directory the manifest belongs to.
        path: PathBuf,
        /// Short reason used in diagnostics.
        reason: String,
    },
    /// Two packs share an ID.
    DuplicateId {
        /// Conflicting ID.
        id: String,
    },
    /// An override names a file that does not exist or is not a regular file.
    AssetMissing {
        /// Pack that declares the override.
        pack: String,
        /// Logical presentation key.
        key: String,
        /// Resolved path that failed.
        path: PathBuf,
    },
    /// An override is absolute, traverses, or resolves outside the pack root.
    AssetUnsafe {
        /// Pack that declares the override.
        pack: String,
        /// Logical presentation key.
        key: String,
        /// Rejected path.
        path: PathBuf,
        /// Short reason used in diagnostics.
        reason: &'static str,
    },
}

impl ResourcePackError {
    /// Stable error code for diagnostics and bridge payloads.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Io { .. } | Self::NotADirectory { .. } => "resource.io",
            Self::DirectoryMissing { .. } => "resource.directory_missing",
            Self::ManifestMissing { .. } => "resource.manifest_missing",
            Self::ManifestTooLarge { .. } => "resource.manifest_too_large",
            Self::InvalidManifest { .. } => "resource.invalid_manifest",
            Self::DuplicateId { .. } => "resource.duplicate_id",
            Self::AssetMissing { .. } => "resource.asset_missing",
            Self::AssetUnsafe { .. } => "resource.asset_unsafe",
        }
    }

    /// Path involved in the error, when one is known.
    #[must_use]
    pub fn path(&self) -> Option<&Path> {
        match self {
            Self::Io { path, .. }
            | Self::DirectoryMissing { path }
            | Self::NotADirectory { path }
            | Self::ManifestMissing { path }
            | Self::ManifestTooLarge { path, .. }
            | Self::InvalidManifest { path, .. }
            | Self::AssetMissing { path, .. }
            | Self::AssetUnsafe { path, .. } => Some(path),
            Self::DuplicateId { .. } => None,
        }
    }
}

impl fmt::Display for ResourcePackError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io { path, source } => {
                write!(
                    formatter,
                    "resource pack I/O at {}: {source}",
                    path.display()
                )
            }
            Self::DirectoryMissing { path } => write!(
                formatter,
                "resource pack directory {} does not exist",
                path.display()
            ),
            Self::NotADirectory { path } => {
                write!(formatter, "{} is not a directory", path.display())
            }
            Self::ManifestMissing { path } => write!(
                formatter,
                "no {RESOURCE_PACK_MANIFEST_FILE} in {}",
                path.display()
            ),
            Self::ManifestTooLarge { path, bytes, limit } => write!(
                formatter,
                "resource pack manifest {} is {bytes} bytes; the limit is {limit}",
                path.display()
            ),
            Self::InvalidManifest { path, reason } => write!(
                formatter,
                "invalid resource pack manifest {}: {reason}",
                path.display()
            ),
            Self::DuplicateId { id } => write!(formatter, "duplicate resource pack id {id}"),
            Self::AssetMissing { pack, key, path } => write!(
                formatter,
                "resource pack {pack} override {key:?} points at missing asset {}",
                path.display()
            ),
            Self::AssetUnsafe {
                pack,
                key,
                path,
                reason,
            } => write!(
                formatter,
                "resource pack {pack} override {key:?} path {} {reason}",
                path.display()
            ),
        }
    }
}

impl Error for ResourcePackError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Self::Io { source, .. } => Some(source),
            _ => None,
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct ResourcePackManifest {
    format_version: u32,
    id: String,
    version: String,
    namespace: String,
    name: String,
    overrides: Overrides,
}

/// Override map with explicit duplicate-key rejection.
///
/// `serde_json` normally lets the last duplicate object key win. Resource-pack
/// manifests are small and authored by hand, so a repeated key is a mistake
/// worth reporting instead of silently collapsing.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Overrides(BTreeMap<String, String>);

impl<'de> Deserialize<'de> for Overrides {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        struct OverridesVisitor;

        impl<'de> Visitor<'de> for OverridesVisitor {
            type Value = Overrides;

            fn expecting(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
                formatter.write_str("an object of logical keys to asset paths")
            }

            fn visit_map<A>(self, mut map: A) -> Result<Self::Value, A::Error>
            where
                A: MapAccess<'de>,
            {
                let mut overrides = BTreeMap::new();
                while let Some((key, value)) = map.next_entry::<String, String>()? {
                    if overrides.insert(key.clone(), value).is_some() {
                        return Err(de::Error::custom(format!("duplicate override key {key:?}")));
                    }
                }
                Ok(Overrides(overrides))
            }
        }

        deserializer.deserialize_map(OverridesVisitor)
    }
}

fn load_pack(dir: &Path) -> Result<ResourcePack, ResourcePackError> {
    let manifest_path = dir.join(RESOURCE_PACK_MANIFEST_FILE);
    let metadata = fs::metadata(&manifest_path).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            ResourcePackError::ManifestMissing {
                path: dir.to_path_buf(),
            }
        } else {
            ResourcePackError::Io {
                path: manifest_path.clone(),
                source,
            }
        }
    })?;
    if !metadata.is_file() {
        return Err(ResourcePackError::ManifestMissing {
            path: dir.to_path_buf(),
        });
    }

    let bytes =
        match read_capped(&manifest_path, MAX_RESOURCE_PACK_MANIFEST_BYTES).map_err(|source| {
            ResourcePackError::Io {
                path: manifest_path.clone(),
                source,
            }
        })? {
            BoundedRead::Within(bytes) => bytes,
            BoundedRead::TooLarge { bytes } => {
                return Err(ResourcePackError::ManifestTooLarge {
                    path: manifest_path,
                    bytes,
                    limit: MAX_RESOURCE_PACK_MANIFEST_BYTES,
                });
            }
        };
    let json = String::from_utf8(bytes).map_err(|_| ResourcePackError::InvalidManifest {
        path: dir.to_path_buf(),
        reason: format!("{RESOURCE_PACK_MANIFEST_FILE} is not UTF-8"),
    })?;
    let manifest: ResourcePackManifest =
        serde_json::from_str(&json).map_err(|source| ResourcePackError::InvalidManifest {
            path: dir.to_path_buf(),
            reason: format!("malformed JSON: {source}"),
        })?;

    let canonical_root = fs::canonicalize(dir).map_err(|source| ResourcePackError::Io {
        path: dir.to_path_buf(),
        source,
    })?;
    from_manifest(manifest, dir, &canonical_root)
}

fn from_manifest(
    manifest: ResourcePackManifest,
    dir: &Path,
    canonical_root: &Path,
) -> Result<ResourcePack, ResourcePackError> {
    let invalid = |reason: String| ResourcePackError::InvalidManifest {
        path: dir.to_path_buf(),
        reason,
    };

    if manifest.format_version != MOD_FORMAT_VERSION {
        return Err(invalid(format!(
            "unsupported format_version {}; expected {MOD_FORMAT_VERSION}",
            manifest.format_version
        )));
    }
    if !is_valid_mod_id(&manifest.id) {
        return Err(invalid(format!(
            "pack id {:?} must match ^[a-z0-9_]+(:[a-z0-9_]+)?$",
            manifest.id
        )));
    }

    let expected_namespace = namespace_of(&manifest.id);
    if !is_valid_mod_id(&manifest.namespace) || manifest.namespace.contains(':') {
        return Err(invalid(format!(
            "namespace {:?} must be a bare namespace matching ^[a-z0-9_]+$",
            manifest.namespace
        )));
    }
    if manifest.namespace != expected_namespace {
        return Err(invalid(format!(
            "declared namespace {:?} does not match pack id namespace {:?}",
            manifest.namespace, expected_namespace
        )));
    }

    if !is_semver_like(&manifest.version) {
        return Err(invalid(format!(
            "version {:?} must be semver-like (MAJOR.MINOR.PATCH with an optional suffix)",
            manifest.version
        )));
    }
    if manifest.name.trim().is_empty() {
        return Err(invalid("name must not be empty".to_owned()));
    }
    if manifest.overrides.0.is_empty() {
        return Err(invalid("overrides must not be empty".to_owned()));
    }
    if manifest.overrides.0.len() > MAX_RESOURCE_OVERRIDES {
        return Err(invalid(format!(
            "overrides has {} entries; the limit is {MAX_RESOURCE_OVERRIDES}",
            manifest.overrides.0.len()
        )));
    }

    let mut overrides = BTreeMap::new();
    for (key, value) in &manifest.overrides.0 {
        if let Err(reason) = validate_logical_key(key) {
            return Err(invalid(format!("override key {key:?} {reason}")));
        }
        let resolved = resolve_asset(&manifest.id, key, dir, canonical_root, value)?;
        overrides.insert(key.clone(), resolved);
    }

    Ok(ResourcePack {
        id: manifest.id,
        version: manifest.version,
        namespace: manifest.namespace,
        name: manifest.name,
        path: dir.to_path_buf(),
        overrides,
    })
}

fn resolve_asset(
    pack: &str,
    key: &str,
    dir: &Path,
    canonical_root: &Path,
    value: &str,
) -> Result<PathBuf, ResourcePackError> {
    if let Err(reason) = validate_relative_asset_path(value) {
        return Err(ResourcePackError::AssetUnsafe {
            pack: pack.to_owned(),
            key: key.to_owned(),
            path: PathBuf::from(value),
            reason,
        });
    }

    let joined = dir.join(value);
    let metadata = fs::metadata(&joined).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            ResourcePackError::AssetMissing {
                pack: pack.to_owned(),
                key: key.to_owned(),
                path: joined.clone(),
            }
        } else {
            ResourcePackError::Io {
                path: joined.clone(),
                source,
            }
        }
    })?;
    if !metadata.is_file() {
        return Err(ResourcePackError::AssetMissing {
            pack: pack.to_owned(),
            key: key.to_owned(),
            path: joined,
        });
    }

    let canonical = fs::canonicalize(&joined).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            ResourcePackError::AssetMissing {
                pack: pack.to_owned(),
                key: key.to_owned(),
                path: joined.clone(),
            }
        } else {
            ResourcePackError::Io {
                path: joined.clone(),
                source,
            }
        }
    })?;
    if !canonical.starts_with(canonical_root) {
        return Err(ResourcePackError::AssetUnsafe {
            pack: pack.to_owned(),
            key: key.to_owned(),
            path: joined,
            reason: "resolves outside the pack root",
        });
    }
    Ok(canonical)
}

fn validate_pack(pack: &ResourcePack) -> Result<(), ResourcePackError> {
    let invalid = |reason: String| ResourcePackError::InvalidManifest {
        path: pack.path.clone(),
        reason,
    };

    if !is_valid_mod_id(&pack.id) {
        return Err(invalid(format!("pack id {:?} is invalid", pack.id)));
    }
    let expected_namespace = namespace_of(&pack.id);
    if !is_valid_mod_id(&pack.namespace) || pack.namespace.contains(':') {
        return Err(invalid(format!(
            "namespace {:?} is not a bare namespace",
            pack.namespace
        )));
    }
    if pack.namespace != expected_namespace {
        return Err(invalid(format!(
            "namespace {:?} does not match id namespace {:?}",
            pack.namespace, expected_namespace
        )));
    }
    if !is_semver_like(&pack.version) {
        return Err(invalid(format!(
            "version {:?} is not semver-like",
            pack.version
        )));
    }
    if pack.name.trim().is_empty() {
        return Err(invalid("name must not be empty".to_owned()));
    }
    if pack.overrides.is_empty() {
        return Err(invalid("overrides must not be empty".to_owned()));
    }
    if pack.overrides.len() > MAX_RESOURCE_OVERRIDES {
        return Err(invalid(format!(
            "overrides has {} entries; the limit is {MAX_RESOURCE_OVERRIDES}",
            pack.overrides.len()
        )));
    }
    for key in pack.overrides.keys() {
        if let Err(reason) = validate_logical_key(key) {
            return Err(invalid(format!("override key {key:?} {reason}")));
        }
    }
    Ok(())
}

/// Namespace of a pack ID, split at the first `:`.
fn namespace_of(id: &str) -> &str {
    id.split_once(':').map_or(id, |(namespace, _)| namespace)
}

/// Validate a logical presentation key such as `ui/icon_roof`.
fn validate_logical_key(key: &str) -> Result<(), &'static str> {
    if key.is_empty() {
        return Err("must not be empty");
    }
    if key.starts_with('/') {
        return Err("must be relative");
    }
    if key.contains('\\') {
        return Err("must use '/' separators");
    }
    if key.contains(':') {
        return Err("must not contain ':'");
    }
    for component in key.split('/') {
        if component.is_empty() {
            return Err("must not contain empty components");
        }
        if defines_traversal(component) {
            return Err("must not contain '.' or '..' components");
        }
        if !is_asset_component(component) {
            return Err("must use ASCII letters, digits, '_', '-', and '.'");
        }
    }
    Ok(())
}

/// Validate a manifest override path before touching the filesystem.
fn validate_relative_asset_path(value: &str) -> Result<(), &'static str> {
    if value.is_empty() {
        return Err("must not be empty");
    }
    if value.starts_with('/') {
        return Err("must be relative");
    }
    if value.contains('\\') {
        return Err("must use '/' separators");
    }
    if value.contains(':') {
        return Err("must not contain ':'");
    }
    for component in value.split('/') {
        if component.is_empty() {
            return Err("must not contain empty components");
        }
        if defines_traversal(component) {
            return Err("must not contain '.' or '..' components");
        }
        if !is_asset_component(component) {
            return Err("must use ASCII letters, digits, '_', '-', and '.'");
        }
    }
    Ok(())
}

/// Validate a stack path: absolute paths are already resolved, relative paths
/// get the manifest-path rules.
fn validate_stack_path(value: &Path) -> Result<(), &'static str> {
    if value.as_os_str().is_empty() {
        return Err("must not be empty");
    }
    if value.is_absolute() {
        for component in value.components() {
            match component {
                Component::ParentDir => return Err("must not contain '..'"),
                Component::CurDir => return Err("must not contain '.' components"),
                _ => {}
            }
        }
        return Ok(());
    }
    let Some(text) = value.to_str() else {
        return Err("must be valid UTF-8");
    };
    validate_relative_asset_path(text)
}

fn defines_traversal(component: &str) -> bool {
    component == "." || component == ".."
}

fn is_asset_component(component: &str) -> bool {
    let mut bytes = component.bytes();
    let Some(first) = bytes.next() else {
        return false;
    };
    (first.is_ascii_alphanumeric() || matches!(first, b'_' | b'-'))
        && bytes.all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-' | b'.'))
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicU64, Ordering};

    use serde_json::{json, Value};

    use super::*;

    static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

    struct TestDir {
        path: PathBuf,
    }

    impl TestDir {
        fn new(label: &str) -> Self {
            let unique = NEXT_DIR.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-resource-pack-{}-{unique}-{label}",
                std::process::id()
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("test directory");
            Self { path }
        }

        fn path(&self) -> &Path {
            &self.path
        }

        fn pack_dir(&self, dir: &str) -> PathBuf {
            let pack_dir = self.path.join(dir);
            fs::create_dir_all(&pack_dir).expect("pack directory");
            pack_dir
        }

        fn write_manifest(&self, dir: &str, manifest: &Value) -> PathBuf {
            let pack_dir = self.pack_dir(dir);
            fs::write(
                pack_dir.join(RESOURCE_PACK_MANIFEST_FILE),
                manifest.to_string(),
            )
            .expect("manifest write");
            pack_dir
        }

        fn write_pack(
            &self,
            dir: &str,
            id: &str,
            version: &str,
            name: &str,
            overrides: &[(&str, &str)],
        ) -> PathBuf {
            let namespace = namespace_of(id);
            let manifest = json!({
                "format_version": 1,
                "id": id,
                "version": version,
                "namespace": namespace,
                "name": name,
                "overrides": overrides
                    .iter()
                    .copied()
                    .collect::<BTreeMap<&str, &str>>(),
            });
            let pack_dir = self.write_manifest(dir, &manifest);
            for (_, asset) in overrides {
                self.write_asset(dir, asset);
            }
            pack_dir
        }

        fn write_asset(&self, dir: &str, asset: &str) {
            let path = self.path.join(dir).join(asset);
            if let Some(parent) = path.parent() {
                fs::create_dir_all(parent).expect("asset directory");
            }
            fs::write(path, b"asset").expect("asset write");
        }
    }

    impl Drop for TestDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.path);
        }
    }

    fn pack(id: &str, overrides: &[(&str, &str)]) -> ResourcePack {
        ResourcePack {
            id: id.to_owned(),
            version: "1.0.0".to_owned(),
            namespace: namespace_of(id).to_owned(),
            name: "Test Pack".to_owned(),
            path: PathBuf::from("packs").join(id.replace(':', "_")),
            overrides: overrides
                .iter()
                .map(|(key, value)| ((*key).to_owned(), PathBuf::from(value)))
                .collect(),
        }
    }

    fn write_raw_manifest(dir: &TestDir, pack: &str, json: &str) {
        let pack_dir = dir.pack_dir(pack);
        fs::write(pack_dir.join(RESOURCE_PACK_MANIFEST_FILE), json).expect("manifest write");
    }

    #[test]
    fn discovery_loads_sorted_packs_and_resolves_assets() {
        let dir = TestDir::new("discover");
        fs::write(dir.path().join("notes.txt"), "not a pack").expect("stray file");
        dir.write_pack(
            "zeta",
            "zeta:ui",
            "1.0.0",
            "Zeta UI",
            &[("ui/icon_roof", "textures/roof.png")],
        );
        let copper = dir.write_pack(
            "alpha",
            "copper:ui",
            "0.1.0",
            "Copper UI",
            &[
                ("ui/icon_roof", "textures/roof.png"),
                ("audio/click", "audio/click.ogg"),
            ],
        );

        let packs = discover_resource_packs(dir.path()).expect("discovery");
        let ids: Vec<&str> = packs.iter().map(|pack| pack.id.as_str()).collect();
        assert_eq!(ids, ["copper:ui", "zeta:ui"]);
        assert_eq!(packs[0].version, "0.1.0");
        assert_eq!(packs[0].namespace, "copper");
        assert_eq!(packs[0].name, "Copper UI");
        assert_eq!(packs[0].path, copper);
        assert_eq!(
            packs[0].overrides["ui/icon_roof"],
            fs::canonicalize(copper.join("textures/roof.png")).expect("asset canonical")
        );
        assert!(packs[0].overrides["ui/icon_roof"].is_absolute());
        assert_eq!(packs[0].overrides.len(), 2);
    }

    #[test]
    fn unsafe_paths_are_rejected() {
        let dir = TestDir::new("unsafe");
        for (index, asset) in ["/etc/passwd", "../escape.png", "textures/../../escape.png"]
            .into_iter()
            .enumerate()
        {
            let name = format!("pack{index}");
            let manifest = json!({
                "format_version": 1,
                "id": "copper:ui",
                "version": "1.0.0",
                "namespace": "copper",
                "name": "Copper UI",
                "overrides": {"ui/icon_roof": asset},
            });
            dir.write_manifest(&name, &manifest);
            let error = discover_resource_packs(dir.path()).expect_err(asset);
            assert_eq!(error.code(), "resource.asset_unsafe", "{asset}");
            assert!(
                matches!(error, ResourcePackError::AssetUnsafe { ref key, .. } if key == "ui/icon_roof")
            );
            fs::remove_dir_all(dir.path().join(&name)).expect("cleanup");
        }

        write_raw_manifest(
            &dir,
            "empty",
            r#"{"format_version":1,"id":"copper:ui","version":"1.0.0","namespace":"copper","name":"Copper UI","overrides":{"ui/icon_roof":"textures//roof.png"}}"#,
        );
        let error = discover_resource_packs(dir.path()).expect_err("empty component");
        assert_eq!(error.code(), "resource.asset_unsafe");
    }

    #[cfg(unix)]
    #[test]
    fn symlink_escapes_are_rejected() {
        use std::os::unix::fs::symlink;

        let dir = TestDir::new("symlink");
        let outside = dir.path().join("outside.png");
        fs::write(&outside, b"outside").expect("outside asset");
        let pack_dir = dir.pack_dir("copper");
        fs::create_dir_all(pack_dir.join("textures")).expect("textures dir");
        symlink(&outside, pack_dir.join("textures/roof.png")).expect("symlink");
        let manifest = json!({
            "format_version": 1,
            "id": "copper:ui",
            "version": "1.0.0",
            "namespace": "copper",
            "name": "Copper UI",
            "overrides": {"ui/icon_roof": "textures/roof.png"},
        });
        fs::write(
            pack_dir.join(RESOURCE_PACK_MANIFEST_FILE),
            manifest.to_string(),
        )
        .expect("manifest");

        let error = discover_resource_packs(dir.path()).expect_err("symlink escape");
        assert_eq!(error.code(), "resource.asset_unsafe");
        assert!(error.to_string().contains("outside the pack root"));
    }

    #[test]
    fn missing_asset_is_reported() {
        let dir = TestDir::new("missing-asset");
        let pack_dir = dir.write_pack(
            "copper",
            "copper:ui",
            "1.0.0",
            "Copper UI",
            &[("ui/icon_roof", "textures/roof.png")],
        );
        fs::remove_file(pack_dir.join("textures/roof.png")).expect("remove asset");

        let error = discover_resource_packs(dir.path()).expect_err("missing asset");
        assert_eq!(error.code(), "resource.asset_missing");
        assert!(matches!(
            error,
            ResourcePackError::AssetMissing { ref pack, ref key, .. }
                if pack == "copper:ui" && key == "ui/icon_roof"
        ));
    }

    #[test]
    fn missing_manifest_and_root_are_reported() {
        let dir = TestDir::new("missing-manifest");
        fs::create_dir_all(dir.path().join("empty")).expect("empty pack");
        let error = discover_resource_packs(dir.path()).expect_err("missing manifest");
        assert_eq!(error.code(), "resource.manifest_missing");

        let error = discover_resource_packs(&dir.path().join("nope")).expect_err("missing root");
        assert_eq!(error.code(), "resource.directory_missing");

        let file = dir.path().join("file.txt");
        fs::write(&file, "x").expect("file");
        let error = discover_resource_packs(&file).expect_err("not a directory");
        assert_eq!(error.code(), "resource.io");
    }

    #[test]
    fn oversized_manifest_is_rejected_without_buffering() {
        let dir = TestDir::new("oversized-manifest");
        let pack_dir = dir.pack_dir("copper");
        let manifest_path = pack_dir.join(RESOURCE_PACK_MANIFEST_FILE);
        let file = fs::File::create(&manifest_path).expect("manifest");
        file.set_len(MAX_RESOURCE_PACK_MANIFEST_BYTES + 1)
            .expect("sparse manifest");
        drop(file);

        let error = discover_resource_packs(dir.path()).expect_err("oversized manifest");
        assert_eq!(error.code(), "resource.manifest_too_large");
        assert!(error.to_string().contains("resource_pack.json"));
        match error {
            ResourcePackError::ManifestTooLarge { path, bytes, limit } => {
                assert_eq!(path, manifest_path);
                assert_eq!(bytes, MAX_RESOURCE_PACK_MANIFEST_BYTES + 1);
                assert_eq!(limit, MAX_RESOURCE_PACK_MANIFEST_BYTES);
            }
            other => panic!("expected manifest too large, got {other}"),
        }
    }

    #[test]
    fn duplicate_pack_ids_are_rejected() {
        let dir = TestDir::new("duplicate");
        dir.write_pack(
            "one",
            "copper:ui",
            "1.0.0",
            "Copper UI",
            &[("ui/icon_roof", "a.png")],
        );
        dir.write_pack(
            "two",
            "copper:ui",
            "2.0.0",
            "Copper UI",
            &[("ui/icon_roof", "b.png")],
        );

        let error = discover_resource_packs(dir.path()).expect_err("duplicate id");
        assert_eq!(error.code(), "resource.duplicate_id");

        let error = resolve_resource_stack(&[
            pack("copper:ui", &[("ui/icon_roof", "a.png")]),
            pack("copper:ui", &[("ui/icon_roof", "b.png")]),
        ])
        .expect_err("duplicate id in stack");
        assert_eq!(error.code(), "resource.duplicate_id");
    }

    #[test]
    fn last_pack_wins_and_all_suppliers_are_listed() {
        let stack = resolve_resource_stack(&[
            pack("alpha:ui", &[("ui/icon_roof", "textures/roof.png")]),
            pack(
                "bravo:ui",
                &[
                    ("ui/icon_roof", "textures/roof.png"),
                    ("audio/click", "audio/click.ogg"),
                ],
            ),
            pack("charlie:ui", &[("ui/icon_roof", "textures/roof.png")]),
        ])
        .expect("stack resolves");

        assert_eq!(stack.effective["ui/icon_roof"].pack_id, "charlie:ui");
        assert_eq!(
            stack.effective["ui/icon_roof"].path,
            PathBuf::from("packs/charlie_ui/textures/roof.png")
        );
        assert_eq!(
            stack.winners["ui/icon_roof"],
            ["alpha:ui", "bravo:ui", "charlie:ui"]
        );
        assert_eq!(stack.winners["audio/click"], ["bravo:ui"]);
        assert_eq!(stack.effective.len(), 2);
    }

    #[test]
    fn stack_is_deterministic_independent_of_input_order() {
        let packs = [
            pack("gamma:ui", &[("ui/icon_roof", "gamma.png")]),
            pack(
                "alpha:ui",
                &[("ui/icon_roof", "alpha.png"), ("audio/click", "click.ogg")],
            ),
            pack("beta:ui", &[("ui/icon_roof", "beta.png")]),
        ];
        let forward = resolve_resource_stack(&packs).expect("forward stack");
        let mut reversed = packs;
        reversed.reverse();
        let backward = resolve_resource_stack(&reversed).expect("backward stack");
        assert_eq!(forward, backward);
        assert_eq!(forward.effective["ui/icon_roof"].pack_id, "gamma:ui");
    }

    #[test]
    fn smoke_fixture_three_packs_discovers_and_stacks() {
        let dir = TestDir::new("smoke");
        dir.write_pack(
            "10-base",
            "alpha:base",
            "1.0.0",
            "Alpha Base",
            &[
                ("ui/icon_roof", "textures/roof.png"),
                ("audio/click", "audio/click.ogg"),
            ],
        );
        dir.write_pack(
            "20-theme",
            "bravo:theme",
            "0.2.0",
            "Bravo Theme",
            &[("ui/icon_roof", "textures/roof.png")],
        );
        dir.write_pack(
            "30-overlay",
            "charlie:overlay",
            "0.0.1",
            "Charlie Overlay",
            &[
                ("ui/icon_roof", "textures/roof.png"),
                ("ui/icon_font", "fonts/ui.ttf"),
            ],
        );

        let packs = discover_resource_packs(dir.path()).expect("three packs");
        assert_eq!(packs.len(), 3);
        let stack = resolve_resource_stack(&packs).expect("three-pack stack");
        assert_eq!(stack.effective.len(), 3);
        assert_eq!(stack.effective["ui/icon_roof"].pack_id, "charlie:overlay");
        assert_eq!(
            stack.winners["ui/icon_roof"],
            ["alpha:base", "bravo:theme", "charlie:overlay"]
        );
        assert_eq!(stack.winners["audio/click"], ["alpha:base"]);
        assert_eq!(stack.winners["ui/icon_font"], ["charlie:overlay"]);
        assert!(stack
            .effective
            .values()
            .all(|source| source.path.is_absolute()));
    }

    #[test]
    fn empty_and_oversized_override_maps_are_rejected() {
        let dir = TestDir::new("bounds");
        write_raw_manifest(
            &dir,
            "empty",
            r#"{"format_version":1,"id":"copper:ui","version":"1.0.0","namespace":"copper","name":"Copper UI","overrides":{}}"#,
        );
        let error = discover_resource_packs(dir.path()).expect_err("empty overrides");
        assert_eq!(error.code(), "resource.invalid_manifest");
        fs::remove_dir_all(dir.path().join("empty")).expect("cleanup");

        let mut overrides = serde_json::Map::new();
        for index in 0..=MAX_RESOURCE_OVERRIDES {
            overrides.insert(format!("ui/icon_{index}"), json!("textures/roof.png"));
        }
        let manifest = json!({
            "format_version": 1,
            "id": "copper:ui",
            "version": "1.0.0",
            "namespace": "copper",
            "name": "Copper UI",
            "overrides": overrides,
        });
        dir.write_manifest("large", &manifest);
        let error = discover_resource_packs(dir.path()).expect_err("too many overrides");
        assert_eq!(error.code(), "resource.invalid_manifest");
        assert!(error.to_string().contains("2048"));
    }

    #[test]
    fn duplicate_json_keys_are_rejected() {
        let dir = TestDir::new("duplicate-key");
        write_raw_manifest(
            &dir,
            "copper",
            r#"{"format_version":1,"id":"copper:ui","version":"1.0.0","namespace":"copper","name":"Copper UI","overrides":{"ui/icon_roof":"a.png","ui/icon_roof":"b.png"}}"#,
        );
        let error = discover_resource_packs(dir.path()).expect_err("duplicate key");
        assert_eq!(error.code(), "resource.invalid_manifest");
        assert!(error.to_string().contains("duplicate override key"));
    }

    #[test]
    fn manifest_validation_rejects_bad_fields() {
        let dir = TestDir::new("fields");
        let cases = [
            (
                "version",
                r#"{"format_version":1,"id":"copper:ui","version":"1.0","namespace":"copper","name":"Copper UI","overrides":{"ui/a":"a.png"}}"#,
            ),
            (
                "namespace",
                r#"{"format_version":1,"id":"copper:ui","version":"1.0.0","namespace":"other","name":"Copper UI","overrides":{"ui/a":"a.png"}}"#,
            ),
            (
                "name",
                r#"{"format_version":1,"id":"copper:ui","version":"1.0.0","namespace":"copper","name":"  ","overrides":{"ui/a":"a.png"}}"#,
            ),
            (
                "format",
                r#"{"format_version":2,"id":"copper:ui","version":"1.0.0","namespace":"copper","name":"Copper UI","overrides":{"ui/a":"a.png"}}"#,
            ),
            (
                "unknown",
                r#"{"format_version":1,"id":"copper:ui","version":"1.0.0","namespace":"copper","name":"Copper UI","overrides":{"ui/a":"a.png"},"shaders":[]}"#,
            ),
            (
                "key",
                r#"{"format_version":1,"id":"copper:ui","version":"1.0.0","namespace":"copper","name":"Copper UI","overrides":{"../a":"a.png"}}"#,
            ),
        ];
        for (label, raw) in cases {
            write_raw_manifest(&dir, label, raw);
            let error = discover_resource_packs(dir.path()).expect_err(label);
            assert_eq!(error.code(), "resource.invalid_manifest", "{label}");
            fs::remove_dir_all(dir.path().join(label)).expect("cleanup");
        }
    }

    #[test]
    fn stack_rejects_invalid_manually_built_packs() {
        let error = resolve_resource_stack(&[pack("copper:ui", &[])])
            .expect_err("empty overrides in stack");
        assert_eq!(error.code(), "resource.invalid_manifest");

        let error = resolve_resource_stack(&[pack("copper:ui", &[("ui/a", "../a.png")])])
            .expect_err("traversal in stack");
        assert_eq!(error.code(), "resource.asset_unsafe");

        let mut bad_namespace = pack("copper:ui", &[("ui/a", "a.png")]);
        bad_namespace.namespace = "other".to_owned();
        let error = resolve_resource_stack(&[bad_namespace]).expect_err("bad namespace");
        assert_eq!(error.code(), "resource.invalid_manifest");
    }

    #[test]
    fn absolute_asset_paths_need_not_be_ascii_identifier_components() {
        let dir = TestDir::new("spaces in root");
        dir.write_pack(
            "copper",
            "copper:ui",
            "1.0.0",
            "Copper UI",
            &[("ui/icon_roof", "textures/roof.png")],
        );
        let packs = discover_resource_packs(dir.path()).expect("discovery");
        let stack = resolve_resource_stack(&packs).expect("stack accepts absolute paths");
        assert!(stack.effective["ui/icon_roof"].path.is_absolute());
    }

    #[test]
    fn empty_directory_has_no_packs() {
        let dir = TestDir::new("empty-root");
        assert!(discover_resource_packs(dir.path())
            .expect("empty root")
            .is_empty());
        assert_eq!(
            resolve_resource_stack(&[]).expect("empty stack"),
            ResourceStack::default()
        );
    }

    #[test]
    fn error_codes_are_stable_and_namespaced() {
        let errors = [
            ResourcePackError::DirectoryMissing {
                path: PathBuf::from("missing"),
            },
            ResourcePackError::AssetMissing {
                pack: "copper:ui".to_owned(),
                key: "ui/a".to_owned(),
                path: PathBuf::from("a.png"),
            },
            ResourcePackError::AssetUnsafe {
                pack: "copper:ui".to_owned(),
                key: "ui/a".to_owned(),
                path: PathBuf::from("../a.png"),
                reason: "must not contain '.' or '..' components",
            },
        ];
        for error in errors {
            assert!(error.code().starts_with("resource."));
            assert!(!error.to_string().is_empty());
        }
    }
}
