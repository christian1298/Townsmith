---
title: Traffic
project: Townsmith
status: active
updated: 2026-12-25
tags:
  - townsmith
  - phase-3
  - traffic
  - pathfinding
---

# 56 — Traffic

> [!info] What this note is
> Phase 3.7 turns the saved road segments into a derived graph, uses road distance for job assignment, and adds visible cars to the world scene. It is network travel and visual traffic, not lane-level microsimulation.

## 1. Scope

In:

- `core_city::traffic`: a deterministic road graph built from saved `RoadSegment`s.
- Segment splitting at endpoints, T-junctions, and crossings; shared-edge deduplication.
- Shortest-path distance in integer metres.
- Flow fields: one Dijkstra per destination, reused by many homes.
- Road-distance commute in household job assignment, with straight-line fallback for disconnected points.
- Fixed-speed travel time derived from road distance, shown per household and city-wide.
- Bridge `traffic_state(seed)` for graph statistics and a checksum.
- Read-only road-access diagnostics (`core_city::road_access`, bridge `road_access_state(seed)`, F7 **Road access** metric) for disconnected buildings and isolated road segments.
- HUD traffic line and visible cars moving along road segments.
- World-scene smoke coverage, marker `traffic=ok`.
- A 32 × 32 road-grid microbenchmark comparing pair queries with flow fields.
- A 30-day runner with a road grid, five workplaces, and non-zero commute.
- Read-only congestion diagnostics (`RoadGraph::congestion`, bridge `traffic_congestion`, F7 **Congestion**) with tier- and road-width-scaled edge capacity.
- Deterministic congestion-aware routing/assignment (`RoadGraph::congestion_aware`, `congestion_with_routing`, `route_points_with_weight`) over tier/width free-flow costs and bounded congestion factors; bridge `traffic_congestion_aware` opt-in.

Out:

- Lanes, turning restrictions, signals, or intersection capacity.
- Variable road speed, time-dependent travel, or dynamic system-level traffic assignment beyond the bounded deterministic flow assignment.
- Transit, parking, accidents, or construction traffic.
- Sidewalk and pedestrian graphs.
- Per-agent pathfinding or visible citizens.
- Road cost, upkeep, or maintenance.
- Incremental graph updates in the core (`add_segment` / `extend_segments`); the bridge still rebuilds its cached graph after a road-store checksum change.

## 2. Graph model

```rust
pub struct RoadGraph {
    adjacency: BTreeMap<[i32; 2], Vec<([i32; 2], u32)>>,
    nodes: Vec<[i32; 2]>,
    road_count: usize,
}

pub struct FlowField {
    goal_point: [f32; 2],
    goal_node: [i32; 2],
    goal_access_m: f32,
    distances: BTreeMap<[i32; 2], u32>,
}
```

`RoadGraph::add_segment(&RoadSegment)` appends one validated segment to an existing graph: it splits existing edges at new endpoints/crossings, inserts the new nodes/edges in sorted order, and updates the nearest-node grid incrementally. `extend_segments(&[RoadSegment])` appends a batch and stops on the first error. The result is checksum-, node-, route-, and nearest-node-identical to a fresh `build` over the combined segment list. Removals and geometry changes still require a rebuild.

Each graph edge also carries its surface tier and road width from the contributing segment (default `Dirt` / 8 m). Non-default values live in sparse maps keyed by canonical undirected endpoints; default 8 m edges keep no width entry, so default-width graph checksums, statistics, and memory shape stay identical. Splits and one-way arcs preserve both metadata fields. `add_segment` rebuilds when an existing id keeps geometry but changes direction, tier, or width, and the bridge graph cache keys on the road-store checksum (which includes width), so add/remove/tier/width changes rebuild on the next query.

`RoadGraph::change_version()` is a cheap deterministic token over the graph's construction lineage: a fresh build captures its content checksum, and each effective append advances the token. `FlowFieldCache` entries store `(field, graph_version)`; `get_or_build` reuses only when the version matches, otherwise it rebuilds in place. `get_for` is the version-checked read; raw `get` is the unchecked display path. `invalidate()` drops fields but keeps cumulative hit/miss counters.

`RoadGraph::build(&[RoadSegment])`:

