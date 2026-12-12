//! Deterministic multi-pack content merge (Phase 7 v1).
//!
//! Two merges share the same load order and conflict rule:
//!
//! - [`merge_packs`] resolves pack load order, reads each pack's
//!   `content_registry.json`, and folds the entries into one registry manifest.
//! - [`merge_content_documents`] reads each pack's `materials.json`,
//!   `props.json`, `rooms.json`, `recipes.json`, `buildings.json`, and
//!   `tech.json` through [`ContentDocuments`] and folds the definitions keyed by
//!   `(kind, id)`.
//!
//! In both, a duplicate `(kind, id)` is accepted only when the two entries are
//! identical; any difference fails closed with [`MergeError::Conflict`]. There
//! is no override syntax and no precedence winner: conflicts are operator
//! errors. Neither merge applies content to a live world.

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt;

use crate::content_docs::{
    BuildingDef, ContentDocuments, DocumentEntry, DocumentError, RecipeDef, TechDef,
};
use crate::content_loader::{resolve_load_order, ContentPack, LoadError};
use crate::content_registry::{
    ContentRegistryEntry, ContentRegistryError, ContentRegistryManifest,
    CONTENT_REGISTRY_FORMAT_VERSION,
};
use crate::registry::{MaterialDef, PropDef, RoomDef};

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

/// Merged pack content documents plus provenance.
///
/// `entries` is sorted by `(kind, id)`, so material entries come first, then
/// props, then rooms, each in ID order. The order is independent of pack input
/// order and of the definition order inside every document.
#[derive(Debug, Clone, PartialEq)]
pub struct MergedDocuments {
    /// Merged definitions in deterministic `(kind, id)` order.
    pub entries: Vec<DocumentEntry>,
    /// Resolved pack ids, base-independent load order.
    pub order: Vec<String>,
    /// `"<kind>:<id>"` → pack id that supplied the entry.
    pub sources: BTreeMap<String, String>,
}

/// One pack's parsed documents, kept beside the merged view.
#[derive(Debug, Clone)]
pub(crate) struct PackDocuments {
    /// The pack the documents came from.
    pub(crate) pack: ContentPack,
    /// The six validated documents.
    pub(crate) documents: ContentDocuments,
}

/// Every pack's documents in load order plus the merged view.
#[derive(Debug, Clone)]
pub(crate) struct DocumentSources {
    /// Resolved pack ids, base-independent load order.
    pub(crate) order: Vec<String>,
    /// Documents of each pack, in the same order.
    pub(crate) packs: Vec<PackDocuments>,
    /// Merged definitions in deterministic `(kind, id)` order.
    pub(crate) entries: Vec<DocumentEntry>,
    /// `"<kind>:<id>"` → pack id that supplied the entry.
    pub(crate) provenance: BTreeMap<String, String>,
}

impl DocumentSources {
    /// Rebuild one [`ContentDocuments`] from the merged entries.
    pub(crate) fn content_documents(&self) -> ContentDocuments {
        entries_to_documents(&self.entries)
    }
}

/// Why reading every pack's documents in load order failed.
#[derive(Debug)]
pub(crate) enum DocumentSourceError {
    /// Discovery or load-order resolution failed.
    Load(LoadError),
    /// One pack's documents could not be read or validated.
    Documents {
        /// Pack that failed.
        pack: String,
        /// The document failure.
        error: DocumentError,
    },
    /// Two packs define the same `(kind, id)` differently.
    Conflict(ContentConflict),
}

impl From<DocumentSourceError> for MergeError {
    fn from(error: DocumentSourceError) -> Self {
        match error {
            DocumentSourceError::Load(error) => Self::Load(error),
            DocumentSourceError::Documents { error, .. } => Self::Documents(error),
            DocumentSourceError::Conflict(conflict) => Self::Conflict(conflict),
        }
    }
}

impl MergedDocuments {
    /// Total number of merged definitions.
    #[must_use]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Whether no pack supplied a definition.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Material with `id`, if the merge contains it.
    #[must_use]
    pub fn material(&self, id: &str) -> Option<&MaterialDef> {
        self.entries.iter().find_map(|entry| match entry {
            DocumentEntry::Material(definition) if definition.id == id => Some(definition),
            _ => None,
        })
    }

