//! Build-time validation for resource-pack `ui/theme` documents (docs/06 §6.5).
//!
//! This is the Rust mirror of [`godot/pack_theme.gd`](../../../godot/pack_theme.gd)
//! `load_document` / `parse_color`. It keeps the runtime contract exactly:
//!
//! - the document is a JSON object of at most 16 KiB with only
//!   `format_version` and `colors`;
//! - `format_version` is the integer `1`;
//! - `colors` is a non-empty object of at most six entries over the
//!   [`ALLOWED_COLORS`] design-token allowlist;
//! - a color is `#RRGGBB` hex or a 3/4-element array of finite numbers in
//!   `0..=1`;
//! - a failure is one stable `pack_theme.*` code with a one-line diagnostic
//!   bounded to 200 characters, and contributes no colors (all-or-nothing).
//!
//! ```json
//! {
//!   "format_version": 1,
//!   "colors": {
//!     "accent": "#d0662b",
//!     "surface": [0.10, 0.13, 0.17]
//!   }
//! }
//! ```
//!
//! The runtime still owns applying and merging the layer; this module only
//! answers whether a document a pack ships is valid. It is data only: no Godot,
//! no scene tree, no world or save state.

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt;
use std::fs::File;
use std::io::Read;
use std::path::Path;

/// Runtime document format version (`pack_theme.gd::FORMAT_VERSION`).
pub const FORMAT_VERSION: u64 = 1;

/// Maximum accepted document size in bytes (`pack_theme.gd::MAX_BYTES`).
pub const MAX_BYTES: u64 = 16_384;

/// Maximum diagnostic length in characters (`pack_theme.gd::MAX_ERROR`).
pub const MAX_ERROR: usize = 200;

/// Logical presentation key that names a theme document.
pub const THEME_KEY: &str = "ui/theme";

/// Allowlisted top-level fields (`pack_theme.gd::ALLOWED_FIELDS`).
pub const ALLOWED_FIELDS: [&str; 2] = ["format_version", "colors"];

/// Allowlisted design tokens (`pack_theme.gd::ALLOWED_COLORS`), sorted.
///
/// Keep this list in sync with `ALLOWED_COLORS` in `godot/pack_theme.gd` and the
/// token names `UiTheme.palette_for()` exposes. The repository has no shared
/// schema file for this document, so the GDScript and Rust lists are the two
/// copies and both must change together.
pub const ALLOWED_COLORS: [&str; 6] = [
    "accent",
    "accent_hover",
    "accent_pressed",
    "border",
    "on_accent",
    "surface",
];

/// Stable code for a document that cannot be read (`pack_theme.io`).
pub const IO: &str = "pack_theme.io";

/// Stable code for a document over [`MAX_BYTES`] (`pack_theme.too_large`).
pub const TOO_LARGE: &str = "pack_theme.too_large";

/// Stable code for a malformed or out-of-contract document
/// (`pack_theme.invalid`).
pub const INVALID: &str = "pack_theme.invalid";

/// One RGBA color parsed from a theme document, channels in `0..=1`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ThemeColor {
    /// Red channel.
    pub r: f32,
    /// Green channel.
    pub g: f32,
    /// Blue channel.
    pub b: f32,
    /// Alpha channel (`1.0` for hex and 3-element arrays).
    pub a: f32,
}

/// One validated theme document: allowlisted token to parsed color.
#[derive(Debug, Clone, PartialEq)]
pub struct ThemeDocument {
    /// Parsed colors keyed by design token, sorted.
    pub colors: BTreeMap<String, ThemeColor>,
}

impl ThemeDocument {
    /// Sorted token names in the document.
    #[must_use]
    pub fn token_names(&self) -> Vec<&str> {
        self.colors.keys().map(String::as_str).collect()
    }
}

/// A rejected document with its stable runtime code and bounded message.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThemeError {
    code: &'static str,
    message: String,
}