1. Index horizontal segments by Z, vertical segments by X, and every endpoint by its X and Z.
2. For each segment, collect its endpoints, every endpoint lying on it, and every perpendicular crossing.
3. Sort and deduplicate those split points.
4. Add bidirectional arcs between each consecutive pair for a two-way segment, or only the `start → end` arc for a one-way segment; duplicate overlapping edges keep the shortest length. `add_segment` updates a matching id's direction/tier by rebuilding the graph so `change_version` advances and cached fields cannot survive a direction flip.
5. Sort adjacency and expose deterministic nodes and statistics.

One-way direction is part of the directed graph checksum (the adjacency arcs), so toggling `RoadStore::set_one_way` or reversing `start`/`end` with `RoadStore::reverse_one_way` changes the graph version. `FlowFieldCache` then refuses and rebuilds its stale fields on the next `population_tick`; `RouteCache` has no graph version, so the bridge resets it on graph-checksum changes and explicitly drops its cached `RoadGraph`/route preview state on direction edits.

`distance_m(from, to)` snaps each point to its nearest graph node, adds both walking legs, and runs Dijkstra. Coincident points are zero. Unreachable components return `None`.

`flow_to(goal)` builds one Dijkstra field from the goal. `flow_distance_m(from, &field)` reuses it for many origins. This is the scaling primitive: one field per workplace, not one path per home/workplace pair.

`route_points(from, to)` reconstructs one polyline with a predecessor map, including both walking legs and deterministic equal-distance tie-breaking. `RouteCache` (default 512 entries, hard cap 4,096) caches those polylines by 1 cm-quantized endpoints with deterministic LRU eviction, hit/miss counters, and content checksums. It is not yet wired into materialization.

`route_points_with_weight(from, to, edge_weight)` is the edge-weight Dijkstra helper: it snaps endpoints, includes walking legs, honors one-way arcs, clamps zero weights to `1`, uses saturating `u64` sums, and keeps the same lexicographic-predecessor tie-break and polyline shape as `route_points`. `congestion_edge_cost_units(from, to, load)` exposes one directed edge's fixed-point cost: tier-weighted free-flow quarter-metre units multiplied by the bounded `1 + load/capacity` factor (capped at `MAX_CONGESTION_FACTOR`) and scaled by `1_000_000`; missing or reverse-only one-way arcs return `None` and non-finite factors cannot leak in.

`congestion_aware(flows, max_flows)` and `congestion_with_routing(flows, max_flows, iterations)` implement deterministic congestion-aware assignment on top of that helper. Accepted-flow caps/filters, trip saturation, walking-leg handling, and the returned `CongestionReport` shape/checksum fields are unchanged from v0. Accepted flows are sorted by canonical undirected endpoint pair, then trips and direction, so input permutation and two-way flow reversal cannot change the result. Iterations clamp to `1..=MAX_CONGESTION_ITERATIONS` (`DEFAULT_CONGESTION_ITERATIONS = 4`, max 16) and stop early when no route changes (fixed deterministic convergence bound, no wall clock or randomness). Each iteration visits flows in canonical order, removes the flow's old route from the load map, re-routes it by weighted Dijkstra (`free-flow × congestion_factor(load, capacity)` using `edge_daily_capacity_width`), and immediately charges the new route. Final loads and factors reflect the routes actually assigned, so flows sharing a short and a longer parallel route shift deterministically onto the longer route when the short edge saturates; wider/tiered edges carry more capacity before diverting. The existing `congestion` v0 path still routes every flow with distance-shortest `route_points` and stays checksum/byte-identical.

## 3. Commute integration

`CityRuntime::tick_with_supplies_and_roads` accepts an optional graph. Job assignment still consumes globally nearest open slots, but the pair distance is now:

```text
road distance when both ends reach the same component
straight-line distance otherwise
```

Each workplace gets one flow field per tick, then every home reads it. This keeps the assignment deterministic and avoids `H × W` Dijkstra runs.

Happiness still uses the existing commute term:

```text
commute = 1 - clamp(commute_m / 200 m, 0, 1)
happiness = 0.5 × needs + 0.3 × employment + 0.2 × commute
```

A 136 m average commute lowers the commute term to about 0.32, so a fully employed, fully served city settles near 0.90 happiness instead of 1.00.