    /// Prop with `id`, if the merge contains it.
    #[must_use]
    pub fn prop(&self, id: &str) -> Option<&PropDef> {
        self.entries.iter().find_map(|entry| match entry {
            DocumentEntry::Prop(definition) if definition.id == id => Some(definition),
            _ => None,
        })
    }

    /// Room with `id`, if the merge contains it.
    #[must_use]
    pub fn room(&self, id: &str) -> Option<&RoomDef> {
        self.entries.iter().find_map(|entry| match entry {
            DocumentEntry::Room(definition) if definition.id == id => Some(definition),
            _ => None,
        })
    }

    /// Recipe with `id`, if the merge contains it.
    #[must_use]
    pub fn recipe(&self, id: &str) -> Option<&RecipeDef> {
        self.entries.iter().find_map(|entry| match entry {
            DocumentEntry::Recipe(definition) if definition.id == id => Some(definition),
            _ => None,
        })
    }

    /// Building with `id`, if the merge contains it.
    #[must_use]
    pub fn building(&self, id: &str) -> Option<&BuildingDef> {
        self.entries.iter().find_map(|entry| match entry {
            DocumentEntry::Building(definition) if definition.id == id => Some(definition),
            _ => None,
        })
    }

    /// Technology node with `id`, if the merge contains it.
    #[must_use]
    pub fn technology(&self, id: &str) -> Option<&TechDef> {
        self.entries.iter().find_map(|entry| match entry {
            DocumentEntry::Tech(definition) if definition.id == id => Some(definition),
            _ => None,
        })
    }

    /// Merged materials in ID order.
    pub fn materials(&self) -> impl Iterator<Item = &MaterialDef> {
        self.entries.iter().filter_map(|entry| match entry {
            DocumentEntry::Material(definition) => Some(definition),
            _ => None,
        })
    }

    /// Merged props in ID order.
    pub fn props(&self) -> impl Iterator<Item = &PropDef> {
        self.entries.iter().filter_map(|entry| match entry {
            DocumentEntry::Prop(definition) => Some(definition),
            _ => None,
        })
    }

    /// Merged rooms in ID order.
    pub fn rooms(&self) -> impl Iterator<Item = &RoomDef> {
        self.entries.iter().filter_map(|entry| match entry {
            DocumentEntry::Room(definition) => Some(definition),
            _ => None,
        })
    }

    /// Merged recipes in ID order.
    pub fn recipes(&self) -> impl Iterator<Item = &RecipeDef> {
        self.entries.iter().filter_map(|entry| match entry {
            DocumentEntry::Recipe(definition) => Some(definition),
            _ => None,
        })
    }

    /// Merged buildings in ID order.
    pub fn buildings(&self) -> impl Iterator<Item = &BuildingDef> {
        self.entries.iter().filter_map(|entry| match entry {
            DocumentEntry::Building(definition) => Some(definition),
            _ => None,
        })
    }

    /// Merged technology nodes in ID order.
    pub fn tech(&self) -> impl Iterator<Item = &TechDef> {
        self.entries.iter().filter_map(|entry| match entry {
            DocumentEntry::Tech(definition) => Some(definition),
            _ => None,
        })
    }

    /// Rebuild one [`ContentDocuments`] from the merged entries.
    ///
    /// The result holds exactly the merged definitions, in the same
    /// deterministic `(kind, id)` order as [`Self::entries`], with every
    /// document at the current format version. It is the reference universe
    /// for [`ContentDocuments::validate_references`]: a recipe, building, or
    /// tech node may point at a definition supplied by any pack in the merge.
    /// The entries were validated on the way in, so the rebuilt documents are
    /// not re-validated here.
    #[must_use]
    pub fn content_documents(&self) -> ContentDocuments {
        entries_to_documents(&self.entries)
    }
}

