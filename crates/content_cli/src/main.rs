//! `townsmith-content`: validate and list content pack trees.
//!
//! The tool is a thin shell over [`core_city`]; it never touches a world, a
//! save, or Godot. `validate` delegates to
//! [`core_city::content_validate::validate_content_tree`], the same loader and
//! registry path the server and Godot runtime use, and `check` fails closed
//! with the loader's stable `content.*` code. The same answer is usable by CI
//! and by an operator before starting a server.
//!
//! `save inspect`, `save migrate`, and `save diff` are the offline world-save
//! commands. They read and write the same outer document as the dedicated
//! server (`townsmith_server::save`), never rewrite their input, and refuse an
//! outer version newer than this build. `save diff` is read-only and compares
//! two existing saves with bounded output. See [`save`] for the contract.
//!
//! ```text
//! townsmith-content check <dir> [--json]
//! townsmith-content list  <dir> [--json]
//! townsmith-content resolve <dir> [--json]
//! townsmith-content validate [<dir>] [--root DIR] [--pack DIR]... [--json]
//! townsmith-content definitions <dir> [--kind KIND] [--id ID] [--pack ID] [--namespace NS] [--json]
//! townsmith-content compare <a> <b> [--json]
//! townsmith-content theme <packs-root> [--json]
//! townsmith-content save inspect <path> [--content-dir DIR] [--json]
//! townsmith-content save migrate <in> <out> [--json]
//! townsmith-content save diff <save-a> <save-b> [--json]
//! ```

mod compare;
mod definitions;
mod save;
mod theme;

use std::path::{Path, PathBuf};
use std::process::ExitCode;

use core_city::content_loader::{discover_packs, resolve_load_order, ContentPack, LoadError};
use core_city::content_validate::{validate_content_tree, ContentTreeError};
use core_city::resource_pack::{discover_resource_packs, ResourcePack, ResourcePackError};
use core_city::runtime_content::DefinitionCounts;

use crate::save::{
    check_content_dir, diff_save_paths, inspect_path, migrate_paths, ContentCheck, DiffEntry,
    MigrationReport, SaveCliError, SaveDiffReport, SaveInspection, StoreDiff, StoreInspection,
};

const USAGE: &str = "usage: townsmith-content <check|list|resolve> <dir> [--json]
       townsmith-content validate [<dir>] [--root DIR] [--pack DIR]... [--json]
       townsmith-content definitions <dir> [--kind KIND] [--id ID] [--pack ID] [--namespace NS] [--json]
       townsmith-content compare <a> <b> [--json]
       townsmith-content theme <packs-root> [--json]
       townsmith-content save inspect <path> [--content-dir DIR] [--json]
       townsmith-content save migrate <in> <out> [--json]
       townsmith-content save diff <save-a> <save-b> [--json]";

/// Changed-path lines printed before the remainder is summarized.
const MAX_CHANGE_LINES: usize = 32;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(code) => ExitCode::from(code),
    }
}

