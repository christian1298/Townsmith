//! Headless Townsmith server tick harness.
//!
//! Phase 0: builds a cohort-scale city, runs a fixed number of ticks on the
//! CPU, and emits JSON. `--loopback-smoke` exercises protocol v0 over a local
//! socket, and `--listen PORT [--sessions N]` serves the authoritative world
//! with optional persistence. `--once` is shorthand for `--sessions 1`.

use std::fmt::Write as _;
use std::io::Read;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Instant;

use core_city::content_docs::ContentDocuments;
use core_city::content_loader::{discover_packs, resolve_load_order};
use core_city::content_merge::merge_content_documents;
use core_city::content_registry::{
    parse_content_registry_manifest, ContentRegistryError, ContentRegistryManifest,
    BASE_CONTENT_ID, MAX_CONTENT_REGISTRY_BYTES,
};
use core_city::runtime_content::RuntimeContent;
use core_sim::{Cohort, CohortSimulation};
use townsmith_server::auth::accounts::{
    hash_password, validate_display_name, AccountId, AccountRecord, AccountRole, AccountStore,
};
use townsmith_server::auth::bans::{BanEntry, BanList, IpBanNetwork, IpBanRecord, CLI_CREATED_BY};
use townsmith_server::auth::AuthError;
use townsmith_server::bans_smoke::run_bans_smoke;
use townsmith_server::batch_move_smoke::run_batch_move_smoke;
use townsmith_server::chat_smoke::run_chat_smoke;
use townsmith_server::journal::JournalRuntime;
use townsmith_server::journal_cli;
use townsmith_server::listen::{
    run_listen_with_heartbeat, run_rollback_smoke, run_save_load_smoke, ListenConfig,
};
use townsmith_server::live_roundtrip::{run_live_pack_roundtrip_smoke, LIVE_ROUNDTRIP_PACK};
use townsmith_server::load_smoke;
use townsmith_server::move_smoke::{run_move_smoke, write_move_fixture};
use townsmith_server::placement::{
    run_dep_activation_smoke, run_placement_smoke, write_placement_fixture,
};
use townsmith_server::pricing_smoke::run_live_pack_pricing_smoke;
use townsmith_server::protocol::{run_loopback_smoke, Rejection, LOOPBACK_SEED};
use townsmith_server::recipe_smoke::{run_recipe_smoke, write_recipe_fixture};
use townsmith_server::road_width_smoke::run_road_width_smoke;
use townsmith_server::save::{content_load_mode, ContentIdentity, ContentLoadMode, LoadedWorld};
use townsmith_server::settlement_smoke::run_settlement_smoke;
use townsmith_server::status::{self, BuildIdentity};
use townsmith_server::tls::{codes as tls_codes, TlsConfig};
use townsmith_server::vote::run_time_vote_loopback;
use townsmith_server::world::{
    run_authority_loopback, run_interest_loopback, run_resume_loopback, run_roles_loopback,
    ClientRole, ServerWorld, MAX_BLUEPRINT_LOCK_LEASE_TICKS, MIN_BLUEPRINT_LOCK_LEASE_TICKS,
};

fn arg_value(name: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter()
        .position(|arg| arg == name)
        .and_then(|index| args.get(index + 1))
        .cloned()
}

fn parse_u64_arg(name: &str, default: u64) -> u64 {
    match arg_value(name) {
        None => default,
        Some(value) => match value.parse() {
            Ok(parsed) => parsed,
            Err(_) => {
                eprintln!("townsmith-server: {name} must be an unsigned integer, got `{value}`");
                std::process::exit(2);
            }
        },
    }
}

fn parse_arg(name: &str, default: usize) -> usize {
    match arg_value(name) {
        None => default,
        Some(value) => match value.parse() {
            Ok(parsed) => parsed,
            Err(_) => {
                eprintln!("townsmith-server: {name} must be an integer, got `{value}`");
                std::process::exit(2);
            }
        },
    }
}

fn has_flag(name: &str) -> bool {
    std::env::args().any(|argument| argument == name)
}

/// Whether `--retain-locks` appears in the supplied argument list.
///
/// This is a presence flag, never a key/value pair, so it does not consume the
/// next argument. It is process configuration applied to the in-memory world
/// after any load; it is not a [`townsmith_server::save::ServerSave`] field and
/// therefore does not survive a restart.
fn retain_locks_requested(args: &[String]) -> bool {
    args.iter().any(|argument| argument == "--retain-locks")
}

/// Stable CLI code for an unusable `--save-rotate` value.
const SAVE_ROTATE_INVALID: &str = "save_rotate.invalid";

/// Stable CLI code for a malformed `--status`/`--status-file` option.
const STATUS_ARGUMENT_INVALID: &str = "status.argument_invalid";

/// Read `--save-rotate N` (0..=10) from an explicit argument list.
///
/// Absent means `None` (the historical single `.bak`). A malformed or
/// out-of-range value is a configuration error, not a fallback.
fn save_rotate_requested(args: &[String]) -> Option<usize> {
    match key_value_arg(args, "--save-rotate") {
        Ok(None) => None,
        Ok(Some(raw)) => match raw.trim().parse::<usize>() {
            Ok(value) if value <= 10 => Some(value),
            _ => exit_bad_save_rotate(&format!("--save-rotate expects 0..=10, got {raw:?}")),
        },
        Err(message) => exit_bad_save_rotate(&message),
    }
}

fn exit_bad_save_rotate(message: &str) -> ! {
    eprintln!("SERVER_SAVE_ROTATE status=error code={SAVE_ROTATE_INVALID} error={message}");
    std::process::exit(2);
}

/// Stable CLI code for an unusable `--verify-all` argument list.
const VERIFY_ALL_USAGE: &str = "verify_all.usage";

/// Maximum characters of a `--verify-all --json` error detail.
const VERIFY_ALL_JSON_ERROR_CHARS: usize = 512;

/// Deterministic JSON error object for `--verify-all --json` usage failures.
///
/// Mirrors the existing load-smoke error convention: the human marker still
/// goes to stderr, and stdout carries one parseable object with stable keys.
#[derive(serde::Serialize)]
struct VerifyAllErrorJson<'a> {
    status: &'static str,
    code: &'a str,
    error: &'a str,
}

fn bounded_verify_all_error(message: &str) -> String {
    let mut chars = message.chars();
    let mut bounded: String = chars.by_ref().take(VERIFY_ALL_JSON_ERROR_CHARS).collect();
    if chars.next().is_some() {
        for _ in 0..3 {
            bounded.pop();
        }
        bounded.push_str("...");
    }
    bounded
}

fn print_verify_all_json_error(message: &str) {
    let bounded = bounded_verify_all_error(message);
    let payload = VerifyAllErrorJson {
        status: "error",
        code: VERIFY_ALL_USAGE,
        error: &bounded,
    };
    println!(
        "{}",
        serde_json::to_string(&payload).expect("verify-all error JSON is serializable")
    );
}

/// Parsed `--verify-all` invocation.
#[derive(Debug, Clone, PartialEq, Eq)]
struct VerifyAllOptions {
    save: PathBuf,
    json: bool,
}

/// Parse `--verify-all --save PATH [--json]` from a full argv list.
///
/// The report is deliberately strict: an unknown flag, a dangling `--save`, or
/// `--save=PATH` is a usage error (exit 3) instead of being ignored, because a
/// typo would otherwise verify the wrong file. `argv[0]` is skipped.
fn verify_all_options(args: &[String]) -> Result<VerifyAllOptions, String> {
    let mut save = None;
    let mut json = false;
    let mut iter = args.iter().skip(1);
    while let Some(argument) = iter.next() {
        match argument.as_str() {
            "--verify-all" => {}
            "--json" => json = true,
            "--save" => {
                let Some(value) = iter.next() else {
                    return Err("--save requires a path".to_string());
                };
                if value.starts_with("--") {
                    return Err(format!("--save requires a path, got `{value}`"));
                }
                save = Some(PathBuf::from(value));
            }
            value if value.starts_with("--save=") => {
                return Err(format!(
                    "--save does not accept `=`, pass `--save PATH` instead of `{value}`"
                ));
            }
            value => return Err(format!("unexpected argument `{value}`")),
        }
    }
    let Some(save) = save else {
        return Err("--save PATH is required".to_string());
    };
    Ok(VerifyAllOptions { save, json })
}

/// Run `--verify-all` and exit 0 (ok), 1 (degraded), 2 (failed), or 3 (usage).
fn run_verify_all(args: &[String]) -> ! {
    let json_requested = args.iter().skip(1).any(|argument| argument == "--json");
    let options = match verify_all_options(args) {
        Ok(options) => options,
        Err(message) => {
            eprintln!("SERVER_VERIFY_ALL status=error code={VERIFY_ALL_USAGE} error={message}");
            if json_requested {
                print_verify_all_json_error(&message);
            }
            std::process::exit(3);
        }
    };
    let report = townsmith_server::save::verify_save_chain(&options.save);
    if options.json {
        match report.to_json() {
            Ok(json) => println!("{json}"),
            Err(error) => {
                eprintln!("SERVER_VERIFY_ALL status=error code={VERIFY_ALL_USAGE} error={error}");
                print_verify_all_json_error(&error.to_string());
                std::process::exit(3);
            }
        }
    } else {
        for entry in &report.chain {
            println!(
                "SERVER_VERIFY_ALL_FILE generation={} role={} path={} bytes={} sha256={} verify={}",
                entry.generation, entry.role, entry.path, entry.bytes, entry.sha256, entry.verify
            );
        }
        println!("{}", report.marker());
    }
    std::process::exit(report.status.exit_code());
}

/// Stable CLI code for an unusable `--verify-save` argument list.
const VERIFY_SAVE_USAGE: &str = "verify_save.usage";

/// Single-line success JSON for `--verify-save --json`.
#[derive(serde::Serialize)]
struct VerifySaveJson<'a> {
    status: &'static str,
    version: u16,
    content: &'static str,
    placements: usize,
    roads: usize,
    citizens: u32,
    buildings: u32,
    tick: u64,
    checksum: &'a str,
    bytes: u64,
}

/// Single-line error JSON for `--verify-save --json`.
#[derive(serde::Serialize)]
struct VerifySaveErrorJson<'a> {
    status: &'static str,
    path: &'a str,
    code: &'a str,
    error: &'a str,
}

/// Parse strict `--verify-save PATH [--json]` arguments.
fn verify_save_options(args: &[String]) -> Result<(PathBuf, bool), String> {
    let mut path = None;
    let mut json = false;
    let mut iter = args.iter().skip(1);
    while let Some(argument) = iter.next() {
        match argument.as_str() {
            "--verify-save" => {
                if path.is_some() {
                    return Err("--verify-save may only be given once".to_string());
                }
                let Some(value) = iter.next() else {
                    return Err("--verify-save requires PATH".to_string());
                };
                if value.starts_with("--") {
                    return Err(format!("--verify-save requires PATH, got `{value}`"));
                }
                path = Some(PathBuf::from(value));
            }
            "--json" => json = true,
            value if value.starts_with("--verify-save=") => {
                return Err(format!(
                    "--verify-save does not accept `=`, pass `--verify-save PATH` instead of `{value}`"
                ));
            }
            value => return Err(format!("unexpected argument `{value}`")),
        }
    }
    let Some(path) = path else {
        return Err("--verify-save PATH is required".to_string());
    };
    Ok((path, json))
}

fn exit_verify_save_error(path: &str, code: &str, message: &str, json: bool) -> ! {
    let bounded = bounded_verify_all_error(message);
    eprintln!("SERVER_VERIFY status=error path={path} code={code} error={bounded}");
    if json {
        let payload = VerifySaveErrorJson {
            status: "error",
            path,
            code,
            error: &bounded,
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("verify-save error JSON is serializable")
        );
    }
    std::process::exit(if code == VERIFY_SAVE_USAGE { 2 } else { 1 });
}

/// Run `--verify-save PATH [--json]` and exit 0 (ok), 1 (invalid file), or 2 (usage).
fn run_verify_save(args: &[String]) -> ! {
    let json_requested = args.iter().skip(1).any(|argument| argument == "--json");
    let (path, json) = match verify_save_options(args) {
        Ok(options) => options,
        Err(message) => {
            if json_requested {
                let bounded = bounded_verify_all_error(&message);
                eprintln!(
                    "SERVER_VERIFY status=error path=- code={VERIFY_SAVE_USAGE} error={bounded}"
                );
                let payload = VerifySaveErrorJson {
                    status: "error",
                    path: "-",
                    code: VERIFY_SAVE_USAGE,
                    error: &bounded,
                };
                println!(
                    "{}",
                    serde_json::to_string(&payload)
                        .expect("verify-save error JSON is serializable")
                );
                std::process::exit(2);
            }
            eprintln!("SERVER_VERIFY status=error path=- code={VERIFY_SAVE_USAGE} error={message}");
            std::process::exit(2);
        }
    };
    let path_text = path.to_string_lossy().into_owned();
    match townsmith_server::save::verify_save(&path) {
        Ok(report) => {
            if json {
                let payload = VerifySaveJson {
                    status: "ok",
                    version: report.version,
                    content: report.content,
                    placements: report.placements,
                    roads: report.roads,
                    citizens: report.citizens,
                    buildings: report.buildings,
                    tick: report.tick,
                    checksum: &report.checksum,
                    bytes: report.bytes,
                };
                println!(
                    "{}",
                    serde_json::to_string(&payload)
                        .expect("verify-save success JSON is serializable")
                );
            } else {
                println!(
                    "SERVER_VERIFY status=ok version={} content={} placements={} roads={} citizens={} buildings={} tick={} checksum={} bytes={}",
                    report.version,
                    report.content,
                    report.placements,
                    report.roads,
                    report.citizens,
                    report.buildings,
                    report.tick,
                    report.checksum,
                    report.bytes
                );
            }
            std::process::exit(0);
        }
        Err(error) => exit_verify_save_error(&path_text, error.code(), &error.to_string(), json),
    }
}

/// Stable CLI code for an unusable `--lock-lease-ticks` value.
const LOCK_LEASE_INVALID: &str = "lock_lease.invalid";

/// Read `--lock-lease-ticks N` from an explicit argument list.
///
/// The value is space-separated, like every other key/value flag on this CLI,
/// so the `--lock-lease-ticks=N` spelling is rejected explicitly instead of
/// being silently ignored and leaving the default in place.
///
/// Out-of-range values are rejected here rather than clamped by
/// [`ServerWorld::set_lock_lease_ticks`]: an operator asking for `0` or `9999`
/// ticks gets an error, not a silent 1 or 3,600. A trailing flag with no value
/// is an error too, unlike the lenient `--seed`-style readers.
fn lock_lease_ticks_arg(args: &[String]) -> Result<Option<u64>, String> {
    const FLAG: &str = "--lock-lease-ticks";
    let prefixed = format!("{FLAG}=");
    for (index, argument) in args.iter().enumerate() {
        if argument.starts_with(&prefixed) {
            return Err(format!(
                "{FLAG} does not accept `=`, pass `{FLAG} N` instead of `{argument}`"
            ));
        }
        if argument != FLAG {
            continue;
        }
        let Some(raw) = args.get(index + 1) else {
            return Err(format!(
                "{FLAG} requires a value in {MIN_BLUEPRINT_LOCK_LEASE_TICKS}..={MAX_BLUEPRINT_LOCK_LEASE_TICKS}"
            ));
        };
        let parsed = raw.parse::<u64>().map_err(|_| {
            format!(
                "{FLAG} must be an integer in {MIN_BLUEPRINT_LOCK_LEASE_TICKS}..={MAX_BLUEPRINT_LOCK_LEASE_TICKS}, got `{raw}`"
            )
        })?;
        if !(MIN_BLUEPRINT_LOCK_LEASE_TICKS..=MAX_BLUEPRINT_LOCK_LEASE_TICKS).contains(&parsed) {
            return Err(format!(
                "{FLAG} must be an integer in {MIN_BLUEPRINT_LOCK_LEASE_TICKS}..={MAX_BLUEPRINT_LOCK_LEASE_TICKS}, got `{raw}`"
            ));
        }
        return Ok(Some(parsed));
    }
    Ok(None)
}

/// Apply the CLI lock-lease choice to a served world.
///
/// Absent means "leave the `DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS` default in
/// place", so a run without the flag keeps the v0 lease. A supplied value is
/// already range-checked by [`lock_lease_ticks_arg`]; this is still process
/// configuration applied after any load, never a `ServerSave` field.
fn apply_lock_lease_ticks(world: &mut ServerWorld, requested: Option<u64>) -> u64 {
    if let Some(ticks) = requested {
        world.set_lock_lease_ticks(ticks);
    }
    world.lock_lease_ticks
}

/// Read `--content-ids` from an explicit argument list.
///
/// Mirrors [`arg_value`] but stays testable; a trailing flag with no value is
/// treated as absent, like the other key/value flags.
fn content_ids_arg(args: &[String]) -> Option<String> {
    args.iter()
        .position(|argument| argument == "--content-ids")
        .and_then(|index| args.get(index + 1))
        .cloned()
}

/// Tokenize a `--content-ids` value: split on commas, trim, drop empty entries.
///
/// This deliberately performs no id validation. [`ServerWorld::set_active_content_ids`]
/// is the single authority for trimming, validity, sorting, and deduplication,
/// so the CLI cannot drift from the in-process configuration.
fn parse_content_ids(raw: &str) -> Vec<String> {
    raw.split(',')
        .map(str::trim)
        .filter(|id| !id.is_empty())
        .map(str::to_string)
        .collect()
}

/// Apply a raw `--content-ids` value to a world.
///
/// An empty effective list or an invalid id is rejected by the world with
/// `content.invalid_registry` and leaves the previous registry untouched.
fn apply_content_ids(world: &mut ServerWorld, raw: &str) -> Result<(), Rejection> {
    let parsed = parse_content_ids(raw);
    let ids: Vec<&str> = parsed.iter().map(String::as_str).collect();
    world.set_active_content_ids(&ids)
}

/// Read `--content-registry` from an explicit argument list.
fn content_registry_arg(args: &[String]) -> Option<String> {
    args.iter()
        .position(|argument| argument == "--content-registry")
        .and_then(|index| args.get(index + 1))
        .cloned()
}

/// Stable D-042 code for a missing or unreadable manifest file.
const CONTENT_REGISTRY_IO: &str = "content.registry_io";

/// A D-042 registry startup failure with a stable code and human message.
#[derive(Debug, Clone, PartialEq, Eq)]
struct ContentRegistryStartupError {
    code: &'static str,
    message: String,
}

impl ContentRegistryStartupError {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    fn from_registry(error: ContentRegistryError) -> Self {
        Self::new(error.code(), error.to_string())
    }
}

/// Summary of one successful `--content-registry` startup application.
#[derive(Debug, Clone, PartialEq, Eq)]
struct ContentRegistryReport {
    /// Number of entries in the manifest (excluding implicit `base`).
    manifest_ids: usize,
    /// Number of active ids after selection, including implicit `base`.
    selected: usize,
    /// Deterministic 16-hex summary of the selected registry.
    checksum: String,
}

/// Read a D-042 manifest with a hard 1 MiB bound.
///
/// File I/O failures use `content.registry_io`; an oversized or non-UTF-8 file
/// and every parser/validator failure use the parser's stable code.
fn read_content_registry_manifest(
    path: &Path,
) -> Result<ContentRegistryManifest, ContentRegistryStartupError> {
    let io_error = |error: std::io::Error| {
        ContentRegistryStartupError::new(
            CONTENT_REGISTRY_IO,
            format!("read {}: {error}", path.display()),
        )
    };
    let file = std::fs::File::open(path).map_err(io_error)?;
    let mut bytes = Vec::new();
    file.take((MAX_CONTENT_REGISTRY_BYTES as u64) + 1)
        .read_to_end(&mut bytes)
        .map_err(io_error)?;
    if bytes.len() > MAX_CONTENT_REGISTRY_BYTES {
        return Err(ContentRegistryStartupError::new(
            "content.invalid_registry",
            format!("manifest exceeds {MAX_CONTENT_REGISTRY_BYTES} bytes"),
        ));
    }
    let json = std::str::from_utf8(&bytes).map_err(|_| {
        ContentRegistryStartupError::new("content.invalid_registry", "manifest is not valid UTF-8")
    })?;
    parse_content_registry_manifest(json).map_err(ContentRegistryStartupError::from_registry)
}

/// Resolve the active ids from the manifest catalog.
///
/// Without a requested list the whole catalog is selected (base plus every
/// manifest entry). With `--content-ids` the list is a requested subset passed
/// through [`ContentRegistryManifest::select`], which owns `base` handling,
/// namespace matching, sorting, and deduplication.
fn select_content_registry_ids(
    manifest: &ContentRegistryManifest,
    requested: Option<&str>,
) -> Result<Vec<String>, ContentRegistryStartupError> {
    match requested {
        Some(raw) => {
            let parsed = parse_content_ids(raw);
            let requested: Vec<&str> = parsed.iter().map(String::as_str).collect();
            manifest
                .select(&requested)
                .map_err(ContentRegistryStartupError::from_registry)
        }
        None => Ok(manifest.implicit_ids()),
    }
}

/// Resolve a manifest and its selected ids without touching a world.
///
/// This is the shared parsing/selection path for `--listen` and
/// `--check-content-registry`, so both modes print the same summary for the
/// same inputs. The returned ids are already normalized by
/// [`ContentRegistryManifest::select`] / [`ContentRegistryManifest::implicit_ids`].
fn plan_content_registry(
    path: &Path,
    requested: Option<&str>,
) -> Result<
    (ContentRegistryManifest, Vec<String>, ContentRegistryReport),
    ContentRegistryStartupError,
> {
    let manifest = read_content_registry_manifest(path)?;
    let selected = select_content_registry_ids(&manifest, requested)?;
    let checksum = content_registry_checksum(&manifest, &selected);
    let report = ContentRegistryReport {
        manifest_ids: manifest.ids.len(),
        selected: selected.len(),
        checksum,
    };
    Ok((manifest, selected, report))
}

/// Apply an opt-in D-042 manifest to a served world.
///
/// This is process configuration: it reads one operator-supplied file, selects
/// active ids, and replaces the world's content registry. It does not touch the
/// save, protocol, or world checksum. A failed call leaves the world untouched.
fn apply_content_registry(
    world: &mut ServerWorld,
    path: &Path,
    requested: Option<&str>,
) -> Result<ContentRegistryReport, ContentRegistryStartupError> {
    let (manifest, selected, report) = plan_content_registry(path, requested)?;
    let ids: Vec<&str> = selected.iter().map(String::as_str).collect();
    world
        .set_active_content_ids(&ids)
        .map_err(|rejection| ContentRegistryStartupError::new(rejection.code, rejection.message))?;
    world
        .set_active_content_registry(manifest)
        .map_err(|rejection| ContentRegistryStartupError::new(rejection.code, rejection.message))?;
    Ok(report)
}

/// Maximum characters of a content-check JSON error message.
const CONTENT_CHECK_JSON_ERROR_CHARS: usize = 512;

/// Bound a content-check JSON error without splitting a char.
fn bounded_content_json_message(message: &str) -> String {
    let mut chars = message.chars();
    let mut bounded: String = chars
        .by_ref()
        .take(CONTENT_CHECK_JSON_ERROR_CHARS)
        .collect();
    if chars.next().is_some() {
        for _ in 0..3 {
            bounded.pop();
        }
        bounded.push_str("...");
    }
    bounded
}

