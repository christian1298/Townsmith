//! Deterministic content-pack discovery and dependency resolution.
//!
//! Phase 7 starts the mod loader with the two steps that decide *which* packs
//! exist and *in what order* they load: [`discover_packs`] walks a mods
//! directory and parses each pack manifest, and [`resolve_load_order`] turns
//! the declared dependencies into a stable topological order.
//!
//! The module is engine-agnostic and reads only manifests. It does not open
//! content documents, merge registries, execute scripts, or touch Godot.
//!
//! # Loader v1 manifest
//!
//! A pack directory contains `mod.json`, or exactly one `*.mod.json` when
//! `mod.json` is absent. Loader v1 understands this reduced manifest:
//!
//! ```json
//! {
//!   "format_version": 1,
//!   "id": "example:core",
//!   "version": "1.0.0",
//!   "namespace": "example",
//!   "provides": ["example:api"],
//!   "requires": ["base:content@1.0.0"]
//! }
//! ```
//!
//! | Field | Required | Purpose |
//! |---|---|---|
//! | `format_version` | yes | Must be [`crate::manifest::MOD_FORMAT_VERSION`] |
//! | `id` | yes | Pack ID in the existing mod-ID grammar (`mymod` or `mymod:pack`) |
//! | `version` | yes | Semver-like pack version, compared exactly |
//! | `namespace` | no | Must equal the namespace derived from `id` when present |
//! | `provides` | no | Extra namespaced IDs this pack answers to |
//! | `requires` | no | Required IDs, optionally pinned as `id@version` |
//!
//! Unknown fields are rejected. A pack always provides its own `id`, so a bare
//! `requires: ["example:core"]` works without listing it in `provides`.
//! Requirements resolve against pack IDs first and then against `provides`
//! entries; a token may only be provided by one pack. Version pins use exact
//! equality; ranges are out of scope for v1. A requirement on the built-in
//! `base` namespace (`base`, `base:content`, optionally pinned) is a no-op:
//! the base registry is always present and is never a discovered pack.
//!
//! # Selection closure
//!
//! [`resolve_selection_closure`] turns a requested enabled list into the
//! transitive set of packs a session must load. Required packs are pulled in
//! automatically, the result is dependency-first, and a missing or
//! version-incompatible requirement fails with the same [`LoadError`] code that
//! names both the requiring pack and the missing/incorrect dependency.
//! [`verify_world_pack_identity`] applies the D-034 single-pack rule to that
//! closure: a world recorded with one pack is refused when the closure adds a
//! newly required pack, because the save cannot represent a multi-pack set.
//!
//! # Ordering
//!
//! Dependencies load before dependents. Among packs that are ready at the same
//! time, the smallest ID loads first, so the result does not depend on the
//! directory walk or the caller's slice order.
//!
//! # Scope
//!
//! Discovery and ordering only:
//!
//! - No registry merging, overrides, or load-order wins.
//! - No content-document validation; that stays in [`crate::pack`].
//! - No scripts, sandbox, ZIP/Workshop packaging, hot reload, save references,
//!   or mod-manager UI.
//! - No version ranges; the full §4 authoring fields (`name`, `game_version`,
//!   `content`, `permissions`) are not read by loader v1.
//!
//! # Example
//!
//! ```
//! use std::path::Path;
//!
//! use core_city::content_loader::{resolve_load_order, ContentPack};
//!
//! let core = ContentPack::from_json_str(
//!     r#"{"format_version":1,"id":"example:core","version":"1.0.0"}"#,
//!     Path::new("mods/core"),
//! )
//! .expect("valid core pack");
//! let pack = ContentPack::from_json_str(
//!     r#"{"format_version":1,"id":"sample:pack","version":"1.0.0",
//!         "requires":["example:core@1.0.0"]}"#,
//!     Path::new("mods/pack"),
//! )
//! .expect("valid dependent pack");
//!
//! let order = resolve_load_order(&[pack, core]).expect("resolvable");
//! assert_eq!(order, ["example:core", "sample:pack"]);
//! ```

use std::collections::{BTreeMap, BTreeSet};
use std::error::Error;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::Deserialize;

use crate::bounded_read::{read_capped, BoundedRead};
use crate::content_registry::is_valid_content_id;
use crate::manifest::{is_semver_like, is_valid_mod_id, MOD_FORMAT_VERSION};
use crate::pack::{MANIFEST_FILE_NAME, MAX_PACK_FILE_BYTES};

/// Repository-style manifest suffix accepted when `mod.json` is absent.
const NAMED_MANIFEST_SUFFIX: &str = ".mod.json";

/// Namespace reserved for the base game.
const BASE_NAMESPACE: &str = "base";

/// One discovered content pack and its declared dependency metadata.
///
/// Build one with [`Self::from_dir`] or [`Self::from_json_str`]. The fields are
/// public for inspection and comparison; use the constructors (or
/// [`resolve_load_order`]) rather than editing a pack into an inconsistent
/// state.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContentPack {
    /// Pack ID in the existing mod-ID grammar (`mymod` or `mymod:pack`).
    pub id: String,
    /// Semver-like pack version.
    pub version: String,
    /// Content namespace owned by this pack.
    pub namespace: String,
    /// Extra IDs this pack answers to, in declared order.
    pub provides: Vec<String>,
    /// Required IDs, optionally pinned as `id@version`, in declared order.
    pub requires: Vec<String>,
    /// Pack directory the manifest came from.
    pub path: PathBuf,
}

impl ContentPack {
    /// Parse and validate one loader manifest.
    ///
    /// `path` is the pack directory used in diagnostics and stored on the
    /// returned pack; it does not have to exist.
    ///
    /// # Errors
    ///
    /// Returns [`LoadError::InvalidManifest`] for malformed JSON, unknown
    /// fields, an unsupported format version, an invalid ID, version,
    /// namespace, provide, or requirement, or a duplicate entry.
    pub fn from_json_str(json: &str, path: &Path) -> Result<Self, LoadError> {
        let manifest: PackManifest =
            serde_json::from_str(json).map_err(|source| LoadError::InvalidManifest {
                path: path.to_path_buf(),
                reason: format!("malformed JSON: {source}"),
            })?;
        Self::from_manifest(manifest, path)
    }

