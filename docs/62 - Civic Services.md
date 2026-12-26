---
title: Civic Services
project: Townsmith
status: active
updated: 2026-12-26
tags:
  - townsmith
  - phase-4
  - services
  - research
---

# 62 — Civic Services

> [!info] What this note is
> Phase 4.4 starts the civic layer: schools, clinics, fire, and police sites with age-derived tiers, coverage supplies, and school research output. It is the first content-facing service system after utilities.

## 1. Scope

In:

- four service kinds: school, clinic, fire, police;
- three tiers (basic, improved, advanced) derived from the current age;
- completed job buildings as service sites;
- radius and capacity coverage, pooled like utilities;
- school research output added to the research pool;
- bridge persistence, HUD, dashboard, `K` cycle, and smoke;
- `services` in the world save with old-save fallback.

Out:

- starter blueprint library and age-specific construction trades (the rest of 4.4);
- individual students, patients, staff, response times, or vehicles;
- service funding, staffing effects on coverage or quality, or quality beyond tier (staffing readiness itself is a read-only diagnostic, §7.1);
- health/safety effects on happiness or production;
- school/university content beyond the basic output;
- district or settlement-level service policies.

## 2. Model

`core_city::services`:

```rust
pub enum ServiceKind { School, Clinic, Fire, Police }
pub enum ServiceTier { Basic, Improved, Advanced }

pub struct ServiceSite {
    pub kind: ServiceKind,
    pub tier: ServiceTier,
    pub center: [f32; 3],
    pub radius_m: f32,
    pub capacity: f64,
    pub research_per_day: f64,
}

pub struct ServiceConsumer {
    pub id: u64,
    pub center: [f32; 2],
    pub residents: u32,
    pub workers: u32,
}

pub struct ServiceStore {
    pub format_version: u16,
    pub seed: u64,
    pub sites: BTreeMap<u64, ServiceSite>,
    pub school_supply: f32,
    pub clinic_supply: f32,
    pub fire_supply: f32,
    pub police_supply: f32,
    pub research_per_day: f64,
}
```

- `add_site(id, kind, tier, center)` replaces the site at that placement id.
- `refresh(consumers)` computes each supply as `min(capacity, covered demand) / total demand`.
- Demand: school = `0.25 × residents`; clinic/fire/police = `residents + 0.5 × workers`.
- Zero demand with at least one site reports 1.0 supply; no site reports 0.
- Overlapping sites add capacity but do not double-count demand.
- School research is allocated across the served school demand in site-id order; each site adds its tier output only when it receives part of that served demand, so overlapping schools do not stack research.
- Validation checks site ranges, finite centres, research ranges, the school/non-school research split, and that each site's radius/capacity/research match its `(kind, tier)` table row.

## 3. Tiers and rates

| Tier | Ages | School radius / capacity / research | Clinic | Fire | Police |
|---|---|---:|---:|---:|---:|
| Basic | Wood | 180 m / 200 / 8/day | 180 / 300 | 240 / 400 | 240 / 400 |
| Improved | Masonry, Industrial | 240 m / 400 / 20/day | 240 / 600 | 300 / 800 | 300 / 800 |
| Advanced | Modern, Information | 320 m / 800 / 50/day | 320 / 1,200 | 400 / 1,600 | 400 / 1,600 |

The bridge derives the tier from `AgeState` when a site is added. A later age change does not upgrade existing sites; remove and re-add to upgrade.

## 4. Research output

```text
research/day = population × 0.05 + covered school output
```

A basic school on a 2-resident acceptance house adds **8/day**, so the rate is 8.1/day instead of 0.1/day. A second school covering the same residents adds no research until it receives served demand of its own. The research smoke ticks one day and requires more than 8 gained points, not merely the 50-point starting pool.

## 5. Bridge

| Method | Purpose |
|---|---|
| `service_add_site(seed, placement_id, kind)` | Add/replace a site on a completed job building; tier from age |
| `service_remove_site(seed, placement_id)` | Remove and refresh |
| `services_state()` | Refresh the live store and return supplies, demand, sites, research |
| `services_refresh(seed)` | Recompute from completed buildings and households |
| `services_checksum()` | Stable FNV checksum |
| `services_clear()` | Close and clear the store |

