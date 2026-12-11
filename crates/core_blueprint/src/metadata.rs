//! `blueprint.json` metadata.

use std::collections::{BTreeMap, HashSet};

use core_structure::StructureSpec;
use serde::{Deserialize, Serialize};

use crate::error::BlueprintError;
use crate::limits::{
    MAX_METADATA_AUTHOR_CHARS, MAX_METADATA_NAME_CHARS, MAX_METADATA_TAGS, MAX_METADATA_TAG_CHARS,
};

/// Current `.tsbp` metadata/package format.
pub const FORMAT_VERSION: u16 = 1;

/// Optional curated blueprint metadata for an editor/display form.
///
/// This object is separate from the legacy top-level `name`, `author`, and
/// `tags` fields so a package written before the object existed stays
/// byte-identical (the whole object is omitted when absent or empty). It is
/// part of the canonical metadata JSON, so setting it changes the content
/// hash.
///
/// When saved, values are normalized: surrounding whitespace is trimmed, tags
/// are lowercased, empty objects are dropped, and the limits in
/// [`crate::limits`] are enforced. A loaded value must already be canonical;
/// non-canonical metadata is rejected with [`BlueprintError::MetadataInvalid`].
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PackageMetadata {
    /// Human-readable display name.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    /// Author display name.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub author: Option<String>,
    /// Lowercase search tags.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tags: Vec<String>,
}

impl PackageMetadata {
    /// `true` when no field carries a value.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.name.is_none() && self.author.is_none() && self.tags.is_empty()
    }

    /// Set the display name.
    #[must_use]
    pub fn with_name(mut self, name: impl Into<String>) -> Self {
        self.name = Some(name.into());
        self
    }

    /// Set the author display name.
    #[must_use]
    pub fn with_author(mut self, author: impl Into<String>) -> Self {
        self.author = Some(author.into());
        self
    }

    /// Replace the tags.
    #[must_use]
    pub fn with_tags<I, S>(mut self, tags: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        self.tags = tags.into_iter().map(Into::into).collect();
        self
    }

    /// Trim and lowercase values in place, then enforce every metadata limit.
    ///
    /// Empty text fields become `None`, tags become trimmed lowercase, and an
    /// object with no remaining values stays empty (the manifest serializer
    /// omits it). Duplicate tags after normalization are rejected.
    pub fn normalize(&mut self) -> Result<(), BlueprintError> {
        self.name = normalize_text_field("name", self.name.take(), MAX_METADATA_NAME_CHARS)?;
        self.author =
            normalize_text_field("author", self.author.take(), MAX_METADATA_AUTHOR_CHARS)?;

        if self.tags.len() > MAX_METADATA_TAGS {
            return Err(metadata_limit_error("tags", MAX_METADATA_TAGS as u64));
        }
        let mut normalized = Vec::with_capacity(self.tags.len());
        let mut seen = HashSet::with_capacity(self.tags.len());
        for raw in std::mem::take(&mut self.tags) {
            let tag = raw.trim().to_lowercase();
            validate_text("tag", &tag, MAX_METADATA_TAG_CHARS)?;
            if !seen.insert(tag.clone()) {
                return Err(BlueprintError::MetadataInvalid(format!(
                    "duplicate tag {tag:?}"
                )));
            }
            normalized.push(tag);
        }
        self.tags = normalized;
        Ok(())
    }

    /// Validate an already normalized value without changing it.
    ///
    /// Loading uses this so the bytes hashed by the package loader are exactly
    /// the bytes a canonical writer produced. A non-canonical tag (uppercase,
    /// padded, or duplicated) is rejected instead of silently rewritten.
    pub fn validate_normalized(&self) -> Result<(), BlueprintError> {
        if let Some(name) = &self.name {
            validate_normalized_text("name", name, MAX_METADATA_NAME_CHARS)?;
        }
        if let Some(author) = &self.author {
            validate_normalized_text("author", author, MAX_METADATA_AUTHOR_CHARS)?;
        }
        if self.tags.len() > MAX_METADATA_TAGS {
            return Err(metadata_limit_error("tags", MAX_METADATA_TAGS as u64));
        }
        let mut seen = HashSet::with_capacity(self.tags.len());
        for tag in &self.tags {
            validate_text("tag", tag, MAX_METADATA_TAG_CHARS)?;
            if tag.trim() != tag.as_str() {
                return Err(BlueprintError::MetadataInvalid(format!(
                    "tag {tag:?} must be trimmed"
                )));
            }
            if tag.to_lowercase() != *tag {
                return Err(BlueprintError::MetadataInvalid(format!(
                    "tag {tag:?} must be lowercase"
                )));
            }
            if !seen.insert(tag) {
                return Err(BlueprintError::MetadataInvalid(format!(
                    "duplicate tag {tag:?}"
                )));
            }
        }
        Ok(())
    }
}

