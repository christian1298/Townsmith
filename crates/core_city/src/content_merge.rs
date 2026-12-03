//! Deterministic multi-pack content merge (Phase 7 v1).
//!
//! `merge_packs` resolves pack load order, reads each pack's
//! `content_registry.json`, and folds the entries into one registry. A
//! duplicate `(kind, id)` is accepted only when the two entries are identical;
//! any difference fails closed with [`MergeError::Conflict`]. There is no
//! override syntax and no precedence winner: conflicts are operator errors.

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt;

use crate::content_loader::{resolve_load_order, ContentPack, LoadError};
use crate::content_registry::{
    ContentRegistryEntry, ContentRegistryError, ContentRegistryManifest,
    CONTENT_REGISTRY_FORMAT_VERSION,
};

/// One merged registry plus provenance.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MergedContent {
    /// Merged manifest, ready for validation and selection.
    pub registry: ContentRegistryManifest,
    /// Resolved pack ids, base-independent load order.
    pub order: Vec<String>,
    /// `"<kind>:<id>"` → pack id that supplied the entry.
    pub sources: BTreeMap<String, String>,
}

/// A content ID defined differently by two packs.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContentConflict {
    /// Registry kind label (`mod` / `resource_pack`).
    pub kind: String,
    /// Namespaced content id.
    pub id: String,
    /// First pack that supplied the id, in load order.
    pub first_pack: String,
    /// Pack that supplied a different definition.
    pub second_pack: String,
}

impl fmt::Display for ContentConflict {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            formatter,
            "content id `{}` of kind `{}` is defined differently by `{}` and `{}`",
            self.id, self.kind, self.first_pack, self.second_pack
        )
    }
}

impl Error for ContentConflict {}

/// Why a merge was rejected.
#[derive(Debug)]
pub enum MergeError {
    /// Pack discovery/load-order resolution failed.
    Load(LoadError),
    /// A pack's registry manifest could not be read or validated.
    Registry(ContentRegistryError),
    /// Two packs define the same `(kind, id)` differently.
    Conflict(ContentConflict),
}

impl MergeError {
    /// Stable code for logs and tests.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Load(error) => error.code(),
            Self::Registry(error) => error.code(),
            Self::Conflict(_) => "content.merge_conflict",
        }
    }
}

impl fmt::Display for MergeError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Load(error) => write!(formatter, "{error}"),
            Self::Registry(error) => write!(formatter, "{error}"),
            Self::Conflict(conflict) => write!(formatter, "{conflict}"),
        }
    }
}

impl Error for MergeError {}

impl From<LoadError> for MergeError {
    fn from(error: LoadError) -> Self {
        Self::Load(error)
    }
}

impl From<ContentRegistryError> for MergeError {
    fn from(error: ContentRegistryError) -> Self {
        Self::Registry(error)
    }
}

