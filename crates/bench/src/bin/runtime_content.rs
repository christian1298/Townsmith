//! Deterministic runtime-content build benchmark.
//!
//! Measures [`RuntimeContent::build`] over in-memory [`ContentDocuments`] and
//! the typed lookup surface it produces. No files are written or read: the
//! fixture is `--packs` synthetic packs, each contributing `--defs-per-pack`
//! definitions spread round-robin across materials, props, rooms, recipes,
//! buildings, and tech.
//!
//! IDs are valid namespaced content IDs: pack `p` contributes
//! `pack{p:04}:item{i:04}` for `i` in `1..=defs_per_pack`. Cross-references stay
//! inside the pack: a recipe produces the pack's first material, a building
//! uses the pack's first room and material, and a tech node unlocks the pack's
//! first building. `--defs-per-pack` is therefore at least 6 so every pack
//! defines all six kinds.
//!
//! Each measured run builds a fresh `RuntimeContent` from an empty base plus
//! the live documents, computes [`RuntimeContent::documents_checksum`], and
//! performs a fixed sample of 1,000 typed lookups spread across every kind.
//! The reported build time is the median of the per-run build samples, and the
//! lookup rate is the median of the per-run rates.
//!
//! The checksum must be identical across runs and every lookup must hit; a
//! mismatch exits non-zero. The stable summary line is:
//!
//! ```text
//! RUNTIME_CONTENT packs=1000 definitions=6000 build_ms=1.234 lookups_per_s=1234567 checksum=<64 hex> status=ok
//! ```
//!
//! ```text
//! cargo run --release -p townsmith-bench --bin runtime_content -- --smoke
//! cargo run --release -p townsmith-bench --bin runtime_content
//! cargo run --release -p townsmith-bench --bin runtime_content -- --packs 250 --defs-per-pack 12
//! ```
//!
//! This is a CPU-only data-structure microbenchmark for D-045 live content. It
//! is not a render gate and does not measure document parsing, filesystem I/O,
//! applying content to a world, networking, or Godot.

use std::hint::black_box;
use std::time::Instant;

use core_city::content_docs::{
    BuildingDef, ContentDocuments, DocumentKind, MaterialQuantity, RecipeDef, TechDef,
};
use core_city::registry::{MaterialCategory, MaterialDef, PropDef, RoomCategory, RoomDef};
use core_city::runtime_content::{DefinitionCounts, RuntimeContent};

/// Default pack count for a full run.
const DEFAULT_PACKS: usize = 1000;
/// Smoke pack count: a fast CI sanity check.
const SMOKE_PACKS: usize = 16;
/// Definitions generated per pack, spread across the six kinds.
const DEFAULT_DEFS_PER_PACK: usize = 6;
/// Measured runs for a full run; reported times are medians.
const MEASURED_RUNS: usize = 3;
/// Smoke uses one run so the binary stays cheap.
const SMOKE_RUNS: usize = 1;
/// Fixed typed-lookup sample size per run.
const LOOKUPS: usize = 1000;
/// Minimum definitions per pack: one of every kind, so references resolve.
const MIN_DEFS_PER_PACK: usize = 6;
/// Highest supported pack count (IDs use four digits).
const MAX_PACKS: usize = 100_000;
/// Highest supported per-pack definition count.
const MAX_DEFS_PER_PACK: usize = 6_000;
/// Total-definition cap to keep a mistyped argument from exhausting memory.
const MAX_DEFINITIONS: usize = 10_000_000;

struct Config {
    packs: usize,
    defs_per_pack: usize,
    runs: usize,
}

/// One synthetic live document set plus the expected per-kind counts.
struct Fixture {
    documents: ContentDocuments,
    packs: usize,
    defs_per_pack: usize,
    counts: DefinitionCounts,
}

impl Fixture {
    fn definitions(&self) -> usize {
        self.packs * self.defs_per_pack
    }
}

/// One precomputed lookup target: kind plus the exact namespaced ID.
struct Lookup {
    kind: DocumentKind,
    id: String,
}

/// One stable diagnostic line for a failed run.
#[derive(Debug)]
struct Failure {
    code: &'static str,
    message: String,
}