/// Rebuild documents from merged entries in `(kind, id)` order.
fn entries_to_documents(entries: &[DocumentEntry]) -> ContentDocuments {
    let mut documents = ContentDocuments::empty();
    for entry in entries {
        match entry {
            DocumentEntry::Material(definition) => {
                documents.materials.materials.push(definition.clone());
            }
            DocumentEntry::Prop(definition) => {
                documents.props.props.push(definition.clone());
            }
            DocumentEntry::Room(definition) => {
                documents.rooms.rooms.push(definition.clone());
            }
            DocumentEntry::Recipe(definition) => {
                documents.recipes.recipes.push(definition.clone());
            }
            DocumentEntry::Building(definition) => {
                documents.buildings.buildings.push(definition.clone());
            }
            DocumentEntry::Tech(definition) => {
                documents.tech.tech.push(definition.clone());
            }
        }
    }
    documents
}

/// A content ID defined differently by two packs.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContentConflict {
    /// Kind label from the producer's stable `as_str`:
    /// [`merge_packs`] writes a
    /// [`crate::content_registry::ContentRegistryKind::as_str`] label (`mod`,
    /// `resource_pack`); [`merge_content_documents`] writes a
    /// [`crate::content_docs::DocumentKind::as_str`] label (`material`, `prop`,
    /// `room`, `recipe`, `building`, `tech`).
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
    /// A pack's content documents could not be read or validated.
    Documents(DocumentError),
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
            Self::Documents(error) => error.code(),
            Self::Conflict(_) => "content.merge_conflict",
        }
    }
}

impl fmt::Display for MergeError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Load(error) => write!(formatter, "{error}"),
            Self::Registry(error) => write!(formatter, "{error}"),
            Self::Documents(error) => write!(formatter, "{error}"),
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