/// Serde predicate: omit `metadata` when absent or empty.
pub(crate) fn is_empty_metadata(metadata: &Option<PackageMetadata>) -> bool {
    metadata.as_ref().is_none_or(PackageMetadata::is_empty)
}

fn normalize_text_field(
    field: &str,
    value: Option<String>,
    limit: usize,
) -> Result<Option<String>, BlueprintError> {
    value
        .map(|value| {
            let value = value.trim().to_string();
            if value.is_empty() {
                Ok(None)
            } else {
                validate_text(field, &value, limit)?;
                Ok(Some(value))
            }
        })
        .transpose()
        .map(Option::flatten)
}

fn validate_normalized_text(field: &str, value: &str, limit: usize) -> Result<(), BlueprintError> {
    validate_text(field, value, limit)?;
    if value.trim() != value {
        return Err(BlueprintError::MetadataInvalid(format!(
            "{field} must be trimmed"
        )));
    }
    Ok(())
}

fn validate_text(field: &str, value: &str, limit: usize) -> Result<(), BlueprintError> {
    let chars = value.chars().count();
    if chars == 0 {
        return Err(BlueprintError::MetadataInvalid(format!(
            "{field} must not be empty"
        )));
    }
    if chars > limit {
        return Err(metadata_limit_error(field, limit as u64));
    }
    if value.chars().any(char::is_control) {
        return Err(BlueprintError::MetadataInvalid(format!(
            "{field} must not contain control characters"
        )));
    }
    Ok(())
}

fn metadata_limit_error(field: &str, limit: u64) -> BlueprintError {
    BlueprintError::MetadataInvalid(format!("{field} exceeds the limit of {limit}"))
}

/// One detected room in a blueprint.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RoomRecord {
    /// Stable room id within the blueprint.
    pub id: String,
    /// Room type, such as `bedroom` or `kitchen`.
    #[serde(rename = "type")]
    pub room_type: String,
    /// Floor index, 0-based.
    pub floor: u32,
    /// Floor area in square metres.
    pub area_m2: f32,
    /// Room volume in cubic metres.
    pub volume_m3: f32,
    /// Bed count, when applicable.
    #[serde(default)]
    pub beds: u32,
    /// Door count.
    #[serde(default)]
    pub doors: u32,
    /// Window count.
    #[serde(default)]
    pub windows: u32,
}

/// Serialized door state carried by a [`PropRecord`] with id `base:door`.
///
/// The origin cell is the record's `position`, floored to a 10 cm cell. The
/// closed footprint is the origin plus the cell above it; [`axis`] and
/// [`hinge`] use the stable tags from `core_voxel::door`. Packages written
/// before doors were serialized omit the parent field entirely, so they stay
/// byte-identical.
///
/// [`axis`]: Self::axis
/// [`hinge`]: Self::hinge
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DoorProp {
    /// Closed leaf axis: `x` or `z`.
    pub axis: String,
    /// Swing side: `left` or `right`.
    pub hinge: String,
    /// Whether the leaf currently occupies the open swing cells.
    #[serde(default)]
    pub open: bool,
}

/// One functional prop placed in a blueprint.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PropRecord {
    /// Content id, for example `base:bed_single`.
    pub id: String,
    /// Position in metres.
    pub position: [f32; 3],
    /// Rotation in degrees around Y.
    #[serde(default)]
    pub rotation: f32,
    /// Door entity state; `Some` only for `base:door` records.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub door: Option<DoorProp>,
}