### Travel time

```text
DEFAULT_TRAVEL_SPEED_MPS = 8.0 (28.8 km/h)
commute_time_s = commute_m / 8.0
```

`travel_time_seconds(distance_m, speed_mps)` validates both inputs and returns `None` for negative/zero/non-finite values. The household field is derived after assignment, is skipped from JSON while zero, and old saves refresh on the next tick. `CityRuntime::average_commute_time_s` and `CitySummary::average_commute_time_s` are resident-weighted. `population_state` exposes `commute_time_s` per household and `average_commute_time_s` city-wide.

Travel time is a **measurement layer**: it does not enter the happiness formula or the job allocation. The runtime checksum zeroes the derived field before hashing, so the pinned city-loop checksums stay unchanged.

## 4. Bridge and scene

`traffic_state(seed)` returns:

```text
open, roads, nodes, edges, components, connected,
total_length_m, checksum
```

`route_preview(seed, from_x, from_z, to_x, to_z)` returns a cached road polyline:

```text
ok, seed, from, to, points, length_m, time_s,
cached, cache_hits, cache_misses, checksum
```

The bridge-owned LRU is keyed by `(seed, graph checksum)`, so a road edit invalidates it. A successful `road_set_one_way` when the flag changes or `road_reverse_one_way` also clears the cached graph and route-preview state immediately, so the next query rebuilds from the new directions; rejected edits leave both caches unchanged. `route_cache_state()` reports entries/capacity/hits/misses; `route_cache_clear()` drops the state and counters. Disconnected pairs return `route_unavailable` and are not cached.

The graph is derived state and is not saved. `population_tick` rebuilds it from the live road store and passes it into the household tick, using a per-seed `FlowFieldCache` whose entries are graph-version-checked: replacing, adding, removing, or reversing one-way roads invalidates the old fields deterministically and the next tick recomputes stored commute distances and times. `traffic_congestion` reuses the same live graph and remembered commute flows, so a direction change reroutes the diagnostic jam on the next query even before the following tick reassigns households. `scripts/smoke_one_way_recalc.sh` pins forward/reverse blocking, immediate cache invalidation, live congestion and commute recalculation, save/load persistence, and read-only checksum stability (`ONE_WAY_RECALC status=ok checks=12 forward=1 reverse=1 invalidate=1 live=1 persist=1 readonly=1`; `ONE_WAY_RECALC_SMOKE OK`).

`traffic_congestion(seed, center_x, center_z, radius_m, max_flows)` exposes the diagnostic congestion model to the UI. It calls `CityRuntime::commute_flows` (one flow per household with an assigned workplace and workers), charges the graph with `RoadGraph::congestion`, and returns the report counters plus one `road_edges[]` record (`from`, `to`, `length_m`, `width_m`, `load`, `capacity`, `factor`) per loaded edge whose midpoint lies inside the radius. Edge capacity is `edge_daily_capacity_width(tier, width_m)`: the tier capacity at 8 m (`Dirt` 1,000, `Paved` 2,000, `Avenue` 4,000) scaled linearly by `width_m / 8`, with width clamped to the road-store range 2–24 m (0.25×–3×). `edge_daily_capacity(tier)` remains the exact 8 m baseline, and default-width reports keep their checksums. `max_flows` clamps to `MAX_CONGESTION_FLOWS`; because v0 routes one Dijkstra per flow, the F7 overlay requests a bounded deterministic sample (256 flows). The bridge call changes no save field, checksum, routing, job assignment, or stored travel time.

`traffic_congestion_aware(seed, center_x, center_z, radius_m, max_flows, iterations)` is the opt-in congestion-routed version: same live graph, flows, radius filter, lock order, payload shape, and read-only guarantees, with negative `iterations` rejected as `invalid_iterations` and the core clamping the count to its deterministic bound. It calls `RoadGraph::congestion_with_routing` and returns final assigned-route loads/factors. Existing `traffic_congestion` remains the free-flow-routed v0 diagnostic and its payload is unchanged.

`road_access_state(seed)` exposes the read-only road-access diagnostic. Core `classify_road_access` borrows the placement store, optional road store, and cached road graph and returns:

```text
ok, seed, open, has_roads, components, main_nodes,
road_count, main_roads, isolated_roads,
buildings, connected, no_road, isolated, truncated, first_issue,
road_segments:[{id, start, end, width_m, length_m, center, runs_along_x, main}],
building_rows:[{id, x, z, class, road_id}], checksum
```

**Classification contract.** A building is classified from `Placement::frontage_bounds` with `RoadStore::frontage_roads(bounds, LOT_ROAD_GAP_M)` — the same 2 m corridor widening (plus half the road width, rounded up for odd widths) used by lot validation, zone-growth readiness, and tourism frontage. The graph is split structurally into undirected components (`RoadGraph::components`); one-way arcs still connect their endpoints, matching `TrafficStats::components`. The main component is the component with the most nodes, with ties resolved by the component with the lexicographically smallest node (components are ordered by their smallest node). A building is **Connected** when any frontage road is on the main component (even if another frontage road is detached), **Isolated road** when frontage exists only on detached components, and **No road** when no road corridor is within the standard gap. Placement validation itself does not require road frontage; this diagnostic adds no stricter placement rule and never rejects or edits a placement.

All placements are classified (construction state does not hide a building's geometry) and every segment is counted; rows are sorted by ascending id and capped at 2,048 road rows / 4,096 building rows with `truncated=true` when exceeded (counts always cover the full store). A missing road store returns `ok=true`, `open=false`, `has_roads=false`, no road rows, and every building as `no_road`. The call is derived state only: it does not create a road/world store or change any save field, placement/road/construction/economy/population/traffic checksum, routing, or job assignment. `first_issue` is the lowest-id non-connected building (`{id, x, z, class, road_id}`), or an empty dictionary when all buildings are connected/absent. Checksum is deterministic FNV-1a over the classification. The F7 **Road access** metric reads this payload whole-city (not radius-limited like the other heatmap metrics), draws building markers through the pooled `DistrictHeatmapPool` and roads through a second pooled `RoadAccessRoadPool` under `DistrictHeatmap` (each capped at `HEATMAP_MAX_CELLS = 1,024`), shows counts/legend/first-issue text with a polite <=120-character live a11y legend, hides in photo mode, and is static under Reduced motion. Smoke marker: `ROAD_ACCESS status=ok checks=127 connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_road_access.sh`).

### Bus lines and the line editor

`core_city::transit::TransitLine` gains an optional `name` (`#[serde(default, skip_serializing_if = "String::is_empty")]`) and optional `service_start_min`/`service_end_min` minutes of day (`0..=1440`, paired and omitted when unset), so old saves without labels/hours load unchanged and legacy lines serialize byte-identically to the format. Format version stays 1 because the fields are additive and omitted while empty. `sanitize_line_name` trims whitespace, rejects control characters (`invalid_name`), and bounds names to 48 characters (`name_too_long`). `validate_service_window` requires both bounds set together (`incomplete_service_window`) with `0 <= start < end <= 1440` (`invalid_service_window`). `TransitStore::rename`, `update_line`, `update_line_with_schedule`, `set_service_window`, and the capacity/headway/fare setters validate a candidate line before committing; an unknown id (`unknown_id`) or any out-of-range field leaves the store and checksum unchanged. A line with hours derives trips/day and daily capacity from its service window instead of 86,400 s (minimum 1 trip); clearing the window restores full-day math and byte-identical legacy JSON when unnamed.

The bridge's `transit_lines()` entries add `name`/`label` plus `service_start_min`, `service_end_min` (`-1`/`-1` when full-day), `service_window_min` (1440 default), `service_window_s` (86400 default), and `service_hours` (`HH:MM-HH:MM` or `24h`). `transit_rename_line` and `transit_update_line` validate seed/id/fields and preserve existing hours; `transit_add_line_with_schedule` and `transit_update_line_with_schedule` take minute bounds (`-1,-1` clears/omits) and validate atomically before touching the store or treasury. Refusals return stable `{ ok: false, error_code, error }` payloads; success returns updated fields including schedule fields plus `lines`, `stops`, and the transit checksum. Persistence uses the existing `transit` world-save member only.

The shell (`godot/bus_line_editor.gd`, opened from the focusable **Edit lines** HUD button or `Ctrl+L`) lists committed lines by ascending id, supports keyboard/pad selection, edits name/headway/capacity/fare plus optional start/end service minutes (both blank = 24h; 30-minute pad/keyboard steps; local + bridge refusal feedback), applies/cancels, restores focus, announces live EN/DE status text, and stays instant under Reduced motion and hidden during photo mode. Duplicating copies the source line's operating hours; deleting/renaming preserve them. The editor also adds focusable **Copy** and **Export TSV** actions (Ctrl+C copies from any focus while open; Left/Right or pad Left/Right switch the pair; Enter/Space/A/click activate; existing Apply/Duplicate/Delete/Cancel order is unchanged). Both read every modeled line plus one detail row per modeled stop in deterministic ascending-id/stop order independent of the 64-line visible cap, selection, scroll, and payload order, using a localized 18-column TSV schema (`Type`, `Line ID`, `Name`, `Label`, `Stop`, `X (m)`, `Z (m)`, `Stops`, `Capacity`, `Headway (s)`, `Fare`, `Service start (min)`, `Service end (min)`, `Service hours`, `Service window (min)`, `Service window (s)`, `Checksum`, `Missing`) with RFC-style TSV quoting, LF/trailing newline, and `—` plus explicit localized reasons for absent/invalid fields (including full-day service start/end absence and missing stop coordinates). Copy records the exact text with an honest headless clipboard fallback; Export writes atomically via `.tmp` + rename to `user://exports/bus_lines.tsv` (injectable directory and 1,024-row / 1 MiB bounds, overwrite/dir targets, IO/oversize/closed/hidden/empty/unavailable refusals without clobbering existing files) without changing transit/placement/save state. EN/DE strings live under the adjacent `base.ui.bus.editor.*` keys with bounded status/live/a11y text and preserved RTL. Headless contracts: `TRANSIT_LINE_EDIT status=ok checks=61 name=1 headway=1 capacity=1 fare=1 persist=1 refuse=1 pad=1 i18n=1` (`scripts/smoke_bus_line_editor.sh`), `BUS_LINE_DUPLICATE status=ok checks=63 …`, `BUS_LINE_DELETE status=ok checks=45 …`, and `BUS_LINE_EXPORT status=ok checks=165 copy=1 export=1 full=1 stops=1 schedule=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_bus_line_export.sh`).

The bus overlay (`godot/bus_lines.gd`) also hosts a read-only **Bus lines overview** panel with focusable **Sort**, **Copy**, and **Export TSV** actions (Left/Right or pad Left/Right cycles the sort while Sort is focused and switches Copy/Export elsewhere in the pair; Enter/Space/A/click activate; Ctrl+C copies; Esc/B closes) and a polite status line. The session-only Sort control cycles Default → Name → Stops → Length (reset to Default when the panel opens) with deterministic tie-breakers: Default keeps the historical ascending-id order; Name compares the visible line name case-insensitively and numeric-aware; Stops and Length rank descending (unmeasured route lengths last) and break ties by name then id. The displayed rows and the Copy/Export text share that active order, so every modeled line is listed and exported in it independent of payload order, scroll, and the 64-row display cap. Export is localized 14-column TSV (`Line ID`, `Name`, `Label`, `Colour`, `Stops`, `Route length (m)`, `Vehicle capacity`, `Headway (s)`, `Trips/day`, `Daily capacity`, `Fare`, `Ridership`, `Checksum`, `Missing`) with `—` plus explicit localized reasons for absent fields; per-line ridership is not modeled, so each row names that gap while the summary carries the aggregate transit total. Route length sums straight-line metres between snapped stop cells, and trips/day plus daily capacity derive from the service window and headway when present. TSV quoting doubles quotes and escapes backslashes for fields containing tabs, newlines, carriage returns, quotes, or backslashes. Copy records the exact text with an honest headless clipboard status and an injectable writer; Export writes atomically via `.tmp` + rename to `user://exports/bus_lines_overview.tsv` (injectable directory and 1,024-row / 1 MiB bounds, overwrite/dir targets, IO/oversize/closed/hidden/empty/unavailable refusals without clobbering). No tween means Reduced motion is instant; EN/DE keys live under `base.ui.bus.lines.*`; the panel never writes a line, store, treasury, or save. Headless contract: `BUS_LINES_EXPORT status=ok checks=135 copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_bus_lines_export.sh`) and `BUS_LINES_SORT status=ok checks=<n> default=1 name=1 stops=1 length=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_bus_lines_sort.sh`).

