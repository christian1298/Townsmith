//! Deny-by-default validation for untrusted mod scripts (v1, no runtime).
//!
//! Phase 7 needs one canonical answer to "may this pack ship a script?" before
//! any execution layer exists. [`validate_pack`] reads one pack's
//! `sandbox.json`, validates it against a fixed allow-list and fixed caps, and
//! inspects the declared WebAssembly module's header without executing a
//! single instruction.
//!
//! # v1 manifest
//!
//! ```json
//! {
//!   "format_version": 1,
//!   "module": "scripts/main.wasm",
//!   "exports": ["on_tick"],
//!   "limits": { "memory_pages": 16, "fuel": 1000000 }
//! }
//! ```
//!
//! | Field | Rule |
//! |---|---|
//! | `format_version` | Must be [`SANDBOX_FORMAT_VERSION`] |
//! | `module` | Relative, `.wasm`, no `.`/`..`/root/prefix component, no `\`, canonicalized inside the pack |
//! | `exports` | Non-empty, unique, every name in [`ALLOWED_EXPORTS`] |
//! | `limits.memory_pages` | 1..=[`MAX_MEMORY_PAGES`] (each page is 64 KiB) |
//! | `limits.fuel` | 1..=[`MAX_FUEL`] |
//! | `imports` | Optional; every name in [`ALLOWED_HOST_IMPORTS`] (empty in v1) |
//!
//! Unknown fields are rejected. The module header must carry the WASM magic
//! and version, contain only known section IDs, declare no imports, no more
//! than one memory whose minimum is within the manifest cap, and export a
//! function for every declared hook.
//!
//! # Scope
//!
//! Validation only. There is no interpreter, no runtime dependency, no
//! filesystem or network capability, no host ABI, and no download path. A
//! pack that passes this validator is *eligible* for a future sandbox; it is
//! not executed by this module, the server, or the client.
//!
//! # Errors
//!
//! Every failure carries a stable `sandbox.*` code from [`SandboxError::code`].
//!
//! # Example
//!
//! ```
//! use core_city::mod_sandbox::{validate_module, SandboxManifest};
//!
//! let manifest = SandboxManifest::parse(
//!     r#"{"format_version":1,"module":"scripts/main.wasm",
//!         "exports":["on_tick"],"limits":{"memory_pages":16,"fuel":1000}}"#,
//! )
//! .expect("valid manifest");
//! let module = [
//!     0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, // magic + version
//!     0x07, 0x0b, 0x01, 0x07, b'o', b'n', b'_', b't', b'i', b'c', b'k', 0x00, 0x00,
//! ];
//! let header = validate_module(&module, &manifest).expect("valid header");
//! assert_eq!(header.exports, ["on_tick"]);
//! ```

use std::collections::BTreeSet;
use std::error::Error;
use std::fmt;
use std::fs;
use std::io;
use std::path::{Component, Path, PathBuf};

use serde::Deserialize;

use crate::bounded_read::{read_capped, BoundedRead};

/// Sandbox manifest format version understood by this validator.
pub const SANDBOX_FORMAT_VERSION: u32 = 1;

/// File name of the sandbox manifest inside a pack directory.
pub const SANDBOX_MANIFEST_FILE: &str = "sandbox.json";

/// Largest accepted `sandbox.json`, in bytes.
pub const MAX_MANIFEST_BYTES: u64 = 64 * 1024;

/// Largest accepted module file, in bytes. Matches the pack file limit.
pub const MAX_MODULE_BYTES: u64 = 8 * 1024 * 1024;

/// Largest accepted linear-memory size, in 64 KiB pages (64 MiB).
pub const MAX_MEMORY_PAGES: u32 = 1024;

/// Largest accepted fuel budget, in abstract instruction units.
pub const MAX_FUEL: u64 = 50_000_000;

/// Host-callable hooks a script may declare, in v1.
///
/// Anything outside this list is rejected rather than ignored, so the list can
/// only grow through a documented change.
pub const ALLOWED_EXPORTS: [&str; 4] = [
    "on_build_complete",
    "on_day_start",
    "on_placement",
    "on_tick",
];

/// Host imports a script may declare, in v1.
///
/// Empty on purpose: the deny-by-default posture means a script has no host
/// capability until a future runtime defines and reviews one.
pub const ALLOWED_HOST_IMPORTS: [&str; 0] = [];

/// Every stable error code this module can return.
pub const ERROR_CODES: [&str; 26] = [
    "sandbox.io",
    "sandbox.manifest_missing",
    "sandbox.manifest_too_large",
    "sandbox.invalid_manifest",
    "sandbox.format_version",
    "sandbox.module_path",
    "sandbox.module_escape",
    "sandbox.module_missing",
    "sandbox.module_not_file",
    "sandbox.module_too_large",
    "sandbox.module_magic",
    "sandbox.module_version",
    "sandbox.module_truncated",
    "sandbox.module_malformed",
    "sandbox.module_section_unknown",
    "sandbox.module_section_duplicate",
    "sandbox.module_memory_count",
    "sandbox.module_memory_limit",
    "sandbox.module_import_forbidden",
    "sandbox.export_empty",
    "sandbox.export_forbidden",
    "sandbox.export_duplicate",
    "sandbox.export_missing",
    "sandbox.memory_limit",
    "sandbox.fuel_limit",
    "sandbox.import_forbidden",
];

const WASM_MAGIC: [u8; 4] = *b"\0asm";
const WASM_VERSION: [u8; 4] = [1, 0, 0, 0];
const LAST_KNOWN_SECTION: u8 = 12;

/// A validated sandbox manifest. Metadata only; nothing has been executed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SandboxManifest {
    /// Module path as declared, guaranteed relative and `.wasm`.
    pub module: String,
    /// Declared hooks, in declared order, unique and allow-listed.
    pub exports: Vec<String>,
    /// Declared linear-memory cap in 64 KiB pages.
    pub memory_pages: u32,
    /// Declared fuel budget in abstract instruction units.
    pub fuel: u64,
    /// Declared host imports; always empty in v1.
    pub imports: Vec<String>,
}

