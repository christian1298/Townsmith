//! Build-time validation for resource-pack `ui/theme` documents (docs/06 §6.5).
//!
//! This is the Rust mirror of [`godot/pack_theme.gd`](../../../godot/pack_theme.gd)
//! `load_document` / `parse_color`. It keeps the runtime contract exactly:
//!
//! - the document is a JSON object within the schema's size cap with only
//!   the schema's allowed fields;
//! - `format_version` is the schema's integer version;
//! - `colors` is a non-empty object of at most one entry per allowlisted
//!   design token;
//! - a color is hex or a numeric array with the schema's shapes and range;
//! - a failure is one stable `pack_theme.*` code with a one-line diagnostic
//!   bounded by the schema, and contributes no colors (all-or-nothing).
//!
//! Every number and name above comes from the shared schema
//! `godot/ui_theme_schema.json`, which the Godot runtime reads as
//! `res://ui_theme_schema.json` and this module embeds with [`include_str!`].
//! There is exactly one copy: changing the schema changes both validators.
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
use std::sync::LazyLock;

/// Shared validation schema, embedded from the Godot project so the runtime
/// and the CLI read exactly one file (docs/06 §6.5).
const SCHEMA_JSON: &str = include_str!("../../../godot/ui_theme_schema.json");

/// Normalized rules parsed from [`SCHEMA_JSON`].
#[derive(Debug, Clone)]
struct ThemeSchema {
    format_version: u64,
    max_bytes: u64,
    max_error: usize,
    allowed_fields: Vec<String>,
    required_fields: Vec<String>,
    allowed_colors: Vec<String>,
    hex_prefix: String,
    hex_digits: usize,
    hex_label: String,
    array_lengths: Vec<usize>,
    array_min: f64,
    array_max: f64,
}

impl ThemeSchema {
    /// Parse and validate one schema document. The shipped schema and the
    /// cross-check fixture both go through this path.
    fn parse(text: &str) -> Result<Self, String> {
        let value: serde_json::Value =
            serde_json::from_str(text).map_err(|error| format!("malformed JSON: {error}"))?;
        let object = value
            .as_object()
            .ok_or_else(|| "schema root must be a JSON object".to_string())?;
        let format_version = schema_u64(object, "format_version")?;
        let max_bytes = schema_u64(object, "max_bytes")?;
        let max_error = usize::try_from(schema_u64(object, "max_error")?)
            .map_err(|_| "max_error is too large".to_string())?;
        let allowed_fields = schema_strings(object, "allowed_fields")?;
        let required_fields = schema_strings(object, "required_fields")?;
        let allowed_colors = schema_strings(object, "allowed_colors")?;
        if format_version == 0 || max_bytes == 0 || max_error == 0 {
            return Err("format_version, max_bytes, and max_error must be positive".to_string());
        }

        let hex = object
            .get("hex")
            .and_then(serde_json::Value::as_object)
            .ok_or_else(|| "hex must be an object".to_string())?;
        let hex_prefix = hex
            .get("prefix")
            .and_then(serde_json::Value::as_str)
            .filter(|prefix| !prefix.is_empty())
            .ok_or_else(|| "hex.prefix must be a non-empty string".to_string())?
            .to_string();
        let hex_digits = usize::try_from(schema_u64(hex, "digits")?)
            .map_err(|_| "hex.digits is too large".to_string())?;
        if hex_digits == 0 || hex_digits % 2 != 0 {
            return Err("hex.digits must be a positive even number".to_string());
        }
        let hex_label = hex
            .get("label")
            .and_then(serde_json::Value::as_str)
            .ok_or_else(|| "hex.label must be a string".to_string())?
            .to_string();
        if !hex_label.starts_with(&hex_prefix)
            || hex_label.chars().count() != hex_prefix.chars().count() + hex_digits
        {
            return Err("hex.label must describe hex.prefix plus hex.digits".to_string());
        }

        let array = object
            .get("array")
            .and_then(serde_json::Value::as_object)
            .ok_or_else(|| "array must be an object".to_string())?;
        let raw_lengths = array
            .get("lengths")
            .and_then(serde_json::Value::as_array)
            .ok_or_else(|| "array.lengths must be an array".to_string())?;
        let mut array_lengths = Vec::new();
        for raw in raw_lengths {
            let length = usize::try_from(
                json_u64(raw)
                    .filter(|length| *length > 0)
                    .ok_or_else(|| "array.lengths must hold positive integers".to_string())?,
            )
            .map_err(|_| "array length is too large".to_string())?;
            array_lengths.push(length);
        }
        let array_min = schema_f64(array, "min")?;
        let array_max = schema_f64(array, "max")?;
        if array_lengths.is_empty() || array_min > array_max {
            return Err("array.lengths must not be empty and min must not exceed max".to_string());
        }

        Ok(Self {
            format_version,
            max_bytes,
            max_error,
            allowed_fields,
            required_fields,
            allowed_colors,
            hex_prefix,
            hex_digits,
            hex_label,
            array_lengths,
            array_min,
            array_max,
        })
    }
}