impl From<DocumentError> for MergeError {
    fn from(error: DocumentError) -> Self {
        Self::Documents(error)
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

/// Read every pack's documents in deterministic load order.
///
/// This is the single parsing path behind [`merge_content_documents`] and
/// [`crate::content_validate::validate_content_tree`], so the runtime registry
/// and the validator see the same documents, the same merge rule, and the same
/// failure attribution.
///
/// # Errors
///
/// Returns [`DocumentSourceError::Load`] for discovery/order failures,
/// [`DocumentSourceError::Documents`] for an unreadable or invalid document in
/// a known pack, and [`DocumentSourceError::Conflict`] when two packs disagree
/// about one definition.
pub(crate) fn read_document_sources(
    packs: &[ContentPack],
) -> Result<DocumentSources, DocumentSourceError> {
    let order = resolve_load_order(packs).map_err(DocumentSourceError::Load)?;
    let mut merged: BTreeMap<(crate::content_docs::DocumentKind, String), (DocumentEntry, String)> =
        BTreeMap::new();
    let mut pack_documents = Vec::with_capacity(order.len());
    for pack_id in &order {
        let pack = packs
            .iter()
            .find(|pack| &pack.id == pack_id)
            .expect("resolve_load_order only returns known pack ids");
        let documents = ContentDocuments::from_pack_dir(&pack.path).map_err(|error| {
            DocumentSourceError::Documents {
                pack: pack.id.clone(),
                error,
            }
        })?;
        for entry in document_entries(&documents) {
            let key = (entry.kind(), entry.id().to_string());
            match merged.get(&key) {
                Some((existing, first_pack)) if existing != &entry => {
                    return Err(DocumentSourceError::Conflict(ContentConflict {
                        kind: key.0.as_str().to_string(),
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
        pack_documents.push(PackDocuments {
            pack: pack.clone(),
            documents,
        });
    }

    let mut provenance = BTreeMap::new();
    let mut entries = Vec::with_capacity(merged.len());
    for ((kind, id), (entry, pack_id)) in merged {
        provenance.insert(format!("{kind}:{id}"), pack_id);
        entries.push(entry);
    }
    Ok(DocumentSources {
        order,
        packs: pack_documents,
        entries,
        provenance,
    })
}

/// Merge the content documents of packs in deterministic load order.
///
/// Each pack's `materials.json`, `props.json`, and `rooms.json` is read with
/// [`ContentDocuments::from_pack_dir`], so missing files are empty documents
/// and every parse or validation failure fails the whole merge. Definitions
/// are keyed by `(kind, id)`: an identical duplicate is accepted and keeps the
/// first pack as its source, while any structural difference returns
/// [`MergeError::Conflict`] naming the kind, the id, and both packs.
///
/// # Errors
///
/// Returns [`MergeError::Load`] for discovery/order failures,
/// [`MergeError::Documents`] for an unreadable or invalid document, and
/// [`MergeError::Conflict`] when two packs disagree about one definition.
pub fn merge_content_documents(packs: &[ContentPack]) -> Result<MergedDocuments, MergeError> {
    let sources = read_document_sources(packs)?;
    Ok(MergedDocuments {
        entries: sources.entries,
        order: sources.order,
        sources: sources.provenance,
    })
}

/// Flatten one pack's documents into entries without consuming them.
fn document_entries(documents: &ContentDocuments) -> Vec<DocumentEntry> {
    let mut entries = Vec::with_capacity(documents.len());
    entries.extend(
        documents
            .materials
            .materials
            .iter()
            .cloned()
            .map(DocumentEntry::Material),
    );
    entries.extend(
        documents
            .props
            .props
            .iter()
            .cloned()
            .map(DocumentEntry::Prop),
    );
    entries.extend(
        documents
            .rooms
            .rooms
            .iter()
            .cloned()
            .map(DocumentEntry::Room),
    );
    entries.extend(
        documents
            .recipes
            .recipes
            .iter()
            .cloned()
            .map(DocumentEntry::Recipe),
    );
    entries.extend(
        documents
            .buildings
            .buildings
            .iter()
            .cloned()
            .map(DocumentEntry::Building),
    );
    entries.extend(documents.tech.tech.iter().cloned().map(DocumentEntry::Tech));
    entries
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::{Path, PathBuf};
    use std::sync::atomic::{AtomicU64, Ordering};

    use super::*;
    use crate::content_loader::{discover_packs, ContentPack};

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

    fn material_json(id: &str, namespace: &str, cost: f64) -> String {
        format!(
            r#"{{"format_version":1,"materials":[{{"id":"{id}","name_key":"content.material.item","category":"metal","density_kg_m3":7850,"color":[0.5,0.5,0.5],"cost_per_litre":{cost},"tags":[],"draft":false}}]}}"#
        )
        .replace("{namespace}", namespace)
    }

    fn document_pack(root: &Path, id: &str, namespace: &str, cost: f64) -> ContentPack {
        let dir = root.join(id.replace(':', "_"));
        fs::create_dir_all(&dir).expect("pack dir");
        fs::write(
            dir.join("materials.json"),
            material_json(&format!("{namespace}:steel"), namespace, cost),
        )
        .expect("materials");
        ContentPack {
            id: id.to_string(),
            version: "0.1.0".to_string(),
            namespace: namespace.to_string(),
            provides: Vec::new(),
            requires: Vec::new(),
            path: dir,
        }
    }

    #[test]
    fn document_packs_merge_in_order() {
        let root = TempRoot::new();
        let a = document_pack(&root.0, "alpha:pack", "alpha", 1.0);
        let b = document_pack(&root.0, "beta:pack", "beta", 2.0);
        let merged = merge_content_documents(&[b.clone(), a]).expect("merge");
        assert_eq!(merged.order, vec!["alpha:pack", "beta:pack"]);
        assert_eq!(merged.len(), 2);
        assert_eq!(merged.sources["material:alpha:steel"], "alpha:pack");
        assert_eq!(
            merged
                .material("beta:steel")
                .expect("lookup")
                .cost_per_litre,
            2.0
        );
    }

    #[test]
    fn identical_document_duplicate_is_accepted() {
        let root = TempRoot::new();
        let a = document_pack(&root.0, "alpha:pack", "alpha", 1.0);
        let mut b = document_pack(&root.0, "beta:pack", "beta", 2.0);
        fs::copy(a.path.join("materials.json"), b.path.join("materials.json")).expect("copy");
        b.id = "beta:pack".to_string();
        let merged = merge_content_documents(&[a, b]).expect("merge");
        assert_eq!(merged.len(), 1);
        assert_eq!(merged.sources["material:alpha:steel"], "alpha:pack");
    }

    #[test]
    fn conflicting_document_fails_closed() {
        let root = TempRoot::new();
        let a = document_pack(&root.0, "alpha:pack", "alpha", 1.0);
        let b = document_pack(&root.0, "beta:pack", "beta", 2.0);
        fs::write(
            b.path.join("materials.json"),
            material_json("alpha:steel", "alpha", 9.0),
        )
        .expect("materials");
        let error = merge_content_documents(&[a, b]).expect_err("conflict");
        assert_eq!(error.code(), "content.merge_conflict");
        match error {
            MergeError::Conflict(conflict) => {
                assert_eq!(conflict.kind, "material");
                assert_eq!(conflict.id, "alpha:steel");
                assert_eq!(conflict.first_pack, "alpha:pack");
                assert_eq!(conflict.second_pack, "beta:pack");
            }
            other => panic!("expected conflict, got {other}"),
        }
    }

    fn recipe_pack(root: &Path, id: &str, namespace: &str, quantity: u32) -> ContentPack {
        let dir = root.join(id.replace(':', "_"));
        fs::create_dir_all(&dir).expect("pack dir");
        fs::write(
            dir.join("recipes.json"),
            format!(
                r#"{{"format_version":1,"recipes":[{{"id":"alpha:plank","name_key":"content.recipe.plank","inputs":[{{"material":"{namespace}:log","quantity":{quantity}}}],"outputs":[{{"material":"{namespace}:plank","quantity":1}}],"seconds":5}}]}}"#
            ),
        )
        .expect("recipes");
        ContentPack {
            id: id.to_string(),
            version: "0.1.0".to_string(),
            namespace: namespace.to_string(),
            provides: Vec::new(),
            requires: Vec::new(),
            path: dir,
        }
    }

    #[test]
    fn recipe_conflict_reports_recipe_kind() {
        let root = TempRoot::new();
        let a = recipe_pack(&root.0, "alpha:pack", "alpha", 1);
        let b = recipe_pack(&root.0, "beta:pack", "beta", 2);
        let error = merge_content_documents(&[a, b]).expect_err("conflict");
        assert_eq!(error.code(), "content.merge_conflict");
        match error {
            MergeError::Conflict(conflict) => {
                assert_eq!(conflict.kind, "recipe");
                assert_eq!(conflict.id, "alpha:plank");
                assert_eq!(conflict.first_pack, "alpha:pack");
                assert_eq!(conflict.second_pack, "beta:pack");
            }
            other => panic!("expected conflict, got {other}"),
        }
    }

    #[test]
    fn document_merge_is_deterministic() {
        let root = TempRoot::new();
        let a = document_pack(&root.0, "alpha:pack", "alpha", 1.0);
        let b = document_pack(&root.0, "beta:pack", "beta", 2.0);
        let first = merge_content_documents(&[a.clone(), b.clone()]).expect("first");
        let second = merge_content_documents(&[b, a]).expect("second");
        assert_eq!(first.order, second.order);
        assert_eq!(first.sources, second.sources);
        let first_ids: Vec<_> = first.materials().map(|entry| entry.id.clone()).collect();
        let second_ids: Vec<_> = second.materials().map(|entry| entry.id.clone()).collect();
        assert_eq!(first_ids, second_ids);
    }

    #[test]
    fn document_error_propagates_code() {
        let root = TempRoot::new();
        let mut pack = document_pack(&root.0, "alpha:pack", "alpha", 1.0);
        fs::write(pack.path.join("materials.json"), b"{not json").expect("write");
        pack.id = "alpha:pack".to_string();
        let error = merge_content_documents(&[pack]).expect_err("docs");
        assert_eq!(error.code(), "docs.invalid_json");
    }

    #[test]
    fn real_packs_merge_nineteen_definitions() {
        let packs = discover_packs(Path::new("../../content/mods")).expect("discover");
        let merged = merge_content_documents(&packs).expect("merge");
        assert_eq!(merged.order, vec!["copper:age", "example:copper_age"]);
        assert_eq!(merged.len(), 19);
        assert_eq!(merged.materials().count(), 6);
        assert_eq!(merged.props().count(), 6);
        assert_eq!(merged.rooms().count(), 4);
        assert_eq!(merged.recipes().count(), 1);
        assert_eq!(merged.buildings().count(), 1);
        assert_eq!(merged.tech().count(), 1);
        assert_eq!(
            merged
                .sources
                .get("building:copper:smelter_house")
                .map(String::as_str),
            Some("copper:age")
        );
    }

    #[test]
    fn merged_entries_rebuild_validated_documents() {
        let root = TempRoot::new();
        let a = building_pack(&root.0, "alpha:pack", "alpha", 1);
        let b = building_pack(&root.0, "beta:pack", "beta", 2);
        let merged = merge_content_documents(&[a, b]).expect("merge");
        let documents = merged.content_documents();
        assert_eq!(documents.len(), merged.len());
        assert_eq!(documents.building_count(), 2);
        let ids: Vec<_> = documents.buildings.ids().collect();
        assert_eq!(ids, vec!["alpha:hall", "beta:hall"]);
        documents.validate_references().expect("references");
    }

    #[test]
    fn rebuilt_documents_validate_cross_pack_references() {
        let root = TempRoot::new();
        let material_pack = document_pack(&root.0, "alpha:pack", "alpha", 1.0);
        let user_pack = building_pack(&root.0, "beta:pack", "beta", 1);
        let merged = merge_content_documents(&[material_pack, user_pack]).expect("merge");
        let documents = merged.content_documents();
        assert_eq!(documents.material_count(), 1);
        assert_eq!(documents.building_count(), 1);
        documents.validate_references().expect("references");
    }

    fn building_pack(root: &Path, id: &str, namespace: &str, stories: u8) -> ContentPack {
        let dir = root.join(id.replace(':', "_"));
        fs::create_dir_all(&dir).expect("pack dir");
        fs::write(
            dir.join("buildings.json"),
            format!(
                r#"{{"format_version":1,"buildings":[{{"id":"{namespace}:hall","name_key":"content.building.hall","footprint":[2,2],"stories":{stories},"rooms":[],"materials":[]}}]}}"#
            ),
        )
        .expect("buildings");
        fs::write(
            dir.join("mod.json"),
            format!(
                r#"{{"format_version":1,"id":"{id}","version":"0.1.0","namespace":"{namespace}"}}"#
            ),
        )
        .expect("mod");
        ContentPack {
            id: id.to_string(),
            version: "0.1.0".to_string(),
            namespace: namespace.to_string(),
            provides: Vec::new(),
            requires: Vec::new(),
            path: dir,
        }
    }

    #[test]
    fn new_document_kinds_merge_and_conflict() {
        let root = TempRoot::new();
        let a = building_pack(&root.0, "alpha:pack", "alpha", 1);
        let b = building_pack(&root.0, "beta:pack", "beta", 2);
        let merged = merge_content_documents(&[a.clone(), b.clone()]).expect("disjoint");
        assert_eq!(merged.buildings().count(), 2);
        assert_eq!(merged.building("beta:hall").expect("hall").stories, 2);

        fs::write(
            b.path.join("buildings.json"),
            r#"{"format_version":1,"buildings":[{"id":"alpha:hall","name_key":"content.building.hall","footprint":[2,2],"stories":9,"rooms":[],"materials":[]}]}"#,
        )
        .expect("overwrite");
        let error = merge_content_documents(&[a, b]).expect_err("conflict");
        assert_eq!(error.code(), "content.merge_conflict");
        match error {
            MergeError::Conflict(conflict) => assert_eq!(conflict.kind, "building"),
            other => panic!("expected conflict, got {other}"),
        }
    }
}
