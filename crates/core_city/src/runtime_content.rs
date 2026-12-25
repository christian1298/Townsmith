//! One typed lookup surface for merged pack content.
//!
//! [`RuntimeContent`] folds the six validated documents of the bundled base
//! content and, optionally, one live pack into [`BTreeMap`]s keyed by
//! namespaced content ID. It is the runtime half of the document layer:
//! [`crate::content_docs`] parses and cross-checks each source, and this module
//! joins them without mutating either.
//!
//! # Resolution order
//!
//! Base definitions are inserted first, then live definitions. Lookups are
//! direct map reads, so a live id is always found on the same call. The two
//! sources may not share an id: a live pack may only add its own namespaced
//! ids, and an id that the base content already defines fails closed with
//! [`RuntimeContentError::BaseOverride`]. A duplicate id inside one source is
//! also an error, because that source document was already validated on the
//! way in.
//!
//! # Checksum
//!
//! [`RuntimeContent::documents_checksum`] returns `blake3:<64 hex>` over a
//! canonical encoding: kind in [`DocumentKind::ALL`] order, then ids in map
//! order, then each definition serialized as JSON with sorted object keys.
//! The result depends only on the resolved definitions, never on document
//! insertion order or map iteration order, so it is stable across runs and can
//! pin golden content in tests.
//!
//! # Codes
//!
//! | Code | Meaning |
//! |---|---|
//! | `runtime.duplicate_definition` | One source defines the same id twice |
//! | `runtime.base_override` | A live definition reuses a base id |
//! | `runtime.invalid_documents` | A source failed cross-reference validation |
//!
//! # Scope
//!
//! This module resolves documents; it does not apply them to a world, write a
//! save, or talk to a server.
//!
//! # Example
//!
//! ```
//! use core_city::content_docs::ContentDocuments;
//! use core_city::runtime_content::RuntimeContent;
//!
//! let base = ContentDocuments::empty();
//! let live = ContentDocuments::empty();
//! let content = RuntimeContent::build(&base, Some(&live)).expect("empty content resolves");
//!
//! assert_eq!(content.definition_counts().total(), 0);
//! assert!(content.material("base:oak_plank").is_none());
//!
//! let checksum = content.documents_checksum();
//! assert_eq!(checksum.len(), 71); // "blake3:" + 64 hex digits
//! assert!(checksum.starts_with("blake3:"));
//! ```

use std::collections::btree_map::Entry;
use std::collections::{BTreeMap, BTreeSet};
use std::error::Error;
use std::fmt;

use serde::Serialize;
use serde_json::Value;

use crate::content_docs::{
    BuildingDef, ContentDocuments, DocumentError, DocumentKind, RecipeDef, TechDef,
};
use crate::registry::{MaterialDef, PropDef, RoomDef};

/// Domain separator mixed into [`RuntimeContent::documents_checksum`].
const CHECKSUM_DOMAIN: &str = "townsmith.runtime-content.v1";

/// Source label for the bundled base content.
const SOURCE_BASE: &str = "base";

/// Source label for the optional live pack.
const SOURCE_LIVE: &str = "live";

/// Plural kind labels accepted by read surfaces (server and bridge).
pub const DEFINITION_KINDS: [&str; 6] = [
    "materials",
    "props",
    "rooms",
    "recipes",
    "buildings",
    "tech",
];

/// Whether `kind` is one of the six [`DEFINITION_KINDS`].
#[must_use]
pub fn is_definition_kind(kind: &str) -> bool {
    matches!(
        kind,
        "materials" | "props" | "rooms" | "recipes" | "buildings" | "tech"
    )
}

/// Per-kind definition counts of a [`RuntimeContent`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DefinitionCounts {
    /// Number of resolved materials.
    pub materials: usize,
    /// Number of resolved props.
    pub props: usize,
    /// Number of resolved rooms.
    pub rooms: usize,
    /// Number of resolved recipes.
    pub recipes: usize,
    /// Number of resolved buildings.
    pub buildings: usize,
    /// Number of resolved technology nodes.
    pub tech: usize,
}