impl SandboxManifest {
    /// Parse and validate manifest JSON.
    ///
    /// This performs no filesystem access; use [`validate_pack`] to also check
    /// the module file.
    ///
    /// # Errors
    ///
    /// Returns [`SandboxError::ManifestInvalid`] for malformed JSON, unknown
    /// fields, or a missing field, and the rule-specific variants for a bad
    /// module path, export, limit, or import.
    pub fn parse(json: &str) -> Result<Self, SandboxError> {
        let raw: RawManifest =
            serde_json::from_str(json).map_err(|source| SandboxError::ManifestInvalid {
                reason: format!("malformed JSON: {source}"),
            })?;
        Self::from_raw(raw)
    }

    fn from_raw(raw: RawManifest) -> Result<Self, SandboxError> {
        if raw.format_version != SANDBOX_FORMAT_VERSION {
            return Err(SandboxError::FormatVersion {
                found: raw.format_version,
                expected: SANDBOX_FORMAT_VERSION,
            });
        }

        validate_module_path(&raw.module)?;

        if raw.exports.is_empty() {
            return Err(SandboxError::ExportEmpty);
        }
        let mut declared = BTreeSet::new();
        for name in &raw.exports {
            if !is_allowed_export(name) {
                return Err(SandboxError::ExportForbidden { name: name.clone() });
            }
            if !declared.insert(name.as_str()) {
                return Err(SandboxError::ExportDuplicate { name: name.clone() });
            }
        }

        if raw.limits.memory_pages == 0 || raw.limits.memory_pages > MAX_MEMORY_PAGES {
            return Err(SandboxError::MemoryLimit {
                pages: raw.limits.memory_pages,
                limit: MAX_MEMORY_PAGES,
            });
        }
        if raw.limits.fuel == 0 || raw.limits.fuel > MAX_FUEL {
            return Err(SandboxError::FuelLimit {
                fuel: raw.limits.fuel,
                limit: MAX_FUEL,
            });
        }

        let mut imports = BTreeSet::new();
        for name in &raw.imports {
            if !is_allowed_host_import(name) {
                return Err(SandboxError::ImportForbidden { name: name.clone() });
            }
            if !imports.insert(name.as_str()) {
                return Err(SandboxError::ImportForbidden { name: name.clone() });
            }
        }

        Ok(Self {
            module: raw.module,
            exports: raw.exports,
            memory_pages: raw.limits.memory_pages,
            fuel: raw.limits.fuel,
            imports: raw.imports,
        })
    }

    /// Declared module path as a [`Path`].
    #[must_use]
    pub fn module_path(&self) -> &Path {
        Path::new(&self.module)
    }
}

/// Header facts read from a module, with no instructions executed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ModuleHeader {
    /// Module size in bytes.
    pub bytes: u64,
    /// Section IDs in file order, including repeated custom sections.
    pub sections: Vec<u8>,
    /// Declared import entries. Always `0` for an accepted module.
    pub imports: u64,
    /// Export names in file order.
    pub exports: Vec<String>,
    /// Declared linear-memory minimum, when a memory section exists.
    pub memory_pages: Option<u32>,
}

/// Result of validating one pack's sandbox contract.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SandboxReport {
    /// Validated manifest.
    pub manifest: SandboxManifest,
    /// Validated module header.
    pub header: ModuleHeader,
}

impl SandboxReport {
    /// Number of imports the module declares. Always `0` in v1.
    #[must_use]
    pub const fn imports(&self) -> u64 {
        self.header.imports
    }
}

/// Validate one pack directory's `sandbox.json` and declared module.
///
/// The manifest is read through a size cap, the module path is canonicalized
/// and confined under `root`, and the module is read through a size cap before
/// [`validate_module`] inspects its header. Nothing is executed and no path
/// outside the pack is opened.
///
/// # Errors
///
/// Returns [`SandboxError::ManifestMissing`] when `root/sandbox.json` is
/// absent, [`SandboxError::ModuleMissing`] when the declared module does not
/// exist, [`SandboxError::ModuleEscape`] when it resolves outside the pack,
/// and every metadata or header rule violation.
pub fn validate_pack(root: &Path) -> Result<SandboxReport, SandboxError> {
    let manifest_path = root.join(SANDBOX_MANIFEST_FILE);
    match fs::metadata(&manifest_path) {
        Ok(metadata) if metadata.is_file() => {}
        Ok(_) => {
            return Err(SandboxError::ManifestInvalid {
                reason: format!("{} is not a file", manifest_path.display()),
            });
        }
        Err(source) if source.kind() == io::ErrorKind::NotFound => {
            return Err(SandboxError::ManifestMissing {
                path: manifest_path,
            });
        }
        Err(source) => {
            return Err(SandboxError::Io {
                path: manifest_path,
                source,
            });
        }
    }

    let bytes = match read_capped(&manifest_path, MAX_MANIFEST_BYTES).map_err(|source| {
        SandboxError::Io {
            path: manifest_path.clone(),
            source,
        }
    })? {
        BoundedRead::Within(bytes) => bytes,
        BoundedRead::TooLarge { bytes } => {
            return Err(SandboxError::ManifestTooLarge {
                path: manifest_path,
                bytes,
                limit: MAX_MANIFEST_BYTES,
            });
        }
    };
    let text = std::str::from_utf8(&bytes).map_err(|_| SandboxError::ManifestInvalid {
        reason: "sandbox.json is not UTF-8".to_owned(),
    })?;
    let manifest = SandboxManifest::parse(text)?;

    let declared_path = root.join(manifest.module_path());
    let resolved = fs::canonicalize(&declared_path).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            SandboxError::ModuleMissing {
                path: declared_path.clone(),
            }
        } else {
            SandboxError::Io {
                path: declared_path.clone(),
                source,
            }
        }
    })?;
    let root_resolved = fs::canonicalize(root).map_err(|source| SandboxError::Io {
        path: root.to_path_buf(),
        source,
    })?;
    if !resolved.starts_with(&root_resolved) {
        return Err(SandboxError::ModuleEscape {
            module: manifest.module.clone(),
        });
    }
    let metadata = fs::metadata(&resolved).map_err(|source| SandboxError::Io {
        path: resolved.clone(),
        source,
    })?;
    if !metadata.is_file() {
        return Err(SandboxError::ModuleNotFile {
            path: declared_path,
        });
    }

    let bytes =
        match read_capped(&resolved, MAX_MODULE_BYTES).map_err(|source| SandboxError::Io {
            path: resolved.clone(),
            source,
        })? {
            BoundedRead::Within(bytes) => bytes,
            BoundedRead::TooLarge { bytes } => {
                return Err(SandboxError::ModuleTooLarge {
                    bytes,
                    limit: MAX_MODULE_BYTES,
                });
            }
        };

    let header = validate_module(&bytes, &manifest)?;
    Ok(SandboxReport { manifest, header })
}