    /// Load and validate one pack directory.
    ///
    /// The manifest is `<dir>/mod.json`, or exactly one `*.mod.json` when
    /// `mod.json` is absent. The manifest must be UTF-8 and at most
    /// [`MAX_PACK_FILE_BYTES`]. Only the manifest is read; content documents
    /// are not opened.
    ///
    /// # Errors
    ///
    /// Returns [`LoadError::DirectoryMissing`], [`LoadError::NotADirectory`],
    /// [`LoadError::ManifestMissing`], [`LoadError::AmbiguousManifest`],
    /// [`LoadError::NotAFile`], [`LoadError::NotUtf8`],
    /// [`LoadError::FileTooLarge`], or [`LoadError::Io`] for directory and
    /// file problems, and [`LoadError::InvalidManifest`] from
    /// [`Self::from_json_str`].
    pub fn from_dir(dir: &Path) -> Result<Self, LoadError> {
        let metadata = fs::metadata(dir).map_err(|source| {
            if source.kind() == io::ErrorKind::NotFound {
                LoadError::DirectoryMissing {
                    path: dir.to_path_buf(),
                }
            } else {
                LoadError::Io {
                    path: dir.to_path_buf(),
                    source,
                }
            }
        })?;
        if !metadata.is_dir() {
            return Err(LoadError::NotADirectory {
                path: dir.to_path_buf(),
            });
        }

        let manifest_path = find_manifest(dir)?;
        let bytes = match read_capped(&manifest_path, MAX_PACK_FILE_BYTES).map_err(|source| {
            LoadError::Io {
                path: manifest_path.clone(),
                source,
            }
        })? {
            BoundedRead::Within(bytes) => bytes,
            BoundedRead::TooLarge { bytes } => {
                return Err(LoadError::FileTooLarge {
                    path: manifest_path,
                    bytes,
                    limit: MAX_PACK_FILE_BYTES,
                });
            }
        };
        let json = String::from_utf8(bytes).map_err(|_| LoadError::NotUtf8 {
            path: manifest_path.clone(),
        })?;
        Self::from_json_str(&json, dir)
    }

    fn from_manifest(manifest: PackManifest, path: &Path) -> Result<Self, LoadError> {
        let invalid = |reason: String| LoadError::InvalidManifest {
            path: path.to_path_buf(),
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

        let namespace = namespace_of(&manifest.id).to_owned();
        if namespace == BASE_NAMESPACE {
            return Err(invalid(format!(
                "namespace {BASE_NAMESPACE:?} is reserved for the base game"
            )));
        }
        if let Some(declared) = &manifest.namespace {
            if !is_valid_content_id(declared) {
                return Err(invalid(format!(
                    "namespace {declared:?} is not a valid content ID"
                )));
            }
            if declared == BASE_NAMESPACE {
                return Err(invalid(format!(
                    "namespace {BASE_NAMESPACE:?} is reserved for the base game"
                )));
            }
            if declared != &namespace {
                return Err(invalid(format!(
                    "declared namespace {declared:?} does not match pack id namespace {namespace:?}"
                )));
            }
        }

        if !is_semver_like(&manifest.version) {
            return Err(invalid(format!(
                "version {:?} must be semver-like (MAJOR.MINOR.PATCH with an optional suffix)",
                manifest.version
            )));
        }

        let mut provided = BTreeSet::new();
        for id in &manifest.provides {
            if !is_valid_content_id(id) {
                return Err(invalid(format!(
                    "provided id {id:?} must match ^[a-z0-9_-]+(:[a-z0-9_-]+)?$"
                )));
            }
            if !provided.insert(id.as_str()) {
                return Err(invalid(format!("provided id {id:?} is listed twice")));
            }
        }

        let mut required = BTreeSet::new();
        for requirement in &manifest.requires {
            let (id, version) = parse_requirement(requirement).map_err(|reason| {
                invalid(format!("invalid requirement {requirement:?}: {reason}"))
            })?;
            if !required.insert(id) {
                return Err(invalid(format!(
                    "requirement {id:?} is listed more than once"
                )));
            }
            if let Some(version) = version {
                if !is_semver_like(version) {
                    return Err(invalid(format!(
                        "requirement {requirement:?} has an invalid version pin"
                    )));
                }
            }
        }

        Ok(Self {
            id: manifest.id,
            version: manifest.version,
            namespace,
            provides: manifest.provides,
            requires: manifest.requires,
            path: path.to_path_buf(),
        })
    }
}

/// One resolved enabled selection: the requested packs plus their transitive
/// requirements.
///
/// Build it with [`resolve_selection_closure`]. `order` is the subset of the
/// full load order that the selection needs, so dependencies always precede
/// dependents and ties keep the loader's ascending-ID rule.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SelectionClosure {
    /// Requested pack IDs that exist, in pack (discovered) order.
    pub enabled: Vec<String>,
    /// Every requested pack and transitive requirement, dependency-first.
    pub order: Vec<String>,
    /// Packs pulled in automatically because a requested pack requires them,
    /// in `order` order.
    pub added: Vec<String>,
}

impl SelectionClosure {
    /// Whether `id` is part of the resolved closure.
    #[must_use]
    pub fn contains(&self, id: &str) -> bool {
        self.order.iter().any(|entry| entry == id)
    }

    /// Whether enabling the selection pulled in at least one required pack.
    #[must_use]
    pub fn changed(&self) -> bool {
        !self.added.is_empty()
    }
}

/// Discover every pack directory directly under `dir`.
///
/// Entries are read in sorted path order. Files and other non-directories are
/// skipped. Every child directory must contain a manifest; a missing or
/// malformed manifest fails discovery with that pack's path in the error. The
/// returned packs are sorted by ID and then path, so callers see the same list
/// for the same directory on every run.
///
/// # Errors
///
/// Returns [`LoadError::DirectoryMissing`], [`LoadError::NotADirectory`], or
/// [`LoadError::Io`] for the root, and every error from
/// [`ContentPack::from_dir`] for a child pack.
pub fn discover_packs(dir: &Path) -> Result<Vec<ContentPack>, LoadError> {
    let metadata = fs::metadata(dir).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            LoadError::DirectoryMissing {
                path: dir.to_path_buf(),
            }
        } else {
            LoadError::Io {
                path: dir.to_path_buf(),
                source,
            }
        }
    })?;
    if !metadata.is_dir() {
        return Err(LoadError::NotADirectory {
            path: dir.to_path_buf(),
        });
    }

    let entries = fs::read_dir(dir).map_err(|source| LoadError::Io {
        path: dir.to_path_buf(),
        source,
    })?;
    let mut pack_dirs = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|source| LoadError::Io {
            path: dir.to_path_buf(),
            source,
        })?;
        let path = entry.path();
        let metadata = fs::metadata(&path).map_err(|source| LoadError::Io {
            path: path.clone(),
            source,
        })?;
        if metadata.is_dir() {
            pack_dirs.push(path);
        }
    }
    pack_dirs.sort();

    let mut packs = Vec::with_capacity(pack_dirs.len());
    for pack_dir in pack_dirs {
        packs.push(ContentPack::from_dir(&pack_dir)?);
    }
    packs.sort_by(|left, right| {
        left.id
            .cmp(&right.id)
            .then_with(|| left.path.cmp(&right.path))
    });
    Ok(packs)
}