impl DefinitionCounts {
    /// Total number of resolved definitions across all six kinds.
    #[must_use]
    pub const fn total(&self) -> usize {
        self.materials + self.props + self.rooms + self.recipes + self.buildings + self.tech
    }

    /// Number of non-empty document files (kinds) this set covers, 0–6.
    ///
    /// This is the CLI's `documents` count: a pack that ships only
    /// `materials.json` contributes one document, not its material count.
    #[must_use]
    pub fn document_files(&self) -> usize {
        [
            self.materials,
            self.props,
            self.rooms,
            self.recipes,
            self.buildings,
            self.tech,
        ]
        .into_iter()
        .filter(|count| *count > 0)
        .count()
    }
}

/// Base plus live content, indexed by namespaced ID.
///
/// Every map is a [`BTreeMap`], so iteration order is sorted by ID and does not
/// depend on the order definitions appeared in a document.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct RuntimeContent {
    materials: BTreeMap<String, MaterialDef>,
    props: BTreeMap<String, PropDef>,
    rooms: BTreeMap<String, RoomDef>,
    recipes: BTreeMap<String, RecipeDef>,
    buildings: BTreeMap<String, BuildingDef>,
    tech: BTreeMap<String, TechDef>,
}

impl RuntimeContent {
    /// Resolve `base` and, when present, `live` into typed maps.
    ///
    /// Base references are checked against the base documents, and the live
    /// pack's references are checked against the combined set, so a live
    /// recipe, building, or tech node may point at base content.
    ///
    /// # Errors
    ///
    /// Returns [`RuntimeContentError::InvalidDocuments`] when either source
    /// fails [`ContentDocuments::validate_references`],
    /// [`RuntimeContentError::DuplicateDefinition`] when one source repeats an
    /// id, and [`RuntimeContentError::BaseOverride`] when a live definition
    /// reuses a base id.
    pub fn build(
        base: &ContentDocuments,
        live: Option<&ContentDocuments>,
    ) -> Result<Self, RuntimeContentError> {
        base.validate_references()
            .map_err(RuntimeContentError::InvalidDocuments)?;

        let mut content = Self::default();
        insert_source(
            &mut content.materials,
            &base.materials.materials,
            SOURCE_BASE,
        )?;
        insert_source(&mut content.props, &base.props.props, SOURCE_BASE)?;
        insert_source(&mut content.rooms, &base.rooms.rooms, SOURCE_BASE)?;
        insert_source(&mut content.recipes, &base.recipes.recipes, SOURCE_BASE)?;
        insert_source(
            &mut content.buildings,
            &base.buildings.buildings,
            SOURCE_BASE,
        )?;
        insert_source(&mut content.tech, &base.tech.tech, SOURCE_BASE)?;

        if let Some(live) = live {
            insert_live_source(&mut content.materials, &live.materials.materials)?;
            insert_live_source(&mut content.props, &live.props.props)?;
            insert_live_source(&mut content.rooms, &live.rooms.rooms)?;
            insert_live_source(&mut content.recipes, &live.recipes.recipes)?;
            insert_live_source(&mut content.buildings, &live.buildings.buildings)?;
            insert_live_source(&mut content.tech, &live.tech.tech)?;
        }

        content
            .content_documents()
            .validate_references()
            .map_err(RuntimeContentError::InvalidDocuments)?;
        Ok(content)
    }

    /// Number of resolved definitions per kind.
    #[must_use]
    pub fn definition_counts(&self) -> DefinitionCounts {
        DefinitionCounts {
            materials: self.materials.len(),
            props: self.props.len(),
            rooms: self.rooms.len(),
            recipes: self.recipes.len(),
            buildings: self.buildings.len(),
            tech: self.tech.len(),
        }
    }

