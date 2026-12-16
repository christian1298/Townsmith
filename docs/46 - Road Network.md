---
title: Road Network
project: Townsmith
status: active
updated: 2026-12-27
tags:
  - townsmith
  - phase-2
  - roads
  - city
---

# 46 — Road Network

> [!info] What this note is
> The first road slice: straight, axis-aligned 1 m grid segments with terrain validation, a shared store, world save/load, and a headless smoke. It also covers a drag run with a live per-cell preview and cost, atomic commit, cancel, and refunding undo. Lots, zoning, curves, intersections, and visible road meshes are later slices.

## 1. Scope

In:

- straight horizontal or vertical segments on the 1 m terrain grid;
- width 2–24 m;
- terrain water and rise/fall validation across the segment width;
- stable ids, JSON persistence, checksum;
- inclusion in the world save beside placements, construction, and deltas;
- bridge validate/add/list/remove/clear APIs;
- flat road meshes in `world_placement.tscn`, a two-click draw mode, and a drag run;
- per-cell preview validity, live cost, atomic commit, cancel, and undo/refund;
- a headless road roundtrip in the world-scene smoke plus the road-drag smoke.

Out:

- curved roads, lanes, sidewalks, medians, intersections, bridges, tunnels;
- lot generation/frontage, zoning, settlement boundaries;
- lots, zoning, and settlement boundaries;
- utilities, vehicles, pathfinding, pedestrians;
- lane-level overlap or junction capacity rules (a single centerline duplicate/overlap guard exists).

Traffic routing and the derived graph are in [[56 - Traffic]].

The core is deliberately independent of Godot and `core_world`; terrain heights arrive through a sampler closure.

## 1b. Traffic graph

Road segments feed a derived graph in [[56 - Traffic]]. Endpoints, T-junctions, and crossings become nodes; `traffic_state(seed)` reports nodes, edges, components, total length, and a checksum. Graph state is rebuilt on demand and is not part of the road save.

The F7 heatmap's **Congestion** metric reads the same graph through `traffic_congestion(seed, center_x, center_z, radius_m, max_flows)`. The bridge aggregates the real commute flows (`CityRuntime::commute_flows`: one flow per household with an assigned workplace and at least one worker), charges each undirected edge with the existing `1 + load / 1,000` model, and returns one record per loaded edge whose midpoint falls inside the query circle. The overlay asks for a bounded deterministic sample (256 flows in household-id order) because congestion v0 runs one Dijkstra per flow; the peak remains a real routed edge, not a scaled guess. The overlay renders those records through the existing pooled heatmap MultiMesh and luminance-ordered ramp; it does not add a second renderer. The result is derived diagnostic state: no save field, world checksum, routing choice, job assignment, or stored `commute_time_s` changes. A missing road store reports `no_roads` and the existing unavailable line; a connected graph with no assigned workers reports an empty edge list and the existing empty line. `Shift+F7` cycles Population → Jobs → Happiness → Congestion → Road access, and a standalone pad **LB** tap toggles the overlay while **RB** cycles the metric (a shoulder held with a D-pad press stays the camera-preset chord). See [[57 - Dashboard and Advisor]] §5.1.

The F7 **Road access** metric uses `road_access_state(seed)` (core `road_access::classify_road_access`) to classify every placed building against the same `RoadStore::frontage_roads(bounds, LOT_ROAD_GAP_M)` corridor/gap rule lots, zone growth, and tourism frontage use, plus structural `RoadGraph` components. `Connected` means at least one frontage road lies on the main component (most nodes, ties to the smallest node); `Isolated road` means frontage only on detached components; `No road` means no corridor within the standard gap. A missing road store is not an error: it honestly reports `open=false`, `has_roads=false`, and every building as `No road`. The overlay draws buildings as green/red/magenta markers through the pooled heatmap MultiMesh and roads as neutral main vs red isolated segments through a second pooled layer under `DistrictHeatmap` (each capped at 1,024 instances). The response carries total/connected/no-road/isolated counts, road counts, sorted row lists, a first-issue location, and a deterministic checksum; no placement, road, construction, economy, population, traffic, or save data changes. Smoke marker: `ROAD_ACCESS status=ok checks=125 connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_road_access.sh`; [[100 - Manual Test Checklist]] B-100).

