//! Pack content documents v1: `materials.json`, `props.json`, `rooms.json`,
//! `recipes.json`, `buildings.json`, and `tech.json`.
//!
//! Phase 7's registry merge ([`crate::content_merge::merge_packs`]) folds
//! `content_registry.json` identity manifests. This module is the sibling half:
//! it parses the actual definition documents a pack ships, reusing the
//! validated [`MaterialDef`], [`PropDef`], and [`RoomDef`] models from
//! [`crate::registry`] rather than duplicating them. Recipe, building, and tech
//! nodes are document-only models defined here because they are not part of the
//! runtime [`crate::registry::ContentRegistry`] yet. The same parse and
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
//! The collection keys and file names are:
//!
//! | File | Collection key | Entry |
//! |---|---|---|
//! | `materials.json` | `materials` | [`MaterialDef`] |
//! | `props.json` | `props` | [`PropDef`] |
//! | `rooms.json` | `rooms` | [`RoomDef`] |
//! | `recipes.json` | `recipes` | [`RecipeDef`] |
//! | `buildings.json` | `buildings` | [`BuildingDef`] |
//! | `tech.json` | `tech` | [`TechDef`] |
//!
//! A missing file is an empty document, not an error, so a pack that only adds
//! materials needs no other files.
//!
//! # Limits and codes
//!
//! | Limit | Value |
//! |---|---|
//! | Bytes per document | [`MAX_CONTENT_DOC_BYTES`] (4 MiB) |
//! | Entries per document | [`MAX_CONTENT_DOC_ENTRIES`] (4096) |
//! | Recipe/building quantity | `1..=1_000_000` |
//! | Recipe seconds | `1..=86_400` |
//! | Building footprint | `1..=128` per axis |
//! | Building stories | `1..=64` |
//! | Localization key | Non-blank, at most 96 bytes |
//! | Tech cost | `0..=100_000_000` |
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
//! | `docs.unknown_material` | A recipe or building references a material the merged set does not define |
//! | `docs.unknown_room` | A building references a room the merged set does not define |
//! | `docs.unknown_building` | A tech node unlocks a building the merged set does not define |
//! | `docs.unknown_tech` | A tech node requires a tech node the merged set does not define |
//!
//! # Scope
//!
//! This module reads, validates, and cross-checks documents only. It does not
//! apply them to a live world or compile them into a
//! [`crate::registry::ContentRegistry`]; merging is
//! [`crate::content_merge::merge_content_documents`]. References are checked
//! against the merged document set, not against bundled base content. Document
//! IDs are unique within their own file; an ID shared across kinds is left to
//! registry validation and merge, which key on `(kind, id)`.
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
    is_valid_id, validate_material, validate_prop, validate_room, MaterialDef, PropDef,
    RegistryError, RoomDef, CONTENT_FORMAT_VERSION,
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

/// Canonical recipes document file name inside a pack directory.
pub const RECIPES_FILE_NAME: &str = "recipes.json";

/// Canonical buildings document file name inside a pack directory.
pub const BUILDINGS_FILE_NAME: &str = "buildings.json";

/// Canonical tech document file name inside a pack directory.
pub const TECH_FILE_NAME: &str = "tech.json";

/// Largest single content document accepted, in bytes (4 MiB).
pub const MAX_CONTENT_DOC_BYTES: usize = 4 * 1024 * 1024;

/// Largest entry count accepted in one content document.
pub const MAX_CONTENT_DOC_ENTRIES: usize = 4096;

/// Largest material quantity accepted in a recipe or building entry.
pub const MAX_QUANTITY: u32 = 1_000_000;

/// Largest recipe duration accepted, in seconds.
pub const MAX_RECIPE_SECONDS: u32 = 86_400;

/// Largest building footprint axis accepted, in cells.
pub const MAX_BUILDING_FOOTPRINT: u16 = 128;

/// Largest building story count accepted.
pub const MAX_BUILDING_STORIES: u8 = 64;

/// Largest localization key accepted on a document entry, in bytes.
const MAX_NAME_KEY_BYTES: usize = 96;

/// Largest technology research cost accepted, in cost units.
const MAX_TECH_COST: u32 = 100_000_000;

/// The six v1 content document kinds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
#[repr(u8)]
pub enum DocumentKind {
    /// `materials.json`; entries are [`MaterialDef`].
    Material = 0,
    /// `props.json`; entries are [`PropDef`].
    Prop = 1,
    /// `rooms.json`; entries are [`RoomDef`].
    Room = 2,
    /// `recipes.json`; entries are [`RecipeDef`].
    Recipe = 3,
    /// `buildings.json`; entries are [`BuildingDef`].
    Building = 4,
    /// `tech.json`; entries are [`TechDef`].
    Tech = 5,
}