/// Deterministic single-line error JSON for content validation modes.
#[derive(serde::Serialize)]
struct ContentCheckErrorJson<'a> {
    status: &'static str,
    code: &'a str,
    message: &'a str,
}

/// Print the bounded JSON error object for content validation modes.
fn print_content_check_error_json(code: &str, message: &str) {
    let bounded = bounded_content_json_message(message);
    let payload = ContentCheckErrorJson {
        status: "error",
        code,
        message: &bounded,
    };
    println!(
        "{}",
        serde_json::to_string(&payload).expect("content error JSON is serializable")
    );
}

/// Single-line success JSON for `--check-content-registry --json`.
#[derive(serde::Serialize)]
struct ContentRegistryCheckJson<'a> {
    status: &'static str,
    path: &'a str,
    ids: usize,
    selected: usize,
    checksum: &'a str,
    active_ids: &'a [String],
}

/// Validate a manifest/selection without starting the server.
///
/// Parses the same `--content-registry` / `--content-ids` arguments as the
/// listen path, prints the same `SERVER_CONTENT_REGISTRY` and `SERVER_CONTENT`
/// lines, and exits 0. This mode never binds a socket, loads a save, or creates
/// a world; `--listen`, `--once`, and `--save` are deliberately ignored so one
/// argument set can be checked in CI and then reused to start the server.
///
/// With `--json`, stdout carries one deterministic single-line JSON object
/// instead of the two human markers; failures still print the human marker on
/// stderr and add a bounded JSON error object on stdout.
fn run_content_registry_check(args: &[String]) -> ! {
    let json = args.iter().skip(1).any(|argument| argument == "--json");
    let Some(raw_path) = content_registry_arg(args) else {
        let message = "--check-content-registry requires --content-registry PATH";
        eprintln!(
            "SERVER_CONTENT_REGISTRY status=error code=content.registry_required error={message}"
        );
        if json {
            print_content_check_error_json("content.registry_required", message);
        }
        std::process::exit(2);
    };
    match plan_content_registry(Path::new(&raw_path), content_ids_arg(args).as_deref()) {
        Ok((_manifest, selected, report)) => {
            if json {
                let payload = ContentRegistryCheckJson {
                    status: "ok",
                    path: &raw_path,
                    ids: report.manifest_ids,
                    selected: report.selected,
                    checksum: &report.checksum,
                    active_ids: &selected,
                };
                println!(
                    "{}",
                    serde_json::to_string(&payload).expect("content registry JSON is serializable")
                );
            } else {
                println!(
                    "SERVER_CONTENT_REGISTRY status=ok path={} ids={} selected={} checksum={}",
                    raw_path, report.manifest_ids, report.selected, report.checksum
                );
                println!("SERVER_CONTENT status=ok ids={}", selected.join(","));
            }
        }
        Err(error) => {
            eprintln!(
                "SERVER_CONTENT_REGISTRY status=error code={} error={}",
                error.code, error.message
            );
            if json {
                print_content_check_error_json(error.code, &error.message);
            }
            std::process::exit(2);
        }
    }
    std::process::exit(0)
}

/// Stable CLI code for `--check-content-packs` without a directory.
const CONTENT_PACKS_REQUIRED: &str = "content.packs_required";

/// Stable CLI code for a malformed pack-check option (`--flag=VALUE`, dangling).
const CONTENT_PACKS_ARGUMENT_INVALID: &str = "content.packs_argument_invalid";

/// A content-pack startup failure with a stable `content.*`/`docs.*` code.
#[derive(Debug, Clone, PartialEq, Eq)]
struct ContentPacksStartupError {
    code: &'static str,
    message: String,
}

impl ContentPacksStartupError {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

/// Summary of one successful `--check-content-packs` / `--content-packs` run.
#[derive(Debug, Clone, PartialEq, Eq)]
struct ContentPacksReport {
    packs: usize,
    materials: usize,
    props: usize,
    rooms: usize,
    recipes: usize,
    buildings: usize,
    tech: usize,
    order: Vec<String>,
}

impl ContentPacksReport {
    /// The exact one-line `SERVER_CONTENT_PACKS ... status=ok` marker.
    fn marker(&self) -> String {
        format!(
            "SERVER_CONTENT_PACKS packs={} materials={} props={} rooms={} recipes={} buildings={} tech={} order={} status=ok",
            self.packs,
            self.materials,
            self.props,
            self.rooms,
            self.recipes,
            self.buildings,
            self.tech,
            self.order.join(",")
        )
    }
}

/// Optional live-pack identity in `--check-content-packs --json`.
#[derive(serde::Serialize)]
struct ContentLiveJson {
    pack: String,
    version: String,
    definitions: usize,
    checksum: String,
}

/// Single-line success JSON for `--check-content-packs --json`.
#[derive(serde::Serialize)]
struct ContentPacksCheckJson<'a> {
    status: &'static str,
    packs: usize,
    materials: usize,
    props: usize,
    rooms: usize,
    recipes: usize,
    buildings: usize,
    tech: usize,
    order: &'a [String],
    #[serde(skip_serializing_if = "Option::is_none")]
    live: Option<ContentLiveJson>,
}

/// Discover, order, and merge every pack under `dir` without applying it.
///
/// This is the same read-only path used by `--check-content-packs` and
/// `--content-packs`: it validates manifests, dependency order, and the six
/// content documents (`materials.json`, `props.json`, `rooms.json`,
/// `recipes.json`, `buildings.json`, `tech.json`), and the merged cross-pack
/// references, matching `townsmith-content validate`. It never selects a
/// registry, loads a save, or mutates a world, so a broken pack fails closed
/// before the listen mode binds a socket.
fn plan_content_packs(dir: &Path) -> Result<ContentPacksReport, ContentPacksStartupError> {
    let packs = discover_packs(dir)
        .map_err(|error| ContentPacksStartupError::new(error.code(), error.to_string()))?;
    let order = resolve_load_order(&packs)
        .map_err(|error| ContentPacksStartupError::new(error.code(), error.to_string()))?;
    let documents = merge_content_documents(&packs)
        .map_err(|error| ContentPacksStartupError::new(error.code(), error.to_string()))?;
    documents
        .content_documents()
        .validate_references()
        .map_err(|error| ContentPacksStartupError::new(error.code(), error.to_string()))?;
    Ok(ContentPacksReport {
        packs: packs.len(),
        materials: documents.materials().count(),
        props: documents.props().count(),
        rooms: documents.rooms().count(),
        recipes: documents.recipes().count(),
        buildings: documents.buildings().count(),
        tech: documents.tech().count(),
        order,
    })
}

/// One opt-in live pack resolved at startup (D-045).
#[derive(Debug, Clone)]
struct LivePack {
    identity: ContentIdentity,
    definitions: usize,
    runtime: Arc<RuntimeContent>,
}

/// Resolve exactly one pack and build its runtime definition set.
///
/// The base layer in this slice is empty: the server's built-in content is not
/// yet expressed as documents. The live pack is validated and checksummed as a
/// standalone layer, which is what the save identity records.
fn plan_live_pack(dir: &Path, pack_id: &str) -> Result<LivePack, ContentPacksStartupError> {
    let packs = discover_packs(dir)
        .map_err(|error| ContentPacksStartupError::new(error.code(), error.to_string()))?;
    let pack = packs
        .iter()
        .find(|pack| pack.id == pack_id)
        .ok_or_else(|| {
            ContentPacksStartupError::new(
                "content.live_pack_missing",
                format!("no pack with id `{pack_id}` under {}", dir.display()),
            )
        })?;
    let documents = merge_content_documents(std::slice::from_ref(pack))
        .map_err(|error| ContentPacksStartupError::new(error.code(), error.to_string()))?;
    let base = ContentDocuments::empty();
    let runtime = RuntimeContent::build(&base, Some(&documents.content_documents()))
        .map_err(|error| ContentPacksStartupError::new(error.code(), error.to_string()))?;
    Ok(LivePack {
        identity: ContentIdentity {
            pack_id: pack.id.clone(),
            pack_version: pack.version.clone(),
            documents_checksum: runtime.documents_checksum(),
        },
        definitions: runtime.definition_counts().total(),
        runtime: Arc::new(runtime),
    })
}

/// Resolve optional `--content-packs` / `--live-pack` startup options.
///
/// Shared by the listen mode and the standalone `--load` path so both enforce
/// the same D-045 configured identity. Prints the existing startup markers and
/// exits 2 on a malformed pack or option before a save is loaded or a socket
/// is bound.
fn resolve_live_pack(args: &[String]) -> Option<LivePack> {
    match key_value_arg(args, "--content-packs") {
        Ok(None) => {
            if let Ok(Some(_)) = key_value_arg(args, "--live-pack") {
                eprintln!(
                    "SERVER_CONTENT_LIVE status=error code={CONTENT_PACKS_REQUIRED} \
                     message=--live-pack requires --content-packs DIR"
                );
                std::process::exit(2);
            }
            None
        }
        Ok(Some(raw_path)) => match plan_content_packs(Path::new(&raw_path)) {
            Ok(report) => {
                println!("{}", report.marker());
                match key_value_arg(args, "--live-pack") {
                    Ok(None) => None,
                    Ok(Some(pack_id)) => match plan_live_pack(Path::new(&raw_path), &pack_id) {
                        Ok(live) => {
                            println!(
                                "SERVER_CONTENT_LIVE pack={} version={} definitions={} checksum={} status=ok",
                                live.identity.pack_id,
                                live.identity.pack_version,
                                live.definitions,
                                live.identity.documents_checksum
                            );
                            Some(live)
                        }
                        Err(error) => {
                            eprintln!(
                                "SERVER_CONTENT_LIVE status=error code={} message={}",
                                error.code, error.message
                            );
                            std::process::exit(2);
                        }
                    },
                    Err(message) => {
                        eprintln!(
                            "SERVER_CONTENT_LIVE status=error code={CONTENT_PACKS_ARGUMENT_INVALID} \
                             message={message}"
                        );
                        std::process::exit(2);
                    }
                }
            }
            Err(error) => {
                eprintln!(
                    "SERVER_CONTENT_PACKS status=error code={} message={}",
                    error.code, error.message
                );
                std::process::exit(2);
            }
        },
        Err(message) => {
            eprintln!(
                "SERVER_CONTENT_PACKS status=error code={CONTENT_PACKS_ARGUMENT_INVALID} \
                 message={message}"
            );
            std::process::exit(2);
        }
    }
}

/// Check a loaded save against the configured live pack (strict mode).
///
/// A live server refuses a base-only save, and a base server refuses a live
/// save; a different pack, version, or checksum is also a mismatch.
#[cfg(test)]
fn check_live_identity(
    live: Option<&ContentIdentity>,
    saved: Option<&ContentIdentity>,
) -> Result<(), (&'static str, String)> {
    content_load_mode(live, saved, false)
        .map(|_| ())
        .map_err(|error| (error.code(), error.to_string()))
}

/// Apply the D-035 content load policy to a restored world.
///
/// On a strict failure this prints the same `SERVER_SAVE status=error
/// action=load` marker as the existing listener load path and exits 1. On a
/// read-only missing/mismatch acceptance it sets the explicit world flag,
/// retains the recorded identity, and prints one startup marker naming the
/// mode and recorded identity.
fn apply_loaded_content_policy(
    world: &mut ServerWorld,
    live: Option<&ContentIdentity>,
    accept_missing_content: bool,
) -> ContentLoadMode {
    let mode = match content_load_mode(live, world.content.as_ref(), accept_missing_content) {
        Ok(mode) => mode,
        Err(error) => {
            eprintln!(
                "SERVER_SAVE status=error action=load code={} error={error}",
                error.code()
            );
            std::process::exit(1);
        }
    };
    world.set_content_read_only(mode.read_only());
    if mode.read_only() {
        if let Some(saved) = world.content.as_ref() {
            println!(
                "SERVER_CONTENT_READ_ONLY status=ok mode=read_only content_read_only=true reason={} pack={} version={} checksum={}",
                mode.reason().unwrap_or("missing"),
                saved.pack_id,
                saved.pack_version,
                saved.documents_checksum
            );
        }
    }
    mode
}

/// Validate pack content documents without starting the server.
///
/// Parses only `--check-content-packs DIR`, prints the same
/// `SERVER_CONTENT_PACKS` line as the listen mode, and exits 0. This mode never
/// binds a socket, loads a save, or creates a world; `--listen`, `--once`, and
/// `--save` are deliberately ignored so one argument set can be checked in CI
/// and then reused to start the server.
fn run_content_packs_check(args: &[String]) -> ! {
    let json = args.iter().skip(1).any(|argument| argument == "--json");
    let raw_path = match key_value_arg(args, "--check-content-packs") {
        Ok(Some(path)) if path != "--json" => path,
        Ok(Some(_)) | Ok(None) => {
            let message = "--check-content-packs requires DIR";
            eprintln!(
                "SERVER_CONTENT_PACKS status=error code={CONTENT_PACKS_REQUIRED} message={message}"
            );
            if json {
                print_content_check_error_json(CONTENT_PACKS_REQUIRED, message);
            }
            std::process::exit(2);
        }
        Err(message) => {
            eprintln!(
                "SERVER_CONTENT_PACKS status=error code={CONTENT_PACKS_ARGUMENT_INVALID} \
                 message={message}"
            );
            if json {
                print_content_check_error_json(CONTENT_PACKS_ARGUMENT_INVALID, &message);
            }
            std::process::exit(2);
        }
    };
    match plan_content_packs(Path::new(&raw_path)) {
        Ok(report) => {
            let mut live_json = None;
            let live_marker = match key_value_arg(args, "--live-pack") {
                Ok(None) => None,
                Ok(Some(pack_id)) => match plan_live_pack(Path::new(&raw_path), &pack_id) {
                    Ok(live) => {
                        let marker = format!(
                            "SERVER_CONTENT_LIVE pack={} version={} definitions={} checksum={} status=ok",
                            live.identity.pack_id,
                            live.identity.pack_version,
                            live.definitions,
                            live.identity.documents_checksum
                        );
                        if json {
                            live_json = Some(ContentLiveJson {
                                pack: live.identity.pack_id.clone(),
                                version: live.identity.pack_version.clone(),
                                definitions: live.definitions,
                                checksum: live.identity.documents_checksum.clone(),
                            });
                        }
                        Some(marker)
                    }
                    Err(error) => {
                        eprintln!(
                            "SERVER_CONTENT_LIVE status=error code={} message={}",
                            error.code, error.message
                        );
                        if json {
                            print_content_check_error_json(error.code, &error.message);
                        }
                        std::process::exit(2);
                    }
                },
                Err(message) => {
                    eprintln!(
                        "SERVER_CONTENT_LIVE status=error code={CONTENT_PACKS_ARGUMENT_INVALID} \
                         message={message}"
                    );
                    if json {
                        print_content_check_error_json(CONTENT_PACKS_ARGUMENT_INVALID, &message);
                    }
                    std::process::exit(2);
                }
            };
            if json {
                let payload = ContentPacksCheckJson {
                    status: "ok",
                    packs: report.packs,
                    materials: report.materials,
                    props: report.props,
                    rooms: report.rooms,
                    recipes: report.recipes,
                    buildings: report.buildings,
                    tech: report.tech,
                    order: &report.order,
                    live: live_json,
                };
                println!(
                    "{}",
                    serde_json::to_string(&payload).expect("content packs JSON is serializable")
                );
            } else {
                println!("{}", report.marker());
                if let Some(marker) = live_marker {
                    println!("{marker}");
                }
            }
            std::process::exit(0);
        }
        Err(error) => {
            eprintln!(
                "SERVER_CONTENT_PACKS status=error code={} message={}",
                error.code, error.message
            );
            if json {
                print_content_check_error_json(error.code, &error.message);
            }
            std::process::exit(2);
        }
    }
}

fn fnv1a64(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// Deterministic 16-hex summary of the selected active registry.
///
/// The summary is built from sorted active ids plus each manifest entry's kind,
/// namespace, and checksum; `base` is implicit. File bytes, file order, and the
/// path are excluded, so two runs over equivalent catalogs agree.
fn content_registry_checksum(manifest: &ContentRegistryManifest, selected: &[String]) -> String {
    let mut summary = String::new();
    for id in selected {
        if id == BASE_CONTENT_ID {
            summary.push_str("base\tbase\t\t\n");
            continue;
        }
        if let Some(entry) = manifest.ids.iter().find(|entry| entry.id == *id) {
            summary.push_str(&entry.id);
            summary.push('\t');
            summary.push_str(entry.kind.as_str());
            summary.push('\t');
            summary.push_str(entry.namespace.as_deref().unwrap_or(""));
            summary.push('\t');
            summary.push_str(entry.checksum.as_deref().unwrap_or(""));
            summary.push('\n');
        }
    }
    format!("{:016x}", fnv1a64(summary.as_bytes()))
}

/// Environment variable `--account-add` reads when the operator does not pass
/// `--account-password-env`.
///
/// There is deliberately no prompt and no command-line password: a password on
/// `argv` is visible to every local process. The variable is only read by
/// provisioning, never by a served session.
const ACCOUNT_PASSWORD_ENV: &str = "TOWNSMITH_ACCOUNT_PASSWORD";

/// Stable CLI code for `--account-add` without a usable `--accounts PATH`.
const ACCOUNT_PATH_REQUIRED: &str = "account.path_required";

/// Stable CLI code for a missing/empty provisioning password variable.
const ACCOUNT_PASSWORD_MISSING: &str = "account.password_missing";

/// Stable CLI code for a malformed account option (`--flag=VALUE`, dangling).
const ACCOUNT_ARGUMENT_INVALID: &str = "account.argument_invalid";

/// The canonical empty v1 account document.
///
/// `--account-add` starts here when the target file does not exist yet, so the
/// first record and every later one share the same validated format.
const EMPTY_ACCOUNT_FILE: &str = r#"{"format_version":1,"accounts":[]}"#;

/// One successful `--account-add` provisioning step.
#[derive(Debug, Clone, PartialEq, Eq)]
struct AccountAddReport {
    account_id: String,
    display_name: String,
    role: AccountRole,
    accounts: usize,
    path: PathBuf,
}

/// Read a space-separated key/value flag from an explicit argument list.
///
/// `--flag=VALUE` is rejected instead of ignored: an ignored `--accounts=PATH`
/// would start a listener with no account store, which is the wrong failure for
/// a security-config option. A trailing flag is an error too.
fn key_value_arg(args: &[String], flag: &str) -> Result<Option<String>, String> {
    let prefixed = format!("{flag}=");
    for (index, argument) in args.iter().enumerate() {
        if argument.starts_with(&prefixed) {
            return Err(format!(
                "{flag} does not accept `=`, pass `{flag} VALUE` instead of `{argument}`"
            ));
        }
        if argument != flag {
            continue;
        }
        let Some(value) = args.get(index + 1) else {
            return Err(format!("{flag} requires a value"));
        };
        return Ok(Some(value.clone()));
    }
    Ok(None)
}

/// Trim and lowercase a display name.
///
/// This is the same key [`AccountStore`] uses for display-name uniqueness, so a
/// provisioning id and the store's duplicate check agree on what "the same
/// name" means.
fn account_name_key(display_name: &str) -> String {
    display_name.trim().to_lowercase()
}

/// Derive a stable `local:<32 hex>` id from a display name.
///
/// The id is a BLAKE3 digest of a v1 domain tag and the normalized label:
/// provisioning `Ada` twice resolves to the same identity, so the second call
/// is a duplicate rather than a second account, and two runs over the same name
/// produce the same id. The id is not a secret (it appears in audit output and
/// in the account file); the password hash never feeds it, and no hash is ever
/// printed.
fn deterministic_account_id(display_name: &str) -> Result<AccountId, AuthError> {
    let mut hasher = blake3::Hasher::new();
    hasher.update(b"townsmith.local-account.v1\0");
    hasher.update(account_name_key(display_name).as_bytes());
    let digest = hasher.finalize();
    let mut id = String::with_capacity("local:".len() + 32);
    id.push_str("local:");
    for byte in &digest.as_bytes()[..16] {
        write!(id, "{byte:02x}").expect("writing to a String cannot fail");
    }
    AccountId::parse(&id)
}

/// An empty, validated v1 store.
fn empty_account_store() -> Result<AccountStore, AuthError> {
    AccountStore::parse(EMPTY_ACCOUNT_FILE)
}

/// Add one deterministic local account to `path` and write it back at `0600`.
///
/// A missing file starts from [`EMPTY_ACCOUNT_FILE`]; an existing file is
/// loaded and validated first, so a corrupt, insecure, or duplicate record is
/// never overwritten. A duplicate id or label is
/// [`townsmith_server::auth::codes::ACCOUNT_DUPLICATE`] and leaves the file
/// untouched.
fn provision_account(
    display_name: &str,
    password: &str,
    role: AccountRole,
    now_secs: u64,
    path: &Path,
) -> Result<AccountAddReport, AuthError> {
    validate_display_name(display_name)?;
    let mut store = if path.exists() {
        AccountStore::load(path)?
    } else {
        empty_account_store()?
    };
    let record = AccountRecord {
        account_id: deterministic_account_id(display_name)?,
        display_name: display_name.trim().to_owned(),
        argon2id_hash: hash_password(password)?,
        created_at: now_secs.max(1),
        disabled: false,
        role,
    };
    let account_id = record.account_id.to_string();
    let display_name = record.display_name.clone();
    let role = record.role;
    store.insert(record)?;
    store.write(path)?;
    Ok(AccountAddReport {
        account_id,
        display_name,
        role,
        accounts: store.len(),
        path: path.to_path_buf(),
    })
}

/// Server clock in seconds, never zero (a zero `created_at` is rejected).
fn clock_secs() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(1, |elapsed| elapsed.as_secs().max(1))
}

/// The stable `--accounts` startup marker.
fn accounts_marker(store: &AccountStore) -> String {
    let roles = store.role_counts();
    format!(
        "SERVER_ACCOUNTS accounts={} roles=viewer:{} mayor:{} admin:{} status=ok",
        store.len(),
        roles.viewer,
        roles.mayor,
        roles.admin
    )
}

fn print_accounts_marker(store: &AccountStore) {
    println!("{}", accounts_marker(store));
}

/// Maximum characters of a `--account-add --json` error detail.
const ACCOUNT_ADD_JSON_ERROR_CHARS: usize = 512;

/// Deterministic JSON error object for `--account-add --json` failures.
///
/// The human marker still goes to stderr; stdout carries one parseable object
/// with stable keys, matching the other operator JSON modes.
#[derive(serde::Serialize)]
struct AccountAddErrorJson<'a> {
    status: &'static str,
    code: &'a str,
    error: &'a str,
}

fn bounded_account_add_error(message: &str) -> String {
    let mut chars = message.chars();
    let mut bounded: String = chars.by_ref().take(ACCOUNT_ADD_JSON_ERROR_CHARS).collect();
    if chars.next().is_some() {
        for _ in 0..3 {
            bounded.pop();
        }
        bounded.push_str("...");
    }
    bounded
}

/// Print the `SERVER_ACCOUNT_ADD` failure marker, optional bounded JSON error,
/// and exit 2.
fn account_add_error(json: bool, code: &str, message: &str) -> ! {
    eprintln!("SERVER_ACCOUNT_ADD status=error code={code} error={message}");
    if json {
        let bounded = bounded_account_add_error(message);
        let payload = AccountAddErrorJson {
            status: "error",
            code,
            error: &bounded,
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("account add error JSON is serializable")
        );
    }
    std::process::exit(2)
}

/// Single-line success JSON for `--account-add --json`.
#[derive(serde::Serialize)]
struct AccountAddJson {
    status: &'static str,
    account_id: String,
    name: String,
    role: &'static str,
    accounts: usize,
    path: String,
}