fn schema_u64(
    object: &serde_json::Map<String, serde_json::Value>,
    key: &str,
) -> Result<u64, String> {
    object
        .get(key)
        .and_then(json_u64)
        .ok_or_else(|| format!("{key} must be a non-negative integer"))
}

/// Integral JSON numbers, matching the GDScript schema reader (Godot parses
/// every JSON number as a float).
fn json_u64(value: &serde_json::Value) -> Option<u64> {
    let number = value.as_f64()?;
    if !number.is_finite() || number < 0.0 || number.fract() != 0.0 || number > u64::MAX as f64 {
        return None;
    }
    Some(number as u64)
}

fn schema_f64(
    object: &serde_json::Map<String, serde_json::Value>,
    key: &str,
) -> Result<f64, String> {
    object
        .get(key)
        .and_then(serde_json::Value::as_f64)
        .filter(|number| number.is_finite())
        .ok_or_else(|| format!("{key} must be a finite number"))
}

fn schema_strings(
    object: &serde_json::Map<String, serde_json::Value>,
    key: &str,
) -> Result<Vec<String>, String> {
    let raw = object
        .get(key)
        .and_then(serde_json::Value::as_array)
        .ok_or_else(|| format!("{key} must be an array of strings"))?;
    let mut out = Vec::new();
    for item in raw {
        let text = item
            .as_str()
            .filter(|text| !text.is_empty())
            .ok_or_else(|| format!("{key} must hold non-empty strings"))?;
        out.push(text.to_string());
    }
    if out.is_empty() {
        return Err(format!("{key} must not be empty"));
    }
    Ok(out)
}

/// The shipped schema, parsed once. An invalid embedded schema is a build
/// mistake reported as `pack_theme.invalid`, never a silent partial rule set.
fn schema() -> Result<&'static ThemeSchema, ThemeError> {
    static SCHEMA: LazyLock<Result<ThemeSchema, String>> =
        LazyLock::new(|| ThemeSchema::parse(SCHEMA_JSON));
    match &*SCHEMA {
        Ok(schema) => Ok(schema),
        Err(reason) => Err(invalid(format!("ui theme schema unavailable: {reason}"))),
    }
}

/// Logical presentation key that names a theme document.
pub const THEME_KEY: &str = "ui/theme";

/// Stable code for a document that cannot be read (`pack_theme.io`).
pub const IO: &str = "pack_theme.io";