The world scene:

- creates one car per road segment after every road rebuild;
- places cars with a deterministic phase, speed, lane offset, and direction from the segment id;
- moves them along the segment in `_process`;
- shows `Traffic: N nodes · M edges · L m · K cars` in the status panel.

Cars are decorative. They are not simulated commuters and do not consume road capacity.

## 5. Headless runner

The 30-day runner now builds:

- 50 houses, 10 residents each;
- 5 workshops, 80 job slots each;
- the first 10 houses keep 10 job slots for industry staffing;
- a vertical road trunk and five horizontal spurs.

Default result after 30 days:

| Metric | Value |
|---|---:|
| Population / housing | 500 / 500 |
| Jobs / employed | 500 / 500 |
| Completed buildings | 55 |
| Average commute | 136.4 m |
| Road segments / graph nodes / edges | 6 / 11 / 10 |
| Traffic components | 1 |
| Road length | 1,090 m |
| Happiness | 0.896 |
| Food / water / rest | 1.0 / 1.0 / 1.0 |
| Balance | 622.99 |
| Minimum balance | −19,711.94 at day 15.0 |
| Debt | 105,547.95 |
| Daily net | +1,357.16 |

Checksums:

- city: `623f39c61b71b68a`
- population: `696784824ff74555`
- construction: `5ce06d0d9af1739e`
- economy: `1c213cc40278a13b`
- industry: `1b536bce524f0c76`
- utilities: `06dc29a9ae3c15c5`
- traffic: `275387e1d7ae9bd3`

