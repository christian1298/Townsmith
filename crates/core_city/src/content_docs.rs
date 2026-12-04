//! Pack content documents v1: `materials.json`, `props.json`, and `rooms.json`.
//!
//! Phase 7's registry merge ([`crate::content_merge::merge_packs`]) folds
//! `content_registry.json` identity manifests. This module is the sibling half:
//! it parses the actual definition documents a pack ships, reusing the
//! validated [`MaterialDef`], [`PropDef`], and [`RoomDef`] models from
//! [`crate::registry`] rather than duplicating them. The same parse and
//! validation path backs the bundled base content, a single pack directory, and
//! a deterministic multi-pack merge.
//!
//! # Documents
//!
//! Each document is a JSON object with a `format_version` and one collection
//! array. Unknown fields are rejected at every level.
//!
//! ```json
//! {
//!   "format_version": 1,
//!   "materials": [
//!     {
//!       "id": "example:copper_sheet",
//!       "name_key": "content.material.copper_sheet",
//!       "category": "metal",
//!       "density_kg_m3": 8960,
//!       "color": [0.72, 0.42, 0.24],
//!       "cost_per_litre": 0.3,
//!       "tags": ["finish", "conductive"],
//!       "draft": true
//!     }
//!   ]
//! }
//! ```
//!
//! `props.json` uses `{"format_version": 1, "props": [...]}` and `rooms.json`
//! uses `{"format_version": 1, "rooms": [...]}`. A missing file is an empty
//! document, not an error, so a pack that only adds materials needs no prop or
//! room files.
//!
//! # Limits and codes
//!
//! | Limit | Value |
//! |---|---|
//! | Bytes per document | [`MAX_CONTENT_DOC_BYTES`] (4 MiB) |
//! | Entries per document | [`MAX_CONTENT_DOC_ENTRIES`] (4096) |
//!
//! | Code | Meaning |
//! |---|---|
//! | `docs.io` | The file exists but could not be opened or read |
//! | `docs.invalid_json` | Malformed JSON, an unknown field, non-UTF-8, or a schema-invalid definition |
//! | `docs.unsupported_version` | `format_version` is not [`CONTENT_DOC_FORMAT_VERSION`] |
//! | `docs.duplicate_id` | Two entries in one document share an ID |
//! | `docs.invalid_id` | An ID does not match the namespaced v1 pattern |
//! | `docs.too_large` | A document exceeds [`MAX_CONTENT_DOC_BYTES`] |
//! | `docs.too_many_entries` | A document exceeds [`MAX_CONTENT_DOC_ENTRIES`] |
//!
//! # Scope
//!
//! This module reads and validates documents only. It does not apply them to a
//! live world, compile them into a [`crate::registry::ContentRegistry`], merge
//! them ([`crate::content_merge::merge_content_documents`] does), validate
//! cross-pack references, or define schemas for recipes, buildings, tech nodes,
//! or jobs. Document IDs are unique within their own file; an ID shared across
//! kinds is left to registry validation and merge, which key on `(kind, id)`.
//!
//! # Example
//!
//! ```
//! use std::path::Path;
//!
//! use core_city::content_docs::{ContentDocuments, DocumentKind};
//!
//! let pack = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods/example");
//! let documents = ContentDocuments::from_pack_dir(&pack).expect("valid pack");
//! assert_eq!(documents.material_count(), 3);
//! assert_eq!(documents.prop_count(), 3);
//! assert_eq!(documents.room_count(), 2);
//! assert_eq!(DocumentKind::Material.file_name(), "materials.json");
//! ```

use std::collections::BTreeSet;
use std::error::Error;
use std::fmt;
use std::fs::File;
use std::io::{self, Read};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::registry::{
    validate_material, validate_prop, validate_room, MaterialDef, PropDef, RegistryError, RoomDef,
    CONTENT_FORMAT_VERSION,
};

/// Content document version understood by this build.
///
/// Document versions track [`CONTENT_FORMAT_VERSION`]; both are `1`.
pub const CONTENT_DOC_FORMAT_VERSION: u32 = CONTENT_FORMAT_VERSION;

