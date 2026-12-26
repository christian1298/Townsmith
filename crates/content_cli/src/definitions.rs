//! Read-only structured content definitions for `townsmith-content`.
//!
//! `townsmith-content definitions` loads one content source and prints every
//! resolved definition (or a filtered subset) through the same shared core
//! helpers the server and Godot bridge use for `content_definition`:
//! [`RuntimeContent::definition_value`], [`RuntimeContent::definition_name_key`],
//! [`RuntimeContent::definition_counts`], [`RuntimeContent::documents_checksum`],
//! and [`core_city::content_loader`] / [`core_city::content_merge`] for
//! loading. It never parses documents itself, never touches a world or save,
//! and never writes to disk.
//!
//! # Sources
//!
//! The positional `<dir>` is auto-detected, matching `save inspect
//! --content-dir`:
//!
//! - a base content directory (canonical document files directly in `dir`,
//!   such as `content/base`) becomes the base layer;
//! - a single pack directory (`mod.json` or one `*.mod.json`, such as
//!   `content/mods/copper-age`) is one live pack;
//! - a pack root (subdirectories with manifests, such as `content/mods` or
//!   `examples/mod`) is discovered, ordered, merged, and built as one live
//!   layer.
//!
//! `--root DIR` forces pack-root discovery and `--pack-dir DIR` forces one
//! pack directory.
//!
//! # Output
//!
//! Entries are sorted by kind in [`DEFINITION_KINDS`] order and then by ID.
//! Each entry carries the bridge/server detail fields: `kind`, `id`, `name`
//! (the localization key), `source` (`"base"` or `"live"`), `pack_id`,
//! `pack_version`, and the full `definition` object. `--json` emits exactly one
//! compact strict-JSON object; output is bounded to [`MAX_DEFINITIONS`] entries
//! with `matched`, `returned`, `omitted`, `truncated`, and `limit` reported.
//! Failures are deterministic, exit 2, carry a stable code, and are reported
//! on stderr (with one JSON error object on stdout when `--json` is set).

use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use core_city::content_docs::{ContentDocuments, DocumentError};
use core_city::content_loader::{discover_packs, ContentPack, LoadError};
use core_city::content_merge::{merge_content_documents, MergeError};
use core_city::runtime_content::{
    is_definition_kind, RuntimeContent, RuntimeContentError, DEFINITION_KINDS,
};
use serde_json::{json, Value};

use crate::counts_json;

/// Maximum number of definition entries emitted by one invocation.
pub const MAX_DEFINITIONS: usize = 4096;

/// Maximum characters kept in one diagnostic message.
const MAX_DIAGNOSTIC_CHARS: usize = 512;

const USAGE: &str = "usage: townsmith-content definitions <dir> [--kind KIND] [--id ID] [--pack ID] [--namespace NS] [--json]
       townsmith-content definitions --root DIR [filters] [--json]
       townsmith-content definitions --pack-dir DIR [filters] [--json]

Load one content source and print deterministic structured definitions.
<dir> is auto-detected as a base content directory (content/base), a single
pack directory (content/mods/copper-age), or a mods root (content/mods).
--root forces pack-root discovery; --pack-dir forces one pack directory.

Filters:
  --kind KIND       materials | props | rooms | recipes | buildings | tech
  --id ID           exact namespaced content id, e.g. copper:smelter_house
  --pack ID         defining pack id or ID namespace (base for base content)
  --namespace NS    ID namespace (the prefix before ':')
  --json            emit one compact strict-JSON object