## 6. Microbenchmark

```bash
cargo run --release -p townsmith-bench --bin traffic
cargo run --release -p townsmith-bench --bin traffic -- --grid 32 --queries 1000
cargo run --release -p townsmith-bench --bin traffic -- --grid 64 --queries 5000 --goals 64
```

Default 64 × 64 grid, 16 m spacing, 1,000 queries, 64 goal fields, four cache passes:

| Metric | Result |
|---|---:|
| Roads | 128 |
| Graph nodes / edges | 4,096 / 8,064 |
| Components | 1 |
| Road length | 129,024 m |
| Graph build | ~2.2 ms |
| 1,000 pair queries | ~448 ms |
| 1,000 nearest-node, indexed | ~0.35 ms |
| 1,000 nearest-node, linear reference | ~4.90 ms |
| 64 incremental appends | ~5.0 ms |
| Fresh rebuild after those appends | ~5.5 ms |
| One incremental append | ~0.14 ms |
| One-append vs rebuild | **~40× faster** |
| 1,000 flow-field queries | ~4.8 ms |
| Single flow-field build | ~0.64 ms |
| 64 goal builds, uncached | ~60 ms |
| 64 goal builds, cache | ~59 ms (1,192 hits / 64 misses over four passes) |
| 1,000 goal-flow queries | ~5.5 ms |
| Average pair distance | 672.4 m |
| Average flow distance | 1,017.3 m |
| 1,000 commute flows, congestion report (v0) | ~1,490 ms |
| Congestion edges touched (v0) | 6,753 |
| Average / peak congestion factor (v0) | 1.040 / 1.120 |
| Peak edge load / capacity (v0) | 120 / 1,000 |
| Congestion checksum (v0) | `f66838cce3f64c57` |
| 1,000 commute flows, congestion-aware (4 iterations) | ~10,440 ms |
| Congestion-aware edges touched | 7,680 |
| Average / peak congestion-aware factor | 1.013 / 1.059 |
| Peak congestion-aware edge load / capacity | 59 / 1,000 |
| Congestion-aware checksum | `e9b4f02ae50e4ba7` |