/// Canonical materials document file name inside a pack directory.
pub const MATERIALS_FILE_NAME: &str = "materials.json";

/// Canonical props document file name inside a pack directory.
pub const PROPS_FILE_NAME: &str = "props.json";

/// Canonical rooms document file name inside a pack directory.
pub const ROOMS_FILE_NAME: &str = "rooms.json";

/// Largest single content document accepted, in bytes (4 MiB).
pub const MAX_CONTENT_DOC_BYTES: usize = 4 * 1024 * 1024;

/// Largest entry count accepted in one content document.
pub const MAX_CONTENT_DOC_ENTRIES: usize = 4096;

/// The three v1 content document kinds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
#[repr(u8)]
pub enum DocumentKind {
    /// `materials.json`; entries are [`MaterialDef`].
    Material = 0,
    /// `props.json`; entries are [`PropDef`].
    Prop = 1,
    /// `rooms.json`; entries are [`RoomDef`].
    Room = 2,
}

impl DocumentKind {
    /// Every kind, in deterministic merge order.
    pub const ALL: [Self; 3] = [Self::Material, Self::Prop, Self::Room];

    /// Stable lowercase label used by merge keys and diagnostics.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Material => "material",
            Self::Prop => "prop",
            Self::Room => "room",
        }
    }

    /// Canonical file name inside a pack directory.
    #[must_use]
    pub const fn file_name(self) -> &'static str {
        match self {
            Self::Material => MATERIALS_FILE_NAME,
            Self::Prop => PROPS_FILE_NAME,
            Self::Room => ROOMS_FILE_NAME,
        }
    }
}

impl fmt::Display for DocumentKind {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

/// One parsed and validated document entry.
#[derive(Debug, Clone, PartialEq)]
pub enum DocumentEntry {
    /// A material from `materials.json`.
    Material(MaterialDef),
    /// A prop from `props.json`.
    Prop(PropDef),
    /// A room from `rooms.json`.
    Room(RoomDef),
}

impl DocumentEntry {
    /// Kind of this entry.
    #[must_use]
    pub const fn kind(&self) -> DocumentKind {
        match self {
            Self::Material(_) => DocumentKind::Material,
            Self::Prop(_) => DocumentKind::Prop,
            Self::Room(_) => DocumentKind::Room,
        }
    }

    /// Namespaced content ID of this entry.
    #[must_use]
    pub fn id(&self) -> &str {
        match self {
            Self::Material(definition) => &definition.id,
            Self::Prop(definition) => &definition.id,
            Self::Room(definition) => &definition.id,
        }
    }
}

/// A parsed `materials.json` document.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MaterialsDocument {
    /// Document version; only [`CONTENT_DOC_FORMAT_VERSION`] is supported.
    pub format_version: u32,
    /// Material definitions in source order.
    pub materials: Vec<MaterialDef>,
}

/// A parsed `props.json` document.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PropsDocument {
    /// Document version; only [`CONTENT_DOC_FORMAT_VERSION`] is supported.
    pub format_version: u32,
    /// Prop definitions in source order.
    pub props: Vec<PropDef>,
}

/// A parsed `rooms.json` document.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RoomsDocument {
    /// Document version; only [`CONTENT_DOC_FORMAT_VERSION`] is supported.
    pub format_version: u32,
    /// Room definitions in source order.
    pub rooms: Vec<RoomDef>,
}