Default text output prints one DEFINITION line per entry followed by a
CONTENT_DEFINITIONS summary. Output is read-only and capped at 4096 entries.";

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum SourceSpec {
    Auto(PathBuf),
    Root(PathBuf),
    PackDir(PathBuf),
    Base(PathBuf),
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct Filters {
    kind: Option<String>,
    id: Option<String>,
    pack: Option<String>,
    namespace: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct Request {
    source: SourceSpec,
    filters: Filters,
    json: bool,
    help: bool,
}

#[derive(Debug)]
pub(crate) struct DefinitionsError {
    pub(crate) code: &'static str,
    pub(crate) message: String,
}

impl DefinitionsError {
    pub(crate) fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    fn from_load(error: LoadError) -> Self {
        Self::new(error.code(), error.to_string())
    }

    fn from_merge(error: MergeError) -> Self {
        Self::new(error.code(), error.to_string())
    }

    fn from_document(error: DocumentError) -> Self {
        Self::new(error.code(), error.to_string())
    }

    fn from_runtime(error: RuntimeContentError) -> Self {
        let code = match &error {
            RuntimeContentError::InvalidDocuments(document) => document.code(),
            other => other.code(),
        };
        Self::new(code, error.to_string())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DetectedSource {
    Base,
    Pack,
    Root,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct PackIdentity {
    pub(crate) id: String,
    pub(crate) version: String,
    pub(crate) namespace: String,
}

#[derive(Debug)]
pub(crate) struct LoadedContent {
    pub(crate) runtime: RuntimeContent,
    pub(crate) packs: usize,
    pub(crate) order: Vec<String>,
    pub(crate) versions: BTreeMap<String, String>,
    pub(crate) provenance: BTreeMap<String, String>,
    pub(crate) pack_identities: Vec<PackIdentity>,
    /// Entry provenance source: `"base"` or `"live"`.
    pub(crate) source: &'static str,
    /// Detected source shape: `"base"`, `"pack"`, or `"root"`.
    pub(crate) shape: &'static str,
}

#[derive(Debug, Clone)]
pub(crate) struct DefinitionEntry {
    pub(crate) kind: &'static str,
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) source: &'static str,
    pub(crate) pack_id: Option<String>,
    pub(crate) pack_version: Option<String>,
    pub(crate) definition: Value,
}

impl DefinitionEntry {
    fn to_json(&self) -> Value {
        json!({
            "kind": self.kind,
            "id": self.id,
            "name": self.name,
            "source": self.source,
            "pack_id": self.pack_id,
            "pack_version": self.pack_version,
            "definition": self.definition,
        })
    }
}

struct Collected {
    entries: Vec<DefinitionEntry>,
    matched: usize,
    omitted: usize,
}

/// Entry point for the `definitions` subcommand.
pub fn run(args: &[String]) -> Result<(), u8> {
    let request = match parse_args(args) {
        Ok(request) => request,
        Err(message) => return usage_error(&message),
    };
    if request.help {
        println!("{USAGE}");
        return Ok(());
    }
    if let Some(kind) = &request.filters.kind {
        if !is_definition_kind(kind) {
            return report_error(
                DefinitionsError::new(
                    "content.definition_kind",
                    format!(
                        "unknown kind `{kind}`; expected one of: {}",
                        DEFINITION_KINDS.join(", ")
                    ),
                ),
                request.json,
            );
        }
    }

    let loaded = match load_content(&request.source) {
        Ok(loaded) => loaded,
        Err(error) => return report_error(error, request.json),
    };
    let collected = collect_entries(&loaded, &request.filters, MAX_DEFINITIONS);
    let counts = loaded.runtime.definition_counts();
    let checksum = loaded.runtime.documents_checksum();

    if request.json {
        let entries: Vec<Value> = collected
            .entries
            .iter()
            .map(DefinitionEntry::to_json)
            .collect();
        let value = json!({
            "status": "ok",
            "packs": loaded.packs,
            "order": loaded.order,
            "definitions": counts.total(),
            "matched": collected.matched,
            "returned": collected.entries.len(),
            "omitted": collected.omitted,
            "truncated": collected.omitted > 0,
            "limit": MAX_DEFINITIONS,
            "checksum": checksum,
            "kinds": counts_json(counts),
            "filters": {
                "kind": request.filters.kind,
                "id": request.filters.id,
                "pack": request.filters.pack,
                "namespace": request.filters.namespace,
            },
            "entries": entries,
        });
        println!(
            "{}",
            serde_json::to_string(&value).expect("definitions JSON serializes")
        );
    } else {
        for entry in &collected.entries {
            let definition = serde_json::to_string(&entry.definition)
                .expect("a resolved definition serializes to JSON");
            println!(
                "DEFINITION kind={} id={} name={} source={} pack={} version={} definition={}",
                entry.kind,
                entry.id,
                entry.name,
                entry.source,
                entry.pack_id.as_deref().unwrap_or("-"),
                entry.pack_version.as_deref().unwrap_or("-"),
                definition
            );
        }
        println!(
            "CONTENT_DEFINITIONS status=ok packs={} order={} definitions={} matched={} returned={} omitted={} materials={} props={} rooms={} recipes={} buildings={} tech={} checksum={}",
            loaded.packs,
            loaded.order.join(","),
            counts.total(),
            collected.matched,
            collected.entries.len(),
            collected.omitted,
            counts.materials,
            counts.props,
            counts.rooms,
            counts.recipes,
            counts.buildings,
            counts.tech,
            checksum
        );
    }
    Ok(())
}

fn parse_args(args: &[String]) -> Result<Request, String> {
    let mut source: Option<SourceSpec> = None;
    let mut filters = Filters::default();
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
            "--kind" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_once(&mut filters.kind, value, "--kind")?;
            }
            "--id" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_once(&mut filters.id, value, "--id")?;
            }
            "--pack" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_once(&mut filters.pack, value, "--pack")?;
            }
            "--namespace" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_once(&mut filters.namespace, value, "--namespace")?;
            }
            "--root" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_source(&mut source, SourceSpec::Root(PathBuf::from(value)))?;
            }
            "--pack-dir" => {
                let value = option_value(name, inline_value, &mut iter)?;
                set_source(&mut source, SourceSpec::PackDir(PathBuf::from(value)))?;
            }
            other if other.starts_with('-') && other.len() > 1 => {
                return Err(format!("unknown option `{other}`"));
            }
            other => {
                if inline_value.is_some() {
                    return Err(format!("unexpected value for `{other}`"));
                }
                set_source(&mut source, SourceSpec::Auto(PathBuf::from(other)))?;
            }
        }
    }
    if help {
        return Ok(Request {
            source: source.unwrap_or_else(|| SourceSpec::Auto(PathBuf::new())),
            filters,
            json,
            help,
        });
    }
    let Some(source) = source else {
        return Err("missing content directory".to_string());
    };
    Ok(Request {
        source,
        filters,
        json,
        help,
    })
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

