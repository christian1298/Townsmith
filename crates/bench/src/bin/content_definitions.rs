//! Deterministic content-definition listing and serialization benchmark.
//!
//! Builds one synthetic [`RuntimeContent`] from in-memory [`ContentDocuments`]
//! and measures two read-side equivalents over many packs, entries, and kinds:
//!
//! - a full canonical listing: every definition in [`DEFINITION_KINDS`] order
//!   and sorted ID order, serialized once as a compact JSON document;
//! - paged batch listings mirroring the read-surface listing contract (empty
//!   kind selects all six kinds, canonical `(kind, id)` order, exclusive
//!   `<kind>:<id>` cursor, default 50 / max 200 page size, kind and namespace
//!   filters, bounded pages), walked from the first page to the last.
//!
//! The fixture is `--packs` synthetic packs, each contributing
//! `--defs-per-pack` definitions spread round-robin across materials, props,
//! rooms, recipes, buildings, and tech. IDs are valid namespaced content IDs:
//! pack `p` contributes `pack{p:04}:item{i:04}` for `i` in
//! `1..=defs_per_pack`. Cross-references stay inside the pack: a recipe
//! produces the pack's first material, a building uses the pack's first room
//! and material, and a tech node unlocks the pack's first building. Each entry
//! carries live provenance (`pack_id = "<namespace>:pack"`, version `0.1.0`).
//! `--defs-per-pack` is at least 6 so every pack defines all six kinds.
//!
//! This is a bench-side projection over the public core surface
//! ([`RuntimeContent::definition_ids_for_kind`],
//! [`RuntimeContent::definition_name_key`],
//! [`RuntimeContent::definition_value`], [`RuntimeContent::definition_counts`],
//! and [`RuntimeContent::documents_checksum`]); it does not depend on the Godot
//! bridge or server. Paged walks are verified against the sorted full-list
//! order checksum, entry counts, and expected page counts. Full and paged
//! payloads are bounded by the per-page limit and the fixture caps; the full
//! listing JSON is hashed and dropped, never printed.
//!
//! Each measured run repeats the full listing and every page walk. Reported
//! timings are medians of the per-run wall-clock samples from this machine and
//! are not a CI threshold. The final `CONTENT_DEFINITIONS_BENCH` marker holds
//! only deterministic counters, order, and checksums:
//!
//! ```text
//! timings_ms machine=local full_listing=1.234 paged_all_default=2.345 ... ...
//! CONTENT_DEFINITIONS_BENCH packs=1000 defs_per_pack=6 definitions=6000 runs=3 page_size=50 listing_entries=6000 listing_bytes=... listing_checksum=0x... order_checksum=0x... paged_all_default_pages=120 ... parity=1 documents_checksum=blake3:<64 hex> status=ok
//! ```
//!
//! ```text
//! cargo run --release -p townsmith-bench --bin content_definitions -- --smoke
//! cargo run --release -p townsmith-bench --bin content_definitions
//! cargo run --release -p townsmith-bench --bin content_definitions -- --packs 250 --defs-per-pack 12
//! ```
//!
//! This is a CPU-only data-structure microbenchmark for read-side content
//! definitions. It is not a render gate and does not measure document parsing,
//! filesystem I/O, world application, networking, or Godot.

use std::hint::black_box;
use std::time::Instant;

use core_city::content_docs::{
    BuildingDef, ContentDocuments, MaterialQuantity, RecipeDef, TechDef,
};
use core_city::registry::{MaterialCategory, MaterialDef, PropDef, RoomCategory, RoomDef};
use core_city::runtime_content::{DefinitionCounts, RuntimeContent, DEFINITION_KINDS};
use serde_json::{json, Value};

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
/// Bridge default page size when the caller passes `limit = 0`.
const DEFAULT_PAGE_LIMIT: usize = 50;
/// Bridge maximum page size; larger limits clamp to this.
const MAX_PAGE_LIMIT: usize = 200;
/// Minimum definitions per pack: one of every kind, so references resolve.
const MIN_DEFS_PER_PACK: usize = 6;
/// Highest supported pack count (IDs use four digits).
const MAX_PACKS: usize = 10_000;
/// Highest supported per-pack definition count.
const MAX_DEFS_PER_PACK: usize = 6_000;
/// Total-definition cap to keep a mistyped argument from exhausting memory.
const MAX_DEFINITIONS: usize = 50_000;
/// Highest supported run count.
const MAX_RUNS: usize = 100;

/// Synthetic pack version stamped on every live entry.
const PACK_VERSION: &str = "0.1.0";
/// Synthetic filter prefix matching packs `0001..=0099`.
const WALK_NAMESPACE_FILTER: &str = "pack00";
/// Synthetic single-kind filter for the kind-only page walk.
const WALK_KIND_FILTER: &str = "recipes";
/// Synthetic single-kind filter for the combined kind+namespace page walk.
const WALK_COMBINED_KIND: &str = "buildings";

/// Stable FNV-1a 64 offset basis.
const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
/// Stable FNV-1a 64 prime.
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;
/// Field separator inside one order-checksum entry; no ID or kind uses it.
const FIELD_SEPARATOR: u8 = 0x1f;
/// Page separator in the paged-payload checksum.
const PAGE_SEPARATOR: u8 = 0x1e;

/// Pinned smoke fixture identity. Update only for an intentional fixture or
/// formatting change, and update the docs/15 line with it.
const SMOKE_DOCUMENTS_CHECKSUM: &str =
    "blake3:de887c0805db5ae2d090c98cd8848aa7d193bcd83fcdab17d21e4a9ac0050b7e";
