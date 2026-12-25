---
title: Construction Trades
project: Townsmith
status: active
updated: 2026-12-25
tags:
  - townsmith
  - phase-4
  - construction
  - trades
---

# 64 — Construction Trades

> [!info] What this note is
> Phase 4.4c adds the age-aware trade vocabulary and roster behind construction. It caps the shared crew pool by the trades a town can actually field, labels each site phase with its preferred trade, and makes the age transition visible in the HUD. Per-trade queues and training are later.

## 1. Scope

In:

- six trades: laborer, carpenter, mason, steelworker, electrician, engineer;
- an age-derived roster with counts;
- a preferred trade per construction phase;
- `effective_crew = min(configured crew, roster total)`;
- optional trade roster in the construction save;
- bridge summary and site payload fields;
- HUD/label trade display;
- smoke coverage and a `trades=ok` marker.

Out:

- per-trade crew queues or one worker per slot;
- trade skills, apprentices, training, or wages;
- construction offices/public works;
- trade-specific speed multipliers;
- imported contractors or strikes;
- material or prop gating by trade.

## 2. Roster

`core_city::trades`:

```rust
pub enum Trade {
    Laborer,
    Carpenter,
    Mason,
    Steelworker,
    Electrician,
    Engineer,
}

pub struct TradePool {
    pub capacity: BTreeMap<Trade, u16>,
}
```

| Age | Laborer | Carpenter | Mason | Steelworker | Electrician | Engineer | Total |
|---|---:|---:|---:|---:|---:|---:|---:|
| Wood | 4 | 2 | 1 | — | — | — | 7 |
| Masonry | 4 | 3 | 3 | — | — | 1 | 11 |
| Industrial | 4 | 3 | 3 | 2 | 2 | 1 | 15 |
| Modern | 4 | 3 | 3 | 3 | 3 | 2 | 18 |
| Information | 4 | 4 | 4 | 4 | 4 | 4 | 24 |

The roster is derived from `AgeState`, not saved as a separate age record. The construction store may carry a serialized `trades` option for exact save/load; older saves leave it `None` and keep the legacy aggregate crew.

## 3. Phase trades

| Phase | Preferred trade |
|---|---|
| Survey | Laborer |
| Foundation | Mason |
| Structure | Carpenter |
| Envelope | Carpenter |
| Utilities | Electrician |
| Finish | Carpenter |
| Inspection | Engineer |
| Complete | — |

If the roster has no crew for the preferred trade, the site reports a laborer instead. A Wood-age site therefore never displays an electrician it cannot field.

The simulation still uses one aggregate crew pool. The roster only caps its size:

```text
effective_crew = min(configured_crew_capacity, roster.total())
```

This keeps the deterministic Phase 3 scheduling while making later ages able to support larger crews. Per-trade contention is a later slice.

## 4. Bridge and UI

| Method / field | Purpose |
|---|---|
| `construction_set_trades(seed)` | Derive the current age and install its roster |
| `construction_summary().trades` | Roster entries `{trade, name, count}` |
| `construction_summary().effective_crew` | Capped crew pool |
| `construction_sites().sites[].trade` | Preferred trade for that site's phase |
| `construction_sites().sites[].trade_name` | Display label |

The scene refreshes the roster before each construction tick. The HUD shows:

```text
Construction: 1 active / 0 stalled   Crew: 4/4   Trades: 3   Materials: 1000000 L
```

The world-space construction label adds the phase trade:

```text
Foundation · Mason 42%
```

The F1 **Construction queue** section (`godot/construction_queue_panel.gd`) reuses the same per-site `trade`/`trade_name`, `crew_required`/`crew_assigned`, phase, progress, materials, and stall-reason fields from `construction_sites()` plus `world_placements()` names: stalled sites sort first with the existing funds/trade/materials/other reason codes, then in-progress sites by placement id ascending, bounded at 32 rows with `+N more` overflow and phase counts. The bridge also projects a read-only `eta_s` derived by `ConstructionSite::remaining_seconds(scale)` from the committed phase, phase progress, material requirement, and active clock (nominal full crew, stocked materials, clear-weather speed); it returns no estimate for complete, stalled, payment-stalled, under-crewed, or malformed sites, and adds no store, save field, tick, or checksum change. The queue row renders progress plus a compact localized duration (`12 s`, `1m 5s`, `1h 2m`, `1d 1h`; EN/DE keys under `base.ui.construction_queue.duration.*`) or `ETA —` with the localized `missing.eta` reason when not estimable; stalled rows never advertise an active ETA. It is read-only and joins the dashboard pad chain with camera-jump rows; see docs/100 B-136, `scripts/smoke_construction_queue.sh` (`CONSTRUCTION_QUEUE status=ok checks=<n> rows=1 order=1 stalled=1 cap=1 jump=1 empty=1 photo=1 pad=1 readonly=1 i18n=1`, `CONSTRUCTION_ETA status=ok checks=<n> active=1 stalled=1 unknown=1 duration=1 i18n=1 readonly=1`, `CONSTRUCTION_QUEUE_SMOKE OK`), and `core_city::construction` / `godot_ext` tests for the estimate derivation. The section's focusable **Copy** / **Export TSV** actions reuse those same queue fields and export every modeled site in deterministic Default order (stalled first, then placement id ascending) independent of the Status filter, Sort mode, and 32-row cap as localized 10-column TSV (`ID`, `Name`, `Status`, `Phase`, `Crew`, `Materials`, `ETA`, `Progress`, `Stall reason`, `Missing`) with TSV escaping, `—` plus localized missing reasons for absent/non-finite fields, atomic `.tmp`+rename writes to `user://exports/construction_queue.tsv` (1024 rows / 1 MiB caps, injectable directory/bounds), closed/empty/unavailable/oversized refusals, headless clipboard fallback, Ctrl+C and pad Enter/Space/A/Left/Right focus handling, and EN/DE status/a11y copy; headless contract `scripts/smoke_construction_queue_export.sh` (`CONSTRUCTION_QUEUE_EXPORT status=ok checks=<n> copy=1 export=1 schema=1 filter=1 escape=1 absent=1 refuse=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`, `CONSTRUCTION_QUEUE_EXPORT_SMOKE OK`; see docs/57 §5.14).