macro_rules! document_impl {
    ($document:ident, $field:ident, $file_name:expr, $count:ident, $entry:ty, $validate:path) => {
        impl $document {
            /// An empty v1 document, used when a pack omits the file.
            #[must_use]
            pub fn empty() -> Self {
                Self {
                    format_version: CONTENT_DOC_FORMAT_VERSION,
                    $field: Vec::new(),
                }
            }

            /// Parse and validate one document body.
            ///
            /// # Errors
            ///
            /// Returns [`DocumentError::InvalidDocument`] for malformed JSON,
            /// unknown fields, or schema-invalid entries,
            /// [`DocumentError::UnsupportedVersion`] for a version other than
            /// [`CONTENT_DOC_FORMAT_VERSION`], [`DocumentError::DuplicateId`]
            /// for a repeated ID, [`DocumentError::InvalidId`] for a malformed
            /// namespaced ID, and [`DocumentError::TooManyEntries`] above
            /// [`MAX_CONTENT_DOC_ENTRIES`].
            pub fn from_json(json: &str) -> Result<Self, DocumentError> {
                let document: Self = serde_json::from_str(json).map_err(|error| {
                    DocumentError::invalid_document($file_name, error.to_string())
                })?;
                document.validate()?;
                Ok(document)
            }

            /// Re-check the version, entry cap, and every definition.
            ///
            /// # Errors
            ///
            /// Returns the validation errors documented on [`Self::from_json`].
            pub fn validate(&self) -> Result<(), DocumentError> {
                check_document_header($file_name, self.format_version, self.$field.len())?;
                index_entries::<$entry>($file_name, &self.$field, $validate)
            }

            /// IDs in source order.
            pub fn ids(&self) -> impl Iterator<Item = &str> {
                self.$field.iter().map(|definition| definition.id.as_str())
            }

            /// Number of definitions in the document.
            #[must_use]
            pub fn $count(&self) -> usize {
                self.$field.len()
            }

            /// Whether the document holds no definitions.
            #[must_use]
            pub fn is_empty(&self) -> bool {
                self.$field.is_empty()
            }
        }
    };
}

document_impl!(
    MaterialsDocument,
    materials,
    MATERIALS_FILE_NAME,
    material_count,
    MaterialDef,
    validate_material
);
document_impl!(
    PropsDocument,
    props,
    PROPS_FILE_NAME,
    prop_count,
    PropDef,
    validate_prop
);
document_impl!(
    RoomsDocument,
    rooms,
    ROOMS_FILE_NAME,
    room_count,
    RoomDef,
    validate_room
);

/// The three validated v1 documents of one pack.
#[derive(Debug, Clone, PartialEq)]
pub struct ContentDocuments {
    /// `materials.json`.
    pub materials: MaterialsDocument,
    /// `props.json`.
    pub props: PropsDocument,
    /// `rooms.json`.
    pub rooms: RoomsDocument,
}

impl ContentDocuments {
    /// Three empty documents.
    #[must_use]
    pub fn empty() -> Self {
        Self {
            materials: MaterialsDocument::empty(),
            props: PropsDocument::empty(),
            rooms: RoomsDocument::empty(),
        }
    }

    /// Read and validate the three canonical files inside `dir`.
    ///
    /// A missing file (or a missing directory) yields an empty document for
    /// that kind. Each file is read through a size-capped reader and must be
    /// UTF-8 and valid JSON.
    ///
    /// # Errors
    ///
    /// Returns [`DocumentError::Io`] when a file exists but cannot be read,
    /// [`DocumentError::TooLarge`] above [`MAX_CONTENT_DOC_BYTES`], and the
    /// per-document parse and validation errors from
    /// [`MaterialsDocument::from_json`] and its siblings.
    pub fn from_pack_dir(dir: &Path) -> Result<Self, DocumentError> {
        let materials = match read_document(&dir.join(MATERIALS_FILE_NAME), MATERIALS_FILE_NAME)? {
            Some(json) => MaterialsDocument::from_json(&json)?,
            None => MaterialsDocument::empty(),
        };
        let props = match read_document(&dir.join(PROPS_FILE_NAME), PROPS_FILE_NAME)? {
            Some(json) => PropsDocument::from_json(&json)?,
            None => PropsDocument::empty(),
        };
        let rooms = match read_document(&dir.join(ROOMS_FILE_NAME), ROOMS_FILE_NAME)? {
            Some(json) => RoomsDocument::from_json(&json)?,
            None => RoomsDocument::empty(),
        };
        Ok(Self {
            materials,
            props,
            rooms,
        })
    }