fn main() {
    if let Err(failure) = run() {
        // One line, no spaces in code, message last so it may contain spaces.
        eprintln!(
            "RUNTIME_CONTENT status=error code={} message={}",
            failure.code, failure.message
        );
        std::process::exit(2);
    }
}

fn run() -> Result<(), Failure> {
    let Some(config) = parse_config()? else {
        return Ok(());
    };

    let fixture = build_fixture(&config)?;
    let lookups = build_lookups(&config);
    let base = ContentDocuments::empty();

    let mut build_samples = Vec::with_capacity(config.runs);
    let mut lookup_samples = Vec::with_capacity(config.runs);
    let mut expected_checksum: Option<String> = None;

    for _ in 0..config.runs {
        let start = Instant::now();
        let content = black_box(
            RuntimeContent::build(&base, Some(&fixture.documents)).map_err(|error| Failure {
                code: error.code(),
                message: error.to_string(),
            })?,
        );
        build_samples.push(elapsed_ms(start));

        if content.definition_counts() != fixture.counts {
            return Err(Failure {
                code: "runtime_content.count_mismatch",
                message: format!(
                    "resolved {:?}, expected {:?}",
                    content.definition_counts(),
                    fixture.counts
                ),
            });
        }
        if content.definition_counts().total() != fixture.definitions() {
            return Err(Failure {
                code: "runtime_content.count_mismatch",
                message: format!(
                    "resolved {} definitions, generated {}",
                    content.definition_counts().total(),
                    fixture.definitions()
                ),
            });
        }

        let start = Instant::now();
        let checksum = content.documents_checksum();
        black_box(elapsed_ms(start));

        let hex = checksum.strip_prefix("blake3:").unwrap_or(&checksum);
        if hex.len() != 64 || !hex.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            return Err(Failure {
                code: "runtime_content.bad_checksum",
                message: format!("checksum {checksum:?} is not blake3:<64 hex>"),
            });
        }
        match &expected_checksum {
            Some(expected) if expected != &checksum => {
                return Err(Failure {
                    code: "runtime_content.unstable_checksum",
                    message: format!("checksum changed from {expected} to {checksum}"),
                });
            }
            None => expected_checksum = Some(checksum.clone()),
            Some(_) => {}
        }

        let start = Instant::now();
        let hits = run_lookups(&content, &lookups);
        let elapsed = start.elapsed().as_secs_f64();
        lookup_samples.push(if elapsed > 0.0 {
            LOOKUPS as f64 / elapsed
        } else {
            f64::INFINITY
        });

        if hits != LOOKUPS {
            return Err(Failure {
                code: "runtime_content.lookup_miss",
                message: format!("{hits} of {LOOKUPS} lookups resolved"),
            });
        }
    }

    let checksum = expected_checksum.unwrap_or_default();
    let hex = checksum.strip_prefix("blake3:").unwrap_or(&checksum);

    println!(
        "RUNTIME_CONTENT packs={} definitions={} build_ms={:.3} lookups_per_s={:.0} \
         checksum={} status=ok",
        config.packs,
        fixture.definitions(),
        median(&build_samples),
        median(&lookup_samples),
        hex
    );
    Ok(())
}