/// Validate module bytes against an already validated manifest.
///
/// Only the header and the section table are decoded: magic, version, section
/// IDs and lengths, the declared import count, the linear-memory minimum, and
/// the export names. Function bodies, code, and data are skipped, never run.
///
/// # Errors
///
/// Returns [`SandboxError::ModuleTooLarge`] past [`MAX_MODULE_BYTES`],
/// [`SandboxError::ModuleMagic`] or [`SandboxError::ModuleVersion`] for a
/// missing WASM header, [`SandboxError::ModuleTruncated`] or
/// [`SandboxError::ModuleMalformed`] for a broken section table, and the
/// import, memory, and export rule violations.
pub fn validate_module(
    bytes: &[u8],
    manifest: &SandboxManifest,
) -> Result<ModuleHeader, SandboxError> {
    let size = u64::try_from(bytes.len()).unwrap_or(u64::MAX);
    if size > MAX_MODULE_BYTES {
        return Err(SandboxError::ModuleTooLarge {
            bytes: size,
            limit: MAX_MODULE_BYTES,
        });
    }
    if bytes.len() < WASM_MAGIC.len() + WASM_VERSION.len() {
        return Err(SandboxError::ModuleTruncated { at: bytes.len() });
    }
    let magic: [u8; 4] = bytes[..4]
        .try_into()
        .map_err(|_| SandboxError::ModuleTruncated { at: 0 })?;
    if magic != WASM_MAGIC {
        return Err(SandboxError::ModuleMagic { found: magic });
    }
    let version: [u8; 4] = bytes[4..8]
        .try_into()
        .map_err(|_| SandboxError::ModuleTruncated { at: 4 })?;
    if version != WASM_VERSION {
        return Err(SandboxError::ModuleVersion { found: version });
    }

    let mut reader = Reader::new(&bytes[8..]);
    let mut sections = Vec::new();
    let mut seen = [false; LAST_KNOWN_SECTION as usize + 1];
    let mut imports = 0_u64;
    let mut export_names = Vec::new();
    let mut memory_pages = None;

    while reader.remaining() > 0 {
        let id = reader.u8()?;
        let length = reader.uleb()?;
        let payload = reader.take(length)?;
        if id > LAST_KNOWN_SECTION {
            return Err(SandboxError::ModuleSectionUnknown { id });
        }
        if id != 0 {
            let slot = &mut seen[usize::from(id)];
            if *slot {
                return Err(SandboxError::ModuleSectionDuplicate { id });
            }
            *slot = true;
        }
        sections.push(id);

        match id {
            2 => {
                let mut section = Reader::new(payload);
                imports = section.uleb()?;
                if imports > 0 {
                    return Err(SandboxError::ModuleImportForbidden { imports });
                }
            }
            5 => {
                let mut section = Reader::new(payload);
                let count = section.uleb()?;
                if count > 1 {
                    return Err(SandboxError::ModuleMemoryCount { count });
                }
                if count == 1 {
                    let flags = section.uleb()?;
                    if flags & !0b11 != 0 {
                        return Err(SandboxError::ModuleMalformed {
                            reason: format!("unsupported memory flags {flags:#x}"),
                        });
                    }
                    let minimum = u32::try_from(section.uleb()?).map_err(|_| {
                        SandboxError::ModuleMalformed {
                            reason: "memory minimum exceeds u32".to_owned(),
                        }
                    })?;
                    if flags & 0b01 == 1 {
                        let _maximum = section.uleb()?;
                    }
                    if minimum > manifest.memory_pages {
                        return Err(SandboxError::ModuleMemoryLimit {
                            pages: minimum,
                            limit: manifest.memory_pages,
                        });
                    }
                    memory_pages = Some(minimum);
                }
            }
            7 => {
                let mut section = Reader::new(payload);
                let count = section.uleb()?;
                for _ in 0..count {
                    let name = section.name()?.to_owned();
                    let kind = section.u8()?;
                    let _index = section.uleb()?;
                    if kind != 0 {
                        return Err(SandboxError::ModuleMalformed {
                            reason: format!("export {name:?} is not a function"),
                        });
                    }
                    export_names.push(name);
                }
            }
            _ => {}
        }
    }

    for name in &manifest.exports {
        if !export_names.iter().any(|exported| exported == name) {
            return Err(SandboxError::ExportMissing { name: name.clone() });
        }
    }

    Ok(ModuleHeader {
        bytes: size,
        sections,
        imports,
        exports: export_names,
        memory_pages,
    })
}

/// Whether `name` is a host-callable hook in v1.
#[must_use]
pub fn is_allowed_export(name: &str) -> bool {
    ALLOWED_EXPORTS.contains(&name)
}