const SMOKE_ORDER_CHECKSUM: u64 = 0x574b_095a_cdb5_53f9;
const SMOKE_LISTING_BYTES: usize = 34_116;
const SMOKE_LISTING_CHECKSUM: u64 = 0x7453_7c43_7852_bc24;
const SMOKE_PAGED_ALL_DEFAULT_BYTES: usize = 34_387;
const SMOKE_PAGED_ALL_DEFAULT_CHECKSUM: u64 = 0xabe9_c997_5c3d_a549;

#[derive(Debug)]
struct Config {
    smoke: bool,
    packs: usize,
    defs_per_pack: usize,
    runs: usize,
    page_size: usize,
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

/// One resolved listing entry, matching the structured read-surface shape.
struct ListingEntry {
    kind: &'static str,
    id: String,
    name: String,
    pack_id: String,
    definition: Value,
}

impl ListingEntry {
    fn into_json(self) -> Value {
        json!({
            "status": "ok",
            "kind": self.kind,
            "id": self.id,
            "found": true,
            "name": self.name,
            "source": "live",
            "pack_id": self.pack_id,
            "pack_version": PACK_VERSION,
            "definition": self.definition,
        })
    }
}

/// Deterministic outputs of the full listing phase.
#[derive(Debug, Clone, PartialEq, Eq)]
struct FullStats {
    entries: usize,
    bytes: usize,
    order_checksum: u64,
    listing_checksum: u64,
}

/// One paged walk shape.
#[derive(Debug, Clone, Copy)]
struct WalkSpec {
    name: &'static str,
    kind: Option<&'static str>,
    namespace: &'static str,
    limit: usize,
}

/// Deterministic expected results for one walk, derived from the sorted
/// full-list definition order.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct WalkReference {
    entries: usize,
    order_checksum: u64,
    expected_pages: usize,
}

/// Deterministic outputs of one full paged walk.
#[derive(Debug, Clone, PartialEq, Eq)]
struct WalkStats {
    pages: usize,
    entries: usize,
    bytes: usize,
    order_checksum: u64,
    payload_checksum: u64,
}

/// One built page's bounded metadata.
struct PageMeta {
    count: usize,
    bytes: usize,
    truncated: bool,
    next_after: Option<String>,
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
            "CONTENT_DEFINITIONS_BENCH status=error code={} message={}",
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
    let base = ContentDocuments::empty();
    let content =
        RuntimeContent::build(&base, Some(&fixture.documents)).map_err(|error| Failure {
            code: error.code(),
            message: error.to_string(),
        })?;
    if content.definition_counts() != fixture.counts {
        return Err(Failure {
            code: "content_definitions.count_mismatch",
            message: format!(
                "resolved {:?}, expected {:?}",
                content.definition_counts(),
                fixture.counts
            ),
        });
    }
    if content.definition_counts().total() != fixture.definitions() {
        return Err(Failure {
            code: "content_definitions.count_mismatch",
            message: format!(
                "resolved {} definitions, generated {}",
                content.definition_counts().total(),
                fixture.definitions()
            ),
        });
    }