/// Synthesize `packs` packs of documents with references that stay in-pack.
fn build_fixture(config: &Config) -> Result<Fixture, Failure> {
    let mut documents = ContentDocuments::empty();
    let per_kind = config.defs_per_pack / 6;
    let extra = config.defs_per_pack % 6;

    for pack in 1..=config.packs {
        let namespace = format!("pack{pack:04}");
        let mut first: [Option<String>; 6] = std::array::from_fn(|_| None);

        for item in 1..=config.defs_per_pack {
            let id = format!("{namespace}:item{item:04}");
            let kind_index = (item - 1) % 6;
            let kind = DocumentKind::ALL[kind_index];
            if first[kind_index].is_none() {
                first[kind_index] = Some(id.clone());
            }

            match kind {
                DocumentKind::Material => documents.materials.materials.push(material(&id)),
                DocumentKind::Prop => documents.props.props.push(prop(&id)),
                DocumentKind::Room => documents.rooms.rooms.push(room(&id)),
                DocumentKind::Recipe => documents.recipes.recipes.push(recipe(&id, &first[0])),
                DocumentKind::Building => {
                    documents
                        .buildings
                        .buildings
                        .push(building(&id, &first[0], &first[2]));
                }
                DocumentKind::Tech => {
                    documents.tech.tech.push(tech(&id, &first[4]));
                }
            }
        }

        if first.iter().any(Option::is_none) {
            return Err(Failure {
                code: "runtime_content.incomplete_pack",
                message: format!("pack {pack} did not define all six kinds"),
            });
        }
    }

    let packs = config.packs;
    let counts = DefinitionCounts {
        materials: packs * per_kind + extra.min(1) * packs,
        props: packs * per_kind + extra.min(2).saturating_sub(1) * packs,
        rooms: packs * per_kind + extra.min(3).saturating_sub(2) * packs,
        recipes: packs * per_kind + extra.min(4).saturating_sub(3) * packs,
        buildings: packs * per_kind + extra.min(5).saturating_sub(4) * packs,
        tech: packs * per_kind + extra.saturating_sub(5) * packs,
    };

    Ok(Fixture {
        documents,
        packs,
        defs_per_pack: config.defs_per_pack,
        counts,
    })
}

fn material(id: &str) -> MaterialDef {
    MaterialDef {
        id: id.to_owned(),
        name_key: "content.material.runtime_content".to_owned(),
        category: MaterialCategory::Wood,
        density_kg_m3: 700.0,
        color: [0.4, 0.3, 0.2],
        cost_per_litre: 1.25,
        tags: vec!["bench".to_owned()],
        draft: false,
    }
}

fn prop(id: &str) -> PropDef {
    PropDef {
        id: id.to_owned(),
        name_key: "content.prop.runtime_content".to_owned(),
        footprint_m: [1.0, 1.0],
        height_m: 0.5,
        cost: 2.0,
        allowed_rooms: Vec::new(),
        tags: vec!["bench".to_owned()],
        draft: false,
    }
}

fn room(id: &str) -> RoomDef {
    RoomDef {
        id: id.to_owned(),
        name_key: "content.room.runtime_content".to_owned(),
        category: RoomCategory::Living,
        min_area_m2: 4.0,
        required_tags: vec!["bench".to_owned()],
        draft: false,
    }
}

fn recipe(id: &str, material_id: &Option<String>) -> RecipeDef {
    RecipeDef {
        id: id.to_owned(),
        name_key: "content.recipe.runtime_content".to_owned(),
        inputs: Vec::new(),
        outputs: vec![MaterialQuantity {
            material: material_id.clone().unwrap_or_default(),
            quantity: 1,
        }],
        seconds: 10,
    }
}

fn building(id: &str, material_id: &Option<String>, room_id: &Option<String>) -> BuildingDef {
    BuildingDef {
        id: id.to_owned(),
        name_key: "content.building.runtime_content".to_owned(),
        footprint: [1, 1],
        stories: 1,
        rooms: vec![room_id.clone().unwrap_or_default()],
        materials: vec![MaterialQuantity {
            material: material_id.clone().unwrap_or_default(),
            quantity: 1,
        }],
    }
}

fn tech(id: &str, building_id: &Option<String>) -> TechDef {
    TechDef {
        id: id.to_owned(),
        name_key: "content.tech.runtime_content".to_owned(),
        cost: 10,
        requires: Vec::new(),
        unlocks: vec![building_id.clone().unwrap_or_default()],
    }
}

/// Fixed 1,000-lookup sample spread across packs and kinds.
fn build_lookups(config: &Config) -> Vec<Lookup> {
    let mut lookups = Vec::with_capacity(LOOKUPS);
    for sample in 0..LOOKUPS {
        let pack = 1 + (sample * 37 + 11) % config.packs;
        let kind_index = sample % 6;
        let kind = DocumentKind::ALL[kind_index];
        let per_kind = config.defs_per_pack / 6;
        let extra = config.defs_per_pack % 6;
        let entries = per_kind + usize::from(kind_index < extra);
        let slot = (sample / 6) % entries;
        let item = kind_index + 1 + 6 * slot;
        lookups.push(Lookup {
            kind,
            id: format!("pack{pack:04}:item{item:04}"),
        });
    }
    lookups
}