fn run(args: &[String]) -> Result<(), u8> {
    let Some(command) = args.first().map(String::as_str) else {
        return usage("missing command");
    };
    if command == "validate" {
        return run_validate(&args[1..]);
    }
    if command == "definitions" {
        return definitions::run(&args[1..]);
    }
    if command == "compare" {
        return compare::run(&args[1..]);
    }
    if command == "theme" {
        return run_theme(&args[1..]);
    }
    if command == "save" {
        return run_save(&args[1..]);
    }
    let Some(dir) = args.get(1) else {
        return usage("missing pack directory");
    };
    let json = args.iter().skip(2).any(|arg| arg == "--json");
    if args.iter().skip(2).any(|arg| arg != "--json") {
        return usage("unknown option");
    }

    let packs = match discover_packs(std::path::Path::new(dir)) {
        Ok(packs) => packs,
        Err(error) => return fail(command, &error, json),
    };
    let order = match resolve_load_order(&packs) {
        Ok(order) => order,
        Err(error) => return fail(command, &error, json),
    };

    match command {
        "check" => {
            if json {
                let value = serde_json::json!({
                    "status": "ok",
                    "packs": packs.len(),
                    "order": order,
                });
                println!("{value}");
            } else {
                println!(
                    "CONTENT_CHECK status=ok packs={} order={}",
                    packs.len(),
                    order.join(",")
                );
            }
            Ok(())
        }
        "list" => {
            if json {
                let records: Vec<_> = packs
                    .iter()
                    .map(|pack| {
                        serde_json::json!({
                            "id": pack.id,
                            "version": pack.version,
                            "namespace": pack.namespace,
                            "provides": pack.provides,
                            "requires": pack.requires,
                            "path": pack.path.display().to_string(),
                        })
                    })
                    .collect();
                let value = serde_json::json!({
                    "status": "ok",
                    "packs": packs.len(),
                    "order": order,
                    "records": records,
                });
                println!("{value}");
            } else {
                let ordered = match ordered_packs(&packs, &order) {
                    Ok(ordered) => ordered,
                    Err((code, message)) => return fail_code("list", code, &message, false),
                };
                for pack in ordered {
                    println!(
                        "CONTENT_PACK id={} version={} namespace={} requires={} provides={}",
                        pack.id,
                        pack.version,
                        pack.namespace,
                        pack.requires.join(","),
                        pack.provides.join(",")
                    );
                }
                println!("CONTENT_LIST status=ok packs={}", packs.len());
            }
            Ok(())
        }
        "resolve" => {
            let tree = match validate_content_tree(&packs) {
                Ok(tree) => tree,
                Err(error) => return fail_code("resolve", &error.code, &error.detail, json),
            };
            let counts = tree.documents;
            let checksum = tree.checksum;
            if json {
                let value = serde_json::json!({
                    "status": "ok",
                    "packs": packs.len(),
                    "order": order,
                    "definitions": counts.total(),
                    "materials": counts.materials,
                    "props": counts.props,
                    "rooms": counts.rooms,
                    "recipes": counts.recipes,
                    "buildings": counts.buildings,
                    "tech": counts.tech,
                    "checksum": checksum,
                });
                println!("{value}");
            } else {
                println!(
                    "CONTENT_RESOLVE status=ok packs={} definitions={} materials={} props={} rooms={} recipes={} buildings={} tech={} checksum={}",
                    packs.len(),
                    counts.total(),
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
        other => usage(&format!("unknown command `{other}`")),
    }
}

/// Parsed `validate` invocation.
///
/// `pack` directories are explicit packs; `root` directories are discovered
/// one level deep, the same way the game finds mods. Both are combined and
/// deduplicated by canonical path before load order is resolved.
struct ValidateRequest {
    roots: Vec<PathBuf>,
    packs: Vec<PathBuf>,
    json: bool,
}

fn run_validate(args: &[String]) -> Result<(), u8> {
    let request = match parse_validate_args(args) {
        Ok(request) => request,
        Err(message) => return usage(&message),
    };
    let json = request.json;

    let packs = match collect_packs(&request) {
        Ok(packs) => packs,
        Err(failure) => return report_validate_failure(&failure, json),
    };
    let tree = match validate_content_tree(&packs) {
        Ok(tree) => tree,
        Err(failure) => return report_validate_failure(&failure, json),
    };

    let document_total = tree.document_files();
    let key_total = tree.documents.total();
    if json {
        let records: Vec<_> = tree
            .packs
            .iter()
            .map(|pack| {
                serde_json::json!({
                    "id": pack.id,
                    "version": pack.version,
                    "documents": pack.documents.document_files(),
                })
            })
            .collect();
        let value = serde_json::json!({
            "status": "ok",
            "packs": tree.packs.len(),
            "documents": document_total,
            "keys": key_total,
            "order": tree.order,
            "records": records,
            "registry": {
                "packs": tree.packs.len(),
                "documents": key_total,
                "ids": tree.ids,
                "checksum": tree.checksum,
                "kinds": counts_json(tree.documents),
            },
        });
        println!("{value}");
    } else {
        println!(
            "CONTENT_VALIDATE status=ok packs={} documents={} keys={} order={}",
            tree.packs.len(),
            document_total,
            key_total,
            tree.order.join(",")
        );
        for pack in &tree.packs {
            println!(
                "PACK id={} version={} documents={}",
                pack.id,
                pack.version,
                pack.documents.document_files()
            );
        }
    }
    Ok(())
}

/// Per-kind counts for the JSON `registry.kinds` object.
fn counts_json(counts: DefinitionCounts) -> serde_json::Value {
    serde_json::json!({
        "materials": counts.materials,
        "props": counts.props,
        "rooms": counts.rooms,
        "recipes": counts.recipes,
        "buildings": counts.buildings,
        "tech": counts.tech,
    })
}

fn parse_validate_args(args: &[String]) -> Result<ValidateRequest, String> {
    let mut roots = Vec::new();
    let mut packs = Vec::new();
    let mut json = false;
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        match arg.as_str() {
            "--json" => json = true,
            "--pack" => packs.push(option_value(&mut iter, "--pack")?),
            "--root" => roots.push(option_value(&mut iter, "--root")?),
            other if other.starts_with("--pack=") => {
                packs.push(PathBuf::from(non_empty(
                    &other["--pack=".len()..],
                    "--pack",
                )?));
            }
            other if other.starts_with("--root=") => {
                roots.push(PathBuf::from(non_empty(
                    &other["--root=".len()..],
                    "--root",
                )?));
            }
            other if other.starts_with('-') => return Err(format!("unknown option `{other}`")),
            other => roots.push(PathBuf::from(other)),
        }
    }
    if roots.is_empty() && packs.is_empty() {
        return Err("missing pack directory".to_string());
    }
    Ok(ValidateRequest { roots, packs, json })
}

fn option_value<'a>(
    iter: &mut std::slice::Iter<'a, String>,
    option: &str,
) -> Result<PathBuf, String> {
    let Some(value) = iter.next() else {
        return Err(format!("{option} needs a directory"));
    };
    if value.starts_with("--") {
        return Err(format!("{option} needs a directory"));
    }
    Ok(PathBuf::from(non_empty(value, option)?))
}

fn non_empty<'a>(value: &'a str, option: &str) -> Result<&'a str, String> {
    if value.is_empty() {
        return Err(format!("{option} needs a directory"));
    }
    Ok(value)
}