    let documents_checksum = content.documents_checksum();
    let hex = documents_checksum
        .strip_prefix("blake3:")
        .unwrap_or(&documents_checksum);
    if hex.len() != 64 || !hex.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        return Err(Failure {
            code: "content_definitions.bad_checksum",
            message: format!("checksum {documents_checksum:?} is not blake3:<64 hex>"),
        });
    }

    let walks = walk_specs(&config);
    let references: Vec<WalkReference> = walks
        .iter()
        .map(|spec| reference_walk(&content, spec))
        .collect::<Result<_, _>>()?;

    let mut full_samples = Vec::with_capacity(config.runs);
    let mut walk_samples: Vec<Vec<f64>> = vec![Vec::with_capacity(config.runs); walks.len()];
    let mut expected_full: Option<FullStats> = None;
    let mut expected_walks: Option<Vec<WalkStats>> = None;

    for _ in 0..config.runs {
        let start = Instant::now();
        let full = render_full_listing(&content, &config, &fixture, &documents_checksum)?;
        full_samples.push(elapsed_ms(start));

        if full.entries != fixture.definitions() {
            return Err(Failure {
                code: "content_definitions.entry_mismatch",
                message: format!(
                    "full listing has {} entries, expected {}",
                    full.entries,
                    fixture.definitions()
                ),
            });
        }
        if let Some(all) = references.first() {
            if full.order_checksum != all.order_checksum {
                return Err(Failure {
                    code: "content_definitions.order_mismatch",
                    message: format!(
                        "full listing order 0x{:016x} differs from reference 0x{:016x}",
                        full.order_checksum, all.order_checksum
                    ),
                });
            }
        }

        let mut run_walks = Vec::with_capacity(walks.len());
        for (index, spec) in walks.iter().enumerate() {
            let start = Instant::now();
            let stats = walk_pages(&content, &config, spec)?;
            walk_samples[index].push(elapsed_ms(start));
            verify_walk(&stats, &references[index], spec.name)?;
            run_walks.push(stats);
        }

        match &expected_full {
            Some(previous) => {
                if previous != &full {
                    return Err(Failure {
                        code: "content_definitions.unstable_listing",
                        message: format!("full listing changed from {:?} to {:?}", previous, full),
                    });
                }
                if expected_walks.as_deref() != Some(run_walks.as_slice()) {
                    return Err(Failure {
                        code: "content_definitions.unstable_pages",
                        message: "paged walk outputs changed between runs".to_owned(),
                    });
                }
            }
            None => {
                expected_full = Some(full.clone());
                expected_walks = Some(run_walks.clone());
                if config.smoke
                    && config.packs == SMOKE_PACKS
                    && config.defs_per_pack == DEFAULT_DEFS_PER_PACK
                    && config.page_size == DEFAULT_PAGE_LIMIT
                {
                    verify_smoke_pins(&full, &documents_checksum, &run_walks)?;
                }
            }
        }
    }

    let full = expected_full.as_ref().ok_or_else(|| Failure {
        code: "content_definitions.missing_result",
        message: "no measured run completed".to_owned(),
    })?;
    let walk_stats = expected_walks.as_ref().ok_or_else(|| Failure {
        code: "content_definitions.missing_result",
        message: "no paged walk completed".to_owned(),
    })?;

    let timing_fields: Vec<String> = walks
        .iter()
        .enumerate()
        .map(|(index, spec)| format!("{}={:.3}", spec.name, median(&walk_samples[index])))
        .collect();
    println!(
        "timings_ms machine=local full_listing={:.3} {}",
        median(&full_samples),
        timing_fields.join(" ")
    );

    let mut marker_fields = Vec::with_capacity(walks.len());
    for (spec, stats) in walks.iter().zip(walk_stats) {
        marker_fields.push(format!(
            "paged_{}_pages={} paged_{}_entries={} paged_{}_bytes={} paged_{}_checksum=0x{:016x}",
            spec.name,
            stats.pages,
            spec.name,
            stats.entries,
            spec.name,
            stats.bytes,
            spec.name,
            stats.payload_checksum
        ));
    }

    println!(
        "CONTENT_DEFINITIONS_BENCH packs={} defs_per_pack={} definitions={} runs={} \
         page_size={} listing_entries={} listing_bytes={} listing_checksum=0x{:016x} \
         order_checksum=0x{:016x} {} parity=1 documents_checksum={} status=ok",
        config.packs,
        config.defs_per_pack,
        fixture.definitions(),
        config.runs,
        config.page_size,
        full.entries,
        full.bytes,
        full.listing_checksum,
        full.order_checksum,
        marker_fields.join(" "),
        documents_checksum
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
            let kind = core_city::content_docs::DocumentKind::ALL[kind_index];
            if first[kind_index].is_none() {
                first[kind_index] = Some(id.clone());
            }

            match kind {
                core_city::content_docs::DocumentKind::Material => {
                    documents.materials.materials.push(material(&id))
                }
                core_city::content_docs::DocumentKind::Prop => {
                    documents.props.props.push(prop(&id))
                }
                core_city::content_docs::DocumentKind::Room => {
                    documents.rooms.rooms.push(room(&id))
                }
                core_city::content_docs::DocumentKind::Recipe => {
                    documents.recipes.recipes.push(recipe(&id, &first[0]))
                }
                core_city::content_docs::DocumentKind::Building => documents
                    .buildings
                    .buildings
                    .push(building(&id, &first[0], &first[2])),
                core_city::content_docs::DocumentKind::Tech => {
                    documents.tech.tech.push(tech(&id, &first[4]))
                }
            }
        }

        if first.iter().any(Option::is_none) {
            return Err(Failure {
                code: "content_definitions.incomplete_pack",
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
        name_key: "content.material.definition_bench".to_owned(),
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
        name_key: "content.prop.definition_bench".to_owned(),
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
        name_key: "content.room.definition_bench".to_owned(),
        category: RoomCategory::Living,
        min_area_m2: 4.0,
        required_tags: vec!["bench".to_owned()],
        draft: false,
    }
}

fn recipe(id: &str, material_id: &Option<String>) -> RecipeDef {
    RecipeDef {
        id: id.to_owned(),
        name_key: "content.recipe.definition_bench".to_owned(),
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
        name_key: "content.building.definition_bench".to_owned(),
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
        name_key: "content.tech.definition_bench".to_owned(),
        cost: 10,
        requires: Vec::new(),
        unlocks: vec![building_id.clone().unwrap_or_default()],
    }
}

fn walk_specs(config: &Config) -> Vec<WalkSpec> {
    vec![
        WalkSpec {
            name: "all_default",
            kind: None,
            namespace: "",
            limit: config.page_size,
        },
        WalkSpec {
            name: "all_max",
            kind: None,
            namespace: "",
            limit: MAX_PAGE_LIMIT,
        },
        WalkSpec {
            name: "kind_default",
            kind: Some(WALK_KIND_FILTER),
            namespace: "",
            limit: config.page_size,
        },
        WalkSpec {
            name: "namespace_max",
            kind: None,
            namespace: WALK_NAMESPACE_FILTER,
            limit: MAX_PAGE_LIMIT,
        },
        WalkSpec {
            name: "kind_namespace_default",
            kind: Some(WALK_COMBINED_KIND),
            namespace: WALK_NAMESPACE_FILTER,
            limit: config.page_size,
        },
    ]
}

/// Mirror the read surface's default/max page-size rule.
fn effective_limit(limit: usize) -> usize {
    if limit == 0 {
        DEFAULT_PAGE_LIMIT
    } else {
        limit.min(MAX_PAGE_LIMIT)
    }
}

fn pack_id_for(id: &str) -> String {
    let namespace = id.split_once(':').map_or(id, |(namespace, _)| namespace);
    format!("{namespace}:pack")
}

/// Virtual prefix/equality check for `pack_id = "<namespace>:pack"` without an
/// allocation per candidate ID.
fn pack_id_matches(namespace: &str, filter: &str) -> bool {
    const SUFFIX: &str = ":pack";
    if filter.is_empty() {
        return true;
    }
    if filter.len() <= namespace.len() {
        namespace.starts_with(filter)
    } else if let Some(remainder) = filter.strip_prefix(namespace) {
        SUFFIX.starts_with(remainder)
    } else {
        false
    }
}

/// Match a definition ID against the read surface's namespace-prefix filter.
///
/// In the single-live-pack bridge, `namespace` matches the active pack id or
/// namespace or a definition-id prefix. Here each synthetic definition carries
/// its own pack id (`<namespace>:pack`) and namespace.
fn namespace_matches(filter: &str, id: &str) -> bool {
    if filter.is_empty() {
        return true;
    }
    let Some((namespace, _)) = id.split_once(':') else {
        return id == filter || id.starts_with(filter);
    };
    pack_id_matches(namespace, filter)
        || namespace == filter
        || id == filter
        || id.starts_with(filter)
}

fn parse_cursor(after: &str) -> Result<Option<(usize, &str)>, Failure> {
    if after.is_empty() {
        return Ok(None);
    }
    let Some((kind, id)) = after.split_once(':') else {
        return Err(Failure {
            code: "content_definitions.bad_cursor",
            message: "cursor must be '<kind>:<id>'".to_owned(),
        });
    };
    let Some(kind_index) = DEFINITION_KINDS
        .iter()
        .position(|candidate| *candidate == kind)
    else {
        return Err(Failure {
            code: "content_definitions.bad_cursor",
            message: format!("cursor kind {kind:?} is not a definition kind"),
        });
    };
    if id.is_empty() {
        return Err(Failure {
            code: "content_definitions.bad_cursor",
            message: "cursor id must not be empty".to_owned(),
        });
    }
    Ok(Some((kind_index, id)))
}

fn selected_kinds(
    kind_filter: Option<&'static str>,
) -> Result<Vec<(usize, &'static str)>, Failure> {
    match kind_filter {
        None => Ok(DEFINITION_KINDS
            .iter()
            .enumerate()
            .map(|(index, kind)| (index, *kind))
            .collect()),
        Some(kind) => {
            let Some(index) = DEFINITION_KINDS
                .iter()
                .position(|candidate| *candidate == kind)
            else {
                return Err(Failure {
                    code: "content_definitions.bad_kind",
                    message: format!("kind {kind:?} is not a definition kind"),
                });
            };
            Ok(vec![(index, kind)])
        }
    }
}

fn build_entry(
    content: &RuntimeContent,
    kind: &'static str,
    id: &str,
) -> Result<ListingEntry, Failure> {
    let name = content
        .definition_name_key(kind, id)
        .ok_or_else(|| Failure {
            code: "content_definitions.lookup_miss",
            message: format!("missing name key for {kind} {id}"),
        })?
        .to_owned();
    let definition = content.definition_value(kind, id).ok_or_else(|| Failure {
        code: "content_definitions.lookup_miss",
        message: format!("missing definition for {kind} {id}"),
    })?;
    Ok(ListingEntry {
        kind,
        id: id.to_owned(),
        name,
        pack_id: pack_id_for(id),
        definition,
    })
}

fn fold_byte(hash: &mut u64, byte: u8) {
    *hash ^= u64::from(byte);
    *hash = hash.wrapping_mul(FNV_PRIME);
}

fn fold_bytes(hash: &mut u64, bytes: &[u8]) {
    for &byte in bytes {
        fold_byte(hash, byte);
    }
}

fn fold_order_fields(
    hash: &mut u64,
    kind: &str,
    id: &str,
    name: &str,
    pack_id: &str,
    pack_version: &str,
) {
    for part in [kind, id, name, pack_id, pack_version] {
        fold_bytes(hash, part.as_bytes());
        fold_byte(hash, FIELD_SEPARATOR);
    }
}

fn fold_entry_order(hash: &mut u64, entry: &ListingEntry) {
    fold_order_fields(
        hash,
        entry.kind,
        &entry.id,
        &entry.name,
        &entry.pack_id,
        PACK_VERSION,
    );
}

fn fnv1a64(bytes: &[u8]) -> u64 {
    bytes.iter().fold(FNV_OFFSET, |mut hash, &byte| {
        hash ^= u64::from(byte);
        hash.wrapping_mul(FNV_PRIME)
    })
}

/// Render the full canonical listing JSON for every resolved definition.
fn render_full_listing(
    content: &RuntimeContent,
    config: &Config,
    fixture: &Fixture,
    documents_checksum: &str,
) -> Result<FullStats, Failure> {
    let mut entries = Vec::with_capacity(fixture.definitions());
    let mut order_checksum = FNV_OFFSET;

    for kind in DEFINITION_KINDS {
        let ids = content.definition_ids_for_kind(kind);
        if !ids.windows(2).all(|pair| pair[0] <= pair[1]) {
            return Err(Failure {
                code: "content_definitions.unordered_ids",
                message: format!("resolved IDs for {kind} are not sorted"),
            });
        }
        for id in ids {
            let entry = build_entry(content, kind, id)?;
            fold_entry_order(&mut order_checksum, &entry);
            entries.push(entry.into_json());
        }
    }

    let total = entries.len();
    let counts = content.definition_counts();
    let payload = json!({
        "status": "ok",
        "format_version": 1,
        "packs": config.packs,
        "definitions": total,
        "checksum": documents_checksum,
        "kinds": {
            "materials": counts.materials,
            "props": counts.props,
            "rooms": counts.rooms,
            "recipes": counts.recipes,
            "buildings": counts.buildings,
            "tech": counts.tech,
        },
        "entries": entries,
    });
    let text = serde_json::to_string(black_box(&payload)).map_err(|error| Failure {
        code: "content_definitions.serialize",
        message: error.to_string(),
    })?;
    let bytes = text.len();
    let listing_checksum = fnv1a64(text.as_bytes());
    black_box(&text);
    Ok(FullStats {
        entries: total,
        bytes,
        order_checksum,
        listing_checksum,
    })
}

/// One bounded paged-listing request.
struct PageQuery<'a> {
    kind: Option<&'static str>,
    namespace: &'a str,
    after: &'a str,
    limit: usize,
}