The pair-query path runs Dijkstra per call and snaps endpoints through the uniform-grid nearest-node index. The index is 14× faster than the exact linear reference on this fixture (0.35 ms vs 4.90 ms per 1,000 lookups) and returns bit-identical nodes/distances; `nearest_node_linear` is kept as the test and benchmark reference. Flow fields are much faster for batched origins. The `FlowFieldCache` is a bounded, deterministic FIFO now keyed by `(graph change version, exact goal)`, so an appended road forces a rebuild instead of serving a stale field; the rebuild is in place and the second query hits. The grid checksum is `4ba17cb887e8d9c5`; the flow checksum is `bad91013922d1e27`. The 64-road append case is only ~1.09× faster than a rebuild because each append splits dozens of crossing edges; the single-edit case is the representative bridge path and is ~40× faster. Both append results match the fresh-build checksum `38fe2aec6a85da95` on the 192-road fixture.

The flow-cache edit fixture reports base field `289dab005fcdfbac` (3 reachable nodes), edited/refreshed field `76d0cd9e5a5916ca` (5 nodes, equal to a fresh build), one rebuild, a second-query hit, and ~0.001 ms rebuild time. It is included in the `traffic` bench JSON as `flow_cache_graph_edits`.

Congestion v0 routes each accepted flow with Dijkstra, charges undirected edges, and reports load-weighted factors. On the hub fixture (1,000 origins, 16 hubs, 1–3 trips; all 8 m roads) nothing overloads: average factor 1.040, peak 1.120, 6,753 edges touched, and the checksum stays `f66838cce3f64c57`. Width-scaled capacity leaves this default-width fixture unchanged. Same-machine before/after runs measured v0 at ~1,468 ms before and ~1,492 ms after the congestion-aware addition, with the checksum and all report fields identical. The same JSON now also reports `congestion_aware`: 4 bounded iterations spread the hub flows over 7,680 edges (average/peak factor 1.013/1.059, peak load 59/1,000, total route length 696,844.26 m, checksum `e9b4f02ae50e4ba7`) in ~10,440 ms (~7× v0 on the same run; 1,000 re-routes per iteration, no wall-clock convergence). It is diagnostic only and does not feed job allocation or stored commute time. These are microbenchmarks on one machine, not the 1M/60 FPS gate.

### 6.1 Movement cache and 2k marker stress (PRs #211, #217, #225)

The bridge caches one built `CitizenMotion` by `(seed, world/construction/population/named/road checksums, center, radii)`. `movement_cache_state()` reports the entry plus cumulative `hits`, `misses`, `builds`, and `clears`; repeated 10 Hz overlay samples re-run only `positions_at`, and `movement_cache_clear()` drops the entry while keeping the counters.

The world scene draws routed citizens through two pooled `MultiMeshInstance3D` nodes: near (≤120 m, one instance per routed citizen) and far (id-sorted stride sample capped at 500). The standalone `movement_stress` harness confirms the transform-write path at scale: 2,000 agents × 1,200 updates at 10 Hz, median **0.398 ms**, p95 **0.477 ms**, max 0.67 ms, checksum **`d387ba8c`**; the two-pass smoke marker is clean. This is marker-update evidence only, not bridge/cohort, GPU frame time, or the 1M gate.

## 7. Tests

- `core_city::traffic`: 86 tests — graph construction, flow fields, route polylines, walking legs, invalid/disconnected pairs, deterministic turn tie-break, one-way forward/reverse blocking and direction-flip flow-cache rebuild, 9 nearest-node index-vs-linear equivalence cases, 10 incremental append/extend cases, 6 graph-version/flow-cache invalidation cases, 10 congestion cases, 5 road-width capacity tests (8 m baseline exact, wider/narrower scaling and clamp, default checksum/stats isolation, split/one-way metadata preservation, and width-change append rebuild), and 10 congestion-aware tests (free-flow v0 parity, parallel-route saturation diversion, width-scaled diversion, permutation/direction independence, deterministic weighted tie-break/zero-weight clamp, one-way paths, tier-weighted free flow, walking legs, flow/trip/iteration caps, and edge-cap work bound).
- `core_city::road_access`: 6 tests — empty/no-store honesty, connected/no-road/isolated classification, main vs detached frontage preference, gap-boundary parity with `RoadStore::has_frontage`, bounded/truncated rows, deterministic id order/checksum, and structural one-way connectivity.
- Godot: `ROAD_ACCESS ...` (`scripts/smoke_road_access.sh`), `TRAFFIC_OVERLAY ... checks=75 ...` (`scripts/smoke_traffic_overlay.sh`), `ONE_WAY_ROADS ...` (`scripts/smoke_one_way_roads.sh`), `ROAD_WIDTH ... checks=111 ...` (`scripts/smoke_road_width.sh`), and `ONE_WAY_RECALC ...` + `ONE_WAY_RECALC_SMOKE OK` (`scripts/smoke_one_way_recalc.sh`).
- `core_city::route_cache`: 6 tests — hit/reuse, LRU eviction, disconnected/invalid pairs not cached, checksums, capacity bounds, and direction reversal after an explicit cache clear.
- `core_city::population`: road commute, disconnected fallback, and cached flow-field rebuild after a one-way direction reversal.
- `townsmith-bench`: 9 city-loop tests (small city and a multi-row commute) and 4 traffic-grid tests.
- World scene smoke: `traffic=ok`, graph stats, one car, movement, save/load rebuild.
- Verified 2026-12-25: `core_city` **1,246 tests** (including `traffic` **86**) plus 15 doctests, and bridge **533 tests**, all passing; the full workspace suite remains the CI merge gate.