fn collect_packs(request: &ValidateRequest) -> Result<Vec<ContentPack>, ContentTreeError> {
    let mut packs = Vec::new();
    let mut seen: Vec<PathBuf> = Vec::new();

    for dir in &request.packs {
        let key = normalized_path(dir);
        if seen.contains(&key) {
            continue;
        }
        seen.push(key);
        match ContentPack::from_dir(dir) {
            Ok(pack) => packs.push(pack),
            Err(error) => return Err(ContentTreeError::from_load(&error, &packs)),
        }
    }

    for root in &request.roots {
        let discovered = match discover_packs(root) {
            Ok(discovered) => discovered,
            Err(error) => return Err(ContentTreeError::from_load(&error, &packs)),
        };
        for pack in discovered {
            let key = normalized_path(&pack.path);
            if seen.contains(&key) {
                continue;
            }
            seen.push(key);
            packs.push(pack);
        }
    }
    Ok(packs)
}

fn normalized_path(path: &Path) -> PathBuf {
    path.canonicalize().unwrap_or_else(|_| path.to_path_buf())
}

fn report_validate_failure(failure: &ContentTreeError, json: bool) -> Result<(), u8> {
    if json {
        let value = serde_json::json!({
            "status": "error",
            "code": failure.code,
            "pack": failure.pack,
            "detail": failure.detail,
        });
        println!("{value}");
    } else {
        println!(
            "CONTENT_VALIDATE status=error code={} pack={} detail={}",
            failure.code, failure.pack, failure.detail
        );
    }
    Err(1)
}

/// Validate every `ui/theme` document declared by resource packs under a root.
///
/// This is the build-time counterpart of `godot/pack_theme.gd` (docs/06 §6.5):
/// the same allowlist, format version, size cap, color forms, stable codes, and
/// bounded diagnostics. Pack discovery reuses `core_city::resource_pack`, so a
/// missing manifest or missing theme file keeps its existing `resource.*`
/// code. Documents are checked in pack-ID order and the first invalid one
/// fails the command, matching the runtime's all-or-nothing layer.
fn run_theme(args: &[String]) -> Result<(), u8> {
    let (root, json) = match parse_theme_args(args) {
        Ok(parsed) => parsed,
        Err(message) => return usage(&message),
    };

    let packs = match discover_resource_packs(&root) {
        Ok(packs) => packs,
        Err(error) => return fail_theme_loader(&error, json),
    };

    let mut documents = 0usize;
    let mut tokens = 0usize;
    let mut records: Vec<serde_json::Value> = Vec::new();
    for pack in &packs {
        let Some(path) = pack.overrides.get(theme::THEME_KEY) else {
            continue;
        };
        documents += 1;
        let document_path = theme_document_path(pack, path);
        match theme::load_document(path) {
            Ok(document) => {
                let count = document.colors.len();
                tokens += count;
                records.push(serde_json::json!({
                    "pack": pack.id,
                    "document": document_path,
                    "tokens": count,
                    "names": document.token_names(),
                }));
            }
            Err(error) => {
                if json {
                    let value = serde_json::json!({
                        "status": "error",
                        "code": error.code(),
                        "pack": pack.id,
                        "document": document_path,
                        "message": error.message(),
                    });
                    println!("{value}");
                } else {
                    println!(
                        "THEME_CHECK status=error code={} pack={} document={} message={}",
                        error.code(),
                        pack.id,
                        document_path,
                        error.message()
                    );
                }
                return Err(1);
            }
        }
    }

    if json {
        let value = serde_json::json!({
            "status": "ok",
            "packs": packs.len(),
            "documents": documents,
            "tokens": tokens,
            "records": records,
        });
        println!("{value}");
    } else {
        println!(
            "THEME_CHECK status=ok packs={} documents={} tokens={}",
            packs.len(),
            documents,
            tokens
        );
    }
    Ok(())
}