impl ThemeError {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: bounded(&message.into()),
        }
    }

    /// Stable `pack_theme.*` code.
    #[must_use]
    pub fn code(&self) -> &'static str {
        self.code
    }

    /// One-line diagnostic, at most [`MAX_ERROR`] characters.
    #[must_use]
    pub fn message(&self) -> &str {
        &self.message
    }
}

impl fmt::Display for ThemeError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "{}: {}", self.code, self.message)
    }
}

impl Error for ThemeError {}

/// Read and validate one theme document from disk.
///
/// Sizes are checked through a capped read, so an oversized file never occupies
/// more than [`MAX_BYTES`] + 1 bytes in memory.
///
/// # Errors
///
/// Returns [`ThemeError`] with [`IO`] when the file cannot be opened or read,
/// [`TOO_LARGE`] when it exceeds [`MAX_BYTES`], and [`INVALID`] for malformed
/// JSON or a document that breaks the runtime contract.
pub fn load_document(path: &Path) -> Result<ThemeDocument, ThemeError> {
    let file = File::open(path).map_err(|_| {
        ThemeError::new(
            IO,
            format!("cannot read {}", bounded(&path.display().to_string())),
        )
    })?;
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| {
            ThemeError::new(
                IO,
                format!("cannot read {}", bounded(&path.display().to_string())),
            )
        })?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(ThemeError::new(
            TOO_LARGE,
            format!(
                "document is {} bytes; the limit is {MAX_BYTES}",
                bytes.len()
            ),
        ));
    }
    let text =
        String::from_utf8(bytes).map_err(|_| invalid("malformed JSON: document is not UTF-8"))?;
    validate_document_str(&text)
}

/// Validate one theme document already in memory.
///
/// # Errors
///
/// Returns [`ThemeError`] with [`INVALID`] for malformed JSON or any rule the
/// runtime validation in `pack_theme.gd` enforces.
pub fn validate_document_str(text: &str) -> Result<ThemeDocument, ThemeError> {
    let value: serde_json::Value =
        serde_json::from_str(text).map_err(|error| invalid(format!("malformed JSON: {error}")))?;
    validate_document(&value)
}

fn validate_document(value: &serde_json::Value) -> Result<ThemeDocument, ThemeError> {
    let serde_json::Value::Object(data) = value else {
        return Err(invalid("document root must be a JSON object"));
    };

    let mut fields: Vec<&String> = data.keys().collect();
    fields.sort();
    for field in fields {
        if !ALLOWED_FIELDS.contains(&field.as_str()) {
            return Err(invalid(format!("unknown field {}", bounded(field))));
        }
    }
    for required in ["format_version", "colors"] {
        if !data.contains_key(required) {
            return Err(invalid(format!("missing field {required}")));
        }
    }

    match &data["format_version"] {
        serde_json::Value::Number(number) => {
            if number.as_f64() != Some(FORMAT_VERSION as f64) {
                return Err(invalid(format!(
                    "unsupported format_version {number}; expected {FORMAT_VERSION}"
                )));
            }
        }
        _ => return Err(invalid("format_version must be an integer")),
    }

    let Some(serde_json::Value::Object(raw_colors)) = data.get("colors") else {
        return Err(invalid("colors must be an object"));
    };
    if raw_colors.is_empty() {
        return Err(invalid("colors must not be empty"));
    }
    if raw_colors.len() > ALLOWED_COLORS.len() {
        return Err(invalid(format!(
            "colors has {} entries; the limit is {}",
            raw_colors.len(),
            ALLOWED_COLORS.len()
        )));
    }

    let mut tokens: Vec<&String> = raw_colors.keys().collect();
    tokens.sort();
    let mut colors = BTreeMap::new();
    for token in tokens {
        if !ALLOWED_COLORS.contains(&token.as_str()) {
            return Err(invalid(format!("unknown token {}", bounded(token))));
        }
        let color = parse_color(&raw_colors[token])
            .map_err(|reason| invalid(format!("{token} {reason}")))?;
        colors.insert(token.clone(), color);
    }
    Ok(ThemeDocument { colors })
}

