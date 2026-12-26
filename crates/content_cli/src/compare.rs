//! Read-only comparison of two content sources for `townsmith-content`.
//!
//! `townsmith-content compare <a> <b>` loads both sources through the same
//! shared pipeline as `definitions` / `resolve` / the server and Godot
//! runtime: [`crate::definitions::load_content`] discovers or reads manifests
//! with `core_city::content_loader`, merges documents with
//! `core_city::content_merge`, and builds `RuntimeContent` so definitions are
//! read from one canonical surface. It never parses documents itself, never
//! touches a world or save, and never writes to disk.
//!
//! # Sources
//!
//! Each side accepts a positional path (auto-detected as a base content
//! directory, one pack directory, or a pack root) or one explicit flag:
//!
//! - `--a DIR` / `--b DIR` auto-detect like a positional path;
//! - `--a-root DIR` / `--b-root DIR` force pack-root discovery;
//! - `--a-pack-dir DIR` / `--b-pack-dir DIR` force one pack directory;
//! - `--a-base DIR` / `--b-base DIR` force a base content directory.
//!
//! # Output
//!
//! Both sides report the detected source shape (`base`, `pack`, or `root`),
//! pack count, load order, pack identities (`id`, `version`, `namespace`),
//! definition total, per-kind counts, and the shared canonical `blake3:`
//! documents checksum. Definitions are compared canonically by `(kind, id)` in
//! `DEFINITION_KINDS` order then ID order. Each listed diff is `added`,
//! `removed`, or `changed`; changed definitions carry deterministic
//! authored-field diffs with nested object keys and array indices.
//!
//! `--json` emits exactly one compact strict-JSON object. Output is bounded:
//! at most [`MAX_DIFF_ENTRIES`] diff entries, [`MAX_FIELD_DIFFS_PER_ENTRY`]
//! field diffs per changed entry with a bounded scan cap, bounded authored
//! string lengths, and bounded array/object rendering in diff values and
//! added/removed definitions. Omitted work is reported with `total_changes`,
//! `listed`, `omitted`, `truncated`, and the field-diff bounds. Success output
//! never includes filesystem paths. Failures exit 2 with a stable `content.*`,
//! `docs.*`, `runtime.*`, or `usage` code; under `--json` the error is also one
//! compact JSON object on stdout.

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;

use core_city::runtime_content::{DefinitionCounts, DEFINITION_KINDS};
use serde_json::{json, Map, Value};

use crate::counts_json;
use crate::definitions::{
    all_entries, load_content, DefinitionEntry, DefinitionsError, LoadedContent, PackIdentity,
    SourceSpec,
};

/// Maximum number of added/removed/changed definition entries emitted.
pub const MAX_DIFF_ENTRIES: usize = 256;

/// Maximum number of authored-field diffs emitted for one changed definition.
pub const MAX_FIELD_DIFFS_PER_ENTRY: usize = 32;

/// Maximum authored-field differences scanned per changed definition.
const MAX_FIELD_DIFF_SCAN_PER_ENTRY: usize = 1024;

/// Maximum characters kept in one authored string value.
const MAX_VALUE_STRING_CHARS: usize = 160;

/// Maximum items kept in one authored array value.
const MAX_VALUE_ARRAY_ITEMS: usize = 32;

/// Maximum fields kept in one authored object value.
const MAX_VALUE_OBJECT_FIELDS: usize = 32;

/// Maximum nesting depth rendered for one authored value.
const MAX_VALUE_DEPTH: usize = 8;

/// Maximum characters kept in one authored-field diff path.
const MAX_PATH_CHARS: usize = 256;

/// Maximum characters kept in one diagnostic message.
const MAX_DIAGNOSTIC_CHARS: usize = 512;

const USAGE: &str = "usage: townsmith-content compare <a> <b> [--json]
       townsmith-content compare [--a DIR] [--b DIR] [--json]
       townsmith-content compare [--a-root DIR | --a-pack-dir DIR | --a-base DIR]
                                 [--b-root DIR | --b-pack-dir DIR | --b-base DIR] [--json]

Compare two content sources read-only through the shared loader, document
merge, and RuntimeContent pipeline.

Each side accepts a positional path or one explicit flag. Positional paths are
auto-detected as a base content directory (content/base), a single pack
directory (content/mods/copper-age), or a mods root (content/mods). --root
forces pack-root discovery, --pack-dir forces one pack directory, and --base
forces a base content directory.

Output reports both side identities/checksums and deterministic added,
removed, and changed definitions (canonical (kind, id) order) with nested
authored-field diffs for changed definitions. --json emits one compact strict
JSON object; output is bounded and read-only. Failures exit 2 with a stable
code.";