fn parse_theme_args(args: &[String]) -> Result<(PathBuf, bool), String> {
    let mut root: Option<PathBuf> = None;
    let mut json = false;
    for arg in args {
        match arg.as_str() {
            "--json" => json = true,
            other if other.starts_with('-') && other.len() > 1 => {
                return Err(format!("unknown option `{other}`"));
            }
            other => {
                if root.is_some() {
                    return Err("expected 1 packs root argument".to_string());
                }
                root = Some(PathBuf::from(other));
            }
        }
    }
    let Some(root) = root else {
        return Err("missing packs root".to_string());
    };
    Ok((root, json))
}

/// Stable path text for diagnostics: forward slashes on every platform.
///
/// `Path::display` keeps the host separator, so a Windows pack would report
/// `ui\theme.json` where the runtime document and the docs use `ui/theme.json`.
fn display_path(path: &Path) -> String {
    path.to_string_lossy().replace('\\', "/")
}

/// Document path shown in diagnostics: pack-relative when possible, bounded.
fn theme_document_path(pack: &ResourcePack, path: &Path) -> String {
    let base = pack
        .path
        .canonicalize()
        .unwrap_or_else(|_| pack.path.clone());
    let relative = path.strip_prefix(&base).unwrap_or(path);
    theme::bounded(&display_path(relative))
}

fn fail_theme_loader(error: &ResourcePackError, json: bool) -> Result<(), u8> {
    if json {
        let value = serde_json::json!({
            "status": "error",
            "code": error.code(),
            "message": error.to_string(),
        });
        println!("{value}");
    } else {
        println!(
            "THEME_CHECK status=error code={} message={}",
            error.code(),
            error
        );
    }
    Err(2)
}

/// Resolve the display order against the discovered packs.
///
/// `resolve_load_order` only returns discovered IDs, but the CLI boundary does
/// not rely on that invariant: a mismatch becomes a diagnostic instead of a
/// panic.
fn ordered_packs<'a>(
    packs: &'a [ContentPack],
    order: &[String],
) -> Result<Vec<&'a ContentPack>, (&'static str, String)> {
    order
        .iter()
        .map(|id| {
            packs.iter().find(|pack| &pack.id == id).ok_or_else(|| {
                (
                    "content.order_mismatch",
                    format!("load order lists unknown pack id {id}"),
                )
            })
        })
        .collect()
}

/// `save inspect` / `save migrate` dispatcher.
fn run_save(args: &[String]) -> Result<(), u8> {
    let Some(subcommand) = args.first().map(String::as_str) else {
        return usage("missing save subcommand");
    };
    match subcommand {
        "inspect" => run_save_inspect(&args[1..]),
        "migrate" => run_save_migrate(&args[1..]),
        "diff" => run_save_diff(&args[1..]),
        other => usage(&format!("unknown save subcommand `{other}`")),
    }
}

struct InspectArgs {
    path: PathBuf,
    content_dir: Option<PathBuf>,
    json: bool,
}

fn parse_save_inspect_args(args: &[String]) -> Result<InspectArgs, String> {
    let mut paths = Vec::new();
    let mut content_dir: Option<PathBuf> = None;
    let mut json = false;
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        match arg.as_str() {
            "--json" => json = true,
            "--content-dir" => {
                let value = inspect_option_value(&mut iter, "--content-dir")?;
                if content_dir.is_some() {
                    return Err("--content-dir specified more than once".to_string());
                }
                content_dir = Some(value);
            }
            other if other.starts_with("--content-dir=") => {
                if content_dir.is_some() {
                    return Err("--content-dir specified more than once".to_string());
                }
                content_dir = Some(PathBuf::from(inspect_non_empty(
                    &other["--content-dir=".len()..],
                    "--content-dir",
                )?));
            }
            other if other.starts_with('-') && other.len() > 1 => {
                return Err(format!("unknown option `{other}`"));
            }
            other => paths.push(PathBuf::from(other)),
        }
    }
    if paths.len() != 1 {
        return Err(format!("expected 1 path argument(s), got {}", paths.len()));
    }
    Ok(InspectArgs {
        path: paths.remove(0),
        content_dir,
        json,
    })
}

fn inspect_option_value(
    iter: &mut std::slice::Iter<'_, String>,
    option: &str,
) -> Result<PathBuf, String> {
    let Some(value) = iter.next() else {
        return Err(format!("{option} needs a directory"));
    };
    if value.starts_with("--") {
        return Err(format!("{option} needs a directory"));
    }
    Ok(PathBuf::from(inspect_non_empty(value, option)?))
}

