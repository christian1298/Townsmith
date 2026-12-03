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

use core_city::content_loader::{discover_packs, resolve_load_order, ContentPack};

const USAGE: &str = "usage: townsmith-content <check|list> <dir> [--json]";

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
        Err(error) => return fail(&error, json),
    };
    let order = match resolve_load_order(&packs) {
        Ok(order) => order,
        Err(error) => return fail(&error, json),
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
                for id in &order {
                    let pack: &ContentPack = packs
                        .iter()
                        .find(|pack| &pack.id == id)
                        .expect("order only contains discovered packs");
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
        other => usage(&format!("unknown command `{other}`")),
    }
}

fn usage(message: &str) -> Result<(), ()> {
    eprintln!("CONTENT_CLI status=error code=usage message={message}");
    eprintln!("{USAGE}");
    Err(())
}

fn fail(error: &core_city::content_loader::LoadError, json: bool) -> Result<(), ()> {
    if json {
        let value = serde_json::json!({
            "status": "error",
            "code": error.code(),
            "message": error.to_string(),
        });
        println!("{value}");
    } else {
        println!(
            "CONTENT_CHECK status=error code={} message={}",
            error.code(),
            error
        );
    }
    Err(())
}
