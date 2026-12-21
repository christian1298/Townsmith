---
title: Research
project: Townsmith
status: active
updated: 2026-12-21
tags:
  - townsmith
  - phase-4
  - research
  - progression
---

# 61 — Research

> [!info] What this note is
> Phase 4.3 adds the city-wide research pool, a data-driven technology tree, and age gates on structural systems. Population generates a small administration rate. The population-derived age gates structural systems; the tree records unlocks and is ready to gate content as the library grows. Civic-building research output and the interactive **Research** tree panel (`Ctrl+R`, the HUD **Research** button, or pad `MISC3`) now ship: all 14 nodes are grouped by age with localized name, cost, prerequisites, unlocks, and status, and unlocking uses a Cancel-default confirmation.

## 1. Scope

In:

- `core_city::research`: `TechNode`, `TechTree`, `ResearchStore`, unlock rules, validation, JSON, checksum.
- A compiled-in 14-node tree across Wood, Masonry, Industrial, Modern, and Information.
- A starting pool of 50 points so a new Wood-age city can make its first choice.
- Population-based generation: **0.05 points per resident per game day**.
- Age, prerequisite, duplicate, and point-cost checks with stable error codes.
- Structural systems gain a minimum age; placement and preview reject an out-of-age building with `age_locked`.
- Bridge APIs, HUD line, dashboard section, `Y` unlock shortcut, save/load, and scene smoke.
- Interactive **Research** modal (`godot/research_panel.gd`): all 14 nodes grouped by age in stable order with localized name, cost, prerequisites, unlocks, and Completed / Available / Age locked / Prerequisites missing / Not enough points status; keyboard/D-pad navigation, scroll clamps, polite live announcements, bounded EN/DE labels and ≤120-character a11y names/descriptions, Reduced-motion instant open, and photo-mode hiding/blocking.
- Explicit Cancel-default confirmation naming the node and exact point cost; only confirming calls `research_unlock(seed, id)` through the existing bridge, spends the exact cost, and refreshes. Unavailable rows and stale bridge requests refuse with a named reason and no state mutation; `Y` remains the quick cheapest unlock.

Out:

- Per-building research output beyond schools. Basic/improved/advanced schools now add 8/20/50 points/day ([[62 - Civic Services]]); universities and libraries are still content work.
- A branch-graph layout with connectors, search, or a research queue. The shipped panel is a flat age-grouped list; `Y` stays the quick cheapest-available shortcut.
- Research speed modifiers, policies, scholars, tech trading, or modded tree loading at runtime.
- Full content gating for materials, props, and blueprints. Only structural systems are gated in this slice.
- Age-up transitions or research-driven age thresholds; ages remain population-driven.

## 2. Model

```rust
pub struct TechNode {
    pub id: String,          // "construction.masonry"
    pub name: String,        // "Masonry construction"
    pub age: Age,            // minimum age
    pub cost: f64,           // research points
    pub prerequisites: Vec<String>,
    pub unlocks: Vec<String>, // content ids, for example "structure:steel_frame"
}

pub struct TechTree {
    pub format_version: u16,
    pub nodes: BTreeMap<String, TechNode>,
}

pub struct ResearchStore {
    pub format_version: u16,
    pub seed: u64,
    pub points: f64,
    pub lifetime_points: f64,
    pub completed: BTreeSet<String>,
}
```

`TechTree::validate` checks ids, finite positive costs, known prerequisites, and acyclic dependencies. `TechTree::from_json` accepts `nodes` as a map keyed by node id or as an array of nodes, and always serializes the canonical map form. Repeated node ids are rejected with `invalid_tech_tree` before the map is built; they are never silently collapsed. The same schema means a future resource pack can replace the compiled tree without changing the pool or the bridge.

### Generation

```text
rate_per_day = population × 0.05
points += rate_per_day × seconds / 86,400
```