fn inspect_non_empty<'a>(value: &'a str, option: &str) -> Result<&'a str, String> {
    if value.is_empty() {
        return Err(format!("{option} needs a directory"));
    }
    Ok(value)
}

fn run_save_inspect(args: &[String]) -> Result<(), u8> {
    let parsed = match parse_save_inspect_args(args) {
        Ok(parsed) => parsed,
        Err(message) => return usage(&message),
    };
    let inspection = match inspect_path(&parsed.path) {
        Ok(inspection) => inspection,
        Err(error) => return fail_save("SAVE_INSPECT", &error, parsed.json),
    };
    let content_check = parsed
        .content_dir
        .as_deref()
        .map(|dir| check_content_dir(&inspection, dir));
    if parsed.json {
        println!("{}", inspection_json(&inspection, content_check.as_ref()));
    } else {
        print_inspection(&inspection);
        if let Some(check) = &content_check {
            print_content_check(check);
        }
    }
    if content_check.as_ref().is_some_and(|check| !check.is_ok()) {
        return Err(1);
    }
    Ok(())
}

fn run_save_migrate(args: &[String]) -> Result<(), u8> {
    let (paths, json) = match parse_positionals(args, 2) {
        Ok(parsed) => parsed,
        Err(message) => return usage(&message),
    };
    let report = match migrate_paths(&paths[0], &paths[1]) {
        Ok(report) => report,
        Err(error) => return fail_save("SAVE_MIGRATE", &error, json),
    };
    if json {
        println!("{}", migration_json(&report));
    } else {
        print_migration(&report);
    }
    Ok(())
}

fn run_save_diff(args: &[String]) -> Result<(), u8> {
    let (paths, json) = match parse_positionals(args, 2) {
        Ok(parsed) => parsed,
        Err(message) => return usage(&message),
    };
    let report = match diff_save_paths(&paths[0], &paths[1]) {
        Ok(report) => report,
        Err(error) => return fail_save("SAVE_DIFF", &error, json),
    };
    if json {
        println!("{}", save_diff_json(&report));
    } else {
        print_save_diff(&report);
    }
    Ok(())
}

/// Read exactly `want` positional paths plus an optional `--json` flag.
fn parse_positionals(args: &[String], want: usize) -> Result<(Vec<PathBuf>, bool), String> {
    let mut paths = Vec::new();
    let mut json = false;
    for arg in args {
        match arg.as_str() {
            "--json" => json = true,
            other if other.starts_with('-') && other.len() > 1 => {
                return Err(format!("unknown option `{other}`"));
            }
            other => paths.push(PathBuf::from(other)),
        }
    }
    if paths.len() != want {
        return Err(format!(
            "expected {want} path argument(s), got {}",
            paths.len()
        ));
    }
    Ok((paths, json))
}

fn opt_u64(value: Option<u64>) -> String {
    value.map_or_else(|| "-".to_string(), |value| value.to_string())
}

fn opt_bool(value: Option<bool>) -> &'static str {
    match value {
        Some(true) => "1",
        Some(false) => "0",
        None => "-",
    }
}

fn opt_text(value: Option<&str>) -> &str {
    value.unwrap_or("-")
}

fn print_inspection(inspection: &SaveInspection) {
    let file = inspection
        .path
        .as_ref()
        .map_or_else(|| "-".to_string(), |path| path.display().to_string());
    println!(
        "SAVE_INSPECT file={file} format_version={} seed={} tick={} population={} employed={} buildings={} paused={} bytes={}",
        opt_u64(inspection.format_version),
        opt_u64(inspection.seed),
        opt_u64(inspection.tick),
        opt_u64(inspection.population),
        opt_u64(inspection.employed),
        opt_u64(inspection.buildings),
        opt_bool(inspection.paused),
        inspection.bytes
    );
    match &inspection.content {
        Some(content) => println!(
            "SAVE_INSPECT content={} version={} documents_checksum={}",
            opt_text(content.pack_id.as_deref()),
            opt_text(content.pack_version.as_deref()),
            opt_text(content.documents_checksum.as_deref())
        ),
        None => println!("SAVE_INSPECT content=none"),
    }
    for store in &inspection.stores {
        println!(
            "SAVE_STORE name={} present={} version={} count={}",
            store.name,
            u8::from(store.present),
            opt_u64(store.format_version),
            store
                .count
                .map_or_else(|| "-".to_string(), |count| count.to_string())
        );
    }
    let blocked = inspection
        .blocked
        .as_ref()
        .map_or("none", |blocked| blocked.code);
    println!(
        "SAVE_INSPECT checksum={} migration_needed={} blocked={blocked} status=ok",
        opt_text(inspection.checksum.as_deref()),
        u8::from(inspection.migration_needed)
    );
    if let Some(blocked) = &inspection.blocked {
        println!(
            "SAVE_BLOCKED code={} message={}",
            blocked.code, blocked.message
        );
    }
}