The research path calls `civic_research_per_day(seed)`, which refreshes the live service store and returns its school output. Research, HUD, and dashboard read the same derived state; advisor civic-shortage rules are not wired yet.

## 6. Save/load

`world_save` writes an optional `services` object. Before writing it:

- drops sites whose placement is missing, has no job slots, is not complete, or has a mismatched centre;
- refreshes supplies and research from the loaded population;
- validates the store.

`world_load` parses and validates the object, checks the seed, rejects orphan/no-job/incomplete/mismatched sites, refreshes it with the loaded population, and commits it atomically with the other stores. Old saves open no service store, so the HUD shows `—` and research uses population only.

`world_clear_placements` clears services; `world_remove_placement` removes the placement's site.

## 7. UI

- `K` cycles the selected completed job building: none → school → clinic → fire → police → none.
- Each site renders a coloured base, column, and label; the building selected line shows `· service school`.
- HUD line:

```text
Civic: school 100% · clinic 100% · fire 100% · police 100% · +8.0 research/day
```

- Dashboard sections: **Utilities**, **Civic services**, **Treasury**, **Industry**.
- The service site is a developer marker; it does not change the building mesh.

### 7.1 Service staffing readiness (diagnostic)

> [!note] D-051 (Proposed), read-only
> Staffing readiness is diagnostic only: it never changes service supply, research, upkeep, health, fire, police, waste, education, saves, or checksums.

Service sites already attach to completed job buildings, and the household runtime stores real assigned workers per workplace in `CityRuntime::staffing`. The site itself has no staff field. `core_city::services::service_staffing_report` combines the two sources and derives required staff from the existing tier capacity table at **100 demand units per staff member**, rounded up:

| Kind | Basic | Improved | Advanced |
|---|---:|---:|---:|
| School | 2 | 4 | 8 |
| Clinic | 3 | 6 | 12 |
| Fire | 4 | 8 | 16 |
| Police | 4 | 8 | 16 |

- Operationally complete sites count toward required/assigned totals; sites still inside their campaign lead time are counted separately as `incomplete` with `status: incomplete` and `reason: site_building` and never count as short/empty.
- Per-site and per-kind status is `staffed` (assigned at least required), `short` (0 < assigned < required), or `empty` (zero assigned), with ratio clamped to `0..=1`. Status for a kind with no operational sites is `empty` (`no_sites`) or `incomplete` (building sites only).
- A closed service store returns `open: false`, `reason: no_service_store`, four unavailable kind rows, and no sites. An open store with no matching household runtime returns `workers_available: false`, `reason: no_workers_state`, and unavailable staffing status; `Some(empty)` staffing map is a real measured zero and reports `empty`, never unavailable. The F1 panel renders `—` with the localized reason for both unavailable states.
- Supply, coverage, and covered/uncovered building counts come from a clone of the store refreshed with the same completed consumers, so the live store and its checksum are unchanged. Sites are ordered by kind display order (school, clinic, fire, police), then placement id.
- Bridge: `TownsmithCore.service_staffing_state(seed)` returns `{ ok, seed, open, workers_available, available, reason, city_workers, population, counts{...}, kinds[], sites[], checksum }`; `kind` rows add `available, sites, operational, incomplete, required_staff, assigned_staff, ratio, status, reason, supply, coverage, demand, capacity, covered_buildings, uncovered_buildings`; `site` rows add `placement_id, kind, tier, operational, required_staff, assigned_staff, ratio, status, reason, build_days_remaining`. `counts.shortage_kinds` lists operational short/empty kinds in kind order. Negative seeds return `invalid_seed`; a foreign placement or service store seed returns `seed_mismatch`. No save field or tick changes.