/// Strictly parsed `--account-add` invocation.
#[derive(Debug, Clone, PartialEq, Eq)]
struct AccountAddOptions {
    name: String,
    path: PathBuf,
    role: AccountRole,
    password_env: String,
    json: bool,
}

/// Strictly parse `--account-add NAME --accounts PATH [--role ROLE]
/// [--account-password-env VAR] [--json]`.
///
/// Unknown flags, `--flag=VALUE` spellings, duplicate flags (including
/// duplicate `--role` and duplicate `--json`), dangling values, and invalid
/// roles are rejected before any password environment read or account store
/// access. `--role` and `--json` are valid only for this provisioning mode;
/// `--role` defaults to `mayor` when omitted.
fn parse_account_add_options(args: &[String]) -> Result<AccountAddOptions, AccountCliArgError> {
    let mut name: Option<String> = None;
    let mut path: Option<PathBuf> = None;
    let mut role: Option<AccountRole> = None;
    let mut password_env: Option<String> = None;
    let mut json = false;
    let mut iter = args.iter().skip(1);
    while let Some(argument) = iter.next() {
        match argument.as_str() {
            "--account-add" => {
                if name.is_some() {
                    return Err(AccountCliArgError::argument(
                        "--account-add may be supplied only once",
                    ));
                }
                name = Some(account_cli_next_value(
                    &mut iter,
                    "--account-add",
                    "a name",
                )?);
            }
            "--accounts" => {
                if path.is_some() {
                    return Err(AccountCliArgError::argument(
                        "--accounts may be supplied only once",
                    ));
                }
                path = Some(PathBuf::from(account_cli_next_value(
                    &mut iter,
                    "--accounts",
                    "a path",
                )?));
            }
            "--role" => {
                if role.is_some() {
                    return Err(AccountCliArgError::argument(
                        "--role may be supplied only once",
                    ));
                }
                let raw_role = account_cli_next_value(&mut iter, "--role", "a role")?;
                let parsed = AccountRole::parse(&raw_role).map_err(|error| AccountCliArgError {
                    code: error.code(),
                    message: error.message().to_string(),
                })?;
                role = Some(parsed);
            }
            "--account-password-env" => {
                if password_env.is_some() {
                    return Err(AccountCliArgError::argument(
                        "--account-password-env may be supplied only once",
                    ));
                }
                password_env = Some(account_cli_next_value(
                    &mut iter,
                    "--account-password-env",
                    "a variable name",
                )?);
            }
            "--json" => {
                if json {
                    return Err(AccountCliArgError::argument(
                        "--json may be supplied only once",
                    ));
                }
                json = true;
            }
            value if value.starts_with("--json=") => {
                return Err(AccountCliArgError::argument(format!(
                    "--json is a presence flag, does not accept `=`, got `{value}`"
                )));
            }
            value
                if value.starts_with("--account-add=")
                    || value.starts_with("--accounts=")
                    || value.starts_with("--role=")
                    || value.starts_with("--account-password-env=") =>
            {
                return Err(AccountCliArgError::argument(format!(
                    "flags do not accept `=`, got `{value}`"
                )));
            }
            value => {
                return Err(AccountCliArgError::argument(format!(
                    "unexpected argument `{value}`"
                )));
            }
        }
    }
    let Some(name) = name else {
        return Err(AccountCliArgError::argument(
            "--account-add NAME is required",
        ));
    };
    let Some(path) = path else {
        return Err(AccountCliArgError {
            code: ACCOUNT_PATH_REQUIRED,
            message: "--account-add requires --accounts PATH".to_string(),
        });
    };
    Ok(AccountAddOptions {
        name,
        path,
        role: role.unwrap_or_default(),
        password_env: password_env.unwrap_or_else(|| ACCOUNT_PASSWORD_ENV.to_string()),
        json,
    })
}

/// `--account-add NAME --accounts PATH [--role viewer|mayor|admin] [--json]`:
/// provision one account, print a hash-free marker or JSON object, and exit 0.
///
/// This is an operator mode. It never serves, never binds, and never writes a
/// world save; a failed provisioning attempt exits 2 and leaves the file as it
/// was. Omitting `--role` keeps the legacy default `mayor` record (serialized
/// without a `role` field, exactly like existing accounts).
fn run_account_add(args: &[String]) -> ! {
    let json_requested = args.iter().skip(1).any(|argument| argument == "--json");
    let options = match parse_account_add_options(args) {
        Ok(options) => options,
        Err(error) => account_add_error(json_requested, error.code, &error.message),
    };
    let password = match std::env::var(&options.password_env) {
        Ok(password) if !password.is_empty() => password,
        _ => account_add_error(
            options.json,
            ACCOUNT_PASSWORD_MISSING,
            &format!(
                "set the password environment variable {}; there is no prompt",
                options.password_env
            ),
        ),
    };
    match provision_account(
        &options.name,
        &password,
        options.role,
        clock_secs(),
        &options.path,
    ) {
        Ok(report) => {
            // Id, label, role, and count only: the hash, the password, and the
            // salt never reach stdout or stderr.
            if options.json {
                let payload = AccountAddJson {
                    status: "ok",
                    account_id: report.account_id,
                    name: report.display_name,
                    role: report.role.as_str(),
                    accounts: report.accounts,
                    path: report.path.display().to_string(),
                };
                println!(
                    "{}",
                    serde_json::to_string(&payload).expect("account add JSON is serializable")
                );
            } else {
                println!(
                    "SERVER_ACCOUNT_ADD account_id={} name={} accounts={} status=ok path={}",
                    report.account_id,
                    report.display_name,
                    report.accounts,
                    report.path.display()
                );
            }
            std::process::exit(0);
        }
        Err(error) => account_add_error(options.json, error.code(), error.message()),
    }
}

/// One parsed offline account-management invocation.
#[derive(Debug, Clone, PartialEq, Eq)]
enum AccountCliMode {
    List,
    Remove { name: String },
    SetRole { name: String, role: AccountRole },
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct AccountCliOptions {
    mode: AccountCliMode,
    path: PathBuf,
    json: bool,
}

/// Stable code and message for a rejected account CLI argument list.
struct AccountCliArgError {
    code: &'static str,
    message: String,
}

impl AccountCliArgError {
    fn argument(message: impl Into<String>) -> Self {
        Self {
            code: ACCOUNT_ARGUMENT_INVALID,
            message: message.into(),
        }
    }
}

/// Pick the marker that names the requested account mode.
///
/// Used only before a strict parse can fail, so a malformed flag still reports
/// the marker of the command the operator typed.
fn account_cli_marker(args: &[String]) -> &'static str {
    if args.iter().skip(1).any(|argument| {
        argument == "--account-set-role" || argument.starts_with("--account-set-role=")
    }) {
        "SERVER_ACCOUNT_ROLE"
    } else if args
        .iter()
        .skip(1)
        .any(|argument| argument == "--account-remove" || argument.starts_with("--account-remove="))
    {
        "SERVER_ACCOUNT_REMOVE"
    } else {
        "SERVER_ACCOUNT_LIST"
    }
}

fn account_cli_next_value<'a>(
    iter: &mut impl Iterator<Item = &'a String>,
    flag: &str,
    what: &str,
) -> Result<String, AccountCliArgError> {
    let Some(value) = iter.next() else {
        return Err(AccountCliArgError::argument(format!(
            "{flag} requires {what}"
        )));
    };
    if value.starts_with("--") {
        return Err(AccountCliArgError::argument(format!(
            "{flag} requires {what}, got `{value}`"
        )));
    }
    Ok(value.clone())
}

/// Strictly parse `--account-list|--account-remove|--account-set-role`.
///
/// Unknown flags, `--flag=VALUE` spellings, duplicate modes, and dangling
/// values are rejected before any account file is read or written. `--accounts
/// PATH` and `--json` may appear in any order.
fn parse_account_cli_options(args: &[String]) -> Result<AccountCliOptions, AccountCliArgError> {
    let mut mode: Option<AccountCliMode> = None;
    let mut path: Option<PathBuf> = None;
    let mut json = false;
    let mut iter = args.iter().skip(1).peekable();
    while let Some(argument) = iter.next() {
        match argument.as_str() {
            "--account-list" => {
                if mode.is_some() {
                    return Err(AccountCliArgError::argument(
                        "exactly one account mode flag may be supplied",
                    ));
                }
                mode = Some(AccountCliMode::List);
            }
            "--account-remove" => {
                if mode.is_some() {
                    return Err(AccountCliArgError::argument(
                        "exactly one account mode flag may be supplied",
                    ));
                }
                let name = account_cli_next_value(&mut iter, "--account-remove", "a name")?;
                mode = Some(AccountCliMode::Remove { name });
            }
            "--account-set-role" => {
                if mode.is_some() {
                    return Err(AccountCliArgError::argument(
                        "exactly one account mode flag may be supplied",
                    ));
                }
                let name = account_cli_next_value(&mut iter, "--account-set-role", "a name")?;
                let raw_role = account_cli_next_value(&mut iter, "--account-set-role", "a role")?;
                let role = AccountRole::parse(&raw_role).map_err(|error| AccountCliArgError {
                    code: error.code(),
                    message: error.message().to_string(),
                })?;
                mode = Some(AccountCliMode::SetRole { name, role });
            }
            "--accounts" => {
                if path.is_some() {
                    return Err(AccountCliArgError::argument(
                        "--accounts may be supplied only once",
                    ));
                }
                let value = account_cli_next_value(&mut iter, "--accounts", "a path")?;
                path = Some(PathBuf::from(value));
            }
            "--json" => json = true,
            value
                if value.starts_with("--account-list=")
                    || value.starts_with("--account-remove=")
                    || value.starts_with("--account-set-role=")
                    || value.starts_with("--accounts=") =>
            {
                return Err(AccountCliArgError::argument(format!(
                    "flags do not accept `=`, got `{value}`"
                )));
            }
            value => {
                return Err(AccountCliArgError::argument(format!(
                    "unexpected argument `{value}`"
                )));
            }
        }
    }
    let Some(mode) = mode else {
        return Err(AccountCliArgError::argument(
            "an account mode flag is required",
        ));
    };
    let Some(path) = path else {
        let flag = match mode {
            AccountCliMode::List => "--account-list",
            AccountCliMode::Remove { .. } => "--account-remove",
            AccountCliMode::SetRole { .. } => "--account-set-role",
        };
        return Err(AccountCliArgError {
            code: ACCOUNT_PATH_REQUIRED,
            message: format!("{flag} requires --accounts PATH"),
        });
    };
    Ok(AccountCliOptions { mode, path, json })
}

fn account_cli_error(marker: &str, code: &str, message: &str) -> ! {
    eprintln!("{marker} status=error code={code} error={message}");
    std::process::exit(2)
}

/// One hash-free JSON account row for `--account-list --json`.
#[derive(serde::Serialize)]
struct AccountListEntryJson {
    account_id: String,
    name: String,
    role: &'static str,
}

#[derive(serde::Serialize)]
struct AccountListJson {
    status: &'static str,
    path: String,
    count: usize,
    accounts: Vec<AccountListEntryJson>,
}

#[derive(serde::Serialize)]
struct AccountRemoveJson {
    status: &'static str,
    account_id: String,
    name: String,
    accounts: usize,
    path: String,
}

#[derive(serde::Serialize)]
struct AccountRoleJson {
    status: &'static str,
    account_id: String,
    name: String,
    role: &'static str,
    previous: &'static str,
    changed: bool,
    accounts: usize,
    path: String,
}

/// `--account-list --accounts PATH [--json]`: read-only account summary.
///
/// Loads and validates the file exactly like `--accounts` startup (0600 mode
/// on Unix, strict JSON/hash/role validation), prints one hash-free `ACCOUNT`
/// line per record in stable account-id order, then a summary marker. Missing,
/// insecure, corrupt, or duplicate files fail closed with exit 2; an empty
/// valid file is `accounts=0`. Never writes, binds, or loads a world.
fn run_account_list(options: &AccountCliOptions) -> ! {
    const MARKER: &str = "SERVER_ACCOUNT_LIST";
    let store = match AccountStore::load(&options.path) {
        Ok(store) => store,
        Err(error) => account_cli_error(MARKER, error.code(), error.message()),
    };
    let accounts: Vec<AccountListEntryJson> = store
        .iter()
        .map(|record| AccountListEntryJson {
            account_id: record.account_id.to_string(),
            name: record.display_name.clone(),
            role: record.role.as_str(),
        })
        .collect();
    if options.json {
        let payload = AccountListJson {
            status: "ok",
            path: options.path.display().to_string(),
            count: accounts.len(),
            accounts,
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("account list JSON is serializable")
        );
    } else {
        for account in &accounts {
            println!(
                "ACCOUNT account_id={} name={} role={}",
                account.account_id,
                quote_ban_reason(&account.name),
                account.role
            );
        }
        let roles = store.role_counts();
        println!(
            "{MARKER} status=ok accounts={} roles=viewer:{} mayor:{} admin:{} path={}",
            accounts.len(),
            roles.viewer,
            roles.mayor,
            roles.admin,
            options.path.display()
        );
    }
    std::process::exit(0);
}

/// `--account-remove NAME --accounts PATH [--json]`: remove one account.
///
/// The name is validated and matched case-insensitively after trimming. A
/// missing, invalid, or ambiguous name is refused without writing; a valid
/// removal rewrites the file atomically at mode `0600`, preserving every other
/// record, hash, and format field. Never binds or loads a world.
fn run_account_remove(options: &AccountCliOptions, name: &str) -> ! {
    const MARKER: &str = "SERVER_ACCOUNT_REMOVE";
    let mut store = match AccountStore::load(&options.path) {
        Ok(store) => store,
        Err(error) => account_cli_error(MARKER, error.code(), error.message()),
    };
    let record = match store.remove_by_display_name(name) {
        Ok(record) => record,
        Err(error) => account_cli_error(MARKER, error.code(), error.message()),
    };
    if let Err(error) = store.write(&options.path) {
        account_cli_error(MARKER, error.code(), error.message());
    }
    let accounts = store.len();
    if options.json {
        let payload = AccountRemoveJson {
            status: "ok",
            account_id: record.account_id.to_string(),
            name: record.display_name,
            accounts,
            path: options.path.display().to_string(),
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("account remove JSON is serializable")
        );
    } else {
        println!(
            "{MARKER} status=ok account_id={} name={} accounts={accounts} path={}",
            record.account_id,
            quote_ban_reason(&record.display_name),
            options.path.display()
        );
    }
    std::process::exit(0);
}

/// `--account-set-role NAME ROLE --accounts PATH [--json]`: change one role.
///
/// The role is parsed by [`AccountRole::parse`] (strict lowercase). The name
/// resolves case-insensitively after trimming; a missing or invalid name or
/// role is refused without writing. Setting the role an account already has is
/// an explicit `changed=0` no-op that does not rewrite the file. A real change
/// preserves credentials, hashes, and all other records and writes atomically
/// at mode `0600`. Never binds or loads a world.
fn run_account_set_role(options: &AccountCliOptions, name: &str, role: AccountRole) -> ! {
    const MARKER: &str = "SERVER_ACCOUNT_ROLE";
    let mut store = match AccountStore::load(&options.path) {
        Ok(store) => store,
        Err(error) => account_cli_error(MARKER, error.code(), error.message()),
    };
    let change = match store.set_role_by_display_name(name, role) {
        Ok(change) => change,
        Err(error) => account_cli_error(MARKER, error.code(), error.message()),
    };
    if change.changed {
        if let Err(error) = store.write(&options.path) {
            account_cli_error(MARKER, error.code(), error.message());
        }
    }
    let accounts = store.len();
    if options.json {
        let payload = AccountRoleJson {
            status: "ok",
            account_id: change.account_id.to_string(),
            name: change.display_name,
            role: change.role.as_str(),
            previous: change.previous.as_str(),
            changed: change.changed,
            accounts,
            path: options.path.display().to_string(),
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("account role JSON is serializable")
        );
    } else {
        println!(
            "{MARKER} status=ok account_id={} name={} role={} previous={} changed={} accounts={accounts} path={}",
            change.account_id,
            quote_ban_reason(&change.display_name),
            change.role.as_str(),
            change.previous.as_str(),
            u8::from(change.changed),
            options.path.display()
        );
    }
    std::process::exit(0);
}

/// Dispatch the strict offline account-management modes and exit.
///
/// Runs before `--account-add`, every smoke, any load, and any listener bind,
/// so one argument set never serves while an operator edits or inspects the
/// account file.
fn run_account_cli(args: &[String]) -> ! {
    let marker = account_cli_marker(args);
    let options = match parse_account_cli_options(args) {
        Ok(options) => options,
        Err(error) => account_cli_error(marker, error.code, &error.message),
    };
    match &options.mode {
        AccountCliMode::List => run_account_list(&options),
        AccountCliMode::Remove { name } => run_account_remove(&options, name),
        AccountCliMode::SetRole { name, role } => run_account_set_role(&options, name, *role),
    }
}

/// Print a moderation-CLI failure and, when `--json` was requested, one
/// deterministic bounded error object on stdout, then exit 2.
///
/// Every operator moderation mode shares this shape so a failed edit is
/// machine-readable and never leaves a half-written file behind. The stderr
/// marker format is unchanged for text mode.
fn ban_cli_error(marker: &str, json: bool, code: &str, message: &str) -> ! {
    eprintln!("{marker} status=error code={code} error={message}");
    if json {
        let bounded = bounded_ban_list_error(message);
        let payload = BanListErrorJson {
            status: "error",
            code,
            error: &bounded,
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("ban error JSON is serializable")
        );
    }
    std::process::exit(2);
}

/// Resolve the ban file named by `--bans PATH` for one operator mode.
fn ban_file_path(args: &[String], marker: &str, flag: &str, json: bool) -> PathBuf {
    match key_value_arg(args, "--bans") {
        Ok(Some(path)) => PathBuf::from(path),
        Ok(None) => ban_cli_error(
            marker,
            json,
            ACCOUNT_ARGUMENT_INVALID,
            &format!("{flag} requires --bans PATH"),
        ),
        Err(message) => ban_cli_error(marker, json, ACCOUNT_ARGUMENT_INVALID, &message),
    }
}

/// Parsed `--ban-list` invocation.
#[derive(Debug, Clone, PartialEq, Eq)]
struct BanListOptions {
    path: PathBuf,
    json: bool,
}

/// Parse `--ban-list [PATH] --json` and `--ban-list --bans PATH --json`.
///
/// The offline list is strict: an unknown option, a `=` spelling, a duplicate
/// flag, or both an inline PATH and `--bans PATH` is a usage error (exit 2)
/// rather than a silently ignored typo. `argv[0]` is skipped.
fn ban_list_options(args: &[String]) -> Result<BanListOptions, String> {
    let mut list_seen = false;
    let mut own_path: Option<PathBuf> = None;
    let mut bans_path: Option<PathBuf> = None;
    let mut json = false;
    let mut iter = args.iter().skip(1).peekable();
    while let Some(argument) = iter.next() {
        match argument.as_str() {
            "--ban-list" => {
                if list_seen {
                    return Err("--ban-list may be given only once".to_string());
                }
                list_seen = true;
                if let Some(value) = iter.peek() {
                    if !value.starts_with("--") {
                        own_path = Some(PathBuf::from(iter.next().expect("peeked argument")));
                    }
                }
            }
            "--bans" => {
                if bans_path.is_some() {
                    return Err("--bans may be given only once".to_string());
                }
                let Some(value) = iter.next() else {
                    return Err("--bans requires a value".to_string());
                };
                if value.starts_with("--") {
                    return Err(format!("--bans requires a path, got `{value}`"));
                }
                bans_path = Some(PathBuf::from(value));
            }
            "--json" => {
                if json {
                    return Err("--json may be given only once".to_string());
                }
                json = true;
            }
            value if value.starts_with("--ban-list=") => {
                return Err(format!(
                    "--ban-list does not accept `=`, pass `--ban-list PATH` instead of `{value}`"
                ));
            }
            value if value.starts_with("--bans=") => {
                return Err(format!(
                    "--bans does not accept `=`, pass `--bans PATH` instead of `{value}`"
                ));
            }
            value if value.starts_with("--json=") => {
                return Err(format!(
                    "--json is a presence flag, does not accept `=`, got `{value}`"
                ));
            }
            value => return Err(format!("unexpected argument `{value}`")),
        }
    }
    if !list_seen {
        return Err("--ban-list is required".to_string());
    }
    let path = match (own_path, bans_path) {
        (Some(path), None) | (None, Some(path)) => path,
        (None, None) => return Err("--ban-list requires --bans PATH".to_string()),
        (Some(_), Some(_)) => {
            return Err("--ban-list PATH and --bans PATH are mutually exclusive".to_string());
        }
    };
    Ok(BanListOptions { path, json })
}

/// One `expires=<unix|never>` console value.
fn ban_expiry_text(expires_at: Option<u64>) -> String {
    expires_at.map_or_else(|| "never".to_string(), |value| value.to_string())
}

/// Optional ` created_by=<actor>` console suffix, omitted for legacy records.
fn ban_created_by_text(created_by: Option<&str>) -> String {
    created_by.map_or_else(String::new, |actor| format!(" created_by={actor}"))
}

/// Maximum characters of a `--ban-list --json` error detail.
const BAN_LIST_JSON_ERROR_CHARS: usize = 512;

/// Deterministic JSON error object for `--ban-list --json` failures.
///
/// The human marker still goes to stderr; stdout carries one parseable object
/// with stable keys, matching `--verify-all --json`.
#[derive(serde::Serialize)]
struct BanListErrorJson<'a> {
    status: &'static str,
    code: &'a str,
    error: &'a str,
}

fn bounded_ban_list_error(message: &str) -> String {
    let mut chars = message.chars();
    let mut bounded: String = chars.by_ref().take(BAN_LIST_JSON_ERROR_CHARS).collect();
    if chars.next().is_some() {
        for _ in 0..3 {
            bounded.pop();
        }
        bounded.push_str("...");
    }
    bounded
}

/// Print the `SERVER_BANS` failure marker, optional JSON error, and exit 2.
fn ban_list_cli_error(json: bool, code: &str, message: &str) -> ! {
    eprintln!("SERVER_BANS status=error code={code} error={message}");
    if json {
        let bounded = bounded_ban_list_error(message);
        let payload = BanListErrorJson {
            status: "error",
            code,
            error: &bounded,
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("ban list error JSON is serializable")
        );
    }
    std::process::exit(2);
}

/// Counts for one `--ban-list --json` object.
#[derive(serde::Serialize)]
struct BanListCountsJson {
    identity: usize,
    ip_exact: usize,
    ip_cidr: usize,
}

/// One identity-ban record in `--ban-list --json`.
#[derive(serde::Serialize)]
struct BanIdentityJson<'a> {
    account_id: String,
    reason: &'a str,
    created_at: u64,
    expires_at: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    created_by: Option<&'a str>,
}

/// One IP-ban record (exact host or CIDR range) in `--ban-list --json`.
#[derive(serde::Serialize)]
struct BanIpJson<'a> {
    kind: &'static str,
    address: String,
    reason: &'a str,
    created_at: u64,
    expires_at: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    created_by: Option<&'a str>,
}

/// One deterministic `--ban-list --json` success object.
#[derive(serde::Serialize)]
struct BanListJson<'a> {
    status: &'static str,
    file: String,
    missing: bool,
    counts: BanListCountsJson,
    identity_bans: Vec<BanIdentityJson<'a>>,
    ip_bans: Vec<BanIpJson<'a>>,
}