fn store_json(store: &StoreInspection) -> serde_json::Value {
    serde_json::json!({
        "name": store.name,
        "present": store.present,
        "version": store.format_version,
        "count": store.count,
    })
}

fn inspection_json(
    inspection: &SaveInspection,
    content_check: Option<&ContentCheck>,
) -> serde_json::Value {
    let mut value = serde_json::json!({
        "status": "ok",
        "file": inspection.path.as_ref().map(|path| path.display().to_string()),
        "bytes": inspection.bytes,
        "format_version": inspection.format_version,
        "seed": inspection.seed,
        "tick": inspection.tick,
        "population": inspection.population,
        "employed": inspection.employed,
        "buildings": inspection.buildings,
        "paused": inspection.paused,
        "content": inspection.content.as_ref().map(|content| serde_json::json!({
            "pack_id": content.pack_id,
            "pack_version": content.pack_version,
            "documents_checksum": content.documents_checksum,
        })),
        "stores": inspection.stores.iter().map(store_json).collect::<Vec<_>>(),
        "checksum": inspection.checksum,
        "migration_needed": inspection.migration_needed,
        "blocked": inspection.blocked.as_ref().map(|blocked| serde_json::json!({
            "code": blocked.code,
            "message": blocked.message,
        })),
    });
    if let Some(check) = content_check {
        if let Some(object) = value.as_object_mut() {
            object.insert("content_check".to_string(), content_check_json(check));
        }
    }
    value
}

fn content_identity_json(
    identity: Option<&townsmith_server::save::ContentIdentity>,
) -> serde_json::Value {
    identity.map_or(serde_json::Value::Null, |identity| {
        serde_json::json!({
            "pack_id": identity.pack_id,
            "pack_version": identity.pack_version,
            "documents_checksum": identity.documents_checksum,
        })
    })
}

fn content_check_json(check: &ContentCheck) -> serde_json::Value {
    serde_json::json!({
        "status": check.status.as_str(),
        "reason": check.reason,
        "code": check.code,
        "content_dir": check.content_dir.display().to_string(),
        "saved": content_identity_json(check.saved.as_ref()),
        "resolved": content_identity_json(check.resolved.as_ref()),
        "detail": check.detail,
    })
}

fn print_content_check(check: &ContentCheck) {
    let text = |value: Option<&str>| value.unwrap_or("-").to_string();
    println!(
        "SAVE_CONTENT status={} reason={} code={} dir={} saved_pack_id={} saved_version={} saved_checksum={} resolved_pack_id={} resolved_version={} resolved_checksum={} detail={}",
        check.status.as_str(),
        check.reason,
        text(check.code),
        check.content_dir.display(),
        text(check.saved.as_ref().map(|identity| identity.pack_id.as_str())),
        text(check.saved.as_ref().map(|identity| identity.pack_version.as_str())),
        text(check.saved.as_ref().map(|identity| identity.documents_checksum.as_str())),
        text(check.resolved.as_ref().map(|identity| identity.pack_id.as_str())),
        text(check.resolved.as_ref().map(|identity| identity.pack_version.as_str())),
        text(check.resolved.as_ref().map(|identity| identity.documents_checksum.as_str())),
        text(check.detail.as_deref()),
    );
}

fn count_kind(changes: &[DiffEntry], kind: save::DiffKind) -> usize {
    changes.iter().filter(|change| change.kind == kind).count()
}

fn print_migration(report: &MigrationReport) {
    let keys = report.top_level_keys();
    println!(
        "SAVE_MIGRATE in={} out={} before={} after={} before_checksum={} after_checksum={} checksum_preserved={} bytes_in={} bytes_out={} changed={} added={} removed={} changed_values={} keys={} status=ok",
        report.input.display(),
        report.output.display(),
        report.before_version,
        report.after_version,
        report.before_checksum,
        report.after_checksum,
        u8::from(report.checksum_preserved()),
        report.bytes_in,
        report.bytes_out,
        u8::from(report.changed()),
        count_kind(&report.changes, save::DiffKind::Added),
        count_kind(&report.changes, save::DiffKind::Removed),
        count_kind(&report.changes, save::DiffKind::Changed),
        if keys.is_empty() {
            "-".to_string()
        } else {
            keys.join(",")
        }
    );
    for change in report.changes.iter().take(MAX_CHANGE_LINES) {
        println!(
            "SAVE_CHANGE path={} kind={}",
            change.path,
            change.kind.as_str()
        );
    }
    if report.changes.len() > MAX_CHANGE_LINES {
        println!(
            "SAVE_CHANGE truncated={} listed={MAX_CHANGE_LINES}",
            report.changes.len() - MAX_CHANGE_LINES
        );
    }
}

