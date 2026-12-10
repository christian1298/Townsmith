//! Proposed host ABI v0 for sandboxed content scripts (D-046).
//!
//! This module is a **specification and validator**, not a runtime. It names the
//! host calls a future sandbox may expose, their shapes, and their replay
//! properties, and it can validate a declared import list against that table.
//! Nothing here executes a module, allocates a store, or touches a file or
//! socket.
//!
//! The sandbox validator ([`crate::mod_sandbox`]) keeps
//! [`crate::mod_sandbox::ALLOWED_HOST_IMPORTS`] empty, so a pack still cannot
//! declare any import. Adopting this ABI means moving these names into that
//! list in the same change that lands the runtime, behind an explicit opt-in,
//! with the fuel/memory limits already documented for scripts.
//!
//! # Shapes
//!
//! Parameters and results use WASM32 value types only: `i32`/`i64` are numbers
//! or `(ptr, len)` pairs into the module's own linear memory, never host
//! pointers. A call that copies bytes takes an explicit capacity and returns
//! the written length or a negative error code, so the host never overruns the
//! module's memory.
//!
//! # Determinism
//!
//! Every call is either deterministic for a given script instance and tick, or
//! explicitly marked non-deterministic. `rng_next` is deterministic because the
//! host seeds one stream per script instance from the world seed, which keeps
//! headless replay and cohort validation byte-identical. No call may read wall
//! clock time, filesystem state, or network state.

/// Host ABI version understood by this specification.
pub const ABI_VERSION: u16 = 0;

/// Maximum host imports one module may declare.
pub const MAX_HOST_IMPORTS: usize = 8;

/// Maximum bytes one structured host call may copy in each direction.
pub const MAX_CALL_BYTES: u32 = 4096;

/// One host call in the proposed ABI.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HostCallSpec {
    /// Fully qualified import name (`env.<name>`).
    pub name: &'static str,
    /// Parameter list in WASM32 order, as `(name, type)` pairs.
    pub params: &'static [(&'static str, &'static str)],
    /// Result type list (usually one `i32` status).
    pub returns: &'static [&'static str],
    /// Whether the result is reproducible for a given instance and tick.
    pub deterministic: bool,
    /// Per-call byte budget for copied payloads.
    pub max_bytes: u32,
}

/// The proposed v0 host calls, in stable declaration order.
pub const HOST_CALLS: [HostCallSpec; 5] = [
    HostCallSpec {
        name: "env.log",
        params: &[("level", "i32"), ("ptr", "i32"), ("len", "i32")],
        returns: &[],
        deterministic: true,
        max_bytes: 1024,
    },
    HostCallSpec {
        name: "env.get_tick",
        params: &[],
        returns: &["i64"],
        deterministic: true,
        max_bytes: 0,
    },
    HostCallSpec {
        name: "env.read_definition",
        params: &[
            ("kind_ptr", "i32"),
            ("kind_len", "i32"),
            ("id_ptr", "i32"),
            ("id_len", "i32"),
            ("out_ptr", "i32"),
            ("out_cap", "i32"),
        ],
        returns: &["i32"],
        deterministic: true,
        max_bytes: MAX_CALL_BYTES,
    },
    HostCallSpec {
        name: "env.emit_event",
        params: &[
            ("topic_ptr", "i32"),
            ("topic_len", "i32"),
            ("payload_ptr", "i32"),
            ("payload_len", "i32"),
        ],
        returns: &["i32"],
        deterministic: true,
        max_bytes: MAX_CALL_BYTES,
    },
    HostCallSpec {
        name: "env.rng_next",
        params: &[],
        returns: &["i64"],
        deterministic: true,
        max_bytes: 0,
    },
];

/// A rejected host import.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AbiError {
    /// The import name is not in [`HOST_CALLS`].
    Unknown {
        /// Rejected name.
        name: String,
    },
    /// More imports were declared than [`MAX_HOST_IMPORTS`].
    TooMany {
        /// Declared count.
        count: usize,
    },
    /// The same import was declared twice.
    Duplicate {
        /// Repeated name.
        name: String,
    },
}

impl AbiError {
    /// Stable diagnostic code.
    #[must_use]
    pub fn code(&self) -> &'static str {
        match self {
            Self::Unknown { .. } => "abi.unknown_import",
            Self::TooMany { .. } => "abi.too_many_imports",
            Self::Duplicate { .. } => "abi.duplicate_import",
        }
    }
}

/// Look up one host call by its fully qualified import name.
#[must_use]
pub fn host_call(name: &str) -> Option<&'static HostCallSpec> {
    HOST_CALLS.iter().find(|call| call.name == name)
}