    /// Whether no definition is resolved.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.definition_counts().total() == 0
    }

    /// Sorted, deduplicated namespaced IDs across every kind.
    ///
    /// Two kinds may define the same ID; the set lists it once. This is the
    /// identity set a caller can diff against the runtime registry.
    #[must_use]
    pub fn definition_ids(&self) -> Vec<String> {
        let mut ids: BTreeSet<&String> = BTreeSet::new();
        ids.extend(self.materials.keys());
        ids.extend(self.props.keys());
        ids.extend(self.rooms.keys());
        ids.extend(self.recipes.keys());
        ids.extend(self.buildings.keys());
        ids.extend(self.tech.keys());
        ids.into_iter().cloned().collect()
    }

    /// Sorted IDs resolved for one read-surface kind.
    ///
    /// `kind` uses the plural labels in [`DEFINITION_KINDS`]; an unknown kind
    /// returns an empty list. IDs come from the [`BTreeMap`] keys, so the
    /// order is deterministic and matches [`Self::definition_ids`] within the
    /// kind.
    #[must_use]
    pub fn definition_ids_for_kind(&self, kind: &str) -> Vec<&str> {
        match kind {
            "materials" => self.materials.keys().map(String::as_str).collect(),
            "props" => self.props.keys().map(String::as_str).collect(),
            "rooms" => self.rooms.keys().map(String::as_str).collect(),
            "recipes" => self.recipes.keys().map(String::as_str).collect(),
            "buildings" => self.buildings.keys().map(String::as_str).collect(),
            "tech" => self.tech.keys().map(String::as_str).collect(),
            _ => Vec::new(),
        }
    }

    /// Localization key of one resolved definition, if present.
    ///
    /// `kind` uses the plural read-surface labels in [`DEFINITION_KINDS`];
    /// any other value returns `None`.
    #[must_use]
    pub fn definition_name_key(&self, kind: &str, id: &str) -> Option<&str> {
        match kind {
            "materials" => self
                .material(id)
                .map(|definition| definition.name_key.as_str()),
            "props" => self.prop(id).map(|definition| definition.name_key.as_str()),
            "rooms" => self.room(id).map(|definition| definition.name_key.as_str()),
            "recipes" => self
                .recipe(id)
                .map(|definition| definition.name_key.as_str()),
            "buildings" => self
                .building(id)
                .map(|definition| definition.name_key.as_str()),
            "tech" => self.tech(id).map(|definition| definition.name_key.as_str()),
            _ => None,
        }
    }

    /// One resolved definition as its authored JSON object.
    ///
    /// Field names and value shapes match the validated content-document
    /// structs (for example a building keeps `footprint`, `stories`, `rooms`,
    /// and `materials`), so read surfaces never maintain a second schema.
    /// `serde_json::Value` objects sort their keys, so serialization is
    /// deterministic. Returns `None` for a missing ID or an unknown kind.
    #[must_use]
    pub fn definition_value(&self, kind: &str, id: &str) -> Option<Value> {
        match kind {
            "materials" => self.material(id).map(definition_json_value),
            "props" => self.prop(id).map(definition_json_value),
            "rooms" => self.room(id).map(definition_json_value),
            "recipes" => self.recipe(id).map(definition_json_value),
            "buildings" => self.building(id).map(definition_json_value),
            "tech" => self.tech(id).map(definition_json_value),
            _ => None,
        }
    }

    /// Material with `id`, from either source.
    #[must_use]
    pub fn material(&self, id: &str) -> Option<&MaterialDef> {
        self.materials.get(id)
    }

    /// Materials in ID order.
    ///
    /// A blueprint's numeric voxel material id is `index + 1` in this list
    /// (`0` is air); see [`crate::pricing::material_palette_prices`]. The list
    /// is deterministic and part of the registry, but it is not an identity
    /// hash: [`Self::documents_checksum`] covers the definitions themselves.
    #[must_use]
    pub fn material_palette(&self) -> Vec<&MaterialDef> {
        self.materials.values().collect()
    }

    /// Whether a material with `id` is resolved.
    #[must_use]
    pub fn contains_material(&self, id: &str) -> bool {
        self.materials.contains_key(id)
    }

    /// Prop with `id`, from either source.
    #[must_use]
    pub fn prop(&self, id: &str) -> Option<&PropDef> {
        self.props.get(id)
    }

    /// Whether a prop with `id` is resolved.
    #[must_use]
    pub fn contains_prop(&self, id: &str) -> bool {
        self.props.contains_key(id)
    }

    /// Room with `id`, from either source.
    #[must_use]
    pub fn room(&self, id: &str) -> Option<&RoomDef> {
        self.rooms.get(id)
    }

    /// Whether a room with `id` is resolved.
    #[must_use]
    pub fn contains_room(&self, id: &str) -> bool {
        self.rooms.contains_key(id)
    }

    /// Recipe with `id`, from either source.
    #[must_use]
    pub fn recipe(&self, id: &str) -> Option<&RecipeDef> {
        self.recipes.get(id)
    }

    /// Whether a recipe with `id` is resolved.
    #[must_use]
    pub fn contains_recipe(&self, id: &str) -> bool {
        self.recipes.contains_key(id)
    }

    /// Building with `id`, from either source.
    #[must_use]
    pub fn building(&self, id: &str) -> Option<&BuildingDef> {
        self.buildings.get(id)
    }

    /// Whether a building with `id` is resolved.
    #[must_use]
    pub fn contains_building(&self, id: &str) -> bool {
        self.buildings.contains_key(id)
    }

    /// Technology node with `id`, from either source.
    #[must_use]
    pub fn tech(&self, id: &str) -> Option<&TechDef> {
        self.tech.get(id)
    }

    /// Whether a technology node with `id` is resolved.
    #[must_use]
    pub fn contains_tech(&self, id: &str) -> bool {
        self.tech.contains_key(id)
    }

    /// Rebuild one [`ContentDocuments`] holding every resolved definition.
    ///
    /// Entries are grouped by kind and sorted by ID, so the rebuilt documents
    /// are a valid reference universe for
    /// [`ContentDocuments::validate_references`].
    #[must_use]
    pub fn content_documents(&self) -> ContentDocuments {
        let mut documents = ContentDocuments::empty();
        documents.materials.materials = self.materials.values().cloned().collect();
        documents.props.props = self.props.values().cloned().collect();
        documents.rooms.rooms = self.rooms.values().cloned().collect();
        documents.recipes.recipes = self.recipes.values().cloned().collect();
        documents.buildings.buildings = self.buildings.values().cloned().collect();
        documents.tech.tech = self.tech.values().cloned().collect();
        documents
    }

    /// Canonical `blake3:<64 hex>` checksum of every resolved definition.
    ///
    /// The encoding writes the kind in [`DocumentKind::ALL`] order, then each
    /// id in map order, then the definition as JSON with sorted object keys.
    /// Insertion order and document order therefore do not affect the result.
    #[must_use]
    pub fn documents_checksum(&self) -> String {
        let mut hasher = blake3::Hasher::new();
        hasher.update(CHECKSUM_DOMAIN.as_bytes());
        hasher.update(&[0]);
        hash_definitions(&mut hasher, &self.materials);
        hash_definitions(&mut hasher, &self.props);
        hash_definitions(&mut hasher, &self.rooms);
        hash_definitions(&mut hasher, &self.recipes);
        hash_definitions(&mut hasher, &self.buildings);
        hash_definitions(&mut hasher, &self.tech);
        format!("blake3:{}", hasher.finalize().to_hex())
    }
}