The F1 dashboard adds a **Service staffing** section (built once, refreshed at the 0.5 s dashboard cadence) with four focusable kind rows and per-site lines; it is hidden with the dashboard in photo mode, snaps its reveal under Reduced motion, and joins the existing dashboard pad focus chain after Maintenance. A populated city (`population > 0`) with an operational short/empty kind raises one localized warning toast/history row per distinct shortage signature through the existing notification preference, history, and live-region path; repeated refreshes and the load history reset keep the same signature quiet, and the signature clears when the shortage clears. Headless contract: `SERVICE_STAFFING status=ok checks=279 staffed=1 short=1 empty=1 missing=1 warn=1 dedupe=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_service_staffing.sh`).

The section also exposes focusable **Copy** and **Export TSV** actions over the full modeled payload (all four kinds in school/clinic/fire/police order plus every per-site row in kind-then-placement-id order, independent of the 16-site per-kind display line cap and payload order). Export is deterministic localized TSV with `—` plus explicit reasons for unavailable/missing fields, atomic `.tmp`+rename writes to `user://exports/service_staffing.tsv`, 1,024-row / 1 MiB bounds, and localized refusals for unavailable/closed/empty/oversized/failed writes; copy uses the same text through the clipboard-safe seam. Headless contract: `SERVICE_STAFFING_EXPORT status=ok checks=172 copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_service_staffing_export.sh`); see [[57 - Dashboard and Advisor]] §5.14 for the schema and focus details.

### 7.2 Per-settlement crime and police coverage breakdown (read-only)

> [!note] Read-only query and settlement-screen rows
> `core_city::crime::settlement_police_coverage` aggregates completed service consumers and operational police sites per settlement with the same civic demand (`residents + 0.5 × workers`), squared-radius geometry, and settlement callback as `CrimeStore::advance`. The bridge query `TownsmithCore.crime_settlements_state(seed)` returns one deterministic row per settlement in ascending id order, capped at `MAX_CRIME_BREAKDOWN_ROWS = 1_000` with `truncated` counting omitted records. Each row carries stable `id`/`name`, `police_available`, `has_police_coverage`, `police_coverage` ratio and rounded whole `police_coverage_percent`, covering `police_sites`, `consumers`/`covered_consumers`, `population`/`served_population`, `crime_open`/`crime_available`/`crime_covered`, tracked `crime_rate`/`crime_safety`/`crime_incidents`/`crime_tax_penalty`/`crime_land_value_penalty`, and a stable `reason` (`zero_population`, `services_closed`, `no_police_coverage`, `crime_closed`, `crime_pending`, or empty when tracked). Closed or empty states report `settlement_closed`/`no_settlements`; `invalid_seed` and `seed_mismatch` reject without mutation.
>
> The production settlement screen (`godot/settlement_screen.gd`, also embedded via `F10`) renders the breakdown read-only as a compact `Safety:` second line on each settlement list row and localized `Police coverage`/`Crime & safety` detail rows for the selected settlement. Zero/no-police/zero-population and missing-service/crime states get explicit localized fallbacks (`—` with a reason, never fabricated values); connected mode reports that crime/police data is unavailable there. The rows add no focus stops, mutations, save fields, or checksum changes. EN/DE keys live under `base.ui.settlement_screen.crime.*` (26 new keys per locale). Rust tests cover aggregation, percent rounding, ascending-id ordering, synthetic cap/truncation, and closed/empty/service-missing states; the headless contract is `CRIME_SETTLEMENTS status=ok checks=<n> coverage=1 crime=1 empty=1 pad=1 readonly=1 i18n=1` (`scripts/smoke_crime_settlements.sh`).

### 7.3 Crime safety and land-value wiring (read-only)