fn set_once(slot: &mut Option<String>, value: String, option: &str) -> Result<(), String> {
    if slot.is_some() {
        return Err(format!("{option} specified more than once"));
    }
    *slot = Some(value);
    Ok(())
}

fn set_source(slot: &mut Option<SourceSpec>, source: SourceSpec) -> Result<(), String> {
    if slot.is_some() {
        return Err("expected 1 content path (positional, --root, or --pack-dir)".to_string());
    }
    *slot = Some(source);
    Ok(())
}

fn usage_error(message: &str) -> Result<(), u8> {
    eprintln!(
        "CONTENT_CLI status=error code=usage message={}",
        bounded(&one_line(message), 240)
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
        "CONTENT_DEFINITIONS status=error code={} message={message}",
        error.code
    );
    Err(2)
}

pub(crate) fn load_content(source: &SourceSpec) -> Result<LoadedContent, DefinitionsError> {
    match source {
        SourceSpec::Auto(path) => {
            check_directory(path)?;
            match detect_source(path)? {
                DetectedSource::Base => load_base_dir(path),
                DetectedSource::Pack => load_pack_dir(path),
                DetectedSource::Root => load_root(path),
            }
        }
        SourceSpec::Root(path) => {
            check_directory(path)?;
            load_root(path)
        }
        SourceSpec::PackDir(path) => {
            check_directory(path)?;
            load_pack_dir(path)
        }
        SourceSpec::Base(path) => {
            check_directory(path)?;
            load_base_dir(path)
        }
    }
}

fn check_directory(path: &Path) -> Result<(), DefinitionsError> {
    let metadata = fs::metadata(path).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            DefinitionsError::new(
                "content.directory_missing",
                format!("content directory not found: {}", path.display()),
            )
        } else {
            DefinitionsError::new(
                "content.io",
                format!("cannot read content directory {}: {source}", path.display()),
            )
        }
    })?;
    if !metadata.is_dir() {
        return Err(DefinitionsError::new(
            "content.not_a_directory",
            format!("content path is not a directory: {}", path.display()),
        ));
    }
    Ok(())
}

