//! Shared size-capped file reads for manifest loaders.
//!
//! A manifest is untrusted input. Callers read through this helper so a broken
//! or hostile file cannot force an unbounded allocation before its size is
//! checked.

use std::fs::File;
use std::io::{self, Read};
use std::path::Path;

/// Outcome of reading at most `limit + 1` bytes from a file.
pub(crate) enum BoundedRead {
    /// The file fit within the limit.
    Within(Vec<u8>),
    /// The file exceeded the limit.
    TooLarge {
        /// Bytes observed, capped at `limit + 1`.
        bytes: u64,
    },
}

/// Read `path` without buffering more than `limit + 1` bytes.
///
/// The reader stops as soon as the cap is crossed, so an oversized file never
/// occupies more than `limit + 1` bytes in memory.
///
/// # Errors
///
/// Returns the underlying [`io::Error`] when the file cannot be opened or read.
pub(crate) fn read_capped(path: &Path, limit: u64) -> io::Result<BoundedRead> {
    let file = File::open(path)?;
    let mut bytes = Vec::new();
    file.take(limit.saturating_add(1)).read_to_end(&mut bytes)?;
    let read = u64::try_from(bytes.len()).unwrap_or(u64::MAX);
    if read > limit {
        Ok(BoundedRead::TooLarge { bytes: read })
    } else {
        Ok(BoundedRead::Within(bytes))
    }
}