The starting grant is **50 points**; `lifetime_points` records total generation plus the grant. Points cap at `1e12`. A school or library will add to the daily rate in 4.4.

### Unlock rules

`ResearchStore::unlock(id, tree, age)` requires, in order:

1. the node exists in the tree;
2. it is not already complete;
3. the city age is at least the node age;
4. every prerequisite is complete;
5. the pool can pay the cost.

A success subtracts the cost and adds the node to `completed`. The pool is not time-locked: a player can save points and unlock several nodes at once.

## 3. Default tree

| Age | Node | Cost | Prerequisite | Unlocks |
|---|---|---:|---|---|
| Wood | `construction.timber_frame` | 20 | — | timber frame |
| Wood | `industry.farming` | 25 | — | farm |
| Wood | `utilities.well` | 30 | — | water |
| Masonry | `construction.masonry` | 100 | timber frame | stone, half-timber, brick |
| Masonry | `utilities.aqueduct` | 90 | well | large water |
| Masonry | `services.school` | 120 | masonry | school |
| Industrial | `industry.factory` | 500 | masonry | factory |
| Industrial | `construction.concrete` | 600 | masonry | reinforced concrete |
| Industrial | `utilities.power` | 700 | aqueduct | power |
| Industrial | `construction.steel` | 2,500 | concrete | steel frame |
| Modern | `services.hospital` | 3,000 | school | hospital |
| Information | `utilities.solar` | 6,000 | power | solar |
| Information | `services.university` | 8,000 | school | university |
| Information | `construction.composite` | 9,000 | steel | composite core |

The costs are a draft curve. They are intentionally reachable at the population thresholds: a 500-resident Masonry city generates 25 points/day, so a 100-point node takes four days before civic output. A school adds 8–50 points/day on top ([[62 - Civic Services]]).

## 4. Age gates

`StructuralSystem::min_age` returns a stable age id:

| Systems | Age |
|---|---|
| tent, timber shed, timber frame | wood |
| load-bearing stone, half-timber, load-bearing brick | masonry |
| reinforced concrete, steel frame | industrial |
| composite core | information |

`world_validate_placement` and `world_place_blueprint` compare the blueprint's structure (including a composite ground system) with the current population-derived age. A mismatch returns `age_locked` with the required and current age. Blueprints can still be authored and saved as drafts; only placement is blocked. This is the first content gate, not a full material or blueprint-age gate.

## 5. Bridge

| Method | Purpose |
|---|---|
| `research_state(seed)` | `open`, seed, age, points, lifetime, rate/day, completed count, node count, completed ids, node availability, checksum |
| `research_tick(seed, seconds)` | Add population-rate points; returns the state plus `gained` |
| `research_unlock(seed, node)` | Spend points; returns `ok`, `spent`, `node`, `name`, state, or `error_code` |
| `research_checksum()` | Stable FNV checksum |
| `research_clear()` | Close the pool; the next unlock starts a new 50-point pool |

Node availability flags are `unlocked`, `age_locked`, `prerequisites_met`, `affordable`, and `available` (all of the latter four true and not complete). The bridge validates the placement seed before opening or reading the pool.

## 6. Save/load

`world_save` writes an optional `research` object after industry. The load path:

1. parses and validates the pool against the compiled tree;
2. checks its seed;
3. rejects unknown completed nodes;
4. commits it atomically with every other store.

Old saves without `research` receive a new 50-point pool. Clearing placements does **not** clear research; city knowledge survives demolition, like the treasury.

## 7. HUD, dashboard, and controls

The status panel adds:

```text
Research: 50 pts · 0/14 techs · +0.1/day
```

The dashboard adds a **Research** section with points, rate, and completed count. `Y` still unlocks the cheapest currently available node and reports the result in the modal.