/// Render the stable one-line JSON list: same active records and order as the
/// text list, normalized ids/addresses/CIDRs, explicit `null` for a permanent
/// ban, and `created_by` only when the record carries one.
fn ban_list_json(path: &Path, missing: bool, list: &BanList) -> String {
    let identity_bans = list
        .iter()
        .map(|entry| BanIdentityJson {
            account_id: entry.account_id.to_string(),
            reason: &entry.reason,
            created_at: entry.created_at,
            expires_at: entry.expires_at,
            created_by: entry.created_by.as_deref(),
        })
        .collect();
    let ip_bans = list
        .ip_iter()
        .map(|(network, record)| BanIpJson {
            kind: if network.is_host() { "ip" } else { "cidr" },
            address: network.to_string(),
            reason: &record.reason,
            created_at: record.created_at_unix,
            expires_at: record.expires_at_unix,
            created_by: record.created_by.as_deref(),
        })
        .collect();
    let ip_cidr = list.ip_range_len();
    let ip_exact = list.ip_len() - ip_cidr;
    let payload = BanListJson {
        status: "ok",
        file: path.display().to_string(),
        missing,
        counts: BanListCountsJson {
            identity: list.len(),
            ip_exact,
            ip_cidr,
        },
        identity_bans,
        ip_bans,
    };
    serde_json::to_string(&payload).expect("ban list JSON is serializable")
}

/// `--ban-list [PATH] [--json]`: validate the ban file like startup, print one
/// `BAN ...`, `BAN_IP ...`, or `BAN_CIDR ...` line per record in stable key
/// order, then a `SERVER_BANS status=ok bans=N ip_bans=M file=<path>` summary
/// and exit. With `--json`, print one stable-key JSON object instead of the
/// text lines.
///
/// Expired entries are pruned from the in-memory view with the current clock,
/// so an old file lists only live bans. This is a read-only list, not a
/// mutation: a missing file reports `bans=0 file=missing` (or the JSON object
/// with `missing: true`) and exits 0, while a corrupt or insecure file fails
/// closed with exit 2.
fn run_ban_list(args: &[String]) -> ! {
    let json_requested = args.iter().skip(1).any(|argument| argument == "--json");
    let options = match ban_list_options(args) {
        Ok(options) => options,
        Err(message) => ban_list_cli_error(json_requested, ACCOUNT_ARGUMENT_INVALID, &message),
    };
    if !options.path.exists() {
        if options.json {
            println!(
                "{}",
                ban_list_json(&options.path, true, &BanList::default())
            );
        } else {
            println!("SERVER_BANS status=ok bans=0 file=missing");
        }
        std::process::exit(0);
    }
    let list = match BanList::load_at(&options.path, clock_secs()) {
        Ok(list) => list,
        Err(error) => ban_list_cli_error(options.json, error.code(), error.message()),
    };
    if options.json {
        println!("{}", ban_list_json(&options.path, false, &list));
        std::process::exit(0);
    }
    // `BanList` keeps `BTreeMap`s keyed by account id and normalized IP, so
    // iteration is already in the deterministic order the console promises.
    for entry in list.iter() {
        let created_by = ban_created_by_text(entry.created_by.as_deref());
        println!(
            "BAN account={} created_at={}{} reason={} expires={}",
            entry.account_id,
            entry.created_at,
            created_by,
            quote_ban_reason(&entry.reason),
            ban_expiry_text(entry.expires_at)
        );
    }
    for (network, record) in list.ip_iter() {
        let kind = if network.is_host() {
            format!("BAN_IP ip={network}")
        } else {
            format!("BAN_CIDR cidr={network}")
        };
        let created_by = ban_created_by_text(record.created_by.as_deref());
        println!(
            "{kind} created_at={}{} reason={} expires={}",
            record.created_at_unix,
            created_by,
            quote_ban_reason(&record.reason),
            ban_expiry_text(record.expires_at_unix)
        );
    }
    println!(
        "SERVER_BANS status=ok bans={} ip_bans={} file={}",
        list.len(),
        list.ip_len(),
        options.path.display()
    );
    std::process::exit(0);
}

/// One parsed offline ban-mutation invocation.
#[derive(Debug, Clone, PartialEq, Eq)]
enum BanMutationMode {
    Add { account: String },
    Remove { account: String },
    Ip { raw_ip: String },
    RemoveIp { raw_ip: String },
}

impl BanMutationMode {
    fn flag(&self) -> &'static str {
        match self {
            Self::Add { .. } => "--ban-add",
            Self::Remove { .. } => "--ban-remove",
            Self::Ip { .. } => "--ban-ip",
            Self::RemoveIp { .. } => "--ban-remove-ip",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct BanMutationOptions {
    mode: BanMutationMode,
    json: bool,
}

/// True when an argument is one of the offline ban mutation mode flags,
/// including a rejected `--flag=VALUE` spelling.
fn is_ban_mutation_flag(argument: &str) -> bool {
    let flag = argument.split('=').next().unwrap_or(argument);
    matches!(
        flag,
        "--ban-add" | "--ban-remove" | "--ban-ip" | "--ban-remove-ip"
    )
}

/// Pick the marker of the first requested ban mutation mode.
///
/// Used only before the strict parse can fail, so a malformed or combined flag
/// still reports the marker of the command the operator typed first.
fn ban_mutation_marker(args: &[String]) -> &'static str {
    for argument in args.iter().skip(1) {
        let flag = argument.split('=').next().unwrap_or(argument);
        match flag {
            "--ban-add" => return "SERVER_BAN_ADD",
            "--ban-remove" => return "SERVER_BAN_REMOVE",
            "--ban-ip" => return "SERVER_BAN_IP",
            "--ban-remove-ip" => return "SERVER_BAN_IP_REMOVE",
            _ => {}
        }
    }
    "SERVER_BAN_ADD"
}

fn ban_cli_next_value<'a>(
    iter: &mut impl Iterator<Item = &'a String>,
    flag: &str,
    what: &str,
) -> Result<String, String> {
    let Some(value) = iter.next() else {
        return Err(format!("{flag} requires {what}"));
    };
    if value.starts_with("--") {
        return Err(format!("{flag} requires {what}, got `{value}`"));
    }
    Ok(value.clone())
}

/// Strictly parse one `--ban-add`, `--ban-remove`, `--ban-ip`, or
/// `--ban-remove-ip` invocation.
///
/// Rejects `--flag=VALUE` spellings, duplicate or combined mode flags, duplicate
/// `--bans`/`--json`/option flags, unknown flags, and dangling values before the
/// ban file is read or written. Every flag, including `--json`, may appear in
/// any order; each mode's value immediately follows its mode flag.
fn parse_ban_mutation_options(args: &[String]) -> Result<BanMutationOptions, String> {
    let mut mode: Option<BanMutationMode> = None;
    let mut bans_seen = false;
    let mut json = false;
    let mut reason_seen = false;
    let mut legacy_reason_seen = false;
    let mut duration_seen = false;
    let mut minutes_seen = false;
    let mut iter = args.iter().skip(1);
    while let Some(argument) = iter.next() {
        match argument.as_str() {
            "--ban-add" => {
                if mode.is_some() {
                    return Err("exactly one ban mode flag may be supplied".to_string());
                }
                let value = ban_cli_next_value(&mut iter, "--ban-add", "an account id")?;
                mode = Some(BanMutationMode::Add { account: value });
            }
            "--ban-remove" => {
                if mode.is_some() {
                    return Err("exactly one ban mode flag may be supplied".to_string());
                }
                let value = ban_cli_next_value(&mut iter, "--ban-remove", "an account id")?;
                mode = Some(BanMutationMode::Remove { account: value });
            }
            "--ban-ip" => {
                if mode.is_some() {
                    return Err("exactly one ban mode flag may be supplied".to_string());
                }
                let value = ban_cli_next_value(&mut iter, "--ban-ip", "an address or CIDR")?;
                mode = Some(BanMutationMode::Ip { raw_ip: value });
            }
            "--ban-remove-ip" => {
                if mode.is_some() {
                    return Err("exactly one ban mode flag may be supplied".to_string());
                }
                let value = ban_cli_next_value(&mut iter, "--ban-remove-ip", "an address or CIDR")?;
                mode = Some(BanMutationMode::RemoveIp { raw_ip: value });
            }
            "--bans" => {
                if bans_seen {
                    return Err("--bans may be given only once".to_string());
                }
                bans_seen = true;
                let _ = ban_cli_next_value(&mut iter, "--bans", "a path")?;
            }
            "--json" => {
                if json {
                    return Err("--json may be given only once".to_string());
                }
                json = true;
            }
            "--reason" => {
                if reason_seen {
                    return Err("--reason may be given only once".to_string());
                }
                reason_seen = true;
                let _ = ban_cli_next_value(&mut iter, "--reason", "a value")?;
            }
            "--ban-reason" => {
                if legacy_reason_seen {
                    return Err("--ban-reason may be given only once".to_string());
                }
                legacy_reason_seen = true;
                let _ = ban_cli_next_value(&mut iter, "--ban-reason", "a value")?;
            }
            "--for" => {
                if duration_seen {
                    return Err("--for may be given only once".to_string());
                }
                duration_seen = true;
                let _ = ban_cli_next_value(&mut iter, "--for", "a value")?;
            }
            "--ban-minutes" => {
                if minutes_seen {
                    return Err("--ban-minutes may be given only once".to_string());
                }
                minutes_seen = true;
                let _ = ban_cli_next_value(&mut iter, "--ban-minutes", "a value")?;
            }
            value => {
                if let Some((flag, _)) = value.split_once('=') {
                    match flag {
                        "--ban-add" | "--ban-remove" | "--ban-ip" | "--ban-remove-ip"
                        | "--reason" | "--ban-reason" | "--for" | "--ban-minutes" => {
                            return Err(format!("{flag} does not accept `=`, got `{value}`"));
                        }
                        "--bans" => {
                            return Err(format!(
                                "--bans does not accept `=`, pass `--bans PATH` instead of `{value}`"
                            ));
                        }
                        "--json" => {
                            return Err(format!(
                                "--json is a presence flag, does not accept `=`, got `{value}`"
                            ));
                        }
                        _ => {}
                    }
                }
                return Err(format!("unexpected argument `{value}`"));
            }
        }
    }
    let Some(mode) = mode else {
        return Err("a ban mode flag is required".to_string());
    };
    if matches!(
        mode,
        BanMutationMode::Remove { .. } | BanMutationMode::RemoveIp { .. }
    ) {
        for (seen, flag) in [
            (reason_seen, "--reason"),
            (legacy_reason_seen, "--ban-reason"),
            (duration_seen, "--for"),
            (minutes_seen, "--ban-minutes"),
        ] {
            if seen {
                return Err(format!("{flag} is not valid with {}", mode.flag()));
            }
        }
    }
    Ok(BanMutationOptions { mode, json })
}

/// Dispatch the strict offline ban mutation modes and exit.
fn run_ban_mutation(args: &[String]) -> ! {
    let marker = ban_mutation_marker(args);
    let json_requested = args.iter().skip(1).any(|argument| argument == "--json");
    let options = match parse_ban_mutation_options(args) {
        Ok(options) => options,
        Err(message) => ban_cli_error(marker, json_requested, ACCOUNT_ARGUMENT_INVALID, &message),
    };
    match options.mode {
        BanMutationMode::Add { account } => run_ban_add(args, &account, options.json),
        BanMutationMode::Remove { account } => run_ban_remove(args, &account, options.json),
        BanMutationMode::Ip { raw_ip } => run_ban_ip(args, &raw_ip, options.json),
        BanMutationMode::RemoveIp { raw_ip } => run_ban_remove_ip(args, &raw_ip, options.json),
    }
}

/// One deterministic `--ban-add --json` success object.
#[derive(serde::Serialize)]
struct BanAddJson {
    status: &'static str,
    account_id: String,
    expires_at: Option<u64>,
    bans: usize,
    path: String,
}

/// One deterministic `--ban-remove --json` success object.
#[derive(serde::Serialize)]
struct BanRemoveJson {
    status: &'static str,
    account_id: String,
    removed: bool,
    bans: usize,
    path: String,
}

/// One deterministic `--ban-ip --json` success object.
#[derive(serde::Serialize)]
struct BanIpAddJson {
    status: &'static str,
    kind: &'static str,
    address: String,
    expires_at: Option<u64>,
    ip_bans: usize,
    path: String,
}

/// One deterministic `--ban-remove-ip --json` success object.
#[derive(serde::Serialize)]
struct BanIpRemoveJson {
    status: &'static str,
    kind: &'static str,
    address: String,
    removed: bool,
    ip_bans: usize,
    path: String,
}

/// Display kind for a normalized IP-ban key (`ip` host or `cidr` range).
fn ban_ip_kind(ip: &str) -> &'static str {
    if ip.contains('/') {
        "cidr"
    } else {
        "ip"
    }
}

/// `--ban-remove ACCOUNT_ID --bans PATH`: remove one ban and exit.
///
/// Removing an account that is not banned is already the requested state: it
/// prints `removed=0`, never creates or rewrites the file, and exits 0.
fn run_ban_remove(args: &[String], account: &str, json: bool) -> ! {
    const MARKER: &str = "SERVER_BAN_REMOVE";
    let path = ban_file_path(args, MARKER, "--ban-remove", json);
    let Ok(account_id) = AccountId::parse(account) else {
        ban_cli_error(
            MARKER,
            json,
            townsmith_server::auth::codes::ACCOUNT_ID_INVALID,
            "invalid account id",
        );
    };
    let now = clock_secs();
    let mut list = match BanList::load_or_default_at(&path, now) {
        Ok(list) => list,
        Err(error) => ban_cli_error(MARKER, json, error.code(), error.message()),
    };
    let removed = list.remove(&account_id);
    if removed {
        if let Err(error) = list.save_at(&path, now) {
            ban_cli_error(MARKER, json, error.code(), error.message());
        }
    }
    if json {
        let payload = BanRemoveJson {
            status: "ok",
            account_id: account_id.to_string(),
            removed,
            bans: list.len(),
            path: path.display().to_string(),
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("ban remove JSON is serializable")
        );
    } else {
        println!(
            "{MARKER} status=ok removed={} bans={}",
            u8::from(removed),
            list.len()
        );
    }
    std::process::exit(0);
}

/// Quote operator text for a one-line console record.
///
/// Quotes and backslashes are escaped, and line breaks are spelled out, so one
/// ban is always exactly one line whatever the operator typed.
fn quote_ban_reason(reason: &str) -> String {
    let mut quoted = String::with_capacity(reason.len() + 2);
    quoted.push('"');
    for character in reason.chars() {
        match character {
            '"' | '\\' => {
                quoted.push('\\');
                quoted.push(character);
            }
            '\n' => quoted.push_str("\\n"),
            '\r' => quoted.push_str("\\r"),
            '\t' => quoted.push_str("\\t"),
            other => quoted.push(other),
        }
    }
    quoted.push('"');
    quoted
}

/// Parse a `--for` duration (`30m`, `24h`, `7d`, `never`) into an absolute
/// Unix expiry at `now`. `None` means permanent.
///
/// The parsing rules live in [`townsmith_server::auth::bans::parse_ban_duration`]
/// so the offline option and served `ban_ip` cannot drift; this wrapper keeps
/// the CLI's `--for` argument-error prefix.
fn parse_ban_duration(raw: &str, now: u64) -> Result<Option<u64>, String> {
    townsmith_server::auth::bans::parse_ban_duration(raw, now)
        .map_err(|error| format!("--for {}", error.message()))
}

/// Read the optional operator reason from `--reason` or its legacy
/// `--ban-reason` spelling. Supplying both is an error, not a silent winner.
fn ban_reason_arg(args: &[String]) -> Result<String, String> {
    let reason = key_value_arg(args, "--reason")?;
    let legacy = key_value_arg(args, "--ban-reason")?;
    match (reason, legacy) {
        (Some(_), Some(_)) => Err("--reason and --ban-reason are mutually exclusive".to_string()),
        (Some(reason), None) | (None, Some(reason)) => Ok(reason),
        (None, None) => Ok("operator ban".to_string()),
    }
}

/// Resolve an optional expiry from either spelling, without exiting.
///
/// Kept separate from [`ban_expiry_arg`] so the conflict and range rules are
/// unit-testable in-process.
fn resolve_ban_expiry(
    duration: Option<&str>,
    legacy_minutes: Option<&str>,
    now: u64,
) -> Result<Option<u64>, String> {
    if duration.is_some() && legacy_minutes.is_some() {
        return Err("--for and --ban-minutes are mutually exclusive".to_string());
    }
    if let Some(raw) = duration {
        return parse_ban_duration(raw, now);
    }
    match legacy_minutes {
        None => Ok(None),
        Some(raw) => match raw.parse::<u64>() {
            Ok(value) if (1..=525_600).contains(&value) => Ok(Some(now + value * 60)),
            _ => Err("--ban-minutes must be 1..=525600".to_string()),
        },
    }
}

/// Resolve the optional expiry for a CLI ban from `--for` or the legacy
/// `--ban-minutes`.
fn ban_expiry_arg(args: &[String], marker: &str, now: u64, json: bool) -> Option<u64> {
    let duration = match key_value_arg(args, "--for") {
        Ok(value) => value,
        Err(message) => ban_cli_error(marker, json, ACCOUNT_ARGUMENT_INVALID, &message),
    };
    let legacy = match key_value_arg(args, "--ban-minutes") {
        Ok(value) => value,
        Err(message) => ban_cli_error(marker, json, ACCOUNT_ARGUMENT_INVALID, &message),
    };
    match resolve_ban_expiry(duration.as_deref(), legacy.as_deref(), now) {
        Ok(expires_at) => expires_at,
        Err(message) => ban_cli_error(marker, json, ACCOUNT_ARGUMENT_INVALID, &message),
    }
}

/// `--ban-add ACCOUNT_ID --bans PATH [--reason TEXT|--ban-reason TEXT]
/// [--for 30m|24h|7d|never|--ban-minutes N] [--json]`: add one ban, print a
/// marker (or stable JSON object), and exit. A missing file starts empty; a
/// corrupt or insecure existing file is rejected, never overwritten.
fn run_ban_add(args: &[String], account: &str, json: bool) -> ! {
    const MARKER: &str = "SERVER_BAN_ADD";
    let path = ban_file_path(args, MARKER, "--ban-add", json);
    let reason = match ban_reason_arg(args) {
        Ok(reason) => reason,
        Err(message) => ban_cli_error(MARKER, json, ACCOUNT_ARGUMENT_INVALID, &message),
    };
    let Ok(account_id) = AccountId::parse(account) else {
        ban_cli_error(
            MARKER,
            json,
            townsmith_server::auth::codes::ACCOUNT_ID_INVALID,
            "invalid account id",
        );
    };
    let now = clock_secs();
    let expires_at = ban_expiry_arg(args, MARKER, now, json);
    let mut list = match BanList::load_or_default_at(&path, now) {
        Ok(list) => list,
        Err(error) => ban_cli_error(MARKER, json, error.code(), error.message()),
    };
    if let Err(error) = list.insert_at(
        BanEntry {
            account_id: account_id.clone(),
            reason,
            created_at: now,
            expires_at,
            created_by: Some(CLI_CREATED_BY.to_string()),
        },
        now,
    ) {
        ban_cli_error(MARKER, json, error.code(), error.message());
    }
    if let Err(error) = list.save_at(&path, now) {
        ban_cli_error(MARKER, json, error.code(), error.message());
    }
    if json {
        let payload = BanAddJson {
            status: "ok",
            account_id: account_id.to_string(),
            expires_at,
            bans: list.len(),
            path: path.display().to_string(),
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("ban add JSON is serializable")
        );
    } else {
        println!(
            "{MARKER} status=ok account={account_id} bans={} path={}",
            list.len(),
            path.display()
        );
    }
    std::process::exit(0);
}

/// `--ban-ip ADDR|CIDR --bans PATH [--reason TEXT] [--for …] [--json]`: add one
/// normalized exact-host or CIDR ban, print a marker (or stable JSON object),
/// and exit.
fn run_ban_ip(args: &[String], raw_ip: &str, json: bool) -> ! {
    const MARKER: &str = "SERVER_BAN_IP";
    let path = ban_file_path(args, MARKER, "--ban-ip", json);
    let reason = match ban_reason_arg(args) {
        Ok(reason) => reason,
        Err(message) => ban_cli_error(MARKER, json, ACCOUNT_ARGUMENT_INVALID, &message),
    };
    let now = clock_secs();
    let expires_at = ban_expiry_arg(args, MARKER, now, json);
    let mut list = match BanList::load_or_default_at(&path, now) {
        Ok(list) => list,
        Err(error) => ban_cli_error(MARKER, json, error.code(), error.message()),
    };
    let ip = match list.insert_ip_at(
        raw_ip,
        IpBanRecord {
            reason,
            created_at_unix: now,
            expires_at_unix: expires_at,
            created_by: Some(CLI_CREATED_BY.to_string()),
        },
        now,
    ) {
        Ok(ip) => ip,
        Err(error) => ban_cli_error(MARKER, json, error.code(), error.message()),
    };
    if let Err(error) = list.save_at(&path, now) {
        ban_cli_error(MARKER, json, error.code(), error.message());
    }
    if json {
        let payload = BanIpAddJson {
            status: "ok",
            kind: ban_ip_kind(&ip),
            address: ip,
            expires_at,
            ip_bans: list.ip_len(),
            path: path.display().to_string(),
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("ban IP JSON is serializable")
        );
    } else {
        println!(
            "{MARKER} status=ok ip={ip} expires={} ip_bans={} path={}",
            ban_expiry_text(expires_at),
            list.ip_len(),
            path.display()
        );
    }
    std::process::exit(0);
}

/// `--ban-remove-ip ADDR|CIDR --bans PATH [--json]`: remove one exact
/// normalized IP or range key and exit.
///
/// Removal is exact-key removal: removing `192.0.2.5` leaves a covering
/// `192.0.2.0/24`, and removing the range leaves exact hosts inside it. An
/// invalid address or prefix is an argument error (exit 2); removing a key
/// that is not banned is a `removed=0` no-op that never rewrites the file.
fn run_ban_remove_ip(args: &[String], raw_ip: &str, json: bool) -> ! {
    const MARKER: &str = "SERVER_BAN_IP_REMOVE";
    let path = ban_file_path(args, MARKER, "--ban-remove-ip", json);
    let network = match IpBanNetwork::parse(raw_ip) {
        Ok(network) => network,
        Err(error) => ban_cli_error(MARKER, json, error.code(), error.message()),
    };
    let kind = if network.is_host() { "ip" } else { "cidr" };
    let ip = network.to_string();
    let now = clock_secs();
    let mut list = match BanList::load_or_default_at(&path, now) {
        Ok(list) => list,
        Err(error) => ban_cli_error(MARKER, json, error.code(), error.message()),
    };
    let removed = list.remove_ip(&ip);
    if removed {
        if let Err(error) = list.save_at(&path, now) {
            ban_cli_error(MARKER, json, error.code(), error.message());
        }
    }
    if json {
        let payload = BanIpRemoveJson {
            status: "ok",
            kind,
            address: ip,
            removed,
            ip_bans: list.ip_len(),
            path: path.display().to_string(),
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("ban IP remove JSON is serializable")
        );
    } else {
        println!(
            "{MARKER} status=ok removed={} ip_bans={}",
            u8::from(removed),
            list.ip_len()
        );
    }
    std::process::exit(0);
}