## 2. Data model

`core_city::road`:

```rust
pub struct RoadRequest {
    pub start: [i32; 2],
    pub end: [i32; 2],
    pub width_m: u8,
}

pub struct RoadSegment {
    pub id: u64,
    pub start: [i32; 2],
    pub end: [i32; 2],
    pub width_m: u8,
}

pub struct RoadStore {
    pub format_version: u16,
    pub seed: u64,
    pub next_id: u64,
    pub roads: Vec<RoadSegment>,
}
```

Coordinates are centreline cells in metres on the 1 m grid. `start` and `end` must differ on exactly one axis. The segment length is the Manhattan distance; the width is centred on the line.

## 3. Validation

| Check | Rule |
|---|---|
| Geometry | Exactly one axis changes; start ≠ end |
| Length | 1..=512 m |
| Width | 2..=24 m |
| Coordinates | `abs(x)`, `abs(z)` ≤ 1,000,000 m |
| Water | Every sampled centre and width-edge cell must be above `WATER_LEVEL_M = 24` |
| Rise/fall | `max_height - min_height ≤ 8 m` across the sampled segment (centreline plus width edges) |
| Capacity | ≤ 200,000 segments per save |
| IDs | positive, unique, below `next_id`; assignable range `1..i64::MAX` (`i64::MAX` itself is never assigned); `next_id ≤ i64::MAX` |
| Load | Known format version, unique ids, monotonic `next_id`, valid geometry |

Terrain sampling walks each centreline cell and checks the centre plus both width edges. It uses the delta-aware sampler, so an edited terrain cell affects road validation.

## 4. JSON

The world save gains an optional `roads` object:

```json
"roads": {
  "format_version": 1,
  "seed": 2026,
  "next_id": 2,
  "roads": [
    {
      "id": 1,
      "start": [180, 125],
      "end": [200, 125],
      "width_m": 8
    }
  ]
}
```

Old saves without `roads` load with the road store closed (`roads()` reports `open=false`). A road store whose seed differs from the world is rejected. The world save result also reports `roads` count and `road_checksum`.

## 5. Scene tool

In Mayor Mode:

- `G` toggles road mode.
- Press and hold the left button at cell A, drag to cell B, then release. The end snaps to the dominant X or Z axis, so the run is one straight segment (no elbow yet).
- The old two-click path still works: a press and release at the same cell arms the start; the next press commits. A click that moves also previews on every cursor move.
- The preview is one fixed 512-cell MultiMesh. A cursor move only rewrites transforms and colours; it never rebuilds the mesh. Valid cells are green, blocked cells are red, and a run with any blocked cell is grey as a whole.
- The status line shows the run length, the live cost before commit, and `valid` or `invalid: <code>`. Cost is `core_city::ROAD_COST_PER_METRE` (250 per metre) times the length.
- `Ctrl+Z` undoes the last committed run by id and refunds the exact amount charged.
- `Esc`, right-click, or pad `B` cancels an armed run without placing. With no run armed they leave road mode.
- `Backspace` clears every road segment and refunds its recorded charges.
- Keyboard and pad reuse the existing primary action: `Enter` / pad `A` starts a run at the ghost cell and the next press commits it. No new binding is added.
- Roads render as flat 0.2 m boxes at the sampled centre height, with a 0.1 m lift. The box is `length + 0.2 × width` (or `width × length + 0.2`).
- The HUD reports the road count.

The tool is axis-snapped and straight-only. There is no elbow, curve, or junction editor.

## 6. Bridge API