/// Insert one already-validated source, rejecting repeated ids.
fn insert_source<T: Definition + Clone>(
    map: &mut BTreeMap<String, T>,
    entries: &[T],
    source: &'static str,
) -> Result<(), RuntimeContentError> {
    for definition in entries {
        let id = definition.id();
        if map.contains_key(id) {
            return Err(RuntimeContentError::DuplicateDefinition {
                kind: T::KIND,
                id: id.to_owned(),
                source,
            });
        }
        map.insert(id.to_owned(), definition.clone());
    }
    Ok(())
}

/// Insert one live source, rejecting repeated ids and base overrides.
fn insert_live_source<T: Definition + Clone>(
    map: &mut BTreeMap<String, T>,
    entries: &[T],
) -> Result<(), RuntimeContentError> {
    let mut live_ids = BTreeSet::new();
    for definition in entries {
        let id = definition.id();
        if !live_ids.insert(id.to_owned()) {
            return Err(RuntimeContentError::DuplicateDefinition {
                kind: T::KIND,
                id: id.to_owned(),
                source: SOURCE_LIVE,
            });
        }
        match map.entry(id.to_owned()) {
            Entry::Occupied(_) => {
                return Err(RuntimeContentError::BaseOverride {
                    kind: T::KIND,
                    id: id.to_owned(),
                });
            }
            Entry::Vacant(slot) => {
                slot.insert(definition.clone());
            }
        }
    }
    Ok(())
}