/// Resolve a stable load order from declared requirements.
///
/// The returned IDs list every pack once, dependencies before dependents.
/// Ready packs are processed by ascending ID, so ties do not depend on the
/// input order. A pack's own ID and its `provides` entries both satisfy
/// requirements; a token provided by more than one pack is a conflict.
///
/// # Errors
///
/// Returns [`LoadError::DuplicateId`] for a repeated pack ID or a token
/// provided by two packs, [`LoadError::DuplicateNamespace`] when two packs own
/// the same namespace, [`LoadError::DependencyMissing`] when no pack answers a
/// requirement, [`LoadError::DependencyVersion`] when an exact version pin does
/// not match the provider, [`LoadError::DependencyCycle`] for a cycle, and
/// [`LoadError::InvalidManifest`] if a manually constructed pack has an
/// unparsable requirement.
pub fn resolve_load_order(packs: &[ContentPack]) -> Result<Vec<String>, LoadError> {
    let mut ordered: Vec<&ContentPack> = packs.iter().collect();
    ordered.sort_by(|left, right| {
        left.id
            .cmp(&right.id)
            .then_with(|| left.path.cmp(&right.path))
    });

    for pair in ordered.windows(2) {
        if pair[0].id == pair[1].id {
            return Err(LoadError::DuplicateId {
                id: pair[0].id.clone(),
            });
        }
    }

    let mut namespaces: BTreeMap<&str, &str> = BTreeMap::new();
    for pack in &ordered {
        if namespaces
            .insert(pack.namespace.as_str(), pack.id.as_str())
            .is_some()
        {
            return Err(LoadError::DuplicateNamespace {
                namespace: pack.namespace.clone(),
            });
        }
    }

    let mut providers: BTreeMap<&str, &ContentPack> = BTreeMap::new();
    for pack in &ordered {
        let tokens =
            std::iter::once(pack.id.as_str()).chain(pack.provides.iter().map(String::as_str));
        for token in tokens {
            match providers.get(token) {
                Some(existing) if existing.id != pack.id => {
                    return Err(LoadError::DuplicateId {
                        id: token.to_owned(),
                    });
                }
                Some(_) => {}
                None => {
                    providers.insert(token, pack);
                }
            }
        }
    }

    let mut dependencies: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
    let mut dependents: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
    for pack in &ordered {
        let mut required = BTreeSet::new();
        for requirement in &pack.requires {
            let (dependency, version) =
                parse_requirement(requirement).map_err(|reason| LoadError::InvalidManifest {
                    path: pack.path.clone(),
                    reason: format!("invalid requirement {requirement:?}: {reason}"),
                })?;
            // `base` is always present and is not a discovered pack. A pinned
            // base requirement is still a no-op: the game version is not a
            // pack version.
            if is_base_requirement(dependency) {
                continue;
            }
            let Some(provider) = providers.get(dependency) else {
                return Err(LoadError::DependencyMissing {
                    pack: pack.id.clone(),
                    dependency: dependency.to_owned(),
                });
            };
            if let Some(required_version) = version {
                if provider.version != required_version {
                    return Err(LoadError::DependencyVersion {
                        pack: pack.id.clone(),
                        dependency: dependency.to_owned(),
                        required: required_version.to_owned(),
                        found: provider.version.clone(),
                    });
                }
            }
            required.insert(provider.id.as_str());
        }
        for dependency in &required {
            dependents
                .entry(dependency)
                .or_default()
                .insert(pack.id.as_str());
        }
        dependencies.insert(pack.id.as_str(), required);
    }

    let mut in_degree: BTreeMap<&str, usize> = ordered
        .iter()
        .map(|pack| {
            let degree = dependencies.get(pack.id.as_str()).map_or(0, BTreeSet::len);
            (pack.id.as_str(), degree)
        })
        .collect();
    let mut ready: BTreeSet<&str> = in_degree
        .iter()
        .filter(|(_, degree)| **degree == 0)
        .map(|(id, _)| *id)
        .collect();
    let mut order = Vec::with_capacity(ordered.len());

    while let Some(id) = ready.pop_first() {
        order.push(id.to_owned());
        if let Some(set) = dependents.get(id) {
            for &dependent in set {
                if let Some(degree) = in_degree.get_mut(dependent) {
                    *degree = degree.saturating_sub(1);
                    if *degree == 0 {
                        ready.insert(dependent);
                    }
                }
            }
        }
    }

    if order.len() == ordered.len() {
        return Ok(order);
    }

    let loaded: BTreeSet<&str> = order.iter().map(String::as_str).collect();
    let remaining: BTreeSet<&str> = ordered
        .iter()
        .map(|pack| pack.id.as_str())
        .filter(|id| !loaded.contains(id))
        .collect();
    let mut cycle = Vec::new();
    if let Some(start) = remaining.iter().next().copied() {
        let mut stack: Vec<&str> = Vec::new();
        let mut positions: BTreeMap<&str, usize> = BTreeMap::new();
        let mut node = start;
        loop {
            if let Some(&position) = positions.get(node) {
                cycle.extend(stack[position..].iter().map(|id| (*id).to_owned()));
                cycle.push(node.to_owned());
                break;
            }
            positions.insert(node, stack.len());
            stack.push(node);

            let mut next = None;
            if let Some(set) = dependencies.get(node) {
                for dependency in set {
                    if remaining.contains(dependency) {
                        next = Some(*dependency);
                        break;
                    }
                }
            }
            let Some(next) = next else {
                cycle.push(node.to_owned());
                cycle.push(node.to_owned());
                break;
            };
            node = next;
        }
    }
    Err(LoadError::DependencyCycle { cycle })
}