/// Stable code for a document over the schema's size cap
/// (`pack_theme.too_large`).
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

    /// One-line diagnostic, bounded by the schema's `max_error`.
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
/// more than the schema's `max_bytes` + 1 bytes in memory.
///
/// # Errors
///
/// Returns [`ThemeError`] with [`IO`] when the file cannot be opened or read,
/// [`TOO_LARGE`] when it exceeds the schema's `max_bytes`, and [`INVALID`] for
/// malformed JSON or a document that breaks the runtime contract.
pub fn load_document(path: &Path) -> Result<ThemeDocument, ThemeError> {
    let rules = schema()?;
    let file = File::open(path).map_err(|_| {
        ThemeError::new(
            IO,
            format!("cannot read {}", bounded(&path.display().to_string())),
        )
    })?;
    let mut bytes = Vec::new();
    file.take(rules.max_bytes + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| {
            ThemeError::new(
                IO,
                format!("cannot read {}", bounded(&path.display().to_string())),
            )
        })?;
    if bytes.len() as u64 > rules.max_bytes {
        return Err(ThemeError::new(
            TOO_LARGE,
            format!(
                "document is {} bytes; the limit is {}",
                bytes.len(),
                rules.max_bytes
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
    validate_document_with(schema()?, value)
}

/// Validate one document against explicit rules. The fixture schema test uses
/// this to prove a changed schema changes acceptance in both languages.
fn validate_document_with(
    schema: &ThemeSchema,
    value: &serde_json::Value,
) -> Result<ThemeDocument, ThemeError> {
    let serde_json::Value::Object(data) = value else {
        return Err(invalid("document root must be a JSON object"));
    };

    let mut fields: Vec<&String> = data.keys().collect();
    fields.sort();
    for field in fields {
        if !schema.allowed_fields.iter().any(|name| name == field) {
            return Err(invalid(format!("unknown field {}", bounded(field))));
        }
    }
    for required in &schema.required_fields {
        if !data.contains_key(required) {
            return Err(invalid(format!("missing field {required}")));
        }
    }

    match &data["format_version"] {
        serde_json::Value::Number(number) => {
            if number.as_f64() != Some(schema.format_version as f64) {
                return Err(invalid(format!(
                    "unsupported format_version {number}; expected {}",
                    schema.format_version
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
    if raw_colors.len() > schema.allowed_colors.len() {
        return Err(invalid(format!(
            "colors has {} entries; the limit is {}",
            raw_colors.len(),
            schema.allowed_colors.len()
        )));
    }

    let mut tokens: Vec<&String> = raw_colors.keys().collect();
    tokens.sort();
    let mut colors = BTreeMap::new();
    for token in tokens {
        if !schema.allowed_colors.iter().any(|name| name == token) {
            return Err(invalid(format!("unknown token {}", bounded(token))));
        }
        let color = parse_color(schema, &raw_colors[token])
            .map_err(|reason| invalid(format!("{token} {reason}")))?;
        colors.insert(token.clone(), color);
    }
    Ok(ThemeDocument { colors })
}

/// Validate one color value, matching `pack_theme.gd::parse_color`.
fn parse_color(schema: &ThemeSchema, value: &serde_json::Value) -> Result<ThemeColor, String> {
    match value {
        serde_json::Value::String(text) => parse_hex(schema, text)
            .ok_or_else(|| format!("must be a {} hex color", schema.hex_label)),
        serde_json::Value::Array(parts) => {
            if !schema.array_lengths.contains(&parts.len()) {
                return Err(format!(
                    "color arrays need {} components",
                    lengths_text(&schema.array_lengths)
                ));
            }
            let mut channels = [0.0_f32; 4];
            channels[3] = 1.0;
            for (index, part) in parts.iter().enumerate() {
                let Some(number) = part.as_f64() else {
                    return Err("color components must be numbers".to_string());
                };
                if !number.is_finite() || number < schema.array_min || number > schema.array_max {
                    return Err(format!(
                        "color components must be within {}..{}",
                        schema.array_min, schema.array_max
                    ));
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

fn lengths_text(lengths: &[usize]) -> String {
    lengths
        .iter()
        .map(usize::to_string)
        .collect::<Vec<_>>()
        .join(" or ")
}

/// Parse the schema's hex shape; returns `None` for any other shape.
fn parse_hex(schema: &ThemeSchema, text: &str) -> Option<ThemeColor> {
    let prefix = schema.hex_prefix.as_bytes();
    let bytes = text.as_bytes();
    if bytes.len() != prefix.len() + schema.hex_digits || !bytes.starts_with(prefix) {
        return None;
    }
    let mut channels = [0.0_f32; 4];
    channels[3] = 1.0;
    for (index, pair) in bytes[prefix.len()..].chunks(2).enumerate() {
        if index >= channels.len() {
            return None;
        }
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
    let Some(limit) = schema().ok().map(|schema| schema.max_error) else {
        return one_line;
    };
    if one_line.chars().count() <= limit {
        return one_line;
    }
    if limit <= 3 {
        return one_line.chars().take(limit).collect();
    }
    let mut cut: String = one_line.chars().take(limit - 3).collect();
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

    /// The same fixture the GDScript smoke loads, so a schema change is
    /// exercised by both languages.
    const FIXTURE_SCHEMA: &str = include_str!(
        "../../../godot/tests/resource_packs/ui_theme_schema/ui_theme_schema.fixture.json"
    );

    #[test]
    fn schema_drives_every_rule() {
        let schema = schema().expect("shipped ui theme schema");
        assert_eq!(schema.format_version, 1);
        assert_eq!(schema.max_bytes, 16_384);
        assert_eq!(schema.max_error, 200);
        assert_eq!(schema.allowed_fields, ["format_version", "colors"]);
        assert_eq!(schema.required_fields, ["format_version", "colors"]);
        assert_eq!(
            schema.allowed_colors,
            [
                "accent",
                "accent_hover",
                "accent_pressed",
                "border",
                "on_accent",
                "surface"
            ]
        );
        assert_eq!(schema.hex_prefix, "#");
        assert_eq!(schema.hex_digits, 6);
        assert_eq!(schema.hex_label, "#RRGGBB");
        assert_eq!(schema.array_lengths, [3, 4]);
        assert_eq!(schema.array_min, 0.0);
        assert_eq!(schema.array_max, 1.0);
        assert_eq!(THEME_KEY, "ui/theme");
    }

    #[test]
    fn fixture_schema_flips_the_accepted_token() {
        let shipped = schema().expect("shipped schema");
        let fixture = ThemeSchema::parse(FIXTURE_SCHEMA).expect("fixture schema");
        assert_eq!(fixture.format_version, shipped.format_version);
        assert_eq!(fixture.max_bytes, shipped.max_bytes);
        assert_eq!(fixture.max_error, shipped.max_error);
        assert_eq!(fixture.hex_label, shipped.hex_label);
        assert_eq!(fixture.array_lengths, shipped.array_lengths);
        assert_eq!(fixture.allowed_colors.len(), shipped.allowed_colors.len());
        assert!(fixture.allowed_colors.iter().any(|token| token == "glow"));
        assert!(!fixture.allowed_colors.iter().any(|token| token == "accent"));

        let glow: serde_json::Value =
            serde_json::from_str(r##"{"format_version":1,"colors":{"glow":"#ffffff"}}"##)
                .expect("glow document");
        let accent: serde_json::Value =
            serde_json::from_str(r##"{"format_version":1,"colors":{"accent":"#ffffff"}}"##)
                .expect("accent document");
        validate_document_with(&fixture, &glow).expect("fixture accepts the renamed token");
        assert_eq!(
            validate_document_with(&fixture, &accent)
                .expect_err("fixture rejects the shipped token")
                .message(),
            "unknown token accent"
        );
        validate_document_str(&glow.to_string()).expect_err("shipped schema rejects glow");
        validate_document_str(&accent.to_string()).expect("shipped schema accepts accent");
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
        let limit = schema().expect("schema").max_error;
        let token = "x".repeat(400);
        let document = format!(r##"{{"format_version":1,"colors":{{"{token}":"#ffffff"}}}}"##);
        let rejected = error(&document);
        assert_eq!(rejected.code(), INVALID);
        assert!(rejected.message().chars().count() <= limit);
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
        let limit = schema().expect("schema").max_bytes;
        let oversized = dir.write("big.json", &vec![b' '; limit as usize + 1]);
        let rejected = load_document(&oversized).expect_err("oversized");
        assert_eq!(rejected.code(), TOO_LARGE);
        assert_eq!(
            rejected.message(),
            format!("document is {} bytes; the limit is {limit}", limit + 1)
        );

        let document = br##"{"format_version":1,"colors":{"accent":"#000000"}}"##;
        let mut exact = document.to_vec();
        exact.resize(limit as usize, b' ');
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