/// Running checksums over entries and serialized page payloads.
struct WalkHashes {
    order: u64,
    payload: u64,
}

impl WalkHashes {
    fn new() -> Self {
        Self {
            order: FNV_OFFSET,
            payload: FNV_OFFSET,
        }
    }
}

/// Build one bounded page payload, folding its entries into `hashes.order` and
/// its serialized bytes into `hashes.payload`.
fn list_page(
    content: &RuntimeContent,
    packs: usize,
    query: &PageQuery<'_>,
    hashes: &mut WalkHashes,
) -> Result<PageMeta, Failure> {
    let limit = effective_limit(query.limit);
    let cursor = parse_cursor(query.after)?;
    let selected = selected_kinds(query.kind)?;

    let mut matching: Vec<(usize, &'static str, String)> = Vec::new();
    for &(kind_index, selected_kind) in &selected {
        for id in content.definition_ids_for_kind(selected_kind) {
            if namespace_matches(query.namespace, id) {
                matching.push((kind_index, selected_kind, id.to_owned()));
            }
        }
    }

    let total = matching.len();
    let start = match cursor {
        None => 0,
        Some((cursor_kind, cursor_id)) => matching
            .iter()
            .position(|(kind_index, _, id)| (*kind_index, id.as_str()) > (cursor_kind, cursor_id))
            .unwrap_or(total),
    };
    let end = start.saturating_add(limit).min(total);
    let page = &matching[start..end];
    let truncated = end < total;
    let next_after = if truncated {
        page.last()
            .map(|(_, page_kind, page_id)| format!("{page_kind}:{page_id}"))
    } else {
        None
    };

    let mut entries = Vec::with_capacity(page.len());
    for (_, entry_kind, entry_id) in page {
        let entry = build_entry(content, entry_kind, entry_id)?;
        fold_entry_order(&mut hashes.order, &entry);
        entries.push(entry.into_json());
    }

    let kind_filter_json = query
        .kind
        .map_or(Value::Null, |kind| Value::String(kind.to_owned()));
    let namespace_filter_json = if query.namespace.is_empty() {
        Value::Null
    } else {
        Value::String(query.namespace.to_owned())
    };
    let after_json = if query.after.is_empty() {
        Value::Null
    } else {
        Value::String(query.after.to_owned())
    };
    let kinds: Vec<&str> = selected.iter().map(|(_, kind)| *kind).collect();
    let payload = json!({
        "status": "ok",
        "format_version": 1,
        "kind": kind_filter_json,
        "namespace": namespace_filter_json,
        "kinds": kinds,
        "packs": packs,
        "total": total,
        "count": entries.len(),
        "limit": limit,
        "after": after_json,
        "truncated": truncated,
        "next_after": next_after.clone(),
        "entries": entries,
    });
    let text = serde_json::to_string(black_box(&payload)).map_err(|error| Failure {
        code: "content_definitions.serialize",
        message: error.to_string(),
    })?;
    let bytes = text.len();
    fold_bytes(&mut hashes.payload, text.as_bytes());
    fold_byte(&mut hashes.payload, PAGE_SEPARATOR);
    black_box(&text);

    Ok(PageMeta {
        count: page.len(),
        bytes,
        truncated,
        next_after,
    })
}

fn walk_pages(
    content: &RuntimeContent,
    config: &Config,
    spec: &WalkSpec,
) -> Result<WalkStats, Failure> {
    let max_pages = content.definition_counts().total() + 1;
    let mut after = String::new();
    let mut pages = 0usize;
    let mut entries = 0usize;
    let mut bytes = 0usize;
    let mut hashes = WalkHashes::new();

    loop {
        let query = PageQuery {
            kind: spec.kind,
            namespace: spec.namespace,
            after: &after,
            limit: spec.limit,
        };
        let page = list_page(content, config.packs, &query, &mut hashes)?;
        pages += 1;
        entries += page.count;
        bytes += page.bytes;
        if !page.truncated {
            break;
        }
        let Some(next_after) = page.next_after else {
            return Err(Failure {
                code: "content_definitions.missing_cursor",
                message: format!("walk {} is truncated without next_after", spec.name),
            });
        };
        if next_after == after {
            return Err(Failure {
                code: "content_definitions.stalled_cursor",
                message: format!("walk {} cursor did not advance", spec.name),
            });
        }
        if pages >= max_pages {
            return Err(Failure {
                code: "content_definitions.page_bound",
                message: format!("walk {} exceeded {max_pages} pages", spec.name),
            });
        }
        after = next_after;
    }

    Ok(WalkStats {
        pages,
        entries,
        bytes,
        order_checksum: hashes.order,
        payload_checksum: hashes.payload,
    })
}

/// Expected sorted-filter list and page count for one walk, independent of the
/// paged projection.
fn reference_walk(content: &RuntimeContent, spec: &WalkSpec) -> Result<WalkReference, Failure> {
    let selected = selected_kinds(spec.kind)?;
    let mut entries = 0usize;
    let mut order_checksum = FNV_OFFSET;

    for &(_, kind) in &selected {
        for id in content.definition_ids_for_kind(kind) {
            if !namespace_matches(spec.namespace, id) {
                continue;
            }
            let name = content
                .definition_name_key(kind, id)
                .ok_or_else(|| Failure {
                    code: "content_definitions.lookup_miss",
                    message: format!("missing name key for {kind} {id}"),
                })?;
            let pack_id = pack_id_for(id);
            fold_order_fields(&mut order_checksum, kind, id, name, &pack_id, PACK_VERSION);
            entries += 1;
        }
    }

    let limit = effective_limit(spec.limit);
    let expected_pages = if entries == 0 {
        1
    } else {
        entries.div_ceil(limit)
    };
    Ok(WalkReference {
        entries,
        order_checksum,
        expected_pages,
    })
}

fn verify_walk(stats: &WalkStats, reference: &WalkReference, name: &str) -> Result<(), Failure> {
    if stats.entries != reference.entries {
        return Err(Failure {
            code: "content_definitions.walk_count_mismatch",
            message: format!(
                "walk {name} returned {} entries, expected {}",
                stats.entries, reference.entries
            ),
        });
    }
    if stats.pages != reference.expected_pages {
        return Err(Failure {
            code: "content_definitions.walk_page_mismatch",
            message: format!(
                "walk {name} used {} pages, expected {}",
                stats.pages, reference.expected_pages
            ),
        });
    }
    if stats.order_checksum != reference.order_checksum {
        return Err(Failure {
            code: "content_definitions.walk_order_mismatch",
            message: format!(
                "walk {name} order 0x{:016x} differs from sorted full-list 0x{:016x}",
                stats.order_checksum, reference.order_checksum
            ),
        });
    }
    Ok(())
}

fn verify_smoke_pins(
    full: &FullStats,
    documents_checksum: &str,
    walks: &[WalkStats],
) -> Result<(), Failure> {
    if documents_checksum != SMOKE_DOCUMENTS_CHECKSUM {
        return Err(Failure {
            code: "content_definitions.smoke_pin_drift",
            message: format!(
                "smoke documents checksum changed to {documents_checksum}, pinned {SMOKE_DOCUMENTS_CHECKSUM}"
            ),
        });
    }
    if full.order_checksum != SMOKE_ORDER_CHECKSUM {
        return Err(Failure {
            code: "content_definitions.smoke_pin_drift",
            message: format!(
                "smoke order checksum 0x{:016x} drifted from pinned 0x{SMOKE_ORDER_CHECKSUM:016x}",
                full.order_checksum
            ),
        });
    }
    if full.bytes != SMOKE_LISTING_BYTES {
        return Err(Failure {
            code: "content_definitions.smoke_pin_drift",
            message: format!(
                "smoke listing bytes {} drifted from pinned {SMOKE_LISTING_BYTES}",
                full.bytes
            ),
        });
    }
    if full.listing_checksum != SMOKE_LISTING_CHECKSUM {
        return Err(Failure {
            code: "content_definitions.smoke_pin_drift",
            message: format!(
                "smoke listing checksum 0x{:016x} drifted from pinned 0x{SMOKE_LISTING_CHECKSUM:016x}",
                full.listing_checksum
            ),
        });
    }
    let all_default = walks.first().ok_or_else(|| Failure {
        code: "content_definitions.smoke_pin_drift",
        message: "smoke run has no paged all-default walk".to_owned(),
    })?;
    if all_default.bytes != SMOKE_PAGED_ALL_DEFAULT_BYTES
        || all_default.payload_checksum != SMOKE_PAGED_ALL_DEFAULT_CHECKSUM
    {
        return Err(Failure {
            code: "content_definitions.smoke_pin_drift",
            message: format!(
                "smoke paged all-default bytes/checksum {}/0x{:016x} drifted from pinned {}/0x{SMOKE_PAGED_ALL_DEFAULT_CHECKSUM:016x}",
                all_default.bytes, all_default.payload_checksum, SMOKE_PAGED_ALL_DEFAULT_BYTES
            ),
        });
    }
    Ok(())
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
    parse_args(&args)
}

fn parse_args(args: &[String]) -> Result<Option<Config>, Failure> {
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        print_usage();
        return Ok(None);
    }

    let mut smoke = false;
    let mut packs: Option<usize> = None;
    let mut defs_per_pack: Option<usize> = None;
    let mut runs: Option<usize> = None;
    let mut page_size: Option<usize> = None;
    let mut index = 0usize;
    while let Some(arg) = args.get(index) {
        match arg.as_str() {
            "--smoke" => {
                if smoke {
                    return Err(usage("--smoke specified more than once"));
                }
                smoke = true;
                index += 1;
            }
            "--packs" => {
                set_option_once(&mut packs, value(args, &mut index, "--packs")?, "--packs")?;
            }
            "--defs-per-pack" => {
                set_option_once(
                    &mut defs_per_pack,
                    value(args, &mut index, "--defs-per-pack")?,
                    "--defs-per-pack",
                )?;
            }
            "--runs" => {
                set_option_once(&mut runs, value(args, &mut index, "--runs")?, "--runs")?;
            }
            "--page-size" => {
                set_option_once(
                    &mut page_size,
                    value(args, &mut index, "--page-size")?,
                    "--page-size",
                )?;
            }
            other if other.starts_with('-') => {
                return Err(usage(format!("unknown option {other}")));
            }
            other => return Err(usage(format!("unexpected argument {other}"))),
        }
    }

    let default_packs = if smoke { SMOKE_PACKS } else { DEFAULT_PACKS };
    let default_runs = if smoke { SMOKE_RUNS } else { MEASURED_RUNS };
    let packs = packs.unwrap_or(default_packs);
    let defs_per_pack = defs_per_pack.unwrap_or(DEFAULT_DEFS_PER_PACK);
    let runs = runs.unwrap_or(default_runs);
    let page_size = page_size.unwrap_or(DEFAULT_PAGE_LIMIT);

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
    if runs > MAX_RUNS {
        return Err(usage(format!("--runs must be at most {MAX_RUNS}")));
    }
    if page_size == 0 {
        return Err(usage("--page-size must be at least 1"));
    }
    if page_size > MAX_PAGE_LIMIT {
        return Err(usage(format!(
            "--page-size must be at most {MAX_PAGE_LIMIT}"
        )));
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
        smoke,
        packs,
        defs_per_pack,
        runs,
        page_size,
    }))
}