/// Run the sample and return how many lookups resolved.
fn run_lookups(content: &RuntimeContent, lookups: &[Lookup]) -> usize {
    let mut hits = 0;
    for lookup in lookups {
        let found = match lookup.kind {
            DocumentKind::Material => black_box(content.material(&lookup.id)).is_some(),
            DocumentKind::Prop => black_box(content.prop(&lookup.id)).is_some(),
            DocumentKind::Room => black_box(content.room(&lookup.id)).is_some(),
            DocumentKind::Recipe => black_box(content.recipe(&lookup.id)).is_some(),
            DocumentKind::Building => black_box(content.building(&lookup.id)).is_some(),
            DocumentKind::Tech => black_box(content.tech(&lookup.id)).is_some(),
        };
        hits += usize::from(found);
    }
    hits
}

fn elapsed_ms(start: Instant) -> f64 {
    start.elapsed().as_secs_f64() * 1_000.0
}

fn median(samples: &[f64]) -> f64 {
    let mut sorted = samples.to_vec();
    sorted.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    if sorted.is_empty() {
        return 0.0;
    }
    let mid = sorted.len() / 2;
    if sorted.len().is_multiple_of(2) {
        (sorted[mid - 1] + sorted[mid]) / 2.0
    } else {
        sorted[mid]
    }
}

fn parse_config() -> Result<Option<Config>, Failure> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        print_usage();
        return Ok(None);
    }
    if let Some(unknown) = args.iter().find(|arg| {
        arg.starts_with("--")
            && !matches!(
                arg.as_str(),
                "--smoke" | "--packs" | "--defs-per-pack" | "--runs"
            )
    }) {
        return Err(usage(format!("unknown option {unknown}")));
    }

    let smoke = args.iter().any(|arg| arg == "--smoke");
    let default_packs = if smoke { SMOKE_PACKS } else { DEFAULT_PACKS };
    let default_runs = if smoke { SMOKE_RUNS } else { MEASURED_RUNS };
    let packs = option(&args, "--packs")?.unwrap_or(default_packs);
    let defs_per_pack = option(&args, "--defs-per-pack")?.unwrap_or(DEFAULT_DEFS_PER_PACK);
    let runs = option(&args, "--runs")?.unwrap_or(default_runs);

    if packs == 0 {
        return Err(usage("--packs must be at least 1"));
    }
    if packs > MAX_PACKS {
        return Err(usage(format!("--packs must be at most {MAX_PACKS}")));
    }
    if defs_per_pack < MIN_DEFS_PER_PACK {
        return Err(usage(format!(
            "--defs-per-pack must be at least {MIN_DEFS_PER_PACK} so every pack defines all six kinds"
        )));
    }
    if defs_per_pack > MAX_DEFS_PER_PACK {
        return Err(usage(format!(
            "--defs-per-pack must be at most {MAX_DEFS_PER_PACK}"
        )));
    }
    if runs == 0 {
        return Err(usage("--runs must be at least 1"));
    }
    if packs
        .checked_mul(defs_per_pack)
        .is_none_or(|defs| defs > MAX_DEFINITIONS)
    {
        return Err(usage(format!(
            "packs * defs-per-pack must be at most {MAX_DEFINITIONS}"
        )));
    }

    Ok(Some(Config {
        packs,
        defs_per_pack,
        runs,
    }))
}

fn option(args: &[String], name: &str) -> Result<Option<usize>, Failure> {
    let Some(index) = args.iter().position(|arg| arg == name) else {
        return Ok(None);
    };
    let raw = args
        .get(index + 1)
        .ok_or_else(|| usage(format!("{name} needs a value")))?;
    let value = raw.parse::<usize>().map_err(|_| {
        usage(format!(
            "{name} value {raw:?} is not a non-negative integer"
        ))
    })?;
    Ok(Some(value))
}

fn usage(message: impl Into<String>) -> Failure {
    Failure {
        code: "runtime_content.usage",
        message: message.into(),
    }
}