    /// Parse and validate three in-memory document bodies.
    ///
    /// The argument order is materials, props, rooms; the file-size cap only
    /// applies to [`Self::from_pack_dir`].
    ///
    /// # Errors
    ///
    /// Returns the first document's parse or validation error.
    pub fn from_json_strs(
        materials_json: &str,
        props_json: &str,
        rooms_json: &str,
    ) -> Result<Self, DocumentError> {
        Ok(Self {
            materials: MaterialsDocument::from_json(materials_json)?,
            props: PropsDocument::from_json(props_json)?,
            rooms: RoomsDocument::from_json(rooms_json)?,
        })
    }

    /// Number of material definitions.
    #[must_use]
    pub fn material_count(&self) -> usize {
        self.materials.material_count()
    }

    /// Number of prop definitions.
    #[must_use]
    pub fn prop_count(&self) -> usize {
        self.props.prop_count()
    }

    /// Number of room definitions.
    #[must_use]
    pub fn room_count(&self) -> usize {
        self.rooms.room_count()
    }

    /// Total number of definitions across the three documents.
    #[must_use]
    pub fn len(&self) -> usize {
        self.material_count() + self.prop_count() + self.room_count()
    }

    /// Whether all three documents are empty.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    /// Material with `id`, if the pack defines it.
    #[must_use]
    pub fn material(&self, id: &str) -> Option<&MaterialDef> {
        self.materials
            .materials
            .iter()
            .find(|definition| definition.id == id)
    }

    /// Prop with `id`, if the pack defines it.
    #[must_use]
    pub fn prop(&self, id: &str) -> Option<&PropDef> {
        self.props
            .props
            .iter()
            .find(|definition| definition.id == id)
    }

    /// Room with `id`, if the pack defines it.
    #[must_use]
    pub fn room(&self, id: &str) -> Option<&RoomDef> {
        self.rooms
            .rooms
            .iter()
            .find(|definition| definition.id == id)
    }
}

/// Why a content document was rejected.
#[derive(Debug)]
pub enum DocumentError {
    /// A document exists but could not be opened or read.
    Io {
        /// File that failed.
        path: PathBuf,
        /// Underlying I/O error.
        source: io::Error,
    },
    /// A document exceeds [`MAX_CONTENT_DOC_BYTES`].
    TooLarge {
        /// File that exceeded the limit.
        path: PathBuf,
        /// Size found in bytes.
        bytes: u64,
        /// Maximum accepted size.
        limit: usize,
    },
    /// Malformed JSON, an unknown field, non-UTF-8 text, or a schema-invalid
    /// definition.
    InvalidDocument {
        /// Canonical document file name.
        document: &'static str,
        /// Short reason used in diagnostics.
        reason: String,
    },
    /// A document uses a format version this build cannot read.
    UnsupportedVersion {
        /// Canonical document file name.
        document: &'static str,
        /// Version found in the document.
        found: u32,
    },
    /// Two entries in one document share an ID.
    DuplicateId {
        /// Canonical document file name.
        document: &'static str,
        /// Repeated ID.
        id: String,
    },
    /// An ID does not match the namespaced v1 pattern.
    InvalidId {
        /// Canonical document file name.
        document: &'static str,
        /// Rejected ID.
        id: String,
    },
    /// A document exceeds [`MAX_CONTENT_DOC_ENTRIES`].
    TooManyEntries {
        /// Canonical document file name.
        document: &'static str,
        /// Entry count found.
        entries: usize,
        /// Maximum accepted count.
        limit: usize,
    },
}

impl DocumentError {
    /// Stable `docs.*` code for diagnostics and bridge payloads.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Io { .. } => "docs.io",
            Self::TooLarge { .. } => "docs.too_large",
            Self::InvalidDocument { .. } => "docs.invalid_json",
            Self::UnsupportedVersion { .. } => "docs.unsupported_version",
            Self::DuplicateId { .. } => "docs.duplicate_id",
            Self::InvalidId { .. } => "docs.invalid_id",
            Self::TooManyEntries { .. } => "docs.too_many_entries",
        }
    }

    fn invalid_document(document: &'static str, reason: impl Into<String>) -> Self {
        Self::InvalidDocument {
            document,
            reason: reason.into(),
        }
    }
}