| Method | Returns | Purpose |
|---|---|---|
| `road_validate(seed, x1, z1, x2, z2, width)` | `Dictionary` | Validate without mutating; `{ok, length_m, width_m, cost, balance, affordable}` or `{ok:false, error_code, error, ...}` |
| `road_run_preview(seed, x1, z1, x2, z2, width)` | `Dictionary` | Read-only run preview; `{ok, valid, length_m, cells, cost, balance, affordable, error_code, cells_valid, blocked}` |
| `road_add(...)` | `Dictionary` | Validate, charge, and append atomically; `{ok, seed, count, cost, balance, road}` or `{ok:false, error_code, error}` |
| `roads()` | `Dictionary` | `open`, `seed`, `next_id`, `count`, `checksum`, `roads[]` |
| `road_count()` | `int` | Segment count |
| `road_checksum()` | `String` | Stable checksum |
| `road_clear()` | `bool` | Remove all segments and refund recorded charges; keep the seed |
| `road_remove(id)` | `bool` | Remove one segment and refund its recorded charge |

A road dictionary contains `id`, `start`, `end`, `width_m`, `length_m`, `center`, and `runs_along_x`.

The first successful road opens a placement store for the same seed if none exists, so the world save always has a seed owner, and it opens the seed treasury when none exists. A rejected first road leaves neither store behind. The charge is recorded in bridge-only state keyed by segment id; loading a world clears it, so an undo of a legacy segment cannot mint money.

## 7. Smoke

The existing streamed-world smoke adds, before any placement:

- a water-crossing segment at `(120,128)..(136,128)`, rejected with `water`; the world and road stores stay closed;
- a flat segment `(180,125)..(200,125)`, width 8; it opens the placement store for the seed with zero placements;
- a road mesh node with the expected box extents;
- save → clear roads/deltas/placements → load;
- road count, checksum, and mesh restored.

Marker:

```text
WORLD_SCENE rooms=4 preview=ok water=ok rotate=ok edits=ok place=ok roads=ok lots=ok settlements=ok build=ok done=ok select=ok enter=ok return=ok save=ok load=ok guard=ok status=ok
```

`scripts/smoke_road_drag.sh` drives the real drag path on the streamed world: a 20 m preview (fixed mesh, 20 visible cells, live 5,000 cost), commit and exact charge, undo and exact refund, cancel with no charge, an atomic water rejection that leaves the run armed and the treasury untouched, plus keyboard and pad start/end. It prints exactly:

```text
ROAD_DRAG status=ok checks=10 preview=1 cost=1 atomic=1 cancel=1 undo=1 refund=1 pad=1
```

## 8. Tests

- `core_city::road`: geometry, width-edge water/rise rejection, extreme-coordinate overflow, JSON/checksum, duplicate/next-id rejection, duplicate/overlap/T-junction rules, per-cell preview, cost, remove/clear.
- `core_city::economy`: road charge/refund leaves `construction_spent` alone and refuses an unaffordable or bankrupt city.
- Godot: `WORLD_SCENE ... roads=ok ... status=ok`; `ROAD_DRAG ... status=ok`.

## 9. Limits

- Only axis-aligned segments; no curves or diagonal snapping.
- No junction/intersection capacity model. A collinear duplicate or overlap is rejected; a shared endpoint (T-junction) and a perpendicular crossing are allowed.
- No lot frontage or zoning yet.
- Roads are flat boxes, not terrain-conforming strips; slopes show gaps/overhangs at the ends.
- The draw tool is fixed at 8 m wide; width/lane selection is later.
- Slope limit is total rise, not grade per metre; long mountain roads will be rejected.
- No utilities, sidewalks, lanes, lane-level traffic, congestion-aware routing, or simulated vehicles. [[56 - Traffic]] adds a derived graph and decorative cars; the F7 Congestion metric renders its diagnostic edge load/capacity report.
- The 200,000-segment cap is a save guard, not a measured performance limit.

## 10. Next

1. Generate lots along frontage and add zoning (2E.3, done).
2. Settlement boundaries and ownership (2E.4, done — [[48 - Settlement Boundaries]]).
3. Add road width selection, intersections, and terrain-conforming strips.
4. Replace the fixed rise limit with a grade/curve model.