/// `--accounts PATH` without `--listen`: validate the file, print the marker,
/// and exit 0.
///
/// Mirrors `--check-content-registry`: one argument set can be validated in CI
/// and then reused to serve. It never binds a socket, loads a world, or writes
/// one.
fn run_accounts_check(args: &[String]) -> ! {
    let path = match key_value_arg(args, "--accounts") {
        Ok(Some(path)) => PathBuf::from(path),
        Ok(None) => {
            eprintln!(
                "SERVER_ACCOUNTS status=error code={ACCOUNT_PATH_REQUIRED} error=--accounts requires a path"
            );
            std::process::exit(2);
        }
        Err(message) => {
            eprintln!(
                "SERVER_ACCOUNTS status=error code={ACCOUNT_ARGUMENT_INVALID} error={message}"
            );
            std::process::exit(2);
        }
    };
    match AccountStore::load(&path) {
        Ok(store) => {
            print_accounts_marker(&store);
            std::process::exit(0);
        }
        Err(error) => {
            eprintln!(
                "SERVER_ACCOUNTS status=error code={} error={}",
                error.code(),
                error.message()
            );
            std::process::exit(2);
        }
    }
}

/// Print the one-line `SERVER_JOURNAL status=error` marker and exit 2.
///
/// Both journal modes (check and listen) fail closed with the same stable
/// marker, so a missing value, a `=` spelling, and a runtime rejection are
/// distinguishable only by `code`.
fn journal_cli_error(code: &str, message: &str) -> ! {
    eprintln!("{}", journal_cli::error_marker(code, message));
    std::process::exit(2)
}

/// Maximum characters of a `--journal-check --json` error detail.
const JOURNAL_CHECK_JSON_ERROR_CHARS: usize = 512;

/// Deterministic JSON error object for `--journal-check --json` failures.
///
/// The human marker still goes to stderr; stdout carries one parseable object
/// with stable keys, matching the other operator JSON surfaces.
#[derive(serde::Serialize)]
struct JournalCheckErrorJson<'a> {
    status: &'static str,
    code: &'a str,
    error: &'a str,
}

fn bounded_journal_check_error(message: &str) -> String {
    let mut chars = message.chars();
    let mut bounded: String = chars
        .by_ref()
        .take(JOURNAL_CHECK_JSON_ERROR_CHARS)
        .collect();
    if chars.next().is_some() {
        for _ in 0..3 {
            bounded.pop();
        }
        bounded.push_str("...");
    }
    bounded
}

/// Print one journal-check failure and, with `--json`, one bounded JSON error.
fn journal_check_error(json: bool, code: &str, message: &str) -> ! {
    eprintln!("{}", journal_cli::error_marker(code, message));
    if json {
        let bounded = bounded_journal_check_error(message);
        let payload = JournalCheckErrorJson {
            status: "error",
            code,
            error: &bounded,
        };
        println!(
            "{}",
            serde_json::to_string(&payload).expect("journal check error JSON is serializable")
        );
    }
    std::process::exit(2)
}

/// Parsed `--journal-check --journal-dir DIR [--json]` invocation.
#[derive(Debug, Clone, PartialEq, Eq)]
struct JournalCheckOptions {
    dir: PathBuf,
    json: bool,
}

/// Strictly parse one `--journal-check` invocation.
///
/// Rejects `--flag=VALUE` spellings, duplicate mode/dir/`--json` flags, unknown
/// flags, and positionals before the journal directory is inspected. Every
/// accepted flag may appear in any order; each value immediately follows its
/// flag. `argv[0]` is skipped.
fn parse_journal_check_args(
    args: &[String],
) -> Result<JournalCheckOptions, (&'static str, String)> {
    let invalid = |message: String| (journal_cli::cli_codes::ARGUMENT_INVALID, message);
    let mut check_seen = false;
    let mut dir: Option<PathBuf> = None;
    let mut json = false;
    let mut iter = args.iter().skip(1);
    while let Some(argument) = iter.next() {
        match argument.as_str() {
            "--journal-check" => {
                if check_seen {
                    return Err(invalid(
                        "--journal-check may be given only once".to_string(),
                    ));
                }
                check_seen = true;
            }
            "--journal-dir" => {
                if dir.is_some() {
                    return Err(invalid("--journal-dir may be given only once".to_string()));
                }
                let Some(value) = iter.next() else {
                    return Err(invalid("--journal-dir requires a value".to_string()));
                };
                if value.starts_with("--") {
                    return Err(invalid(format!(
                        "--journal-dir requires a path, got `{value}`"
                    )));
                }
                dir = Some(PathBuf::from(value));
            }
            "--json" => {
                if json {
                    return Err(invalid("--json may be given only once".to_string()));
                }
                json = true;
            }
            value if value.starts_with("--journal-dir=") => {
                return Err(invalid(format!(
                    "--journal-dir does not accept `=`, pass `--journal-dir VALUE` instead of `{value}`"
                )));
            }
            value if value.starts_with("--json=") => {
                return Err(invalid(format!(
                    "--json is a presence flag, does not accept `=`, got `{value}`"
                )));
            }
            value if value.starts_with("--journal-check=") => {
                return Err(invalid(format!(
                    "--journal-check is a presence flag, does not accept `=`, got `{value}`"
                )));
            }
            value => return Err(invalid(format!("unexpected argument `{value}`"))),
        }
    }
    if !check_seen {
        return Err(invalid("--journal-check is required".to_string()));
    }
    let Some(dir) = dir else {
        return Err((
            journal_cli::cli_codes::DIR_REQUIRED,
            "--journal-check requires --journal-dir DIR".to_string(),
        ));
    };
    Ok(JournalCheckOptions { dir, json })
}

/// `--journal-check --journal-dir DIR [--json]`: validate the stored journal
/// and exit 0.
///
/// The validate-only path never creates, repairs, or closes the journal, so
/// the stored bytes are unchanged even when a truncated tail or a corrupt
/// record is reported. It never binds a socket, loads a world, or writes a
/// save. Without `--json` it prints the historical marker byte-for-byte; with
/// `--json` it prints one deterministic single-line object and a failure adds
/// one bounded error object on stdout.
fn run_journal_check(args: &[String]) -> ! {
    let json_requested = args.iter().skip(1).any(|argument| argument == "--json");
    let options = match parse_journal_check_args(args) {
        Ok(options) => options,
        Err((code, message)) => journal_check_error(json_requested, code, &message),
    };
    match journal_cli::check(&options.dir) {
        Ok(report) => {
            if options.json {
                println!("{}", report.json());
            } else {
                println!("{}", report.marker());
            }
            std::process::exit(0);
        }
        Err(error) => journal_check_error(options.json, error.code(), &error.to_string()),
    }
}

/// `--journal-summary --journal-dir DIR [--json]`: read-only stored summary.
///
/// Never creates, repairs, closes, rewrites, or rotates the journal. Success
/// prints the one-line marker (or one stable-key JSON object with `--json`)
/// and exits 0; every usage or validation failure prints the error marker to
/// stderr and exits 2.
fn run_journal_summary(args: &[String]) -> ! {
    let json = args.iter().skip(1).any(|argument| argument == "--json");
    let dir = match key_value_arg(args, "--journal-dir") {
        Ok(Some(dir)) => PathBuf::from(dir),
        Ok(None) => journal_summary_error(
            journal_cli::cli_codes::DIR_REQUIRED,
            "--journal-summary requires --journal-dir DIR",
        ),
        Err(message) => journal_summary_error(journal_cli::cli_codes::ARGUMENT_INVALID, &message),
    };
    match journal_cli::summarize(&dir) {
        Ok(summary) => {
            if json {
                println!("{}", summary.json());
            } else {
                println!("{}", summary.marker());
            }
            std::process::exit(0);
        }
        Err(error) => journal_summary_error(error.code(), &error.to_string()),
    }
}

fn journal_summary_error(code: &str, message: &str) -> ! {
    eprintln!("{}", journal_cli::summary_error_marker(code, message));
    std::process::exit(2)
}

/// Open the opt-in journal for a served world, or exit 2.
///
/// This is process configuration applied after the world, content registry,
/// and placement config and before the listener binds, so a corrupt journal
/// fails closed with a stable code and no socket. The supplied seed and content
/// identity only matter when the journal is created; a stored header wins.
fn open_served_journal(args: &[String], world: &ServerWorld) -> Option<Arc<Mutex<JournalRuntime>>> {
    let dir = match key_value_arg(args, "--journal-dir") {
        Ok(None) => return None,
        Ok(Some(dir)) => PathBuf::from(dir),
        Err(message) => journal_cli_error(journal_cli::cli_codes::ARGUMENT_INVALID, &message),
    };
    let content_identity = world.active_content_ids.join(",");
    match journal_cli::open_or_create(&dir, world.seed, &content_identity) {
        Ok(open) => {
            println!("{}", open.open_marker());
            Some(Arc::new(Mutex::new(open.runtime)))
        }
        Err(error) => journal_cli_error(error.code(), &error.to_string()),
    }
}

fn percentile(samples: &[f64], fraction: f64) -> f64 {
    if samples.is_empty() {
        return 0.0;
    }
    let index = ((samples.len() - 1) as f64 * fraction).round() as usize;
    samples[index]
}

/// Stable CLI code for an unusable `--version` argument list.
const VERSION_ARGUMENT_INVALID: &str = "version.argument_invalid";

/// Maximum characters of a `--version` failure detail.
const VERSION_ERROR_CHARS: usize = 512;

/// The exact one-line `--version` marker for resolved build identity values.
fn version_marker(version: &str, commit: &str, dirty: bool) -> String {
    format!(
        "SERVER_VERSION version={version} commit={commit} dirty={} status=ok",
        if dirty { 1 } else { 0 }
    )
}

/// Single-line success JSON for `--version --json`.
#[derive(serde::Serialize)]
struct VersionJson<'a> {
    status: &'static str,
    version: &'a str,
    commit: &'a str,
    dirty: bool,
}

fn version_json(version: &str, commit: &str, dirty: bool) -> String {
    serde_json::to_string(&VersionJson {
        status: "ok",
        version,
        commit,
        dirty,
    })
    .expect("version JSON is serializable")
}

/// Trim trailing detail so every version CLI error stays one bounded line.
fn bounded_version_error(message: &str) -> String {
    let mut chars = message.chars();
    let mut bounded: String = chars.by_ref().take(VERSION_ERROR_CHARS).collect();
    if chars.next().is_some() {
        for _ in 0..3 {
            bounded.pop();
        }
        bounded.push_str("...");
    }
    bounded
}

/// Print the `SERVER_VERSION status=error` marker and exit 2.
fn version_cli_error(message: &str) -> ! {
    let bounded = bounded_version_error(message);
    eprintln!("SERVER_VERSION status=error code={VERSION_ARGUMENT_INVALID} error={bounded}");
    std::process::exit(2)
}

/// Parsed `--version [--json]` invocation.
#[derive(Debug, Clone, PartialEq, Eq)]
struct VersionCliOptions {
    json: bool,
}

/// Strictly parse a version-mode invocation.
///
/// Only `--version` and one optional `--json` are accepted, in any order.
/// Duplicates, `--flag=VALUE` spellings, unknown flags, positionals, and
/// extra values are rejected before any identity lookup, listener bind, world
/// load, or file write. `argv[0]` is skipped.
fn parse_version_cli_args(args: &[String]) -> Result<VersionCliOptions, String> {
    let mut version_seen = false;
    let mut json = false;
    for argument in args.iter().skip(1) {
        match argument.as_str() {
            "--version" => {
                if version_seen {
                    return Err("--version may be given only once".to_string());
                }
                version_seen = true;
            }
            "--json" => {
                if json {
                    return Err("--json may be given only once".to_string());
                }
                json = true;
            }
            value if value.starts_with("--version=") => {
                return Err(format!(
                    "--version is a presence flag, does not accept `=`, got `{value}`"
                ));
            }
            value if value.starts_with("--json=") => {
                return Err(format!(
                    "--json is a presence flag, does not accept `=`, got `{value}`"
                ));
            }
            value if value.starts_with("--") => {
                return Err(format!("unexpected argument `{value}`"));
            }
            value => return Err(format!("unexpected positional argument `{value}`")),
        }
    }
    if !version_seen {
        return Err("--version is required".to_string());
    }
    Ok(VersionCliOptions { json })
}

/// `--version [--json]`: print the resolved build identity and exit 0.
///
/// The historical text marker is unchanged. `--json` prints one deterministic
/// stable-key object with a boolean `dirty` flag. Neither form loads a save,
/// binds a listener, or writes a file.
fn run_version_cli(args: &[String]) -> ! {
    let options = match parse_version_cli_args(args) {
        Ok(options) => options,
        Err(message) => version_cli_error(&message),
    };
    let (version, commit, dirty) = build_identity();
    if options.json {
        println!("{}", version_json(&version, &commit, dirty));
    } else {
        println!("{}", version_marker(&version, &commit, dirty));
    }
    std::process::exit(0)
}

/// A non-empty override from the environment, with surrounding space trimmed.
fn build_env(name: &str) -> Option<String> {
    std::env::var(name)
        .ok()
        .map(|value| value.trim().to_string())
        .filter(|value| !value.is_empty())
}

/// Run `git -C <workspace> ARGS` and return trimmed stdout, or `None` when git
/// is absent, the checkout is not a repository, or the command fails.
fn git_stdout(args: &[&str]) -> Option<String> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let output = std::process::Command::new("git")
        .arg("-C")
        .arg(root)
        .args(args)
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&output.stdout).trim().to_string())
}

/// Resolve the version, commit, and dirty flag this binary should report.
///
/// `TOWNSMITH_VERSION`, `TOWNSMITH_COMMIT`, and `TOWNSMITH_DIRTY` override the
/// detected values. Without an override the version is the compile-time crate
/// version and the commit/dirty flag come from the surrounding checkout; a
/// packaged binary with no git checkout reports `commit=unknown dirty=0`.
fn build_identity() -> (String, String, bool) {
    let version =
        build_env("TOWNSMITH_VERSION").unwrap_or_else(|| env!("CARGO_PKG_VERSION").to_string());
    let commit = build_env("TOWNSMITH_COMMIT")
        .or_else(|| git_stdout(&["rev-parse", "--short", "HEAD"]))
        .unwrap_or_else(|| "unknown".to_string());
    let dirty = match build_env("TOWNSMITH_DIRTY") {
        Some(value) => value != "0",
        None => git_stdout(&["status", "--porcelain"])
            .map(|status| !status.is_empty())
            .unwrap_or(false),
    };
    (version, commit, dirty)
}

/// Print the server's command-line surface. `--help` is a presence flag.
fn print_usage() {
    print!(
        "{}",
        concat!(
            "townsmith-server — headless authoritative server\n",
            "\n",
            "Usage:\n",
            "  townsmith-server --listen PORT [options]\n",
            "  townsmith-server --version [--json]\n",
            "  townsmith-server --stats --save PATH [--json]\n",
            "  townsmith-server --status [--json] [--status-file PATH] [--save PATH]\n",
            "  townsmith-server --check-content-registry --content-registry PATH [--content-ids IDS]\n",
            "  townsmith-server --check-content-packs DIR\n",
            "  townsmith-server --loopback-smoke | --placement-smoke | --move-smoke | --batch-move-smoke | --road-width-smoke | --recipe-smoke | --bans-smoke | --live-pricing-smoke |\n",
            "                 --live-roundtrip-smoke | --dep-activation-smoke | --resume-smoke\n",
            "  townsmith-server --rollback-smoke\n",
            "  townsmith-server --load-smoke [--clients N] [--messages M]\n",
            "\n",
            "Build identity:\n",
            "  --version                  Print one line with the crate version, short\n",
            "                             commit, and dirty flag, then exit 0. Never\n",
            "                             loads a save, binds a listener, or writes a\n",
            "                             file; TOWNSMITH_VERSION/COMMIT/DIRTY override\n",
            "                             detection. --json prints one deterministic\n",
            "                             stable-key object\n",
            "                             {\"status\":\"ok\",\"version\":…,\"commit\":…,\"dirty\":bool}\n",
            "                             instead. A version invocation accepts only\n",
            "                             --version and one optional --json in any\n",
            "                             order; duplicates, `=` values, unknown flags,\n",
            "                             positionals, and extra values exit 2 with\n",
            "                             SERVER_VERSION status=error\n",
            "                             code=version.argument_invalid on stderr\n",
            "\n",
            "Placement pricing smoke (D-045):\n",
            "  --live-pricing-smoke       Price a base-only package by its authored\n",
            "                             cost, then price it from the committed\n",
            "                             copper:age pack and override a forged low\n",
            "                             authored cost. Prints one\n",
            "                             LIVE_PACK_PRICING status=ok line; no socket\n",
            "  --live-roundtrip-smoke     Place a copper:age-priced building, save it\n",
            "                             through the atomic v3 save path, reload it\n",
            "                             with the same live pack, and check the\n",
            "                             fail-closed missing/mismatch paths. Prints\n",
            "                             one LIVE_PACK_ROUNDTRIP status=ok line; no\n",
            "                             socket\n",
            "Operational status:\n",
            "  --status                   Read the listener heartbeat and print one\n",
            "                             SERVER_STATUS line; --json prints the same\n",
            "                             fields plus uptime, bytes, last_save_unix,\n",
            "                             pid liveness, and the bounded TPS trend.\n",
            "                             Exit 0 ok, 1 partial, 2 usage. Never binds,\n",
            "                             connects, loads a world, or writes a file.\n",
            "  --status-file PATH         Heartbeat file for --status or --listen\n",
            "                             (default: <save>.status.json, else\n",
            "                             townsmith-server.status.json in the temp dir)\n",
            "  --json                     With --status: emit JSON instead of the line\n",
            "\n",
            "Rollback smoke (D-040):\n",
            "  --rollback-smoke           Serve one Admin session on an ephemeral port\n",
            "                             with a journal and a one-entry boundary ring;\n",
            "                             drive preview, wrong-checksum rejection,\n",
            "                             apply, resync, restore, and audit. Prints one\n",
            "                             SERVER_ROLLBACK ... status=ok line; no save\n",
            "\n",
            "Served ban smoke (D-041):\n",
            "  --bans-smoke               Serve one Admin and one Mayor on an ephemeral\n",
            "                             port with a temporary ban file; drive ban_ip,\n",
            "                             live eviction, reconnect rejection, list_bans,\n",
            "                             unban_ip, and a non-admin denial. Prints one\n",
            "                             SERVED_BANS ... status=ok line; no save or\n",
            "                             persistent file\n",
            "\n",
            "Concurrent load smoke:\n",
            "  --load-smoke               Serve N loopback clients on an ephemeral port,\n",
            "                             drive chat pushes, print counters + JSON, exit\n",
            "  --clients N                Clients per run (default 8, range 2..=64)\n",
            "  --messages M               Chat sends per client (default 16, max 48)\n",
            "                             Non-gating; never binds --listen or writes a save\n",
            "\n",
            "Save integrity (read-only, no listener):\n",
            "  --verify-save PATH         Verify one save file directly (no .bak fallback)\n",
            "                             Prints SERVER_VERIFY status=ok … or status=error\n",
            "  --verify-all --save PATH   Verify the primary, .bak, and .bak.1..10 chain\n",
            "  --json                     With --verify-all, print one JSON report instead\n",
            "                             Exit 0 ok, 1 degraded (only a backup verifies),\n",
            "                             2 failed (nothing verifies), 3 usage. Never\n",
            "                             writes, renames, or deletes a file\n",
            "\n",
            "Content check mode:\n",
            "  --check-content-registry   Validate the manifest/selection, print\n",
            "                             SERVER_CONTENT_REGISTRY and SERVER_CONTENT, exit 0\n",
            "                             Never binds, loads a save, or creates a world;\n",
            "                             ignores --listen, --once, and --save\n",
            "  --check-content-packs DIR  Discover and order every pack under DIR, read\n",
            "  --live-pack ID             With a packs check or listener, resolve one live pack\n",
            "                             and record its identity in a v3 save (D-045).\n",
            "                             materials/props/rooms, then print one\n",
            "                             SERVER_CONTENT_PACKS ... status=ok line and\n",
            "                             exit 0. Exit 2 with SERVER_CONTENT_PACKS\n",
            "                             status=error code=… message=… on a bad pack;\n",
            "                             never binds, selects a registry, or loads a save\n",
            "\n",
            "Listen options:\n",
            "  --bind ADDRESS             Bind address (default 127.0.0.1)\n",
            "  --load PATH                Load a world save before serving\n",
            "  --save PATH                Save path (defaults to --load when set)\n",
            "  --seed N                   New-world seed\n",
            "  --role ROLE                Default role: mayor, builder, viewer, admin\n",
            "  --sessions N               Stop after N accepted sessions\n",
            "  --once                     Shorthand for --sessions 1\n",
            "  --autosave-ticks N         Autosave interval in ticks (0 disables)\n",
            "  --retain-locks             Keep blueprint locks across a disconnect\n",
            "  --lock-lease-ticks N       Advisory lock lease in ticks (1..=3600, default 300)\n",
            "                             Prints SERVER_LOCK_LEASE ticks=N at startup\n",
            "  --content-hash HEX         Require this 64-hex content-registry hash in hello\n",
            "  --content-ids IDS          Active content ids, comma-separated (default base)\n",
            "                             e.g. --content-ids base,mymod,mymod:pack\n",
            "  --content-registry PATH    Opt-in D-042 manifest catalog for active content\n",
            "                             selects every id; with --content-ids, a subset\n",
            "  --content-packs DIR        Validate every pack manifest, dependency order,\n",
            "                             and materials/props/rooms before any world load\n",
            "                             or bind. Prints the same SERVER_CONTENT_PACKS\n",
            "                             ... status=ok line and then serves unchanged;\n",
            "                             exit 2 with status=error and no listener\n",
            "  --accept-missing-content   With --load/--save, open a content-bound save\n",
            "                             whose recorded live pack is missing or\n",
            "                             different read-only (D-035). Prints\n",
            "                             SERVER_CONTENT_READ_ONLY ... status=ok and\n",
            "                             refuses every save with content_read_only\n",
            "  --blueprint-library DIR    Absolute content-addressed .tsbp library\n",
            "  --policies PATH            District policy registry JSON for this seed\n",
            "  --journal-dir DIR          Opt-in D-040 journal: DIR/world.journal, created\n",
            "                             when absent. Opened after the world, registry,\n",
            "                             and placement config, before the listener binds\n",
            "                             Prints SERVER_JOURNAL status=ok action=open\n",
            "                             path=… entries=N next_seq=N created=0|1\n",
            "                             recovery=journal.<code>. With --listen, each\n",
            "                             decoded command is appended after its world\n",
            "                             decision, and a clean stop closes the journal\n",
            "\n",
            "Journal check mode (D-040, proposed):\n",
            "  --journal-boundaries N     Capture a D-040 rollback boundary every N\n",
            "                             journal sequences (default 100 with a journal,\n",
            "                             0 disables; at most 32 are retained)\n",
            "  --journal-check            Validate --journal-dir/world.journal without\n",
            "                             creating, repairing, or closing it, print\n",
            "                             SERVER_JOURNAL status=ok entries=N next_seq=N,\n",
            "                             then exit 0. Never binds or loads a world.\n",
            "                             --json prints one stable-key JSON object;\n",
            "                             flags are strict (`=`, duplicates, unknown\n",
            "                             flags, and positionals are rejected).\n",
            "                             A missing or corrupt journal exits 2 with\n",
            "                             SERVER_JOURNAL status=error code=… (and a\n",
            "                             bounded JSON error object on stdout with\n",
            "                             --json).\n",
            "  --journal-summary          Read-only bounded summary of\n",
            "                             --journal-dir/world.journal; never creates,\n",
            "                             repairs, closes, rewrites, or rotates it.\n",
            "                             Prints SERVER_JOURNAL_SUMMARY status=ok … on\n",
            "                             one line, or one stable-key JSON object with\n",
            "                             --json, then exits 0. Missing, malformed,\n",
            "                             truncated, future-version, oversized, or\n",
            "                             invalid journals exit 2 with\n",
            "                             SERVER_JOURNAL_SUMMARY status=error code=…\n",
            "\n",
            "Account file (D-041; validated before the listener binds):\n",
            "  --accounts PATH            Operator account JSON, 0600 on Unix\n",
            "                             Prints SERVER_ACCOUNTS accounts=N status=ok\n",
            "                             Without --listen: validate and exit 0\n",
            "  --account-add NAME         Provision one local account into --accounts\n",
            "                             (optional --role viewer|mayor|admin; default\n",
            "                             mayor, serialized as an omitted role field);\n",
            "                             --json prints one stable-key object instead.\n",
            "                             strict flags reject `=`, duplicates, unknown\n",
            "                             options, and invalid roles before any access\n",
            "  --account-list             Read-only list of accounts from --accounts\n",
            "                             (one hash-free ACCOUNT line per record in\n",
            "                             account-id order, then SERVER_ACCOUNT_LIST);\n",
            "                             --json prints one stable-key object. Missing,\n",
            "                             insecure, or corrupt files exit 2; an empty\n",
            "                             valid file is accounts=0. Never writes or binds\n",
            "  --account-remove NAME      Remove one account by logical name from\n",
            "                             --accounts (case-insensitive, trimmed) and write\n",
            "                             atomically at 0600; missing/invalid/ambiguous\n",
            "                             names exit 2 without writing. Prints\n",
            "                             SERVER_ACCOUNT_REMOVE; --json supported\n",
            "  --account-set-role NAME ROLE\n",
            "                             Change one account's role (viewer|mayor|admin)\n",
            "                             in --accounts and write atomically at 0600;\n",
            "                             same role is a changed=0 no-op without rewrite.\n",
            "                             Prints SERVER_ACCOUNT_ROLE; --json supported\n",
            "  --bans PATH                Operator ban JSON, 0600 on Unix; requires --accounts\n",
            "                             Prints SERVER_BANS status=ok bans=N\n",
            "  --ban-list [PATH]          Validate the ban file and print one\n",
            "                             BAN account=…, BAN_IP ip=… (exact host), or\n",
            "                             BAN_CIDR cidr=… (range) line per record\n",
            "                             with expires=<unix|never>, then SERVER_BANS\n",
            "                             status=ok bans=N ip_bans=M file=PATH\n",
            "                             (file=missing when absent), exit 0.\n",
            "                             PATH may be omitted: then --bans PATH is used.\n",
            "                             --json prints one stable-key JSON object instead.\n",
            "                             Corrupt/insecure exits 2; never needs --accounts\n",
            "  --ban-add ACCOUNT_ID       Add one identity ban to --bans and exit;\n",
            "                             optional --reason TEXT (or --ban-reason, the\n",
            "                             legacy spelling) and --for 30m|24h|7d|never\n",
            "                             (or --ban-minutes N; both are exclusive).\n",
            "                             Default: permanent, reason \"operator ban\".\n",
            "                             --json prints one stable-key JSON object.\n",
            "  --ban-remove ACCOUNT_ID    Remove one identity ban from --bans and exit;\n",
            "                             prints SERVER_BAN_REMOVE status=ok\n",
            "                             removed=0|1 bans=N. Removing an absent ban is\n",
            "                             a no-op with exit 0 and never rewrites the file\n",
            "                             --json prints one stable-key JSON object.\n",
            "  --ban-ip ADDR|CIDR         Add one exact-host or range IP ban to\n",
            "                             --bans and exit; same --reason/--for options.\n",
            "                             IPv4-mapped IPv6 is normalized to IPv4.\n",
            "                             Prints SERVER_BAN_IP status=ok ip=…\n",
            "                             expires=… ip_bans=N path=…\n",
            "                             --json prints one stable-key JSON object.\n",
            "  --ban-remove-ip ADDR|CIDR  Remove one exact IP/range key and exit;\n",
            "                             prints SERVER_BAN_IP_REMOVE\n",
            "                             status=ok removed=0|1 ip_bans=N\n",
            "                             --json prints one stable-key JSON object.\n",
            "  --account-password-env VAR Password variable (default\n",
            "                             TOWNSMITH_ACCOUNT_PASSWORD); no prompt\n",
            "                             An id is derived from the normalized name\n",
            "\n",
            "Dev fixture writers (absolute paths; development smoke helpers only,\n",
            "never served, not production world generation):\n",
            "  --placement-fixture DIR    Write the deterministic 3D client .tsbp\n",
            "                             fixture library and print SERVER_PLACEMENT_FIXTURE\n",
            "  --recipe-fixture PATH      Write a deterministic save with placements 1\n",
            "                             (planks workshop), 2 (farm), 3 (no site) and an\n",
            "                             industry store, then print SERVER_RECIPE_FIXTURE\n",
            "  --move-fixture PATH        Write a deterministic save with placements 1-3\n",
            "                             completed and placement 4 on an open construction\n",
            "                             site, then print SERVER_MOVE_FIXTURE\n",
            "\n",
            "--content-registry and --content-ids are independent process configuration;\n",
            "neither is saved, and a loaded world starts from the base-only registry.\n",
            "The account store is process configuration too: no frame reads it yet, so\n",
            "there is no protocol change and no client-supplied account.\n",
        )
    );
}