The interactive **Research** modal opens from `Ctrl+R`, the focusable **Research** HUD button above the build catalog strip, or pad `MISC3` (photo mode hides and blocks all three). It lists all 14 nodes grouped Wood (3) / Masonry (3) / Industrial (4) / Modern (1) / Information (3) in stable age-then-cost order with localized name, cost, prerequisites, unlocks, and one status: Completed, Available, Age locked, Prerequisites missing, or Not enough points. Up/Down, Tab, Home/End, Page Up/Page Down, the wheel, and the D-pad navigate or scroll with clamping; Enter/Space/A activates and Esc/B closes the confirmation first and then only the modal, returning focus to the invoking control without pausing the tree. Opening, browsing, the 1 Hz read-only refresh, and refusals change no store or checksum. Available rows open an inline confirmation naming the node and exact point cost with **Cancel** focused by default; Cancel/Esc/B spends nothing, while confirming calls the existing `research_unlock(seed, id)` bridge once, spends exactly the quoted cost, refreshes the rows/subtitle, and announces. Completed, age-locked, prerequisite-missing, not-enough-points, and stale bridge refusals name the reason and never mutate the pool. EN/DE labels differ with bounded a11y fields (≤120 characters after pseudo expansion), every focus/confirmation/refusal/unlock/close announces politely through a zero-alpha 1×1 live region, and Reduced motion reveals the panel instantly.

The panel also supports focusable **Copy** / **Export TSV** actions (after the status chips and rows, before Close), with `Ctrl+C` from any focus, pad A/accept and Left/Right ring navigation, and a focused-action hint. Copy records the full tree TSV in the clipboard (or reports the unavailable headless clipboard while keeping the exact text); Export writes deterministic TSV to `user://exports/research.tsv` through an atomic `.tmp` + rename with injectable directory and 1,024-row / 1 MiB bounds. Both always export every modeled node in the active deterministic order regardless of live search, status filter, or scroll position (Default keeps the exact age/cost/id order), with 14 columns (node id, name, age, status, status code, cost, prerequisites, unlocks, available/unlocked/age-locked/prerequisites-met/affordable flags, reason). Absent or non-finite fields render `—` plus localized reasons and never fabricate zeros; closed, empty, unavailable, oversized, or failed calls refuse without clobbering an existing file. Labels, columns, summary lines, statuses, live announcements, and a11y snapshot names/descriptions are EN/DE localized and bounded after pseudo expansion (`LOCALE_CHECK keys=5736 status=ok`). Headless contract (`scripts/smoke_research_export.sh`): `RESEARCH_EXPORT status=ok checks=94 copy=1 export=1 rows=1 escape=1 empty=1 bounds=1 focus=1 pad=1 filter=1 i18n=1 readonly=1` + `RESEARCH_EXPORT_SMOKE status=ok`.

The filter bar also carries a focusable **Sort** row (Default / Name / Status / Cost / Age chips plus an explicit localized `Order: <mode>` indicator). Sorting is session-only presentation state applied after the live search and status filters and before render/copy/export caps: Default preserves the exact age-grouped age/cost/id tree and Copy/Export text, while Name (localized case-insensitive), Status (Available, Completed, Age locked, Prerequisites missing, Not enough points), Cost (ascending), and Age (age rank/cost/id) render a flat cross-age list with deterministic id tie-breakers so equal keys never reorder arbitrarily. Copy/Export still cover the full modeled tree independent of search/status filters, ordered by the active sort mode; sort resets to Default on open and persists across refresh. Tab/Shift+Tab and Left/Right move the focus ring across Search, Clear, status chips, and sort chips (RTL-mirrored), Enter/Space/A or mouse/pad A applies the focused chip, typed keys stay isolated in Search, and Esc/B closes only the modal. Sort labels, chips, indicator, hints, and polite announcements are localized EN/DE under `base.ui.research.sort.*` with bounded pseudo-expanded a11y/live copy and no bridge/store/save mutation. Headless contract (`scripts/smoke_research_sort.sh`, two identical isolated runs): `RESEARCH_SORT status=ok checks=238 name=1 status=1 cost=1 age=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1` + `RESEARCH_SORT_SMOKE OK ...`.