impl DocumentKind {
    /// Every kind, in deterministic merge order.
    pub const ALL: [Self; 6] = [
        Self::Material,
        Self::Prop,
        Self::Room,
        Self::Recipe,
        Self::Building,
        Self::Tech,
    ];

    /// Stable lowercase label used by merge keys and diagnostics.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Material => "material",
            Self::Prop => "prop",
            Self::Room => "room",
            Self::Recipe => "recipe",
            Self::Building => "building",
            Self::Tech => "tech",
        }
    }

    /// Canonical file name inside a pack directory.
    #[must_use]
    pub const fn file_name(self) -> &'static str {
        match self {
            Self::Material => MATERIALS_FILE_NAME,
            Self::Prop => PROPS_FILE_NAME,
            Self::Room => ROOMS_FILE_NAME,
            Self::Recipe => RECIPES_FILE_NAME,
            Self::Building => BUILDINGS_FILE_NAME,
            Self::Tech => TECH_FILE_NAME,
        }
    }
}

impl fmt::Display for DocumentKind {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

/// One material amount in a recipe input/output or a building bill of materials.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MaterialQuantity {
    /// Material content ID.
    pub material: String,
    /// Amount consumed or produced, in whole units.
    pub quantity: u32,
}

/// One recipe definition from `recipes.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecipeDef {
    /// Namespaced content ID.
    pub id: String,
    /// Localization key for the display name.
    pub name_key: String,
    /// Materials consumed when the recipe runs.
    pub inputs: Vec<MaterialQuantity>,
    /// Materials produced by one run. Must not be empty.
    pub outputs: Vec<MaterialQuantity>,
    /// Craft time for one run, in seconds.
    pub seconds: u32,
}

/// One building definition from `buildings.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BuildingDef {
    /// Namespaced content ID.
    pub id: String,
    /// Localization key for the display name.
    pub name_key: String,
    /// Footprint as `[width, depth]` in cells.
    pub footprint: [u16; 2],
    /// Number of above-ground stories.
    pub stories: u8,
    /// Room IDs the building provides.
    pub rooms: Vec<String>,
    /// Bill of materials for one complete building.
    pub materials: Vec<MaterialQuantity>,
}

/// One technology node definition from `tech.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TechDef {
    /// Namespaced content ID.
    pub id: String,
    /// Localization key for the display name.
    pub name_key: String,
    /// Research cost in abstract cost units.
    pub cost: u32,
    /// Tech nodes that must be researched first.
    pub requires: Vec<String>,
    /// Building IDs this node unlocks.
    pub unlocks: Vec<String>,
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
    /// A recipe from `recipes.json`.
    Recipe(RecipeDef),
    /// A building from `buildings.json`.
    Building(BuildingDef),
    /// A tech node from `tech.json`.
    Tech(TechDef),
}

impl DocumentEntry {
    /// Kind of this entry.
    #[must_use]
    pub const fn kind(&self) -> DocumentKind {
        match self {
            Self::Material(_) => DocumentKind::Material,
            Self::Prop(_) => DocumentKind::Prop,
            Self::Room(_) => DocumentKind::Room,
            Self::Recipe(_) => DocumentKind::Recipe,
            Self::Building(_) => DocumentKind::Building,
            Self::Tech(_) => DocumentKind::Tech,
        }
    }