fn value(args: &[String], index: &mut usize, name: &str) -> Result<usize, Failure> {
    let raw = args
        .get(*index + 1)
        .ok_or_else(|| usage(format!("{name} needs a value")))?;
    let value = raw.parse::<usize>().map_err(|_| {
        usage(format!(
            "{name} value {raw:?} is not a non-negative integer"
        ))
    })?;
    *index += 2;
    Ok(value)
}

fn set_option_once(slot: &mut Option<usize>, value: usize, name: &str) -> Result<(), Failure> {
    if slot.is_some() {
        return Err(usage(format!("{name} specified more than once")));
    }
    *slot = Some(value);
    Ok(())
}

fn usage(message: impl Into<String>) -> Failure {
    Failure {
        code: "content_definitions.usage",
        message: message.into(),
    }
}

fn print_usage() {
    println!(
        "usage: content_definitions [--smoke] [--packs N] [--defs-per-pack N] [--page-size N] [--runs N]"
    );
    println!(
        "  default: {DEFAULT_PACKS} packs, {DEFAULT_DEFS_PER_PACK} definitions/pack, \
         page size {DEFAULT_PAGE_LIMIT}, {MEASURED_RUNS} runs"
    );
    println!(
        "  smoke:   {SMOKE_PACKS} packs, {DEFAULT_DEFS_PER_PACK} definitions/pack, \
         page size {DEFAULT_PAGE_LIMIT}, {SMOKE_RUNS} run with pinned fixture identity"
    );
    println!(
        "  prints machine-local timings_ms and one deterministic CONTENT_DEFINITIONS_BENCH marker"
    );
}