fn migration_json(report: &MigrationReport) -> serde_json::Value {
    let changes: Vec<serde_json::Value> = report
        .changes
        .iter()
        .map(|change| {
            serde_json::json!({
                "path": change.path,
                "kind": change.kind.as_str(),
            })
        })
        .collect();
    serde_json::json!({
        "status": "ok",
        "in": report.input.display().to_string(),
        "out": report.output.display().to_string(),
        "before_version": report.before_version,
        "after_version": report.after_version,
        "before_checksum": report.before_checksum,
        "after_checksum": report.after_checksum,
        "checksum_preserved": report.checksum_preserved(),
        "bytes_in": report.bytes_in,
        "bytes_out": report.bytes_out,
        "changed": report.changed(),
        "keys": report.top_level_keys(),
        "changes": changes,
    })
}

fn opt_pair_u64(a: Option<u64>, b: Option<u64>) -> String {
    format!(
        "{}->{}",
        a.map_or_else(|| "none".to_string(), |value| value.to_string()),
        b.map_or_else(|| "none".to_string(), |value| value.to_string())
    )
}

fn opt_pair_count(a: Option<usize>, b: Option<usize>) -> String {
    let a = a.map_or_else(|| "none".to_string(), |count| count.to_string());
    let b = b.map_or_else(|| "none".to_string(), |count| count.to_string());
    format!("{a}->{b}")
}

fn opt_pair_text(a: Option<&str>, b: Option<&str>) -> String {
    format!("{}->{}", a.unwrap_or("none"), b.unwrap_or("none"))
}

fn print_save_diff(report: &SaveDiffReport) {
    println!(
        "SAVE_DIFF a={} b={} changed={} format_version={} tick={} population={} checksum={} content={} stores_changed={} changes={} truncated={} status=ok",
        report.input_a.display(),
        report.input_b.display(),
        u8::from(report.changed),
        opt_pair_u64(report.a.format_version, report.b.format_version),
        opt_pair_u64(report.a.tick, report.b.tick),
        opt_pair_u64(report.a.population, report.b.population),
        opt_pair_text(
            report.a.checksum.as_deref(),
            report.b.checksum.as_deref()
        ),
        if report.content_changed {
            "changed"
        } else {
            "same"
        },
        report.stores_changed,
        report.total_changes,
        u8::from(report.changes_truncated)
    );
    for store in report.store_diffs.iter().filter(|store| store.changed) {
        println!(
            "SAVE_DIFF_STORE name={} present={}->{} version={} count={}",
            store.name,
            u8::from(store.a.present),
            u8::from(store.b.present),
            opt_pair_u64(store.a.format_version, store.b.format_version),
            opt_pair_count(store.a.count, store.b.count)
        );
    }
    for change in &report.changes {
        println!(
            "SAVE_DIFF_CHANGE path={} kind={}",
            change.path,
            change.kind.as_str()
        );
    }
    if report.changes_truncated {
        println!(
            "SAVE_DIFF_CHANGE truncated={} listed={}",
            report.total_changes.saturating_sub(report.changes.len()),
            report.changes.len()
        );
    }
}

fn store_state_json(store: &StoreInspection) -> serde_json::Value {
    serde_json::json!({
        "present": store.present,
        "version": store.format_version,
        "count": store.count,
    })
}

fn diff_side_json(inspection: &SaveInspection) -> serde_json::Value {
    serde_json::json!({
        "file": inspection.path.as_ref().map(|path| path.display().to_string()),
        "bytes": inspection.bytes,
        "format_version": inspection.format_version,
        "tick": inspection.tick,
        "population": inspection.population,
        "checksum": inspection.checksum,
        "content": inspection.content.as_ref().map(|content| serde_json::json!({
            "pack_id": content.pack_id,
            "pack_version": content.pack_version,
            "documents_checksum": content.documents_checksum,
        })),
        "blocked": inspection.blocked.as_ref().map(|blocked| serde_json::json!({
            "code": blocked.code,
            "message": blocked.message,
        })),
    })
}

fn store_diff_json(store: &StoreDiff) -> serde_json::Value {
    serde_json::json!({
        "name": store.name,
        "changed": store.changed,
        "presence_changed": store.presence_changed,
        "version_changed": store.version_changed,
        "count_changed": store.count_changed,
        "a": store_state_json(&store.a),
        "b": store_state_json(&store.b),
    })
}