/// Whether `name` is an allowed host import in v1.
#[must_use]
pub fn is_allowed_host_import(name: &str) -> bool {
    ALLOWED_HOST_IMPORTS.contains(&name)
}

/// A sandbox manifest or module rejection.
#[derive(Debug)]
pub enum SandboxError {
    /// An I/O error while reading the manifest or module.
    Io {
        /// Path that failed.
        path: PathBuf,
        /// Underlying error.
        source: io::Error,
    },
    /// The pack has no `sandbox.json`.
    ManifestMissing {
        /// Expected manifest path.
        path: PathBuf,
    },
    /// `sandbox.json` exceeded [`MAX_MANIFEST_BYTES`].
    ManifestTooLarge {
        /// Manifest path.
        path: PathBuf,
        /// Observed size.
        bytes: u64,
        /// Limit.
        limit: u64,
    },
    /// JSON is malformed, not UTF-8, not a file, or carries unknown fields.
    ManifestInvalid {
        /// Human-readable reason.
        reason: String,
    },
    /// Unsupported `format_version`.
    FormatVersion {
        /// Declared version.
        found: u32,
        /// Supported version.
        expected: u32,
    },
    /// The module path is empty, not `.wasm`, or otherwise malformed.
    ModulePath {
        /// Declared path.
        module: String,
        /// Human-readable reason.
        reason: String,
    },
    /// The module path is absolute or uses `..`/`\` and leaves the pack.
    ModuleEscape {
        /// Declared path.
        module: String,
    },
    /// The declared module file does not exist.
    ModuleMissing {
        /// Resolved path that was attempted.
        path: PathBuf,
    },
    /// The declared module path exists but is not a file.
    ModuleNotFile {
        /// Resolved path.
        path: PathBuf,
    },
    /// The module exceeded [`MAX_MODULE_BYTES`].
    ModuleTooLarge {
        /// Observed size.
        bytes: u64,
        /// Limit.
        limit: u64,
    },
    /// The module does not start with the WASM magic.
    ModuleMagic {
        /// Bytes found instead.
        found: [u8; 4],
    },
    /// The module version is not `1`.
    ModuleVersion {
        /// Bytes found instead.
        found: [u8; 4],
    },
    /// The module ended before a declared section or value.
    ModuleTruncated {
        /// Byte offset where the read failed.
        at: usize,
    },
    /// A section payload is structurally invalid.
    ModuleMalformed {
        /// Human-readable reason.
        reason: String,
    },
    /// A section ID outside `0..=12`.
    ModuleSectionUnknown {
        /// Section ID found.
        id: u8,
    },
    /// A non-custom section ID appeared twice.
    ModuleSectionDuplicate {
        /// Section ID repeated.
        id: u8,
    },
    /// The module declares more than one linear memory.
    ModuleMemoryCount {
        /// Declared memory count.
        count: u64,
    },
    /// The module's memory minimum exceeds the manifest cap.
    ModuleMemoryLimit {
        /// Declared pages.
        pages: u32,
        /// Manifest cap.
        limit: u32,
    },
    /// The module imports a host function.
    ModuleImportForbidden {
        /// Declared import entries.
        imports: u64,
    },
    /// The manifest declares no exports.
    ExportEmpty,
    /// An export is not in [`ALLOWED_EXPORTS`].
    ExportForbidden {
        /// Declared name.
        name: String,
    },
    /// An export is declared twice.
    ExportDuplicate {
        /// Repeated name.
        name: String,
    },
    /// The module does not export a declared hook.
    ExportMissing {
        /// Declared name.
        name: String,
    },
    /// `limits.memory_pages` is zero or above [`MAX_MEMORY_PAGES`].
    MemoryLimit {
        /// Declared pages.
        pages: u32,
        /// Limit.
        limit: u32,
    },
    /// `limits.fuel` is zero or above [`MAX_FUEL`].
    FuelLimit {
        /// Declared fuel.
        fuel: u64,
        /// Limit.
        limit: u64,
    },
    /// A declared host import is not in [`ALLOWED_HOST_IMPORTS`].
    ImportForbidden {
        /// Declared name.
        name: String,
    },
}

impl SandboxError {
    /// Stable error code for diagnostics and bridge payloads.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Io { .. } => "sandbox.io",
            Self::ManifestMissing { .. } => "sandbox.manifest_missing",
            Self::ManifestTooLarge { .. } => "sandbox.manifest_too_large",
            Self::ManifestInvalid { .. } => "sandbox.invalid_manifest",
            Self::FormatVersion { .. } => "sandbox.format_version",
            Self::ModulePath { .. } => "sandbox.module_path",
            Self::ModuleEscape { .. } => "sandbox.module_escape",
            Self::ModuleMissing { .. } => "sandbox.module_missing",
            Self::ModuleNotFile { .. } => "sandbox.module_not_file",
            Self::ModuleTooLarge { .. } => "sandbox.module_too_large",
            Self::ModuleMagic { .. } => "sandbox.module_magic",
            Self::ModuleVersion { .. } => "sandbox.module_version",
            Self::ModuleTruncated { .. } => "sandbox.module_truncated",
            Self::ModuleMalformed { .. } => "sandbox.module_malformed",
            Self::ModuleSectionUnknown { .. } => "sandbox.module_section_unknown",
            Self::ModuleSectionDuplicate { .. } => "sandbox.module_section_duplicate",
            Self::ModuleMemoryCount { .. } => "sandbox.module_memory_count",
            Self::ModuleMemoryLimit { .. } => "sandbox.module_memory_limit",
            Self::ModuleImportForbidden { .. } => "sandbox.module_import_forbidden",
            Self::ExportEmpty => "sandbox.export_empty",
            Self::ExportForbidden { .. } => "sandbox.export_forbidden",
            Self::ExportDuplicate { .. } => "sandbox.export_duplicate",
            Self::ExportMissing { .. } => "sandbox.export_missing",
            Self::MemoryLimit { .. } => "sandbox.memory_limit",
            Self::FuelLimit { .. } => "sandbox.fuel_limit",
            Self::ImportForbidden { .. } => "sandbox.import_forbidden",
        }
    }

    /// Path involved in the error, when one is known.
    #[must_use]
    pub fn path(&self) -> Option<&Path> {
        match self {
            Self::Io { path, .. }
            | Self::ManifestMissing { path }
            | Self::ManifestTooLarge { path, .. }
            | Self::ModuleMissing { path }
            | Self::ModuleNotFile { path } => Some(path),
            _ => None,
        }
    }
}