#[derive(Debug, Clone, PartialEq, Eq)]
struct Request {
    a: SourceSpec,
    b: SourceSpec,
    json: bool,
    help: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Side {
    A,
    B,
}

/// Entry point for the `compare` subcommand.
pub fn run(args: &[String]) -> Result<(), u8> {
    let request = match parse_args(args) {
        Ok(request) => request,
        Err(message) => return usage_error(&message),
    };
    if request.help {
        println!("{USAGE}");
        return Ok(());
    }

    let loaded_a = match load_side(&request.a, "a") {
        Ok(loaded) => loaded,
        Err(error) => return report_error(error, request.json),
    };
    let loaded_b = match load_side(&request.b, "b") {
        Ok(loaded) => loaded,
        Err(error) => return report_error(error, request.json),
    };
    let report = compare_loaded(&loaded_a, &loaded_b);

    if request.json {
        let value = report_json(&report);
        println!(
            "{}",
            serde_json::to_string(&value).expect("compare JSON serializes")
        );
    } else {
        print_report(&report);
    }
    Ok(())
}

fn parse_args(args: &[String]) -> Result<Request, String> {
    let mut a: Option<SourceSpec> = None;
    let mut b: Option<SourceSpec> = None;
    let mut positionals: Vec<PathBuf> = Vec::new();
    let mut json = false;
    let mut help = false;
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        let (name, inline_value) = match arg.split_once('=') {
            Some((name, value)) if name.starts_with("--") => (name, Some(value)),
            _ => (arg.as_str(), None),
        };
        match name {
            "--json" => {
                if inline_value.is_some() {
                    return Err("--json does not take a value".to_string());
                }
                json = true;
            }
            "--help" | "-h" => {
                if inline_value.is_some() {
                    return Err("--help does not take a value".to_string());
                }
                help = true;
            }
            "--a" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut a, SourceSpec::Auto(PathBuf::from(value)), Side::A)?;
            }
            "--b" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut b, SourceSpec::Auto(PathBuf::from(value)), Side::B)?;
            }
            "--a-root" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut a, SourceSpec::Root(PathBuf::from(value)), Side::A)?;
            }
            "--a-pack-dir" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut a, SourceSpec::PackDir(PathBuf::from(value)), Side::A)?;
            }
            "--a-base" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut a, SourceSpec::Base(PathBuf::from(value)), Side::A)?;
            }
            "--b-root" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut b, SourceSpec::Root(PathBuf::from(value)), Side::B)?;
            }
            "--b-pack-dir" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut b, SourceSpec::PackDir(PathBuf::from(value)), Side::B)?;
            }
            "--b-base" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_side(&mut b, SourceSpec::Base(PathBuf::from(value)), Side::B)?;
            }
            other if other.starts_with('-') && other.len() > 1 => {
                return Err(format!("unknown option `{other}`"));
            }
            other => {
                if inline_value.is_some() {
                    return Err(format!("unexpected value for `{other}`"));
                }
                positionals.push(PathBuf::from(other));
            }
        }
    }
    if help {
        let placeholder = SourceSpec::Auto(PathBuf::new());
        return Ok(Request {
            a: a.unwrap_or_else(|| placeholder.clone()),
            b: b.unwrap_or(placeholder),
            json,
            help,
        });
    }

    let explicit = usize::from(a.is_some()) + usize::from(b.is_some());
    let total = explicit + positionals.len();
    if total > 2 {
        return Err(format!("expected 2 content sources, got {total}"));
    }
    for path in positionals {
        if a.is_none() {
            a = Some(SourceSpec::Auto(path));
        } else if b.is_none() {
            b = Some(SourceSpec::Auto(path));
        } else {
            return Err("expected 2 content sources, got 3".to_string());
        }
    }
    let Some(a) = a else {
        return Err("missing content source for a".to_string());
    };
    let Some(b) = b else {
        return Err("missing content source for b".to_string());
    };
    Ok(Request { a, b, json, help })
}

fn option_value<'a>(
    option: &str,
    inline: Option<&'a str>,
    iter: &mut std::slice::Iter<'a, String>,
) -> Result<String, String> {
    let value = match inline {
        Some(value) => value,
        None => {
            let Some(value) = iter.next() else {
                return Err(format!("{option} needs a value"));
            };
            value.as_str()
        }
    };
    if value.is_empty() {
        return Err(format!("{option} needs a non-empty value"));
    }
    if inline.is_none() && value.starts_with('-') {
        return Err(format!("{option} needs a value"));
    }
    Ok(value.to_string())
}

fn set_side(slot: &mut Option<SourceSpec>, source: SourceSpec, side: Side) -> Result<(), String> {
    if slot.is_some() {
        let label = match side {
            Side::A => "a",
            Side::B => "b",
        };
        return Err(format!("content source {label} specified more than once"));
    }
    *slot = Some(source);
    Ok(())
}