fn detect_source(path: &Path) -> Result<DetectedSource, DefinitionsError> {
    if is_file(&path.join("mod.json"))? {
        return Ok(DetectedSource::Pack);
    }
    if has_pack_child_dir(path)? {
        return Ok(DetectedSource::Root);
    }
    if count_direct_named_manifests(path)? > 0 {
        // Let ContentPack::from_dir reject an ambiguous pair deterministically.
        return Ok(DetectedSource::Pack);
    }
    if has_document_file(path) {
        return Ok(DetectedSource::Base);
    }
    Ok(DetectedSource::Root)
}

fn is_file(path: &Path) -> Result<bool, DefinitionsError> {
    match fs::metadata(path) {
        Ok(metadata) => Ok(metadata.is_file()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(DefinitionsError::new(
            "content.io",
            format!("cannot inspect {}: {error}", path.display()),
        )),
    }
}

fn count_direct_named_manifests(path: &Path) -> Result<usize, DefinitionsError> {
    let entries = fs::read_dir(path).map_err(|error| {
        DefinitionsError::new(
            "content.io",
            format!("cannot read content directory {}: {error}", path.display()),
        )
    })?;
    let mut count = 0;
    for entry in entries {
        let entry = entry.map_err(|error| {
            DefinitionsError::new(
                "content.io",
                format!("cannot read content directory {}: {error}", path.display()),
            )
        })?;
        let child = entry.path();
        if child
            .file_name()
            .and_then(|name| name.to_str())
            .is_some_and(|name| name.ends_with(".mod.json"))
            && is_file(&child)?
        {
            count += 1;
        }
    }
    Ok(count)
}

fn has_pack_child_dir(path: &Path) -> Result<bool, DefinitionsError> {
    let entries = fs::read_dir(path).map_err(|error| {
        DefinitionsError::new(
            "content.io",
            format!("cannot read content directory {}: {error}", path.display()),
        )
    })?;
    let mut children = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|error| {
            DefinitionsError::new(
                "content.io",
                format!("cannot read content directory {}: {error}", path.display()),
            )
        })?;
        let child = entry.path();
        let metadata = fs::metadata(&child).map_err(|error| {
            DefinitionsError::new(
                "content.io",
                format!("cannot inspect {}: {error}", child.display()),
            )
        })?;
        if metadata.is_dir() {
            children.push(child);
        }
    }
    children.sort();
    for child in children {
        if dir_has_manifest(&child)? {
            return Ok(true);
        }
    }
    Ok(false)
}

fn dir_has_manifest(dir: &Path) -> Result<bool, DefinitionsError> {
    if is_file(&dir.join("mod.json"))? {
        return Ok(true);
    }
    let entries = fs::read_dir(dir).map_err(|error| {
        DefinitionsError::new(
            "content.io",
            format!("cannot read pack directory {}: {error}", dir.display()),
        )
    })?;
    for entry in entries {
        let entry = entry.map_err(|error| {
            DefinitionsError::new(
                "content.io",
                format!("cannot read pack directory {}: {error}", dir.display()),
            )
        })?;
        let child = entry.path();
        if child
            .file_name()
            .and_then(|name| name.to_str())
            .is_some_and(|name| name.ends_with(".mod.json"))
            && is_file(&child)?
        {
            return Ok(true);
        }
    }
    Ok(false)
}

fn has_document_file(path: &Path) -> bool {
    [
        "materials.json",
        "props.json",
        "rooms.json",
        "recipes.json",
        "buildings.json",
        "tech.json",
    ]
    .into_iter()
    .any(|name| path.join(name).is_file())
}

fn load_base_dir(path: &Path) -> Result<LoadedContent, DefinitionsError> {
    let documents =
        ContentDocuments::from_pack_dir(path).map_err(DefinitionsError::from_document)?;
    let runtime =
        RuntimeContent::build(&documents, None).map_err(DefinitionsError::from_runtime)?;
    Ok(LoadedContent {
        runtime,
        packs: 0,
        order: Vec::new(),
        versions: BTreeMap::new(),
        provenance: BTreeMap::new(),
        pack_identities: Vec::new(),
        source: "base",
        shape: "base",
    })
}

fn load_pack_dir(path: &Path) -> Result<LoadedContent, DefinitionsError> {
    let pack = ContentPack::from_dir(path).map_err(DefinitionsError::from_load)?;
    let merged = merge_content_documents(std::slice::from_ref(&pack))
        .map_err(DefinitionsError::from_merge)?;
    build_merged(vec![pack], merged, "pack")
}