Tracked per-settlement `CrimeStore` / `CrimeState` now feeds the read-only land-value model. For a queried whole-metre world cell or a cached placement centre, the bridge attributes the point to its containing settlement through `SettlementStore::owner_at` (whole-metre/rounded coordinates matching `advance_crime`), then reads a same-seed open `CrimeStore`. When that settlement has a tracked covered `CrimeState`, its actual `safety` replaces the police-coverage proxy in the land-value `crime_safety` input (`police_coverage` still reports coverage), and `CrimeState::land_value_penalty()` (`1 - 0.25 × rate`, clamped `0..=1`) multiplies the clamped core `core_city::land_value` score as a final deterministic policy; rents are derived from that penalized score. A neutral/untracked settlement, empty/closed crime store, outside-settlement cell, or foreign-seed cached store keeps the exact police-coverage fallback and neutral `1.0` penalty, so existing values, checksums, saves, and smoke pins are unchanged. The v1 `land_value` save schema is untouched: `LandValueStore` gains read-only `penalized_value_at`/`penalized_rent_at` derivation, cached rows keep tracked safety in the existing input, `advance` preserves it without dropping the derived policy, and save/load preserves the same derived values/rents. Read-only `land_value_state`/`land_value_cell` queries never tick, mutate a store, or change save bytes; `land_value_tick` still refuses under `content_read_only`. `land_value_cell` adds additive read-only `crime_tracked`, `crime_land_value_penalty`, and `crime_safety_source` fields; mismatched-seed crime/settlement stores reject explicit `seed_mismatch` without mutation. Covered by `cargo test -p core_city land_value`, `cargo test -p godot_ext land_value`, and the twice-run `scripts/smoke_land_value.sh` (`LAND_VALUE_UI status=ok checks=306 open=1 rows=1 signals=1 pad=1 persist=1 i18n=1`; docs/02 §Safety, docs/57, docs/100 B-345).

## 8. Smoke

`smoke_world_scene.sh` now checks:

- all four kinds can be added to the completed house and report full supply;
- the tier is `basic` in the Wood age;
- one school adds 8/day and raises the research rate to 8.1/day;
- a one-day research tick gains more than 8 points;
- save, clear services/research, reload: site count, school supply, research output, checksum, and visual node survive;
- a failed load leaves the service checksum unchanged.

Marker:

```text
WORLD_SCENE rooms=4 preview=ok water=ok rotate=ok edits=ok place=ok roads=ok lots=ok settlements=ok build=ok done=ok trades=ok render=ok structure=ok age=ok research=ok tutorial=ok starter=ok named=ok occupancy=ok industry=ok utilities=ok services=ok economy=ok dashboard=ok traffic=ok select=ok enter=ok return=ok save=ok load=ok guard=ok status=ok
```

## 9. Tests

See [[63 - Starter Library]] for the age-gated building catalog and generated packages.

- `core_city::services`: 13 tests — empty, school coverage/research, clinic/fire/police, capacity shortage, out-of-range, overlapping research, tier-stat validation, zero demand, tiers/aliases, remove/clear, JSON/checksum, invalid ranges.
- `core_city`: **535 tests**.
- `godot_ext`: 3 new tests — service JSON roundtrip/old save, invalid sites, civic research rate; **142 tests**.
- Workspace: **1154 tests** (1149 unit/integration + 5 doctests, all passing). Verified on 2026-11-23 at master `a39a6bd`.

## 10. Limits

- Health, fire, and police coverage are displayed but do not yet affect happiness, health, damage, or production.
- Service sites require a completed job building; there is no separate civic-building blueprint type yet.
- Tiers do not auto-upgrade when the age changes.
- Research is allocated greedily by site id; a new school may add no output until demand grows or the older school is removed.
- Research is still a global pool; there is no per-school queue or university tier.
- Civic site upkeep is now charged by the bridge economy tick; staffing effects on coverage/quality, funding policy, and construction cost remain. Staffing readiness is a read-only diagnostic (§7.1) using the last household tick's `staffing` map.
- No district coverage overlay or response-time model.
- The runner matrix does not add service sites, so its checksums are unchanged.

## 11. Next

1. Starter content library: civic buildings, houses, farms, workshops, and age variants.
2. Age-specific construction trades and service staffing.
3. Health/safety effects on happiness, illness, and fire risk.
4. District service coverage overlays and funding policy.
5. University/hospital content and research multipliers.


See [[77 - Infrastructure Costs]] for utility/civic construction and upkeep tables.