/// Validate one color value, matching `pack_theme.gd::parse_color`.
fn parse_color(value: &serde_json::Value) -> Result<ThemeColor, String> {
    match value {
        serde_json::Value::String(text) => {
            parse_hex(text).ok_or_else(|| "must be a #RRGGBB hex color".to_string())
        }
        serde_json::Value::Array(parts) => {
            if parts.len() != 3 && parts.len() != 4 {
                return Err("color arrays need 3 or 4 components".to_string());
            }
            let mut channels = [0.0_f32; 4];
            channels[3] = 1.0;
            for (index, part) in parts.iter().enumerate() {
                let Some(number) = part.as_f64() else {
                    return Err("color components must be numbers".to_string());
                };
                if !number.is_finite() || !(0.0..=1.0).contains(&number) {
                    return Err("color components must be within 0..1".to_string());
                }
                channels[index] = number as f32;
            }
            Ok(ThemeColor {
                r: channels[0],
                g: channels[1],
                b: channels[2],
                a: channels[3],
            })
        }
        _ => Err("must be a hex string or an array of numbers".to_string()),
    }
}

/// Parse exactly `#RRGGBB`; returns `None` for any other shape.
fn parse_hex(text: &str) -> Option<ThemeColor> {
    let bytes = text.as_bytes();
    if bytes.len() != 7 || bytes[0] != b'#' {
        return None;
    }
    let mut channels = [0.0_f32; 4];
    channels[3] = 1.0;
    for (index, pair) in bytes[1..].chunks(2).enumerate() {
        let high = (pair[0] as char).to_digit(16)?;
        let low = (pair[1] as char).to_digit(16)?;
        channels[index] = ((high << 4) | low) as f32 / 255.0;
    }
    Some(ThemeColor {
        r: channels[0],
        g: channels[1],
        b: channels[2],
        a: channels[3],
    })
}

fn invalid(message: impl Into<String>) -> ThemeError {
    ThemeError::new(INVALID, message)
}

