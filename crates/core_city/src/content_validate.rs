//! Shared pack-tree validation for the CLI and the runtime.
//!
//! `townsmith-content validate` and the server/Godot runtime must agree on
//! every pack question: how many packs exist, which documents each one ships,
//! the merged namespaced ID set, the load order, and the runtime checksum.
//! [`validate_content_tree`] is the one implementation of that answer. It runs
//! the same steps as the runtime entry points:
//!
//! 1. resolve the deterministic load order,
//! 2. read and validate every pack's six documents exactly once,
//! 3. merge them with the `(kind, id)` conflict rule, and
//! 4. build a [`RuntimeContent`] over an empty base, which re-validates
//!    cross-pack references and produces [`RuntimeContent::documents_checksum`].
//!
//! The CLI only formats the result; it does not parse documents or recompute
//! counts. That keeps a pack that validates clean from failing (or producing a
//! different identity) when the runtime loads it.
//!
//! # Failure shape
//!
//! Failures keep the existing stable code and pack attribution:
//!
//! | Code | Pack |
//! |---|---|
//! | `content.*` loader/order codes | the pack named by the error path, else `-` |
//! | `docs.*` document codes | the pack whose document failed, or that defines the entry |
//! | `content.merge_conflict` | the second pack in load order |
//! | `runtime.*` codes | `-` (unreachable for a merged, empty-base tree) |
//!
//! # Scope
//!
//! Read-only: no save, world, or Godot state is touched.
//!
//! # Example
//!
//! ```
//! use std::path::Path;
//!
//! use core_city::content_loader::discover_packs;
//! use core_city::content_validate::validate_content_tree;
//!
//! let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/mod");
//! let packs = discover_packs(&root).expect("packs");
//! let tree = validate_content_tree(&packs).expect("valid tree");
//!
//! assert_eq!(tree.packs.len(), 1);
//! assert!(tree.checksum.starts_with("blake3:"));
//! assert_eq!(tree.documents.total(), tree.ids.len());
//! ```

use std::path::{Path, PathBuf};

use crate::content_docs::{ContentDocuments, DocumentError};
use crate::content_loader::{ContentPack, LoadError};
use crate::content_merge::{read_document_sources, DocumentSourceError, DocumentSources};
use crate::runtime_content::{DefinitionCounts, RuntimeContent, RuntimeContentError};

/// One pack after its documents were read in load order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContentPackSummary {
    /// Pack ID in the existing mod-ID grammar.
    pub id: String,
    /// Semver-like pack version.
    pub version: String,
    /// Pack directory the documents came from.
    pub path: PathBuf,
    /// Per-kind definition counts found in this pack.
    pub documents: DefinitionCounts,
}

/// The shared CLI/runtime view of one pack tree.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContentTree {
    /// Packs in resolved load order.
    pub packs: Vec<ContentPackSummary>,
    /// Merged per-kind definition counts.
    pub documents: DefinitionCounts,
    /// Sorted, deduplicated namespaced definition IDs.
    pub ids: Vec<String>,
    /// Resolved pack IDs, dependencies before dependents.
    pub order: Vec<String>,
    /// Canonical `blake3:<64 hex>` runtime checksum.
    pub checksum: String,
}

impl ContentTree {
    /// Number of non-empty document files across every pack.
    ///
    /// This matches the CLI's historical `documents` total (not the merged
    /// definition count).
    #[must_use]
    pub fn document_files(&self) -> usize {
        self.packs
            .iter()
            .map(|pack| pack.documents.document_files())
            .sum()
    }
}

/// A fail-closed validation result with stable code and pack attribution.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContentTreeError {
    /// Stable `content.*`, `docs.*`, or `runtime.*` code.
    pub code: String,
    /// Pack the failure belongs to, or `-` when no pack owns it.
    pub pack: String,
    /// Single-line diagnostic detail.
    pub detail: String,
}

impl ContentTreeError {
    /// Attribute one discovery or load-order error to a pack when the error
    /// names a path inside that pack.
    #[must_use]
    pub fn from_load(error: &LoadError, packs: &[ContentPack]) -> Self {
        let pack = error
            .path()
            .and_then(|path| {
                packs
                    .iter()
                    .find(|pack| same_path(&pack.path, path))
                    .map(|pack| pack.id.clone())
            })
            .unwrap_or_else(|| "-".to_string());
        Self {
            code: error.code().to_string(),
            pack,
            detail: one_line(&error.to_string()),
        }
    }
}