    /// Namespaced content ID of this entry.
    #[must_use]
    pub fn id(&self) -> &str {
        match self {
            Self::Material(definition) => &definition.id,
            Self::Prop(definition) => &definition.id,
            Self::Room(definition) => &definition.id,
            Self::Recipe(definition) => &definition.id,
            Self::Building(definition) => &definition.id,
            Self::Tech(definition) => &definition.id,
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

/// A parsed `recipes.json` document.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecipesDocument {
    /// Document version; only [`CONTENT_DOC_FORMAT_VERSION`] is supported.
    pub format_version: u32,
    /// Recipe definitions in source order.
    pub recipes: Vec<RecipeDef>,
}

/// A parsed `buildings.json` document.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BuildingsDocument {
    /// Document version; only [`CONTENT_DOC_FORMAT_VERSION`] is supported.
    pub format_version: u32,
    /// Building definitions in source order.
    pub buildings: Vec<BuildingDef>,
}

/// A parsed `tech.json` document.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TechDocument {
    /// Document version; only [`CONTENT_DOC_FORMAT_VERSION`] is supported.
    pub format_version: u32,
    /// Technology node definitions in source order.
    #[serde(rename = "tech")]
    pub tech: Vec<TechDef>,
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
                let mut ids = BTreeSet::new();
                for definition in &self.$field {
                    $validate(definition, &mut ids)?;
                }
                Ok(())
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

fn validate_material_entry(
    definition: &MaterialDef,
    ids: &mut BTreeSet<String>,
) -> Result<(), DocumentError> {
    validate_material(definition, ids)
        .map_err(|error| map_registry_error(MATERIALS_FILE_NAME, error))
}

fn validate_prop_entry(
    definition: &PropDef,
    ids: &mut BTreeSet<String>,
) -> Result<(), DocumentError> {
    validate_prop(definition, ids).map_err(|error| map_registry_error(PROPS_FILE_NAME, error))
}

fn validate_room_entry(
    definition: &RoomDef,
    ids: &mut BTreeSet<String>,
) -> Result<(), DocumentError> {
    validate_room(definition, ids).map_err(|error| map_registry_error(ROOMS_FILE_NAME, error))
}

fn validate_recipe_entry(
    definition: &RecipeDef,
    ids: &mut BTreeSet<String>,
) -> Result<(), DocumentError> {
    validate_document_id(RECIPES_FILE_NAME, &definition.id, ids)?;
    validate_document_name_key(RECIPES_FILE_NAME, &definition.id, &definition.name_key)?;
    if definition.outputs.is_empty() {
        return Err(DocumentError::invalid_document(
            RECIPES_FILE_NAME,
            format!("recipe {} must produce at least one output", definition.id),
        ));
    }
    validate_quantities(
        RECIPES_FILE_NAME,
        &definition.id,
        "inputs",
        &definition.inputs,
    )?;
    validate_quantities(
        RECIPES_FILE_NAME,
        &definition.id,
        "outputs",
        &definition.outputs,
    )?;
    if definition.seconds == 0 || definition.seconds > MAX_RECIPE_SECONDS {
        return Err(DocumentError::invalid_document(
            RECIPES_FILE_NAME,
            format!(
                "recipe {} seconds must be 1..={MAX_RECIPE_SECONDS}, found {}",
                definition.id, definition.seconds
            ),
        ));
    }
    Ok(())
}

fn validate_building_entry(
    definition: &BuildingDef,
    ids: &mut BTreeSet<String>,
) -> Result<(), DocumentError> {
    validate_document_id(BUILDINGS_FILE_NAME, &definition.id, ids)?;
    validate_document_name_key(BUILDINGS_FILE_NAME, &definition.id, &definition.name_key)?;
    for axis in definition.footprint {
        if axis == 0 || axis > MAX_BUILDING_FOOTPRINT {
            return Err(DocumentError::invalid_document(
                BUILDINGS_FILE_NAME,
                format!(
                    "building {} footprint must be 1..={MAX_BUILDING_FOOTPRINT} per axis, found {axis}",
                    definition.id
                ),
            ));
        }
    }
    if definition.stories == 0 || definition.stories > MAX_BUILDING_STORIES {
        return Err(DocumentError::invalid_document(
            BUILDINGS_FILE_NAME,
            format!(
                "building {} stories must be 1..={MAX_BUILDING_STORIES}, found {}",
                definition.id, definition.stories
            ),
        ));
    }
    for room in &definition.rooms {
        validate_reference(BUILDINGS_FILE_NAME, room)?;
    }
    validate_quantities(
        BUILDINGS_FILE_NAME,
        &definition.id,
        "materials",
        &definition.materials,
    )
}

fn validate_tech_entry(
    definition: &TechDef,
    ids: &mut BTreeSet<String>,
) -> Result<(), DocumentError> {
    validate_document_id(TECH_FILE_NAME, &definition.id, ids)?;
    validate_document_name_key(TECH_FILE_NAME, &definition.id, &definition.name_key)?;
    if definition.cost > MAX_TECH_COST {
        return Err(DocumentError::invalid_document(
            TECH_FILE_NAME,
            format!(
                "tech {} cost must be <= {MAX_TECH_COST}, found {}",
                definition.id, definition.cost
            ),
        ));
    }
    validate_reference_list(
        TECH_FILE_NAME,
        &definition.id,
        "requires",
        &definition.requires,
    )?;
    validate_reference_list(
        TECH_FILE_NAME,
        &definition.id,
        "unlocks",
        &definition.unlocks,
    )
}

/// Validate a document-defined ID, keeping duplicate and grammar errors distinct.
fn validate_document_id(
    document: &'static str,
    id: &str,
    ids: &mut BTreeSet<String>,
) -> Result<(), DocumentError> {
    if !is_valid_id(id) {
        return Err(DocumentError::InvalidId {
            document,
            id: id.to_owned(),
        });
    }
    if !ids.insert(id.to_owned()) {
        return Err(DocumentError::DuplicateId {
            document,
            id: id.to_owned(),
        });
    }
    Ok(())
}

/// Validate a document entry's localization key.
fn validate_document_name_key(
    document: &'static str,
    id: &str,
    name_key: &str,
) -> Result<(), DocumentError> {
    if name_key.trim().is_empty() {
        return Err(DocumentError::invalid_document(
            document,
            format!("{id} has an empty name_key"),
        ));
    }
    if name_key.len() > MAX_NAME_KEY_BYTES {
        return Err(DocumentError::invalid_document(
            document,
            format!(
                "{id} name_key is {} bytes; the limit is {MAX_NAME_KEY_BYTES}",
                name_key.len()
            ),
        ));
    }
    Ok(())
}

/// Validate a referenced content ID without registering it as a definition.
fn validate_reference(document: &'static str, id: &str) -> Result<(), DocumentError> {
    if is_valid_id(id) {
        Ok(())
    } else {
        Err(DocumentError::InvalidId {
            document,
            id: id.to_owned(),
        })
    }
}

/// Validate a non-empty, unique list of referenced content IDs.
fn validate_reference_list(
    document: &'static str,
    entry: &str,
    field: &'static str,
    references: &[String],
) -> Result<(), DocumentError> {
    let mut seen = BTreeSet::new();
    for reference in references {
        validate_reference(document, reference)?;
        if !seen.insert(reference.as_str()) {
            return Err(DocumentError::invalid_document(
                document,
                format!("{entry} repeats {field} entry {reference}"),
            ));
        }
    }
    Ok(())
}

/// Validate a material list's IDs and quantities.
fn validate_quantities(
    document: &'static str,
    entry: &str,
    field: &'static str,
    quantities: &[MaterialQuantity],
) -> Result<(), DocumentError> {
    for quantity in quantities {
        validate_reference(document, &quantity.material)?;
        if quantity.quantity == 0 || quantity.quantity > MAX_QUANTITY {
            return Err(DocumentError::invalid_document(
                document,
                format!(
                    "{entry} {field} quantity for {} must be 1..={MAX_QUANTITY}, found {}",
                    quantity.material, quantity.quantity
                ),
            ));
        }
    }
    Ok(())
}

document_impl!(
    MaterialsDocument,
    materials,
    MATERIALS_FILE_NAME,
    material_count,
    MaterialDef,
    validate_material_entry
);
document_impl!(
    PropsDocument,
    props,
    PROPS_FILE_NAME,
    prop_count,
    PropDef,
    validate_prop_entry
);
document_impl!(
    RoomsDocument,
    rooms,
    ROOMS_FILE_NAME,
    room_count,
    RoomDef,
    validate_room_entry
);
document_impl!(
    RecipesDocument,
    recipes,
    RECIPES_FILE_NAME,
    recipe_count,
    RecipeDef,
    validate_recipe_entry
);
document_impl!(
    BuildingsDocument,
    buildings,
    BUILDINGS_FILE_NAME,
    building_count,
    BuildingDef,
    validate_building_entry
);
document_impl!(
    TechDocument,
    tech,
    TECH_FILE_NAME,
    tech_count,
    TechDef,
    validate_tech_entry
);

/// The six validated v1 documents of one pack.
#[derive(Debug, Clone, PartialEq)]
pub struct ContentDocuments {
    /// `materials.json`.
    pub materials: MaterialsDocument,
    /// `props.json`.
    pub props: PropsDocument,
    /// `rooms.json`.
    pub rooms: RoomsDocument,
    /// `recipes.json`.
    pub recipes: RecipesDocument,
    /// `buildings.json`.
    pub buildings: BuildingsDocument,
    /// `tech.json`.
    pub tech: TechDocument,
}

impl ContentDocuments {
    /// Six empty documents.
    #[must_use]
    pub fn empty() -> Self {
        Self {
            materials: MaterialsDocument::empty(),
            props: PropsDocument::empty(),
            rooms: RoomsDocument::empty(),
            recipes: RecipesDocument::empty(),
            buildings: BuildingsDocument::empty(),
            tech: TechDocument::empty(),
        }
    }