impl fmt::Display for DocumentError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io { path, source } => {
                write!(formatter, "content document I/O at {}: {source}", path.display())
            }
            Self::TooLarge {
                path,
                bytes,
                limit,
            } => write!(
                formatter,
                "content document {} is {bytes} bytes; the limit is {limit}",
                path.display()
            ),
            Self::InvalidDocument { document, reason } => {
                write!(formatter, "{document}: invalid content document: {reason}")
            }
            Self::UnsupportedVersion { document, found } => write!(
                formatter,
                "{document}: unsupported content document version {found}; expected {CONTENT_DOC_FORMAT_VERSION}"
            ),
            Self::DuplicateId { document, id } => {
                write!(formatter, "{document}: duplicate content id {id}")
            }
            Self::InvalidId { document, id } => write!(
                formatter,
                "{document}: id {id:?} is not a namespaced content id"
            ),
            Self::TooManyEntries {
                document,
                entries,
                limit,
            } => write!(
                formatter,
                "{document}: {entries} entries; the limit is {limit}"
            ),
        }
    }
}

impl Error for DocumentError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Self::Io { source, .. } => Some(source),
            _ => None,
        }
    }
}

/// Enforce the version and entry cap shared by all three document kinds.
fn check_document_header(
    document: &'static str,
    format_version: u32,
    entries: usize,
) -> Result<(), DocumentError> {
    if format_version != CONTENT_DOC_FORMAT_VERSION {
        return Err(DocumentError::UnsupportedVersion {
            document,
            found: format_version,
        });
    }
    if entries > MAX_CONTENT_DOC_ENTRIES {
        return Err(DocumentError::TooManyEntries {
            document,
            entries,
            limit: MAX_CONTENT_DOC_ENTRIES,
        });
    }
    Ok(())
}

/// Validate entries in order, rejecting duplicates within this document.
fn index_entries<T>(
    document: &'static str,
    entries: &[T],
    validate: impl Fn(&T, &mut BTreeSet<String>) -> Result<(), RegistryError>,
) -> Result<(), DocumentError> {
    let mut ids = BTreeSet::new();
    for entry in entries {
        validate(entry, &mut ids).map_err(|error| map_registry_error(document, error))?;
    }
    Ok(())
}

/// Translate the shared registry validation into document codes.
fn map_registry_error(document: &'static str, error: RegistryError) -> DocumentError {
    match error {
        RegistryError::DuplicateId { id } => DocumentError::DuplicateId { document, id },
        RegistryError::InvalidId { id, .. } => DocumentError::InvalidId { document, id },
        other => DocumentError::invalid_document(document, other.to_string()),
    }
}