/// Read, merge, validate, and checksum every pack in `packs`.
///
/// `packs` is a discovered pack slice; order resolution, document reading, the
/// merge conflict rule, cross-reference validation, and the checksum all use
/// the runtime's own code.
///
/// # Errors
///
/// Returns [`ContentTreeError`] with the loader, document, merge, or runtime
/// code and the pack that owns the failure.
pub fn validate_content_tree(packs: &[ContentPack]) -> Result<ContentTree, ContentTreeError> {
    let sources = read_document_sources(packs).map_err(|error| source_error(error, packs))?;
    let documents = sources.content_documents();
    let runtime = RuntimeContent::build(&ContentDocuments::empty(), Some(&documents))
        .map_err(|error| runtime_error(error, &sources))?;

    let counts = runtime.definition_counts();
    let summaries = sources
        .packs
        .iter()
        .map(|pack| ContentPackSummary {
            id: pack.pack.id.clone(),
            version: pack.pack.version.clone(),
            path: pack.pack.path.clone(),
            documents: counts_of(&pack.documents),
        })
        .collect();
    Ok(ContentTree {
        packs: summaries,
        documents: counts,
        ids: runtime.definition_ids(),
        order: sources.order,
        checksum: runtime.documents_checksum(),
    })
}

fn counts_of(documents: &ContentDocuments) -> DefinitionCounts {
    DefinitionCounts {
        materials: documents.material_count(),
        props: documents.prop_count(),
        rooms: documents.room_count(),
        recipes: documents.recipe_count(),
        buildings: documents.building_count(),
        tech: documents.tech_count(),
    }
}

fn source_error(error: DocumentSourceError, packs: &[ContentPack]) -> ContentTreeError {
    match error {
        DocumentSourceError::Load(error) => ContentTreeError::from_load(&error, packs),
        DocumentSourceError::Documents { pack, error } => ContentTreeError {
            code: error.code().to_string(),
            pack,
            detail: one_line(&error.to_string()),
        },
        DocumentSourceError::Conflict(conflict) => ContentTreeError {
            code: "content.merge_conflict".to_string(),
            pack: conflict.second_pack.clone(),
            detail: one_line(&conflict.to_string()),
        },
    }
}

fn runtime_error(error: RuntimeContentError, sources: &DocumentSources) -> ContentTreeError {
    match error {
        RuntimeContentError::InvalidDocuments(document) => ContentTreeError {
            code: document.code().to_string(),
            pack: attribute_document(&document, sources),
            detail: one_line(&document.to_string()),
        },
        other => ContentTreeError {
            code: other.code().to_string(),
            pack: "-".to_string(),
            detail: one_line(&other.to_string()),
        },
    }
}

/// Attribute a document error to the pack that owns the named entry, or whose
/// directory contains the failing file for I/O errors.
fn attribute_document(error: &DocumentError, sources: &DocumentSources) -> String {
    let pack = match error {
        DocumentError::UnknownMaterial { entry, .. }
        | DocumentError::UnknownRoom { entry, .. }
        | DocumentError::UnknownBuilding { entry, .. }
        | DocumentError::UnknownTech { entry, .. } => sources
            .packs
            .iter()
            .find(|pack| defines(&pack.documents, entry))
            .map(|pack| pack.pack.id.clone()),
        DocumentError::Io { path, .. } | DocumentError::TooLarge { path, .. } => sources
            .packs
            .iter()
            .find(|pack| path.starts_with(&pack.pack.path))
            .map(|pack| pack.pack.id.clone()),
        _ => None,
    };
    pack.unwrap_or_else(|| "-".to_string())
}

fn defines(documents: &ContentDocuments, id: &str) -> bool {
    documents.material(id).is_some()
        || documents.prop(id).is_some()
        || documents.room(id).is_some()
        || documents.recipe(id).is_some()
        || documents.building(id).is_some()
        || documents.technology(id).is_some()
}

fn same_path(left: &Path, right: &Path) -> bool {
    left == right || normalized_path(left) == normalized_path(right)
}

fn normalized_path(path: &Path) -> PathBuf {
    path.canonicalize().unwrap_or_else(|_| path.to_path_buf())
}

fn one_line(detail: &str) -> String {
    detail.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn document_files_counts_non_empty_kinds() {
        let counts = DefinitionCounts {
            materials: 3,
            props: 0,
            rooms: 2,
            recipes: 0,
            buildings: 0,
            tech: 1,
        };
        assert_eq!(counts.document_files(), 3);
        assert_eq!(
            DefinitionCounts {
                materials: 0,
                props: 0,
                rooms: 0,
                recipes: 0,
                buildings: 0,
                tech: 0,
            }
            .document_files(),
            0
        );
    }

    #[test]
    fn example_pack_matches_the_runtime_identity() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/mod");
        let packs = crate::content_loader::discover_packs(&root).expect("packs");
        let tree = validate_content_tree(&packs).expect("valid tree");

        assert_eq!(tree.packs.len(), 1);
        assert_eq!(tree.packs[0].id, "tutorial:town");
        assert_eq!(tree.packs[0].documents.document_files(), 3);
        assert_eq!(tree.document_files(), 3);
        assert_eq!(tree.documents.total(), 3);
        assert_eq!(tree.ids.len(), 3);
        assert_eq!(tree.order, ["tutorial:town"]);
        assert!(tree.checksum.starts_with("blake3:"));
        assert_eq!(tree.checksum.len(), 71);
    }
}