impl fmt::Display for SandboxError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io { path, source } => {
                write!(formatter, "sandbox I/O at {}: {source}", path.display())
            }
            Self::ManifestMissing { path } => write!(
                formatter,
                "sandbox manifest {} does not exist",
                path.display()
            ),
            Self::ManifestTooLarge { path, bytes, limit } => write!(
                formatter,
                "sandbox manifest {} is {bytes} bytes; the limit is {limit}",
                path.display()
            ),
            Self::ManifestInvalid { reason } => {
                write!(formatter, "invalid sandbox manifest: {reason}")
            }
            Self::FormatVersion { found, expected } => write!(
                formatter,
                "unsupported sandbox format_version {found}; expected {expected}"
            ),
            Self::ModulePath { module, reason } => {
                write!(formatter, "invalid module path {module:?}: {reason}")
            }
            Self::ModuleEscape { module } => {
                write!(
                    formatter,
                    "module path {module:?} leaves the pack directory"
                )
            }
            Self::ModuleMissing { path } => {
                write!(formatter, "module {} does not exist", path.display())
            }
            Self::ModuleNotFile { path } => {
                write!(formatter, "module {} is not a file", path.display())
            }
            Self::ModuleTooLarge { bytes, limit } => {
                write!(formatter, "module is {bytes} bytes; the limit is {limit}")
            }
            Self::ModuleMagic { found } => {
                write!(formatter, "module magic {found:02x?} is not \\0asm")
            }
            Self::ModuleVersion { found } => {
                write!(formatter, "module version {found:02x?} is not 1")
            }
            Self::ModuleTruncated { at } => {
                write!(formatter, "module is truncated at byte {at}")
            }
            Self::ModuleMalformed { reason } => {
                write!(formatter, "malformed module: {reason}")
            }
            Self::ModuleSectionUnknown { id } => {
                write!(formatter, "unknown module section id {id}")
            }
            Self::ModuleSectionDuplicate { id } => {
                write!(formatter, "module section id {id} appears twice")
            }
            Self::ModuleMemoryCount { count } => {
                write!(formatter, "module declares {count} memories; v1 allows one")
            }
            Self::ModuleMemoryLimit { pages, limit } => write!(
                formatter,
                "module requests {pages} memory pages; the manifest cap is {limit}"
            ),
            Self::ModuleImportForbidden { imports } => {
                write!(
                    formatter,
                    "module declares {imports} imports; v1 allows none"
                )
            }
            Self::ExportEmpty => write!(formatter, "manifest declares no exports"),
            Self::ExportForbidden { name } => {
                write!(formatter, "export {name:?} is not an allowed hook")
            }
            Self::ExportDuplicate { name } => {
                write!(formatter, "export {name:?} is declared twice")
            }
            Self::ExportMissing { name } => {
                write!(formatter, "module does not export declared hook {name:?}")
            }
            Self::MemoryLimit { pages, limit } => write!(
                formatter,
                "manifest memory_pages {pages} must be in 1..={limit}"
            ),
            Self::FuelLimit { fuel, limit } => {
                write!(formatter, "manifest fuel {fuel} must be in 1..={limit}")
            }
            Self::ImportForbidden { name } => {
                write!(formatter, "host import {name:?} is not allowed in v1")
            }
        }
    }
}

impl Error for SandboxError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Self::Io { source, .. } => Some(source),
            _ => None,
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawManifest {
    format_version: u32,
    module: String,
    exports: Vec<String>,
    limits: RawLimits,
    #[serde(default)]
    imports: Vec<String>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RawLimits {
    memory_pages: u32,
    fuel: u64,
}

fn validate_module_path(module: &str) -> Result<(), SandboxError> {
    let invalid = |reason: &str| SandboxError::ModulePath {
        module: module.to_owned(),
        reason: reason.to_owned(),
    };
    if module.is_empty() {
        return Err(invalid("module path must not be empty"));
    }
    if module.contains('\0') {
        return Err(invalid("module path must not contain NUL"));
    }
    if module.contains('\\') {
        return Err(SandboxError::ModuleEscape {
            module: module.to_owned(),
        });
    }
    if module.starts_with('/') {
        return Err(SandboxError::ModuleEscape {
            module: module.to_owned(),
        });
    }

    let mut components = 0_usize;
    for component in Path::new(module).components() {
        match component {
            Component::Normal(_) => components += 1,
            Component::CurDir => return Err(invalid("module path must not contain '.'")),
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => {
                return Err(SandboxError::ModuleEscape {
                    module: module.to_owned(),
                });
            }
        }
    }
    if components == 0 {
        return Err(invalid("module path must name a file"));
    }
    if !module.to_ascii_lowercase().ends_with(".wasm") {
        return Err(invalid("module path must end with .wasm"));
    }
    Ok(())
}

/// Bounds-checked cursor over a byte slice.
struct Reader<'a> {
    bytes: &'a [u8],
    position: usize,
}