## 8. Limits

- Graph build scans each segment's integer span; a 512 m segment is 512 lookups. The cap is 10,000 roads / 20,000 nodes.
- Nearest-node lookup uses a deterministic 32 m uniform grid with an expanding-ring proof and a linear fallback for out-of-bounds or pathological queries. Appends update that grid in place; a removal or geometry change still rebuilds the whole graph and index. The bridge caches the derived graph by `(seed, road-store checksum)`, so repeated route/path calls reuse it until a road edit.
- Free-flow speed ignores width, lanes, and variable speed; one-way direction is honored by the directed adjacency and flow fields. Travel time uses one flat 8 m/s speed; congestion v0 scales daily edge capacity by tier and road width and adds a diagnostic factor, while opt-in congestion-aware routing uses tier-weighted free-flow costs plus that bounded factor, but neither changes allocation or persisted `commute_time_s`.
- The bridge caches one `Arc<RoadGraph>` by `(seed, road-store checksum)` and explicitly drops it plus the route-preview cache on one-way direction edits; a road edit still rebuilds that bridge graph from the full store. The core city runtime keeps a long-lived `FlowFieldCache`: `tick_with_supplies_and_roads_cached` calls `ensure_capacity` (grow-only), refreshes one version-checked field per workplace with `get_or_build`, and reads them back with `get_for`, so only a graph change rebuilds (including a one-way direction reversal). `city_loop` keeps one cache sized to its job sites and builds its graph once. On the small benchmark scenes the measured city-loop win is ~4–15% (matrix 6.915 s → 6.221 s, one release run); first ticks and post-edit ticks still build every field, and there is no worker-thread time slicing.
- Visual cars are decorative and not tied to actual commute flows.
- The runner's road grid is a benchmark fixture, not a terrain-validated player layout.
- Congestion v0 scales its base 1,000-trip daily edge capacity by `RoadTier::capacity_multiplier` and road width relative to the default 8 m (clamped 2–24 m / 0.25×–3×), ignores edge length, lanes, and signals, caps the factor at 4×, and is rendered only as the diagnostic F7 **Congestion** heatmap. Opt-in congestion-aware routing is a deterministic bounded fixed-iteration flow assignment (default 4, max 16, one re-route per accepted flow per iteration) using those capacities and tier-weighted free-flow costs; it has no time-dependent demand, signals, lanes, or dynamic equilibrium guarantee beyond the convergence bound, and is not wired into job allocation or the F7 overlay. No transit, sidewalks, parking, or accidents.
- Road-access diagnostics classify the whole city and cap returned rows (2,048 roads / 4,096 buildings) rather than radius-filtering; detached-road detection is structural (one-way arcs count as connected) and no per-building road id is persisted.

## 9. Next

1. Consider lane-scaled capacity, time-dependent demand, and feeding congestion-aware routes into job assignment or stored travel time; the current reports remain derived and not persisted.
2. Wire the core append API into the bridge graph cache so road additions update the cached graph instead of rebuilding it; removals still rebuild. Add a change-versioned flow-field cache once that path is live.
3. Feed actual commute flows into visual car density and variable-speed congestion.
4. Consider time-based happiness once congestion exists; distance remains the allocation input.