fn print_usage() {
    println!("usage: runtime_content [--smoke] [--packs N] [--defs-per-pack N] [--runs N]");
    println!(
        "  default: {DEFAULT_PACKS} packs, {DEFAULT_DEFS_PER_PACK} definitions/pack, {MEASURED_RUNS} runs"
    );
    println!("  smoke:   {SMOKE_PACKS} packs, {DEFAULT_DEFS_PER_PACK} definitions/pack, {SMOKE_RUNS} run");
    println!(
        "  prints one RUNTIME_CONTENT line with median build_ms, median lookups/s, and the documents checksum"
    );
}

#[cfg(test)]
mod tests {
    use super::{
        build_fixture, build_lookups, run_lookups, Config, DefinitionCounts, DEFAULT_DEFS_PER_PACK,
        DEFAULT_PACKS, LOOKUPS, MEASURED_RUNS, MIN_DEFS_PER_PACK, SMOKE_PACKS, SMOKE_RUNS,
    };
    use core_city::content_docs::ContentDocuments;
    use core_city::runtime_content::RuntimeContent;

    fn config(packs: usize, defs_per_pack: usize, runs: usize) -> Config {
        Config {
            packs,
            defs_per_pack,
            runs,
        }
    }

    #[test]
    fn fixture_counts_cover_every_kind_and_build_resolves() {
        let fixture = build_fixture(&config(8, 6, 1)).expect("fixture");
        assert_eq!(fixture.definitions(), 48);
        assert_eq!(
            fixture.counts,
            DefinitionCounts {
                materials: 8,
                props: 8,
                rooms: 8,
                recipes: 8,
                buildings: 8,
                tech: 8,
            }
        );

        let content = RuntimeContent::build(&ContentDocuments::empty(), Some(&fixture.documents))
            .expect("fixture resolves");
        assert_eq!(content.definition_counts(), fixture.counts);
        assert!(content.contains_material("pack0001:item0001"));
        assert!(content.contains_prop("pack0001:item0002"));
        assert!(content.contains_room("pack0001:item0003"));
        assert!(content.contains_recipe("pack0001:item0004"));
        assert!(content.contains_building("pack0001:item0005"));
        assert!(content.contains_tech("pack0001:item0006"));
    }

    #[test]
    fn extra_definitions_land_on_earlier_kinds() {
        let fixture = build_fixture(&config(2, 9, 1)).expect("fixture");
        assert_eq!(
            fixture.counts,
            DefinitionCounts {
                materials: 4,
                props: 4,
                rooms: 4,
                recipes: 2,
                buildings: 2,
                tech: 2,
            }
        );
        assert_eq!(fixture.definitions(), 18);
    }

    #[test]
    fn lookups_all_hit_and_checksum_is_stable() {
        let fixture = build_fixture(&config(16, 6, 1)).expect("fixture");
        let lookups = build_lookups(&config(16, 6, 1));
        assert_eq!(lookups.len(), LOOKUPS);

        let base = ContentDocuments::empty();
        let first = RuntimeContent::build(&base, Some(&fixture.documents)).expect("first");
        let second = RuntimeContent::build(&base, Some(&fixture.documents)).expect("second");

        assert_eq!(run_lookups(&first, &lookups), LOOKUPS);
        assert_eq!(first.documents_checksum(), second.documents_checksum());
        assert_eq!(first.documents_checksum().len(), 71);
    }

    #[test]
    fn lookups_cover_all_six_kinds() {
        let lookups = build_lookups(&config(16, 6, 1));
        let mut kinds = [0usize; 6];
        for lookup in &lookups {
            kinds[lookup.kind as usize] += 1;
        }
        assert!(kinds.iter().all(|count| *count > 0));
        assert_eq!(kinds.iter().sum::<usize>(), LOOKUPS);
    }

    #[test]
    fn defaults_are_sized_for_scale_and_smoke() {
        assert_eq!(DEFAULT_PACKS, 1000);
        assert_eq!(DEFAULT_DEFS_PER_PACK, 6);
        assert_eq!(SMOKE_PACKS, 16);
        assert_eq!(SMOKE_RUNS, 1);
        assert_eq!(MEASURED_RUNS, 3);
        assert_eq!(MIN_DEFS_PER_PACK, 6);
        assert_eq!(LOOKUPS, 1000);
    }
}