impl<'a> Reader<'a> {
    const fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, position: 0 }
    }

    fn remaining(&self) -> usize {
        self.bytes.len().saturating_sub(self.position)
    }

    fn u8(&mut self) -> Result<u8, SandboxError> {
        let byte = *self
            .bytes
            .get(self.position)
            .ok_or(SandboxError::ModuleTruncated { at: self.position })?;
        self.position += 1;
        Ok(byte)
    }

    fn take(&mut self, length: u64) -> Result<&'a [u8], SandboxError> {
        let length = usize::try_from(length)
            .map_err(|_| SandboxError::ModuleTruncated { at: self.position })?;
        let end = self
            .position
            .checked_add(length)
            .ok_or(SandboxError::ModuleTruncated { at: self.position })?;
        let slice = self
            .bytes
            .get(self.position..end)
            .ok_or(SandboxError::ModuleTruncated { at: self.position })?;
        self.position = end;
        Ok(slice)
    }

    fn uleb(&mut self) -> Result<u64, SandboxError> {
        let mut result = 0_u64;
        let mut shift = 0_u32;
        loop {
            let byte = self.u8()?;
            let low = u64::from(byte & 0x7f);
            if shift >= 64 || (low != 0 && low > (u64::MAX >> shift)) {
                return Err(SandboxError::ModuleMalformed {
                    reason: "LEB128 integer overflows u64".to_owned(),
                });
            }
            result |= low << shift;
            if byte & 0x80 == 0 {
                return Ok(result);
            }
            shift += 7;
        }
    }

    fn name(&mut self) -> Result<&'a str, SandboxError> {
        let length = self.uleb()?;
        let raw = self.take(length)?;
        std::str::from_utf8(raw).map_err(|_| SandboxError::ModuleMalformed {
            reason: "name is not UTF-8".to_owned(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    struct TempPack {
        path: PathBuf,
    }

    impl TempPack {
        fn new(label: &str) -> Self {
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let unique = NEXT.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-mod-sandbox-{}-{unique}-{label}",
                std::process::id()
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("temp pack directory");
            Self { path }
        }

        fn path(&self) -> &Path {
            &self.path
        }

        fn write(&self, relative: &str, bytes: &[u8]) {
            let path = self.path.join(relative);
            if let Some(parent) = path.parent() {
                fs::create_dir_all(parent).expect("create parent directory");
            }
            fs::write(path, bytes).expect("write test file");
        }
    }

    impl Drop for TempPack {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.path);
        }
    }

    const MANIFEST: &str = r#"{
        "format_version": 1,
        "module": "scripts/main.wasm",
        "exports": ["on_tick", "on_day_start"],
        "limits": { "memory_pages": 16, "fuel": 1000000 }
    }"#;

    fn manifest_json(module: &str, exports: &str, memory: u32, fuel: u64, imports: &str) -> String {
        format!(
            r#"{{"format_version":1,"module":{module:?},"exports":{exports},
                "limits":{{"memory_pages":{memory},"fuel":{fuel}}},"imports":{imports}}}"#
        )
    }

    fn uleb(mut value: u64, out: &mut Vec<u8>) {
        loop {
            let mut byte = u8::try_from(value & 0x7f).expect("seven bits fit");
            value >>= 7;
            if value != 0 {
                byte |= 0x80;
            }
            out.push(byte);
            if value == 0 {
                return;
            }
        }
    }

    fn section(id: u8, payload: &[u8], out: &mut Vec<u8>) {
        out.push(id);
        uleb(u64::try_from(payload.len()).expect("size fits"), out);
        out.extend_from_slice(payload);
    }

    fn export_section(names: &[&str]) -> Vec<u8> {
        let mut payload = Vec::new();
        uleb(
            u64::try_from(names.len()).expect("count fits"),
            &mut payload,
        );
        for name in names {
            uleb(
                u64::try_from(name.len()).expect("length fits"),
                &mut payload,
            );
            payload.extend_from_slice(name.as_bytes());
            payload.push(0);
            uleb(0, &mut payload);
        }
        payload
    }

    /// Minimal v1 module: header, an export section, and optionally more.
    fn wasm(extra: &[(u8, Vec<u8>)]) -> Vec<u8> {
        let mut bytes = vec![0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00];
        section(7, &export_section(&["on_tick", "on_day_start"]), &mut bytes);
        for (id, payload) in extra {
            section(*id, payload, &mut bytes);
        }
        bytes
    }

    fn memory_section(count: u64, minimum: u64) -> Vec<u8> {
        let mut payload = Vec::new();
        uleb(count, &mut payload);
        if count >= 1 {
            uleb(0, &mut payload);
            uleb(minimum, &mut payload);
        }
        payload
    }

    fn import_section(count: u64) -> Vec<u8> {
        let mut payload = Vec::new();
        uleb(count, &mut payload);
        payload
    }

    #[test]
    fn accepts_valid_manifest_and_module() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");
        assert_eq!(manifest.module, "scripts/main.wasm");
        assert_eq!(manifest.module_path(), Path::new("scripts/main.wasm"));
        assert_eq!(manifest.exports, ["on_tick", "on_day_start"]);
        assert_eq!(manifest.memory_pages, 16);
        assert_eq!(manifest.fuel, 1_000_000);
        assert!(manifest.imports.is_empty());

        let header =
            validate_module(&wasm(&[(5, memory_section(1, 16))]), &manifest).expect("valid module");
        assert_eq!(header.imports, 0);
        assert_eq!(header.memory_pages, Some(16));
        assert_eq!(header.sections, [7, 5]);
        assert_eq!(header.exports, ["on_tick", "on_day_start"]);
        assert_eq!(header.bytes, 8 + 2 + 26 + 2 + 3);
    }

    #[test]
    fn accepts_custom_section_anywhere_and_repeat() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");
        let module = wasm(&[(0, vec![1, b'h']), (0, vec![1, b'w'])]);
        let header = validate_module(&module, &manifest).expect("custom sections are fine");
        assert_eq!(header.sections, [7, 0, 0]);
    }

    #[test]
    fn validate_pack_accepts_a_complete_pack() {
        let pack = TempPack::new("valid");
        pack.write(SANDBOX_MANIFEST_FILE, MANIFEST.as_bytes());
        pack.write("scripts/main.wasm", &wasm(&[]));

        let report = validate_pack(pack.path()).expect("pack validates");
        assert_eq!(report.manifest.module, "scripts/main.wasm");
        assert_eq!(report.imports(), 0);
        assert_eq!(report.header.exports, ["on_tick", "on_day_start"]);
    }

    #[test]
    fn rejects_path_escape() {
        for module in ["../evil.wasm", "scripts/../../evil.wasm", "/etc/evil.wasm"] {
            let json = manifest_json(module, r#"["on_tick"]"#, 16, 1000, "[]");
            let error = SandboxManifest::parse(&json).expect_err("escape is rejected");
            assert_eq!(error.code(), "sandbox.module_escape", "{module}");
        }

        let backslash = manifest_json(r"scripts\main.wasm", r#"["on_tick"]"#, 16, 1000, "[]");
        let error = SandboxManifest::parse(&backslash).expect_err("backslash is rejected");
        assert_eq!(error.code(), "sandbox.module_escape");

        let dotted = manifest_json("./main.wasm", r#"["on_tick"]"#, 16, 1000, "[]");
        let error = SandboxManifest::parse(&dotted).expect_err("dot component is rejected");
        assert_eq!(error.code(), "sandbox.module_path");
    }

    #[test]
    fn rejects_symlink_escape_out_of_the_pack() {
        let outside = TempPack::new("outside");
        outside.write("evil.wasm", &wasm(&[]));
        let pack = TempPack::new("symlink");
        pack.write(SANDBOX_MANIFEST_FILE, MANIFEST.as_bytes());
        fs::create_dir_all(pack.path().join("scripts")).expect("scripts directory");
        #[cfg(unix)]
        std::os::unix::fs::symlink(
            outside.path().join("evil.wasm"),
            pack.path().join("scripts/main.wasm"),
        )
        .expect("create symlink");
        #[cfg(unix)]
        {
            let error = validate_pack(pack.path()).expect_err("symlink escape is rejected");
            assert_eq!(error.code(), "sandbox.module_escape");
        }
    }

    #[test]
    fn rejects_missing_module() {
        let pack = TempPack::new("missing-module");
        pack.write(SANDBOX_MANIFEST_FILE, MANIFEST.as_bytes());

        let error = validate_pack(pack.path()).expect_err("module is missing");
        assert_eq!(error.code(), "sandbox.module_missing");
        assert!(error.path().is_some());
    }

    #[test]
    fn rejects_missing_manifest() {
        let pack = TempPack::new("missing-manifest");
        let error = validate_pack(pack.path()).expect_err("manifest is missing");
        assert_eq!(error.code(), "sandbox.manifest_missing");
    }

    #[test]
    fn rejects_bad_magic() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");
        let mut module = wasm(&[]);
        module[0] = 0x01;
        let error = validate_module(&module, &manifest).expect_err("bad magic");
        assert_eq!(error.code(), "sandbox.module_magic");

        let error = validate_module(b"\0as", &manifest).expect_err("header is truncated");
        assert_eq!(error.code(), "sandbox.module_truncated");
    }

    #[test]
    fn rejects_bad_version() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");
        let mut module = wasm(&[]);
        module[4] = 0x02;
        let error = validate_module(&module, &manifest).expect_err("bad version");
        assert_eq!(error.code(), "sandbox.module_version");
    }

    #[test]
    fn rejects_oversized_memory_and_fuel() {
        let memory = manifest_json(
            "main.wasm",
            r#"["on_tick"]"#,
            MAX_MEMORY_PAGES + 1,
            1000,
            "[]",
        );
        let error = SandboxManifest::parse(&memory).expect_err("memory cap exceeded");
        assert_eq!(error.code(), "sandbox.memory_limit");

        let zero_memory = manifest_json("main.wasm", r#"["on_tick"]"#, 0, 1000, "[]");
        let error = SandboxManifest::parse(&zero_memory).expect_err("zero memory");
        assert_eq!(error.code(), "sandbox.memory_limit");

        let fuel = manifest_json("main.wasm", r#"["on_tick"]"#, 16, MAX_FUEL + 1, "[]");
        let error = SandboxManifest::parse(&fuel).expect_err("fuel cap exceeded");
        assert_eq!(error.code(), "sandbox.fuel_limit");

        let zero_fuel = manifest_json("main.wasm", r#"["on_tick"]"#, 16, 0, "[]");
        let error = SandboxManifest::parse(&zero_fuel).expect_err("zero fuel");
        assert_eq!(error.code(), "sandbox.fuel_limit");
    }

    #[test]
    fn rejects_forbidden_import() {
        let json = manifest_json(
            "main.wasm",
            r#"["on_tick"]"#,
            16,
            1000,
            r#"["env.read_file"]"#,
        );
        let error = SandboxManifest::parse(&json).expect_err("host import is forbidden");
        assert_eq!(error.code(), "sandbox.import_forbidden");

        let duplicate = manifest_json(
            "main.wasm",
            r#"["on_tick"]"#,
            16,
            1000,
            r#"["env.x","env.x"]"#,
        );
        assert_eq!(
            SandboxManifest::parse(&duplicate)
                .expect_err("duplicate import")
                .code(),
            "sandbox.import_forbidden"
        );
    }

    #[test]
    fn rejects_duplicate_and_forbidden_exports() {
        let duplicate = manifest_json("main.wasm", r#"["on_tick","on_tick"]"#, 16, 1000, "[]");
        let error = SandboxManifest::parse(&duplicate).expect_err("duplicate export");
        assert_eq!(error.code(), "sandbox.export_duplicate");

        let forbidden = manifest_json("main.wasm", r#"["os_exec"]"#, 16, 1000, "[]");
        let error = SandboxManifest::parse(&forbidden).expect_err("forbidden export");
        assert_eq!(error.code(), "sandbox.export_forbidden");

        let empty = manifest_json("main.wasm", "[]", 16, 1000, "[]");
        let error = SandboxManifest::parse(&empty).expect_err("no exports");
        assert_eq!(error.code(), "sandbox.export_empty");
    }

    #[test]
    fn rejects_module_imports_and_memory_above_cap() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");

        let error = validate_module(&wasm(&[(2, import_section(1))]), &manifest)
            .expect_err("module import");
        assert_eq!(error.code(), "sandbox.module_import_forbidden");

        let error = validate_module(&wasm(&[(5, memory_section(1, 17))]), &manifest)
            .expect_err("memory above manifest cap");
        assert_eq!(error.code(), "sandbox.module_memory_limit");

        let error = validate_module(&wasm(&[(5, memory_section(2, 1))]), &manifest)
            .expect_err("two memories");
        assert_eq!(error.code(), "sandbox.module_memory_count");
    }

    #[test]
    fn rejects_export_missing_from_module() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");
        let mut bytes = vec![0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00];
        section(7, &export_section(&["on_tick"]), &mut bytes);
        let error = validate_module(&bytes, &manifest).expect_err("on_day_start is missing");
        assert_eq!(error.code(), "sandbox.export_missing");
    }

    #[test]
    fn rejects_unknown_and_duplicate_sections() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");

        let mut unknown = wasm(&[]);
        section(13, &[], &mut unknown);
        assert_eq!(
            validate_module(&unknown, &manifest)
                .expect_err("unknown section")
                .code(),
            "sandbox.module_section_unknown"
        );

        let mut duplicate = wasm(&[]);
        section(
            7,
            &export_section(&["on_tick", "on_day_start"]),
            &mut duplicate,
        );
        assert_eq!(
            validate_module(&duplicate, &manifest)
                .expect_err("duplicate export section")
                .code(),
            "sandbox.module_section_duplicate"
        );
    }

    #[test]
    fn rejects_truncated_module() {
        let manifest = SandboxManifest::parse(MANIFEST).expect("valid manifest");
        let mut module = wasm(&[]);
        module.truncate(module.len() - 1);
        let error = validate_module(&module, &manifest).expect_err("truncated section");
        assert_eq!(error.code(), "sandbox.module_truncated");
        assert!(matches!(error, SandboxError::ModuleTruncated { .. }));
    }

    #[test]
    fn rejects_unknown_fields_and_wrong_format_version() {
        let unknown = r#"{"format_version":1,"module":"main.wasm",
            "exports":["on_tick"],"limits":{"memory_pages":16,"fuel":1000},
            "permissions":["net"]}"#;
        assert_eq!(
            SandboxManifest::parse(unknown)
                .expect_err("unknown field")
                .code(),
            "sandbox.invalid_manifest"
        );

        let version = r#"{"format_version":2,"module":"main.wasm",
            "exports":["on_tick"],"limits":{"memory_pages":16,"fuel":1000}}"#;
        assert_eq!(
            SandboxManifest::parse(version)
                .expect_err("unsupported version")
                .code(),
            "sandbox.format_version"
        );
    }

    #[test]
    fn rejects_non_wasm_module_path() {
        let json = manifest_json("scripts/main.lua", r#"["on_tick"]"#, 16, 1000, "[]");
        let error = SandboxManifest::parse(&json).expect_err("not wasm");
        assert_eq!(error.code(), "sandbox.module_path");
        assert!(error.to_string().contains("end with .wasm"));
    }

    #[test]
    fn error_codes_are_stable_and_unique() {
        let errors = vec![
            SandboxError::Io {
                path: PathBuf::from("x"),
                source: io::Error::other("boom"),
            },
            SandboxError::ManifestMissing {
                path: PathBuf::from("x"),
            },
            SandboxError::ManifestTooLarge {
                path: PathBuf::from("x"),
                bytes: 1,
                limit: 0,
            },
            SandboxError::ManifestInvalid {
                reason: "x".to_owned(),
            },
            SandboxError::FormatVersion {
                found: 2,
                expected: 1,
            },
            SandboxError::ModulePath {
                module: "x".to_owned(),
                reason: "x".to_owned(),
            },
            SandboxError::ModuleEscape {
                module: "x".to_owned(),
            },
            SandboxError::ModuleMissing {
                path: PathBuf::from("x"),
            },
            SandboxError::ModuleNotFile {
                path: PathBuf::from("x"),
            },
            SandboxError::ModuleTooLarge { bytes: 1, limit: 0 },
            SandboxError::ModuleMagic { found: [0; 4] },
            SandboxError::ModuleVersion { found: [0; 4] },
            SandboxError::ModuleTruncated { at: 0 },
            SandboxError::ModuleMalformed {
                reason: "x".to_owned(),
            },
            SandboxError::ModuleSectionUnknown { id: 13 },
            SandboxError::ModuleSectionDuplicate { id: 2 },
            SandboxError::ModuleMemoryCount { count: 2 },
            SandboxError::ModuleMemoryLimit { pages: 2, limit: 1 },
            SandboxError::ModuleImportForbidden { imports: 1 },
            SandboxError::ExportEmpty,
            SandboxError::ExportForbidden {
                name: "x".to_owned(),
            },
            SandboxError::ExportDuplicate {
                name: "x".to_owned(),
            },
            SandboxError::ExportMissing {
                name: "x".to_owned(),
            },
            SandboxError::MemoryLimit { pages: 0, limit: 1 },
            SandboxError::FuelLimit { fuel: 0, limit: 1 },
            SandboxError::ImportForbidden {
                name: "x".to_owned(),
            },
        ];

        let mut seen = BTreeSet::new();
        for error in &errors {
            let code = error.code();
            assert!(code.starts_with("sandbox."), "{code}");
            assert!(seen.insert(code), "duplicate code {code}");
            assert!(!error.to_string().is_empty());
        }
        assert_eq!(seen.len(), ERROR_CODES.len());
        for code in ERROR_CODES {
            assert!(seen.contains(code), "{code} is not produced by any variant");
        }
    }
}