/// Resolve the transitive closure of a requested enabled selection.
///
/// The whole pack set is validated first with [`resolve_load_order`], so
/// duplicate IDs/providers, duplicate namespaces, missing or version-incompatible
/// requirements anywhere in the set, and cycles keep their existing
/// [`LoadError`] codes. The closure then walks only what the requested packs
/// reach: requirements pull their provider in, and base requirements are
/// skipped as always-present. IDs in `enabled` that are not in `packs` are
/// ignored; callers that need a warning should sanitize first.
///
/// `enabled` is returned in pack (discovered) order. `order` is dependency-first
/// and deterministic, using the same ascending-ID tie-break as the loader.
///
/// # Errors
///
/// Returns every [`LoadError`] from [`resolve_load_order`]. A requirement with
/// no provider stays [`LoadError::DependencyMissing`] and a mismatched pin stays
/// [`LoadError::DependencyVersion`]; both name the requiring pack and the
/// dependency.
pub fn resolve_selection_closure(
    packs: &[ContentPack],
    enabled: &[String],
) -> Result<SelectionClosure, LoadError> {
    let order = resolve_load_order(packs)?;

    let by_id: BTreeMap<&str, &ContentPack> =
        packs.iter().map(|pack| (pack.id.as_str(), pack)).collect();
    let mut providers: BTreeMap<&str, &str> = BTreeMap::new();
    for pack in packs {
        providers.insert(pack.id.as_str(), pack.id.as_str());
        for provided in &pack.provides {
            providers.insert(provided.as_str(), pack.id.as_str());
        }
    }

    let requested: BTreeSet<&str> = enabled
        .iter()
        .map(String::as_str)
        .filter(|id| by_id.contains_key(id))
        .collect();
    let enabled_order: Vec<String> = order
        .iter()
        .filter(|id| requested.contains(id.as_str()))
        .cloned()
        .collect();

    let mut closure: BTreeSet<&str> = BTreeSet::new();
    let mut pending: Vec<&str> = enabled_order.iter().map(String::as_str).collect();
    while let Some(id) = pending.pop() {
        if !closure.insert(id) {
            continue;
        }
        let Some(pack) = by_id.get(id) else {
            continue;
        };
        for requirement in &pack.requires {
            // `resolve_load_order` already validated every requirement, so a
            // parse failure here cannot happen for a set that reached this
            // point. Treat it as impossible rather than panicking.
            let Ok((dependency, _version)) = parse_requirement(requirement) else {
                continue;
            };
            if is_base_requirement(dependency) {
                continue;
            }
            if let Some(provider) = providers.get(dependency) {
                pending.push(provider);
            }
        }
    }

    let closure_order: Vec<String> = order
        .iter()
        .filter(|id| closure.contains(id.as_str()))
        .cloned()
        .collect();
    let added: Vec<String> = closure_order
        .iter()
        .filter(|id| !requested.contains(id.as_str()))
        .cloned()
        .collect();

    Ok(SelectionClosure {
        enabled: enabled_order,
        order: closure_order,
        added,
    })
}

/// Stable refusal from comparing a D-034 world identity with a selection.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SelectionIdentityError {
    /// Existing identity code: `content_pack_missing` or
    /// `content_pack_mismatch`.
    pub code: &'static str,
    /// Pack recorded in the world save.
    pub pack: String,
    /// Packs enabled by the selection but not recorded by the world.
    pub extra: Vec<String>,
    /// Human-readable detail naming the recorded pack and any extra pack.
    pub message: String,
}

impl fmt::Display for SelectionIdentityError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.message)
    }
}

impl Error for SelectionIdentityError {}

/// Check a D-034 world's single recorded pack against a resolved closure.
///
/// D-034 stores at most one pack identity. `recorded = None` is a base-only
/// world and stays additive: any selection matches. When a pack is recorded, it
/// must be in the closure and the closure must not add another pack. A newly
/// required pack therefore refuses the load with the existing
/// `content_pack_mismatch` code instead of silently growing the world's pack
/// set; a disabled recorded pack stays `content_pack_missing`. The save format
/// is not changed.
///
/// # Errors
///
/// Returns [`SelectionIdentityError`] for a missing recorded pack or an extra
/// closure pack.
pub fn verify_world_pack_identity(
    recorded: Option<&str>,
    closure: &[String],
) -> Result<(), SelectionIdentityError> {
    let Some(recorded) = recorded else {
        return Ok(());
    };
    if !closure.iter().any(|id| id == recorded) {
        return Err(SelectionIdentityError {
            code: "content_pack_missing",
            pack: recorded.to_owned(),
            extra: Vec::new(),
            message: format!("this world requires pack {recorded}, which is not enabled"),
        });
    }
    let extra: Vec<String> = closure
        .iter()
        .filter(|id| id.as_str() != recorded)
        .cloned()
        .collect();
    if extra.is_empty() {
        return Ok(());
    }
    Err(SelectionIdentityError {
        code: "content_pack_mismatch",
        pack: recorded.to_owned(),
        extra: extra.clone(),
        message: format!(
            "this world records only pack {recorded} but the resolved selection also enables {}",
            extra.join(", ")
        ),
    })
}

/// Stable failures from discovery and load-order resolution.
#[derive(Debug)]
pub enum LoadError {
    /// A filesystem operation failed.
    Io {
        /// Path involved in the failure.
        path: PathBuf,
        /// Underlying error.
        source: io::Error,
    },
    /// The requested pack or mods directory does not exist.
    DirectoryMissing {
        /// Missing path.
        path: PathBuf,
    },
    /// A path exists but is not a directory.
    NotADirectory {
        /// Rejected path.
        path: PathBuf,
    },
    /// A pack directory has no `mod.json` or `*.mod.json`.
    ManifestMissing {
        /// Pack directory.
        path: PathBuf,
    },
    /// A pack directory has more than one `*.mod.json` and no `mod.json`.
    AmbiguousManifest {
        /// Pack directory.
        path: PathBuf,
        /// Names of the competing manifests, sorted.
        manifests: Vec<String>,
    },
    /// A manifest path exists but is not a regular file.
    NotAFile {
        /// Rejected path.
        path: PathBuf,
    },
    /// A manifest is not valid UTF-8.
    NotUtf8 {
        /// Manifest path.
        path: PathBuf,
    },
    /// A manifest exceeds [`MAX_PACK_FILE_BYTES`].
    FileTooLarge {
        /// Manifest path.
        path: PathBuf,
        /// Size found in bytes.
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
    /// Two packs share an ID, or two packs provide the same token.
    DuplicateId {
        /// Conflicting ID.
        id: String,
    },
    /// Two packs own the same content namespace.
    DuplicateNamespace {
        /// Conflicting namespace.
        namespace: String,
    },
    /// A requirement is not provided by any pack.
    DependencyMissing {
        /// Pack that declares the requirement.
        pack: String,
        /// Required ID.
        dependency: String,
    },
    /// A pinned requirement does not match the provider's version.
    DependencyVersion {
        /// Pack that declares the requirement.
        pack: String,
        /// Required ID.
        dependency: String,
        /// Version pin.
        required: String,
        /// Version the provider declares.
        found: String,
    },
    /// Requirements form a cycle.
    DependencyCycle {
        /// Cycle in traversal order, with the repeated starting ID last.
        cycle: Vec<String>,
    },
}

impl LoadError {
    /// Stable error code for diagnostics and bridge payloads.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Io { .. } => "content.io",
            Self::DirectoryMissing { .. } => "content.directory_missing",
            Self::NotADirectory { .. } => "content.not_a_directory",
            Self::ManifestMissing { .. } => "content.manifest_missing",
            Self::AmbiguousManifest { .. } => "content.ambiguous_manifest",
            Self::NotAFile { .. } => "content.not_a_file",
            Self::NotUtf8 { .. } => "content.not_utf8",
            Self::FileTooLarge { .. } => "content.file_too_large",
            Self::InvalidManifest { .. } => "content.invalid_manifest",
            Self::DuplicateId { .. } => "content.duplicate_id",
            Self::DuplicateNamespace { .. } => "content.duplicate_namespace",
            Self::DependencyMissing { .. } => "content.dependency_missing",
            Self::DependencyVersion { .. } => "content.dependency_version",
            Self::DependencyCycle { .. } => "content.dependency_cycle",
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
            | Self::AmbiguousManifest { path, .. }
            | Self::NotAFile { path }
            | Self::NotUtf8 { path }
            | Self::FileTooLarge { path, .. }
            | Self::InvalidManifest { path, .. } => Some(path),
            Self::DuplicateId { .. }
            | Self::DuplicateNamespace { .. }
            | Self::DependencyMissing { .. }
            | Self::DependencyVersion { .. }
            | Self::DependencyCycle { .. } => None,
        }
    }
}