fn load_root(path: &Path) -> Result<LoadedContent, DefinitionsError> {
    let packs = discover_packs(path).map_err(DefinitionsError::from_load)?;
    let merged = merge_content_documents(&packs).map_err(DefinitionsError::from_merge)?;
    build_merged(packs, merged, "root")
}

fn build_merged(
    packs: Vec<ContentPack>,
    merged: core_city::content_merge::MergedDocuments,
    shape: &'static str,
) -> Result<LoadedContent, DefinitionsError> {
    let documents = merged.content_documents();
    let order = merged.order;
    let provenance = merged.sources;
    let versions: BTreeMap<String, String> = packs
        .iter()
        .map(|pack| (pack.id.clone(), pack.version.clone()))
        .collect();
    let identities: BTreeMap<String, PackIdentity> = packs
        .iter()
        .map(|pack| {
            (
                pack.id.clone(),
                PackIdentity {
                    id: pack.id.clone(),
                    version: pack.version.clone(),
                    namespace: pack.namespace.clone(),
                },
            )
        })
        .collect();
    let mut ordered_identities = Vec::with_capacity(identities.len());
    for id in &order {
        if let Some(identity) = identities.get(id) {
            ordered_identities.push(identity.clone());
        }
    }
    for (id, identity) in &identities {
        if !order.contains(id) {
            ordered_identities.push(identity.clone());
        }
    }
    let runtime = RuntimeContent::build(&ContentDocuments::empty(), Some(&documents))
        .map_err(DefinitionsError::from_runtime)?;
    Ok(LoadedContent {
        runtime,
        packs: packs.len(),
        order,
        versions,
        provenance,
        pack_identities: ordered_identities,
        source: "live",
        shape,
    })
}

/// Every resolved definition, sorted canonically by kind then ID.
///
/// Unlike [`collect_entries`] this has no filter or output cap: `compare`
/// needs the complete definition set on both sides before applying its own
/// diff bounds.
pub(crate) fn all_entries(loaded: &LoadedContent) -> Vec<DefinitionEntry> {
    let documents = loaded.runtime.content_documents();
    let mut entries = Vec::new();
    for kind in DEFINITION_KINDS {
        let mut ids = kind_ids(&documents, kind);
        ids.sort_unstable();
        for id in ids {
            let pack_id = loaded
                .provenance
                .get(&format!("{}:{}", singular_kind(kind), id))
                .cloned();
            let Some(name) = loaded.runtime.definition_name_key(kind, id) else {
                continue;
            };
            let Some(definition) = loaded.runtime.definition_value(kind, id) else {
                continue;
            };
            let pack_version = pack_id
                .as_ref()
                .and_then(|pack| loaded.versions.get(pack))
                .cloned();
            entries.push(DefinitionEntry {
                kind,
                id: id.to_string(),
                name: name.to_string(),
                source: loaded.source,
                pack_id,
                pack_version,
                definition,
            });
        }
    }
    entries
}

fn collect_entries(loaded: &LoadedContent, filters: &Filters, limit: usize) -> Collected {
    let documents = loaded.runtime.content_documents();
    let mut entries = Vec::new();
    let mut matched = 0usize;
    let mut omitted = 0usize;

    for kind in DEFINITION_KINDS {
        if filters.kind.as_deref().is_some_and(|wanted| wanted != kind) {
            continue;
        }
        let mut ids = kind_ids(&documents, kind);
        ids.sort_unstable();
        for id in ids {
            if filters.id.as_deref().is_some_and(|wanted| wanted != id) {
                continue;
            }
            let namespace = id_namespace(id);
            if filters
                .namespace
                .as_deref()
                .is_some_and(|wanted| wanted != namespace)
            {
                continue;
            }
            let pack_id = loaded
                .provenance
                .get(&format!("{}:{}", singular_kind(kind), id))
                .cloned();
            if filters
                .pack
                .as_deref()
                .is_some_and(|wanted| pack_id.as_deref() != Some(wanted) && wanted != namespace)
            {
                continue;
            }
            matched += 1;
            if entries.len() >= limit {
                omitted += 1;
                continue;
            }
            let Some(name) = loaded.runtime.definition_name_key(kind, id) else {
                continue;
            };
            let Some(definition) = loaded.runtime.definition_value(kind, id) else {
                continue;
            };
            let pack_version = pack_id
                .as_ref()
                .and_then(|pack| loaded.versions.get(pack))
                .cloned();
            entries.push(DefinitionEntry {
                kind,
                id: id.to_string(),
                name: name.to_string(),
                source: loaded.source,
                pack_id,
                pack_version,
                definition,
            });
        }
    }

    Collected {
        entries,
        matched,
        omitted,
    }
}