/// Gameplay statistics derived from the blueprint.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BlueprintStats {
    /// Resident capacity.
    #[serde(default)]
    pub resident_capacity: u32,
    /// Job slots.
    #[serde(default)]
    pub job_slots: u32,
    /// Class band, such as `lower_middle`.
    #[serde(default)]
    pub class: String,
    /// Estimated material cost in abstract cost units.
    ///
    /// Zero is omitted from the canonical JSON so packages written before the
    /// field existed keep their content hash.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub material_cost: f64,
}

impl Default for BlueprintStats {
    fn default() -> Self {
        Self {
            resident_capacity: 0,
            job_slots: 0,
            class: "lower_middle".to_string(),
            material_cost: 0.0,
        }
    }
}

fn is_zero_f64(value: &f64) -> bool {
    *value == 0.0
}

/// Content dependencies required to load the blueprint.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Dependencies {
    /// Minimum game version expression.
    #[serde(default)]
    pub game: String,
    /// Required mod ids.
    #[serde(default)]
    pub mods: Vec<String>,
    /// Required resource pack ids.
    #[serde(default)]
    pub resource_packs: Vec<String>,
}

impl Default for Dependencies {
    fn default() -> Self {
        Self {
            game: ">=0.1.0".to_string(),
            mods: Vec::new(),
            resource_packs: Vec::new(),
        }
    }
}

/// Metadata stored in `blueprint.json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BlueprintMetadata {
    /// Package/metadata format version.
    pub format_version: u16,
    /// Stable content id, for example `local:river_house_01`.
    pub id: String,
    /// Human-readable name.
    pub name: String,
    /// Author display name.
    pub author: String,
    /// Search tags.
    #[serde(default)]
    pub tags: Vec<String>,
    /// Volume bounds in metres `[x, y, z]`.
    pub bounds_m: [f32; 3],
    /// Number of non-air voxels.
    pub solid_voxels: u64,
    /// Material key to voxel/litre count.
    #[serde(default)]
    pub materials: BTreeMap<String, u64>,
    /// Detected rooms.
    #[serde(default)]
    pub rooms: Vec<RoomRecord>,
    /// Functional props.
    #[serde(default)]
    pub props: Vec<PropRecord>,
    /// Derived stats.
    pub stats: BlueprintStats,
    /// Optional structural system and declared limits.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub structure: Option<StructureSpec>,
    /// Content dependencies.
    pub dependencies: Dependencies,
    /// Optional curated metadata for an editor/display form.
    ///
    /// Omitted from the canonical JSON when absent or empty, so packages
    /// written before this field existed keep their bytes and content hash.
    /// When present it is inside the hashed manifest JSON.
    #[serde(default, skip_serializing_if = "is_empty_metadata")]
    pub metadata: Option<PackageMetadata>,
    /// Canonical content hash, `blake3:<hex>`.
    #[serde(default)]
    pub content_hash: String,
}

impl BlueprintMetadata {
    /// Construct minimal metadata with the current format version.
    #[must_use]
    pub fn new(id: impl Into<String>, name: impl Into<String>) -> Self {
        Self {
            format_version: FORMAT_VERSION,
            id: id.into(),
            name: name.into(),
            author: "player".to_string(),
            tags: Vec::new(),
            bounds_m: [0.0; 3],
            solid_voxels: 0,
            materials: BTreeMap::new(),
            rooms: Vec::new(),
            props: Vec::new(),
            stats: BlueprintStats::default(),
            structure: None,
            dependencies: Dependencies::default(),
            metadata: None,
            content_hash: String::new(),
        }
    }

    /// Optional curated metadata, when the package carries it.
    #[must_use]
    pub fn package_metadata(&self) -> Option<&PackageMetadata> {
        self.metadata.as_ref()
    }

    /// Replace the optional curated metadata.
    pub fn set_package_metadata(&mut self, metadata: Option<PackageMetadata>) {
        self.metadata = metadata;
    }

    /// Normalize the optional metadata for a canonical write.
    ///
    /// An empty object is stored as `None` so it is omitted from the JSON.
    pub(crate) fn normalize_package_metadata(&mut self) -> Result<(), BlueprintError> {
        if let Some(metadata) = self.metadata.as_mut() {
            metadata.normalize()?;
            if metadata.is_empty() {
                self.metadata = None;
            }
        }
        Ok(())
    }

