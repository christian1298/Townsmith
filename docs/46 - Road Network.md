---
title: Road Network
project: Townsmith
status: active
updated: 2026-12-25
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
- a session-only draw-width selector for the road tool over every integer width 2–24 m, defaulting to 8 m;
- per-cell preview validity, live cost, atomic commit, cancel, and undo/refund;
- a headless road roundtrip in the world-scene smoke plus the road-drag and road-width smokes.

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

The F7 heatmap's **Congestion** metric reads the same graph through `traffic_congestion(seed, center_x, center_z, radius_m, max_flows)`. The bridge aggregates the real commute flows (`CityRuntime::commute_flows`: one flow per household with an assigned workplace and at least one worker), charges each undirected edge with `1 + load / capacity`, where capacity is the tier baseline at 8 m (1,000 dirt / 2,000 paved / 4,000 avenue trips) scaled linearly by the segment's stored `width_m / 8` and clamped to the road range 2–24 m (default-width reports stay checksum-identical), and returns one record per loaded edge whose midpoint falls inside the query circle. The overlay asks for a bounded deterministic sample (256 flows in household-id order) because congestion v0 runs one Dijkstra per flow; the peak remains a real routed edge, not a scaled guess. The overlay renders those records through the existing pooled heatmap MultiMesh and luminance-ordered ramp; it does not add a second renderer. The result is derived diagnostic state: no save field, world checksum, routing choice, job assignment, or stored `commute_time_s` changes. A missing road store reports `no_roads` and the existing unavailable line; a connected graph with no assigned workers reports an empty edge list and the existing empty line. `Shift+F7` cycles Population → Jobs → Happiness → Congestion → Road access → Land value, and a standalone pad **LB** tap toggles the overlay while **RB** cycles the metric (a shoulder held with a D-pad press stays the camera-preset chord). See [[57 - Dashboard and Advisor]] §5.1.

The F7 **Road access** metric uses `road_access_state(seed)` (core `road_access::classify_road_access`) to classify every placed building against the same `RoadStore::frontage_roads(bounds, LOT_ROAD_GAP_M)` corridor/gap rule lots, zone growth, and tourism frontage use, plus structural `RoadGraph` components. `Connected` means at least one frontage road lies on the main component (most nodes, ties to the smallest node); `Isolated road` means frontage only on detached components; `No road` means no corridor within the standard gap. A missing road store is not an error: it honestly reports `open=false`, `has_roads=false`, and every building as `No road`. The overlay draws buildings as green/red/magenta markers through the pooled heatmap MultiMesh and roads as neutral main vs red isolated segments through a second pooled layer under `DistrictHeatmap` (each capped at 1,024 instances). The response carries total/connected/no-road/isolated counts, road counts, sorted row lists, a first-issue location, and a deterministic checksum; no placement, road, construction, economy, population, traffic, or save data changes. Smoke marker: `ROAD_ACCESS status=ok checks=127 connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_road_access.sh`; [[100 - Manual Test Checklist]] B-100).

### One-way direction edits and route recalculation

`RoadSegment::one_way` is stored in the segment's `start → end` direction (and omitted from JSON for two-way segments so old saves stay byte-identical). `RoadStore::set_one_way(id, one_way)` toggles the flag while refusing an overlapping opposite one-way run with `direction_conflict`; `RoadStore::reverse_one_way(id)` swaps `start` and `end` in place, preserving the id, width, tier, length, and recorded build charge, and refuses two-way segments with `not_one_way` plus conflicting reversals with `direction_conflict`. Both operations change the road-store checksum and the directed `RoadGraph` checksum.

The bridge exposes `road_set_one_way(seed, id, one_way)` and `road_reverse_one_way(seed, id)`. A successful direction change drops the cached `RoadGraph` and route-preview cache immediately (`road_graph_cache_state()`/`route_cache_state()` report closed), so the next `route_preview`, `traffic_state`, or `traffic_congestion` call rebuilds from the reversed directions instead of serving a stale forward or two-way route. `RouteCache` itself has no graph version, so the bridge's graph-checksum guard or explicit clear owns invalidation. The movement cache keys on the road-store checksum, and `CityRuntime`'s commute `FlowFieldCache` compares graph change versions, so both rebuild lazily on the next movement query / `population_tick`; a live jam's next population tick updates stored `commute_m`/`commute_time_s` from the version-checked fields. Error results leave the store and caches unchanged.

Deterministic coverage: core tests in `road`, `traffic`, `route_cache`, and `population` pin forward/reverse blocking, in-place reversal checksums/conflicts, flow/route cache rebuilds, and cached-vs-uncached commute distances; bridge tests pin graph/route cache invalidation; `scripts/smoke_one_way_recalc.sh` drives a live city and prints `ONE_WAY_RECALC status=ok checks=<n> forward=1 reverse=1 invalidate=1 live=1 persist=1 readonly=1` + `ONE_WAY_RECALC_SMOKE OK` ([[100 - Manual Test Checklist]] B-133).

### Authoritative road-width mutation