fn save_diff_json(report: &SaveDiffReport) -> serde_json::Value {
    let stores: Vec<serde_json::Value> = report.store_diffs.iter().map(store_diff_json).collect();
    let changes: Vec<serde_json::Value> = report
        .changes
        .iter()
        .map(|change| {
            serde_json::json!({
                "path": change.path,
                "kind": change.kind.as_str(),
            })
        })
        .collect();
    serde_json::json!({
        "status": "ok",
        "a": diff_side_json(&report.a),
        "b": diff_side_json(&report.b),
        "changed": report.changed,
        "format_version_changed": report.format_version_changed,
        "tick_changed": report.tick_changed,
        "population_changed": report.population_changed,
        "checksum_changed": report.checksum_changed,
        "content_changed": report.content_changed,
        "stores_changed": report.stores_changed,
        "stores": stores,
        "changes": changes,
        "total_changes": report.total_changes,
        "changes_truncated": report.changes_truncated,
    })
}

fn fail_save(label: &str, error: &SaveCliError, json: bool) -> Result<(), u8> {
    if json {
        let value = serde_json::json!({
            "status": "error",
            "code": error.code,
            "message": error.message,
        });
        println!("{value}");
    } else {
        println!(
            "{label} status=error code={} message={}",
            error.code, error.message
        );
    }
    Err(1)
}

fn usage(message: &str) -> Result<(), u8> {
    eprintln!("CONTENT_CLI status=error code=usage message={message}");
    eprintln!("{USAGE}");
    Err(2)
}

fn command_label(command: &str) -> &'static str {
    match command {
        "check" => "CONTENT_CHECK",
        "validate" => "CONTENT_VALIDATE",
        "resolve" => "CONTENT_RESOLVE",
        _ => "CONTENT_CLI",
    }
}

fn fail_code(command: &str, code: &str, message: &str, json: bool) -> Result<(), u8> {
    if json {
        let value = serde_json::json!({
            "status": "error",
            "code": code,
            "message": message,
        });
        println!("{value}");
    } else {
        let label = command_label(command);
        println!("{label} status=error code={code} message={message}");
    }
    Err(2)
}

fn fail(command: &str, error: &LoadError, json: bool) -> Result<(), u8> {
    if json {
        let value = serde_json::json!({
            "status": "error",
            "code": error.code(),
            "message": error.to_string(),
        });
        println!("{value}");
    } else {
        println!(
            "{} status=error code={} message={}",
            command_label(command),
            error.code(),
            error
        );
    }
    Err(2)
}

#[cfg(test)]
mod tests {
    use super::{display_path, ordered_packs};
    use core_city::content_loader::ContentPack;
    use std::path::{Path, PathBuf};

    fn pack(id: &str) -> ContentPack {
        ContentPack {
            id: id.to_string(),
            version: "1.0.0".to_string(),
            namespace: id.split(':').next().unwrap_or(id).to_string(),
            provides: Vec::new(),
            requires: Vec::new(),
            path: PathBuf::from("fixture"),
        }
    }

    #[test]
    fn ordered_packs_maps_known_ids_and_reports_unknowns() {
        let packs = [pack("example:core"), pack("sample:pack")];
        let order = vec!["example:core".to_string(), "sample:pack".to_string()];
        let ordered = ordered_packs(&packs, &order).expect("known ids map cleanly");
        assert_eq!(ordered.len(), 2);
        assert_eq!(ordered[0].id, "example:core");
        assert_eq!(ordered[1].id, "sample:pack");

        let unknown = vec!["example:core".to_string(), "ghost:pack".to_string()];
        let (code, message) = ordered_packs(&packs, &unknown).expect_err("unknown id");
        assert_eq!(code, "content.order_mismatch");
        assert!(message.contains("ghost:pack"), "{message}");
    }

    #[test]
    fn display_path_normalizes_windows_separators() {
        // A Windows-style input normalizes on every platform: on Windows the
        // separators are real components, on Unix they are literal characters.
        assert_eq!(
            display_path(Path::new(r"theme\zeta.json")),
            "theme/zeta.json"
        );
        assert_eq!(
            display_path(Path::new(r"packs\alpha\ui\theme.json")),
            "packs/alpha/ui/theme.json"
        );
        assert_eq!(
            display_path(Path::new("theme/zeta.json")),
            "theme/zeta.json"
        );
        assert_eq!(
            display_path(Path::new(r"mixed\alpha/ui/theme.json")),
            "mixed/alpha/ui/theme.json"
        );
    }
}