impl fmt::Display for LoadError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io { path, source } => {
                write!(formatter, "content I/O at {}: {source}", path.display())
            }
            Self::DirectoryMissing { path } => {
                write!(
                    formatter,
                    "content directory {} does not exist",
                    path.display()
                )
            }
            Self::NotADirectory { path } => {
                write!(formatter, "{} is not a directory", path.display())
            }
            Self::ManifestMissing { path } => write!(
                formatter,
                "no mod.json or single *.mod.json in {}",
                path.display()
            ),
            Self::AmbiguousManifest { path, manifests } => write!(
                formatter,
                "multiple manifests in {}: {}",
                path.display(),
                manifests.join(", ")
            ),
            Self::NotAFile { path } => {
                write!(formatter, "manifest {} is not a file", path.display())
            }
            Self::NotUtf8 { path } => {
                write!(formatter, "manifest {} is not UTF-8", path.display())
            }
            Self::FileTooLarge { path, bytes, limit } => write!(
                formatter,
                "manifest {} is {bytes} bytes; the limit is {limit}",
                path.display()
            ),
            Self::InvalidManifest { path, reason } => {
                write!(
                    formatter,
                    "invalid pack manifest {}: {reason}",
                    path.display()
                )
            }
            Self::DuplicateId { id } => write!(formatter, "duplicate pack id {id}"),
            Self::DuplicateNamespace { namespace } => {
                write!(formatter, "duplicate content namespace {namespace}")
            }
            Self::DependencyMissing { pack, dependency } => {
                write!(
                    formatter,
                    "pack {pack} requires missing dependency {dependency}"
                )
            }
            Self::DependencyVersion {
                pack,
                dependency,
                required,
                found,
            } => write!(
                formatter,
                "pack {pack} requires {dependency} {required}, found {found}"
            ),
            Self::DependencyCycle { cycle } => {
                write!(formatter, "dependency cycle: {}", cycle.join(" -> "))
            }
        }
    }
}

impl Error for LoadError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Self::Io { source, .. } => Some(source),
            _ => None,
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct PackManifest {
    format_version: u32,
    id: String,
    version: String,
    #[serde(default)]
    namespace: Option<String>,
    #[serde(default)]
    provides: Vec<String>,
    #[serde(default)]
    requires: Vec<String>,
}

/// Namespace of a pack ID, split at the first `:`.
fn namespace_of(id: &str) -> &str {
    id.split_once(':').map_or(id, |(namespace, _)| namespace)
}

/// Whether a requirement targets the always-present base namespace.
fn is_base_requirement(id: &str) -> bool {
    namespace_of(id) == BASE_NAMESPACE
}

/// Split `id` or `id@version` for a requirement entry.
fn parse_requirement(token: &str) -> Result<(&str, Option<&str>), String> {
    let token = token.trim();
    if token.is_empty() {
        return Err("requirement must not be empty".to_owned());
    }
    let (id, version) = match token.split_once('@') {
        None => (token, None),
        Some((id, version)) => {
            if version.is_empty() {
                return Err("version pin after '@' must not be empty".to_owned());
            }
            if version.contains('@') {
                return Err("requirement must contain at most one '@'".to_owned());
            }
            (id, Some(version))
        }
    };
    if !is_valid_content_id(id) {
        return Err(format!("id {id:?} must match ^[a-z0-9_-]+(:[a-z0-9_-]+)?$"));
    }
    Ok((id, version))
}