/// Keep a diagnostic short and on one line (`pack_theme.gd::_bounded`).
pub(crate) fn bounded(text: &str) -> String {
    let trimmed = text.trim();
    let one_line = trimmed.replace(['\n', '\r'], " ");
    if one_line.chars().count() <= MAX_ERROR {
        return one_line;
    }
    let mut cut: String = one_line.chars().take(MAX_ERROR - 3).collect();
    cut.push_str("...");
    cut
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    use super::*;

    static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

    struct TestDir {
        path: PathBuf,
    }

    impl TestDir {
        fn new(label: &str) -> Self {
            let unique = NEXT_DIR.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-content-theme-{}-{unique}-{label}",
                std::process::id()
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("test directory");
            Self { path }
        }

        fn write(&self, name: &str, contents: &[u8]) -> PathBuf {
            let path = self.path.join(name);
            fs::write(&path, contents).expect("fixture write");
            path
        }
    }

    impl Drop for TestDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.path);
        }
    }

    fn valid(json: &str) -> ThemeDocument {
        validate_document_str(json).expect("valid theme document")
    }

    fn error(json: &str) -> ThemeError {
        validate_document_str(json).expect_err("invalid theme document")
    }

    #[test]
    fn allowlist_matches_the_runtime_token_set() {
        let mut expected = ALLOWED_COLORS.to_vec();
        expected.sort_unstable();
        assert_eq!(
            expected,
            [
                "accent",
                "accent_hover",
                "accent_pressed",
                "border",
                "on_accent",
                "surface"
            ]
        );
        assert_eq!(ALLOWED_FIELDS, ["format_version", "colors"]);
        assert_eq!(THEME_KEY, "ui/theme");
    }

    #[test]
    fn accepts_hex_and_three_or_four_component_arrays() {
        let document = valid(
            r##"{
                "format_version": 1,
                "colors": {
                    "accent": "#d0662b",
                    "surface": [0.10, 0.13, 0.17],
                    "border": [0, 1, 0.5, 0.25]
                }
            }"##,
        );
        assert_eq!(document.token_names(), ["accent", "border", "surface"]);
        let accent = document.colors["accent"];
        assert!((accent.r - 208.0 / 255.0).abs() < 1e-6);
        assert!((accent.g - 102.0 / 255.0).abs() < 1e-6);
        assert!((accent.b - 43.0 / 255.0).abs() < 1e-6);
        assert_eq!(accent.a, 1.0);
        assert_eq!(document.colors["surface"].a, 1.0);
        assert_eq!(document.colors["border"].a, 0.25);
    }

    #[test]
    fn accepts_uppercase_hex_and_float_format_version() {
        let document = valid(r##"{"format_version":1.0,"colors":{"accent":"#D0662B"}}"##);
        assert_eq!(document.colors.len(), 1);
    }

    #[test]
    fn rejects_unknown_and_missing_fields() {
        let unknown = error(r##"{"format_version":1,"colors":{"accent":"#000000"},"glow":1}"##);
        assert_eq!(unknown.code(), INVALID);
        assert_eq!(unknown.message(), "unknown field glow");

        let missing = error(r##"{"format_version":1}"##);
        assert_eq!(missing.message(), "missing field colors");
        let missing = error(r##"{"colors":{"accent":"#000000"}}"##);
        assert_eq!(missing.message(), "missing field format_version");
    }

    #[test]
    fn rejects_bad_format_versions() {
        assert_eq!(
            error(r##"{"format_version":"1","colors":{"accent":"#000000"}}"##).message(),
            "format_version must be an integer"
        );
        assert_eq!(
            error(r##"{"format_version":true,"colors":{"accent":"#000000"}}"##).message(),
            "format_version must be an integer"
        );
        let unsupported = error(r##"{"format_version":2,"colors":{"accent":"#000000"}}"##);
        assert!(unsupported
            .message()
            .starts_with("unsupported format_version 2"));
        let unsupported = error(r##"{"format_version":1.5,"colors":{"accent":"#000000"}}"##);
        assert!(unsupported.message().contains("expected 1"));
    }

    #[test]
    fn rejects_non_object_roots_and_malformed_json() {
        assert_eq!(error("[]").message(), "document root must be a JSON object");
        assert_eq!(
            error("null").message(),
            "document root must be a JSON object"
        );
        let malformed = error("{ not json");
        assert!(malformed.message().starts_with("malformed JSON:"));
        assert_eq!(malformed.code(), INVALID);
    }

    #[test]
    fn rejects_bad_colors_containers() {
        assert_eq!(
            error(r##"{"format_version":1,"colors":[]}"##).message(),
            "colors must be an object"
        );
        assert_eq!(
            error(r##"{"format_version":1,"colors":{}}"##).message(),
            "colors must not be empty"
        );
        let too_many = error(
            r#"{"format_version":1,"colors":{
                "a":1,"b":1,"c":1,"d":1,"e":1,"f":1,"g":1
            }}"#,
        );
        assert_eq!(too_many.message(), "colors has 7 entries; the limit is 6");
    }

    #[test]
    fn rejects_unknown_tokens() {
        let unknown = error(r##"{"format_version":1,"colors":{"glow":"#ffffff"}}"##);
        assert_eq!(unknown.code(), INVALID);
        assert_eq!(unknown.message(), "unknown token glow");
    }

    #[test]
    fn rejects_invalid_hex_colors() {
        for text in ["#d0662g", "#d0662", "d0662b", "#d0662b0", "#d0662", ""] {
            let document = format!(r##"{{"format_version":1,"colors":{{"accent":"{text}"}}}}"##);
            assert_eq!(
                error(&document).message(),
                "accent must be a #RRGGBB hex color",
                "{text:?}"
            );
        }
    }

    #[test]
    fn rejects_bad_color_arrays() {
        let cases = [
            ("[0.1, 0.2]", "accent color arrays need 3 or 4 components"),
            (
                "[0.1, 0.2, 0.3, 0.4, 0.5]",
                "accent color arrays need 3 or 4 components",
            ),
            (
                "[0.1, \"0.2\", 0.3]",
                "accent color components must be numbers",
            ),
            (
                "[0.1, true, 0.3]",
                "accent color components must be numbers",
            ),
            (
                "[0.1, null, 0.3]",
                "accent color components must be numbers",
            ),
            (
                "[0.1, 1.5, 0.3]",
                "accent color components must be within 0..1",
            ),
            (
                "[0.1, -0.1, 0.3]",
                "accent color components must be within 0..1",
            ),
        ];
        for (array, expected) in cases {
            let document = format!(r##"{{"format_version":1,"colors":{{"accent":{array}}}}}"##);
            assert_eq!(error(&document).message(), expected, "{array}");
        }
    }

    #[test]
    fn rejects_non_color_values() {
        for value in ["42", "true", "null", "{\"r\":0.1}"] {
            let document = format!(r##"{{"format_version":1,"colors":{{"accent":{value}}}}}"##);
            assert_eq!(
                error(&document).message(),
                "accent must be a hex string or an array of numbers",
                "{value}"
            );
        }
    }

    #[test]
    fn diagnostics_are_bounded_and_one_line() {
        let token = "x".repeat(400);
        let document = format!(r##"{{"format_version":1,"colors":{{"{token}":"#ffffff"}}}}"##);
        let rejected = error(&document);
        assert_eq!(rejected.code(), INVALID);
        assert!(rejected.message().chars().count() <= MAX_ERROR);
        assert!(rejected.message().ends_with("..."));

        let document = "{\n\"format_version\": 1,\n\"colors\": {\"accent\": \"nope\"}\n}";
        let rejected = error(document);
        assert!(!rejected.message().contains('\n'));
        assert!(!rejected.message().contains('\r'));
    }

    #[test]
    fn loads_a_valid_document_from_disk() {
        let dir = TestDir::new("valid");
        let path = dir.write(
            "ui_theme.json",
            br##"{"format_version":1,"colors":{"accent":"#d0662b"}}"##,
        );
        let document = load_document(&path).expect("valid file");
        assert_eq!(document.token_names(), ["accent"]);
    }

    #[test]
    fn missing_file_is_an_io_error() {
        let dir = TestDir::new("missing");
        let rejected = load_document(&dir.path.join("absent.json")).expect_err("missing file");
        assert_eq!(rejected.code(), IO);
        assert!(rejected.message().starts_with("cannot read "));
    }

    #[test]
    fn oversized_file_is_rejected_and_the_limit_is_inclusive() {
        let dir = TestDir::new("size");
        let oversized = dir.write("big.json", &vec![b' '; MAX_BYTES as usize + 1]);
        let rejected = load_document(&oversized).expect_err("oversized");
        assert_eq!(rejected.code(), TOO_LARGE);
        assert_eq!(
            rejected.message(),
            format!(
                "document is {} bytes; the limit is {MAX_BYTES}",
                MAX_BYTES + 1
            )
        );

        let document = br##"{"format_version":1,"colors":{"accent":"#000000"}}"##;
        let mut exact = document.to_vec();
        exact.resize(MAX_BYTES as usize, b' ');
        let exact = dir.write("exact.json", &exact);
        load_document(&exact).expect("exactly the limit is accepted");
    }

    #[test]
    fn non_utf8_file_is_invalid() {
        let dir = TestDir::new("utf8");
        let path = dir.write("bad.json", &[0xff, 0xfe, b'{', b'}']);
        let rejected = load_document(&path).expect_err("not UTF-8");
        assert_eq!(rejected.code(), INVALID);
        assert!(rejected.message().starts_with("malformed JSON:"));
    }
}