    /// Validate optional metadata that is already in canonical form.
    pub(crate) fn validate_package_metadata(&self) -> Result<(), BlueprintError> {
        if let Some(metadata) = self.metadata.as_ref() {
            metadata.validate_normalized()?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_metadata_serializes_empty_and_roundtrips() {
        let metadata = PackageMetadata::default();
        assert!(metadata.is_empty());
        let json = serde_json::to_string(&metadata).expect("serialize");
        assert_eq!(json, "{}");
        let parsed: PackageMetadata = serde_json::from_str(&json).expect("parse");
        assert_eq!(parsed, metadata);
    }

    #[test]
    fn normalize_trims_and_lowercases_tags() {
        let mut metadata = PackageMetadata::default()
            .with_name("  Timber Hall  ")
            .with_author(" Ada ")
            .with_tags([" Wood ", "Stone"]);
        metadata.normalize().expect("normalize");
        assert_eq!(metadata.name.as_deref(), Some("Timber Hall"));
        assert_eq!(metadata.author.as_deref(), Some("Ada"));
        assert_eq!(metadata.tags, vec!["wood", "stone"]);
        metadata.validate_normalized().expect("canonical");
    }

    #[test]
    fn blank_fields_are_dropped() {
        let mut metadata = PackageMetadata::default()
            .with_name("   ")
            .with_author("")
            .with_tags(Vec::<String>::new());
        metadata.normalize().expect("normalize");
        assert!(metadata.is_empty());
    }

    #[test]
    fn duplicate_tags_are_rejected_after_normalization() {
        let mut metadata = PackageMetadata::default().with_tags(["Wood", " wood "]);
        let error = metadata.normalize().expect_err("duplicate");
        assert_eq!(error.code(), "blueprint.metadata_invalid");
    }

    #[test]
    fn overlong_name_is_rejected() {
        let mut metadata = PackageMetadata::default().with_name("a".repeat(65));
        let error = metadata.normalize().expect_err("too long");
        assert_eq!(error.code(), "blueprint.metadata_invalid");
    }

    #[test]
    fn too_many_tags_are_rejected() {
        let tags: Vec<String> = (0..9).map(|index| format!("tag{index}")).collect();
        let mut metadata = PackageMetadata::default().with_tags(tags);
        let error = metadata.normalize().expect_err("too many");
        assert_eq!(error.code(), "blueprint.metadata_invalid");
    }

    #[test]
    fn overlong_tag_is_rejected() {
        let mut metadata = PackageMetadata::default().with_tags(["a".repeat(25)]);
        let error = metadata.normalize().expect_err("too long tag");
        assert_eq!(error.code(), "blueprint.metadata_invalid");
    }

    #[test]
    fn control_characters_are_rejected() {
        let mut metadata = PackageMetadata::default().with_name("bad\nname");
        let error = metadata.normalize().expect_err("control");
        assert_eq!(error.code(), "blueprint.metadata_invalid");
    }

    #[test]
    fn unknown_fields_are_rejected() {
        let result = serde_json::from_str::<PackageMetadata>(r#"{"name":"x","bogus":1}"#);
        assert!(result.is_err());
    }

    #[test]
    fn noncanonical_loaded_metadata_is_rejected() {
        let parsed: PackageMetadata = serde_json::from_str(r#"{"tags":["Wood"]}"#).expect("parse");
        let error = parsed.validate_normalized().expect_err("not canonical");
        assert_eq!(error.code(), "blueprint.metadata_invalid");
    }

    #[test]
    fn full_metadata_roundtrips() {
        let metadata = PackageMetadata::default()
            .with_name("Timber Hall")
            .with_author("Ada")
            .with_tags(["wood", "timber"]);
        let json = serde_json::to_string(&metadata).expect("serialize");
        let parsed: PackageMetadata = serde_json::from_str(&json).expect("parse");
        assert_eq!(parsed, metadata);
        assert!(json.contains("\"name\":\"Timber Hall\""));
        assert!(json.contains("\"tags\":[\"wood\",\"timber\"]"));
    }
}