/// One resolvable content definition.
trait Definition {
    /// Kind this definition belongs to.
    const KIND: DocumentKind;

    /// Namespaced content ID.
    fn id(&self) -> &str;
}

macro_rules! impl_definition {
    ($type:ty, $kind:ident) => {
        impl Definition for $type {
            const KIND: DocumentKind = DocumentKind::$kind;

            fn id(&self) -> &str {
                &self.id
            }
        }
    };
}

impl_definition!(MaterialDef, Material);
impl_definition!(PropDef, Prop);
impl_definition!(RoomDef, Room);
impl_definition!(RecipeDef, Recipe);
impl_definition!(BuildingDef, Building);
impl_definition!(TechDef, Tech);

/// Serialize one validated definition to its canonical authored JSON value.
fn definition_json_value<T: Serialize>(definition: &T) -> Value {
    serde_json::to_value(definition).expect("a validated content definition serializes")
}

/// Hash one kind's definitions in map (ID) order.
fn hash_definitions<T: Definition + Serialize>(
    hasher: &mut blake3::Hasher,
    entries: &BTreeMap<String, T>,
) {
    hasher.update(T::KIND.as_str().as_bytes());
    hasher.update(&[0]);
    for (id, definition) in entries {
        hasher.update(id.as_bytes());
        hasher.update(&[0]);
        let value = definition_json_value(definition);
        let mut canonical = String::new();
        write_canonical_json(&value, &mut canonical);
        hasher.update(canonical.as_bytes());
        hasher.update(&[0]);
    }
}

/// Write JSON with object keys sorted, for a stable checksum encoding.
fn write_canonical_json(value: &Value, out: &mut String) {
    match value {
        Value::Null => out.push_str("null"),
        Value::Bool(flag) => out.push_str(if *flag { "true" } else { "false" }),
        Value::Number(number) => out.push_str(&number.to_string()),
        Value::String(text) => {
            out.push_str(&serde_json::to_string(text).expect("a JSON string serializes"));
        }
        Value::Array(items) => {
            out.push('[');
            for (index, item) in items.iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                write_canonical_json(item, out);
            }
            out.push(']');
        }
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort_unstable();
            out.push('{');
            for (index, key) in keys.into_iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                out.push_str(&serde_json::to_string(key).expect("a JSON string serializes"));
                out.push(':');
                if let Some(item) = map.get(key) {
                    write_canonical_json(item, out);
                }
            }
            out.push('}');
        }
    }
}

/// Why runtime content could not be resolved.
#[derive(Debug)]
pub enum RuntimeContentError {
    /// One source defines the same id twice.
    DuplicateDefinition {
        /// Kind that repeated.
        kind: DocumentKind,
        /// Repeated id.
        id: String,
        /// Source label, `base` or `live`.
        source: &'static str,
    },
    /// A live definition reuses an id the base content already defines.
    BaseOverride {
        /// Kind that collided.
        kind: DocumentKind,
        /// Colliding id.
        id: String,
    },
    /// A source failed cross-reference validation.
    InvalidDocuments(DocumentError),
}

impl RuntimeContentError {
    /// Stable `runtime.*` code for diagnostics.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::DuplicateDefinition { .. } => "runtime.duplicate_definition",
            Self::BaseOverride { .. } => "runtime.base_override",
            Self::InvalidDocuments(_) => "runtime.invalid_documents",
        }
    }
}

impl fmt::Display for RuntimeContentError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::DuplicateDefinition { kind, id, source } => {
                write!(
                    formatter,
                    "{source} content defines duplicate {kind} id {id}"
                )
            }
            Self::BaseOverride { kind, id } => write!(
                formatter,
                "live content defines {kind} id {id}, which base content already defines"
            ),
            Self::InvalidDocuments(error) => {
                write!(formatter, "invalid content documents: {error}")
            }
        }
    }
}