/// Read one size-capped UTF-8 document, or `None` when it does not exist.
fn read_document(path: &Path, document: &'static str) -> Result<Option<String>, DocumentError> {
    let file = match File::open(path) {
        Ok(file) => file,
        Err(source) if source.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(source) => {
            return Err(DocumentError::Io {
                path: path.to_path_buf(),
                source,
            });
        }
    };
    let mut reader = file.take(MAX_CONTENT_DOC_BYTES as u64 + 1);
    let mut bytes = Vec::new();
    reader
        .read_to_end(&mut bytes)
        .map_err(|source| DocumentError::Io {
            path: path.to_path_buf(),
            source,
        })?;
    let bytes_len = bytes.len();
    if bytes_len > MAX_CONTENT_DOC_BYTES {
        return Err(DocumentError::TooLarge {
            path: path.to_path_buf(),
            bytes: bytes_len as u64,
            limit: MAX_CONTENT_DOC_BYTES,
        });
    }
    String::from_utf8(bytes).map(Some).map_err(|error| {
        DocumentError::invalid_document(document, format!("file is not valid UTF-8: {error}"))
    })
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    use serde_json::{json, Value};

    use super::*;
    use crate::registry::MaterialCategory;

    static NEXT: AtomicU64 = AtomicU64::new(0);

    /// Self-cleaning pack directory, unique per process and test.
    struct TempPackDir(PathBuf);

    impl TempPackDir {
        fn new(label: &str) -> Self {
            let unique = NEXT.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-content-docs-{}-{unique}-{label}",
                std::process::id()
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("temp pack directory");
            Self(path)
        }

        fn path(&self) -> &Path {
            &self.0
        }

        fn write(&self, name: &str, contents: &str) {
            fs::write(self.0.join(name), contents).expect("write document");
        }

        fn write_json(&self, name: &str, value: &Value) {
            self.write(
                name,
                &serde_json::to_string(value).expect("serialize document"),
            );
        }
    }

    impl Drop for TempPackDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn pack_dir(name: &str) -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../content/mods")
            .join(name)
    }

    fn material(id: &str) -> Value {
        json!({
            "id": id,
            "name_key": "content.material.test",
            "category": "wood",
            "density_kg_m3": 700,
            "color": [0.5, 0.4, 0.2],
            "cost_per_litre": 0.1,
            "tags": ["test"]
        })
    }

    fn materials_document(materials: Vec<Value>) -> Value {
        json!({ "format_version": 1, "materials": materials })
    }

    fn room(id: &str) -> Value {
        json!({
            "id": id,
            "name_key": "content.room.test",
            "category": "living",
            "min_area_m2": 9,
            "required_tags": ["bed"]
        })
    }

    fn rooms_document(rooms: Vec<Value>) -> Value {
        json!({ "format_version": 1, "rooms": rooms })
    }

    fn prop(id: &str, room_id: &str) -> Value {
        json!({
            "id": id,
            "name_key": "content.prop.test",
            "footprint_m": [1.6, 2.0],
            "height_m": 0.6,
            "cost": 10,
            "allowed_rooms": [room_id],
            "tags": ["sleep"]
        })
    }

    fn props_document(props: Vec<Value>) -> Value {
        json!({ "format_version": 1, "props": props })
    }

    #[test]
    fn real_example_and_copper_packs_match_their_files() {
        let example = ContentDocuments::from_pack_dir(&pack_dir("example")).expect("example pack");
        assert_eq!(example.material_count(), 3);
        assert_eq!(example.prop_count(), 3);
        assert_eq!(example.room_count(), 2);
        assert_eq!(example.len(), 8);
        let copper_sheet = example
            .material("example:copper_sheet")
            .expect("copper sheet");
        assert_eq!(copper_sheet.category, MaterialCategory::Metal);
        assert_eq!(copper_sheet.density_kg_m3, 8960.0);
        assert_eq!(
            example
                .room("example:smelter_hall")
                .expect("room")
                .min_area_m2,
            30.0
        );
        assert_eq!(
            example
                .prop("example:copper_smelter")
                .expect("prop")
                .footprint_m,
            [2.0, 2.0]
        );

        let copper = ContentDocuments::from_pack_dir(&pack_dir("copper-age")).expect("copper pack");
        assert_eq!(copper.material_count(), 3);
        assert_eq!(copper.prop_count(), 3);
        assert_eq!(copper.room_count(), 2);
        assert_eq!(copper.len(), 8);
        assert_eq!(
            copper
                .material("copper:copper_ore")
                .expect("ore")
                .density_kg_m3,
            2600.0
        );
        assert!(copper.room("copper:ingot_store").is_some());

        // Every document reports its own version, and kind labels are stable.
        assert_eq!(example.materials.format_version, CONTENT_DOC_FORMAT_VERSION);
        assert_eq!(DocumentKind::Material.as_str(), "material");
        assert_eq!(DocumentKind::Prop.as_str(), "prop");
        assert_eq!(DocumentKind::Room.as_str(), "room");
        assert_eq!(DocumentKind::Prop.file_name(), PROPS_FILE_NAME);
    }

    #[test]
    fn missing_files_are_empty_documents() {
        let dir = TempPackDir::new("missing");
        let documents = ContentDocuments::from_pack_dir(dir.path()).expect("empty pack");
        assert!(documents.is_empty());
        assert_eq!(documents.len(), 0);
        assert_eq!(
            documents.materials.format_version,
            CONTENT_DOC_FORMAT_VERSION
        );
        assert_eq!(documents.props.props.len(), 0);
        assert_eq!(documents.rooms.rooms.len(), 0);

        // A directory that does not exist reads as three missing files.
        let absent =
            ContentDocuments::from_pack_dir(&dir.path().join("absent")).expect("absent directory");
        assert!(absent.is_empty());
    }

    #[test]
    fn a_single_missing_file_is_empty_while_others_parse() {
        let dir = TempPackDir::new("partial");
        dir.write_json(
            "materials.json",
            &materials_document(vec![material("test:plank")]),
        );
        dir.write_json("rooms.json", &rooms_document(vec![room("test:room")]));

        let documents = ContentDocuments::from_pack_dir(dir.path()).expect("partial pack");
        assert_eq!(documents.material_count(), 1);
        assert_eq!(documents.prop_count(), 0);
        assert_eq!(documents.room_count(), 1);
        assert!(documents.prop("test:prop").is_none());
    }

    #[test]
    fn malformed_json_and_unknown_fields_are_rejected() {
        let dir = TempPackDir::new("invalid-json");
        dir.write("materials.json", "{ not json");
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("malformed JSON");
        assert_eq!(error.code(), "docs.invalid_json");
        assert!(error.to_string().contains(MATERIALS_FILE_NAME));
        assert!(error.source().is_none());

        let dir = TempPackDir::new("unknown-field");
        let mut entry = material("test:plank");
        entry["slots"] = json!(2);
        dir.write_json("materials.json", &materials_document(vec![entry]));
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("unknown field");
        assert_eq!(error.code(), "docs.invalid_json");
        assert!(error.to_string().contains("unknown field"));

        // A schema-range failure is also a document-schema failure.
        let dir = TempPackDir::new("bad-number");
        let mut entry = material("test:plank");
        entry["density_kg_m3"] = json!(-1);
        dir.write_json("materials.json", &materials_document(vec![entry]));
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("negative density");
        assert_eq!(error.code(), "docs.invalid_json");
        assert!(error.to_string().contains("density_kg_m3"));
    }

    #[test]
    fn non_utf8_document_is_rejected() {
        let dir = TempPackDir::new("utf8");
        fs::write(dir.path().join("rooms.json"), [0xff, 0xfe, 0x00]).expect("binary document");
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("non-UTF-8");
        assert_eq!(error.code(), "docs.invalid_json");
        assert!(error.to_string().contains("UTF-8"));
    }

    #[test]
    fn unsupported_version_is_rejected() {
        for version in [0, 2] {
            let dir = TempPackDir::new("version");
            dir.write_json(
                "props.json",
                &json!({ "format_version": version, "props": [] }),
            );
            let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("bad version");
            assert_eq!(error.code(), "docs.unsupported_version");
            assert!(matches!(
                error,
                DocumentError::UnsupportedVersion { found, .. } if found == version
            ));
        }
    }

    #[test]
    fn duplicate_ids_are_rejected_per_document() {
        let dir = TempPackDir::new("duplicate");
        dir.write_json(
            "materials.json",
            &materials_document(vec![material("test:plank"), material("test:plank")]),
        );
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("duplicate material");
        assert_eq!(error.code(), "docs.duplicate_id");
        match error {
            DocumentError::DuplicateId { document, id } => {
                assert_eq!(document, MATERIALS_FILE_NAME);
                assert_eq!(id, "test:plank");
            }
            other => panic!("expected duplicate id, got {other}"),
        }

        // The same ID in a different document is not a document-level duplicate.
        let dir = TempPackDir::new("cross-kind");
        dir.write_json(
            "materials.json",
            &materials_document(vec![material("test:shared")]),
        );
        dir.write_json("rooms.json", &rooms_document(vec![room("test:shared")]));
        let documents = ContentDocuments::from_pack_dir(dir.path()).expect("cross-kind ids");
        assert_eq!(documents.len(), 2);
    }

    #[test]
    fn malformed_ids_are_rejected() {
        for bad_id in [
            "plank",
            ":plank",
            "test:",
            "Test:plank",
            "test:Plank",
            "test:plank extra",
            "test:one:two",
        ] {
            let dir = TempPackDir::new("bad-id");
            dir.write_json(
                "materials.json",
                &materials_document(vec![material(bad_id)]),
            );
            let error = ContentDocuments::from_pack_dir(dir.path()).expect_err(bad_id);
            assert_eq!(error.code(), "docs.invalid_id", "{bad_id}: {error}");
            assert!(matches!(
                error,
                DocumentError::InvalidId { id, .. } if id == bad_id
            ));
        }
    }

    #[test]
    fn oversized_documents_are_rejected() {
        let dir = TempPackDir::new("too-large");
        let bytes = vec![b' '; MAX_CONTENT_DOC_BYTES + 1];
        fs::write(dir.path().join("materials.json"), &bytes).expect("large document");
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("too large");
        assert_eq!(error.code(), "docs.too_large");
        assert!(matches!(
            error,
            DocumentError::TooLarge { bytes, limit, .. }
                if bytes == (MAX_CONTENT_DOC_BYTES + 1) as u64 && limit == MAX_CONTENT_DOC_BYTES
        ));
    }

    #[test]
    fn entry_cap_is_enforced() {
        let dir = TempPackDir::new("too-many");
        let materials: Vec<Value> = (0..=MAX_CONTENT_DOC_ENTRIES)
            .map(|index| material(&format!("test:m{index}")))
            .collect();
        dir.write_json("materials.json", &materials_document(materials));
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("entry cap");
        assert_eq!(error.code(), "docs.too_many_entries");
        assert!(matches!(
            error,
            DocumentError::TooManyEntries { entries, limit, .. }
                if entries == MAX_CONTENT_DOC_ENTRIES + 1 && limit == MAX_CONTENT_DOC_ENTRIES
        ));

        // Exactly at the cap is accepted.
        let dir = TempPackDir::new("at-cap");
        let materials: Vec<Value> = (0..MAX_CONTENT_DOC_ENTRIES)
            .map(|index| material(&format!("test:m{index}")))
            .collect();
        dir.write_json("materials.json", &materials_document(materials));
        let documents = ContentDocuments::from_pack_dir(dir.path()).expect("at cap");
        assert_eq!(documents.material_count(), MAX_CONTENT_DOC_ENTRIES);
    }

    #[test]
    fn unreadable_document_reports_io() {
        let dir = TempPackDir::new("io");
        // A directory in place of the document cannot be read as a file.
        fs::create_dir(dir.path().join("props.json")).expect("directory document");
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("io");
        assert_eq!(error.code(), "docs.io");
        assert!(error.source().is_some());
    }

    #[test]
    fn in_memory_documents_match_the_directory_path() {
        let dir = TempPackDir::new("memory");
        let materials = serde_json::to_string(&materials_document(vec![material("test:plank")]))
            .expect("materials");
        let rooms = serde_json::to_string(&rooms_document(vec![room("test:room")])).expect("rooms");
        let props = serde_json::to_string(&props_document(vec![prop("test:prop", "test:room")]))
            .expect("props");
        dir.write("materials.json", &materials);
        dir.write("rooms.json", &rooms);
        dir.write("props.json", &props);

        let from_disk = ContentDocuments::from_pack_dir(dir.path()).expect("disk");
        let in_memory =
            ContentDocuments::from_json_strs(&materials, &props, &rooms).expect("in memory");
        assert_eq!(from_disk, in_memory);
        assert_eq!(
            from_disk.prop("test:prop").expect("prop").allowed_rooms,
            ["test:room"]
        );
    }

    #[test]
    fn error_codes_are_stable_and_namespaced() {
        let dir = TempPackDir::new("codes");
        dir.write("materials.json", "{}");
        let error = ContentDocuments::from_pack_dir(dir.path()).expect_err("missing collections");
        assert_eq!(error.code(), "docs.invalid_json");
        for code in [
            "docs.io",
            "docs.invalid_json",
            "docs.unsupported_version",
            "docs.duplicate_id",
            "docs.invalid_id",
            "docs.too_large",
            "docs.too_many_entries",
        ] {
            assert!(code.starts_with("docs."), "{code}");
        }
    }
}
