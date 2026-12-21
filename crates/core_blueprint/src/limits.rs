//! Package size and shape limits.

/// Maximum metadata JSON size (1 MiB).
pub const MAX_METADATA_BYTES: usize = 1024 * 1024;

/// Maximum voxel stream size (64 MiB).
pub const MAX_VOXEL_STREAM_BYTES: usize = 64 * 1024 * 1024;

/// Maximum non-empty chunks in one package.
pub const MAX_CHUNKS: usize = core_voxel::volume::MAX_CHUNKS;

/// Maximum solid voxels in one package (8M).
pub const MAX_SOLID_VOXELS: u64 = 8_000_000;

/// Maximum nominal voxels in the declared volume grid, including air.
///
/// The volume stores chunks sparsely, so a declared grid costs only its chunk
/// slot table; the voxel data is bounded separately by [`MAX_CHUNKS`], the
/// solid-voxel budget, and the 64 MiB stream cap. The grid cap therefore
/// follows the chunk budget: 4,096 chunks of 32³ = 134,217,728 nominal voxels
/// (the largest cube is 512 × 512 × 512). This admits the editor's
/// 512 × 256 × 512 large volume without letting an untrusted header declare an
/// unbounded grid.
pub const MAX_VOLUME_VOXELS: u64 = MAX_CHUNKS as u64 * core_voxel::CHUNK_VOLUME as u64;

/// Maximum total size of one `.tsbp` file accepted by the file-path loaders
/// and the local library (96 MiB).
///
/// The v1 package format caps `blueprint.json` at 1 MiB and `voxels.bin` at
/// 64 MiB but has no total package cap, and the optional thumbnail is uncapped.
/// The limit admits the maximum metadata plus voxel stream with room for
/// roughly 31 MiB of zip overhead and thumbnail. A larger file is rejected
/// from its stat before it is read or its zip central directory is parsed.
/// This is a load policy, not a new package format limit; the in-memory loader
/// is caller-owned and does not copy or re-check the input.
pub const MAX_PACKAGE_BYTES: u64 = 96 * 1024 * 1024;

/// Maximum entries in one `.tsbp` package (3).
///
/// A v1 package holds `blueprint.json`, `voxels.bin`, and the optional
/// `thumbnail.png`. A larger central directory is rejected before any entry
/// payload is read, which bounds package parsing work to a constant.
pub const MAX_PACKAGE_ENTRIES: usize = 3;

/// Maximum functional props in one package.
pub const MAX_PROPS: usize = 10_000;

/// Maximum characters in optional package metadata `name`.
pub const MAX_METADATA_NAME_CHARS: usize = 64;

/// Maximum characters in optional package metadata `author`.
pub const MAX_METADATA_AUTHOR_CHARS: usize = 64;

/// Maximum entries in optional package metadata `tags`.
pub const MAX_METADATA_TAGS: usize = 8;

/// Maximum characters in one optional package metadata tag.
pub const MAX_METADATA_TAG_CHARS: usize = 24;