    /// Read and validate the six canonical files inside `dir`.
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
        let recipes = match read_document(&dir.join(RECIPES_FILE_NAME), RECIPES_FILE_NAME)? {
            Some(json) => RecipesDocument::from_json(&json)?,
            None => RecipesDocument::empty(),
        };
        let buildings = match read_document(&dir.join(BUILDINGS_FILE_NAME), BUILDINGS_FILE_NAME)? {
            Some(json) => BuildingsDocument::from_json(&json)?,
            None => BuildingsDocument::empty(),
        };
        let tech = match read_document(&dir.join(TECH_FILE_NAME), TECH_FILE_NAME)? {
            Some(json) => TechDocument::from_json(&json)?,
            None => TechDocument::empty(),
        };
        Ok(Self {
            materials,
            props,
            rooms,
            recipes,
            buildings,
            tech,
        })
    }

    /// Parse and validate six in-memory document bodies.
    ///
    /// The argument order is materials, props, rooms, recipes, buildings, tech;
    /// the file-size cap only applies to [`Self::from_pack_dir`].
    ///
    /// # Errors
    ///
    /// Returns the first document's parse or validation error.
    pub fn from_json_strs(
        materials_json: &str,
        props_json: &str,
        rooms_json: &str,
        recipes_json: &str,
        buildings_json: &str,
        tech_json: &str,
    ) -> Result<Self, DocumentError> {
        Ok(Self {
            materials: MaterialsDocument::from_json(materials_json)?,
            props: PropsDocument::from_json(props_json)?,
            rooms: RoomsDocument::from_json(rooms_json)?,
            recipes: RecipesDocument::from_json(recipes_json)?,
            buildings: BuildingsDocument::from_json(buildings_json)?,
            tech: TechDocument::from_json(tech_json)?,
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

    /// Number of recipe definitions.
    #[must_use]
    pub fn recipe_count(&self) -> usize {
        self.recipes.recipe_count()
    }

    /// Number of building definitions.
    #[must_use]
    pub fn building_count(&self) -> usize {
        self.buildings.building_count()
    }

    /// Number of technology node definitions.
    #[must_use]
    pub fn tech_count(&self) -> usize {
        self.tech.tech_count()
    }

    /// Total number of definitions across the six documents.
    #[must_use]
    pub fn len(&self) -> usize {
        self.material_count()
            + self.prop_count()
            + self.room_count()
            + self.recipe_count()
            + self.building_count()
            + self.tech_count()
    }

    /// Whether all six documents are empty.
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

    /// Recipe with `id`, if the pack defines it.
    #[must_use]
    pub fn recipe(&self, id: &str) -> Option<&RecipeDef> {
        self.recipes
            .recipes
            .iter()
            .find(|definition| definition.id == id)
    }

    /// Building with `id`, if the pack defines it.
    #[must_use]
    pub fn building(&self, id: &str) -> Option<&BuildingDef> {
        self.buildings
            .buildings
            .iter()
            .find(|definition| definition.id == id)
    }

    /// Technology node with `id`, if the pack defines it.
    #[must_use]
    pub fn technology(&self, id: &str) -> Option<&TechDef> {
        self.tech.tech.iter().find(|definition| definition.id == id)
    }

    /// Check every cross-document reference inside this document set.
    ///
    /// Recipes and buildings may only name materials this set defines;
    /// props and buildings may only name rooms this set defines; tech nodes may
    /// only unlock buildings and require tech nodes this set defines. Bundled
    /// base content is not part of the check.
    ///
    /// The first error is deterministic: recipes, then props, then buildings,
    /// then tech; entries in ID order; fields in struct order (`inputs`,
    /// `outputs`; `allowed_rooms`; `rooms`, `materials`; `requires`,
    /// `unlocks`), and referenced IDs in listed order.
    ///
    /// # Errors
    ///
    /// Returns [`DocumentError::UnknownMaterial`],
    /// [`DocumentError::UnknownRoom`], [`DocumentError::UnknownBuilding`], or
    /// [`DocumentError::UnknownTech`].
    pub fn validate_references(&self) -> Result<(), DocumentError> {
        let materials: BTreeSet<&str> = self.materials.ids().collect();
        let rooms: BTreeSet<&str> = self.rooms.ids().collect();
        let buildings: BTreeSet<&str> = self.buildings.ids().collect();
        let tech: BTreeSet<&str> = self.tech.ids().collect();

        for recipe in sorted_by_id(&self.recipes.recipes) {
            check_material_quantities(
                RECIPES_FILE_NAME,
                &recipe.id,
                "inputs",
                &recipe.inputs,
                &materials,
            )?;
            check_material_quantities(
                RECIPES_FILE_NAME,
                &recipe.id,
                "outputs",
                &recipe.outputs,
                &materials,
            )?;
        }

        for prop in sorted_by_id(&self.props.props) {
            for room in &prop.allowed_rooms {
                if !rooms.contains(room.as_str()) {
                    return Err(DocumentError::UnknownRoom {
                        document: PROPS_FILE_NAME,
                        entry: prop.id.clone(),
                        id: room.clone(),
                    });
                }
            }
        }

        for building in sorted_by_id(&self.buildings.buildings) {
            for room in &building.rooms {
                if !rooms.contains(room.as_str()) {
                    return Err(DocumentError::UnknownRoom {
                        document: BUILDINGS_FILE_NAME,
                        entry: building.id.clone(),
                        id: room.clone(),
                    });
                }
            }
            check_material_quantities(
                BUILDINGS_FILE_NAME,
                &building.id,
                "materials",
                &building.materials,
                &materials,
            )?;
        }

        for node in sorted_by_id(&self.tech.tech) {
            for required in &node.requires {
                if !tech.contains(required.as_str()) {
                    return Err(DocumentError::UnknownTech {
                        document: TECH_FILE_NAME,
                        entry: node.id.clone(),
                        id: required.clone(),
                    });
                }
            }
            for unlocked in &node.unlocks {
                if !buildings.contains(unlocked.as_str()) {
                    return Err(DocumentError::UnknownBuilding {
                        document: TECH_FILE_NAME,
                        entry: node.id.clone(),
                        id: unlocked.clone(),
                    });
                }
            }
        }

        Ok(())
    }
}

/// Entries sorted by ID, for deterministic reference diagnostics.
fn sorted_by_id<T>(entries: &[T]) -> Vec<&T>
where
    T: HasId,
{
    let mut sorted: Vec<&T> = entries.iter().collect();
    sorted.sort_by(|left, right| left.id().cmp(right.id()));
    sorted
}

/// Minimal accessor used by [`sorted_by_id`].
trait HasId {
    fn id(&self) -> &str;
}

impl HasId for RecipeDef {
    fn id(&self) -> &str {
        &self.id
    }
}

impl HasId for PropDef {
    fn id(&self) -> &str {
        &self.id
    }
}

impl HasId for BuildingDef {
    fn id(&self) -> &str {
        &self.id
    }
}

impl HasId for TechDef {
    fn id(&self) -> &str {
        &self.id
    }
}

/// Reject the first quantity list member that names an unknown material.
fn check_material_quantities(
    document: &'static str,
    entry: &str,
    field: &'static str,
    quantities: &[MaterialQuantity],
    materials: &BTreeSet<&str>,
) -> Result<(), DocumentError> {
    for quantity in quantities {
        if !materials.contains(quantity.material.as_str()) {
            return Err(DocumentError::UnknownMaterial {
                document,
                entry: entry.to_string(),
                field,
                id: quantity.material.clone(),
            });
        }
    }
    Ok(())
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
    /// A recipe or building references a material the document set lacks.
    UnknownMaterial {
        /// Canonical document file name.
        document: &'static str,
        /// Definition that holds the reference.
        entry: String,
        /// Field that holds the reference.
        field: &'static str,
        /// Missing material ID.
        id: String,
    },
    /// A building references a room the document set lacks.
    UnknownRoom {
        /// Canonical document file name.
        document: &'static str,
        /// Definition that holds the reference.
        entry: String,
        /// Missing room ID.
        id: String,
    },
    /// A tech node unlocks a building the document set lacks.
    UnknownBuilding {
        /// Canonical document file name.
        document: &'static str,
        /// Definition that holds the reference.
        entry: String,
        /// Missing building ID.
        id: String,
    },
    /// A tech node requires another tech node the document set lacks.
    UnknownTech {
        /// Canonical document file name.
        document: &'static str,
        /// Definition that holds the reference.
        entry: String,
        /// Missing tech node ID.
        id: String,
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
            Self::UnknownMaterial { .. } => "docs.unknown_material",
            Self::UnknownRoom { .. } => "docs.unknown_room",
            Self::UnknownBuilding { .. } => "docs.unknown_building",
            Self::UnknownTech { .. } => "docs.unknown_tech",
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
            Self::UnknownMaterial {
                document,
                entry,
                field,
                id,
            } => write!(
                formatter,
                "{document}: {entry} {field} references unknown material {id}"
            ),
            Self::UnknownRoom {
                document,
                entry,
                id,
            } => write!(
                formatter,
                "{document}: {entry} references unknown room {id}"
            ),
            Self::UnknownBuilding {
                document,
                entry,
                id,
            } => write!(
                formatter,
                "{document}: {entry} unlocks unknown building {id}"
            ),
            Self::UnknownTech {
                document,
                entry,
                id,
            } => write!(
                formatter,
                "{document}: {entry} requires unknown tech {id}"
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
        assert_eq!(copper.recipe_count(), 1);
        assert_eq!(copper.building_count(), 1);
        assert_eq!(copper.tech_count(), 1);
        assert_eq!(copper.len(), 11);
        assert_eq!(
            copper
                .material("copper:copper_ore")
                .expect("ore")
                .density_kg_m3,
            2600.0
        );
        assert!(copper.room("copper:ingot_store").is_some());
        assert_eq!(
            copper
                .recipe("copper:smelt_copper_ingot")
                .expect("recipe")
                .outputs,
            [MaterialQuantity {
                material: "copper:copper_ingot".to_string(),
                quantity: 1,
            }]
        );
        assert_eq!(
            copper
                .building("copper:smelter_house")
                .expect("building")
                .rooms,
            ["copper:smelter_floor", "copper:ingot_store"]
        );
        assert_eq!(
            copper
                .technology("copper:copper_smelting")
                .expect("tech")
                .unlocks,
            ["copper:smelter_house"]
        );
        copper.validate_references().expect("copper references");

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
        let in_memory = ContentDocuments::from_json_strs(
            &materials,
            &props,
            &rooms,
            r#"{"format_version":1,"recipes":[]}"#,
            r#"{"format_version":1,"buildings":[]}"#,
            r#"{"format_version":1,"tech":[]}"#,
        )
        .expect("in memory");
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

    const BASE_MATERIALS: &str = r#"{"format_version":1,"materials":[
        {"id":"test:ore","name_key":"content.material.ore","category":"masonry","density_kg_m3":2500,"color":[0.4,0.4,0.4],"cost_per_litre":0.1,"tags":[],"draft":false},
        {"id":"test:ingot","name_key":"content.material.ingot","category":"metal","density_kg_m3":8000,"color":[0.7,0.4,0.2],"cost_per_litre":0.5,"tags":[],"draft":false}
    ]}"#;
    const BASE_ROOMS: &str = r#"{"format_version":1,"rooms":[
        {"id":"test:room","name_key":"content.room.room","category":"work","min_area_m2":4.0,"required_tags":[],"draft":false}
    ]}"#;
    const BASE_PROPS: &str = r#"{"format_version":1,"props":[]}"#;

    fn schema_docs(
        recipes: &str,
        buildings: &str,
        tech: &str,
    ) -> Result<ContentDocuments, DocumentError> {
        ContentDocuments::from_json_strs(
            BASE_MATERIALS,
            BASE_PROPS,
            BASE_ROOMS,
            recipes,
            buildings,
            tech,
        )
    }

    fn valid_recipes() -> &'static str {
        r#"{"format_version":1,"recipes":[{"id":"test:smelt","name_key":"content.recipe.smelt",
            "inputs":[{"material":"test:ore","quantity":2}],
            "outputs":[{"material":"test:ingot","quantity":1}],"seconds":30}]}"#
    }

    fn valid_buildings() -> &'static str {
        r#"{"format_version":1,"buildings":[{"id":"test:hut","name_key":"content.building.hut",
            "footprint":[2,3],"stories":1,"rooms":["test:room"],
            "materials":[{"material":"test:ingot","quantity":4}]}]}"#
    }

    fn valid_tech() -> &'static str {
        r#"{"format_version":1,"tech":[{"id":"test:smithing","name_key":"content.tech.smithing",
            "cost":100,"requires":[],"unlocks":["test:hut"]}]}"#
    }

    fn empty_doc(collection: &str) -> String {
        format!(r#"{{"format_version":1,"{collection}":[]}}"#)
    }

    #[test]
    fn parses_and_validates_new_documents() {
        let docs = schema_docs(valid_recipes(), valid_buildings(), valid_tech()).expect("docs");
        assert_eq!(docs.recipe_count(), 1);
        assert_eq!(docs.building_count(), 1);
        assert_eq!(docs.tech_count(), 1);
        assert_eq!(docs.recipe("test:smelt").expect("recipe").seconds, 30);
        assert_eq!(
            docs.building("test:hut").expect("building").footprint,
            [2, 3]
        );
        assert_eq!(docs.technology("test:smithing").expect("tech").cost, 100);
        docs.validate_references().expect("references");
    }

    #[test]
    fn unknown_references_report_specific_codes() {
        let recipes = r#"{"format_version":1,"recipes":[{"id":"test:smelt","name_key":"content.recipe.smelt",
            "inputs":[{"material":"test:missing","quantity":1}],
            "outputs":[{"material":"test:ingot","quantity":1}],"seconds":30}]}"#;
        assert_eq!(
            schema_docs(recipes, &empty_doc("buildings"), &empty_doc("tech"))
                .expect("docs")
                .validate_references()
                .expect_err("missing material")
                .code(),
            "docs.unknown_material"
        );

        let buildings = r#"{"format_version":1,"buildings":[{"id":"test:hut","name_key":"content.building.hut",
            "footprint":[2,2],"stories":1,"rooms":["test:missing"],
            "materials":[]}]}"#;
        assert_eq!(
            schema_docs(&empty_doc("recipes"), buildings, &empty_doc("tech"))
                .expect("docs")
                .validate_references()
                .expect_err("missing room")
                .code(),
            "docs.unknown_room"
        );

        let buildings = r#"{"format_version":1,"buildings":[{"id":"test:hut","name_key":"content.building.hut",
            "footprint":[2,2],"stories":1,"rooms":[],"materials":[]}]}"#;
        let tech = r#"{"format_version":1,"tech":[{"id":"test:smithing","name_key":"content.tech.smithing",
            "cost":10,"requires":[],"unlocks":["test:missing"]}]}"#;
        assert_eq!(
            schema_docs(&empty_doc("recipes"), buildings, tech)
                .expect("docs")
                .validate_references()
                .expect_err("missing building")
                .code(),
            "docs.unknown_building"
        );

        let tech = r#"{"format_version":1,"tech":[{"id":"test:smithing","name_key":"content.tech.smithing",
            "cost":10,"requires":["test:missing"],"unlocks":[]}]}"#;
        assert_eq!(
            schema_docs(&empty_doc("recipes"), &empty_doc("buildings"), tech)
                .expect("docs")
                .validate_references()
                .expect_err("missing tech")
                .code(),
            "docs.unknown_tech"
        );
    }

    #[test]
    fn prop_allowed_rooms_are_validated() {
        let props = props_document(vec![
            prop("test:zeta_bed", "test:missing_room"),
            prop("test:alpha_bed", "test:other_missing_room"),
        ]);
        let docs = ContentDocuments::from_json_strs(
            BASE_MATERIALS,
            &props.to_string(),
            BASE_ROOMS,
            &empty_doc("recipes"),
            &empty_doc("buildings"),
            &empty_doc("tech"),
        )
        .expect("docs");

        let error = docs
            .validate_references()
            .expect_err("missing allowed room");
        assert_eq!(error.code(), "docs.unknown_room");
        match error {
            DocumentError::UnknownRoom {
                document,
                entry,
                id,
            } => {
                assert_eq!(document, PROPS_FILE_NAME);
                assert_eq!(entry, "test:alpha_bed");
                assert_eq!(id, "test:other_missing_room");
            }
            other => panic!("expected unknown room, got {other}"),
        }
    }

    #[test]
    fn new_documents_reject_duplicates_and_ranges() {
        let duplicate = r#"{"format_version":1,"recipes":[
            {"id":"test:smelt","name_key":"content.recipe.smelt","inputs":[],"outputs":[{"material":"test:ingot","quantity":1}],"seconds":1},
            {"id":"test:smelt","name_key":"content.recipe.smelt","inputs":[],"outputs":[{"material":"test:ingot","quantity":1}],"seconds":1}]}"#;
        assert_eq!(
            schema_docs(duplicate, &empty_doc("buildings"), &empty_doc("tech"))
                .expect_err("duplicate")
                .code(),
            "docs.duplicate_id"
        );

        let zero_seconds = r#"{"format_version":1,"recipes":[{"id":"test:smelt","name_key":"content.recipe.smelt",
            "inputs":[],"outputs":[{"material":"test:ingot","quantity":1}],"seconds":0}]}"#;
        assert_eq!(
            schema_docs(zero_seconds, &empty_doc("buildings"), &empty_doc("tech"))
                .expect_err("seconds")
                .code(),
            "docs.invalid_json"
        );

        let bad_footprint = r#"{"format_version":1,"buildings":[{"id":"test:hut","name_key":"content.building.hut",
            "footprint":[0,2],"stories":1,"rooms":[],"materials":[]}]}"#;
        assert_eq!(
            schema_docs(&empty_doc("recipes"), bad_footprint, &empty_doc("tech"))
                .expect_err("footprint")
                .code(),
            "docs.invalid_json"
        );

        let bad_ref_id = r#"{"format_version":1,"recipes":[{"id":"test:smelt","name_key":"content.recipe.smelt",
            "inputs":[{"material":"Not A Ref","quantity":1}],"outputs":[{"material":"test:ingot","quantity":1}],"seconds":1}]}"#;
        assert_eq!(
            schema_docs(bad_ref_id, &empty_doc("buildings"), &empty_doc("tech"))
                .expect_err("ref id")
                .code(),
            "docs.invalid_id"
        );
    }
}