`RoadStore::set_width(id, width_m)` changes one existing segment's width in place while preserving its id, endpoints, `one_way` flag, surface tier, and every other field. Widths outside `2..=24` m are rejected with `invalid_width` and an unknown id with `unknown_id`; validation runs before the lookup and neither failure mutates the store. Re-setting the current width is a deterministic no-op that leaves the JSON bytes and checksum unchanged, and unchanged/default-width segments keep their exact serialization (no new fields were added).

The authoritative server exposes the additive protocol command `set_road_width { road_id, width_m }`, requiring the **Mayor** role (Admin inherits it) and allowed while paused because editing continues under D-021. Payload validation rejects `road_id = 0` with `road.invalid_id` and widths outside `2..=24` m with `road.invalid_width`; a missing segment rejects `road.unknown_id`. A successful change advances the tick once, refreshes the road and world checksums, and returns `set_road_width_result { tick, road_id, width_m, changed, road_checksum, world_checksum, road }` where `road` is the updated `RoadView`; the interest view reads the same store so subsequent snapshots report the new width. Repeating the current width returns `changed = false` with the same tick and checksums. Rejections mutate nothing and reuse the shared role, token-bucket, audit, and content-read-only freeze guards; the transport-only `protocol::Session` rejects the command with `road.width_unavailable`. Width survives save/load and reload matches checksums, and the per-width traffic capacity metadata in [[56 - Traffic]] rebuilds from the road-store checksum on the next query. The local bridge draw-width selector (§5) remains session-only tool state for new runs; existing-segment resizing is authoritative server-only in this slice. Evidence: `SERVER_ROAD_WIDTH status=ok placed=1 updated=1 idempotent=1 refused=1 paused=1 unauthorized=1 save=1 reload=1 checksum=…` (`townsmith-server --road-width-smoke`, `scripts/smoke_server_road_width.sh`).

## 2. Data model

`core_city::road`:

```rust
pub struct RoadRequest {
    pub start: [i32; 2],
    pub end: [i32; 2],
    pub width_m: u8,
    pub one_way: bool,
}

pub struct RoadSegment {
    pub id: u64,
    pub start: [i32; 2],
    pub end: [i32; 2],
    pub width_m: u8,
    pub one_way: bool, // serde-omitted when false
    pub tier: RoadTier, // serde-omitted when Dirt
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
- While road mode is armed, `-`/`=` (keypad subtract/add) or pad `RB`/`R3` move the pending draw width one integer metre down/up over `2..=24` m; a press past a reached bound refuses with a localized message and leaves the width clamped at `2` or `24`. The focusable HUD row **Road width: N m** with `-`/`+` buttons mirrors the same control, and status/preview copy names the current width and cost.
- Press and hold the left button at cell A, drag to cell B, then release. The end snaps to the dominant X or Z axis, so the run is one straight segment (no elbow yet).
- The old two-click path still works: a press and release at the same cell arms the start; the next press commits. A click that moves also previews on every cursor move.
- The preview is one fixed 512-cell MultiMesh. A cursor move or width change only rewrites transforms, validity flags, the shared cell box width, and colours; it never rebuilds the pool. Valid cells are green, blocked cells are red, and a run with any blocked cell is grey as a whole; width changes re-query the bridge preview for the same snapped start/end so collision/terrain validity rebuilds deterministically.
- The status line shows the run length, selected width, live cost before commit, and `valid` or `invalid: <code>`. Cost is `core_city::ROAD_COST_PER_METRE` (250 per metre) times the length; the selected width is stored on the committed segment and passed through bridge validation (out-of-range widths refuse `invalid_width`).
- `Ctrl+Z` undoes the last committed run by id and refunds the exact amount charged.
- `Esc`, right-click, or pad `B` cancels an armed run without placing. With no run armed they leave road mode.
- `Backspace` clears every road segment and refunds its recorded charges.
- Keyboard and pad reuse the existing primary action: `Enter` / pad `A` starts a run at the ghost cell and the next press commits it. No new binding is added.
- Roads render as flat 0.2 m boxes at the sampled centre height, with a 0.1 m lift. The box is `length + 0.2 × width` (or `width × length + 0.2`).
- The HUD reports the road count.
- The draw width is session-only tool state: it defaults to 8 m, resets to 8 m on New City/load/reload, and adds no save field, schema, or checksum input. Photo mode and the modal pause refuse width edits; leaving road mode hides the row and restores focus to the build strip.

The tool is axis-snapped and straight-only. There is no elbow, curve, or junction editor.

## 6. Bridge API

| Method | Returns | Purpose |
|---|---|---|
| `road_validate(seed, x1, z1, x2, z2, width)` | `Dictionary` | Validate without mutating; `{ok, length_m, width_m, cost, balance, affordable}` or `{ok:false, error_code, error, ...}` |
| `road_run_preview(seed, x1, z1, x2, z2, width)` | `Dictionary` | Read-only run preview; `{ok, valid, length_m, width_m, cells, cost, balance, affordable, error_code, cells_valid, blocked}`; rejects widths outside 2..=24 m with `invalid_width` |
| `road_add(...)` | `Dictionary` | Validate, charge, and append atomically; `{ok, seed, count, cost, balance, road}` or `{ok:false, error_code, error}` |
| `road_add_one_way(...)` / `road_add_tiered(...)` | `Dictionary` | Same add/charge path for a directed run (`start` is upstream) or an explicit Dirt/Paved/Avenue tier |
| `road_set_one_way(seed, id, one_way)` | `Dictionary` | Set or clear one segment's direction without changing geometry/charge; drops derived graph/route caches on a change |
| `road_reverse_one_way(seed, id)` | `Dictionary` | Swap one committed one-way segment's `start`/`end` in place; drops derived graph/route caches; refuses `unknown_id` / `not_one_way` / `direction_conflict` |
| `road_set_tier(seed, id, tier)` | `Dictionary` | Upgrade/downgrade surface tier with exact delta charge or half-difference refund |
| `roads()` | `Dictionary` | `open`, `seed`, `next_id`, `count`, `checksum`, `roads[]` |
| `road_count()` | `int` | Segment count |
| `road_checksum()` | `String` | Stable checksum |
| `road_clear()` | `bool` | Remove all segments and refund recorded charges; keep the seed |
| `road_remove(id)` | `bool` | Remove one segment and refund its recorded charge |

A road dictionary contains `id`, `start`, `end`, `width_m`, `length_m`, `center`, `runs_along_x`, `one_way`, and (when not Dirt) `tier`/`tier_name`.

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

`scripts/smoke_road_width.sh` (standalone `res://road_width_smoke.tscn`) pins the width selector: default 8 m, integer steps and clamping at 2/24 via `-`/`=` and keypad, live preview width/cost/geometry and a width-sensitive terrain run that blocks at 24 m and recovers at 2 m, committed width on two-way/tiered and one-way/paved segments with exact undo refund, UI/bridge `invalid_width` refusal without mutation, load/reload/New City reset to 8 m with unchanged save bytes, pad `RB`/`R3` and focused buttons with photo/pause refusal and focus restoration, and EN/DE key parity/bounds. It requires:

```text
ROAD_WIDTH status=ok checks=<n> default=8 min=2 max=24 adjust=1 preview=1 commit=1 refuse=1 reset=1 pad=1 i18n=1
ROAD_WIDTH_SMOKE status=ok
```

## 8. Tests

- `core_city::road`: geometry, width-edge water/rise rejection, extreme-coordinate overflow, JSON/checksum, duplicate/next-id rejection, duplicate/overlap/T-junction rules, per-cell preview, cost, remove/clear, one-way persistence/toggles, in-place reversal checksum/conflict rules, and `set_width` field preservation, save roundtrip, legacy-byte stability, idempotency, and invalid-width/unknown-id refusal.
- `townsmith-server` protocol/world: strict `set_road_width` decode/payload validation, role matrix (Viewer refused; Mayor/Admin allowed), paused editing, unknown/invalid refusals without mutation, idempotent `changed=false` repeat, content-read-only freeze, save/reload checksum stability, updated interest view, and transport-only rejection.
- `core_city::economy`: road charge/refund leaves `construction_spent` alone and refuses an unaffordable or bankrupt city.
- `core_city::traffic` / `route_cache` / `population`: one-way forward/reverse blocking, direction-flip flow-field rebuild, route-cache clear after reversal, and cached-vs-uncached commute recalculation.
- Godot: `WORLD_SCENE ... roads=ok ... status=ok`; `ROAD_DRAG ... status=ok`; `ROAD_WIDTH ... status=ok ... default=8 min=2 max=24 ...`; `ONE_WAY_ROADS ...`; new smoke `ONE_WAY_RECALC status=ok checks=<n> forward=1 reverse=1 invalidate=1 live=1 persist=1 readonly=1` + `ONE_WAY_RECALC_SMOKE OK` (`scripts/smoke_one_way_recalc.sh`).

## 9. Limits

- Only axis-aligned segments; no curves or diagonal snapping.
- No junction/intersection capacity model. A collinear duplicate or overlap is rejected; a shared endpoint (T-junction) and a perpendicular crossing are allowed.
- No lot frontage or zoning yet.
- Roads are flat boxes, not terrain-conforming strips; slopes show gaps/overhangs at the ends.
- The draw tool selects an integer width 2–24 m (default 8 m) but has no lane selection within that width.
- Slope limit is total rise, not grade per metre; long mountain roads will be rejected.
- No utilities, sidewalks, lanes, lane-level traffic, congestion-aware routing, or simulated vehicles. [[56 - Traffic]] adds a derived graph and decorative cars; the F7 Congestion metric renders its diagnostic edge load/capacity report.
- The 200,000-segment cap is a save guard, not a measured performance limit.

## 10. Next

1. Generate lots along frontage and add zoning (2E.3, done).
2. Settlement boundaries and ownership (2E.4, done — [[48 - Settlement Boundaries]]).
3. Add intersections, lane selection, and terrain-conforming strips.
4. Replace the fixed rise limit with a grade/curve model.