/// Find the manifest file inside one pack directory.
fn find_manifest(dir: &Path) -> Result<PathBuf, LoadError> {
    let canonical = dir.join(MANIFEST_FILE_NAME);
    match fs::metadata(&canonical) {
        Ok(metadata) => {
            if !metadata.is_file() {
                return Err(LoadError::NotAFile { path: canonical });
            }
            return Ok(canonical);
        }
        Err(source) if source.kind() == io::ErrorKind::NotFound => {}
        Err(source) => {
            return Err(LoadError::Io {
                path: canonical,
                source,
            });
        }
    }

    let entries = fs::read_dir(dir).map_err(|source| LoadError::Io {
        path: dir.to_path_buf(),
        source,
    })?;
    let mut manifests = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|source| LoadError::Io {
            path: dir.to_path_buf(),
            source,
        })?;
        let path = entry.path();
        let is_named_manifest = path
            .file_name()
            .and_then(|name| name.to_str())
            .is_some_and(|name| name.ends_with(NAMED_MANIFEST_SUFFIX));
        if is_named_manifest && path.is_file() {
            manifests.push(path);
        }
    }
    manifests.sort();

    match manifests.len() {
        0 => Err(LoadError::ManifestMissing {
            path: dir.to_path_buf(),
        }),
        1 => Ok(manifests.remove(0)),
        _ => {
            let names = manifests
                .iter()
                .filter_map(|path| path.file_name())
                .map(|name| name.to_string_lossy().into_owned())
                .collect();
            Err(LoadError::AmbiguousManifest {
                path: dir.to_path_buf(),
                manifests: names,
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicU64, Ordering};

    use serde_json::json;

    use super::*;

    static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

    struct TestDir {
        path: PathBuf,
    }

    impl TestDir {
        fn new(label: &str) -> Self {
            let unique = NEXT_DIR.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-content-loader-{}-{unique}-{label}",
                std::process::id()
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("test directory");
            Self { path }
        }

        fn path(&self) -> &Path {
            &self.path
        }

        fn write_pack(&self, dir: &str, id: &str, version: &str, requires: &[&str]) {
            self.write_pack_with(dir, id, version, &[], requires);
        }

        fn write_pack_with(
            &self,
            dir: &str,
            id: &str,
            version: &str,
            provides: &[&str],
            requires: &[&str],
        ) {
            let pack_dir = self.path.join(dir);
            fs::create_dir_all(&pack_dir).expect("pack directory");
            let manifest = json!({
                "format_version": 1,
                "id": id,
                "version": version,
                "provides": provides,
                "requires": requires,
            });
            fs::write(pack_dir.join("mod.json"), manifest.to_string()).expect("manifest write");
        }
    }

    impl Drop for TestDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.path);
        }
    }

    fn pack(id: &str, version: &str, provides: &[&str], requires: &[&str]) -> ContentPack {
        let manifest = json!({
            "format_version": 1,
            "id": id,
            "version": version,
            "provides": provides,
            "requires": requires,
        });
        let path = PathBuf::from("mods").join(id.replace(':', "_"));
        ContentPack::from_json_str(&manifest.to_string(), &path).expect("test pack is valid")
    }

    fn ids(order: &[String]) -> Vec<&str> {
        order.iter().map(String::as_str).collect()
    }

    #[test]
    fn valid_chain_loads_dependencies_first() {
        let order = resolve_load_order(&[
            pack("gamma:c", "1.0.0", &[], &["beta:b"]),
            pack("beta:b", "1.0.0", &[], &["alpha:a"]),
            pack("alpha:a", "1.0.0", &[], &[]),
        ])
        .expect("chain resolves");
        assert_eq!(ids(&order), ["alpha:a", "beta:b", "gamma:c"]);
    }

    #[test]
    fn diamond_uses_stable_id_tie_break() {
        let order = resolve_load_order(&[
            pack("alpha:a", "1.0.0", &[], &["bravo:b", "charlie:c"]),
            pack("charlie:c", "1.0.0", &[], &["delta:d"]),
            pack("bravo:b", "1.0.0", &[], &["delta:d"]),
            pack("delta:d", "1.0.0", &[], &[]),
        ])
        .expect("diamond resolves");
        assert_eq!(ids(&order), ["delta:d", "bravo:b", "charlie:c", "alpha:a"]);
    }

    #[test]
    fn independent_packs_are_ordered_by_id() {
        let order = resolve_load_order(&[
            pack("charlie:c", "1.0.0", &[], &[]),
            pack("alpha:a", "1.0.0", &[], &[]),
            pack("bravo:b", "1.0.0", &[], &[]),
        ])
        .expect("independent packs resolve");
        assert_eq!(ids(&order), ["alpha:a", "bravo:b", "charlie:c"]);
    }

    #[test]
    fn order_is_independent_of_input_order() {
        let packs = [
            pack("gamma:c", "1.0.0", &[], &["beta:b"]),
            pack("beta:b", "1.0.0", &[], &["alpha:a"]),
            pack("alpha:a", "1.0.0", &[], &[]),
        ];
        let forward = resolve_load_order(&packs).expect("forward");
        let mut reversed = packs;
        reversed.reverse();
        let backward = resolve_load_order(&reversed).expect("backward");
        assert_eq!(forward, backward);
    }

    #[test]
    fn missing_dependency_names_the_pack() {
        let error = resolve_load_order(&[pack("alpha:a", "1.0.0", &[], &["beta:missing"])])
            .expect_err("missing dependency");
        assert_eq!(error.code(), "content.dependency_missing");
        assert!(matches!(
            &error,
            LoadError::DependencyMissing { pack, dependency }
                if pack == "alpha:a" && dependency == "beta:missing"
        ));
        assert!(error.to_string().contains("alpha:a"));
        assert!(error.to_string().contains("beta:missing"));
    }

    #[test]
    fn version_pin_mismatch_is_reported() {
        let error = resolve_load_order(&[
            pack("alpha:a", "1.0.0", &[], &[]),
            pack("beta:b", "1.0.0", &[], &["alpha:a@2.0.0"]),
        ])
        .expect_err("version mismatch");
        assert_eq!(error.code(), "content.dependency_version");
        assert!(matches!(
            &error,
            LoadError::DependencyVersion {
                pack,
                dependency,
                required,
                found,
            } if pack == "beta:b"
                && dependency == "alpha:a"
                && required == "2.0.0"
                && found == "1.0.0"
        ));
    }

    #[test]
    fn matching_version_pin_resolves() {
        let order = resolve_load_order(&[
            pack("alpha:a", "1.2.3", &[], &[]),
            pack("beta:b", "1.0.0", &[], &["alpha:a@1.2.3"]),
        ])
        .expect("matching pin");
        assert_eq!(ids(&order), ["alpha:a", "beta:b"]);
    }

    #[test]
    fn provides_satisfies_requirements() {
        let order = resolve_load_order(&[
            pack("alpha:core", "1.0.0", &["alpha:api"], &[]),
            pack("beta:pack", "1.0.0", &[], &["alpha:api@1.0.0"]),
        ])
        .expect("provided id resolves");
        assert_eq!(ids(&order), ["alpha:core", "beta:pack"]);
    }

    #[test]
    fn cycles_are_reported_with_the_repeated_start() {
        let error = resolve_load_order(&[
            pack("alpha:a", "1.0.0", &[], &["beta:b"]),
            pack("beta:b", "1.0.0", &[], &["alpha:a"]),
        ])
        .expect_err("cycle");
        assert_eq!(error.code(), "content.dependency_cycle");
        match error {
            LoadError::DependencyCycle { cycle } => {
                assert_eq!(cycle.first(), cycle.last());
                assert_eq!(cycle.len(), 3);
            }
            other => panic!("unexpected error: {other}"),
        }
    }

    #[test]
    fn self_dependency_is_a_cycle() {
        let error = resolve_load_order(&[pack("alpha:a", "1.0.0", &[], &["alpha:a"])])
            .expect_err("self cycle");
        assert!(matches!(
            error,
            LoadError::DependencyCycle { cycle }
                if cycle == ["alpha:a", "alpha:a"]
        ));
    }

    #[test]
    fn duplicate_ids_are_rejected() {
        let first = pack("alpha:a", "1.0.0", &[], &[]);
        let mut second = pack("alpha:a", "1.0.0", &[], &[]);
        second.path = PathBuf::from("mods/other");
        let error = resolve_load_order(&[first, second]).expect_err("duplicate id");
        assert_eq!(error.code(), "content.duplicate_id");
        assert!(matches!(error, LoadError::DuplicateId { id } if id == "alpha:a"));
    }

    #[test]
    fn duplicate_namespaces_are_rejected() {
        let error = resolve_load_order(&[
            pack("example:a", "1.0.0", &[], &[]),
            pack("example:b", "1.0.0", &[], &[]),
        ])
        .expect_err("duplicate namespace");
        assert_eq!(error.code(), "content.duplicate_namespace");
        assert!(matches!(
            error,
            LoadError::DuplicateNamespace { namespace } if namespace == "example"
        ));
    }

    #[test]
    fn duplicate_provided_ids_are_rejected() {
        let error = resolve_load_order(&[
            pack("alpha:a", "1.0.0", &["shared:api"], &[]),
            pack("beta:b", "1.0.0", &["shared:api"], &[]),
        ])
        .expect_err("duplicate provide");
        assert_eq!(error.code(), "content.duplicate_id");
    }

    #[test]
    fn discover_sorts_packs_and_skips_non_directories() {
        let dir = TestDir::new("discover");
        fs::write(dir.path().join("notes.txt"), "not a pack").expect("stray file");
        dir.write_pack("zeta", "example:zeta", "1.0.0", &[]);
        dir.write_pack("alpha", "example:alpha", "1.0.0", &[]);
        dir.write_pack("mid", "example:mid", "1.0.0", &[]);

        let packs = discover_packs(dir.path()).expect("discovery");
        let ids: Vec<&str> = packs.iter().map(|pack| pack.id.as_str()).collect();
        assert_eq!(ids, ["example:alpha", "example:mid", "example:zeta"]);
        assert_eq!(packs[0].path, dir.path().join("alpha"));
    }

    #[test]
    fn discover_accepts_a_single_named_manifest() {
        let dir = TestDir::new("named");
        let pack_dir = dir.path().join("copper");
        fs::create_dir_all(&pack_dir).expect("pack directory");
        fs::write(
            pack_dir.join("copper.mod.json"),
            json!({
                "format_version": 1,
                "id": "example:copper",
                "version": "1.0.0"
            })
            .to_string(),
        )
        .expect("manifest");

        let packs = discover_packs(dir.path()).expect("discovery");
        assert_eq!(packs.len(), 1);
        assert_eq!(packs[0].id, "example:copper");
    }

    #[test]
    fn discover_reports_invalid_json_with_the_pack_path() {
        let dir = TestDir::new("invalid");
        let pack_dir = dir.path().join("broken");
        fs::create_dir_all(&pack_dir).expect("pack directory");
        fs::write(pack_dir.join("mod.json"), "{ not json").expect("manifest");

        let error = discover_packs(dir.path()).expect_err("invalid manifest");
        assert_eq!(error.code(), "content.invalid_manifest");
        assert_eq!(error.path(), Some(pack_dir.as_path()));
        assert!(error.to_string().contains(&pack_dir.display().to_string()));
    }

    #[test]
    fn unknown_manifest_fields_are_rejected() {
        let error = ContentPack::from_json_str(
            r#"{"format_version":1,"id":"example:a","version":"1.0.0","entry":"main.lua"}"#,
            Path::new("mods/a"),
        )
        .expect_err("unknown field");
        assert_eq!(error.code(), "content.invalid_manifest");
        assert!(error.to_string().contains("unknown field"));
    }

    #[test]
    fn declared_namespace_must_match_the_id() {
        let error = ContentPack::from_json_str(
            r#"{"format_version":1,"id":"example:a","version":"1.0.0","namespace":"other"}"#,
            Path::new("mods/a"),
        )
        .expect_err("namespace mismatch");
        assert_eq!(error.code(), "content.invalid_manifest");
    }

    #[test]
    fn base_namespace_is_reserved() {
        for id in ["base", "base:pack"] {
            let manifest = json!({
                "format_version": 1,
                "id": id,
                "version": "1.0.0",
            });
            let error = ContentPack::from_json_str(&manifest.to_string(), Path::new("mods/base"))
                .expect_err("base is reserved");
            assert_eq!(error.code(), "content.invalid_manifest");
        }
    }

    #[test]
    fn malformed_requirement_is_rejected_at_parse_time() {
        for requirement in [
            "",
            "example:",
            "Example:Core",
            "example:a@",
            "example:a@1.0",
        ] {
            let manifest = json!({
                "format_version": 1,
                "id": "example:a",
                "version": "1.0.0",
                "requires": [requirement],
            });
            let error = ContentPack::from_json_str(&manifest.to_string(), Path::new("mods/a"))
                .expect_err(requirement);
            assert_eq!(error.code(), "content.invalid_manifest", "{requirement:?}");
        }
    }

    #[test]
    fn pack_directory_requires_a_manifest() {
        let dir = TestDir::new("missing");
        fs::create_dir_all(dir.path().join("empty")).expect("empty directory");
        let error = discover_packs(dir.path()).expect_err("missing manifest");
        assert_eq!(error.code(), "content.manifest_missing");
        assert_eq!(error.path(), Some(dir.path().join("empty").as_path()));
    }

    #[test]
    fn ambiguous_named_manifests_are_rejected() {
        let dir = TestDir::new("ambiguous");
        let pack_dir = dir.path().join("both");
        fs::create_dir_all(&pack_dir).expect("pack directory");
        for name in ["a.mod.json", "b.mod.json"] {
            fs::write(
                pack_dir.join(name),
                r#"{"format_version":1,"id":"example:a","version":"1.0.0"}"#,
            )
            .expect("manifest");
        }
        let error = discover_packs(dir.path()).expect_err("ambiguous");
        assert_eq!(error.code(), "content.ambiguous_manifest");
    }

    #[test]
    fn missing_and_invalid_roots_are_reported() {
        let dir = TestDir::new("roots");
        let missing = dir.path().join("missing");
        let error = discover_packs(&missing).expect_err("missing root");
        assert_eq!(error.code(), "content.directory_missing");

        let file = dir.path().join("file.txt");
        fs::write(&file, "x").expect("file");
        let error = discover_packs(&file).expect_err("not a directory");
        assert_eq!(error.code(), "content.not_a_directory");
    }

    #[test]
    fn non_utf8_manifest_is_reported() {
        let dir = TestDir::new("utf8");
        let pack_dir = dir.path().join("binary");
        fs::create_dir_all(&pack_dir).expect("pack directory");
        fs::write(pack_dir.join("mod.json"), [0xff, 0xfe, 0x00]).expect("binary manifest");
        let error = discover_packs(dir.path()).expect_err("non-utf8");
        assert_eq!(error.code(), "content.not_utf8");
    }

    #[test]
    fn oversized_manifest_is_rejected_without_buffering() {
        let dir = TestDir::new("oversized");
        let pack_dir = dir.path().join("large");
        fs::create_dir_all(&pack_dir).expect("pack directory");
        let manifest_path = pack_dir.join("mod.json");
        let file = fs::File::create(&manifest_path).expect("manifest");
        file.set_len(MAX_PACK_FILE_BYTES + 1)
            .expect("sparse manifest");
        drop(file);

        let error = ContentPack::from_dir(&pack_dir).expect_err("oversized manifest");
        assert_eq!(error.code(), "content.file_too_large");
        match error {
            LoadError::FileTooLarge { path, bytes, limit } => {
                assert_eq!(path, manifest_path);
                assert_eq!(bytes, MAX_PACK_FILE_BYTES + 1);
                assert_eq!(limit, MAX_PACK_FILE_BYTES);
            }
            other => panic!("expected file too large, got {other}"),
        }
    }

    #[test]
    fn empty_mods_directory_has_no_packs() {
        let dir = TestDir::new("empty");
        assert!(discover_packs(dir.path()).expect("empty").is_empty());
        assert!(resolve_load_order(&[]).expect("empty order").is_empty());
    }

    #[test]
    fn closure_pulls_transitive_requirements_in_order() {
        let packs = [
            pack("charlie:app", "1.0.0", &[], &["bravo:lib@1.2.0"]),
            pack("bravo:lib", "1.2.0", &[], &["alpha:core@1.0.0"]),
            pack("alpha:core", "1.0.0", &[], &[]),
            pack("delta:other", "1.0.0", &[], &[]),
        ];
        let closure = resolve_selection_closure(&packs, &["charlie:app".to_owned()])
            .expect("closure resolves");
        assert_eq!(
            ids(&closure.order),
            ["alpha:core", "bravo:lib", "charlie:app"]
        );
        assert_eq!(ids(&closure.added), ["alpha:core", "bravo:lib"]);
        assert_eq!(ids(&closure.enabled), ["charlie:app"]);
        assert!(closure.changed());
        assert!(!closure.contains("delta:other"));
    }

    #[test]
    fn closure_is_deterministic_and_input_order_independent() {
        let packs = [
            pack("charlie:app", "1.0.0", &[], &["bravo:lib"]),
            pack("bravo:lib", "1.0.0", &[], &["alpha:core"]),
            pack("alpha:core", "1.0.0", &[], &[]),
        ];
        let enabled = ["charlie:app".to_owned(), "alpha:core".to_owned()];
        let forward = resolve_selection_closure(&packs, &enabled).expect("forward");
        let mut reversed = packs.clone();
        reversed.reverse();
        let backward = resolve_selection_closure(&reversed, &enabled).expect("backward");
        assert_eq!(forward, backward);
        assert_eq!(
            ids(&forward.order),
            ["alpha:core", "bravo:lib", "charlie:app"]
        );

        let repeated = resolve_selection_closure(&packs, &enabled).expect("repeat");
        assert_eq!(forward, repeated);
    }

    #[test]
    fn closure_missing_requirement_names_pack_and_dependency() {
        let error = resolve_selection_closure(
            &[pack("charlie:app", "1.0.0", &[], &["bravo:missing"])],
            &["charlie:app".to_owned()],
        )
        .expect_err("missing requirement");
        assert_eq!(error.code(), "content.dependency_missing");
        assert!(matches!(
            &error,
            LoadError::DependencyMissing { pack, dependency }
                if pack == "charlie:app" && dependency == "bravo:missing"
        ));
    }

    #[test]
    fn closure_version_mismatch_names_both_packs() {
        let error = resolve_selection_closure(
            &[
                pack("alpha:core", "1.0.0", &[], &[]),
                pack("charlie:app", "1.0.0", &[], &["alpha:core@2.0.0"]),
            ],
            &["charlie:app".to_owned()],
        )
        .expect_err("version mismatch");
        assert_eq!(error.code(), "content.dependency_version");
        assert!(matches!(
            &error,
            LoadError::DependencyVersion {
                pack,
                dependency,
                required,
                found,
            } if pack == "charlie:app"
                && dependency == "alpha:core"
                && required == "2.0.0"
                && found == "1.0.0"
        ));
    }

    #[test]
    fn closure_cycles_and_self_requirements_are_rejected() {
        let cycle = resolve_selection_closure(
            &[
                pack("alpha:a", "1.0.0", &[], &["bravo:b"]),
                pack("bravo:b", "1.0.0", &[], &["alpha:a"]),
            ],
            &["alpha:a".to_owned()],
        )
        .expect_err("cycle");
        assert_eq!(cycle.code(), "content.dependency_cycle");

        let self_cycle = resolve_selection_closure(
            &[pack("alpha:a", "1.0.0", &[], &["alpha:a"])],
            &["alpha:a".to_owned()],
        )
        .expect_err("self cycle");
        assert_eq!(self_cycle.code(), "content.dependency_cycle");
        assert!(matches!(
            self_cycle,
            LoadError::DependencyCycle { cycle } if cycle == ["alpha:a", "alpha:a"]
        ));
    }

    #[test]
    fn base_requirements_are_a_noop() {
        let packs = [
            pack("alpha:a", "1.0.0", &[], &["base"]),
            pack("bravo:b", "1.0.0", &[], &["base:content@9.9.9"]),
        ];
        let order = resolve_load_order(&packs).expect("base requirements are ignored");
        assert_eq!(ids(&order), ["alpha:a", "bravo:b"]);

        let closure =
            resolve_selection_closure(&packs, &["bravo:b".to_owned()]).expect("base closure");
        assert_eq!(ids(&closure.order), ["bravo:b"]);
        assert!(closure.added.is_empty());
    }

    #[test]
    fn world_identity_refuses_a_newly_required_pack() {
        let packs = [
            pack("charlie:app", "1.0.0", &[], &["bravo:lib"]),
            pack("bravo:lib", "1.0.0", &[], &["alpha:core"]),
            pack("alpha:core", "1.0.0", &[], &[]),
        ];
        let closure =
            resolve_selection_closure(&packs, &["charlie:app".to_owned()]).expect("closure");
        let error = verify_world_pack_identity(Some("charlie:app"), &closure.order)
            .expect_err("new required packs change the world pack set");
        assert_eq!(error.code, "content_pack_mismatch");
        assert_eq!(error.pack, "charlie:app");
        assert_eq!(ids(&error.extra), ["alpha:core", "bravo:lib"]);
        assert!(error.message.contains("charlie:app"));
        assert!(error.message.contains("bravo:lib"));

        // A base-only world stays additive, and an unchanged single-pack
        // closure still matches.
        verify_world_pack_identity(None, &closure.order).expect("base-only world");
        verify_world_pack_identity(Some("alpha:core"), &["alpha:core".to_owned()])
            .expect("single pack unchanged");

        let missing = verify_world_pack_identity(Some("charlie:app"), &["alpha:core".to_owned()])
            .expect_err("recorded pack disabled");
        assert_eq!(missing.code, "content_pack_missing");
    }

    #[test]
    fn error_codes_are_stable_and_namespaced() {
        let cases = [
            pack("alpha:a", "1.0.0", &[], &["beta:missing"]),
            pack("alpha:a", "1.0.0", &[], &[]),
        ];
        let mut codes = BTreeSet::new();
        for packs in [&cases[..1], &cases[..2]] {
            if let Err(error) = resolve_load_order(packs) {
                assert!(error.code().starts_with("content."));
                codes.insert(error.code());
            }
        }
        assert!(codes.contains("content.dependency_missing"));
    }
}