/// Merge packs in deterministic load order.
///
/// # Errors
///
/// Returns [`MergeError::Load`] for discovery/order failures,
/// [`MergeError::Registry`] for an unreadable or invalid pack manifest, and
/// [`MergeError::Conflict`] when two packs disagree about one entry.
pub fn merge_packs(packs: &[ContentPack]) -> Result<MergedContent, MergeError> {
    let order = resolve_load_order(packs)?;
    let mut merged: BTreeMap<(String, String), (ContentRegistryEntry, String)> = BTreeMap::new();
    for pack_id in &order {
        let pack = packs
            .iter()
            .find(|pack| &pack.id == pack_id)
            .expect("resolve_load_order only returns known pack ids");
        let manifest = ContentRegistryManifest::from_dir(&pack.path)?;
        for entry in manifest.ids {
            let key = (entry.kind.as_str().to_string(), entry.id.clone());
            match merged.get(&key) {
                Some((existing, first_pack)) if existing != &entry => {
                    return Err(MergeError::Conflict(ContentConflict {
                        kind: key.0,
                        id: key.1,
                        first_pack: first_pack.clone(),
                        second_pack: pack.id.clone(),
                    }));
                }
                Some(_) => {}
                None => {
                    merged.insert(key, (entry, pack.id.clone()));
                }
            }
        }
    }

    let mut sources = BTreeMap::new();
    let mut ids = Vec::with_capacity(merged.len());
    for ((kind, id), (entry, pack_id)) in merged {
        sources.insert(format!("{kind}:{id}"), pack_id);
        ids.push(entry);
    }
    let registry = ContentRegistryManifest {
        format_version: CONTENT_REGISTRY_FORMAT_VERSION,
        ids,
    };
    registry.validate()?;
    Ok(MergedContent {
        registry,
        order,
        sources,
    })
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::{Path, PathBuf};
    use std::sync::atomic::{AtomicU64, Ordering};

    use super::*;
    use crate::content_loader::ContentPack;

    static NEXT: AtomicU64 = AtomicU64::new(1);

    struct TempRoot(PathBuf);

    impl TempRoot {
        fn new() -> Self {
            let path = std::env::temp_dir().join(format!(
                "townsmith-content-merge-{}-{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("temp root");
            Self(path)
        }

        fn pack(&self, id: &str, namespace: &str, checksum: char) -> ContentPack {
            let dir = self.0.join(id.replace(':', "_"));
            fs::create_dir_all(&dir).expect("pack dir");
            let entry = format!(
                r#"{{"id":"{namespace}:item","kind":"mod","namespace":"{namespace}","checksum":"blake3:{}"}}"#,
                checksum.to_string().repeat(64)
            );
            fs::write(
                dir.join("content_registry.json"),
                format!(r#"{{"format_version":1,"ids":[{entry}]}}"#),
            )
            .expect("manifest");
            ContentPack {
                id: id.to_string(),
                version: "0.1.0".to_string(),
                namespace: namespace.to_string(),
                provides: Vec::new(),
                requires: Vec::new(),
                path: dir,
            }
        }
    }

    impl Drop for TempRoot {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn empty_merge_is_an_empty_registry() {
        let merged = merge_packs(&[]).expect("merge");
        assert!(merged.registry.ids.is_empty());
        assert!(merged.order.is_empty());
        assert!(merged.sources.is_empty());
    }

    #[test]
    fn disjoint_packs_merge_in_load_order() {
        let root = TempRoot::new();
        let a = root.pack("alpha:pack", "alpha", 'a');
        let b = root.pack("beta:pack", "beta", 'b');
        let merged = merge_packs(&[b.clone(), a.clone()]).expect("merge");
        assert_eq!(merged.order, vec!["alpha:pack", "beta:pack"]);
        assert_eq!(merged.registry.ids.len(), 2);
        assert_eq!(merged.sources["mod:alpha:item"], "alpha:pack");
        assert_eq!(merged.sources["mod:beta:item"], "beta:pack");
    }

    #[test]
    fn conflicting_entry_fails_closed() {
        let root = TempRoot::new();
        let a = root.pack("alpha:pack", "alpha", 'a');
        // Same registry id and kind, different checksum.
        let b_dir = root.0.join("beta_pack");
        fs::create_dir_all(&b_dir).expect("dir");
        fs::write(
            b_dir.join("content_registry.json"),
            format!(
                r#"{{"format_version":1,"ids":[{{"id":"alpha:item","kind":"mod","namespace":"alpha","checksum":"blake3:{}"}}]}}"#,
                "b".repeat(64)
            ),
        )
        .expect("manifest");
        let b = ContentPack {
            id: "beta:pack".to_string(),
            version: "0.1.0".to_string(),
            namespace: "beta".to_string(),
            provides: Vec::new(),
            requires: Vec::new(),
            path: b_dir,
        };
        let error = merge_packs(&[a, b]).expect_err("conflict");
        assert_eq!(error.code(), "content.merge_conflict");
        match error {
            MergeError::Conflict(conflict) => {
                assert_eq!(conflict.id, "alpha:item");
                assert_eq!(conflict.first_pack, "alpha:pack");
                assert_eq!(conflict.second_pack, "beta:pack");
            }
            other => panic!("expected conflict, got {other}"),
        }
    }

    #[test]
    fn identical_duplicate_is_accepted() {
        let root = TempRoot::new();
        let a = root.pack("alpha:pack", "alpha", 'a');
        let b = root.pack("beta:pack", "beta", 'b');
        // Overwrite beta with the same entry as alpha.
        fs::copy(
            Path::new(&a.path).join("content_registry.json"),
            b.path.join("content_registry.json"),
        )
        .expect("copy");
        let merged = merge_packs(&[a, b]).expect("merge");
        assert_eq!(merged.registry.ids.len(), 1);
        assert_eq!(merged.sources["mod:alpha:item"], "alpha:pack");
    }

    #[test]
    fn missing_manifest_reports_registry_io() {
        let root = TempRoot::new();
        let mut pack = root.pack("alpha:pack", "alpha", 'a');
        fs::remove_file(pack.path.join("content_registry.json")).expect("remove");
        pack.id = "alpha:pack".to_string();
        let error = merge_packs(&[pack]).expect_err("io");
        assert_eq!(error.code(), "content.registry_io");
    }

    #[test]
    fn merge_is_deterministic() {
        let root = TempRoot::new();
        let a = root.pack("alpha:pack", "alpha", 'a');
        let b = root.pack("beta:pack", "beta", 'b');
        let first = merge_packs(&[a.clone(), b.clone()]).expect("first");
        let second = merge_packs(&[b, a]).expect("second");
        assert_eq!(first.order, second.order);
        assert_eq!(first.sources, second.sources);
        assert_eq!(first.registry.ids, second.registry.ids);
    }
}