fn usage_error(message: &str) -> Result<(), u8> {
    eprintln!(
        "CONTENT_CLI status=error code=usage message={}",
        escape_text(&bounded(&one_line(message), 240))
    );
    eprintln!("{USAGE}");
    Err(2)
}

fn report_error(error: DefinitionsError, json: bool) -> Result<(), u8> {
    let message = bounded(&one_line(&error.message), MAX_DIAGNOSTIC_CHARS);
    if json {
        let value = json!({
            "status": "error",
            "code": error.code,
            "message": message,
        });
        println!(
            "{}",
            serde_json::to_string(&value).expect("error JSON serializes")
        );
    }
    eprintln!(
        "CONTENT_COMPARE status=error code={} message={}",
        error.code,
        escape_text(&message)
    );
    Err(2)
}

fn load_side(spec: &SourceSpec, label: &str) -> Result<LoadedContent, DefinitionsError> {
    load_content(spec).map_err(|error| {
        DefinitionsError::new(error.code, format!("source {label}: {}", error.message))
    })
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct SideReport {
    source: &'static str,
    packs: usize,
    order: Vec<String>,
    pack_identities: Vec<PackIdentity>,
    definitions: usize,
    kinds: DefinitionCounts,
    checksum: String,
}

impl SideReport {
    fn from_loaded(loaded: &LoadedContent) -> Self {
        let kinds = loaded.runtime.definition_counts();
        Self {
            source: loaded.shape,
            packs: loaded.packs,
            order: loaded.order.clone(),
            pack_identities: loaded.pack_identities.clone(),
            definitions: kinds.total(),
            kinds,
            checksum: loaded.runtime.documents_checksum(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct EntryMeta {
    pack_id: Option<String>,
    pack_version: Option<String>,
    name: String,
}

impl EntryMeta {
    fn from_entry(entry: &DefinitionEntry) -> Self {
        Self {
            pack_id: entry.pack_id.clone(),
            pack_version: entry.pack_version.clone(),
            name: entry.name.clone(),
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
struct FieldDiff {
    path: String,
    operation: &'static str,
    before: Option<Value>,
    after: Option<Value>,
}

#[derive(Debug, Clone, PartialEq)]
enum DiffEntry {
    Added {
        kind: &'static str,
        id: String,
        meta: EntryMeta,
        definition: Value,
    },
    Removed {
        kind: &'static str,
        id: String,
        meta: EntryMeta,
        definition: Value,
    },
    Changed {
        kind: &'static str,
        id: String,
        a: EntryMeta,
        b: EntryMeta,
        field_diffs: Vec<FieldDiff>,
        field_diffs_total: usize,
        field_diffs_truncated: bool,
    },
}

#[derive(Debug, Clone, PartialEq)]
struct CompareReport {
    a: SideReport,
    b: SideReport,
    added: usize,
    removed: usize,
    changed: usize,
    entries: Vec<DiffEntry>,
    field_diffs: usize,
    field_diffs_listed: usize,
    field_diffs_truncated: bool,
}

impl CompareReport {
    fn total_changes(&self) -> usize {
        self.added + self.removed + self.changed
    }
}

fn compare_loaded(loaded_a: &LoadedContent, loaded_b: &LoadedContent) -> CompareReport {
    let map_a = index_entries(loaded_a);
    let map_b = index_entries(loaded_b);
    let mut keys: BTreeSet<(usize, String)> = BTreeSet::new();
    keys.extend(map_a.keys().cloned());
    keys.extend(map_b.keys().cloned());

    let mut added = 0usize;
    let mut removed = 0usize;
    let mut changed = 0usize;
    let mut entries = Vec::new();
    let mut field_diffs = 0usize;
    let mut field_diffs_listed = 0usize;
    let mut field_diffs_truncated = false;

    for key in keys {
        let kind = DEFINITION_KINDS[key.0];
        let a_entry = map_a.get(&key);
        let b_entry = map_b.get(&key);
        match (a_entry, b_entry) {
            (None, Some(entry_b)) => {
                added += 1;
                if entries.len() < MAX_DIFF_ENTRIES {
                    entries.push(DiffEntry::Added {
                        kind,
                        id: key.1.clone(),
                        meta: EntryMeta::from_entry(entry_b),
                        definition: bound_value(&entry_b.definition, 0),
                    });
                }
            }
            (Some(entry_a), None) => {
                removed += 1;
                if entries.len() < MAX_DIFF_ENTRIES {
                    entries.push(DiffEntry::Removed {
                        kind,
                        id: key.1.clone(),
                        meta: EntryMeta::from_entry(entry_a),
                        definition: bound_value(&entry_a.definition, 0),
                    });
                }
            }
            (Some(entry_a), Some(entry_b)) => {
                if entry_a.definition != entry_b.definition {
                    changed += 1;
                    if entries.len() < MAX_DIFF_ENTRIES {
                        let scan = diff_values_bounded(
                            &entry_a.definition,
                            &entry_b.definition,
                            MAX_FIELD_DIFFS_PER_ENTRY,
                            MAX_FIELD_DIFF_SCAN_PER_ENTRY,
                        );
                        field_diffs = field_diffs.saturating_add(scan.total);
                        field_diffs_listed = field_diffs_listed.saturating_add(scan.diffs.len());
                        field_diffs_truncated |= scan.truncated;
                        entries.push(DiffEntry::Changed {
                            kind,
                            id: key.1.clone(),
                            a: EntryMeta::from_entry(entry_a),
                            b: EntryMeta::from_entry(entry_b),
                            field_diffs: scan.diffs,
                            field_diffs_total: scan.total,
                            field_diffs_truncated: scan.truncated,
                        });
                    }
                }
            }
            (None, None) => {}
        }
    }

    CompareReport {
        a: SideReport::from_loaded(loaded_a),
        b: SideReport::from_loaded(loaded_b),
        added,
        removed,
        changed,
        entries,
        field_diffs,
        field_diffs_listed,
        field_diffs_truncated,
    }
}

fn index_entries(loaded: &LoadedContent) -> BTreeMap<(usize, String), DefinitionEntry> {
    let mut map = BTreeMap::new();
    for entry in all_entries(loaded) {
        let Some(index) = DEFINITION_KINDS
            .iter()
            .position(|candidate| *candidate == entry.kind)
        else {
            continue;
        };
        map.insert((index, entry.id.clone()), entry);
    }
    map
}

#[derive(Debug, Clone, PartialEq)]
struct FieldDiffScan {
    diffs: Vec<FieldDiff>,
    total: usize,
    truncated: bool,
}

struct DiffCollector {
    diffs: Vec<FieldDiff>,
    total: usize,
    truncated: bool,
    exhausted: bool,
    limit: usize,
    scan_limit: usize,
}

impl DiffCollector {
    fn new(limit: usize, scan_limit: usize) -> Self {
        Self {
            diffs: Vec::new(),
            total: 0,
            truncated: false,
            exhausted: false,
            limit,
            scan_limit,
        }
    }

    fn push(
        &mut self,
        path: &str,
        operation: &'static str,
        before: Option<&Value>,
        after: Option<&Value>,
    ) {
        if self.exhausted {
            return;
        }
        if self.total >= self.scan_limit {
            self.truncated = true;
            self.exhausted = true;
            return;
        }
        self.total = self.total.saturating_add(1);
        if self.diffs.len() < self.limit {
            self.diffs.push(FieldDiff {
                path: truncate_path(path),
                operation,
                before: before.map(|value| bound_value(value, 0)),
                after: after.map(|value| bound_value(value, 0)),
            });
        }
        if self.total >= self.scan_limit {
            self.truncated = true;
            self.exhausted = true;
        }
    }
}

fn diff_values_bounded(
    before: &Value,
    after: &Value,
    limit: usize,
    scan_limit: usize,
) -> FieldDiffScan {
    let mut collector = DiffCollector::new(limit, scan_limit);
    diff_into("", before, after, 0, &mut collector);
    let truncated = collector.truncated || collector.total > collector.diffs.len();
    FieldDiffScan {
        diffs: collector.diffs,
        total: collector.total,
        truncated,
    }
}

fn diff_into(prefix: &str, before: &Value, after: &Value, depth: usize, out: &mut DiffCollector) {
    if out.exhausted || before == after {
        return;
    }
    match (before, after) {
        (Value::Object(before_map), Value::Object(after_map)) => {
            if depth >= MAX_VALUE_DEPTH {
                out.push(prefix, "changed", Some(before), Some(after));
                return;
            }
            let keys: BTreeSet<&String> = before_map.keys().chain(after_map.keys()).collect();
            for key in keys {
                match (before_map.get(key), after_map.get(key)) {
                    (Some(before_value), Some(after_value)) => diff_into(
                        &child_path(prefix, key),
                        before_value,
                        after_value,
                        depth + 1,
                        out,
                    ),
                    (Some(before_value), None) => out.push(
                        &child_path(prefix, key),
                        "removed",
                        Some(before_value),
                        None,
                    ),
                    (None, Some(after_value)) => {
                        out.push(&child_path(prefix, key), "added", None, Some(after_value))
                    }
                    (None, None) => {}
                }
                if out.exhausted {
                    return;
                }
            }
        }
        (Value::Array(before_items), Value::Array(after_items)) => {
            if depth >= MAX_VALUE_DEPTH {
                out.push(prefix, "changed", Some(before), Some(after));
                return;
            }
            let common = before_items.len().min(after_items.len());
            for index in 0..common {
                diff_into(
                    &array_path(prefix, index),
                    &before_items[index],
                    &after_items[index],
                    depth + 1,
                    out,
                );
                if out.exhausted {
                    return;
                }
            }
            if before_items.len() > common {
                for (index, item) in before_items.iter().enumerate().skip(common) {
                    out.push(&array_path(prefix, index), "removed", Some(item), None);
                    if out.exhausted {
                        return;
                    }
                }
            } else if after_items.len() > common {
                for (index, item) in after_items.iter().enumerate().skip(common) {
                    out.push(&array_path(prefix, index), "added", None, Some(item));
                    if out.exhausted {
                        return;
                    }
                }
            }
        }
        _ => out.push(prefix, "changed", Some(before), Some(after)),
    }
}

fn append_limited(out: &mut String, text: &str) {
    let used = out.chars().count();
    let remaining = MAX_PATH_CHARS.saturating_sub(used);
    if remaining == 0 {
        return;
    }
    out.extend(text.chars().take(remaining));
}

fn child_path(prefix: &str, key: &str) -> String {
    let mut path = String::new();
    append_limited(&mut path, prefix);
    if !prefix.is_empty() {
        append_limited(&mut path, ".");
    }
    append_limited(&mut path, key);
    path
}

fn array_path(prefix: &str, index: usize) -> String {
    let mut path = String::new();
    append_limited(&mut path, prefix);
    append_limited(&mut path, &format!("[{index}]"));
    path
}

fn truncate_path(path: &str) -> String {
    if path.chars().count() <= MAX_PATH_CHARS {
        return path.to_string();
    }
    path.chars().take(MAX_PATH_CHARS).collect()
}

fn bound_value(value: &Value, depth: usize) -> Value {
    match value {
        Value::String(text) => Value::String(bounded(text, MAX_VALUE_STRING_CHARS)),
        Value::Array(items) => {
            if depth >= MAX_VALUE_DEPTH {
                return Value::String(format!("... [{} items, depth limit]", items.len()));
            }
            let mut out: Vec<Value> = items
                .iter()
                .take(MAX_VALUE_ARRAY_ITEMS)
                .map(|item| bound_value(item, depth + 1))
                .collect();
            if items.len() > MAX_VALUE_ARRAY_ITEMS {
                out.push(Value::String(format!(
                    "... ({} omitted)",
                    items.len() - MAX_VALUE_ARRAY_ITEMS
                )));
            }
            Value::Array(out)
        }
        Value::Object(map) => {
            if depth >= MAX_VALUE_DEPTH {
                return Value::String(format!("... [{} fields, depth limit]", map.len()));
            }
            let mut out = Map::new();
            for (index, (key, item)) in map.iter().enumerate() {
                if index >= MAX_VALUE_OBJECT_FIELDS {
                    out.insert(
                        "_omitted".to_string(),
                        Value::String(format!(
                            "... ({} fields omitted)",
                            map.len() - MAX_VALUE_OBJECT_FIELDS
                        )),
                    );
                    break;
                }
                out.insert(
                    bounded(key, MAX_VALUE_STRING_CHARS),
                    bound_value(item, depth + 1),
                );
            }
            Value::Object(out)
        }
        other => other.clone(),
    }
}

fn side_json(side: &SideReport) -> Value {
    let identities: Vec<Value> = side
        .pack_identities
        .iter()
        .map(|identity| {
            json!({
                "id": identity.id,
                "version": identity.version,
                "namespace": identity.namespace,
            })
        })
        .collect();
    json!({
        "source": side.source,
        "packs": side.packs,
        "order": side.order,
        "pack_identities": identities,
        "definitions": side.definitions,
        "kinds": counts_json(side.kinds),
        "checksum": side.checksum,
    })
}

fn meta_json(meta: &EntryMeta) -> Value {
    json!({
        "pack_id": meta.pack_id,
        "pack_version": meta.pack_version,
        "name": meta.name,
    })
}

fn field_diff_json(diff: &FieldDiff) -> Value {
    json!({
        "path": diff.path,
        "operation": diff.operation,
        "before": diff.before.as_ref(),
        "after": diff.after.as_ref(),
    })
}

fn diff_entry_json(entry: &DiffEntry) -> Value {
    match entry {
        DiffEntry::Added {
            kind,
            id,
            meta,
            definition,
        } => json!({
            "kind": kind,
            "id": id,
            "change": "added",
            "pack_id": meta.pack_id,
            "pack_version": meta.pack_version,
            "name": meta.name,
            "definition": definition,
        }),
        DiffEntry::Removed {
            kind,
            id,
            meta,
            definition,
        } => json!({
            "kind": kind,
            "id": id,
            "change": "removed",
            "pack_id": meta.pack_id,
            "pack_version": meta.pack_version,
            "name": meta.name,
            "definition": definition,
        }),
        DiffEntry::Changed {
            kind,
            id,
            a,
            b,
            field_diffs,
            field_diffs_total,
            field_diffs_truncated,
        } => json!({
            "kind": kind,
            "id": id,
            "change": "changed",
            "a": meta_json(a),
            "b": meta_json(b),
            "field_diffs": field_diffs.iter().map(field_diff_json).collect::<Vec<_>>(),
            "field_diffs_total": field_diffs_total,
            "field_diffs_truncated": field_diffs_truncated,
        }),
    }
}

fn report_json(report: &CompareReport) -> Value {
    let entries: Vec<Value> = report.entries.iter().map(diff_entry_json).collect();
    let total = report.total_changes();
    let listed = entries.len();
    let omitted = total.saturating_sub(listed);
    json!({
        "status": "ok",
        "a": side_json(&report.a),
        "b": side_json(&report.b),
        "identical": total == 0,
        "added": report.added,
        "removed": report.removed,
        "changed": report.changed,
        "total_changes": total,
        "listed": listed,
        "omitted": omitted,
        "truncated": omitted > 0,
        "limit": MAX_DIFF_ENTRIES,
        "field_diffs": report.field_diffs,
        "field_diffs_listed": report.field_diffs_listed,
        "field_diffs_truncated": report.field_diffs_truncated,
        "field_diffs_limit_per_entry": MAX_FIELD_DIFFS_PER_ENTRY,
        "entries": entries,
    })
}

fn print_report(report: &CompareReport) {
    print_side("a", &report.a);
    print_side("b", &report.b);

    for entry in &report.entries {
        match entry {
            DiffEntry::Added {
                kind,
                id,
                meta,
                definition: _,
            } => println!(
                "CONTENT_COMPARE_ADDED kind={} id={} pack={} version={} name={}",
                kind,
                escape_text(id),
                escape_text(meta.pack_id.as_deref().unwrap_or("-")),
                escape_text(meta.pack_version.as_deref().unwrap_or("-")),
                escape_text(&meta.name)
            ),
            DiffEntry::Removed {
                kind,
                id,
                meta,
                definition: _,
            } => println!(
                "CONTENT_COMPARE_REMOVED kind={} id={} pack={} version={} name={}",
                kind,
                escape_text(id),
                escape_text(meta.pack_id.as_deref().unwrap_or("-")),
                escape_text(meta.pack_version.as_deref().unwrap_or("-")),
                escape_text(&meta.name)
            ),
            DiffEntry::Changed {
                kind,
                id,
                a,
                b,
                field_diffs,
                field_diffs_total,
                field_diffs_truncated,
            } => {
                println!(
                    "CONTENT_COMPARE_CHANGED kind={} id={} fields={} total={} truncated={} a_pack={} b_pack={}",
                    kind,
                    escape_text(id),
                    field_diffs.len(),
                    field_diffs_total,
                    u8::from(*field_diffs_truncated),
                    escape_text(a.pack_id.as_deref().unwrap_or("-")),
                    escape_text(b.pack_id.as_deref().unwrap_or("-")),
                );
                for diff in field_diffs {
                    let before = diff
                        .before
                        .as_ref()
                        .map_or_else(|| "-".to_string(), value_text);
                    let after = diff
                        .after
                        .as_ref()
                        .map_or_else(|| "-".to_string(), value_text);
                    println!(
                        "CONTENT_COMPARE_FIELD kind={} id={} path={} op={} before={} after={}",
                        kind,
                        escape_text(id),
                        escape_text(&diff.path),
                        diff.operation,
                        before,
                        after
                    );
                }
            }
        }
    }

    let total = report.total_changes();
    let listed = report.entries.len();
    let omitted = total.saturating_sub(listed);
    if omitted > 0 {
        println!(
            "CONTENT_COMPARE_TRUNCATED omitted={omitted} listed={listed} limit={MAX_DIFF_ENTRIES}"
        );
    }
    println!(
        "CONTENT_COMPARE status=ok a_source={} b_source={} a_packs={} b_packs={} a_definitions={} b_definitions={} a_checksum={} b_checksum={} added={} removed={} changed={} total_changes={} listed={} omitted={} truncated={} field_diffs={} field_diffs_listed={} field_diffs_truncated={} identical={}",
        report.a.source,
        report.b.source,
        report.a.packs,
        report.b.packs,
        report.a.definitions,
        report.b.definitions,
        report.a.checksum,
        report.b.checksum,
        report.added,
        report.removed,
        report.changed,
        total,
        listed,
        omitted,
        u8::from(omitted > 0),
        report.field_diffs,
        report.field_diffs_listed,
        u8::from(report.field_diffs_truncated),
        u8::from(total == 0)
    );
}

fn print_side(label: &str, side: &SideReport) {
    println!(
        "CONTENT_COMPARE_SIDE side={} source={} packs={} order={} definitions={} checksum={}",
        label,
        side.source,
        side.packs,
        side.order
            .iter()
            .map(|id| escape_text(id))
            .collect::<Vec<_>>()
            .join(","),
        side.definitions,
        side.checksum
    );
    for identity in &side.pack_identities {
        println!(
            "CONTENT_COMPARE_IDENTITY side={} id={} version={} namespace={}",
            label,
            escape_text(&identity.id),
            escape_text(&identity.version),
            escape_text(&identity.namespace)
        );
    }
}

fn value_text(value: &Value) -> String {
    serde_json::to_string(value).expect("bounded authored value serializes")
}

fn one_line(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut last_space = false;
    for ch in text.chars() {
        let is_space = ch.is_whitespace() || ch.is_control();
        if is_space {
            if !last_space {
                out.push(' ');
                last_space = true;
            }
        } else {
            out.push(ch);
            last_space = false;
        }
    }
    out.trim().to_string()
}

fn bounded(text: &str, max_chars: usize) -> String {
    if text.chars().count() <= max_chars {
        return text.to_string();
    }
    let mut out: String = text.chars().take(max_chars.saturating_sub(3)).collect();
    out.push_str("...");
    out
}

fn escape_text(text: &str) -> String {
    use std::fmt::Write as _;

    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            other if other.is_control() => {
                let _ = write!(out, "\\u{{{:x}}}", other as u32);
            }
            other => out.push(other),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_positional_explicit_and_mixed_side_forms() {
        let request = parse_args(&["a".to_string(), "b".to_string(), "--json".to_string()])
            .expect("two positionals");
        assert_eq!(request.a, SourceSpec::Auto(PathBuf::from("a")));
        assert_eq!(request.b, SourceSpec::Auto(PathBuf::from("b")));
        assert!(request.json);

        let explicit = parse_args(&[
            "--a-root=roots/a".to_string(),
            "--b-pack-dir".to_string(),
            "packs/b".to_string(),
        ])
        .expect("explicit forms");
        assert_eq!(explicit.a, SourceSpec::Root(PathBuf::from("roots/a")));
        assert_eq!(explicit.b, SourceSpec::PackDir(PathBuf::from("packs/b")));

        let mixed = parse_args(&[
            "--a-base".to_string(),
            "content/base".to_string(),
            "content/mods".to_string(),
        ])
        .expect("one explicit side plus one positional");
        assert_eq!(mixed.a, SourceSpec::Base(PathBuf::from("content/base")));
        assert_eq!(mixed.b, SourceSpec::Auto(PathBuf::from("content/mods")));

        let side = parse_args(&[
            "--a".to_string(),
            "one".to_string(),
            "--b".to_string(),
            "two".to_string(),
        ])
        .expect("auto side flags");
        assert_eq!(side.a, SourceSpec::Auto(PathBuf::from("one")));
        assert_eq!(side.b, SourceSpec::Auto(PathBuf::from("two")));

        let help = parse_args(&["--help".to_string()]).expect("help");
        assert!(help.help);
    }

    #[test]
    fn rejects_missing_duplicate_and_unknown_arguments() {
        assert!(parse_args(&[])
            .expect_err("missing both")
            .contains("missing content source for a"));
        assert!(parse_args(&["one".to_string()])
            .expect_err("missing b")
            .contains("missing content source for b"));
        assert!(
            parse_args(&["a".to_string(), "b".to_string(), "c".to_string()])
                .expect_err("too many")
                .contains("expected 2 content sources")
        );
        assert!(parse_args(&[
            "--a-root".to_string(),
            "a".to_string(),
            "b".to_string(),
            "c".to_string()
        ])
        .expect_err("too many with explicit")
        .contains("expected 2 content sources"));
        assert!(parse_args(&[
            "--a-root".to_string(),
            "root".to_string(),
            "--a-pack-dir".to_string(),
            "pack".to_string()
        ])
        .expect_err("duplicate side")
        .contains("specified more than once"));
        assert!(
            parse_args(&["a".to_string(), "b".to_string(), "--bogus".to_string()])
                .expect_err("unknown option")
                .contains("unknown option")
        );
        assert!(
            parse_args(&["a".to_string(), "b".to_string(), "--json=1".to_string()])
                .expect_err("json value")
                .contains("does not take a value")
        );
        assert!(parse_args(&["--a".to_string()])
            .expect_err("missing value")
            .contains("needs a value"));
        assert!(parse_args(&["--a-root=".to_string()])
            .expect_err("empty value")
            .contains("non-empty value"));
        assert!(parse_args(&["--help=1".to_string()])
            .expect_err("help value")
            .contains("does not take a value"));
    }

    #[test]
    fn nested_diff_is_deterministic_and_reversible() {
        let before = json!({
            "id": "test:thing",
            "cost": 1.0,
            "tags": ["a", "b"],
            "materials": [{"material": "test:wood", "quantity": 2}],
            "nested": {"keep": 1, "drop": 2},
        });
        let after = json!({
            "id": "test:thing",
            "cost": 1.5,
            "tags": ["a", "c", "d"],
            "materials": [{"material": "test:wood", "quantity": 3}],
            "nested": {"keep": 1, "add": 4},
        });
        let forward = diff_values_bounded(&before, &after, 32, 1024);
        let reverse = diff_values_bounded(&after, &before, 32, 1024);
        assert!(!forward.truncated);
        assert_eq!(forward.total, reverse.total);
        let forward_paths: Vec<(&str, &str)> = forward
            .diffs
            .iter()
            .map(|diff| (diff.path.as_str(), diff.operation))
            .collect();
        assert_eq!(
            forward_paths,
            vec![
                ("cost", "changed"),
                ("materials[0].quantity", "changed"),
                ("nested.add", "added"),
                ("nested.drop", "removed"),
                ("tags[1]", "changed"),
                ("tags[2]", "added"),
            ]
        );
        assert_eq!(forward.diffs[0].before, Some(json!(1.0)));
        assert_eq!(forward.diffs[0].after, Some(json!(1.5)));
        assert_eq!(forward.diffs[2].before, None);
        assert_eq!(forward.diffs[2].after, Some(json!(4)));
        assert_eq!(reverse.diffs[1].before, Some(json!(3)));
        assert_eq!(reverse.diffs[1].after, Some(json!(2)));
        assert_eq!(
            forward,
            diff_values_bounded(&before, &after, 32, 1024),
            "same input yields identical diff"
        );
    }

    #[test]
    fn array_length_differences_report_added_and_removed_entries() {
        let scan = diff_values_bounded(
            &json!({"items": [1, 2, 3]}),
            &json!({"items": [1, 9]}),
            32,
            1024,
        );
        let paths: Vec<(&str, &str)> = scan
            .diffs
            .iter()
            .map(|diff| (diff.path.as_str(), diff.operation))
            .collect();
        assert_eq!(
            paths,
            vec![("items[1]", "changed"), ("items[2]", "removed")]
        );
    }

    #[test]
    fn diff_and_value_bounds_are_reported() {
        let before_tags: Vec<Value> = (0..50)
            .map(|index| json!(format!("before_{index:02}")))
            .collect();
        let after_tags: Vec<Value> = (0..51)
            .map(|index| json!(format!("after_{index:02}")))
            .collect();
        let scan = diff_values_bounded(
            &json!({"tags": before_tags}),
            &json!({"tags": after_tags}),
            32,
            1024,
        );
        assert_eq!(scan.diffs.len(), 32);
        assert_eq!(scan.total, 51);
        assert!(scan.truncated);

        let capped = diff_values_bounded(
            &json!({"tags": [0, 1, 2, 3, 4]}),
            &json!({"tags": [9, 9, 9, 9, 9]}),
            2,
            3,
        );
        assert_eq!(capped.diffs.len(), 2);
        assert_eq!(capped.total, 3);
        assert!(capped.truncated);

        let long = "a".repeat(500);
        let bounded_text = bound_value(&json!(long), 0);
        let text = bounded_text.as_str().expect("bounded string");
        assert_eq!(text.chars().count(), MAX_VALUE_STRING_CHARS);
        assert!(text.ends_with("..."));

        let array: Vec<Value> = (0..(MAX_VALUE_ARRAY_ITEMS + 8))
            .map(|index| json!(index))
            .collect();
        let bounded_array = bound_value(&json!(array), 0);
        let items = bounded_array.as_array().expect("array stays array");
        assert_eq!(items.len(), MAX_VALUE_ARRAY_ITEMS + 1);
        assert!(items[MAX_VALUE_ARRAY_ITEMS]
            .as_str()
            .expect("marker")
            .contains("8 omitted"));
    }

    #[test]
    fn diagnostics_and_text_escaping_are_control_safe() {
        let text = one_line("line one\nline two\tline three\r\n\u{1b}[31m");
        assert_eq!(text, "line one line two line three [31m");
        assert_eq!(escape_text("a\nb\tc\\d"), "a\\nb\\tc\\\\d");
        let long = "x".repeat(600);
        let bounded_text = bounded(&long, 16);
        assert_eq!(bounded_text.chars().count(), 16);
        assert!(bounded_text.ends_with("..."));
    }
}
