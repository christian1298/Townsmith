//! `townsmith-content`: validate and list content pack trees.
//!
//! The tool is a thin shell over [`core_city`]; it never touches a world, a
//! save, or Godot. `validate` delegates to
//! [`core_city::content_validate::validate_content_tree`], the same loader and
//! registry path the server and Godot runtime use, and `check` fails closed
//! with the loader's stable `content.*` code. The same answer is usable by CI
//! and by an operator before starting a server.
//!
//! ```text
//! townsmith-content check <dir> [--json]
//! townsmith-content list  <dir> [--json]
//! townsmith-content resolve <dir> [--json]
//! townsmith-content validate [<dir>] [--root DIR] [--pack DIR]... [--json]
//! ```

use std::path::{Path, PathBuf};
use std::process::ExitCode;

use core_city::content_loader::{discover_packs, resolve_load_order, ContentPack, LoadError};
use core_city::content_validate::{validate_content_tree, ContentTreeError};
use core_city::runtime_content::DefinitionCounts;

const USAGE: &str = "usage: townsmith-content <check|list|resolve> <dir> [--json]
       townsmith-content validate [<dir>] [--root DIR] [--pack DIR]... [--json]";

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
    use super::ordered_packs;
    use core_city::content_loader::ContentPack;
    use std::path::PathBuf;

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
}