#[cfg(test)]
mod tests {
    use super::{
        build_entry, build_fixture, effective_limit, list_page, median, namespace_matches,
        pack_id_matches, parse_args, reference_walk, render_full_listing, verify_walk, walk_pages,
        walk_specs, Config, DefinitionCounts, Fixture, PageQuery, WalkHashes,
        DEFAULT_DEFS_PER_PACK, DEFAULT_PACKS, DEFAULT_PAGE_LIMIT, MAX_PAGE_LIMIT, MEASURED_RUNS,
        MIN_DEFS_PER_PACK, SMOKE_PACKS, SMOKE_RUNS,
    };
    use core_city::content_docs::ContentDocuments;
    use core_city::runtime_content::RuntimeContent as CoreRuntimeContent;

    fn config(
        smoke: bool,
        packs: usize,
        defs_per_pack: usize,
        runs: usize,
        page_size: usize,
    ) -> Config {
        Config {
            smoke,
            packs,
            defs_per_pack,
            runs,
            page_size,
        }
    }

    fn args(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| (*value).to_string()).collect()
    }

    fn resolved_fixture(config: &Config) -> (Fixture, CoreRuntimeContent) {
        let fixture = build_fixture(config).expect("fixture");
        let content =
            CoreRuntimeContent::build(&ContentDocuments::empty(), Some(&fixture.documents))
                .expect("fixture resolves");
        (fixture, content)
    }

    #[test]
    fn fixture_counts_cover_every_kind_and_build_resolves() {
        let fixture = build_fixture(&config(false, 8, 6, 1, 50)).expect("fixture");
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

        let content =
            CoreRuntimeContent::build(&ContentDocuments::empty(), Some(&fixture.documents))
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
        let fixture = build_fixture(&config(false, 2, 9, 1, 50)).expect("fixture");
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
    fn full_listing_and_paged_walks_match_sorted_reference() {
        let cfg = config(false, 4, 6, 1, 50);
        let (fixture, content) = resolved_fixture(&cfg);
        let docs = content.documents_checksum();
        let full = render_full_listing(&content, &cfg, &fixture, &docs).expect("full");
        assert_eq!(full.entries, 24);
        assert!(full.bytes > 0);

        let specs = walk_specs(&cfg);
        assert_eq!(specs.len(), 5);
        for spec in &specs {
            let reference = reference_walk(&content, spec).expect("reference");
            let stats = walk_pages(&content, &cfg, spec).expect("walk");
            verify_walk(&stats, &reference, spec.name).expect("parity");
        }
        let all_default = walk_pages(&content, &cfg, &specs[0]).expect("walk");
        assert_eq!(all_default.entries, 24);
        assert_eq!(all_default.pages, 1);
        assert_eq!(all_default.order_checksum, full.order_checksum);

        // Determinism: a second full listing and paged walk agree exactly.
        let second_full =
            render_full_listing(&content, &cfg, &fixture, &docs).expect("second full");
        assert_eq!(full, second_full);
        let second_walk = walk_pages(&content, &cfg, &specs[0]).expect("second walk");
        assert_eq!(all_default, second_walk);
    }

    #[test]
    fn paged_listing_uses_exclusive_cursor_and_single_entry_shape() {
        let cfg = config(false, 2, 6, 1, 50);
        let (_fixture, content) = resolved_fixture(&cfg);
        let mut hashes = WalkHashes::new();
        let query = PageQuery {
            kind: Some("materials"),
            namespace: "pack0001",
            after: "",
            limit: 1,
        };
        let meta = list_page(&content, 2, &query, &mut hashes).expect("page");
        assert_eq!(meta.count, 1);
        assert!(!meta.truncated);
        assert!(meta.bytes > 0);
        assert!(meta.next_after.is_none());

        let mut hashes = WalkHashes::new();
        let query = PageQuery {
            kind: None,
            namespace: "",
            after: "",
            limit: 2,
        };
        let first = list_page(&content, 2, &query, &mut hashes).expect("first all page");
        assert_eq!(first.count, 2);
        assert!(first.truncated);
        let cursor = first.next_after.expect("cursor");
        assert_eq!(cursor, "materials:pack0002:item0001");

        let query = PageQuery {
            kind: None,
            namespace: "",
            after: &cursor,
            limit: 2,
        };
        let second = list_page(&content, 2, &query, &mut hashes).expect("second all page");
        assert_eq!(second.count, 2);
        let second_cursor = second.next_after.expect("second cursor");
        assert_ne!(cursor, second_cursor);

        let entry = build_entry(&content, "materials", "pack0001:item0001").expect("entry");
        let value = entry.into_json();
        assert_eq!(value["status"], "ok");
        assert_eq!(value["found"], true);
        assert_eq!(value["source"], "live");
        assert_eq!(value["pack_id"], "pack0001:pack");
        assert_eq!(value["pack_version"], "0.1.0");
        assert_eq!(value["name"], "content.material.definition_bench");
        assert_eq!(value["definition"]["id"], "pack0001:item0001");
        assert_eq!(
            value["definition"],
            content
                .definition_value("materials", "pack0001:item0001")
                .expect("single read")
        );
    }

    #[test]
    fn limits_default_clamp_and_filters_match_bridge_semantics() {
        assert_eq!(effective_limit(0), DEFAULT_PAGE_LIMIT);
        assert_eq!(effective_limit(1), 1);
        assert_eq!(effective_limit(DEFAULT_PAGE_LIMIT), DEFAULT_PAGE_LIMIT);
        assert_eq!(effective_limit(MAX_PAGE_LIMIT), MAX_PAGE_LIMIT);
        assert_eq!(effective_limit(MAX_PAGE_LIMIT + 50), MAX_PAGE_LIMIT);

        assert!(namespace_matches("", "pack0001:item0001"));
        assert!(namespace_matches("pack00", "pack0001:item0001"));
        assert!(namespace_matches("pack0099", "pack0099:item0002"));
        assert!(!namespace_matches("pack00", "pack0100:item0001"));
        assert!(namespace_matches("pack0001", "pack0001:item0001"));
        assert!(namespace_matches("pack0001:pack", "pack0001:item0001"));
        assert!(namespace_matches("pack0001:item00", "pack0001:item0001"));
        assert!(!namespace_matches("missing", "pack0001:item0001"));

        assert!(pack_id_matches("pack0001", "pack0001"));
        assert!(pack_id_matches("pack0001", "pack0001:pack"));
        assert!(pack_id_matches("pack0001", "pack0001:p"));
        assert!(!pack_id_matches("pack0001", "pack0001:q"));
        assert!(!pack_id_matches("pack0001", "pack0002"));
    }

    #[test]
    fn parse_args_defaults_and_strict_errors() {
        let smoke = parse_args(&args(&["--smoke"]))
            .expect("smoke args")
            .expect("run");
        assert!(smoke.smoke);
        assert_eq!(smoke.packs, SMOKE_PACKS);
        assert_eq!(smoke.defs_per_pack, DEFAULT_DEFS_PER_PACK);
        assert_eq!(smoke.runs, SMOKE_RUNS);
        assert_eq!(smoke.page_size, DEFAULT_PAGE_LIMIT);

        let default = parse_args(&args(&[])).expect("default args").expect("run");
        assert!(!default.smoke);
        assert_eq!(default.packs, DEFAULT_PACKS);
        assert_eq!(default.defs_per_pack, DEFAULT_DEFS_PER_PACK);
        assert_eq!(default.runs, MEASURED_RUNS);
        assert_eq!(default.page_size, DEFAULT_PAGE_LIMIT);

        let custom = parse_args(&args(&[
            "--packs",
            "250",
            "--defs-per-pack",
            "12",
            "--page-size",
            "20",
            "--runs",
            "5",
        ]))
        .expect("custom args")
        .expect("run");
        assert_eq!(custom.packs, 250);
        assert_eq!(custom.defs_per_pack, 12);
        assert_eq!(custom.page_size, 20);
        assert_eq!(custom.runs, 5);

        for bad in [
            args(&["--bogus"]),
            args(&["stray"]),
            args(&["--packs"]),
            args(&["--packs", "x"]),
            args(&["--packs", "0"]),
            args(&["--defs-per-pack", "5"]),
            args(&["--page-size", "0"]),
            args(&["--page-size", "201"]),
            args(&["--runs", "0"]),
            args(&["--packs", "100", "--packs", "200"]),
            args(&["--smoke", "--smoke"]),
        ] {
            let error = parse_args(&bad).expect_err("bad args");
            assert_eq!(error.code, "content_definitions.usage", "{bad:?}");
        }

        assert!(parse_args(&args(&["--help"])).expect("help").is_none());
    }

    #[test]
    fn defaults_are_sized_for_scale_and_smoke() {
        assert_eq!(DEFAULT_PACKS, 1000);
        assert_eq!(DEFAULT_DEFS_PER_PACK, 6);
        assert_eq!(SMOKE_PACKS, 16);
        assert_eq!(SMOKE_RUNS, 1);
        assert_eq!(MEASURED_RUNS, 3);
        assert_eq!(MIN_DEFS_PER_PACK, 6);
        assert_eq!(DEFAULT_PAGE_LIMIT, 50);
        assert_eq!(MAX_PAGE_LIMIT, 200);
    }

    #[test]
    fn median_handles_odd_and_even_samples() {
        assert_eq!(median(&[3.0, 1.0, 2.0]), 2.0);
        assert_eq!(median(&[4.0, 1.0, 2.0, 3.0]), 2.5);
        assert_eq!(median(&[]), 0.0);
    }
}