Headless contract (`scripts/smoke_research_ui.sh`): `RESEARCH_UI status=ok checks=245 open=1 rows=14 nav=1 locked=1 confirm=1 cancel=1 unlock=1 spend=1 pad=1 readonly=1 i18n=1 restrict=1`. It drives the real world scene, panel, and bridge: all 14 rows and five statuses, keyboard/pad navigation and scroll clamps, Cancel-default confirmation and cancel-no-spend, exact 25-point spend and refresh on confirm, named refusals with unchanged checksums, the still-working `Y` shortcut, focused HUD button and chord, EN/DE and pseudo-expanded a11y bounds, Reduced-motion instant open, photo-mode hide/block, and unchanged placement/construction/population/economy/services/utilities checksums with no save file.

The scene smoke:

- opens the pool after the acceptance house is occupied;
- generates points for one day and checks `gained > 0` and points above the 50-point starting grant;
- checks the 14-node tree and Wood age;
- unlocks timber framing, checks the cost and completed count;
- rejects a duplicate with `already_unlocked`;
- rejects reinforced concrete with `age_locked`;
- saves, clears the pool, reloads, and checks points, completed nodes, and checksum;
- marker includes `research=ok`.

## 8. Tests

- `core_city::research`: 17 tests — default tree and ages, starting pool, generation, unlock/spend, duplicate/unknown, age/prerequisite gates, insufficient points, availability flags, JSON/checksum, duplicate node ids in map and array form, array input with canonical map output, invalid state, prerequisite closure and spend consistency, invalid/cyclic trees, invalid costs.
- `core_city::progression`: 6 tests including age id aliases.
- `core_structure`: 22 tests + 1 doctest, including minimum-age mapping.
- `godot_ext`: 142 tests, including research JSON roundtrip/old save, unknown completed nodes, and structure age helpers.
- Godot headless smoke (`scripts/smoke_research_ui.sh`): `RESEARCH_UI status=ok checks=245 open=1 rows=14 nav=1 locked=1 confirm=1 cancel=1 unlock=1 spend=1 pad=1 readonly=1 i18n=1 restrict=1` — 14-row age grouping, five statuses, keyboard/pad/scroll, Cancel-default confirmation, exact spend, named refusals, `Y` shortcut, EN/DE, pseudo a11y bounds, Reduced motion, photo-mode restriction, and unchanged checksums/save absence.
- Workspace: **1154 tests** (1149 unit/integration + 5 doctests, all passing). Verified on 2026-11-23 at master `a39a6bd`.

## 9. Limits

- Research generation is population plus covered school output; universities and libraries do not add output yet.
- The default tree is compiled in; runtime modded trees are not loaded.
- Only structural systems are gated by age; materials, props, and blueprint libraries are not.
- `Y` still chooses the cheapest available node; the modal panel is a flat age-grouped list with no branch graph, search, or queue.
- The tree has no repeatable, mutually exclusive, or hidden nodes.
- Research is global, not per settlement or district.
- Costs and the 0.05 rate are draft balance, not a tuned campaign curve.
- `research_tick` is a developer bridge API with an arbitrary simulated delta; the authoritative server tick does not drive it yet.
- Changing or removing a node id can make an older save fail validation because completed node ids must exist in the compiled tree.
- Legacy blueprints with no structure metadata bypass the structural age gate.
- The tree records unlocks but placement still consults only the population-derived age.

## 10. Next

1. 4.4: starter content and age-specific trades; civic school output and service tiers are in [[62 - Civic Services]].
2. Load a tree from a resource pack; add branch-graph/search UI beyond the flat age-grouped panel.
3. Gate materials and blueprint libraries by age, not only structure systems.
4. Add research policies and speed modifiers.
5. Feed research progress into the dashboard advisor and the 30-day runner.