## 5. Persistence

`ConstructionStore.trades` is optional and serde-defaulted. A save written by the scene includes the roster; a legacy save or the headless runner omits it and uses the configured crew capacity unchanged. `validate` rejects empty/oversized trade entries and a total above 256.

## 6. Smoke

`smoke_world_scene.sh` checks after the first placement:

- the roster has at least one trade;
- effective crew is at least one;
- the site payload has a trade;
- save/load keeps the construction state valid;
- marker includes `trades=ok`.

## 7. Tests

- `core_city::trades`: 4 tests — Wood roster, later-age specialists, aliases, clamping/validation.
- `core_city::construction`: 3 new tests — roster cap and crew stall, JSON/legacy roundtrip, phase fallback.
- `core_city`: **535 tests**.
- `godot_ext`: **142 tests** (the scene smoke covers the bridge path).
- Workspace: **1154 tests** (1149 unit/integration + 5 doctests, all passing). Verified on 2026-11-23 at master `a39a6bd`.

## 8. Limits

- One aggregate crew pool; the roster only caps total capacity.
- No per-trade queues, so a missing electrician does not stall utilities.
- No trade wages, training, apprentices, or construction offices.
- No speed bonus by trade beyond the total cap.
- The scene installs the roster on every construction tick; the runner leaves it unset.
- Trade counts are draft balance values.

## 9. Next

1. 4.5: tutorial scenario and the wood-to-industrial balance pass.
2. Per-trade crew queues and stall reasons.
3. Construction offices, training, and contractor imports.
4. Trade-aware wages and labor-market demand.
5. Trade coverage in the dashboard and advisor.

## 10. Construction phase visuals budget

`godot/construction_visuals.gd` is a presentation-only overlay for active construction sites (docs/100 B-17). To keep a 250k-site city cheap it applies two deterministic bounds before building any nodes:

- **Distance cull:** the bridge `world_placements_near(center, radius_m, limit)` query filters placements in Rust using squared world-XZ distance to the active camera/interest point (`dx² + dz² <= radius_m²`, exact boundary included) and returns only near placement dictionaries ordered nearest-first then placement id ascending, with `total`, `matched`, `returned`, `truncated`, and `culled` metadata. The overlay requests `visible_distance_m` (default 240 m, matching the weather visibility cutoff) and a bounded 8,192-placement near-query cap; far sites are still counted as `culled` but their placement payloads never cross into GDScript. `configure(radius_m, budget)` or `set_visible_distance_m()`/`set_site_budget()` change the bounds.
- **Site budget:** at most `site_budget` (default 256) in-range active sites are drawn, nearest first; equal squared distances break by placement id ascending (`truncated` counts the rest). Only retained sites build or keep nodes; nodes whose key (phase, quantized progress, material ratio, footprint) is unchanged are reused, and completed/removed/distant sites are freed. Placement dictionaries come only from the near query; refresh no longer walks the full placement list.

`refresh()` returns and `state()`/`status()` report `total`, `in_range`, `selected`, `culled`, `truncated`, `dropped` and `budget`; read-only helpers are `visible_count()`, `selected_ids()`/`retained_ids()`, `budget()`, `dropped_count()`, `node_for(id)`, `mesh_count()`, and `signature()`. The world scene binds the camera and calls the throttled camera-move refresh once per second (`CONSTRUCTION_VISUALS_REFRESH_SECONDS`), while construction ticks still refresh phase changes directly. The overlay never writes to the bridge, so placement/construction checksums and save bytes stay unchanged, and keyboard/photo-mode presentation is unaffected.

Headless evidence (`scripts/smoke_construction_visuals.sh`): modest site lists are drawn in full, tie-break and camera moves are deterministic, stale nodes are freed, the synthetic bridge proves the overlay calls only `world_placements_near` (never `world_placements`) and that near placement dictionaries match the full list field-for-field, and a 5,120-site synthetic set materializes only the 256 nearest (`CONSTRUCTION_VISUALS_BUDGET status=ok checks=71 distance=1 budget=1 nearest=1 tie=1 truncated=1 readonly=1`, `CONSTRUCTION_BUDGET status=ok checks=71 budget=256 distance=1 modest=1 nearest=1 tie=1 truncated=1 camera=1 stale=1 leak=1 readonly=1`). Rust unit coverage: `cargo test -p godot_ext world_placements_near` (5 tests: XZ radius/boundary, caps/truncation/counts, invalid center/radius/limit codes, nearest/id ordering determinism, and field parity with `world_placements()`).