impl Error for RuntimeContentError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Self::InvalidDocuments(error) => Some(error),
            Self::DuplicateDefinition { .. } | Self::BaseOverride { .. } => None,
        }
    }
}

impl From<DocumentError> for RuntimeContentError {
    fn from(error: DocumentError) -> Self {
        Self::InvalidDocuments(error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::registry::{MaterialCategory, RoomCategory};

    fn material(id: &str, cost: f64) -> MaterialDef {
        MaterialDef {
            id: id.to_owned(),
            name_key: "content.material.test".to_owned(),
            category: MaterialCategory::Metal,
            density_kg_m3: 7850.0,
            color: [0.5, 0.5, 0.5],
            cost_per_litre: cost,
            tags: vec!["test".to_owned()],
            draft: false,
        }
    }

    fn prop(id: &str, room: &str) -> PropDef {
        PropDef {
            id: id.to_owned(),
            name_key: "content.prop.test".to_owned(),
            footprint_m: [1.0, 2.0],
            height_m: 0.5,
            cost: 5.0,
            allowed_rooms: vec![room.to_owned()],
            tags: Vec::new(),
            draft: false,
        }
    }

    fn room(id: &str) -> RoomDef {
        RoomDef {
            id: id.to_owned(),
            name_key: "content.room.test".to_owned(),
            category: RoomCategory::Living,
            min_area_m2: 9.0,
            required_tags: vec!["bed".to_owned()],
            draft: false,
        }
    }

    fn recipe(id: &str, material: &str) -> RecipeDef {
        RecipeDef {
            id: id.to_owned(),
            name_key: "content.recipe.test".to_owned(),
            inputs: Vec::new(),
            outputs: vec![crate::content_docs::MaterialQuantity {
                material: material.to_owned(),
                quantity: 1,
            }],
            seconds: 10,
        }
    }

    fn building(id: &str, room: &str) -> BuildingDef {
        BuildingDef {
            id: id.to_owned(),
            name_key: "content.building.test".to_owned(),
            footprint: [2, 2],
            stories: 1,
            rooms: vec![room.to_owned()],
            materials: Vec::new(),
        }
    }

    fn tech(id: &str, building: &str) -> TechDef {
        TechDef {
            id: id.to_owned(),
            name_key: "content.tech.test".to_owned(),
            cost: 10,
            requires: Vec::new(),
            unlocks: vec![building.to_owned()],
        }
    }

    /// Base documents with one definition of each kind.
    fn base_documents() -> ContentDocuments {
        let mut documents = ContentDocuments::empty();
        documents
            .materials
            .materials
            .push(material("base:steel", 1.0));
        documents.rooms.rooms.push(room("base:bedroom"));
        documents.props.props.push(prop("base:bed", "base:bedroom"));
        documents
            .recipes
            .recipes
            .push(recipe("base:beam", "base:steel"));
        documents
            .buildings
            .buildings
            .push(building("base:cottage", "base:bedroom"));
        documents
            .tech
            .tech
            .push(tech("base:carpentry", "base:cottage"));
        documents
    }

    #[test]
    fn base_only_build_resolves_every_kind() {
        let base = base_documents();
        let content = RuntimeContent::build(&base, None).expect("base resolves");

        assert_eq!(
            content.definition_counts(),
            DefinitionCounts {
                materials: 1,
                props: 1,
                rooms: 1,
                recipes: 1,
                buildings: 1,
                tech: 1,
            }
        );
        assert_eq!(content.definition_counts().total(), 6);
        assert!(!content.is_empty());
        assert_eq!(
            content
                .material("base:steel")
                .expect("material")
                .cost_per_litre,
            1.0
        );
        assert!(content.contains_prop("base:bed"));
        assert!(content.contains_room("base:bedroom"));
        assert!(content.contains_recipe("base:beam"));
        assert!(content.contains_building("base:cottage"));
        assert!(content.contains_tech("base:carpentry"));
        assert!(content.material("live:steel").is_none());
    }

    #[test]
    fn base_and_live_counts_add_up() {
        let base = base_documents();
        let mut live = ContentDocuments::empty();
        live.materials.materials.push(material("live:copper", 2.0));
        live.materials.materials.push(material("live:tin", 3.0));
        live.rooms.rooms.push(room("live:foundry_floor"));
        live.buildings
            .buildings
            .push(building("live:foundry", "live:foundry_floor"));

        let content = RuntimeContent::build(&base, Some(&live)).expect("live resolves");
        assert_eq!(
            content.definition_counts(),
            DefinitionCounts {
                materials: 3,
                props: 1,
                rooms: 2,
                recipes: 1,
                buildings: 2,
                tech: 1,
            }
        );
        assert_eq!(content.definition_counts().total(), 10);
    }

    #[test]
    fn live_definitions_are_looked_up_and_may_reference_base() {
        let base = base_documents();
        let mut live = ContentDocuments::empty();
        live.materials.materials.push(material("live:bronze", 4.0));
        live.recipes
            .recipes
            .push(recipe("live:bronze_beam", "base:steel"));
        live.recipes
            .recipes
            .push(recipe("live:bronze_ingot", "live:bronze"));

        let content = RuntimeContent::build(&base, Some(&live)).expect("live resolves");
        assert_eq!(
            content
                .material("live:bronze")
                .expect("live material")
                .cost_per_litre,
            4.0
        );
        assert!(content.contains_recipe("live:bronze_beam"));
        assert_eq!(
            content
                .recipe("live:bronze_ingot")
                .expect("live recipe")
                .outputs[0]
                .material,
            "live:bronze"
        );
    }

    #[test]
    fn duplicate_inside_live_is_rejected() {
        let base = ContentDocuments::empty();
        let mut live = ContentDocuments::empty();
        live.materials.materials.push(material("live:bronze", 4.0));
        live.materials.materials.push(material("live:bronze", 5.0));

        let error = RuntimeContent::build(&base, Some(&live)).expect_err("duplicate");
        assert_eq!(error.code(), "runtime.duplicate_definition");
        match &error {
            RuntimeContentError::DuplicateDefinition { kind, id, source } => {
                assert_eq!(*kind, DocumentKind::Material);
                assert_eq!(id, "live:bronze");
                assert_eq!(*source, "live");
            }
            other => panic!("expected duplicate, got {other}"),
        }
        assert!(error.to_string().contains("live"));
        assert!(error.to_string().contains("live:bronze"));
        assert!(error.source().is_none());
    }

    #[test]
    fn live_base_override_is_rejected() {
        let base = base_documents();
        let mut live = ContentDocuments::empty();
        live.materials.materials.push(material("base:steel", 9.0));

        let error = RuntimeContent::build(&base, Some(&live)).expect_err("override");
        assert_eq!(error.code(), "runtime.base_override");
        match &error {
            RuntimeContentError::BaseOverride { kind, id } => {
                assert_eq!(*kind, DocumentKind::Material);
                assert_eq!(id, "base:steel");
            }
            other => panic!("expected base override, got {other}"),
        }
        assert!(error.to_string().contains("base:steel"));
        assert!(error.source().is_none());
    }

    #[test]
    fn reference_failure_is_delegated() {
        let mut base = ContentDocuments::empty();
        base.recipes
            .recipes
            .push(recipe("base:ghost_beam", "base:missing"));

        let error = RuntimeContent::build(&base, None).expect_err("dangling reference");
        assert_eq!(error.code(), "runtime.invalid_documents");
        match &error {
            RuntimeContentError::InvalidDocuments(inner) => {
                assert_eq!(inner.code(), "docs.unknown_material");
            }
            other => panic!("expected document error, got {other}"),
        }
        assert!(error.source().is_some());
        assert!(error.to_string().contains("base:missing"));
    }

    #[test]
    fn prop_reference_failure_is_delegated() {
        let mut base = ContentDocuments::empty();
        base.props
            .props
            .push(prop("base:ghost_bed", "base:missing_room"));

        let error = RuntimeContent::build(&base, None).expect_err("dangling prop room");
        assert_eq!(error.code(), "runtime.invalid_documents");
        match &error {
            RuntimeContentError::InvalidDocuments(inner) => {
                assert_eq!(inner.code(), "docs.unknown_room");
            }
            other => panic!("expected document error, got {other}"),
        }
        assert!(error.to_string().contains("base:missing_room"));
    }

    #[test]
    fn checksum_is_independent_of_insertion_order() {
        let base = base_documents();
        let mut forward = ContentDocuments::empty();
        forward
            .materials
            .materials
            .push(material("live:alpha", 1.0));
        forward.materials.materials.push(material("live:beta", 2.0));
        forward
            .tech
            .tech
            .push(tech("live:alpha_tech", "base:cottage"));

        let mut reversed = ContentDocuments::empty();
        reversed
            .tech
            .tech
            .push(tech("live:alpha_tech", "base:cottage"));
        reversed
            .materials
            .materials
            .push(material("live:beta", 2.0));
        reversed
            .materials
            .materials
            .push(material("live:alpha", 1.0));

        let first = RuntimeContent::build(&base, Some(&forward)).expect("forward");
        let second = RuntimeContent::build(&base, Some(&reversed)).expect("reversed");
        assert_eq!(first, second);
        assert_eq!(first.documents_checksum(), second.documents_checksum());
        assert_eq!(first.documents_checksum().len(), 71);
    }

    #[test]
    fn checksum_changes_when_a_definition_changes() {
        let base = base_documents();
        let mut live = ContentDocuments::empty();
        live.materials.materials.push(material("live:alpha", 1.0));
        let original = RuntimeContent::build(&base, Some(&live)).expect("original");

        let mut changed = ContentDocuments::empty();
        changed
            .materials
            .materials
            .push(material("live:alpha", 1.5));
        let updated = RuntimeContent::build(&base, Some(&changed)).expect("changed");

        assert_ne!(original.documents_checksum(), updated.documents_checksum());
        assert_eq!(
            original.definition_counts(),
            updated.definition_counts(),
            "a value change must not change counts"
        );
    }

    #[test]
    fn definition_read_helpers_cover_all_six_kinds() {
        let content = RuntimeContent::build(&base_documents(), None).expect("base resolves");
        assert_eq!(DEFINITION_KINDS.len(), 6);
        for kind in DEFINITION_KINDS {
            assert!(is_definition_kind(kind), "{kind}");
        }
        assert!(!is_definition_kind("material"));
        assert!(!is_definition_kind("unknown"));

        let cases = [
            ("materials", "base:steel", "content.material.test"),
            ("props", "base:bed", "content.prop.test"),
            ("rooms", "base:bedroom", "content.room.test"),
            ("recipes", "base:beam", "content.recipe.test"),
            ("buildings", "base:cottage", "content.building.test"),
            ("tech", "base:carpentry", "content.tech.test"),
        ];
        for (kind, id, name_key) in cases {
            assert_eq!(content.definition_ids_for_kind(kind), vec![id]);
            assert_eq!(content.definition_name_key(kind, id), Some(name_key));
            let value = content
                .definition_value(kind, id)
                .expect("resolved definition serializes");
            assert_eq!(value["id"], id);
            assert_eq!(value["name_key"], name_key);
        }

        let recipe = content
            .definition_value("recipes", "base:beam")
            .expect("recipe value");
        assert_eq!(recipe["outputs"][0]["material"], "base:steel");
        assert_eq!(recipe["outputs"][0]["quantity"], 1);
        assert_eq!(recipe["seconds"], 10);

        let building = content
            .definition_value("buildings", "base:cottage")
            .expect("building value");
        assert_eq!(building["footprint"], serde_json::json!([2, 2]));
        assert_eq!(building["stories"], 1);
        assert_eq!(building["rooms"], serde_json::json!(["base:bedroom"]));
        assert_eq!(building["materials"], serde_json::json!([]));

        let tech = content
            .definition_value("tech", "base:carpentry")
            .expect("tech value");
        assert_eq!(tech["cost"], 10);
        assert_eq!(tech["requires"], serde_json::json!([]));
        assert_eq!(tech["unlocks"], serde_json::json!(["base:cottage"]));

        assert!(content
            .definition_name_key("materials", "base:missing")
            .is_none());
        assert!(content
            .definition_value("materials", "base:missing")
            .is_none());
        assert!(content.definition_name_key("bogus", "base:steel").is_none());
        assert!(content.definition_value("bogus", "base:steel").is_none());
    }
}