fn kind_ids<'a>(documents: &'a ContentDocuments, kind: &str) -> Vec<&'a str> {
    match kind {
        "materials" => documents
            .materials
            .materials
            .iter()
            .map(|definition| definition.id.as_str())
            .collect(),
        "props" => documents
            .props
            .props
            .iter()
            .map(|definition| definition.id.as_str())
            .collect(),
        "rooms" => documents
            .rooms
            .rooms
            .iter()
            .map(|definition| definition.id.as_str())
            .collect(),
        "recipes" => documents
            .recipes
            .recipes
            .iter()
            .map(|definition| definition.id.as_str())
            .collect(),
        "buildings" => documents
            .buildings
            .buildings
            .iter()
            .map(|definition| definition.id.as_str())
            .collect(),
        "tech" => documents
            .tech
            .tech
            .iter()
            .map(|definition| definition.id.as_str())
            .collect(),
        _ => Vec::new(),
    }
}

pub(crate) fn singular_kind(kind: &str) -> &str {
    match kind {
        "materials" => "material",
        "props" => "prop",
        "rooms" => "room",
        "recipes" => "recipe",
        "buildings" => "building",
        "tech" => "tech",
        other => other,
    }
}

fn id_namespace(id: &str) -> &str {
    id.split_once(':').map_or(id, |(namespace, _)| namespace)
}

