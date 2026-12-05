//! `townsmith-content`: validate and list content pack trees.
//!
//! The tool is a thin shell over [`core_city::content_loader`]; it never
//! touches a world, a save, or Godot. `check` fails closed with the loader's
//! stable `content.*` code, so the same answer is usable by CI and by an
//! operator before starting a server.
//!
//! ```text
//! townsmith-content check <dir> [--json]
//! townsmith-content list  <dir> [--json]
//! ```

use std::process::ExitCode;

use core_city::content_docs::ContentDocuments;
use core_city::content_loader::{discover_packs, resolve_load_order, ContentPack};
use core_city::content_merge::merge_content_documents;
use core_city::runtime_content::RuntimeContent;

const USAGE: &str = "usage: townsmith-content <check|list|validate|resolve> <dir> [--json]";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(()) => ExitCode::from(2),
    }
}

fn run(args: &[String]) -> Result<(), ()> {
    let Some(command) = args.first().map(String::as_str) else {
        return usage("missing command");
    };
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
        "validate" => {
            let merged = match merge_content_documents(&packs) {
                Ok(merged) => merged,
                Err(error) => {
                    return fail_code("validate", error.code(), &error.to_string(), json);
                }
            };
            let documents = merged.content_documents();
            if let Err(error) = documents.validate_references() {
                return fail_code("validate", error.code(), &error.to_string(), json);
            }
            let counts = [
                documents.material_count(),
                documents.prop_count(),
                documents.room_count(),
                documents.recipe_count(),
                documents.building_count(),
                documents.tech_count(),
            ];
            if json {
                let value = serde_json::json!({
                    "status": "ok",
                    "packs": packs.len(),
                    "order": order,
                    "definitions": merged.len(),
                    "materials": counts[0],
                    "props": counts[1],
                    "rooms": counts[2],
                    "recipes": counts[3],
                    "buildings": counts[4],
                    "tech": counts[5],
                    "errors": 0,
                });
                println!("{value}");
            } else {
                println!(
                    "CONTENT_VALIDATE status=ok packs={} definitions={} materials={} props={} rooms={} recipes={} buildings={} tech={} errors=0",
                    packs.len(),
                    merged.len(),
                    counts[0],
                    counts[1],
                    counts[2],
                    counts[3],
                    counts[4],
                    counts[5]
                );
            }
            Ok(())
        }
        "resolve" => {
            let merged = match merge_content_documents(&packs) {
                Ok(merged) => merged,
                Err(error) => {
                    return fail_code("resolve", error.code(), &error.to_string(), json);
                }
            };
            let runtime = match RuntimeContent::build(
                &ContentDocuments::empty(),
                Some(&merged.content_documents()),
            ) {
                Ok(runtime) => runtime,
                Err(error) => {
                    return fail_code("resolve", error.code(), &error.to_string(), json);
                }
            };
            let counts = runtime.definition_counts();
            let checksum = runtime.documents_checksum();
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

fn usage(message: &str) -> Result<(), ()> {
    eprintln!("CONTENT_CLI status=error code=usage message={message}");
    eprintln!("{USAGE}");
    Err(())
}

fn command_label(command: &str) -> &'static str {
    match command {
        "check" => "CONTENT_CHECK",
        "validate" => "CONTENT_VALIDATE",
        "resolve" => "CONTENT_RESOLVE",
        _ => "CONTENT_CLI",
    }
}

fn fail_code(command: &str, code: &str, message: &str, json: bool) -> Result<(), ()> {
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
    Err(())
}

fn fail(command: &str, error: &core_city::content_loader::LoadError, json: bool) -> Result<(), ()> {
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
    Err(())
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