/// Serve protocol v0 sessions sequentially on the IPv4 loopback interface
/// until the process is stopped. v0 is single-connection-at-a-time by design.
fn main() {
    if has_flag("--help") {
        print_usage();
        return;
    }
    if std::env::args()
        .skip(1)
        .any(|argument| argument == "--version" || argument.starts_with("--version="))
    {
        let args: Vec<String> = std::env::args().collect();
        run_version_cli(&args);
    }

    // One parsed argument list for the modes that need explicit values; every
    // other accessor keeps its existing `std::env::args` read.
    let args: Vec<String> = std::env::args().collect();

    // `--status` is a one-shot read of the heartbeat file. It is dispatched
    // before every smoke, load, and bind path so one argument set never starts
    // a listener, and it never connects to one either.
    if args.iter().any(|argument| argument == "--status")
        || args
            .iter()
            .any(|argument| argument.starts_with("--status="))
    {
        run_status(&args);
    }

    // Ban listing, removal, and addition are operator modes too: each reads or
    // writes the ban file and exits before any smoke, load, or bind runs. None
    // is a served command, and none requires --accounts.
    if args
        .iter()
        .any(|argument| argument == "--ban-list" || argument.starts_with("--ban-list="))
    {
        run_ban_list(&args);
    }
    if args
        .iter()
        .skip(1)
        .any(|argument| is_ban_mutation_flag(argument))
    {
        run_ban_mutation(&args);
    }
    // Offline account management is operator tooling too: strict parsing,
    // read-only or atomic edit, exit before any smoke, load, or bind. It never
    // serves and never needs a password environment variable.
    if args.iter().skip(1).any(|argument| {
        argument == "--account-list"
            || argument.starts_with("--account-list=")
            || argument == "--account-remove"
            || argument.starts_with("--account-remove=")
            || argument == "--account-set-role"
            || argument.starts_with("--account-set-role=")
    }) {
        run_account_cli(&args);
    }
    // Provisioning is an operator mode: it writes the account file and exits
    // before any smoke, load, or bind runs. It is never a served command.
    if args
        .iter()
        .skip(1)
        .any(|argument| argument == "--account-add" || argument.starts_with("--account-add="))
    {
        run_account_add(&args);
    }
    if has_flag("--loopback-smoke") {
        match run_loopback_smoke() {
            Ok(report) => {
                println!(
                    "SERVER_PROTOCOL status=ok frames={} checksum={}",
                    report.frames, report.checksum
                );
            }
            Err(error) => {
                eprintln!("SERVER_PROTOCOL status=error error={error}");
                std::process::exit(1);
            }
        }
        match run_authority_loopback() {
            Ok(report) => {
                println!(
                    "SERVER_AUTHORITY status=ok commands={} checksum={}",
                    report.commands, report.checksum
                );
            }
            Err(error) => {
                eprintln!("SERVER_AUTHORITY status=error error={error}");
                std::process::exit(1);
            }
        }
        match run_roles_loopback() {
            Ok(report) => {
                println!(
                    "SERVER_ROLES status=ok sessions={} role_checks={} rate_limited={} audit={} checksum={}",
                    report.sessions,
                    report.role_checks,
                    report.rate_limited,
                    report.audit,
                    report.checksum
                );
            }
            Err(error) => {
                eprintln!("SERVER_ROLES status=error error={error}");
                std::process::exit(1);
            }
        }
        match run_resume_loopback() {
            Ok(report) => {
                println!(
                    "SERVER_RESUME status=ok sessions={} commands={} frames={} resumed={} tick={} checksum={}",
                    report.sessions,
                    report.commands,
                    report.frames,
                    report.resumed,
                    report.tick,
                    report.checksum
                );
            }
            Err(error) => {
                eprintln!("SERVER_RESUME status=error error={error}");
                std::process::exit(1);
            }
        }
        match run_interest_loopback() {
            Ok(report) => print_interest(&report),
            Err(error) => {
                eprintln!("SERVER_INTEREST status=error error={error}");
                std::process::exit(1);
            }
        }
        match run_time_vote_loopback() {
            Ok(report) => print_time_vote(&report),
            Err(error) => {
                eprintln!("SERVER_TIME_VOTE status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--interest-smoke") {
        match run_interest_loopback() {
            Ok(report) => print_interest(&report),
            Err(error) => {
                eprintln!("SERVER_INTEREST status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--vote-smoke") {
        match run_time_vote_loopback() {
            Ok(report) => print_time_vote(&report),
            Err(error) => {
                eprintln!("SERVER_TIME_VOTE status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--chat-smoke") {
        match run_chat_smoke() {
            Ok(report) => println!(
                "SERVER_CHAT status=ok messages={} entries={} chat_checksum={} world_checksum={}",
                report.messages, report.entries, report.chat_checksum, report.world_checksum
            ),
            Err(error) => {
                eprintln!("SERVER_CHAT status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--load-smoke") {
        let clients = parse_arg("--clients", load_smoke::DEFAULT_CLIENTS);
        let messages = parse_arg("--messages", load_smoke::DEFAULT_MESSAGES);
        match load_smoke::run_load_smoke(clients, messages) {
            Ok(report) => print_load_smoke(&report),
            Err(error) => {
                print_load_smoke_error(&error);
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--settlement-smoke") {
        match run_settlement_smoke() {
            Ok(report) => println!(
                "SERVER_SETTLEMENT status=ok messages={} settlements={} members={} checksum={} world_checksum={}",
                report.messages, report.settlements, report.members, report.checksum, report.world_checksum
            ),
            Err(error) => {
                eprintln!("SERVER_SETTLEMENT status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--resume-smoke") {
        match run_resume_loopback() {
            Ok(report) => println!(
                "SERVER_RESUME status=ok sessions={} commands={} frames={} resumed={} tick={} checksum={}",
                report.sessions,
                report.commands,
                report.frames,
                report.resumed,
                report.tick,
                report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_RESUME status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--rollback-smoke") {
        match run_rollback_smoke() {
            Ok(report) => println!(
                "SERVER_ROLLBACK preview={} checksum={} wrong_checksum={} apply={} restore={} audit={} epoch={} status=ok",
                u8::from(report.preview),
                u8::from(report.checksum),
                u8::from(report.wrong_checksum),
                u8::from(report.apply),
                u8::from(report.restore),
                u8::from(report.audit),
                report.epoch
            ),
            Err(error) => {
                eprintln!("SERVER_ROLLBACK status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--save-load-smoke") {
        match run_save_load_smoke() {
            Ok(report) => println!(
                "SERVER_SAVE status=ok action=loopback bytes={} tick={} checksum={}",
                report.bytes, report.tick, report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_SAVE status=error action=loopback error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--placement-smoke") {
        match run_placement_smoke() {
            Ok(report) => println!(
                "SERVER_PLACEMENT placed={} duplicate={} policy={} funds={} overlap={} save={} reload={} checksum={} status=ok",
                u8::from(report.placed),
                u8::from(report.duplicate),
                u8::from(report.policy),
                u8::from(report.funds),
                u8::from(report.overlap),
                u8::from(report.save),
                u8::from(report.reload),
                report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_PLACEMENT status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--move-smoke") {
        match run_move_smoke() {
            Ok(report) => println!(
                "SERVER_MOVE status=ok placed={} incomplete={} moved={} overlap={} policy={} funds={} unauthorized={} save={} reload={} checksum={}",
                u8::from(report.placed),
                u8::from(report.incomplete),
                u8::from(report.moved),
                u8::from(report.overlap),
                u8::from(report.policy),
                u8::from(report.funds),
                u8::from(report.unauthorized),
                u8::from(report.save),
                u8::from(report.reload),
                report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_MOVE status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--batch-move-smoke") {
        match run_batch_move_smoke() {
            Ok(report) => println!(
                "SERVER_BATCH_MOVE status=ok placed={} mixed={} rollback={} duplicate={} limit={} empty={} incomplete={} lock={} policy={} readonly={} unauthorized={} idempotent={} save={} reload={} checksum={}",
                u8::from(report.placed),
                u8::from(report.mixed),
                u8::from(report.rollback),
                u8::from(report.duplicate),
                u8::from(report.limit),
                u8::from(report.empty),
                u8::from(report.incomplete),
                u8::from(report.lock),
                u8::from(report.policy),
                u8::from(report.readonly),
                u8::from(report.unauthorized),
                u8::from(report.idempotent),
                u8::from(report.save),
                u8::from(report.reload),
                report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_BATCH_MOVE status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--road-width-smoke") {
        match run_road_width_smoke() {
            Ok(report) => println!(
                "SERVER_ROAD_WIDTH status=ok placed={} updated={} idempotent={} refused={} paused={} unauthorized={} save={} reload={} checksum={}",
                u8::from(report.placed),
                u8::from(report.updated),
                u8::from(report.idempotent),
                u8::from(report.refused),
                u8::from(report.paused),
                u8::from(report.unauthorized),
                u8::from(report.save),
                u8::from(report.reload),
                report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_ROAD_WIDTH status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--recipe-smoke") {
        match run_recipe_smoke() {
            Ok(report) => println!(
                "SERVER_RECIPE status=ok placed={} updated={} idempotent={} refused={} paused={} unauthorized={} readonly={} save={} reload={} checksum={}",
                u8::from(report.placed),
                u8::from(report.updated),
                u8::from(report.idempotent),
                u8::from(report.refused),
                u8::from(report.paused),
                u8::from(report.unauthorized),
                u8::from(report.readonly),
                u8::from(report.save),
                u8::from(report.reload),
                report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_RECIPE status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--bans-smoke") {
        match run_bans_smoke() {
            Ok(report) => println!(
                "SERVED_BANS status=ok admin={} ip={} evict={} reject={} list={} unban={} deny={}",
                u8::from(report.admin),
                u8::from(report.ip),
                u8::from(report.evict),
                u8::from(report.reject),
                u8::from(report.list),
                u8::from(report.unban),
                u8::from(report.deny)
            ),
            Err(error) => {
                eprintln!("SERVED_BANS status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--live-pricing-smoke") {
        match run_live_pack_pricing_smoke() {
            Ok(report) => println!(
                "LIVE_PACK_PRICING status=ok base={} pack={} forged={} derived={} checksum={}",
                u8::from(report.base),
                u8::from(report.pack),
                u8::from(report.forged),
                u8::from(report.derived),
                report.checksum
            ),
            Err(error) => {
                eprintln!("LIVE_PACK_PRICING status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--live-roundtrip-smoke") {
        match run_live_pack_roundtrip_smoke() {
            Ok(report) => println!(
                "LIVE_PACK_ROUNDTRIP status=ok pack={} placed={} cost={} site={} treasury={} save={} reload={} placement={} identity={} missing={} readonly={} mismatch={} base={} checksum={} content={}",
                LIVE_ROUNDTRIP_PACK,
                u8::from(report.placed),
                u8::from(report.cost),
                u8::from(report.site),
                u8::from(report.treasury),
                u8::from(report.save),
                u8::from(report.reload),
                u8::from(report.placement),
                u8::from(report.identity),
                u8::from(report.missing),
                u8::from(report.readonly),
                u8::from(report.mismatch),
                u8::from(report.base),
                report.checksum,
                report.content_checksum
            ),
            Err(error) => {
                eprintln!("LIVE_PACK_ROUNDTRIP status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if has_flag("--dep-activation-smoke") {
        match run_dep_activation_smoke() {
            Ok(report) => println!(
                "DEP_ACTIVATION status=ok order={} cycle={} atomic={} persist={} base={} missing={} sequence={}",
                u8::from(report.order),
                u8::from(report.cycle),
                u8::from(report.atomic),
                u8::from(report.persist),
                u8::from(report.base),
                u8::from(report.missing),
                report.order_ids.join(",")
            ),
            Err(error) => {
                eprintln!("DEP_ACTIVATION status=error error={error}");
                std::process::exit(1);
            }
        }
        return;
    }

    if let Some(root) = arg_value("--placement-fixture") {
        let path = PathBuf::from(&root);
        match write_placement_fixture(&path) {
            Ok(hash) => println!("SERVER_PLACEMENT_FIXTURE hash={hash} status=ok"),
            Err(error) => {
                eprintln!("SERVER_PLACEMENT_FIXTURE status=error error={error}");
                std::process::exit(2);
            }
        }
        return;
    }

    if let Some(path) = arg_value("--recipe-fixture") {
        let path = PathBuf::from(&path);
        match write_recipe_fixture(&path) {
            Ok(report) => println!(
                "SERVER_RECIPE_FIXTURE status=ok placed={} sites={} workshops={} checksum={}",
                report.placed, report.sites, report.workshops, report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_RECIPE_FIXTURE status=error error={error}");
                std::process::exit(2);
            }
        }
        return;
    }

    if let Some(path) = arg_value("--move-fixture") {
        let path = PathBuf::from(&path);
        match write_move_fixture(&path) {
            Ok(report) => println!(
                "SERVER_MOVE_FIXTURE status=ok placed={} completed={} incomplete={} placement_checksum={} checksum={}",
                report.placed,
                report.completed,
                report.incomplete,
                report.placement_checksum,
                report.checksum
            ),
            Err(error) => {
                eprintln!("SERVER_MOVE_FIXTURE status=error error={error}");
                std::process::exit(2);
            }
        }
        return;
    }

    if has_flag("--check-content-registry") {
        run_content_registry_check(&args);
    }

    // `--check-content-packs` is a validate-only operator mode, dispatched
    // before `--listen` so one argument set (`--check-content-packs DIR
    // --listen PORT`) validates instead of serving.
    if has_flag("--check-content-packs") {
        run_content_packs_check(&args);
    }

    // `--journal-check` is a validate-only operator mode, dispatched before
    // `--listen` so a validation invocation never serves. Its flags are strict
    // (`--journal-check --journal-dir DIR [--json]`), so `--listen` and other
    // flags are rejected instead of ignored.
    if args
        .iter()
        .skip(1)
        .any(|argument| argument == "--journal-check" || argument.starts_with("--journal-check="))
    {
        run_journal_check(&args);
    }

    // `--journal-summary` is a read-only summary mode, dispatched before
    // `--listen` so one argument set never serves while inspecting.
    if has_flag("--journal-summary") {
        run_journal_summary(&args);
    }

    // `--verify-all` is a read-only operator mode: it dispatches before
    // `--listen` so one argument set never serves (and never autosaves) while
    // the operator meant to inspect the chain.
    if has_flag("--verify-all") {
        run_verify_all(&args);
    }

    if let Some(port) = arg_value("--listen") {
        run_listen_mode(&port, &args);
        return;
    }

    // `--accounts` without `--listen` is a validation mode, like
    // `--check-content-registry`. It exits before the standalone `--load`
    // block, so one argument set never loads a world as a side effect.
    match key_value_arg(&args, "--accounts") {
        Ok(Some(_)) => run_accounts_check(&args),
        Ok(None) => {}
        Err(message) => {
            eprintln!(
                "SERVER_ACCOUNTS status=error code={ACCOUNT_ARGUMENT_INVALID} error={message}"
            );
            std::process::exit(2);
        }
    }

    // `--stats` reads one save and prints a summary. It never binds, rotates a
    // backup, or writes; a missing or corrupt save exits non-zero.
    if has_flag("--stats") {
        let Some(path) = arg_value("--save") else {
            eprintln!(
                "SERVER_STATS status=error code=save.path_missing error=--stats requires --save PATH"
            );
            std::process::exit(2);
        };
        let path = PathBuf::from(path);
        match townsmith_server::save::stats_save(&path) {
            Ok(report) => {
                if has_flag("--json") {
                    println!(
                        "{}",
                        serde_json::to_string(&report.json()).expect("stats json is serializable")
                    );
                } else {
                    println!("{}", report.marker());
                }
            }
            Err(error) => {
                eprintln!(
                    "SERVER_STATS status=error path={} code={} error={error}",
                    path.display(),
                    error.code()
                );
                std::process::exit(1);
            }
        }
        return;
    }

    {
        let raw_args: Vec<String> = std::env::args().collect();
        if raw_args
            .iter()
            .skip(1)
            .any(|argument| argument == "--verify-save" || argument.starts_with("--verify-save="))
        {
            run_verify_save(&raw_args);
        }
    }

    if let Some(path) = arg_value("--load") {
        let path = PathBuf::from(path);
        let live_pack = resolve_live_pack(&args);
        let live_identity = live_pack.as_ref().map(|live| &live.identity);
        let accept_missing_content = args.iter().any(|arg| arg == "--accept-missing-content");
        match ServerWorld::load_from_content_checked(&path, live_identity, accept_missing_content) {
            Ok(loaded) => {
                print_load(&path, &loaded);
                let mut world = loaded.world;
                apply_loaded_content_policy(&mut world, live_identity, accept_missing_content);
            }
            Err(error) => {
                eprintln!(
                    "SERVER_SAVE status=error action=load path={} code={} error={error}",
                    path.display(),
                    error.code()
                );
                std::process::exit(1);
            }
        }
        return;
    }

    run_harness();
}

fn resolve_tls(args: &[String], ip: IpAddr) -> Option<TlsConfig> {
    let cert = key_value_arg(args, "--tls-cert");
    let key = key_value_arg(args, "--tls-key");
    let (cert, key) = match (cert, key) {
        (Ok(None), Ok(None)) => {
            if !ip.is_loopback() {
                eprintln!(
                    "SERVER_TLS status=error code={} error=non-loopback listeners require TLS",
                    tls_codes::REQUIRED
                );
                std::process::exit(2);
            }
            return None;
        }
        (Ok(Some(cert)), Ok(Some(key))) => (cert, key),
        (Err(error), _) | (_, Err(error)) => {
            eprintln!(
                "SERVER_TLS status=error code={} error={error}",
                tls_codes::CERT_INVALID
            );
            std::process::exit(2);
        }
        _ => {
            eprintln!(
                "SERVER_TLS status=error code={} error=--tls-cert and --tls-key must be supplied together",
                tls_codes::REQUIRED
            );
            std::process::exit(2);
        }
    };
    match TlsConfig::from_paths(&cert, &key) {
        Ok(config) => Some(config),
        Err(error) => {
            eprintln!(
                "SERVER_TLS status=error code={} error={}",
                error.code(),
                error.message()
            );
            std::process::exit(2);
        }
    }
}

fn run_listen_mode(port: &str, args: &[String]) {
    let Ok(port) = port.parse::<u16>() else {
        eprintln!("SERVER_LISTEN status=error error=invalid port `{port}`");
        std::process::exit(1);
    };
    let bind = arg_value("--bind").unwrap_or_else(|| Ipv4Addr::LOCALHOST.to_string());
    let Ok(ip) = bind.parse::<IpAddr>() else {
        eprintln!("SERVER_LISTEN status=error error=invalid bind address `{bind}`");
        std::process::exit(1);
    };
    let address = SocketAddr::new(ip, port);
    let tls = resolve_tls(args, ip);

    let load_path = arg_value("--load").map(PathBuf::from);
    let save_path = arg_value("--save")
        .map(PathBuf::from)
        .or_else(|| load_path.clone());
    // The optional heartbeat lives beside the save by default, or at
    // `--status-file PATH`. It is observation only and never part of a save.
    let status_override = match key_value_arg(args, "--status-file") {
        Ok(value) => value,
        Err(message) => {
            eprintln!("SERVER_LISTEN status=error code={STATUS_ARGUMENT_INVALID} error={message}");
            std::process::exit(2);
        }
    };
    let status_path = status::resolve_path(
        status_override.as_deref().map(Path::new),
        save_path.as_deref(),
    );
    let (status_version, status_commit, _) = build_identity();
    let heartbeat = Some(status::HeartbeatConfig {
        path: status_path.clone(),
        version: status_version,
        commit: status_commit,
    });
    let seed = parse_u64_arg("--seed", LOOPBACK_SEED);
    let role_name = arg_value("--role").unwrap_or_else(|| "mayor".to_string());
    let Some(role) = ClientRole::parse(&role_name) else {
        eprintln!("SERVER_LISTEN status=error error=invalid role `{role_name}`");
        std::process::exit(1);
    };
    let autosave_ticks = parse_u64_arg("--autosave-ticks", 0);
    // `--sessions N` caps an `--listen` run at N accepted sessions; without it
    // the server serves until stopped. `--once` stays as the `--sessions 1`
    // shorthand so existing scripts keep working.
    let max_sessions = match arg_value("--sessions") {
        Some(value) => match value.parse::<u64>() {
            Ok(parsed) if parsed > 0 => Some(parsed),
            _ => {
                eprintln!(
                    "SERVER_LISTEN status=error error=--sessions must be a positive integer, got `{value}`"
                );
                std::process::exit(2);
            }
        },
        None => has_flag("--once").then_some(1),
    };

    // Validate the lease override before any load or bind so a bad value has no
    // side effects and fails closed with a stable code.
    let lock_lease = match lock_lease_ticks_arg(args) {
        Ok(value) => value,
        Err(message) => {
            eprintln!("SERVER_LISTEN status=error code={LOCK_LEASE_INVALID} error={message}");
            std::process::exit(2);
        }
    };

    // D-041 account file: load and validate before any world load or bind, so a
    // missing, insecure, corrupt, or duplicate file fails closed with a stable
    // code and no listener. This milestone wires the store into startup only:
    // the handshake is not wired, so no frame reads it and the protocol v1
    // shapes are unchanged. A client can never supply an account.
    let accounts = match key_value_arg(args, "--accounts") {
        Ok(None) => None,
        Ok(Some(path)) => match AccountStore::load(Path::new(&path)) {
            Ok(store) => Some(store),
            Err(error) => {
                eprintln!(
                    "SERVER_ACCOUNTS status=error code={} error={}",
                    error.code(),
                    error.message()
                );
                std::process::exit(2);
            }
        },
        Err(message) => {
            eprintln!(
                "SERVER_ACCOUNTS status=error code={ACCOUNT_ARGUMENT_INVALID} error={message}"
            );
            std::process::exit(2);
        }
    };
    if let Some(store) = &accounts {
        print_accounts_marker(store);
    }
    let bans = match key_value_arg(args, "--bans") {
        Ok(None) => None,
        // A missing file is an empty list at that path: the first served
        // Admin `ban` creates it. An existing file is still validated strictly.
        Ok(Some(path)) => match BanList::load_or_default_at(Path::new(&path), clock_secs()) {
            Ok(list) => Some(list),
            Err(error) => {
                eprintln!(
                    "SERVER_BANS status=error code={} error={}",
                    error.code(),
                    error.message()
                );
                std::process::exit(2);
            }
        },
        Err(message) => {
            eprintln!("SERVER_BANS status=error code={ACCOUNT_ARGUMENT_INVALID} error={message}");
            std::process::exit(2);
        }
    };

    // `--content-packs DIR` validates every pack manifest, dependency order,
    // and content document before any world load or listener bind, so a broken
    // pack fails closed with a stable `content.*`/`docs.*` code and no socket.
    // With `--live-pack ID`, exactly one pack is resolved as the live layer and
    // recorded in the save identity (D-045); without it the check is read-only.
    let live_pack = resolve_live_pack(args);

    let accept_missing_content = args.iter().any(|arg| arg == "--accept-missing-content");
    let live_identity = live_pack.as_ref().map(|live| &live.identity);
    let load_checked = |path: &Path| match ServerWorld::load_from_content_checked(
        path,
        live_identity,
        accept_missing_content,
    ) {
        Ok(loaded) => {
            print_load(path, &loaded);
            let mut world = loaded.world;
            apply_loaded_content_policy(&mut world, live_identity, accept_missing_content);
            Some(world)
        }
        Err(error) => {
            eprintln!(
                "SERVER_SAVE status=error action=load path={} code={} error={error}",
                path.display(),
                error.code()
            );
            std::process::exit(1);
        }
    };

    let world = match &load_path {
        Some(path) => load_checked(path).expect("load_checked exits on error"),
        None => match &save_path {
            Some(path) if path.exists() => load_checked(path).expect("load_checked exits on error"),
            _ => {
                let mut world = ServerWorld::new(seed);
                if let Some(live) = &live_pack {
                    world.content = Some(live.identity.clone());
                }
                world
            }
        },
    };

    let mut world = world;
    world.set_role(role);
    // D-045/D-034: the live runtime registry is process configuration. Install
    // it after any load so placement prices and content lookups use the same
    // pack the save identity was checked against.
    if let Some(live) = &live_pack {
        if !world.is_content_read_only() {
            world.set_runtime_content(Some(Arc::clone(&live.runtime)));
        }
    }
    // D-041: an operator-supplied account store turns on the authenticated
    // join. Tokens are minted against the wall clock and refreshed per command
    // by the listener; without `--accounts` the dev handshake stays open.
    if let Some(store) = accounts {
        let account_count = store.len();
        world.enable_auth(store, clock_secs());
        println!("SERVER_AUTH status=ok accounts={account_count}");
    }
    if let Some(list) = bans {
        if world.auth_mut().is_none() {
            eprintln!(
                "SERVER_BANS status=error code=auth.required error=--bans requires --accounts"
            );
            std::process::exit(2);
        }
        let ban_count = list.len();
        if let Some(auth) = world.auth_mut() {
            auth.set_bans(list);
        }
        println!("SERVER_BANS status=ok bans={ban_count}");
    }
    // Apply the CLI retention choice after any load so a loaded world follows
    // the process, not the save: the flag is not persisted.
    let retain_locks = retain_locks_requested(args);
    world.set_retain_locks_on_disconnect(retain_locks);
    // Rolling backups are process configuration like retention: applied after
    // any load, never written into the save, and absent means the single `.bak`.
    let save_rotate = save_rotate_requested(args);
    world.set_save_rotate(save_rotate);
    // The lease override is the same kind of process configuration: applied
    // after any load, never written to `ServerSave`, and absent means the
    // built-in default lease.
    let lock_lease_ticks = apply_lock_lease_ticks(&mut world, lock_lease);
    if let Some(hash) = arg_value("--content-hash") {
        if let Err(error) = world.set_content_hash(Some(&hash)) {
            eprintln!(
                "SERVER_LISTEN status=error code={} error={}",
                error.code, error.message
            );
            std::process::exit(2);
        }
    }
    // The registry is process configuration, not save data. Apply it after any
    // load and before the listener binds so a bad registry fails closed.
    //
    // D-042 is Proposed. `--content-registry` is the opt-in manifest catalog;
    // `--content-ids`, when both are present, is a requested subset of it.
    // `--content-ids` alone keeps the short-form behavior from #386.
    if let Some(raw_path) = content_registry_arg(args) {
        let path = Path::new(&raw_path);
        match apply_content_registry(&mut world, path, content_ids_arg(args).as_deref()) {
            Ok(report) => println!(
                "SERVER_CONTENT_REGISTRY status=ok path={} ids={} selected={} checksum={}",
                raw_path, report.manifest_ids, report.selected, report.checksum
            ),
            Err(error) => {
                eprintln!(
                    "SERVER_CONTENT_REGISTRY status=error code={} error={}",
                    error.code, error.message
                );
                std::process::exit(2);
            }
        }
    } else if let Some(raw) = content_ids_arg(args) {
        if let Err(error) = apply_content_ids(&mut world, &raw) {
            eprintln!(
                "SERVER_CONTENT status=error code={} error={}",
                error.code, error.message
            );
            std::process::exit(2);
        }
    }
    println!(
        "SERVER_CONTENT status=ok ids={}",
        world.active_content_ids.join(",")
    );
    configure_placement(&mut world);

    // D-040 (proposed) journal: opt-in process configuration, opened after the
    // world, content registry, and placement config and before the listener
    // binds, so a corrupt journal fails closed with a stable code and no
    // socket. The runtime is shared with `run_listen`, which appends one record
    // per decided command and closes it exactly once when the run returns.
    let journal = open_served_journal(args, &world);

    let listener = match TcpListener::bind(address) {
        Ok(listener) => listener,
        Err(error) => {
            eprintln!("SERVER_LISTEN status=error address={address} error={error}");
            std::process::exit(1);
        }
    };
    let address = match listener.local_addr() {
        Ok(address) => address,
        Err(error) => {
            eprintln!("SERVER_LISTEN status=error error={error}");
            std::process::exit(1);
        }
    };

    if tls.is_some() {
        println!("SERVER_TLS status=ok alpn=townsmith/1");
    }
    println!(
        "SERVER_LOCKS retention={}",
        if retain_locks { "on" } else { "off" }
    );
    // Only an explicit override is echoed, so startup lines without the flag
    // keep the existing pinned order (the effective default is 300).
    if lock_lease.is_some() {
        println!("SERVER_LOCK_LEASE ticks={lock_lease_ticks}");
    }
    println!(
        "SERVER_LISTEN status=ok address={address} seed={} tick={} checksum={} role={} save={} autosave_ticks={} sessions={}",
        world.seed,
        world.tick,
        world.checksum(),
        world.role().as_str(),
        save_path
            .as_ref()
            .map_or_else(|| "none".to_string(), |path| path.display().to_string()),
        autosave_ticks,
        max_sessions.map_or_else(|| "unlimited".to_string(), |limit| limit.to_string())
    );

    // D-040 rollback boundaries default to every 100 journal sequences when a
    // journal is served, and stay off without one. The ring holds at most 32
    // full save documents, so this is a bounded checkpoint cost.
    let journal_boundary_entries = match key_value_arg(args, "--journal-boundaries") {
        Ok(Some(value)) => value.parse::<u64>().unwrap_or_else(|_| {
            journal_cli_error(
                journal_cli::cli_codes::ARGUMENT_INVALID,
                "--journal-boundaries requires a non-negative integer",
            )
        }),
        Ok(None) => journal.as_ref().map_or(0, |_| 100),
        Err(message) => journal_cli_error(journal_cli::cli_codes::ARGUMENT_INVALID, &message),
    };
    if journal_boundary_entries > 0 {
        println!("SERVER_JOURNAL_BOUNDARIES every={journal_boundary_entries} cap=32");
    }
    let config = ListenConfig {
        shutdown_save: save_path.is_some(),
        journal,
        save_path,
        autosave_ticks,
        tls,
        journal_boundary_entries,
    };
    println!("SERVER_STATUS_FILE path={}", status_path.display());
    match run_listen_with_heartbeat(listener, world, config, max_sessions, heartbeat) {
        Ok(report) => println!(
            "SERVER_LISTEN status=ok sessions={} commands={} saves={} tick={} checksum={}",
            report.sessions, report.commands, report.saves, report.tick, report.checksum
        ),
        Err(error) => {
            eprintln!("SERVER_SAVE status=error action=save error={error}");
            std::process::exit(1);
        }
    }
}

/// Apply the optional placement configuration flags to a served world.
///
/// Both flags are opt-in process configuration, never save data:
/// `--blueprint-library <dir>` opens an existing absolute content-addressed
/// package library, and `--policies <json>` loads a district policy registry
/// that must belong to the world seed. A failed flag exits the process before
/// the listener is bound.
fn configure_placement(world: &mut ServerWorld) {
    if let Some(root) = arg_value("--blueprint-library") {
        let path = PathBuf::from(&root);
        if !path.is_absolute() {
            eprintln!(
                "SERVER_LISTEN status=error error=--blueprint-library must be an absolute path, got `{root}`"
            );
            std::process::exit(2);
        }
        if let Err(error) = world.set_blueprint_library(path) {
            eprintln!(
                "SERVER_LISTEN status=error code={} error=blueprint library: {error}",
                error.code()
            );
            std::process::exit(1);
        }
    }
    if let Some(policies) = arg_value("--policies") {
        let path = PathBuf::from(&policies);
        let json = match std::fs::read_to_string(&path) {
            Ok(json) => json,
            Err(error) => {
                eprintln!(
                    "SERVER_LISTEN status=error error=read policies {}: {error}",
                    path.display()
                );
                std::process::exit(1);
            }
        };
        let store =
            match core_city::policy::DistrictPolicyStore::from_json_for_seed(&json, world.seed) {
                Ok(store) => store,
                Err(error) => {
                    eprintln!("SERVER_LISTEN status=error error=district policies: {error}");
                    std::process::exit(1);
                }
            };
        if let Err(error) = world.set_policy_registry(store) {
            eprintln!("SERVER_LISTEN status=error error=district policies: {error}");
            std::process::exit(1);
        }
    }
}

fn print_load_smoke(report: &load_smoke::LoadSmokeReport) {
    println!(
        "SERVER_LOAD status=ok clients={} messages_sent={} messages_received={} pushes_expected={} pushes_received={} queue_capacity={} elapsed_ms={} tick={} checksum={}",
        report.clients,
        report.messages_sent,
        report.messages_received,
        report.pushes_expected,
        report.pushes_received,
        report.queue_capacity,
        report.elapsed_ms,
        report.tick,
        report.checksum
    );
    println!(
        "{}",
        serde_json::json!({
            "status": "ok",
            "clients": report.clients,
            "messages_sent": report.messages_sent,
            "messages_received": report.messages_received,
            "pushes_expected": report.pushes_expected,
            "pushes_received": report.pushes_received,
            "queue_capacity": report.queue_capacity,
            "elapsed_ms": report.elapsed_ms,
            "tick": report.tick,
            "checksum": report.checksum,
        })
    );
}

fn print_load_smoke_error(error: &load_smoke::LoadSmokeError) {
    eprintln!(
        "SERVER_LOAD status=error code={} error={}",
        error.code(),
        error
    );
    println!(
        "{}",
        serde_json::json!({
            "status": "error",
            "code": error.code(),
        })
    );
}

fn print_interest(report: &townsmith_server::world::InterestReport) {
    println!(
        "SERVER_INTEREST status=ok center={:.1},{:.1} radius={:.1} visible={} roads={} truncated={} buildings={} buildings_truncated={} tick={} checksum={}",
        report.center[0],
        report.center[1],
        report.radius_m,
        report.visible_roads,
        report.view_roads,
        report.view_truncated,
        report.view_buildings,
        report.view_buildings_truncated,
        report.tick,
        report.checksum
    );
}

fn print_time_vote(report: &townsmith_server::vote::TimeVoteReport) {
    println!(
        "SERVER_TIME_VOTE sessions={} votes={} passed={} failed={} cancelled={} paused={} checksum={} status=ok",
        report.sessions,
        report.votes,
        report.passed,
        report.failed,
        report.cancelled,
        report.paused,
        report.checksum
    );
}

fn print_load(path: &Path, loaded: &LoadedWorld) {
    println!(
        "SERVER_SAVE status=ok action=load path={} bytes={} tick={} checksum={} recovered_from_backup={}",
        path.display(),
        loaded.report.bytes,
        loaded.world.tick,
        loaded.world.checksum(),
        loaded.report.recovered_from_backup
    );
}

/// Print a `--status` usage error and exit 2.
fn status_usage_error(message: &str) -> ! {
    eprintln!("SERVER_STATUS status=error code={STATUS_ARGUMENT_INVALID} error={message}");
    std::process::exit(2)
}

/// `--status [--json] [--status-file PATH] [--save PATH]`: read one
/// operational snapshot and exit.
///
/// Exit 0 is a complete fresh snapshot, 1 is partial (missing, stale, corrupt,
/// or unknown fields), and 2 is a usage error. This mode only reads a file: it
/// never binds, connects, locks, loads a world, or writes anything.
fn run_status(args: &[String]) -> ! {
    if let Some(argument) = args
        .iter()
        .find(|argument| argument.starts_with("--status="))
    {
        status_usage_error(&format!("--status is a presence flag, got `{argument}`"));
    }
    let explicit = match key_value_arg(args, "--status-file") {
        Ok(value) => value,
        Err(message) => status_usage_error(&message),
    };
    let save = args
        .iter()
        .position(|argument| argument == "--save")
        .and_then(|index| args.get(index + 1))
        .map(PathBuf::from);
    let path = status::resolve_path(explicit.as_deref().map(Path::new), save.as_deref());

    let (version, commit, _) = build_identity();
    let identity = BuildIdentity { version, commit };
    let snapshot = status::read_snapshot(&path, &identity, status::clock_secs());
    if has_flag("--json") {
        println!("{}", snapshot.json());
    } else {
        println!("{}", snapshot.marker());
    }
    std::process::exit(match snapshot.status {
        status::Status::Ok => 0,
        status::Status::Partial => 1,
    });
}

fn run_harness() {
    let cohort_count = parse_arg("--cohorts", 10_000).max(1);
    let district_count = parse_arg("--districts", 128).max(1);
    let ticks = parse_arg("--ticks", 100).max(1);
    let citizens_per_cohort = 100u32;

    let mut sim = CohortSimulation::new(district_count);
    for index in 0..cohort_count {
        sim.add_cohort(Cohort::new(
            (index % district_count) as u32,
            citizens_per_cohort,
            0.8,
        ))
        .expect("district exists");
    }

    let mut samples = Vec::with_capacity(ticks);
    let start = Instant::now();
    for _ in 0..ticks {
        let tick_start = Instant::now();
        sim.tick(1.0);
        samples.push(tick_start.elapsed().as_secs_f64() * 1000.0);
    }
    let total_ms = start.elapsed().as_secs_f64() * 1000.0;
    samples.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));

    println!(
        concat!(
            "{{\"server\":\"townsmith-server\",\"mode\":\"headless\",",
            "\"cohorts\":{},\"districts\":{},\"ticks\":{},",
            "\"citizens\":{},\"tick_ms_median\":{:.4},",
            "\"tick_ms_p95\":{:.4},\"total_ms\":{:.3},",
            "\"avg_happiness\":{:.4},\"avg_need\":{:.4}}}"
        ),
        sim.cohort_count(),
        district_count,
        ticks,
        sim.total_population(),
        percentile(&samples, 0.50),
        percentile(&samples, 0.95),
        total_ms,
        sim.average_happiness(),
        sim.average_need()
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_marker_is_stable_and_bounded() {
        assert_eq!(
            version_marker("0.1.0", "abc1234", false),
            "SERVER_VERSION version=0.1.0 commit=abc1234 dirty=0 status=ok"
        );
        assert_eq!(
            version_marker("0.2.0", "deadbee", true),
            "SERVER_VERSION version=0.2.0 commit=deadbee dirty=1 status=ok"
        );
    }

    #[test]
    fn stats_report_matches_the_migration_fixture() {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../benchmarks/saves/migration_v1_min.json");
        let report = townsmith_server::save::stats_save(&path).expect("fixture stats");
        assert_eq!(report.population, 3277);
        assert_eq!(report.buildings, 131);
        assert_eq!(report.placements, 1);
        assert_eq!(report.roads, 0);
        assert_eq!(report.districts, 0);
        let marker = report.marker();
        assert!(marker.starts_with("SERVER_STATS status=ok version="));
        assert!(marker.contains(" population=3277 "));
        assert!(marker.contains(" districts=0 "));
        let json = report.json();
        assert_eq!(json["status"], "ok");
        assert_eq!(json["population"], 3277);
        assert_eq!(json["bytes"], report.bytes);
        assert_eq!(json["checksum"], report.checksum);
    }

    #[test]
    fn stats_rejects_a_corrupt_save() {
        let dir = std::env::temp_dir().join(format!("townsmith_stats_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("bad.json");
        std::fs::write(&path, b"{not json").unwrap();
        let error = townsmith_server::save::stats_save(&path).unwrap_err();
        assert!(error.code().starts_with("save."));
        let _ = std::fs::remove_dir_all(&dir);
    }

    use townsmith_server::world::DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS;

    fn args(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| (*value).to_string()).collect()
    }

    #[test]
    fn save_rotate_flag_parses_a_bounded_window_only() {
        assert_eq!(save_rotate_requested(&args(&[])), None);
        assert_eq!(
            save_rotate_requested(&args(&["--save-rotate", "0"])),
            Some(0)
        );
        assert_eq!(
            save_rotate_requested(&args(&["--save-rotate", "10"])),
            Some(10)
        );
    }

    #[test]
    fn verify_all_options_accepts_one_save_and_optional_json() {
        assert_eq!(
            verify_all_options(&args(&[
                "townsmith-server",
                "--verify-all",
                "--save",
                "/srv/world.json",
            ]))
            .expect("plain"),
            VerifyAllOptions {
                save: PathBuf::from("/srv/world.json"),
                json: false,
            }
        );
        assert_eq!(
            verify_all_options(&args(&[
                "townsmith-server",
                "--json",
                "--save",
                "world.json",
                "--verify-all",
            ]))
            .expect("json"),
            VerifyAllOptions {
                save: PathBuf::from("world.json"),
                json: true,
            }
        );
    }

    #[test]
    fn journal_check_options_accept_json_in_any_order_and_reject_strict_errors() {
        assert_eq!(
            parse_journal_check_args(&args(&[
                "townsmith-server",
                "--journal-check",
                "--journal-dir",
                "/srv/world",
            ]))
            .expect("plain"),
            JournalCheckOptions {
                dir: PathBuf::from("/srv/world"),
                json: false,
            }
        );
        assert_eq!(
            parse_journal_check_args(&args(&[
                "townsmith-server",
                "--json",
                "--journal-dir",
                "world",
                "--journal-check",
            ]))
            .expect("json in any order"),
            JournalCheckOptions {
                dir: PathBuf::from("world"),
                json: true,
            }
        );

        let (code, message) =
            parse_journal_check_args(&args(&["townsmith-server", "--journal-check"]))
                .expect_err("missing dir");
        assert_eq!(code, journal_cli::cli_codes::DIR_REQUIRED);
        assert_eq!(message, "--journal-check requires --journal-dir DIR");

        for (values, expected) in [
            (
                vec!["townsmith-server", "--journal-check", "--journal-dir"],
                "requires a value",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check",
                    "--journal-dir",
                    "/tmp/world",
                    "--journal-dir=/tmp/other",
                ],
                "does not accept `=`",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check",
                    "--journal-dir",
                    "/tmp/world",
                    "--journal-dir",
                    "/tmp/other",
                ],
                "only once",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check",
                    "--journal-dir",
                    "/tmp/world",
                    "--json",
                    "--json",
                ],
                "only once",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check",
                    "--journal-dir",
                    "/tmp/world",
                    "--json=1",
                ],
                "presence flag",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check",
                    "--journal-dir",
                    "/tmp/world",
                    "--bogus",
                ],
                "unexpected argument",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check",
                    "--journal-dir",
                    "/tmp/world",
                    "extra",
                ],
                "unexpected argument",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check",
                    "--journal-dir",
                    "--json",
                ],
                "requires a path",
            ),
            (
                vec![
                    "townsmith-server",
                    "--journal-check=1",
                    "--journal-dir",
                    "/tmp/world",
                ],
                "presence flag",
            ),
        ] {
            let (code, message) = parse_journal_check_args(&args(&values)).expect_err("strict");
            assert_eq!(code, journal_cli::cli_codes::ARGUMENT_INVALID, "{values:?}");
            assert!(message.contains(expected), "{values:?}: {message}");
        }
    }

    #[test]
    fn journal_check_error_json_is_bounded_to_512_chars() {
        assert_eq!(bounded_journal_check_error("disk full"), "disk full");
        let exact = "x".repeat(JOURNAL_CHECK_JSON_ERROR_CHARS);
        assert_eq!(bounded_journal_check_error(&exact), exact);
        let long = "x".repeat(JOURNAL_CHECK_JSON_ERROR_CHARS + 100);
        let bounded = bounded_journal_check_error(&long);
        assert_eq!(bounded.chars().count(), JOURNAL_CHECK_JSON_ERROR_CHARS);
        assert!(bounded.ends_with("..."));
        let unicode = "é".repeat(JOURNAL_CHECK_JSON_ERROR_CHARS + 5);
        let bounded = bounded_journal_check_error(&unicode);
        assert_eq!(bounded.chars().count(), JOURNAL_CHECK_JSON_ERROR_CHARS);
        assert!(bounded.ends_with("..."));
    }

    #[test]
    fn verify_all_options_rejects_usage_errors() {
        assert!(
            verify_all_options(&args(&["townsmith-server", "--verify-all"]))
                .expect_err("missing save")
                .contains("--save PATH is required")
        );
        assert!(
            verify_all_options(&args(&["townsmith-server", "--verify-all", "--save"]))
                .expect_err("dangling save")
                .contains("requires a path")
        );
        assert!(verify_all_options(&args(&[
            "townsmith-server",
            "--verify-all",
            "--save=world.json",
        ]))
        .expect_err("equals form")
        .contains("does not accept `=`"));
        assert!(verify_all_options(&args(&[
            "townsmith-server",
            "--verify-all",
            "--save",
            "world.json",
            "--bogus",
        ]))
        .expect_err("unknown flag")
        .contains("unexpected argument"));
        assert!(verify_all_options(&args(&[
            "townsmith-server",
            "--verify-all",
            "--save",
            "--json",
        ]))
        .expect_err("flag as value")
        .contains("requires a path"));
    }

    #[test]
    fn ban_reason_quoting_stays_on_one_escaped_line() {
        assert_eq!(quote_ban_reason("operator ban"), r#""operator ban""#);
        assert_eq!(quote_ban_reason(r#"he said "no""#), r#""he said \"no\"""#);
        assert_eq!(quote_ban_reason(r"a\b"), r#""a\\b""#);
        assert_eq!(
            quote_ban_reason("two\nlines\ttabbed"),
            r#""two\nlines\ttabbed""#
        );
        assert!(
            !quote_ban_reason("two\nlines").contains('\n'),
            "one ban is always one console line"
        );
    }

    #[test]
    fn ban_duration_parses_minutes_hours_days_and_never() {
        let now = 1_796_000_000;
        assert_eq!(parse_ban_duration("30m", now), Ok(Some(now + 1_800)));
        assert_eq!(parse_ban_duration("24h", now), Ok(Some(now + 86_400)));
        assert_eq!(parse_ban_duration("7d", now), Ok(Some(now + 604_800)));
        assert_eq!(parse_ban_duration("never", now), Ok(None));
        assert_eq!(parse_ban_duration(" NEVER ", now), Ok(None));
        for raw in ["", "0m", "30", "30s", "abc", "-1h", "1.5h"] {
            assert!(
                parse_ban_duration(raw, now).is_err(),
                "{raw:?} must be rejected"
            );
        }
        assert!(
            parse_ban_duration("18446744073709551615d", now).is_err(),
            "overflow must be rejected, not wrapped"
        );
    }

    #[test]
    fn ban_reason_accepts_the_new_and_legacy_spelling_but_not_both() {
        assert_eq!(ban_reason_arg(&args(&[])), Ok("operator ban".to_string()));
        assert_eq!(
            ban_reason_arg(&args(&["--reason", "flood"])),
            Ok("flood".to_string())
        );
        assert_eq!(
            ban_reason_arg(&args(&["--ban-reason", "legacy"])),
            Ok("legacy".to_string())
        );
        assert!(
            ban_reason_arg(&args(&["--reason", "a", "--ban-reason", "b"])).is_err(),
            "two reasons must not silently pick one"
        );
    }

    #[test]
    fn ban_expiry_accepts_for_or_legacy_minutes_but_not_both() {
        let now = 1_796_000_000;
        assert_eq!(ban_expiry_arg(&args(&[]), "TEST", now, false), None);
        assert_eq!(
            ban_expiry_arg(&args(&["--for", "30m"]), "TEST", now, false),
            Some(now + 1_800)
        );
        assert_eq!(
            ban_expiry_arg(&args(&["--ban-minutes", "2"]), "TEST", now, false),
            Some(now + 120)
        );
        assert!(
            resolve_ban_expiry(Some("30m"), Some("2"), now).is_err(),
            "both spells must be rejected, not silently merged"
        );
        for raw in ["0", "525601", "abc"] {
            assert!(
                resolve_ban_expiry(None, Some(raw), now).is_err(),
                "--ban-minutes {raw:?} must be rejected"
            );
        }
    }

    #[test]
    fn ban_list_options_accepts_path_or_bans_and_optional_json() {
        assert_eq!(
            ban_list_options(&args(&["townsmith-server", "--ban-list", "/tmp/a.json"]))
                .expect("inline path"),
            BanListOptions {
                path: PathBuf::from("/tmp/a.json"),
                json: false,
            }
        );
        assert_eq!(
            ban_list_options(&args(&[
                "townsmith-server",
                "--ban-list",
                "--bans",
                "/tmp/b.json",
                "--json",
            ]))
            .expect("bare ban-list reuses --bans"),
            BanListOptions {
                path: PathBuf::from("/tmp/b.json"),
                json: true,
            }
        );
        assert_eq!(
            ban_list_options(&args(&[
                "townsmith-server",
                "--bans",
                "/tmp/b.json",
                "--json",
                "--ban-list",
            ]))
            .expect("trailing ban-list reuses --bans"),
            BanListOptions {
                path: PathBuf::from("/tmp/b.json"),
                json: true,
            }
        );
    }

    #[test]
    fn ban_list_options_rejects_duplicate_equals_and_conflicting_forms() {
        for (values, expected) in [
            (
                vec!["townsmith-server", "--ban-list=/tmp/a.json"],
                "does not accept `=`",
            ),
            (
                vec![
                    "townsmith-server",
                    "--ban-list",
                    "/tmp/a.json",
                    "--bans",
                    "/tmp/b.json",
                ],
                "mutually exclusive",
            ),
            (
                vec![
                    "townsmith-server",
                    "--ban-list",
                    "/tmp/a.json",
                    "--ban-list",
                    "/tmp/b.json",
                ],
                "only once",
            ),
            (
                vec!["townsmith-server", "--ban-list", "/tmp/a.json", "--json=1"],
                "presence flag",
            ),
            (
                vec![
                    "townsmith-server",
                    "--ban-list",
                    "/tmp/a.json",
                    "--json",
                    "--json",
                ],
                "only once",
            ),
            (
                vec![
                    "townsmith-server",
                    "--ban-list",
                    "/tmp/a.json",
                    "--bans=/tmp/b.json",
                ],
                "does not accept `=`",
            ),
            (
                vec![
                    "townsmith-server",
                    "--ban-list",
                    "/tmp/a.json",
                    "--ban-add",
                    "local:aaaa",
                ],
                "unexpected argument",
            ),
            (
                vec!["townsmith-server", "--ban-list", "--bans"],
                "requires a value",
            ),
        ] {
            let error = ban_list_options(&args(&values)).expect_err("strict args");
            assert!(error.contains(expected), "{values:?}: {error}");
        }
    }

    #[test]
    fn retain_locks_flag_parses_present_and_absent() {
        assert!(!retain_locks_requested(&args(&["--listen", "0", "--once"])));
        assert!(retain_locks_requested(&args(&["--retain-locks"])));
        assert!(retain_locks_requested(&args(&[
            "--listen",
            "0",
            "--retain-locks",
            "--once",
        ])));
        assert!(
            !retain_locks_requested(&args(&["--retain-locks=false"])),
            "the flag has no value form"
        );
    }

    #[test]
    fn retain_locks_flag_does_not_consume_the_next_argument() {
        let parsed = args(&["--retain-locks", "--once"]);
        assert!(retain_locks_requested(&parsed));
        assert!(
            parsed.iter().any(|argument| argument == "--once"),
            "a presence flag must leave the following argument in place"
        );
    }

    #[test]
    fn retain_locks_flag_is_process_state_only() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let checksum = world.checksum();
        assert!(!world.retain_locks_on_disconnect, "off by default");

        world.set_retain_locks_on_disconnect(retain_locks_requested(&args(&[
            "--listen",
            "0",
            "--retain-locks",
        ])));
        assert!(world.retain_locks_on_disconnect);
        assert_eq!(
            world.checksum(),
            checksum,
            "the retention flag stays outside the world checksum"
        );
    }

    #[test]
    fn lock_lease_flag_parses_absent_present_and_boundaries() {
        assert_eq!(
            lock_lease_ticks_arg(&args(&["--listen", "0", "--once"])),
            Ok(None)
        );
        assert_eq!(
            lock_lease_ticks_arg(&args(&["--listen", "0", "--lock-lease-ticks", "600"])),
            Ok(Some(600))
        );
        assert_eq!(
            lock_lease_ticks_arg(&args(&["--lock-lease-ticks", "1"])),
            Ok(Some(1)),
            "the lower bound is accepted"
        );
        assert_eq!(
            lock_lease_ticks_arg(&args(&["--lock-lease-ticks", "3600"])),
            Ok(Some(3600)),
            "the upper bound is accepted"
        );
    }

    #[test]
    fn lock_lease_flag_rejects_value_forms_and_dangling_flags() {
        let equals = lock_lease_ticks_arg(&args(&["--lock-lease-ticks=600"])).unwrap_err();
        assert!(equals.contains("does not accept `=`"), "{equals}");

        let missing =
            lock_lease_ticks_arg(&args(&["--listen", "0", "--lock-lease-ticks"])).unwrap_err();
        assert!(missing.contains("requires a value"), "{missing}");
    }

    #[test]
    fn lock_lease_flag_rejects_invalid_and_out_of_range_values() {
        for raw in ["0", "-1", "abc", "3601"] {
            let error = lock_lease_ticks_arg(&args(&["--lock-lease-ticks", raw])).unwrap_err();
            assert!(
                error.contains("1..=3600"),
                "{raw:?} must name the accepted range: {error}"
            );
            assert!(error.contains(raw), "{raw:?} must be echoed: {error}");
        }
    }

    #[test]
    fn lock_lease_flag_keeps_the_world_default_when_absent() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        assert_eq!(
            world.lock_lease_ticks, DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS,
            "the v0 default lease"
        );

        let ticks = apply_lock_lease_ticks(
            &mut world,
            lock_lease_ticks_arg(&args(&["--listen", "0"])).expect("valid args"),
        );
        assert_eq!(ticks, DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS);
        assert_eq!(
            world.lock_lease_ticks, DEFAULT_BLUEPRINT_LOCK_LEASE_TICKS,
            "absence leaves the default"
        );
    }

    #[test]
    fn lock_lease_flag_applies_after_the_load_path() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let checksum = world.checksum();
        let requested =
            lock_lease_ticks_arg(&args(&["--listen", "0", "--lock-lease-ticks", "1200"]))
                .expect("valid args");

        let ticks = apply_lock_lease_ticks(&mut world, requested);
        assert_eq!(ticks, 1200);
        assert_eq!(world.lock_lease_ticks, 1200);
        assert_eq!(
            world.checksum(),
            checksum,
            "the lease stays outside the world checksum"
        );
    }

    #[test]
    fn lock_lease_flag_prints_a_stable_marker() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let ticks = apply_lock_lease_ticks(
            &mut world,
            lock_lease_ticks_arg(&args(&["--lock-lease-ticks", "600"])).expect("valid args"),
        );
        assert_eq!(
            format!("SERVER_LOCK_LEASE ticks={ticks}"),
            "SERVER_LOCK_LEASE ticks=600"
        );
    }

    #[test]
    fn lock_lease_flag_error_code_is_stable() {
        assert_eq!(LOCK_LEASE_INVALID, "lock_lease.invalid");
    }

    #[test]
    fn content_ids_flag_parses_absent_single_and_csv() {
        assert_eq!(content_ids_arg(&args(&["--listen", "0", "--once"])), None);
        assert_eq!(
            content_ids_arg(&args(&["--listen", "0", "--content-ids", "base"])),
            Some("base".to_string())
        );
        assert_eq!(
            parse_content_ids(" base , mymod:pack ,, "),
            vec!["base".to_string(), "mymod:pack".to_string()]
        );
        assert!(
            parse_content_ids(" , , ").is_empty(),
            "empty segments alone yield an empty list"
        );
    }

    #[test]
    fn content_ids_apply_normalizes_and_keeps_the_checksum() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let checksum = world.checksum();
        assert_eq!(world.active_content_ids, vec!["base".to_string()]);

        apply_content_ids(&mut world, "base").expect("single id");
        assert_eq!(world.active_content_ids, vec!["base".to_string()]);

        apply_content_ids(&mut world, " base , mymod:pack ").expect("namespace");
        assert_eq!(
            world.active_content_ids,
            vec!["base".to_string(), "mymod:pack".to_string()]
        );

        apply_content_ids(&mut world, "mymod, base , mymod").expect("duplicates are deduplicated");
        assert_eq!(
            world.active_content_ids,
            vec!["base".to_string(), "mymod".to_string()]
        );
        assert_eq!(
            world.checksum(),
            checksum,
            "the content registry stays outside the world checksum"
        );
    }

    #[test]
    fn content_ids_reject_empty_or_invalid_without_mutation() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        apply_content_ids(&mut world, "base,mymod").expect("valid registry");
        let before = world.active_content_ids.clone();
        for raw in ["", " , , ", "UPPER", "a:b:c", "mymod:", "has space"] {
            let error = apply_content_ids(&mut world, raw).unwrap_err();
            assert_eq!(
                error.code,
                townsmith_server::protocol::codes::CONTENT_INVALID_REGISTRY,
                "{raw:?}"
            );
            assert_eq!(world.active_content_ids, before, "{raw:?} mutates nothing");
        }
    }

    #[test]
    fn content_ids_and_content_hash_are_independent_process_config() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let checksum = world.checksum();
        let hash = "a".repeat(64);
        world.set_content_hash(Some(&hash)).expect("valid hash");
        apply_content_ids(&mut world, "base,mymod").expect("valid registry");

        assert_eq!(world.content_hash.as_deref(), Some(hash.as_str()));
        assert_eq!(
            world.active_content_ids,
            vec!["base".to_string(), "mymod".to_string()]
        );
        assert_eq!(world.checksum(), checksum, "neither setting is saved");
    }

    struct TempManifest {
        directory: PathBuf,
        path: PathBuf,
    }

    impl Drop for TempManifest {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.directory);
        }
    }

    fn temp_manifest(name: &str, json: &str) -> TempManifest {
        let directory = std::env::temp_dir().join(format!(
            "townsmith-content-registry-{}-{name}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&directory);
        std::fs::create_dir_all(&directory).expect("temp manifest directory");
        let path = directory.join("registry.json");
        std::fs::write(&path, json).expect("write temp manifest");
        TempManifest { directory, path }
    }

    fn content_checksum(byte: char) -> String {
        format!("blake3:{}", byte.to_string().repeat(64))
    }

    fn manifest_json(entries: &[(&str, &str)]) -> String {
        let entries: Vec<String> = entries
            .iter()
            .map(|(id, kind)| {
                format!(
                    r#"{{"id":"{id}","kind":"{kind}","checksum":"{}"}}"#,
                    content_checksum('a')
                )
            })
            .collect();
        format!(r#"{{"format_version":1,"ids":[{}]}}"#, entries.join(","))
    }

    fn registry_error(path: &Path, requested: Option<&str>) -> ContentRegistryStartupError {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let before = world.active_content_ids.clone();
        let error = apply_content_registry(&mut world, path, requested).unwrap_err();
        assert_eq!(
            world.active_content_ids, before,
            "a registry failure mutates nothing"
        );
        error
    }

    #[test]
    fn content_registry_without_ids_selects_the_whole_manifest() {
        let file = temp_manifest(
            "all",
            &manifest_json(&[("mymod", "mod"), ("mymod:pack", "resource_pack")]),
        );
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let report = apply_content_registry(&mut world, &file.path, None).expect("valid manifest");

        assert_eq!(
            world.active_content_ids,
            vec![
                "base".to_string(),
                "mymod".to_string(),
                "mymod:pack".to_string()
            ]
        );
        assert_eq!(report.manifest_ids, 2);
        assert_eq!(report.selected, 3);
        assert_eq!(report.checksum.len(), 16);
        assert!(
            report
                .checksum
                .bytes()
                .all(|byte| byte.is_ascii_digit() || matches!(byte, b'a'..=b'f')),
            "lowercase 16-hex checksum: {}",
            report.checksum
        );
        let again =
            apply_content_registry(&mut world, &file.path, None).expect("repeat manifest load");
        assert_eq!(again, report, "the registry summary is deterministic");
    }

    #[test]
    fn content_registry_and_content_ids_together_select_a_subset() {
        let file = temp_manifest(
            "subset",
            &manifest_json(&[("mymod", "mod"), ("mymod:pack", "resource_pack")]),
        );
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let report = apply_content_registry(&mut world, &file.path, Some("mymod:pack, base"))
            .expect("subset");

        assert_eq!(
            world.active_content_ids,
            vec!["base".to_string(), "mymod:pack".to_string()]
        );
        assert_eq!(report.manifest_ids, 2);
        assert_eq!(report.selected, 2);
    }

    #[test]
    fn content_registry_subset_resolves_namespace_aliases() {
        let json = format!(
            r#"{{"format_version":1,"ids":[
                {{"id":"other:addon","kind":"mod","namespace":"other","checksum":"{}"}}
            ]}}"#,
            content_checksum('b')
        );
        let file = temp_manifest("namespace", &json);
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        apply_content_registry(&mut world, &file.path, Some("other")).expect("namespace alias");

        assert_eq!(
            world.active_content_ids,
            vec!["base".to_string(), "other:addon".to_string()]
        );
    }

    #[test]
    fn content_registry_unknown_subset_id_fails_closed() {
        let file = temp_manifest("unknown", &manifest_json(&[("mymod", "mod")]));
        let error = registry_error(&file.path, Some("missing"));
        assert_eq!(error.code, "content.unknown_id");
    }

    #[test]
    fn content_registry_kind_mismatch_fails_closed() {
        let json = format!(
            r#"{{"format_version":1,"ids":[
                {{"id":"mymod:addon","kind":"mod","checksum":"{}"}},
                {{"id":"mymod:pack","kind":"resource_pack","checksum":"{}"}}
            ]}}"#,
            content_checksum('a'),
            content_checksum('b')
        );
        let file = temp_manifest("kind-mismatch", &json);
        let error = registry_error(&file.path, Some("mymod"));
        assert_eq!(error.code, "content.kind_mismatch");
    }

    #[test]
    fn content_registry_malformed_json_and_unsupported_version_fail_closed() {
        let malformed = temp_manifest("malformed", "{not json");
        assert_eq!(
            registry_error(&malformed.path, None).code,
            "content.invalid_registry"
        );

        let unsupported = temp_manifest("version", r#"{"format_version":2,"ids":[]}"#);
        assert_eq!(
            registry_error(&unsupported.path, None).code,
            "content.unsupported_registry_version"
        );
    }

    #[test]
    fn content_registry_missing_file_uses_the_registry_io_code() {
        let file = temp_manifest("missing", &manifest_json(&[]));
        std::fs::remove_file(&file.path).expect("remove temp manifest");
        let error = registry_error(&file.path, None);
        assert_eq!(error.code, CONTENT_REGISTRY_IO);
        assert!(
            error.message.contains("registry.json"),
            "the supplied path appears in the message"
        );
    }

    #[test]
    fn content_registry_rejects_an_oversized_manifest() {
        let file = temp_manifest("oversized", &" ".repeat(MAX_CONTENT_REGISTRY_BYTES + 1));
        assert_eq!(
            registry_error(&file.path, None).code,
            "content.invalid_registry"
        );
    }

    #[test]
    fn content_registry_accepts_an_explicit_base_selection() {
        let file = temp_manifest("base", &manifest_json(&[("mymod", "mod")]));
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let report = apply_content_registry(&mut world, &file.path, Some("base"))
            .expect("explicit base is allowed");

        assert_eq!(world.active_content_ids, vec!["base".to_string()]);
        assert_eq!(report.selected, 1);
    }

    #[test]
    fn content_registry_absent_keeps_the_default_registry() {
        let plain = args(&["--listen", "0", "--once"]);
        assert_eq!(content_registry_arg(&plain), None);
        assert_eq!(
            content_registry_arg(&args(&["--content-registry", "x"])),
            Some("x".to_string())
        );
        assert_eq!(content_ids_arg(&plain), None);
        assert_eq!(
            ServerWorld::new(LOOPBACK_SEED).active_content_ids,
            vec!["base".to_string()]
        );
    }
}

#[cfg(test)]
mod live_pack_tests {
    use super::*;

    fn identity(pack: &str, version: &str, checksum: &str) -> ContentIdentity {
        ContentIdentity {
            pack_id: pack.to_string(),
            pack_version: version.to_string(),
            documents_checksum: checksum.to_string(),
        }
    }

    #[test]
    fn base_and_live_identity_checks() {
        assert!(check_live_identity(None, None).is_ok());
        let saved = identity("copper:age", "0.1.0", "blake3:a");
        let error = check_live_identity(None, Some(&saved)).expect_err("missing live config");
        assert_eq!(error.0, "save.content_missing");

        let error = check_live_identity(Some(&saved), None).expect_err("missing save identity");
        assert_eq!(error.0, "save.content_identity_missing");

        let different = identity("copper:age", "0.1.0", "blake3:b");
        let error = check_live_identity(Some(&saved), Some(&different)).expect_err("mismatch");
        assert_eq!(error.0, "save.content_mismatch");

        assert!(check_live_identity(Some(&saved), Some(&saved)).is_ok());
    }
}