fn one_line(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut last_space = false;
    for ch in text.chars() {
        let replacement = matches!(ch, '\n' | '\r' | '\t');
        if replacement {
            if !last_space {
                out.push(' ');
                last_space = true;
            }
        } else {
            out.push(ch);
            last_space = ch == ' ';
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

#[cfg(test)]
mod tests {
    use super::*;

    fn repo_path(relative: &str) -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../..")
            .join(relative)
    }

    #[test]
    fn parses_filters_and_source_forms() {
        let request = parse_args(&[
            "content/mods".to_string(),
            "--kind=recipes".to_string(),
            "--id".to_string(),
            "copper:smelt_copper_ingot".to_string(),
            "--pack".to_string(),
            "copper:age".to_string(),
            "--namespace=copper".to_string(),
            "--json".to_string(),
        ])
        .expect("valid arguments");
        assert_eq!(
            request.source,
            SourceSpec::Auto(PathBuf::from("content/mods"))
        );
        assert_eq!(request.filters.kind.as_deref(), Some("recipes"));
        assert_eq!(
            request.filters.id.as_deref(),
            Some("copper:smelt_copper_ingot")
        );
        assert_eq!(request.filters.pack.as_deref(), Some("copper:age"));
        assert_eq!(request.filters.namespace.as_deref(), Some("copper"));
        assert!(request.json);
        assert!(!request.help);

        let root =
            parse_args(&["--root".to_string(), "content/mods".to_string()]).expect("root form");
        assert_eq!(root.source, SourceSpec::Root(PathBuf::from("content/mods")));
        let pack =
            parse_args(&["--pack-dir=content/mods/copper-age".to_string()]).expect("pack-dir form");
        assert_eq!(
            pack.source,
            SourceSpec::PackDir(PathBuf::from("content/mods/copper-age"))
        );
    }

    #[test]
    fn rejects_duplicate_and_unknown_arguments() {
        assert!(parse_args(&[])
            .expect_err("missing source")
            .contains("missing"));
        assert!(parse_args(&["--bogus".to_string()])
            .expect_err("unknown option")
            .contains("unknown option"));
        assert!(parse_args(&[
            "content/mods".to_string(),
            "--kind".to_string(),
            "materials".to_string(),
            "--kind".to_string(),
            "props".to_string(),
        ])
        .expect_err("duplicate kind")
        .contains("more than once"));
        assert!(parse_args(&[
            "content/mods".to_string(),
            "--root".to_string(),
            "other".to_string(),
        ])
        .expect_err("two sources")
        .contains("expected 1 content path"));
        assert!(parse_args(&["--json=1".to_string()])
            .expect_err("json value")
            .contains("does not take a value"));
    }

    #[test]
    fn known_kind_helpers_cover_all_six_and_reject_unknown() {
        for kind in DEFINITION_KINDS {
            assert!(is_definition_kind(kind), "{kind}");
        }
        assert!(!is_definition_kind("material"));
        assert!(!is_definition_kind("unknown"));
    }

    #[test]
    fn collect_entries_is_sorted_filtered_and_bounded() {
        let loaded = load_content(&SourceSpec::Root(repo_path("content/mods")))
            .expect("committed packs load");
        let all = collect_entries(&loaded, &Filters::default(), MAX_DEFINITIONS);
        assert_eq!(all.matched, 19);
        assert_eq!(all.entries.len(), 19);
        assert_eq!(all.omitted, 0);
        let kinds: Vec<&str> = all.entries.iter().map(|entry| entry.kind).collect();
        assert_eq!(
            kinds,
            vec![
                "materials",
                "materials",
                "materials",
                "materials",
                "materials",
                "materials",
                "props",
                "props",
                "props",
                "props",
                "props",
                "props",
                "rooms",
                "rooms",
                "rooms",
                "rooms",
                "recipes",
                "buildings",
                "tech",
            ]
        );

        let bounded = collect_entries(&loaded, &Filters::default(), 2);
        assert_eq!(bounded.matched, 19);
        assert_eq!(bounded.entries.len(), 2);
        assert_eq!(bounded.omitted, 17);

        let filters = Filters {
            kind: Some("recipes".to_string()),
            ..Filters::default()
        };
        let recipes = collect_entries(&loaded, &filters, MAX_DEFINITIONS);
        assert_eq!(recipes.matched, 1);
        assert_eq!(recipes.entries[0].id, "copper:smelt_copper_ingot");
        assert_eq!(recipes.entries[0].source, "live");
        assert_eq!(recipes.entries[0].pack_id.as_deref(), Some("copper:age"));
        assert_eq!(recipes.entries[0].pack_version.as_deref(), Some("0.1.0"));
        assert_eq!(recipes.entries[0].name, "content.recipe.smelt_copper_ingot");
    }

    #[test]
    fn pack_filter_matches_pack_id_or_namespace() {
        let loaded = load_content(&SourceSpec::Root(repo_path("content/mods")))
            .expect("committed packs load");
        let by_id = collect_entries(
            &loaded,
            &Filters {
                pack: Some("example:copper_age".to_string()),
                ..Filters::default()
            },
            MAX_DEFINITIONS,
        );
        assert_eq!(by_id.matched, 8);
        assert!(by_id
            .entries
            .iter()
            .all(|entry| entry.pack_id.as_deref() == Some("example:copper_age")));

        let by_namespace = collect_entries(
            &loaded,
            &Filters {
                pack: Some("copper".to_string()),
                ..Filters::default()
            },
            MAX_DEFINITIONS,
        );
        assert_eq!(by_namespace.matched, 11);
        assert!(by_namespace
            .entries
            .iter()
            .all(|entry| entry.id.starts_with("copper:")));
    }

    #[test]
    fn base_directory_marks_entries_as_base_and_has_no_pack() {
        let loaded = load_content(&SourceSpec::Auto(repo_path("content/base")))
            .expect("base directory loads");
        assert_eq!(loaded.source, "base");
        assert_eq!(loaded.packs, 0);
        assert!(loaded.order.is_empty());
        let collected = collect_entries(&loaded, &Filters::default(), MAX_DEFINITIONS);
        assert_eq!(collected.matched, 23);
        assert!(collected.entries.iter().all(|entry| entry.source == "base"
            && entry.pack_id.is_none()
            && entry.pack_version.is_none()));
        assert_eq!(
            collected.entries.first().map(|entry| entry.kind),
            Some("materials")
        );
    }

    #[test]
    fn diagnostics_are_single_line_and_bounded() {
        let text = one_line("line one\nline two\tline three\r\n");
        assert_eq!(text, "line one line two line three");
        let long = "x".repeat(600);
        let bounded_text = bounded(&long, 16);
        assert_eq!(bounded_text.chars().count(), 16);
        assert!(bounded_text.ends_with("..."));
    }
}