/// Every fully qualified import name, in declaration order.
#[must_use]
pub fn host_call_names() -> Vec<&'static str> {
    HOST_CALLS.iter().map(|call| call.name).collect()
}

/// Validate a module's declared import list against the proposed ABI.
///
/// The check is order-preserving and rejects unknown names, duplicates, and an
/// oversized list. It says nothing about the module body; the sandbox validator
/// still owns every other rule.
///
/// # Errors
///
/// Returns the first structural problem in declaration order.
pub fn validate_imports(names: &[&str]) -> Result<&'static [HostCallSpec], AbiError> {
    if names.len() > MAX_HOST_IMPORTS {
        return Err(AbiError::TooMany { count: names.len() });
    }
    for (index, name) in names.iter().enumerate() {
        if host_call(name).is_none() {
            return Err(AbiError::Unknown {
                name: (*name).to_string(),
            });
        }
        if names[..index].contains(name) {
            return Err(AbiError::Duplicate {
                name: (*name).to_string(),
            });
        }
    }
    Ok(&HOST_CALLS)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_and_limits_are_pinned() {
        assert_eq!(ABI_VERSION, 0);
        assert_eq!(MAX_HOST_IMPORTS, 8);
        assert_eq!(MAX_CALL_BYTES, 4096);
    }

    #[test]
    fn every_name_is_unique_and_resolvable() {
        let names = host_call_names();
        assert_eq!(names.len(), HOST_CALLS.len());
        for (index, name) in names.iter().enumerate() {
            assert!(!names[..index].contains(name), "duplicate host call {name}");
            let spec = host_call(name).expect("declared call resolves");
            assert_eq!(spec.name, *name);
            assert!(
                spec.name.starts_with("env."),
                "host calls are namespaced under env."
            );
        }
    }

    #[test]
    fn every_call_declares_shapes_and_a_byte_budget() {
        for spec in &HOST_CALLS {
            assert!(
                !spec.params.is_empty()
                    || spec.name == "env.get_tick"
                    || spec.name == "env.rng_next",
                "{} must declare parameters unless it is a nullary getter",
                spec.name
            );
            assert!(
                !spec.returns.is_empty() || spec.name == "env.log",
                "{} needs a result unless it is a fire-and-forget log",
                spec.name
            );
            assert!(
                spec.max_bytes <= MAX_CALL_BYTES,
                "{} exceeds the call budget",
                spec.name
            );
            for (param, ty) in spec.params {
                assert!(!param.is_empty());
                assert!(
                    matches!(*ty, "i32" | "i64"),
                    "{} uses a host type",
                    spec.name
                );
            }
            for ty in spec.returns {
                assert!(matches!(*ty, "i32" | "i64"));
            }
        }
    }

    #[test]
    fn rng_is_seeded_and_no_call_is_wall_clock_dependent() {
        let rng = host_call("env.rng_next").expect("rng");
        assert!(
            rng.deterministic,
            "rng_next is seeded per instance, so replay stays reproducible"
        );
        for spec in &HOST_CALLS {
            assert!(
                spec.deterministic,
                "{} must not read wall clock, files, or network state",
                spec.name
            );
        }
    }

    #[test]
    fn validate_accepts_a_known_list_and_rejects_bad_ones() {
        assert!(validate_imports(&["env.log", "env.get_tick"]).is_ok());
        assert_eq!(
            validate_imports(&["env.log", "env.log"]),
            Err(AbiError::Duplicate {
                name: "env.log".to_string()
            })
        );
        assert_eq!(
            validate_imports(&["env.network"]),
            Err(AbiError::Unknown {
                name: "env.network".to_string()
            })
        );
        let too_many: Vec<&str> = std::iter::repeat_n("env.log", MAX_HOST_IMPORTS + 1).collect();
        assert_eq!(
            validate_imports(&too_many),
            Err(AbiError::TooMany {
                count: MAX_HOST_IMPORTS + 1
            })
        );
    }

    #[test]
    fn stable_codes_are_distinct() {
        let codes = [
            AbiError::Unknown {
                name: "x".to_string(),
            }
            .code(),
            AbiError::TooMany { count: 9 }.code(),
            AbiError::Duplicate {
                name: "x".to_string(),
            }
            .code(),
        ];
        assert_eq!(codes.len(), 3);
        assert!(codes.iter().all(|code| code.starts_with("abi.")));
        assert_ne!(codes[0], codes[1]);
        assert_ne!(codes[1], codes[2]);
        assert_ne!(codes[0], codes[2]);
    }
}
