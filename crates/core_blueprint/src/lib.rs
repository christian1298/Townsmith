//! Versioned `.tsbp` blueprint packages.
//!
//! A package is a zip containing `blueprint.json` and a canonical
//! `voxels.bin` stream. The voxel stream is palette + RLE per non-empty 32³
//! chunk, stored with the zip `Stored` method for v1; zstd/deflate can be
//! added as a new format version.
//!
//! The content hash is BLAKE3 over a domain tag, canonical metadata JSON, and
//! the voxel stream. Loading verifies the hash, chunk coordinates, palette
//! runs, bounds, and solid count.

#![forbid(unsafe_code)]

pub mod activation;
pub mod cost;
pub mod dependencies;
pub mod error;
pub mod format;
pub mod hash;
pub mod library;
pub mod limits;
pub mod metadata;
pub mod package;

pub use activation::{
    activate_with_dependencies, preview_activation, resolve_dependencies, verify_activated,
    ActivatedEntry, ActivatedPackage, ActivationDefinition, ActivationError, ActivationPackage,
    ActivationPreview, ActiveRegistry, Blocker, BlockerCode, DependencyResolution, LibraryIndex,
    LibraryPackage, ResolutionBlocker, ResolutionCode, ResolutionState, ResolvedDependency,
    ResolvedPackage, SavedPackage, KIND_BLUEPRINT,
};
pub use core_structure::{StructuralSystem, StructureError, StructureSpec, StructureSummary};
pub use cost::{
    count_blueprint_materials, estimate_material_cost, CostEstimate, MaterialCostLine,
    MaterialPrice, MaterialPriceTable,
};
pub use dependencies::{
    declared as declared_dependencies, inspect as inspect_dependencies,
    validate as validate_dependencies, validate_with as validate_dependencies_with,
    DeclaredDependencies, DependencyIssue, DependencyKind, DependencyReason, DependencyStatus,
    InspectionReport,
};
pub use error::BlueprintError;
pub use format::{decode_voxels, encode_voxels, DecodedVoxels};
pub use hash::compute_hash;
pub use library::{
    BlueprintLibrary, BlueprintLibraryError, LibraryEntry, LibraryInsert, LibrarySummary,
};
pub use limits::{
    MAX_CHUNKS, MAX_METADATA_AUTHOR_CHARS, MAX_METADATA_BYTES, MAX_METADATA_NAME_CHARS,
    MAX_METADATA_TAGS, MAX_METADATA_TAG_CHARS, MAX_PACKAGE_BYTES, MAX_PACKAGE_ENTRIES,
    MAX_SOLID_VOXELS, MAX_VOLUME_VOXELS, MAX_VOXEL_STREAM_BYTES,
};
pub use metadata::{
    BlueprintMetadata, BlueprintStats, Dependencies, DoorProp, PackageMetadata, PropRecord,
    RoomRecord, FORMAT_VERSION,
};
pub use package::{
    inspect_archive, load_tsbp, load_tsbp_with_dependencies, load_tsbp_with_dependency_issues,
    load_tsbp_with_dependency_provider, load_tsbp_with_dependency_provider_issues, save_tsbp,
    save_tsbp_with_hash, Blueprint, BlueprintDependencyError, PackageInspection,
};
