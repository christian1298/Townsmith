---
title: Dashboard and Advisor
project: Townsmith
status: active
updated: 2026-12-28
tags:
  - townsmith
  - phase-3
  - dashboard
  - advisor
  - ui
---

# 57 — Dashboard and Advisor

> [!info] What this note is
> Phase 3.8 adds a city dashboard and a deterministic advisor. The dashboard is an overlay over the world scene; its data sections are read-only except the compact policy editor (§5.3), the in-game district policy rate/funding editor (§5.3), the settlement tax cycle (§5.4), the settlement claim control (§5.5), the settlement transfer control (§5.6), the settlement release control (§5.7), the settlement rename overlay (§5.8), and the settlement membership controls (§5.9), which mutate bridge data through explicit keyboard controls. The advisor turns the derived city snapshot into ranked messages. Neither layer runs simulation or writes a save.

> [!note] Current local surface; production settlement UI is planned
> This dashboard remains the **current local** settlement surface: it reads and mutates the local `TownsmithCore` bridge and never speaks protocol v1. The production connected settlement surface — list/detail/membership/tax/ownership screens, permission-gated controls, gamepad focus, and localized empty/error states — is planned in [[85 - Connected Settlement Surface]] §7. That section is planning only; it does not replace this dashboard, and a local bridge success here is not a server-accepted settlement mutation.

## 1. Scope

In:

- a `city_advisor` bridge call that gathers one city snapshot and returns ranked advice;
- a pure `core_city::advisor` module with stable message codes, severity, title, detail, and named params;
- rules for food, water, power, jobs, vacancies, happiness, commute, roads, construction, debt, and bankruptcy;
- an **Advisor actions** section under the dashboard body that turns every current `city_advisor` message into a focusable keyboard/pad row with one deterministic context action for its code family: nearest relevant utility/industry/service/workplace/home/construction placement (lower placement id breaks an exact distance tie), an F1 dashboard row (Budget breakdown income or loan-service row), a read-only overlay (`utility_lines`, `service_overlay`, `demand_hints`, or the `F7` congestion `traffic_overlay`), or the land-value panel; a row with no concrete target stays focusable but is visibly disabled with `—` and activation is a no-op, never fabricating a target. Up/Down/Tab and the D-pad move focus, Enter/A activates, Esc/B dismisses/returns, Reduced motion snaps any camera focus, photo mode refuses actions, and every action changes only camera/panel/overlay view state (§5.14);
- a `City Dashboard` overlay with population, district, policies, work, wellbeing, services, treasury, industry, roads, and construction sections;
- a read-only **Next milestone** section inside the dashboard body (directly below the Population section) showing the current population, claimed count, and the next unclaimed population milestone in threshold order with its localized name, threshold, percent progress (clamped 0–100%), remaining residents, reward funds, a clear `Ready` state when reached, an all-claimed state, and `—` for absent/unloaded/empty payloads; it adds no bridge mutation, save field, checksum, or focus control (§5.13);
- an expandable monthly **Budget breakdown** under the dashboard body, rendered from the treasury ledger's own categories with signed amounts, ranked utility/service/loan contributors, a `—` fallback for categories with no monthly window, and EN/DE keyboard/pad rows (§5.11);
- a focusable **Loans & debt** section below Maintenance that lists each active loan's original amount, remaining principal, daily interest and payment, next payment, remaining term, projected total, and projected payoff day from the additive `economy_state().loans` rows, shows a localized empty state when no loan is active, and opens a Cancel-default inline confirmation before calling `economy_repay_loan(seed, index, amount)` once; refusals name the reason and change nothing, and it adds no save field or global chord (§5.14);
- a read-only **Zone mix** section inside the dashboard (below the body and above Budget breakdown) showing painted cell counts and percentages for residential, commercial, industrial, park, total zoned cells, and the home/work mix for the selected settlement or the city-wide total; each 4 m cell is attributed to the nearest containing settlement by its centre, the section labels the scope honestly, shows a named `No zoned cells yet` empty state with `—`, is EN/DE and pad-focusable with bounded a11y names, and its `zone_mix_state(seed)` bridge payload adds no save field or checksum (§5.12);
- a read-only **District budgets** section below Zone mix that groups the existing monthly ledger by named district policy (smallest containing id first), falls back to the owning settlement, and adds one explicit outside row when needed; each focusable expandable row shows placement/completed counts, painted-cell mix, resident/business/settlement tax, wages, building/utility/civic upkeep, service funding percent/mean, and net contribution, reconciles to `budget_breakdown(seed)` within floating-point tolerance, reads `—` with a reason when the treasury is closed or construction is unwindowable, has a named empty state, polite expansion announcements, and adds no save field or checksum (§5.12);
- a player-facing **Zone growth** section beside the budget breakdown that reports painted candidate cells, ready/blocked counts, and per-reason blockers from `zone_growth_readiness(seed)` and maps the first ready cell to a matching starter blueprint through the read-only `zone_growth_plan(seed)` query; its focusable **Grow next** action opens a Cancel-default inline confirmation and commits the exact previewed blueprint/cell/rotation through the normal authoritative placement, first-installment charge, construction-site, ledger, and save path, with localized refusal reasons, `—` empty state, EN/DE labels, bounded a11y names, Reduced-motion instant reveal, and photo-mode blocking; a focusable **Auto-grow** opt-in toggle (default Off, persisted per profile as `[gameplay] zone_auto_grow` with no save field/checksum) attempts one ready cell per full simulated game day through the same handler while the simulation runs, with bounded catch-up, polite announcement, HUD status line, and reset on pause/photo/load/new city (§5.12);

- a read-only **Zone growth** section beside the budget breakdown that reports painted candidate cells, ready/blocked counts, and per-reason blockers from `zone_growth_readiness(seed)` with `—` empty state, EN/DE labels, bounded a11y names, and the always-focusable **Auto-grow** toggle as its focus stop (§5.12);
- a read-only **Season & weather** section after Maintenance that shows the current season/day/progress and next-season countdown, weather type/intensity, exact construction-speed/heating-demand effect rows, and three expandable forecast rows from `weather_sim_state()` + `weather_sim_for_day()`; off/missing states show neutral rows naming the toggle or `—` with a reason, rows join the pad chain with the gold focus ring, EN/DE + bounded a11y, Reduced-motion instant, photo-mode hidden, and no store/save/clock/checksum mutation (§5.14);
- an expandable read-only **Happiness breakdown** section after **Budget breakdown** showing the overall resident-weighted happiness, top-driver summary, factor/count summary, and 18 focusable factor rows (five exact formula contributors plus thirteen diagnostic store readings) with value/status/impact, per-row detail (weight, remediation, advisor title), `—`/reason unavailable states, polite live-region announcements, and a world-dashboard focus chain Budget breakdown → Happiness breakdown → Maintenance (§5.14);
- a compact, focusable **Sections** quick-jump index at the top of the dashboard (below the title) that lists visible sections in real top-to-bottom order, jumps focus to the chosen section's first focusable control with Enter/A/Space (Up/Down wrap), omits hidden/absent panels and marks empty/not-focusable ones disabled with a localized reason, announces jumps/refusals politely, hides with photo mode, stays instant under Reduced motion, and adds no save field, checksum, or write (§5.15);
- a read-only **Service staffing** section below Maintenance (`godot/service_staffing_panel.gd`) built from `service_staffing_state(seed)` at the 0.5 s cadence: four focusable kind rows plus per-site lines with required/assigned staff, staffing status, service supply, and uncovered buildings; closed stores and missing workers state show `—` with reason, a populated shortage warns once per signature through the existing toast/history/prefs path, and photo mode/Reduced motion/pad focus follow the dashboard contract (§5.14);
- a read-only **City context** section on the selected-building details card (not the dashboard) that reuses `settlements()`/`settlement_at`, `district_policies_state()` smallest-id containment, and the cached `land_value_state()` row to show the owning settlement, containing district or `Outside`, stored effective policy summary for the building kind, and band/score/rent with `—` + reason for absent stores/values, live refresh, focusable gold-ring rows, polite reveal, EN/DE bounded pseudo a11y, Reduced-motion instant, photo hiding, and no store/save/checksum writes (`BUILDING_CONTEXT`; §5.14, docs/100 B-125);
- a District section that queries `district_summary` around the Mayor camera target or the selected building with a 256 m radius once per dashboard rebuild;
- a Settlements section that lists every founded settlement in stable ascending-id order with name, owner, centre, radius, and a selected marker; `PageUp` / `PageDown` cycle a leading "none" entry plus every settlement, and an explicit selection overrides the District, Policies, and `F7` heatmap centres until cleared; a selected record adds a detail block under the list with its identity, its D-033 ownership/member/role/revision/tax-rate read model, the same 256 m district metrics, the smallest-id containing policy, and the district's completed/construction-site counts; `Shift+T` cycles an owned settlement's tax rate through `settlement_set_tax` (0 → 5 → … → 100 → 0), while unowned records reject locally without a bridge call; `Shift+C` claims the selected unowned record as the local `Mayor` player through `settlement_claim`; `Shift+Y` transfers the selected owned record to the lowest registered local player that is not the current owner through `settlement_transfer`; `Shift+X` releases the selected owned record through `settlement_release` after a second confirming press; `Shift+R` opens a rename overlay for the selected owned record and commits through `settlement_rename`; `Shift+I` invites the next local player, `Shift+M` cycles the lowest non-owner role, and `Shift+Delete` removes the lowest non-owner member after a second confirming press through the bridge membership mutations;
- a Policies section that calls `district_policies_state` once per dashboard rebuild and reports the registered policy count plus the smallest-id policy whose inclusive XZ circle contains the same settlement/building/camera centre, with a compact keyboard editor for that policy (create default, remove, construction toggle, tax ±0.25, service funding ±0.25) through the existing bridge CRUD, plus a focusable **District policy rates** row / `Shift+D` modal that edits the same containing policy's residential/commercial/industrial zone tax rates and service funding percentage through `district_policy_set_zone_tax_rates` and `district_policy_set_service_funding` with live bridge projections, pending old → new values, and explicit Confirm/Cancel;
- an `F6` District focus toggle: camera focus by default, selection focus when a building is selected, with the selected placement's centre as the query centre and an F6 return action; an explicit settlement selection takes precedence over building focus;
- an `F7` district heatmap overlay that queries `district_heatmap` at 512 m / 32 m around the same focus, renders up to 1,024 pooled cells, and shows a localized status/legend line; `Shift+F7` cycles Population, Jobs, Happiness, Congestion, and Road access with a colorblind-safe, luminance-ordered ramp and metric-aware peak values; Congestion reads loaded road edges from `traffic_congestion` and draws one cell per edge midpoint through the same pool; Road access reads whole-city `road_access_state()` classification, draws building markers through the pooled heatmap MultiMesh plus a pooled road layer (neutral main vs red isolated segments), and reports Connected/No road/Isolated road counts with a first-issue location;
- `F1` toggles the dashboard; `Esc` closes it; entering Architect Mode closes it;
- a world-scene smoke that checks the advisor warning, dashboard text, district values and labels, the camera/selection focus toggle, settlement list/selection/precedence/fallback and the per-settlement detail block including the unowned membership line and the owned role-count/tax format, policy count/name/tax/funding/allowlist rendering, compact policy create/toggle/clamp/preserve/remove/reject behavior, localized advisor titles, and the heatmap grid/instance/teardown contract;
- markers `dashboard=ok`, `district_ui=ok`, `settlement_select=ok`, `settlement_detail=ok`, `policy_ui=ok`, `policy_edit=ok`, `district_select=ok`, `heatmap_ui=ok`, and `heatmap_modes=ok`, enforced by `scripts/smoke_world_scene.sh`, plus `ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` from `scripts/smoke_road_access.sh`.

Out:

- player-facing standalone district or per-settlement panels outside the dashboard (the dashboard has one read-only Settlements section that selects one record for the existing 256 m District, containing-policy, and heatmap queries and renders a detail block from those same reads; per-settlement budgets, rename/merge, and drill-down beyond that block remain later; the developer-only policy editor in §4.2 and read-only district overview in §4.3 are separate scenes, not dashboard panels);
- settlement creation or removal in the dashboard (D-033's core model, the server commands, and the bridge mutation API are implemented; the tax-rate cycle, unowned claim, transfer, release, rename, invite, role cycle, and remove are wired here); the Settlements section remains a selector plus a detail block that shows the D-033 owner id and one row per member with role/permissions; the separate `owner` string it also shows remains a display label;
- acknowledged, dismissed, or persisted notifications;
- charts, history, trend lines, or time-series;
- a new standalone dashboard window or dock; the read-only Next milestone row (§5.13) lives inside the existing dashboard body and adds five localized strings, the read-only Zone mix section (§5.12) lives inside the existing dashboard, the focus and settlement controls live inside the existing District and Settlements sections, and the Policies section adds eight read-only strings plus six compact-editor strings while the settlement section adds eighteen selector/detail strings plus three tax-control strings; developer-only debug text stays English;
- automated pause or policy changes outside the compact dashboard editor;
- per-citizen or per-household advice.

## 2. Model

`core_city::advisor` is a pure function over a plain snapshot:

```rust
pub struct AdvisorInput {
    pub population: u64,
    pub housing_capacity: u64,
    pub vacancies: u64,
    pub jobs: u64,
    pub employed: u64,
    pub unemployed: u64,
    pub happiness: f32,
    pub food: f32,
    pub water: f32,
    pub rest: f32,
    pub average_commute_m: f32,
    pub food_supply: Option<f32>,
    pub water_supply: Option<f32>,
    pub power_supply: Option<f32>,
    pub food_stock: f64,
    pub wood_stock: f64,
    pub balance: Option<f64>,
    pub daily_net: Option<f64>,
    pub debt: Option<f64>,
    pub bankrupt: bool,
    pub traffic_components: Option<usize>,
    pub traffic_nodes: Option<usize>,
    pub active_sites: usize,
    pub stalled_sites: usize,
    pub completed_buildings: usize,
}
```

`advise(&input)` returns at most `MAX_ADVISOR_MESSAGES` (12) messages. Messages sort by severity (critical, warning, info) and then by stable code, so repeated snapshots produce identical reports.

A missing service store is treated as zero supply when residents exist: no industry, water, or power is a real shortage, not an unknown. A closed road store is treated as zero road nodes.

## 3. Rules

| Code | Severity | Trigger |
|---|---|---|
| `city.bankrupt` | critical | treasury bankrupt |
| `city.food_shortage` | critical / warning | food supply below 25% / below 99% |
| `city.water_shortage` | critical / warning | water supply below 25% / below 99% |
| `city.power_shortage` | critical / warning | power supply below 25% / below 99% |
| `city.unemployment` | warning | unemployed residents and employment below 90% |
| `city.vacant_homes` | warning | vacant housing while residents exist |
| `city.unhappy` | critical / warning | happiness below 35% / below 55% |
| `city.long_commutes` | warning | average commute above 120 m |
| `city.budget_deficit` | warning | daily net below zero and not bankrupt |
| `city.debt` | info | outstanding loans |
| `city.traffic_disconnected` | warning | more than one road component |
| `city.no_roads` | warning | no road nodes while residents exist |
| `city.construction_stalled` | warning | at least one stalled site |
| `city.construction_active` | info | active sites and no stalled sites |
| `city.no_residents` | info | housing exists but nobody has moved in |
| `city.healthy` | info | no other messages, all services at least 99%, happiness at least 70%, non-negative daily net |
| `city.services_healthy` | info | no other messages, all services at least 99%, happiness at least 70%, no treasury |
| `city.quiet` | info | no other messages and no snapshot |

The advisor is intentionally conservative: one clear message per problem, with a suggested action in the detail. It does not propose a specific tax rate or building.

## 4. Bridge

`TownsmithCore.city_advisor(seed)`:

1. rejects a seed mismatch against the placement store;
2. reads the city ledger;
3. reads utility, industry, economy, traffic, and construction summaries;
4. builds `AdvisorInput` and calls `advise`;
5. returns `{ ok, seed, critical, warnings, infos, healthy, messages[] }`.

Each message is `{ code, severity, title, detail, params }`; `params` carries named values for localized details. The call is derived state: no save field, no checksum, and no change to placements, households, or the treasury. It may refresh the derived utility supply, as `utilities_state()` does. It takes each store lock separately and holds none while calling the next summary.

`TownsmithCore.district_summary(seed, center_x, center_z, radius_m)` returns the same derived metrics restricted to one circular district:

```text
ok, seed, center, radius_m, population, housing_capacity, vacancies,
households, jobs, employed, unemployed, happiness, food, water, rest,
average_commute_m, completed_buildings, construction_sites, checksum
```

It validates a non-negative seed, finite centre, and radius in `0..=1,000,000 m`; rejects placement/population seed mismatches; and takes the world -> construction -> population locks in that order. Only completed sites contribute to the completed metrics; incomplete sites in the radius are counted separately. It is read-only, has no save field, and does not change the city-wide advisor. The dashboard calls it once per rebuild with the Mayor camera target and a **256 m** radius (`DISTRICT_RADIUS_M`), then renders the result in the District section.

`TownsmithCore.district_heatmap(seed, center_x, center_z, radius_m, cell_m)` returns a dense row-major grid for the same query:

```text
ok, seed, cell_m, cols, rows, center, radius_m,
cells:[{x,z,population,housing_capacity,jobs,employed,happiness,food,water,rest}],
checksum
```

The grid is square (`cols == rows`), derived as `ceil(2 * radius_m / cell_m)`, bounded to **4,096 cells**; `cell_m` must be 4–256 m. Cell `x,z` is the cell centre in metres. Placements outside the circle are zeroed rather than omitted, so `cells.len() == cols * rows` always. Only completed sites contribute, households are attributed by home placement, and needs are resident-weighted per cell. Invalid arguments return `ok=false` (`invalid_seed`, `invalid_center`, `invalid_radius`, `invalid_cell_size`, `invalid_grid`, `seed_mismatch`). The call is read-only and adds no save field. The `F7` overlay reads it; see §5.1.

### 4.1 District policy registry (persisted data, placement gate, and treasury weights)

`core_city::policy` provides a `DistrictPolicyStore`; the bridge exposes CRUD over one optional in-memory registry. **This remains a data contract plus three narrow rules, with two UI consumers.** The §4.2 developer scene and the dashboard's Policies section (§5.3) are the only GDScript consumers of these methods. The dashboard calls `district_policies_state` once per rebuild and renders the containing policy; editing is explicit and only through the compact keys, which create, update, or remove the smallest-id containing policy through the same CRUD. Every update re-sends the full record read from the state call. Policy values reach exactly three consumers: the `world_place_blueprint` placement gate in [[42 - World Placement Bridge]], the treasury's home/workplace-weighted tax multipliers (D-030, Proposed), and the treasury's completed-site service-funding weight (D-031, Proposed). Utility upkeep and every other policy field stay inert, and the dashboard never saves or loads a registry. The registry is persisted: `world_save` writes it as an optional `policies` object and `world_load` restores it, while a world without a registry omits the object and keeps its previous JSON and checksums.

Placement enforcement: `world_place_blueprint` resolves the **smallest-id** containing policy with `policy_at` and denies with `policy_construction_disabled` when `construction_allowed` is `false` or `policy_blueprint_not_allowed` when a non-empty allowlist lacks the exact blueprint id. `world_validate_placement` runs the same shared check at the same point after the `.tsbp` request is validated, so the ghost preview and placement return identical codes and the `district policy <id> blocks placing blueprint <id> here` message; a preview that passes cannot fail later on policy. A missing registry, a foreign seed, or a point outside every circle is neutral. The preview stays read-only (no placement, charge, or checksum change). Utility and service placement and roads are not gated.

```text
TownsmithCore.district_policy_create(seed, name, center_x, center_z, radius_m,
    tax_multiplier, service_funding, construction_allowed, allowlist)
  -> { ok, seed, policy }

TownsmithCore.district_policy_update(seed, id, name, center_x, center_z, radius_m,
    tax_multiplier, service_funding, construction_allowed, allowlist)
  -> { ok, seed, policy }

TownsmithCore.district_policy_remove(seed, id)
  -> { ok, seed, id, count, checksum }

TownsmithCore.district_policies_state(seed)
  -> { ok, seed, count, policies:[policy], checksum }
```

A `policy` is `{ id, name, center:[x,z], radius_m, tax_multiplier, service_funding, construction_allowed, blueprint_allowlist:[id] }`, in ascending id order in `policies`. The allowlist is a `PackedStringArray`; the state array is a Godot array of dictionaries. Ids are assigned by the store and never change on update. The registry is created lazily by the first successful `create` for a seed. A failed first create removes the lazy registry again (no empty store is left behind), while a failed create on an open registry keeps it; failed updates leave the record untouched. `seed` must be non-negative. A registry opened for one seed rejects `create`, `update`, `remove`, and `state` with `seed_mismatch` instead of switching seeds. `update`/`remove` on a missing registry or id return `not_found`. `state` for a seed with no registry is not an error: it reports `count: 0`, an empty `policies` array, and checksum `0000000000000000`.

Validated bounds:

| Field | Bound |
|---|---|
| Policies | 4,096 per registry |
| `id` | 1…`i64::MAX - 1` |
| `center` | finite, each axis within ±1,000,000 m |
| `radius_m` | 16–4,096 m, inclusive |
| `tax_multiplier` | 0.25–4.0 |
| `service_funding` | 0–2.0 |
| `name` | 1–64 trimmed characters, no control characters |
| `blueprint_allowlist` | ≤256 namespaced ids, `^[a-z0-9_]+:[a-z0-9_./-]+$` |

Invalid input returns the core error code as `code` (for example `invalid_radius`, `invalid_tax_multiplier`, `invalid_name`, `invalid_allowlist_entry`, `too_many_allowlist_entries`, `full`, `id_exhausted`). The FNV-1a `checksum` covers the format version, seed, next id, and every policy field; it is a deterministic bridge value, not the world-save checksum. The core store validates v1 JSON on load (version, seed, `next_id`, map-key/record-id agreement, and every field) and rejects a registry loaded for a different world seed. Overlapping circles are allowed; `policy_at` returns the smallest containing id. The bridge does not expose a containment call, so the dashboard scans the state array in GDScript: it treats the circle as inclusive, skips non-finite centres and radii, and picks the smallest id when several policies contain the district centre. The construction switch and allowlist are enforced for blueprint placement ([[42 - World Placement Bridge]]); the treasury reads the tax and service-funding multipliers through `PolicyTaxWeights` and `PolicyServiceWeight` (D-030, D-031). Overlap priority beyond smallest-id remains open design work. `core_city::policy_effect` adds pure `effective_policy` / `effect_at` helpers (smallest-id, clamped bases, unrounded rates, empty allowlist = unrestricted); the bridge treasury uses `effect_at` for tax weights, while the dashboard does not call them.

Persistence: `world_save` appends the registry as `"policies": { format_version, seed, next_id, policies }` only when a registry is open, after validating it and its seed. A save without the object is byte-identical to a pre-policy save, and `world_load` then closes the registry (clearing any loaded one). `world_load` rejects a malformed or non-object document with `invalid_json`, a malformed or invalid `policies` member with `invalid_policies`, and a registry whose seed differs from `expected_seed` with `seed_mismatch`; `world_save` reports a foreign seed as `seed_mismatch`, an invalid registry as `invalid_policies`, and a serialization failure as `save_failed`. The world result adds `district_policies` (count) and `district_policy_checksum`, keeping every existing key; both read `0` / `0000000000000000` when no registry is open. The registry is committed to the live slot only after the save file is durable, and only after a complete load has passed every other validation.

### 4.2 Standalone policy editor (developer scene)

**Presets.** The standalone policy editor also offers Residential, Commercial, Industrial, and Balanced templates. They only fill the pending form (tax, funding percent, construction, zone rates); Save/Confirm still owns every write, a manual edit marks the form **Custom values**, and Cancel restores the pre-preset form. Headless contract: `POLICY_PRESETS status=ok checks=55 residential=1 commercial=1 industrial=1 balanced=1 custom=1 cancel=1 pad=1 i18n=1`.

**Saved named presets.** The same editor lists user-saved named presets stored per profile (`user://policy_presets.cfg` for `default`, `user://profiles/<id>/policy_presets.cfg` for a named profile; folder created lazily on first save, never on load). **Save preset** captures the current pending form values (centre, radius, tax, funding percentage, construction, allowlist, and pending zone rates) after sanitizing and validating the name: trimmed/collapsed whitespace, 1–32 printable characters, no control characters, unique case-insensitively, at most 16 entries; refusals use stable `empty_name`, `duplicate_name`, `invalid_name`, and `preset_limit` codes. Numeric fields clamp to the same bridge bounds on save and on reload from a hand-edited file; the versioned `[presets]` config never enters a world save or calls the bridge. **Apply preset** fills pending values only, marks the form as that saved named preset until a manual edit flips to **Custom values**, and Cancel restores the pre-apply form; Create/Save changes/Confirm rates remain the only write paths. **Delete preset** opens an inline confirmation focused on **Cancel**; Cancel/`Esc`/pad `B` leave the list and file unchanged, restore focus to **Delete preset**, and stay open, while Confirm deletes only that profile preset and persists the removal. Saved controls are keyboard/pad reachable in the focus ring, status/prompt announcements are polite live regions, EN/DE labels come from `world_i18n.gd` with no raw keys, a11y names/descriptions stay within 120 characters after pseudo expansion, and all reveals are instant with no Tween (Reduced motion adds no branch). Headless contract: `POLICY_PRESETS_SAVE status=ok checks=138 save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1` and `POLICY_PRESETS_SAVE_SMOKE OK` (`scripts/smoke_policy_presets_save.sh`; isolated temp `XDG_DATA_HOME` + `--profile policy_presets_save_smoke`).

`godot/policy_editor.tscn` (with `godot/policy_editor.gd`) is a developer-only `Control` scene that exercises the §4.1 CRUD over one `TownsmithCore` instance. It runs outside the world scene and the dashboard and is not reachable from either. It is a bridge/validation harness, not a player-facing panel.

- **Toolbar.** Seed field, `Apply seed (new session)`, `Refresh`, `New session`, and a state line (`Seed … · N policies · checksum …`), with an overlap count when any circles overlap. `New session` and `Apply seed` replace the `TownsmithCore` instance, so the bridge's optional registry is dropped with it; nothing is saved or loaded.
- **Policy list.** One row per policy in ascending id order from `district_policies_state`, showing id, name, centre, radius, tax, funding, construction, and allowlist count. Selecting a row loads it into the form. Overlap is reported with a display-only `overlaps #…` suffix; the bridge accepts overlapping circles, so this is a hint, not validation.
- **Form.** Name, centre X/Z, radius, tax multiplier, service funding, construction-allowed, and a comma-separated blueprint allowlist. `Create from fields` creates from the form; `Create default` fills a deterministic radius-64 policy at the next slot of a 160 m ring around the origin and creates it; `Save changes` replaces every mutable field of the selected id; `Remove id` removes by id. Ids are assigned by the store and are never edited.
- **Validation.** The SpinBoxes deliberately allow values below/above their nominal range (`allow_lesser`/`allow_greater`), so the bridge stays authoritative and its stable error codes are testable through the UI. Name and allowlist are free text.
- **Messages.** The footer shows `Create: ok`, `Save failed: invalid_radius (…)`, and similar results with the bridge code, colour-coded; a bridge error never aborts the tool or exits the scene. A failed update leaves the registry and checksum untouched.
- **Numbers and strings.** Display numbers use `WorldI18n.format_int`/`format_float` so the tool already follows the EN/DE number rules. Developer labels and console text stay English; policy names, ids, allowlist entries, and bridge error codes stay verbatim.

Run the editor:

```bash
"${GODOT:-godot}" --path godot res://policy_editor.tscn
```

Headless smoke:

```bash
GODOT=/path/to/godot ./scripts/smoke_policy_editor.sh
```

The script builds the debug extension if it is missing, imports once, runs `res://policy_editor.tscn -- --smoke` twice, and compares every `POLICY_EDITOR*` line between runs. The walkthrough is:

1. A blank-name create returns `empty_name`, leaves no lazy registry behind, and keeps the zero checksum.
2. It creates `Smoke Riverside` (id 1, radius 64 m) and `Smoke Harbour` (id 2, radius 32 m) with centres 96 m apart, so the circles overlap.
3. It checks list order, ids, row text, overlap flags, and a non-zero registry checksum.
4. It updates id 1 and asserts the name, centre, radius, tax, funding, construction flag, two-entry allowlist, unchanged id, and changed checksum.
5. An invalid radius update returns `invalid_radius` and leaves the record, count, and checksum unchanged.
6. It removes both policies, checks the remaining counts 1 and 0, and confirms a second remove of the same id returns `not_found`.
7. It checks the final empty list, cleared selection, `No policy selected`, the zero checksum after removal, and a repeated `district_policies_state` checksum.

Markers (seed 2026, current deterministic walkthrough):

```text
POLICY_EDITOR_STATE empty=0000000000000000 created=98f0522ba97228e4 updated=c7625bf2a3f16749 final=8cc529a07d1c924f
POLICY_EDITOR_REJECT code=invalid_radius count=2
POLICY_EDITOR_OVERLAP touching=yes apart=no
POLICY_EDITOR status=ok policies=0 checksum=8cc529a07d1c924f
POLICY_EDITOR_A11Y status=ok checks=40
POLICY_EDITOR_GAMEPAD status=ok checks=15
POLICY_EDITOR_SMOKE OK status=ok policies=0 checksum=8cc529a07d1c924f
```

The final checksum is the empty-registry checksum after the walkthrough (seed plus the next id), not the world-save checksum. The script requires the exact `POLICY_EDITOR status=ok policies=0 checksum=[0-9a-f]{16}` contract. The scene also exposes screen-reader names and bounded descriptions for the title, list, form fields, buttons, state, and message; list and form title are polite, errors assertive. `accessibility_snapshot()` mirrors the model, and the script requires `POLICY_EDITOR_A11Y status=ok checks=40
POLICY_EDITOR_GAMEPAD status=ok checks=15`. No bridge, policy, or checksum behavior changed.

Gamepad navigation is deterministic and read-only-mirroring: Up/Down steps policy selection in id order with wrap, Left/Right moves a 17-stop focus ring across the list, toolbar, form fields, and form actions, Accept activates the focused control (or re-reads the selected row), and Cancel releases pad focus. Live joypad events route through `_unhandled_input`; the headless smoke uses `gamepad_action()`/`gamepad_snapshot()`. The walk adds no bridge command and leaves the count/checksum unchanged; the script requires `POLICY_EDITOR_GAMEPAD status=ok checks=15`.

### 4.3 Standalone district overview (developer scene)

`godot/district_panel.tscn` (with `godot/district_panel.gd`) is a developer-only, **read-only** `Control` scene over the settlement and district data. It owns one `TownsmithCore` instance and only reads `settlements`, `district_summary` (fixed 256 m radius around each settlement centre), and `district_policies_state`. It runs outside the world scene and the dashboard and is not reachable from either. It cannot found, edit, or remove a settlement, create/update/remove a policy, save, or load; `--fixture` and `--smoke` populate the in-memory bridge through `settlement_found`/`district_policy_create` before the page settles into display, and the page's own controls never mutate the bridge. Ownership is a display label in the list; D-033's core model defines membership and permissions and the server enforces `build` on placement. The overview renders the bridge's read-only membership summary (owner id, member count, role counts, revision), but this scene cannot invite, remove, rename, transfer, or change a role.

- **Settlement list.** One row per settlement in ascending id from `settlements()`, showing id, name, owner, centre, and radius. Selecting a row (or `Previous`/`Next` in id order, wrapping) loads its overview. The panel defaults to the lowest id and never creates a store just by reading: an untouched session reports `open:false`, zero rows, and the empty text.
- **Membership.** The overview reads `owned`, `owner_id`, `members`, and `membership_revision` from `settlements()`. An unowned record shows `Unowned · revision N`; an owned record shows the owner id, member count, role counts in stable sorted order, and the revision. The panel does not resolve display names, edit membership, or apply permissions.
- **Overview.** The 256 m `district_summary` around the settlement centre (`DISTRICT_RADIUS_M`) shows population, housing capacity/vacancies/households, jobs/employed/unemployed, happiness, food/water/rest, average commute, and completed buildings/construction sites. It is derived state, never applied.
- **Containing policy.** It scans `district_policies_state` for the smallest-id policy whose inclusive circle contains the settlement centre (the bridge has no containment call), matching `DistrictPolicyStore::policy_at`. Settlement 2 in the fixture sits outside both fixture circles and reports `No containing policy`.
- **States.** A failed read is displayed in the footer and summary with the bridge code instead of a `push_error` or a retry. A foreign seed is the same read-only `seed_mismatch` path for both the district and the policy state, and the next refresh recovers. Empty and unavailable states never abort the scene.
- **Digest.** The toolbar prints `Seed … · N settlements · selected … · policy … · checksum …`. The 8-hex panel digest is presentation-only FNV-1a over the seed, settlement checksum, selected id, district checksum, and containing policy id; it never enters saves, networking, or simulation.
- **Numbers and strings.** Display numbers use `WorldI18n.format_int`/`format_float`; developer labels and console text stay English. Settlement names, owners, bridge error codes, and policy ids stay verbatim.
- **Accessibility.** Every visible block has an `accessibility_name` and a bounded `accessibility_description`; list, selection, empty state, and status are live regions (polite for reads, assertive for errors). `accessibility_snapshot()` mirrors the model, and `DISTRICT_PANEL_A11Y status=ok checks=8` is printed by the smoke.
- **Gamepad.** Up/Down step the settlement list in id order with wrap, Left/Right focus the Previous/Next paging buttons, Accept presses the focused control (or re-reads the selected row), and Cancel releases pad focus. Every branch is read-only; `DISTRICT_PANEL_GAMEPAD status=ok checks=9` pins the walk and the unchanged bridge checksums.

Run:

```bash
"${GODOT:-godot}" --path godot res://district_panel.tscn
"${GODOT:-godot}" --path godot res://district_panel.tscn -- --fixture
```

Headless smoke:

```bash
GODOT=/path/to/godot ./scripts/smoke_district_panel.sh
```

The script builds the debug extension, imports once with a single retry, runs `--smoke` twice, requires the same `DISTRICT_PANEL*` lines and panel checksum from both runs, then runs `--empty` and requires its marker. The walkthrough:

1. A fresh session starts with the settlement layer closed, zero rows, no selection, no district query, and the empty label visible.
2. A blank settlement name returns `empty_name` and leaves no store behind.
3. It founds `Smoke Alpha` (id 1, radius 512 m at 0,0) and `Smoke Beta` (id 2, radius 256 m at 1,024,0), then creates `Smoke Core` (300 m) and `Smoke Outer` (400 m) around the origin, both containing settlement 1's centre.
4. Selecting id 1 returns an `ok` 256 m district with population 0, a 16-hex district checksum, and containing policy id 1 (smallest id, not id 2).
5. Selecting id 2 still returns an `ok` district but no containing policy, because it is 1,024 m from both circles.
6. `Next`/`Previous` step and wrap in id order.
7. A foreign seed makes both the district and the policy state unavailable (`seed_mismatch`) without a `push_error`; restoring the seed and refreshing recovers id 1's district and policy.
8. Repeated refreshes keep the panel digest and both bridge checksums stable.

Markers (seed 2026, current deterministic walkthrough):

```text
DISTRICT_PANEL_STATE seed=2026 settlements=2 policies=2 selected=1 centre=(0,0) district=8df352d4f9fa3add policy=1 reject=empty_name unavailable=seed_mismatch
DISTRICT_PANEL status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
DISTRICT_PANEL status=ok settlements=0 selected=none population=0 policy=none checksum=c85a90eb
DISTRICT_PANEL_SMOKE OK status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
```

The panel digest is not the settlement, district, or policy checksum; the district checksum is the derived `district_summary` value and the empty marker is the zero-data digest. The script requires `settlements=2 selected=1 population=0 policy=1` for `--smoke` and `settlements=0 selected=none population=0 policy=none` for `--empty`, each with an 8-hex checksum.

## 5. Dashboard

`F1` toggles a right-side panel. It shows:

```text
Population   2 residents / 2 housing (0 vacant)
Next milestone 2 residents · 0 / 6 claimed
             First hundred residents · 100 residents · 2% · 98 to go · +500 funds
District     Settlement focus: Settlement 1
             2 residents · 2 housing (0 vacant)
             2 jobs · 2 employed
             happiness 100% · food 100% · water 100% · rest 100% · commute 0 m
             Within 256 m of the settlement centre · completed buildings only
Settlements  1 founded · selected: Settlement 1
             ▸ 1. Settlement 1 · player · centre 169, 125 · radius 64 m · selected
             PageUp / PageDown: cycle settlements, including none
             Settlement detail
             Settlement 1 · owner player · id 1 · centre 169, 125 · radius 64 m
             Within 256 m · 2 residents · 2 housing (0 vacant)
             2 jobs · 2 employed · 0 unemployed
             happiness 100% · food 100% · water 100% · rest 100% · commute 0 m
             completed buildings 1 · construction sites 0
             Policy at the centre: Old Town · tax ×1.25 · funding 1.10
             construction allowed
             allowlist: 1
Policies     1 registered
             Old Town · tax ×1.25 · funding 1.10
             construction allowed
             allowlist: 1
Jobs         2 (2 employed, 0 unemployed)
Happiness    100% · commute 0 m
Needs        food 100% · water 100% · rest 100%
Treasury     99,979 balance · -21/day · debt 0
Utilities    water 100% · power 100% · food 100%
Civic        school 100% · clinic 100% · fire 100% · police 100%
Roads        2 nodes · 1 edges · 1 components
Construction 0 active · 0 stalled

Advisor
▲ The city is running a deficit — Raise taxes, borrow deliberately, or wait...
```

The District section is local, not city-wide: by default it uses the Mayor camera target as the centre (`_district_center_xz`) and the fixed `DISTRICT_RADIUS_M` of 256 m. With a building selected, `F6` switches the section to **Selection focus**: the centre becomes that placement's `center` XZ, a localized `District focus: selected building` lineage line is added, the radius hint names the selected building, and `F6: back to camera focus` is shown. A second `F6` returns to camera focus. `F6` with nothing selected does not switch focus; it only shows the existing localized select-a-building hint. Clearing the selection (a right-click miss, load, or clear placements) resets the focus to the camera, and a missing or malformed placement also falls back to the camera instead of querying a stale centre. `Esc` is deliberately unchanged: it keeps its existing precedence (stop follow, close the citizen panel, close the dashboard, cancel lot/road mode, clear the modal) and never toggles District focus. It shows resident count, housing capacity and vacancies, jobs and employed residents, population-weighted happiness and food/water/rest needs, and average commute. Counts use `WorldI18n.format_int`; percentages and metres use `format_float`. An empty district renders `—` for happiness and needs instead of a misleading `0%`. When `district_summary` returns `ok=false` (invalid radius, seed mismatch, or a missing store) the section shows the localized `base.ui.dashboard.body.district_unavailable` line plus the focus action when a building is selected; the UI does not log or retry, so a bad query cannot spam the error stream on every 2 Hz refresh.

Colors: critical red, warning amber, info green. `Esc` closes the panel before other modes; entering Architect Mode closes it. While the panel is visible, `_process` drives a refresh accumulator and rebuilds the panel at most every `0.5` s (2 Hz); opening still refreshes immediately, and closing resets the accumulator so a reopen is never stale. This keeps a world HUD update from triggering the full snapshot plus advisor while the panel is visible. A closed dashboard adds no snapshot cost. The advisor is still computed on demand by `city_advisor` on each refresh and is not cached, so dashboard advice can trail the HUD by up to about `0.5` s.

The **Settlements** section is a selector over `settlements()`, rendered directly after the District section, plus a detail block for the selected record and eight write controls: tax (§5.4), claim (§5.5), transfer (§5.6), release (§5.7), rename (§5.8), invite/role-cycle/remove (§5.9). It is not a separate panel and never creates, removes, or saves a settlement. See §5.2 for the list, detail block, keys, precedence, and fallback rules.

The **Policies** section follows the same centre as the District query (`_district_center_xz`: explicit settlement, then selected placement under `F6`, then camera target). `_update_dashboard` calls `district_policies_state(SEED)` exactly once per rebuild and passes the state to `_policies_section`. With no registry the bridge reports `ok=true`, `count=0`, and checksum `0000000000000000`; the section renders the localized count and the no-policy line. When `ok=false` (for example a seed mismatch) it renders the localized `base.ui.dashboard.body.policies_unavailable` line and does not log or retry. Otherwise it scans the returned array for the smallest-id policy whose **inclusive** XZ circle contains the centre (the bridge has no containment call; non-finite centres and radii are skipped), then shows the name, tax multiplier, service funding, construction allowed/blocked, and allowlist count (`—` when the allowlist is empty). The district context stays 256 m for population and jobs; policy containment uses each policy's own radius, so a policy entirely inside that district can be shown or omitted independently of the district counts. **Editing is explicit and keyboard-driven (§5.3):** the keys create, remove, and step the same containing record through `district_policy_create/update/remove`, and every update re-sends the full record from `district_policies_state`, so name, centre, radius, and allowlist stay unchanged unless the action says so. All fourteen policy strings are keyed in EN/DE; policy names, ids, and allowlist entries stay verbatim. Overlap priority beyond smallest-id and every policy effect beyond the placement gate and the treasury's weights remain out of scope. The treasury applies the home/workplace tax weight (D-030) and the completed-site service-funding weight (D-031); the dashboard itself does not compute either. The construction switch and allowlist are enforced by `world_place_blueprint` and `world_validate_placement` previews (see [[42 - World Placement Bridge]]); the dashboard only edits the stored switch.

### 5.1 District heatmap overlay (`F7`)

`F7` toggles a read-only in-world heatmap. It is independent of the dashboard: it does not open, close, or rebuild the panel, and the dashboard District section is unchanged.

**Metric modes.** `Shift+F7` cycles the displayed metric in the order **Population → Jobs → Happiness → Congestion → Road access**. Population and jobs are counted per cell; happiness is resident-weighted and shown as a percentage; congestion is the road graph's `load / capacity` ratio and is shown as a percentage of the fixed 1,000-trip daily edge capacity; road access is a read-only categorical building/road classification described below. The query radius/cell size stay fixed for the four numeric/heat modes, and each mode uses its own normalisation and rebuild key, so switching never reuses the previous mode's colours. The legend reports the active metric, the `Low → High` direction, and the peak for numeric modes. The smokes check all five modes, distinct rebuild keys, EN/DE labels, and teardown. A standalone pad **LB** tap toggles the overlay and **RB** cycles the metric; a shoulder held with a D-pad press remains the camera-preset chord.

**Road access mode.** The fifth mode reads whole-city `road_access_state(SEED)` (core `road_access::classify_road_access`). Completed/placed buildings are classified with the same frontage rule as lots, zone growth, and tourism — `RoadStore::frontage_roads(Placement::frontage_bounds, LOT_ROAD_GAP_M)` — against structural `RoadGraph` components. **Connected** (green marker) has frontage on the main component (most nodes; ties resolve to the smallest node), **No road** (red marker) has no corridor within the standard gap, and **Isolated road** (magenta marker) has frontage only on detached components. Main roads draw neutral grey, isolated road segments draw red in a second pool under `DistrictHeatmap`; both building markers and road segments are bounded at `HEATMAP_MAX_CELLS = 1,024` instances with deterministic ascending-id order. A missing road store is honest: every building reads No road (`Road access: — (no buildings placed)` when empty), never `unavailable`. A building on both main and detached frontage counts as Connected. The HUD shows the specialized status line, metric line, counts (`Connected … · No road … · Isolated road … · total …`), road counts, color legend, a `First issue: #{id} {kind} at ({x}, {z})` representative hint, and a polite <=120-character live a11y legend (clipped after pseudo expansion). Photo mode hides the layer/legend and restores them on exit; the layer is static under Reduced motion; opening, refreshing on the 0.5 s cadence, cycling, or closing changes no placement/road/construction/economy/population/traffic checksum or save. Rows are capped at 2,048 roads / 4,096 buildings with counts covering the whole store; classification is geometric and includes buildings under construction. Smoke: `ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_road_access.sh`; [[100 - Manual Test Checklist]] B-117).


- **Query:** Population, Jobs, and Happiness use `district_heatmap(SEED, center.x, center.z, 512.0, 32.0)`, where the centre is `_heatmap_center_xz()`: the explicitly selected settlement first, then `_materialization_center()` (the selected building or the Mayor camera target). `ceil(1024 / 32) = 32`, so the grid is 32 × 32 = **1,024 cells**, exactly the renderer cap. Congestion uses `traffic_congestion(SEED, center.x, center.z, 512.0, 256)` at the same centre and turns each returned `road_edges[]` record into one cell at the edge midpoint with `value = load / capacity`; congestion v0 routes one Dijkstra per flow, so the overlay caps the deterministic household-id sample at 256 to protect the 2 Hz cadence. Road access uses `road_access_state(SEED)` whole-city (no radius/cell grid); the graph and classification calls are derived and add no save field.
- **Refresh:** opening queries immediately; while visible `_process` refreshes on a `0.5 s` accumulator and marks the HUD dirty so the peak/cell text follows the cadence. Closing frees the pooled node and clears the height/state caches.
- **Render:** one `DistrictHeatmap` root owns one `MultiMeshInstance3D` with a flat `BoxMesh` (`31 m × 0.05 m × 31 m`). The pool grows `instance_count` once and uses `visible_instance_count` for the current nonzero cells, so panning reuses the same buffer. `use_colors` and an unshaded, translucent, vertex-color material tint each cell. In Road access mode the same pool swaps its mesh size to `3.6 m × 0.10 m × 3.6 m` building markers and a lazily created second pooled `MultiMeshInstance3D` (`RoadAccessRoadPool`) under the same root draws slender road boxes scaled to each segment's length/width; both reuse the `HEATMAP_MAX_CELLS` cap and terrain-height cache. Leaving Road access or closing the overlay frees the road pool; closing restores the root to zero children.
- **Cells:** Population, Jobs, and Happiness instance only cells with a positive value; zero cells stay hidden. Congestion instances one cell per loaded edge in range, so an unloaded road never gets a fabricated value. Cells whose sampled `world_height_at` is negative are skipped. Each visible cell sits at `ground + 0.15 m`.
- **Colors:** `metric / peak` interpolates the six-stop colorblind-safe ramp (dark purple → blue → teal → green → yellow) at alpha 0.62–0.74, so the peak cell is the brightest cell rather than the "reddest" and terrain/buildings remain readable. See the Colorblind-safe ramp note below for the stop values and rationale.
- **Bounds:** the pool is capped at `HEATMAP_MAX_CELLS = 1024` instances. The ground cache is keyed by rounded cell centre, capped at 2 × 1,024 entries, and invalidated by `terrain_delta_checksum` so terrain edits cannot leave stale heights.
- **Metrics:** `F7` opens on Population; `Shift+F7` cycles Population → Jobs → Happiness → Congestion → Road access. The four numeric modes normalise by their own positive peak and use the same luminance-ordered ramp; Road access is categorical and uses fixed class colors (green Connected, red No road, magenta Isolated road, grey main roads, red isolated roads) instead of a peak. Happiness and congestion are shown as percentages; population and jobs use integer counts. Congestion's peak is the highest visible edge `load / capacity`, so it matches the brightest rendered cell even when a busier road lies outside the query. Road access reports `—` for its peak/empty state and names the counts instead. The rebuild key includes the metric, so switching modes redraws the bounded pool without leaking instances. Hiding the overlay keeps the chosen metric for the next open.
- **HUD:** one localized status line is always present: `District heatmap: on/off · {cells} cells · peak {peak}` (`cells` is the number of rendered, nonzero cells), plus a metric line such as `Metric: Population · peak 2 · Shift+F7`. When on, a legend line names the active metric and the `Low → High` ramp direction plus the `512 m / 32 m` query, e.g. `Population · Low → High · dark purple to bright yellow · 512 m radius · 32 m cells`. With no data in range the localized empty line replaces the legend detail; a bridge error shows the localized `unavailable` line with its code. Congestion reports `no_roads` when no road store is open and the empty line when the graph has no assigned-worker load. Road access shows its own `Road access: on/off · {buildings} buildings · {roads} roads` status, the metric line with `—`, a `Connected {connected} · No road {no_road} · Isolated road {isolated} · total {total}` count line, `Roads: {main} main · {isolated} isolated`, the fixed-color legend, the honest `No roads yet — every building has no road` line when the store is missing, and `First issue: #{id} {kind} at ({x}, {z})`. The empty city shows `Road access: — (no buildings placed)`. The same legend is mirrored into a zero-alpha polite live region clipped to 120 characters (EN/DE, checked after pseudo expansion).

> [!note] Colorblind-safe ramp
> The overlay interpolates six viridis-like stops: dark purple `#440154` → blue `#414487` → teal `#2A788E` → green `#22A884` → green-yellow `#7AD151` → yellow `#FDE725`. sRGB luminance (`0.2126 R + 0.7152 G + 0.0722 B`) rises monotonically from `0.08` at the low stop to `0.87` at the peak stop, so value order survives red-green deficiency, blue-yellow deficiency, and monochrome viewing; no reading depends on a red/green hue pair. Alpha rises `0.62 → 0.74` (below `0.75`) so terrain and buildings stay visible. The legend spells out the direction and the active metric instead of assuming the player can separate hues: `Population · Low → High · dark purple to bright yellow · 512 m radius · 32 m cells` (EN) and `Bevölkerung · Niedrig → Hoch · dunkles Violett bis helles Gelb · 512 m Radius · 32 m Zellen` (DE). The smoke asserts at least five stops, distinct endpoints and adjacent stops, the alpha window, non-decreasing luminance over 17 samples across `0..1`, and both localized legend labels; it prints `HEATMAP_RAMP ... status=ok` and folds the result into `heatmap_modes=ok`.

### 5.2 Selectable settlements

> [!warning] Five write controls today
> The Settlements section cannot create or remove a settlement. `Shift+T` cycles the selected owned record's tax rate through `settlement_set_tax`; `Shift+C` claims the selected unowned record for the local `Mayor` player through `settlement_claim`; `Shift+Y` transfers the selected owned record to a deterministic local recipient through `settlement_transfer`; `Shift+X` releases the selected owned record after a second confirming press through `settlement_release`; `Shift+R` opens a rename overlay for the selected owned record and commits through `settlement_rename`; `Shift+I` invites the next local player as member; `Shift+M` cycles the lowest non-owner role; `Shift+Delete` removes the lowest non-owner member after a second press; everything else is read-only. The `owner` string it lists is a display label; the detail block separately shows the D-033 owner id, one row per member with role/permissions, member count, and membership revision. D-033 defines membership, `build`/`manage`/`tax`/`members`, claims, and transfer; the server enforces `build` on placement and the settlement protocol covers found/list/at/claim/rename/transfer/set-tax/release plus membership edits, and the bridge exposes both read and mutation APIs.

The dashboard **Settlements** section is a read-only selector over the bridge's `settlements()` list. Rows are ordered by ascending settlement id (the stable selector) and show id, name, owner, centre, and radius; the selected row is bold, prefixed with `▸`, and ends with the localized `selected`. The section also shows the founded count and the selected name, or localized none/unavailable lines. It never creates, renames, removes, or saves a settlement, and it adds no save field or bridge call beyond the existing `settlements()` read.

`PageUp` / `PageDown` cycle a `none, id1, id2, ...` list in id order and wrap; the keys work only while the dashboard is visible. The leading `none` entry is how the explicit override is cleared. There is no click selection because the dashboard body is a `RichTextLabel`, not a clickable list.

Selection precedence, highest first:

1. **Explicit settlement selection** (dashboard Settlements section).
2. **`F6` building focus** (selection focus) when no settlement is selected.
3. **Mayor camera target**.

The selected settlement drives `_district_center_xz()`, so the 256 m `district_summary` and the smallest-id containing-policy scan use its centre. `F6` still toggles building focus, but while a settlement is selected the district and policy centres stay on the settlement, the localized `Settlement focus: {name}` lineage replaces the building-focus lineage, and the `F6` action line is suppressed. Clearing the settlement restores the previous building/camera focus. `F7`, when visible, uses `_heatmap_center_xz()`: settlement centre first, then the selected building, then the camera; the `512 m / 32 m` query is unchanged. Selecting or clearing a settlement refreshes an open dashboard and an open heatmap immediately.

Selection is runtime UI state, not a save field. It survives dashboard rebuilds (2 Hz) and `F6` while the id exists. After a world load, `_rebuild_settlements` revalidates the id: a settlement that was removed, or a foreign or malformed id, clears to no settlement and the query falls back to `F6`/camera without a stale centre. `Shift+N` (clear settlements) also clears the selection.

**Detail block.** While a settlement is selected, the Settlements section appends a read-only block below the list and the `PageUp`/`PageDown` hint. It uses only the payloads the dashboard already queried this rebuild, so it adds no bridge call, payload field, save field, or checksum:

| Line | Source |
|---|---|
| `Settlement detail` + name/owner/id/centre/radius | the selected `settlements()` record |
| `Members — · revision N` (unowned) or `Owner #id · N members · revision N · role count ... · tax N%` (owned) | the same record's D-033 membership read model: `owned`, `owner_id`, `members`, `membership_revision`, `tax_rate`; role counts are sorted by role name |
| `Within 256 m · residents · housing · vacant` | the dashboard's `district_summary(SEED, settlement centre, 256)` |
| jobs · employed · unemployed | same district payload |
| happiness · food/water/rest · commute | same district payload; `—` for happiness/needs when population is 0 |
| completed buildings · construction sites | same district payload (`completed_buildings`, `construction_sites`) |
| policy name · tax · funding, construction allowed/blocked, allowlist count | the smallest-id policy whose inclusive circle contains the settlement centre, scanned from `district_policies_state` |

The block is presentation only: it never creates or removes a settlement or policy; the separate membership controls above change membership, roles, and permissions, while the block itself only renders them. It does not compute a per-settlement budget or simulation state; the only tax computation is the read-only D-039 projection line. The separate `Shift+T` control changes only the stored tax rate; `Shift+C` changes only ownership of an unowned record; `Shift+Y` changes only ownership of an owned record; `Shift+X` clears ownership and members only after the second press; `Shift+R` changes only the stored name. Neither collects revenue; the projection is a read-only D-039 preview and changes none of the detail block's stored values. The district counts are the same values the District section shows while the settlement is selected, repeated inside the settlement section for a single-record read. An empty population renders `—` for happiness and needs rather than a fake `0%`; the completed-buildings line is omitted if a payload ever lacks `completed_buildings`/`construction_sites`, rather than inventing a zero.

Clearing rules:

- `none`, a removed id, or a malformed/foreign id clears the selection through `_validate_settlement_selection`, so the block is not rendered at all and the section falls back to the list/none text.
- `district_summary` `ok=false` (invalid centre/radius or a foreign-seed `seed_mismatch`) keeps only the identity line and shows the existing localized `base.ui.dashboard.body.district_unavailable`; no district number survives.
- A `district_policies_state` `ok=false` keeps the identity and district lines and shows the existing localized `policies_unavailable` for the policy line only.
- A payload whose `center` does not match the selected settlement centre (malformed or stale state) is treated as unavailable, so values never render under the wrong header.
- Repeating the same selection rebuilds the identical block; the smoke compares the full dashboard text after a `none` → same-id cycle.

All seven new strings are keyed in EN/DE under `base.ui.dashboard.body.*`: detail title, identity, district, jobs, buildings, containing policy, and no-containing-policy. The world table floor is now **333** keys. The membership summary is one compact read-only status line built from the selected record: unowned records show `Members — · revision N`; owned records show the owner id, member count, role counts in stable sorted role-name order, the revision, and the data-only tax rate. It adds no member list, role, or permission control.

All ten selector strings are keyed in EN/DE: section title, founded count, none/unavailable, row, selected row, focus line, focus hint, and the `PageUp`/`PageDown` hint. Settlement names, owners, ids, and centres stay verbatim.


The Settlements section also exposes screen-reader proxies for the list, selected detail, and settlement status/error. List and detail are polite; errors are assertive. `accessibility_snapshot()` is scoped to those three, and the world-scene smoke requires `DASHBOARD_SETTLEMENT_A11Y status=ok checks=10`. Visible dashboard text and checksums are unchanged.

### 5.3 Compact dashboard policy editing

The dashboard edits only the **smallest-id policy whose inclusive XZ circle contains the district centre** (`_district_center_xz`: explicit settlement, then `F6` selected building, then the camera). There is no policy list selection; the read-only portion of the section already names the target. The keys work only while the dashboard is visible in Mayor Mode, so they do not collide with the existing world, camera, or dashboard bindings.

| Key | Action | Bridge call |
|---|---|---|
| `P` | create a default policy at the centre | `district_policy_create` |
| `Shift+P` | remove the containing policy | `district_policy_remove` |
| `J` | toggle `construction_allowed` | `district_policy_update` |
| `[` / `]` | `tax_multiplier` ∓/± 0.25, clamped 0.25–4.0 | `district_policy_update` |
| `,` / `.` | `service_funding` ∓/± 0.25, clamped 0–2.0 | `district_policy_update` |

The default create is deterministic: radius 64 m, tax 1.0, funding 1.0, construction allowed, empty allowlist, and the name `District {n}` for `n` = live policy count + 1. The bridge assigns the id, so a fresh registry creates id 1. `P` at a centre already covered by an older smaller-id policy creates a second record but leaves editing on the smaller id; overlapping circles are legal.

Every update rebuilds the full request from the state record: `name`, `center`, `radius_m`, and `blueprint_allowlist` are copied unchanged unless the action names them (no compact action changes them), and a missing or mistyped field rejects locally as `invalid_record` instead of inventing a value. Numeric steps snap to 0.01 after the 0.25 step; a step that clamps back to the current value sends nothing. A failed call shows the localized `base.ui.policies.failed` line with the bridge `error_code` and leaves the registry, the containing record, the dashboard text, and the world/population/construction checksums unchanged; the smoke exercises this with a foreign-seed `district_policy_update`. A successful call shows a localized created/updated/removed line and refreshes the dashboard immediately.

The footer adds the localized `base.ui.dashboard.policy_hint` line: `P create · Shift+P remove · J build · [ ] tax · , . funding · Shift+D rates`. The dashboard policy strings are keyed in EN/DE under `base.ui.policies.*`, `base.ui.district_policy.*`, and `base.ui.dashboard.policy_hint`; the world table floor is **2272** keys. The standalone §4.2 editor remains the full form for name, centre, radius, allowlist, and direct validation testing.

#### In-game zone tax rate and service funding editor

The dashboard appends a focusable **District policy rates** row (`dashboard_policy_button`) below the dashboard body. The row shows the containing policy's current residential/commercial/industrial zone rates (default neutral `100%`, clamped `50–150%`) and service funding percentage (`service_funding_percent`, `50–150%`), or the localized no-policy / unavailable line. `Enter`/pad `A` on the row or `Shift+D` while the dashboard is visible opens the focused modal (`godot/district_policy_panel.gd`). The modal edits the same smallest-id containing policy for the current district centre (explicit settlement selection, else `F6` building focus, else camera target).

Editing rules:

- Four focusable rows: Residential rate, Commercial rate, Industrial rate, and Service funding. Their pending values start from the stored record; an out-of-band legacy funding value starts clamped so Confirm can normalise it.
- Keyboard `Up`/`Down` or `Tab`/`Shift+Tab`, and pad D-pad up/down, move through the four rows, Confirm (only when changed), and Cancel, with a gold focus ring and wrap. Keyboard `Left`/`Right` and pad D-pad left/right step the focused value by 5 within `50–150%`. Stepping past a bound leaves the bound in place and shows a localized clamp reason naming the row and `50–150%`.
- A changed row shows `old% → new%`; unchanged rows show `value%`. `Confirm` is disabled until at least one value differs from the stored record; `Cancel` is always reachable. `Enter`/Space or pad `A` activates the focused Confirm/Cancel; `Esc`/pad `B` or Cancel discards pending edits and closes; reduced-motion reveals the panel instantly.
- Live projections are read-only bridge calls: `district_policy_zone_projection(seed, id, res, com, ind, 1000, 500)` supplies the monthly tax-income line (the same fixed reference base as the standalone editor), and `district_policy_service_funding_projection(seed, id, funding_percent, base_per_day)` supplies the civic-upkeep line. `base_per_day` comes from the existing `budget_breakdown(seed)` `service_funding` line divided by its month days; a closed or unavailable breakdown shows the unavailable line instead of a fabricated base.
- Previewing never writes a store or save. The modal reads no live mutation path except Confirm: Confirm sends only changed values through `district_policy_set_zone_tax_rates` and/or `district_policy_set_service_funding`; an unchanged request returns `unchanged` with no bridge call. A failure keeps the panel open, shows the localized error code, and rolls back an earlier rate setter if the funding setter fails. Success refreshes the dashboard row/sections and closes with focus back on the dashboard row.
- Neutral policies remain neutral: leaving every value at `100%` and confirming writes nothing, keeps byte-identical saves, and omits `zone_rates` from the policy JSON. Changed rates/funding persist through `world_save` / `world_load`. The panel is closed and added to the photo-mode hidden HUD list.
- Every label is keyed in EN/DE under `base.ui.district_policy.*`; no raw key or `!base.ui.` fallback appears. Screen-reader names/descriptions are capped at 92 raw characters so the 130% pseudo-locale expansion stays within 120 characters. The live region is polite.
- Headless contract: `DISTRICT_POLICY_UI status=ok checks=68 res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1` via `scripts/smoke_district_policy_ui.sh` (two identical runs, temp `XDG_DATA_HOME`, EN/DE table check). The world-scene smoke remains unchanged and green.

### 5.4 Settlement tax control (`Shift+T`)

`Shift+T` cycles the selected settlement's stored `tax_rate` by 5 percentage points: `0 → 5 → 10 → … → 100 → 0`. It works only while the dashboard is visible, a settlement is selected, and the record is owned. Plain `T` stays the policy-tax control, so the existing binding is unchanged.

The detail block also shows a read-only projected local multiplier using the pure D-039 helper: `Projected local multiplier: x1.05 (preview, D-039 accepted)`. It is a display-only preview of the proposed composition, has no treasury or save effect, and is hidden if the bridge rejects the rate. D-039 and Q-121/Q-122 remain Proposed/Open.

The control calls the bridge `settlement_set_tax(settlement_id, rate)`. The bridge uses the record's current `owner_id` as the local actor and enforces D-033's `tax` permission, ownership, and revision rules. A successful call refreshes the settlement list/detail in place, keeps the same selected id, and shows `Settlement tax: N% · checksum <hex>`. A bridge rejection shows `error_code: error` and leaves the displayed rate unchanged; an unowned record is rejected locally as `settlement.unowned` with no bridge call and no mutation.

The dashboard stores no tax collection state and adds no save field. The rate remains data-only until the treasury consumer lands; the city-wide economy is unchanged by this control. The new success/error strings are English literals for now; keying them in EN/DE is a follow-up because this slice was scoped away from `world_i18n.gd`.

### 5.5 Settlement claim control (`Shift+C`)

`Shift+C` claims the selected unowned settlement for the local developer player. It works only while the dashboard is visible and a record is selected; plain `C` remains the crew toggle. The dashboard registers the name `Mayor` once through the local bridge `players_register` API, caches the stable id, and calls `settlement_claim(settlement_id, player_id, membership_revision)` with the selected record's revision.

An owned record is rejected locally as `settlement.already_owned` with no bridge call. Success refreshes the list/detail in place, keeps the same selected id, and shows `Claimed settlement #id as player #id · checksum <hex>`; a bridge rejection shows the stable code/message and leaves state unchanged. The local registry is process-scoped and is not server authentication. Invite, set-role, remove, and role/permission views remain follow-ups.

### 5.6 Settlement transfer control (`Shift+Y`)

`Shift+Y` transfers the selected owned settlement to a deterministic local recipient. It works only while the dashboard is visible and a record is selected; plain `Y` remains the research action. The dashboard ensures `Mayor` is registered, then picks the lowest registered player id that is not the current owner; if no other id exists it registers `Builder` once and retries. It calls `settlement_transfer(settlement_id, recipient_id, membership_revision)` with the selected record's revision.

### 5.7 Settlement release control (`Shift+X`)

`Shift+X` releases the selected owned settlement through the local bridge `settlement_release(settlement_id, membership_revision)`. It is a two-press control: the first press only arms the selected id and shows a localized confirmation; the second press performs the release. Changing the selection, closing the dashboard, or pressing any other key clears the arm without a bridge call. Plain `X` remains the edit-target action. Unowned or unavailable records reject locally, and a stale revision or bridge failure renders the normal `code: message` modal. Success clears ownership and members, bumps the membership revision, keeps the same selected id, and refreshes the list/detail in place. This is a local developer control; it is not the server Admin `settlement_release` command.

Success refreshes the list/detail in place, keeps the selected id, and shows `Transferred settlement #id: player #from -> #to · revision <n>`. The previous owner is demoted to Manager by the core rule. An unowned record is rejected locally as `settlement.unowned` with no bridge call; a bridge rejection (unknown, stale revision, permission) shows the stable code/message and leaves the selection, dashboard text, and store unchanged. The control is local/developer-only and is not a server authentication claim.

### 5.8 Settlement rename overlay (`Shift+R`)

`Shift+R` opens a centered rename overlay for the selected owned settlement. It works only while the dashboard is visible and a record is selected; plain `R` remains the rotation action. The `LineEdit` is prefilled with the current name, and the overlay swallows every other hotkey while open: `Enter` commits, `Esc` cancels, and closing the dashboard or changing the selection dismisses it without a bridge call.

The commit path trims the name, rejects empty (`settlement.name_empty`) and unchanged (`settlement.name_unchanged`) values locally, then calls `settlement_rename(settlement_id, name, membership_revision)` with the selected record's revision. Success hides the overlay, keeps the same selection, refreshes the list/detail in place, and shows the returned name/revision/checksum; a bridge rejection (`settlement.unknown`, `settlement.unowned`, `settlement.revision_conflict`, duplicate name, or permission) keeps the overlay open and renders the stable `code: message` modal. This is a local developer control; it changes only the stored name and does not create, remove, or reassign a settlement.

### 5.9 Settlement membership controls (`Shift+I`, `Shift+M`, `Shift+Delete`)

The selected settlement's detail block now lists the owner id and one row per member with the player id, role, and granted permission tokens, plus the three control hints. Rows come from the same read-only `settlements()` payload; an unowned record keeps the compact `Members — · revision N` fallback and never invents an owner. The detail block shows at most 8 member rows plus an overflow count (the full roster remains in the settlement editor).

`Shift+I` invites the lowest registered local player that is not already a member as `member`, registering `Builder` when the roster only contains the owner. `Shift+M` cycles the lowest-id non-owner member through `member -> builder -> manager -> member`. `Shift+Delete` removes the lowest-id non-owner member with a two-press arm/confirm, cleared by any other key, selection change, or dashboard close. All three re-read `membership_revision` from the selected payload, call the bridge mutation, refresh the list/detail in place on success, and leave local state untouched on a bridge rejection. Member ids resolve to local bridge names when available and fall back to `#id`; the registry is local-only and is never used as server identity. The owner is never a candidate for role change or removal; core permissions, member limits, and revision checks remain authoritative. These are local developer controls, not a server identity claim.

### 5.10 Embedded settlement screen (`F10`)

`F10` opens the production settlement shell as a shared-core overlay. The host calls `configure_shared(core, SEED)` before adding the scene, so list paging, detail, names, mutations, and the D-039 tax projection all read the live world store; no second `TownsmithCore` is created. The overlay owns the keyboard while visible, `Esc` or `F10` closes it, and the dashboard refreshes after close. The standalone `settlement_screen.tscn` still creates its own core when launched directly. The shared-core lifecycle is covered by `scripts/smoke_settlement_embed.sh` (`SETTLEMENT_EMBED_SMOKE status=ok ...`), and the full world smoke remains green.

### 5.11 Monthly budget breakdown

The dashboard's budget area gains an expandable **Budget breakdown** section (`godot/budget_breakdown.gd`) below the rich-text body. It is refreshed by `_update_dashboard` once per existing 0.5 s rebuild with one `budget_breakdown(SEED)` payload; there is no per-frame recompute and no new save field.

The bridge builds the payload from `core_city::budget`, a pure accessor over the treasury's existing rates and the derived city counts. It reuses the ledger's own categories — resident tax, business tax, D-039 settlement tax, refunds, wages, building upkeep, utility upkeep, civic service funding, loan service, and construction — in a fixed income-then-expense order. Amounts are one 30-day game month at the current daily rates, so they match the treasury line's daily rates. District tax and service-funding weights are neutral in this projection, exactly as in `economy_state().daily_net`; applying live policy weights is a separate treasury change.

Income rows render with a leading `+`, expense rows with `−`, and the total is the sum of the available signed rows. When the bridge reports `zones_available`, three additive rows under income split the same resident and business totals by painted mix: `zone_residential` is the whole resident tax, while `zone_commercial` and `zone_industrial` divide the business tax by commercial and industrial cells and their per-zone rates. The zone rows never enter the total; with no zone paint they read `—`. Expanding a row (Enter/A or a click on a focusable row) reveals up to three ranked contributors from data the stores already expose: operational utility sites by kind, operational civic service sites by kind, and outstanding loans. Rows with no split show the localized "No contributor detail" line. A category the ledger cannot window reads `—`, never a fabricated zero: `construction_spent` and refunds are cumulative today, so those two rows report `available=false` until the ledger gains month buckets. A closed treasury renders every row and the total as `—`.

The period line reads `This month · day N of 30` (locale-formatted), and every row's screen-reader name carries the signed amount and the period phrase ("this month, 30 days"). All labels are keyed in EN/DE. The section is keyboard- and pad-navigable: Up/Down moves through the ten category rows plus the three zone rows, Enter/A toggles the focused row, and Down from the last Zone mix row or Up from the first budget row crosses into the Zone mix section; Up from its first row returns to Demand & capacity and Down from its last row enters Budget breakdown. The headless contract is `scripts/smoke_budget_breakdown.sh` (`BUDGET_BREAKDOWN status=ok checks=103 income=4 expense=6 total=1 expand=1 empty=1 pad=1 period=1 zones=1`); it covers both locales, signed amounts, the sum, contributors, the missing-category fallback, node reuse, and pad focus.

### 5.12 Zone mix readout

The dashboard adds a read-only **Zone mix** section (`godot/zone_mix_panel.gd`) below the dashboard text and above **Budget breakdown**. It is refreshed by `_update_dashboard` once per 0.5 s rebuild with one `zone_mix_state(SEED)` payload and the dashboard settlement selection; it never runs simulation, charges, or writes a save. For the selected settlement (or the city-wide total when no settlement is selected) it shows four focusable rows — Residential, Commercial, Industrial, and Park — with painted cell counts and locale-formatted percentages, a total zoned cells line, and the derived home/work mix with park neutral. A settlement or city with no painted cells shows the named localized `No zoned cells yet` empty state with `—` in the rows, total, and mix instead of fabricated zeros; an `ok=false` payload shows an explicit unavailable scope with dashes.

`zone_mix_state(seed)` is a small deterministic read-only bridge query added beside `zone_state(seed)`: it returns `{ ok, seed, cell_m, count, checksum, counts, mix, settlement_count, settlements[] }`, where top-level `counts`/`mix` cover every painted cell city-wide and each `settlements[]` record carries `{ id, name, counts, mix }` for one real settlement in ascending id order. Each 4 m cell is attributed through its world-space centre rounded to the nearest metre and resolved with `SettlementStore::owner_at` (nearest containing settlement, lower id on an exact tie); cells outside every settlement stay in the city-wide totals only. The panel labels the selected settlement scope `cells attributed by centre` and never invents district ids. The query takes no write locks and adds no save field; an empty or neutral city keeps its save bytes and checksums unchanged.

All Zone mix strings are keyed in EN/DE under `base.ui.zone_mix.*` and reuse the existing localized zone names. Rows reuse the gold focus ring and join the pad chain Demand & capacity → Zone mix → Budget breakdown; Accept is read-only. Screen-reader names are clipped to 120 characters after pseudo expansion. The headless contract is `scripts/smoke_zone_mix.sh` (`ZONE_MIX status=ok checks=<n> rows=4 empty=1 percent=1 multi=1 readonly=1 pad=1 i18n=1`); it drives the real bridge and panel across empty, multi-settlement, zero-kind, outside-settlement, unavailable, EN/DE, and pad fixtures.

### 5.12 District budgets readout

The dashboard adds a read-only **District budgets** section (`godot/district_budget_panel.gd`) directly below **Zone mix** and above the District policy rates row / **Budget breakdown**. `_update_dashboard` refreshes it once per existing 0.5 s rebuild with one deterministic `district_budget_state(SEED)` payload; it never runs simulation, charges, mutates a store, or writes a save field.

`district_budget_state(seed)` is a read-only projection over the stores the dashboard already reads. `core_city::district_budget` groups one record per placement, painted zone cell, operational utility/service site, resident, and employed worker by the **smallest-id containing district policy** first (`policy_at` at the placement/site point or cell centre); when no policy covers it, the location falls back to the **owning settlement** (`owner_at` on the rounded centre, nearest centre with lower-id tie) and finally to one explicit `outside` bucket. Every policy row is listed; a settlement row appears only when it receives at least one item; the outside row appears only when something lands outside both layers. Rows sort districts by ascending id, then settlements, then outside. Placement/site attribution uses the raw centre for policies and the rounded centre for settlements; zone cells use their world centre (`cell_center_world`) for both, matching `zone_mix_by_settlement`.

Monthly arithmetic reuses `core_city::budget::monthly_budget` for every row and for the citywide attributable reference: one fixed 30-day month at the live treasury rates, with neutral D-030/D-031 weights exactly like `budget_breakdown(seed)`. Each row reports `placement_count`, `completed_buildings`, `population`, `employed`, `cells { residential, commercial, industrial, park, total }`, `utility_sites`, `service_sites`, `service_funding_percent` (the stored policy percent, or the mean resolved funding percent over that row's operational service sites for a settlement/outside row), per-day `utility_upkeep_per_day`/`service_upkeep_per_day`/`settlement_tax_per_day`, and monthly `resident_tax`, `business_tax`, `settlement_tax`, `wages`, `building_upkeep`, `utility_upkeep`, `service_funding`, `income_total`, `expense_total`, and `net_contribution`. `net_contribution = income_total - expense_total`, where income is resident + business + settlement tax and expense is wages + building + utility + civic upkeep. `service_funding` is the raw monthly civic upkeep (operational service sites) so it matches the existing budget breakdown's neutral line; the funding percent is displayed beside it for context. `loan_service` stays a citywide cost excluded from every row and from net contribution; construction and refunds have no monthly ledger window and stay absent with reason `no_monthly_window` (the panel renders `—` and the reason, never `0`). `settlement_tax` uses the treasury's stored `settlement_tax_per_day` line (the same number `budget_breakdown` reports) and attributes its home/workplace shares through the existing `settlement_tax_basis` min/max owned settlements, so the rows sum to the citywide settlement tax. The payload includes `reconciles` (true when every attributable citywide line matches the row sums within `1e-6` relative/absolute tolerance) plus the citywide reference under `city`.

A closed treasury keeps the group counts, mix, and funding metadata but omits all monthly amounts and sets `open=false`; the panel shows `—` and the visible reason `Amounts unavailable: treasury is closed`. An empty or neutral no-district world reports no rows (the panel shows `No named districts or settlements yet`) or only the outside row when it has a placement; the query changes no store checksum and keeps neutral/empty save bytes identical. A failed/foreign-seed read shows the localized unavailable scope plus the bridge code. The payload adds no save field, checksum, or schema change.

The panel builds a bounded pool of eight expandable row blocks once in `_init()` and `refresh()` rewrites text/visibility/a11y only (no per-refresh node allocation). Each row is a focusable button with the shared gold focus ring; Up/Down (D-pad) moves and wraps, Enter/Space/A or click expands the row immediately into 11 detail lines (mix, placements/residents/employed, resident/business/settlement tax, wages, building/utility/civic upkeep with funding percent, construction `—` plus reason, net contribution) in an accordion, and expansion writes a polite zero-alpha live-region announcement. There is no Tween, so **Reduced motion** is inherently instant. When more than eight rows exist the panel shows a localized overflow count and the payload still carries every row. Focus order is Zone mix → District budgets → District policy rates row / Budget breakdown (and back); rows with no data are skipped by the focus chain. All 35 new strings live under `base.ui.district_budget.*` in EN/DE (world table floor **2520**); row/description a11y names stay within 120 characters and every English key stays within the pseudo-locale length budget. The headless contract is `scripts/smoke_district_budget.sh` (`DISTRICT_BUDGET status=ok checks=<n> rows=1 reconcile=1 funding=1 empty=1 readonly=1 pad=1 i18n=1`), covering a real bridge fixture (district, settlement fallback, outside, utilities, school, settlement surcharge), exact reconciliation to `budget_breakdown(seed)`, closed/empty/unavailable states, EN/DE labels, pad focus, polite live region, node reuse, and unchanged save bytes/checksums.

### 5.12 Zone growth readiness and Grow next

The dashboard's budget area gains a **Zone growth** section (`godot/zone_growth_panel.gd`) below the budget breakdown. `_update_dashboard` refreshes it once per 0.5 s rebuild with one `zone_growth_readiness(SEED)` payload and one `zone_growth_plan(SEED)` payload from `core_city::zone_growth`; there is no per-frame recompute and no new save field. The bridge evaluates painted residential, commercial, and industrial cells (park cells are excluded) in ascending `(x, z)` order, capped at 2048 cells with a `truncated` flag. Road frontage uses the existing road width and lot road gap, demand comes from the `city_summary()` housing/jobs gaps, water/power coverage uses operational utility site radii, and service sites only raise the bounded score.

Each cell carries its snapped `(x, z)` and kind, a `ready` flag, a priority reason (`no_road` → `no_demand` → `no_water` → `no_power` → `ready`), optional `road_distance_m`, coverage booleans, and a `0..=1` score. The section shows `Painted cells · ready · blocked`, the four blocker counts, a localized `—` empty state, and bounded (≤120 chars) screen-reader names.

`zone_growth_plan(seed)` is the deterministic read-only growth query. It orders ready cells by score descending then `(x, z)` ascending and maps each kind to a matching available starter blueprint: residential prefers the Cottage and falls back to the smaller Tent, while commercial and industrial share the Workshop (the catalog's `Industry` category covers both). It validates the starter's footprint at the snapped 4 m cell centre with the same terrain, water, slope, overlap, district-policy, and age/structure rules as `world_validate_placement`, trying rotation `0` then `90` (180/270 duplicate those footprints), and compares the treasury (or a fresh treasury's starting balance) with the first construction installment. The payload returns `{ ok, seed, cell_m, status, reason, can_grow, total, ready, blocked, truncated, placement_error, candidate }` with stable status codes `ready`, `no_painted_cells`, `no_ready_cells`, `no_blueprint`, `no_valid_placement`, `insufficient_funds`, and `bankrupt`; a candidate carries `{ x, z, kind, score, starter_id, blueprint_name, center_x, center_z, rotation_deg, footprint, bounds, material_cost, installment_cost }`. The query mutates no store, adds no save field, writes no starter package, and leaves the readiness marker and payload unchanged. With **Auto-grow** Off (the default), no simulation tick spawns buildings and an existing world without player action stays byte-identical.

The section renders the next candidate line (localized blueprint, cell, rotation, first installment) and a focusable **Grow next · cost** button only when the plan is affordable and valid; empty, refused, or unavailable plans keep the disabled button non-focusable so the empty/dashboard focus chain is unchanged. When a candidate exists, Down from the last budget row enters Zone growth, Up returns to the budget rows, and Down continues to Maintenance. Pressing **Grow next** (pointer, Enter, or pad A) opens an inline confirmation naming the exact blueprint, cell, rotation, and cost with **Cancel** focused by default; Cancel, Esc, B, or pad B close only the confirmation, keep the dashboard open, restore Grow focus, and mutate nothing. Confirming emits `grow_requested(candidate)` once; the world re-queries the plan, refuses a stale candidate with `plan_changed` without mutation, resolves `starter_blueprint(seed, id)`, and calls `world_place_blueprint` with the exact previewed centre and rotation, so the normal first-installment charge, construction site, ledger, and save behavior apply. It then refreshes the dashboard/HUD and announces the result through the existing toast; refusals (`no_ready_cells`, `no_valid_placement`, `insufficient_funds`, `bankrupt`, `no_blueprint`, or bridge errors) show a localized reason and leave placements, construction, economy checksums, and save bytes unchanged. Photo mode hides the dashboard and blocks the action; panel and confirmation reveals go through `UiMotion`, so **Reduced motion** is instant.

The section also carries a focusable **Auto-grow** toggle below **Grow next** (default Off, persisted per profile as `[gameplay] zone_auto_grow` in `settings.cfg` through a single-key write that leaves other settings and previews intact; no save field, no save/checksum change). It is always focusable, including empty/refused plans, and toggles with keyboard Enter or pad A/Left/Right; Up/Down move Grow next ↔ Auto-grow and cross to the adjacent dashboard sections without changing the existing confirmation semantics. Toggling updates a zero-alpha polite live region and the HUD status line while On, with EN/DE labels and bounded ≤120-char pseudo a11y names; Reduced motion adds no tween. While On and the simulation is actually running (not D-021 paused, pause overlay, photo mode, loading, settlement screen, or empty), a deterministic debounce driven only by simulated construction-tick seconds (no wall clock or timers) attempts one ready cell per full simulated game day (60 simulated seconds) through `_on_zone_growth_requested`: the same candidate re-query, first-installment charge/escrow, construction site, ledger, toast, dashboard/HUD refresh, and save behavior, never a bypass. A single construction tick consumes at most two cadence slots and drops excess backlog (no runaway in one frame; no duplicate spend per tick); no ready candidate, unaffordable/bankrupt, stale/blocked, or bridge refusal stays enabled and changes nothing until the next cadence. Load/new city/restart/pause/resume/photo entry/exit and toggle changes reset the debounce; loading a save with Auto-grow On never backfills missed days and waits a fresh full cadence. The headless contract is `scripts/smoke_zone_auto_grow.sh` (`ZONE_AUTO_GROW status=ok checks=<n> default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1`).

All new strings are keyed in EN/DE under `base.ui.zone_growth.*` and `base.ui.hud.zone_auto_grow`; the world table floor is now **3055** keys. The readiness contract remains `scripts/smoke_zone_growth.sh` (`ZONE_GROWTH status=ok checks=<n> ready=1 blocked=1 no_road=1 demand=1 empty=1 bounded=1 readonly=1 i18n=1`), the manual action is `scripts/smoke_zone_grow.sh` (`ZONE_GROW status=ok checks=<n> grow=1 ready=1 blocked=1 charge=1 site=1 confirm=1 cancel=1 pad=1 readonly=1 i18n=1`), and automatic growth is `scripts/smoke_zone_auto_grow.sh` (`ZONE_AUTO_GROW status=ok checks=<n> default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1`).

### 5.12 Maintenance batch repair

The dashboard's **Maintenance** section (`godot/maintenance_panel.gd`) sits below **Budget breakdown** and consumes one read-only `world_repair_all_preview(SEED)` payload per existing dashboard refresh. The bridge scans every placement once and returns the eligible completed, damaged items with unique ids, the summed single-repair `total_cost`, and per-reason `skips` (`not_complete`, `at_full_condition`); a zero-eligible batch reports `at_full_condition` (or `not_complete` when only sites are incomplete), and a closed/short treasury reports `treasury_closed`/`insufficient_funds`. The panel formats the eligible count and total cost with the locale formatter and disables **Repair all** with a localized reason when `can_repair` is false.

Pressing **Repair all** opens an inline confirmation that names the exact count and cost and focuses **Cancel** by default. Cancel, Esc, B, or pad B close only the confirmation, keep the dashboard open, and restore focus to **Repair all**. Confirming emits `repair_all_requested` once; the world calls `world_repair_all(SEED)` once, charges the previewed total through the same treasury path as single repair, restores each planned building with the same condition/anchor repair semantics, refreshes the dashboard/HUD, and announces the result through the existing toast and live region. Refusals keep the existing vocabulary and leave placements, treasury, construction, checksums, and save bytes untouched. The action is blocked while photo mode is active (the dashboard owns the hidden surface); panel and confirm reveals go through `UiMotion`, so **Reduced motion** is instant. Down from the last budget row or Up from the first Maintenance control crosses by pad, and the headless contract is `scripts/smoke_repair_all.sh` (`REPAIR_ALL status=ok checks=<n> preview=1 count=2 confirm=1 charge=1 atomic=1 funds=1 persist=1 cancel=1 pad=1 i18n=1`).
### 5.13 Next milestone progress row

The dashboard body includes a read-only **Next milestone** section directly after **Population** (`_milestones_section` in `godot/world_placement.gd`). `_update_dashboard` calls `core.milestones_state(SEED)` once per 0.5 s rebuild and passes that derived payload straight to the formatter; the call takes no writable state and adds no save field, checksum, toast, or second simulation. It renders as plain dashboard RichTextLabel text alongside Population, Age, Research, and Tutorial, so it adds no focusable Control to the keyboard or pad chain.

- **Header line:** current population and claimed count from the payload (`2 residents · 0 / 6 claimed`, locale-formatted).
- **Next unclaimed milestone:** entries are sorted by ascending threshold then stable id, so an unordered payload still picks the lowest unclaimed threshold. The line names the localized `name_key`, threshold, clamped `population / threshold` percentage, remaining residents, and reward (`First hundred residents · 100 residents · 2% · 98 to go · +500 funds`), with EN/DE number formatting (for example `+10.000 Staatskasse` in German).
- **Ready:** if the unclaimed entry has `available=true` or `population >= threshold`, the status reads `Ready` (EN) / `Bereit` (DE) instead of the remaining line; the display never marks the claim itself because the core auto-claims on tick.
- **Complete:** when all six entries are claimed the summary reads `6 / 6 claimed` and the row shows `All milestones claimed.` / `Alle Meilensteine eingelöst.`
- **Unavailable/empty:** a missing, `ok=false`, `open=false` (population runtime not open), malformed, or empty payload renders `—` instead of fabricated residents or rewards.
- **Lifecycle:** the section hides with the rest of the dashboard on `F1`/`Esc` close and in photo mode, and returns when photo mode exits. The row is not exposed as a separate a11y element because it is non-interactive dashboard text; nearby focusable panels keep the existing pad chain.

All five strings are keyed in EN/DE under `base.ui.dashboard.section.milestones` and `base.ui.dashboard.body.milestones_*`; the world table floor is **2505** keys. `scripts/smoke_milestones.sh` keeps the existing `MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1` contract and prints `MILESTONE_PROGRESS status=ok checks=<n> next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1` plus `MILESTONES_SMOKE status=ok` and `MILESTONE_PROGRESS_SMOKE status=ok`; it checks real empty/populated bridge payloads, synthetic partial/ready/complete states, `—` unavailable paths, EN/DE copy, dashboard open/close/photo hide, pad-chain behavior, and unchanged placement/population/construction/economy/road/settlement/terrain checksums.

### 5.14 Advisor actions

The dashboard's **Advisor actions** section (`godot/advisor_panel.gd`) sits after **Maintenance** and mirrors every message in the current `city_advisor(SEED)` report (capped at the bridge's 12) into one focusable row: localized severity/title, context action label, and a bounded (≤120 chars after pseudo expansion) screen-reader name plus detail description and a zero-alpha polite live summary region. The panel itself calls no bridge; the world passes a read-only context from payloads the dashboard already reads, adding `world_placements()`/`construction_sites()` only when a current message needs placement resolution.

The deterministic mapping is by code family:

| Code family | Action target |
|---|---|
| `city.food_shortage` | nearest industry site of kind `farm`/`hunt` (lower placement id tie-break), else disabled `—` |
| `city.water_shortage`, `city.power_shortage` | nearest operational-kind utility site (water/power), else open `utility_lines` overlay |
| `city.school_shortage`, `city.clinic_shortage`, `city.fire_shortage`, `city.police_shortage` | nearest service site of that kind, else open `service_overlay` |
| `city.unemployment` | nearest placement with job slots, else open `demand_hints` overlay |
| `city.vacant_homes`, `city.no_residents` | nearest placement with resident capacity, else `demand_hints` overlay for vacancy and disabled `—` for no residents |
| `city.budget_deficit` | focus Budget breakdown `resident_tax` row |
| `city.bankrupt`, `city.debt` | focus Budget breakdown `loan_service` row |
| `city.unhappy` | open the read-only land-value panel without mutating its cache (tick-free open) |
| `city.long_commutes`, `city.traffic_disconnected` | open the `F7` heatmap on the `congestion` metric (`traffic_overlay`) |
| `city.no_roads` | open `demand_hints` |
| `city.construction_stalled`, `city.construction_active` | nearest incomplete construction site placement (stalled/preferred), else disabled `—` |
| `city.healthy`, `city.services_healthy`, `city.quiet`, unknown | visibly disabled `—` with no target |

Activation is view-only: placement focus selects the placement and moves the Mayor camera through the shared `_fly_camera_to_focus` path (same-frame snap with **Reduced motion**), budget actions focus a row in the existing Budget breakdown, overlay actions enable the read-only overlay, and the land-value panel restores focus to the originating advisor row on Esc/B. Stale placement ids and unknown budget rows are refused; photo mode blocks every action before execution; all store/save checksums and save bytes are unchanged. The existing F1 pad chain extends from Maintenance down into the advisor rows, Up at the first row returns to Maintenance (or Budget last when Maintenance is not focusable), and the row focus style is the shared gold ring. `scripts/smoke_advisor_actions.sh` runs the world fixture twice and prints `ADVISOR_ACTIONS status=ok checks=<n> rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1` plus the locale and pseudo guards; docs/100 B-105.

### 5.14 Read-only minimap layers

The `M` corner minimap (docs/02, docs/100 B-96/B-98/B-82/B-109/B-129) is a compact read-only companion to the dashboard overlays: its focusable **Layer** button, focused `L`, or focused pad `X` cycles **Base** → **Services** → **Traffic** → **Zones** → **Districts** → **Base** without adding a global chord. Base keeps roads, kind-coloured placements, counts, and the Mayor camera marker/cone. Services projects operational utility/civic site radii and served/unserved/no-coverage homes from the same `services_state()` / `utilities_state()` / `world_placements()` reads as `Shift+F`; Traffic colours loaded road edges from the read-only `traffic_congestion` query with an overload/peak legend; Zones paints `zone_state()` residential/commercial/industrial/park cells; Districts draws named district policy circles with deterministic colour-coded fills and distinguishable outlines plus tinted settlement boundary rings from the existing read-only `district_policies_state()` / `settlements()` reads, with district and settlement counts in the compact legend. Missing or empty stores show `—` plus a localized reason rather than invented counts (the Districts empty state reports zero counts with its reason, and failed/missing sources fail closed), reads are lazy per active layer, bounded to 512 roads / 4,096 placements / 256 service sites / 512 traffic edges / 4,096 zone cells / 64 district policies / 64 settlements with aggregated `+N more` overflow, and refreshed on the existing 0.5 s static cadence; nothing writes a store, save, profile, or checksum. The layer choice is session-only and survives hide/show; photo mode hides and restores the panel. `MINIMAP_LAYERS status=ok checks=<n> base=1 services=1 traffic=1 zones=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_minimap_layers.sh`) and `MINIMAP_DISTRICTS status=ok checks=<n> districts=1 settlements=1 legend=1 cycle=1 empty=1 pad=1 readonly=1 i18n=1` (`scripts/smoke_minimap_districts.sh`) sit beside the existing `MINIMAP`, `MINIMAP_VIEW`, and `MINIMAP_RECENTRE` contracts.

### 5.14 Loans & debt early repayment

The dashboard's **Loans & debt** section (`godot/loans_panel.gd`) sits below **Maintenance** and reads the `economy_state()` payload already fetched by the 0.5 s dashboard rebuild; it runs no second simulation and writes no store or save field. When the treasury is open with active loans it lists each row in persisted loan order with the original amount, remaining principal, daily interest, scheduled daily payment, next payment (interest plus scheduled principal), remaining term in days, projected total remaining (principal plus whole-day simple interest), and projected payoff day derived by the bridge. A treasury with no active loans shows `No active loans.` and `—` summary dashes for an unavailable/closed treasury, never a fabricated zero.

Each active row has a focusable **Repay** button that opens an inline confirmation naming the exact charge and resulting treasury and remaining principal; focus defaults to **Cancel**. Cancel, Esc, B, or pad B closes only the confirmation, keeps the dashboard open, and restores focus to the row's **Repay** button. Confirming emits once and the world calls `economy_repay_loan(SEED, index, amount)` once, refreshes the panel/HUD, clears any prior refusal, and announces the localized success through the existing toast, history, and polite live region. A refusal leaves placements, treasury, loans, checksums, and save bytes unchanged, shows the localized reason in the section, and records the localized failure toast. The section is reached by Down from Maintenance and Up from its first row crosses back to Maintenance; Left/Right switch Confirm/Cancel while confirming. Photo mode hides the dashboard section and blocks the action, and Reduced motion makes the confirmation reveal instant. Strings live under `base.ui.debt.*` in EN/DE; pseudo-expanded screen-reader names are clipped to 120 characters. The headless contract is `scripts/smoke_debt_panel.sh` (`DEBT_PANEL status=ok checks=<n> rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1`; docs/100 B-116, docs/101).

### 5.14 Season & weather summary

The dashboard appends a read-only **Season & weather** section (`godot/season_panel.gd`) after **Maintenance**, refreshed inside the existing 0.5 s `_update_dashboard` rebuild from `weather_sim_state()` for the current day and three `weather_sim_for_day(day + offset, seed, enabled)` probes for the forecast. It adds no bridge query, simulation rule, RNG, save field, clock write, or checksum change. Season length and calendar order reuse the existing `weather.gd` constants (`DAYS_PER_SEASON = 30`, `SEASONS = 4`), matching `core_city::weather`; the current row shows season, day of season, elapsed percent, and next-season countdown (`Next: Summer in 30 days`, singular at one day).

The **Weather** row shows type/intensity and the enabled/off state naming **Weather affects simulation**; **Construction speed** and **Heating demand** rows show the bridge's exact modifiers (rain 75%, snow 60%, winter heating 135%, clear neutral, off neutral 100% naming the toggle). Three forecast rows name each day's season, weather, build/heating percentages, and are expandable with Enter/A or a press to reveal day/intensity detail; expansion announces through a bounded polite live region. All seven rows reuse the build strip's gold focus ring and join the pad chain Demand & capacity → Zone mix → policy row → Budget breakdown → Maintenance → Season & weather, with Up returning to Maintenance when its control is enabled or Budget breakdown otherwise. Missing, closed, or invalid payloads render `—` with a localized reason and missing forecast slots read `—` + `No forecast data.` rather than fabricated values; photo mode hides the panel with the dashboard and Reduced-motion reveal/expansion are instant. All new strings live under `base.ui.season.*` in EN/DE and the world table floor is **2516** keys. The headless contract is `scripts/smoke_season_panel.sh` (`SEASON_PANEL status=ok checks=165 season=1 effect=1 forecast=1 next=1 off=1 empty=1 readonly=1 pad=1 i18n=1`) and covers standalone and live-world fixtures, missing/closed/off states, pad navigation, photo-mode hide/restore, EN/DE/pseudo bounds, and unchanged store checksums and save bytes.

### 5.14 Happiness and needs factor breakdown

The dashboard adds a read-only **Happiness breakdown** section (`godot/happiness_breakdown_panel.gd`) after **Budget breakdown** and before **Zone growth**. `_update_dashboard` refreshes it once per existing 0.5 s rebuild with one `happiness_breakdown(SEED)` bridge query; there is no per-frame recompute, no new save store, and no checksum change. The section is built once in `_init()`; `refresh()` rewrites text and accessibility properties only and allocates no nodes.

The bridge payload reuses the exact `core_city::happiness` arithmetic now shared with `Household::happiness` ([docs/50 §2.1](50 - Households and Needs.md)). The five exact factors — `food`, `water`, `rest`, `employment`, and `commute` — are resident-weighted across completed households and sum to the reported `city_summary().happiness` within `RECONCILE_TOLERANCE` (`1e-4`); each row carries its raw value and unit, formula weight, signed contribution (score share, rendered as signed percentage points), status, and remediation key where the status is warn/bad. The other thirteen factors — `housing`, `water_service`, `power_service`, `school`, `clinic`, `fire`, `police`, `health`, `safety`, `land_value`, `condition`, `budget`, and `taxes` — are diagnostic only: they read existing stores, carry `weight = 0` and `contribution = 0`, and are clearly labelled `diagnostic` in the panel and payload. Utility and service supplies come from the cached store fields (the dashboard's existing refresh cadence updates them); health, crime, land-value, building-condition, and treasury values come from their existing stores. A closed or untracked store reports `available = false`, `status = unavailable`, a stable `reason` code, and a localized `reason_key` instead of a fabricated zero. A city with no residents or no world returns the fixed factor list as unavailable with `empty_reason = no_residents` or `no_world`.

The fixed factor list is sorted by id. The top driver is the available exact factor with the largest absolute contribution, ties broken by ascending id. The panel shows `Happiness: N%` (or `—`), a counts line (`18 factors · 5 scored · 13 diagnostic`), the top-driver line, and 18 rows in a vertically wired focus ring. Rows are focusable buttons using the shared gold focus ring; Up/Down move, Enter/A expands or collapses one detail line (accordion), and `ui_cancel` falls through so Esc/B closes the dashboard exactly like the other F1 panels. Expanded detail states the formula weight and impact for exact factors, `Diagnostic only · not in the formula` for diagnostics, the suggested remediation when present, and the existing advisor title when the factor reuses a `city.*` advisor code. Expand/collapse and top-driver/status changes announce politely through a zero-alpha live region; `reveal()` uses `UiMotion`, so Reduced motion is instant. The panel hides and returns with the rest of the dashboard in photo mode. The pad chain is Budget breakdown → Happiness breakdown → Maintenance (Up from the first Happiness row returns to Budget breakdown; Down from the last row enters Maintenance when available, otherwise it wraps inside the section).

EN/DE strings are keyed under `base.ui.happiness.*` (world table floor **2568** keys); all a11y names stay within 120 characters after pseudo expansion and descriptions within 240. The headless contract is `scripts/smoke_happiness_breakdown.sh` (`HAPPINESS_BREAKDOWN status=ok checks=<n> rows=1 reconcile=1 short=1 empty=1 missing=1 readonly=1 pad=1 i18n=1`). The smoke drives the real bridge query, real world fixture, panel, and dashboard focus chain across populated/low/closed/no-world states, EN/DE, pseudo localization, Reduced motion, and photo mode; it asserts every placement, construction, population, economy, utility, service, health, crime, and land-value checksum plus the save bytes are unchanged by repeated queries and dashboard refreshes.
All five strings are keyed in EN/DE under `base.ui.dashboard.section.milestones` and `base.ui.dashboard.body.milestones_*`; the world table floor is **2543** keys. `scripts/smoke_milestones.sh` keeps the existing `MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1` contract and prints `MILESTONE_PROGRESS status=ok checks=<n> next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1` plus `MILESTONES_SMOKE status=ok` and `MILESTONE_PROGRESS_SMOKE status=ok`; it checks real empty/populated bridge payloads, synthetic partial/ready/complete states, `—` unavailable paths, EN/DE copy, dashboard open/close/photo hide, pad-chain behavior, and unchanged placement/population/construction/economy/road/settlement/terrain checksums.

### 5.14 Resources & production panel

The dashboard's **Resources & production** section (`godot/production_panel.gd`) sits below the dashboard body text and above **Zone mix**. `_update_dashboard` refreshes it once per 0.5 s rebuild with one read-only `production_state(SEED)` payload; the bridge aggregates the existing industry, placement, construction, household, utility, and waste stores through the pure `core_city::production::production_overview` helper. The call never ticks, refreshes, creates, or mutates a store and adds no save field or checksum. A closed industry store returns explicit missing rows (`available=false`, `missing=true`, `None`/null amounts and rates, and a reason) rather than fabricated zeros; an open store with no sites reports `empty=true` and a named empty state.

- **Stockpile rows:** wood, food, hides, and construction materials show amount/unit, produced/consumed/net per game day, derived status (`surplus`, `deficit`, `balanced`, `not_modeled`, `missing`), and a `reason` for missing or unmodeled rows. Materials carry the construction stockpile in litres with `not_modeled` rates because the core does not expose daily material flows; wood/food/hides rates reuse `IndustryKind::output_per_worker_day` and `FOOD_PER_RESIDENT_PER_DAY` scaled by the current utility power share.
- **Site rows:** up to 12 industry sites are listed in stable `(placement_id, name, kind)` order with `overflow_sites` counting the remainder; header counts and stockpile flows cover every site. Each row names the placement/building id and name, kind, workers vs job slots, output/work status (`working`, `stalled` under construction, `no_workers`, `no_power`, `missing`), produced/day, and expandable detail with output per day, condition, lifetime produced, and explicit stock `—` (per-site stock is not modelled; the city stockpile is authoritative).
- **Context:** the section also shows food/water/power supply shares from the existing industry and utility stores, and the one-day waste/recycling/uncollected summary when the waste store has state; absent stores render `—` with reasons. Imports and recipe inputs are not modelled by the current core and are not invented here.
- **Interaction and lifecycle:** four stockpile rows plus visible site rows are focusable buttons reusing the shared gold focus ring; Up/Down moves with wrap, Accept toggles one expanded detail row and announces politely through a 120-character-clipped live region, and Cancel passes through to close the dashboard. Row and header a11y names stay within 120 characters and descriptions within 240 after pseudo expansion; EN/DE keys cover labels, kinds, resources, units, statuses, and reasons. The panel hides with the dashboard/photo mode, reveals instantly under Reduced motion, and opening/refreshing leaves placement, construction, population, economy, industry, utility, service, road, and save checksums unchanged. Pad focus chains Demand & capacity ↔ Resources & production ↔ Zone mix.

The headless contract is `scripts/smoke_production_panel.sh` (`PRODUCTION_PANEL status=ok checks=<n> stock=1 sites=1 net=1 stalled=1 empty=1 missing=1 readonly=1 pad=1 i18n=1`).

### 5.14 Service staffing section

The read-only **Service staffing** section (`godot/service_staffing_panel.gd`) sits below **Maintenance** in the F1 dashboard and refreshes once per 0.5 s dashboard rebuild from `service_staffing_state(SEED)`. The bridge call and diagnostic formula are specified in [[62 - Civic Services]] §7.1 and D-051 (Proposed); it changes no store, save field, tick, or checksum. The panel shows one focusable read-only row per kind in school/clinic/fire/police order, with status (`Staffed`, `Short`, `Empty`, `Building`, `Unavailable`, `No sites`), assigned/required workers, supply percent, uncovered buildings, and one non-focusable line per site in kind-then-placement-id order. A closed service store or missing household workers state renders `—` with a localized reason (`No civic service store is open.` / `No household workers state is available.`), never a fabricated zero.

The four kind rows reuse the build strip's gold focus ring and join the dashboard pad chain after Maintenance: Up from row 0 returns to Maintenance (or the budget row when Maintenance is unavailable), Down wraps inside the section, Accept is read-only, and Cancel closes the dashboard. The section hides with the dashboard in photo mode and its reveal goes through `UiMotion`, so **Reduced motion** snaps instantly. While the dashboard is closed, a 1 Hz derived refresh still checks the same payload; a populated city with an operational short/empty kind raises one localized warning toast/history row per distinct `kind:status` shortage signature through `_show_campaign_toast` (existing notification prefs, history, and polite live region, no second announcer). The signature stays quiet across repeated refreshes and the load history reset and clears only when the shortage clears. EN/DE strings are under `base.ui.service_staffing.*`; headless contract: `scripts/smoke_service_staffing.sh` prints `SERVICE_STAFFING status=ok checks=245 staffed=1 short=1 empty=1 missing=1 warn=1 dedupe=1 readonly=1 pad=1 i18n=1` plus `SERVICE_STAFFING_SMOKE status=ok`.

### 5.15 Dashboard sections quick-jump index

The top of the F1 dashboard, directly below the title and above **Demand & capacity**, carries a compact focusable **Sections** index (`godot/dashboard_index.gd`). Each 0.5 s dashboard rebuild refreshes it from the panels' actual visibility and focusability in the dashboard stack order: Demand & capacity → Resources & production → Zone mix → District budgets → District policy rates → Budget breakdown → Happiness breakdown → Zone growth → Maintenance → Advisor actions → Loans & debt → Season & weather → Service staffing. Hidden or absent panels are omitted. A visible panel with no focusable control yet (empty District budgets, empty/blocked Zone growth, Maintenance with no eligible repair, no Advisor rows, no active Loans) stays listed dimmed with that panel's localized reason from its existing read-only API. The index adds only local panel helpers and no new save field or bridge query.

Keyboard/pad reach: when the dashboard opens, focus still starts on the first Demand & capacity row exactly as before. `Home` while the dashboard is open focuses the first index row (catalogued as the fixed world action `dashboard_index` in `godot/keybind_conflicts.gd`; free in the world dashboard context, and listed in the controls references/help), and on a pad Up from the first Demand & capacity row moves focus to the index; `Tab`/`Shift+Tab` also reach its focusable rows as ordinary Controls. Inside the index Up/Down wrap across the listed rows, Enter/A/Space (or a click) jumps focus to the enabled section's first focusable control (`focus_first()` for panels, the dedicated policy row button for Policy), and Esc/B or pad B close the dashboard consistently with every other section. Activating a disabled row does not move focus: it announces the row's reason politely. A stale or hidden jump target is refused the same way, so focus never lands on a hidden or disabled control. The gold focus ring matches the other sections; a zero-alpha polite live region names the focused target or refusal clipped to 120 characters.

Photo mode hides the index with the dashboard and blocks jumps; exiting restores it and its refreshed order. Jumps have no animation or Tween, so Reduced motion is instant by construction (the index exposes `uses_motion() == false`). All strings for the new index live under `base.ui.dashboard.index.*` plus the controls/menu-action labels in EN/DE; screen-reader names stay within 120 characters and descriptions within 240 after pseudo expansion, and row/heading text never leaks raw keys. Opening, refreshing, focusing, jumping, photo toggling, and language switching leave placement, construction, population, economy, road, settlement, and terrain checksums plus save bytes unchanged. The headless contract is `scripts/smoke_dashboard_index.sh` (`DASHBOARD_INDEX status=ok checks=<n> open=1 jump=1 wrap=1 missing=1 pad=1 readonly=1 i18n=1` plus `DASHBOARD_INDEX_SMOKE OK`); docs/100 B-122, docs/101, docs/102 §5.
### 5.14 Selected-building city context

The selected-building **Building details** card appends a read-only **City context** section (`godot/building_detail.gd`, state assembled in `_building_context_state`) with four focusable rows sharing the gold focus ring and pad ring with Close. **Settlement** shows the owning settlement name and id from `settlements()` + `settlement_at` at the placement centre, or `—` with a reason when the layer is not open/unavailable or no containing settlement exists. **District** shows the smallest-id inclusive containing policy name/id from `district_policies_state()` or `Outside`. **Policy** summarizes the same stored record for the building kind (residential -> Residential zone rate; industry -> Industrial; commercial -> Commercial; civic omits the zone rate): zone rate, service funding percent, tax multiplier, and construction allowed/blocked, or `—` + reason outside a district; no new formula or policy rule is added. **Land value** reuses the cached per-placement `land_value_state()` row's score, existing low/fair/high band helper, and monthly rent without calling `land_value_tick` or recomputing, and shows `—` + reason when unassessed or absent. The existing 0.5 s open-card refresh re-reads the bridge so policy/settlement/land changes fill the rows live; reveal announces politely through a bounded live region, Reduced motion snaps instantly, photo mode hides/restores the card, and EN/DE strings live under `base.ui.building_detail.context.*` with ≤120-character pseudo a11y names and ≤200-character descriptions. Opening, refreshing, locale switching, photo mode, and closing change no placement, construction, population, economy, industry, utility, service, waste, settlement, policy, or land-value checksum or save bytes. Headless contract: `BUILDING_CONTEXT status=ok checks=<n> settlement=1 district=1 policy=1 land=1 empty=1 missing=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_building_context.sh`); docs/100 B-125, docs/101.

## 6. Smoke

`smoke_world_scene.sh` now checks:

- the advisor opens with the current seed;
- after house completion and standard taxes, it reports at least one warning and `city.budget_deficit`;
- the report is not marked healthy while the deficit exists;
- the dashboard panel starts hidden, opens with `F1`/`_toggle_dashboard`, contains `Advisor` and `deficit`, then closes;
- `district_summary` around the fixture house at a 256 m radius reports `ok`, population 2, jobs 2, a matching `radius_m`, and finite/non-negative values;
- the District section renders in EN (`District`, `Within 256 m of the camera target`) and DE (`Stadtteil`, `Im Umkreis von 256 m`), contains the fixture population/jobs values, and falls back to the localized unavailable line;
- world, population, and construction checksums are unchanged by the district query;
- `F6` starts in camera focus, switches to selection focus for the fixture building, and the query centre then equals the placement centre with the same population/jobs;
- the EN and DE focus lineage, selected-building hint, and camera-return action render, and a second `F6` restores the camera centre and camera hint;
- clearing the selection while in selection focus returns the query to the camera centre, and the world/population/construction checksums still match;
- an empty world reports a closed settlement layer, zero rows, no selection, the localized `No settlements founded.` line, and the localized unavailable line for a failed read; reading and cycling do not create a store;
- two settlements render in stable ascending-id order, the selected row is marked, and `PageUp`/`PageDown` cycle `none → id1 → id2 → none` deterministically;
- selecting the second settlement moves `_district_center_xz()` and the 256 m district to its centre (population/jobs 0, away from the fixture house), renders the settlement focus line/hint instead of the building-focus lineage, and keeps that centre while `F6` building focus is toggled;
- zero settlements render no detail block; selecting each of two settlements renders its own name, owner, id, centre, radius, district population/housing/vacancies/jobs/employment/needs/commute, completed-building and construction-site counts, and the smallest-id containing policy (name, tax, funding, construction allowed/blocked, allowlist count), with no row, value, or policy bleeding from the other record;
- a foreign-seed `district_summary` (`seed_mismatch`) and an explicit `ok=false` payload keep the identity line and show the localized unavailable line without district values; a malformed centre yields no block; a foreign/missing selected id clears the block and falls back to the camera;
- cycling `none` → the same settlement and rebuilding twice produces identical dashboard text;
- the selection survives repeated dashboard rebuilds and the load-path settlement rebuild, renders in EN and DE without `!base.ui.` leaks, and a foreign id (or selecting a missing id) clears to no settlement and falls back to the camera centre without crashing;
- `F7` uses the selected settlement centre when one is active, then returns to the pinned camera-centred checksum `3cba652232a478a0` when the selection is cleared (the smoke now asserts that pin);
- `F7` starts hidden (zero `DistrictHeatmap` children), opens with no error, and returns a 32 × 32 grid with 1,024 cells, a 512 m radius, and 32 m cells;
- the nonzero cell count equals `heatmap_cells`, the peak matches the bridge cells, the single pooled `DistrictHeatmapPool` node reports the same `visible_instance_count`, the pool stays at or below 1,024 instances, and the checksum is 16 hex characters and repeatable;
- the HUD shows the EN and DE on/off status, the metric-named `Low → High` / `Niedrig → Hoch` legend, the `F7` help text, and the localized empty line when the fixture has no populated cell;
- the ramp exposes six stops with distinct endpoints and adjacent stops, alpha stays inside 0.62–0.74, luminance (0.2126 R + 0.7152 G + 0.0722 B) is non-decreasing over 17 samples across `0..1`, and both EN and DE legend lines name the active metric; the smoke prints `HEATMAP_RAMP stops=6 low_high=diff adjacent=diff alpha=ok luminance=ok legend_en=ok legend_de=ok status=ok` and folds the result into `heatmap_modes=ok`;
- a second `F7` frees the pool and caches and returns the root to zero children;
- `Shift+F7` cycles jobs and happiness; each mode asserts the metric name, a distinct metric-prefixed rebuild key, the payload-derived peak and cell/instance counts, deterministic colour-helper output, and EN/DE labels before wrapping through congestion and road access back to population;
- Road access is covered by `scripts/smoke_road_access.sh`: empty/no-road honesty, connected/no-road/isolated classes, pooled marker+road caps and color mirrors, first-issue legend, polite <=120 a11y under pseudo text, 0.5 s cadence, cycle/hide/reopen, LB/RB pad, photo hiding, Reduced-motion static refresh, and unchanged placement/road/construction/economy/population/traffic checksums; marker `ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1`;
- a fresh registry reports count 0 and checksum `0000000000000000`; `P` creates the deterministic default (id 1, name `District 1`, radius 64 m, tax/funding 1.0, construction allowed, empty allowlist) and the section shows count 1;
- `J` flips `construction_allowed`; `[`/`]` step tax to the 4.0/0.25 clamps and `,`/`.` step funding to the 2.0/0.0 clamps, including the no-op steps at the bounds; every update preserves the seeded name, centre, radius, and one-entry allowlist;
- `Shift+P` removes the containing policy, the count returns to 0, and the section renders the localized no-policy line; a foreign-seed `district_policy_update` shows the localized failure with `seed_mismatch` and leaves the registry checksum/count, world checksum, population checksum, and construction checksum unchanged;
- `Shift+T` cycles `0→5→95→100→0` through the pure helper, rejects an unowned record with `settlement.unowned` and no bridge call, claims an owned fixture and performs a real `5% → 10%` round trip, and leaves the no-selection path inert; the smoke prints `DASHBOARD_TAX cycle=ok ... unowned=ok owned=5->10 checksum=...`;
- `Shift+C` registers the local `Mayor`, claims an unowned fixture through the real input handler (`revision=0->1`), rejects a second claim as already owned, leaves a hidden-dashboard claim inert, and preserves the heatmap/save pins; the smoke prints `DASHBOARD_CLAIM status=ok ... second=rejected hidden=untouched checksum=...`;
- `Shift+Y` transfers the claimed record to the lowest other local player, asserts the owner change and revision bump, transfers it back through the real key, rejects a stale direct call with `settlement.revision_conflict`, and rejects an unowned record locally without drift; the smoke prints `DASHBOARD_TRANSFER status=ok ...`;
- `Shift+X` arms, cancels with another key, re-arms, releases through the real key, asserts `owned=false`/revision bump/checksum change, then rejects the now-unowned record without drift; the smoke prints `DASHBOARD_RELEASE status=ok ...`;
- `Shift+R` opens the overlay with the current name, commits a renamed record through the real path, asserts the revision bump and checksum change, rejects empty/unchanged names locally, rejects a stale revision through the bridge, and cancels with `Esc` while leaving the dashboard open; the smoke prints `DASHBOARD_RENAME status=ok ...` and `DASHBOARD_RENAME_SMOKE ...`;
- `Shift+I` invites the next local player, `Shift+M` cycles member -> builder -> manager, `Shift+Delete` arms/cancels/stale-rejects/removes, and the final detail has no non-owner members with the owner unchanged; the smoke prints `DASHBOARD_MEMBERS status=ok ...` and asserts the member rows/hints in EN/DE;
- markers include `dashboard=ok`, `district_ui=ok`, `policy_ui=ok`, `policy_edit=ok`, `district_select=ok`, `settlement_select=ok`, `settlement_detail=ok`, `dashboard_tax=ok`, `dashboard_tax_projection=ok`, `dashboard_claim=ok`, `dashboard_transfer=ok`, `dashboard_release=ok`, `dashboard_rename=ok`, `dashboard_members=ok`, `heatmap_ui=ok`, `dashboard_member_cap=ok`, and `heatmap_modes=ok`; the script requires all seventeen.

Final marker:

```text
WORLD_SCENE rooms=4 preview=ok water=ok rotate=ok edits=ok chunk_cells=ok place=ok roads=ok lots=ok settlements=ok build=ok done=ok trades=ok render=ok structure=ok age=ok research=ok tutorial=ok starter=ok named=ok citizens=ok citizen_rows=ok content_i18n=ok content_ui=ok follow=ok citizen_i18n=ok materialization=ok materialization_step=ok materialization_fade=ok movement_scene=ok movement_pool=ok movement_routes=ok movement_lod=ok occupancy=ok industry=ok utilities=ok services=ok economy=ok dashboard=ok district_ui=ok policy_ui=ok policy_edit=ok district_select=ok settlement_select=ok settlement_detail=ok dashboard_tax=ok dashboard_tax_projection=ok dashboard_claim=ok dashboard_transfer=ok dashboard_release=ok dashboard_rename=ok dashboard_members=ok dashboard_member_cap=ok heatmap_ui=ok heatmap_modes=ok hud_i18n=ok hud_body_i18n=ok hud_status_i18n=ok dashboard_body_i18n=ok advisor_i18n=ok advisor_detail_i18n=ok modal_i18n=ok number_i18n=ok traffic=ok select=ok enter=ok return=ok save=ok load=ok guard=ok lifecycle_scene=ok campaign_hud=ok status=ok
```

`smoke_happiness_breakdown.sh` is a separate smoke for the §5.14 bridge query, standalone panel, and world dashboard wiring; it builds the debug extension, runs the fixture twice against an isolated `XDG_DATA_HOME`, requires identical `HAPPINESS_BREAKDOWN` markers and the EN/DE locale table, and covers the fixed factor list, reconciliation tolerance, top-driver tie-break, low-factor remediation/advisor reuse, closed-store/no-world/no-resident unavailable states, read-only checksums and save bytes, focus/pad/Esc/photo/Reduced-motion behavior, EN/DE labels, and ≤120/≤240 pseudo-expanded a11y bounds.

`smoke_policy_editor.sh` is a separate smoke for the standalone §4.2 scene; it does not run the world scene. It requires the bridge CRUD walkthrough (invalid create, create two, list, update, reject an invalid radius, remove both, reject a missing id), deterministic `POLICY_EDITOR*` lines across two runs, and these markers:

```text
POLICY_EDITOR_REJECT code=invalid_radius count=2
POLICY_EDITOR_OVERLAP touching=yes apart=no
POLICY_EDITOR status=ok policies=0 checksum=8cc529a07d1c924f
POLICY_EDITOR_SMOKE OK status=ok policies=0 checksum=8cc529a07d1c924f
```

`smoke_policy_presets_save.sh` is the companion smoke for saved named presets in the same §4.2 editor. It runs `godot/policy_presets_save_smoke.tscn` twice with isolated `XDG_DATA_HOME` directories under `--profile policy_presets_save_smoke`, checks the green EN/DE world table, and requires:
`POLICY_PRESETS_SAVE status=ok checks=138 save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1` and `POLICY_PRESETS_SAVE_SMOKE OK`.
It covers sanitizing/validating names (`empty_name`, `duplicate_name`, `invalid_name`), the 16-preset cap (`preset_limit`), clamp on save/reload, list/apply-pending/Cancel restore, built-in templates intact, polite live status with no Tween, EN/DE and pseudo-expanded ≤120-character a11y names, focus restore on Cancel/`Esc`/pad `B`, pad Confirm, persistent deletion across reopen, and unchanged bridge registry checksum before any explicit Save/Confirm.

`smoke_district_panel.sh` is a separate smoke for the standalone §4.3 scene; it does not run the world scene or the policy editor. It builds the debug extension, imports once with a single retry, runs `--smoke` twice, requires every `DISTRICT_PANEL*` line and the panel checksum to match between the two runs, then runs `--empty` and requires the empty-session marker. It checks the closed settlement layer, the blank-name rejection, the two-settlement/two-policy fixture, the 256 m district summary, the smallest-id containing policy, selection stepping and wrapping, the read-only `seed_mismatch` unavailable state and recovery, and stable repeated refreshes. It also requires `DISTRICT_PANEL_A11Y` and `DISTRICT_PANEL_GAMEPAD` status markers. Markers:

```text
DISTRICT_PANEL status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
DISTRICT_PANEL status=ok settlements=0 selected=none population=0 policy=none checksum=c85a90eb
DISTRICT_PANEL_SMOKE OK status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
```

The script requires `settlements=2 selected=1 population=0 policy=1` for `--smoke` and `settlements=0 selected=none population=0 policy=none` for `--empty`, each with an 8-hex checksum.

`smoke_milestones.sh` runs the world scene's `--milestones-smoke` twice against a temp `XDG_DATA_HOME`, requires identical markers, and checks the locale table. Besides the existing milestone toast contract it covers the §5.13 Next milestone progress row: real bridge empty/populated states, synthetic partial claimed, Ready via `available` and via population threshold, all-claimed, unavailable `—` payloads, EN/DE copy, dashboard open/close/photo hide, the unchanged non-interactive pad chain, and unchanged checksums. It requires `MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1`, `MILESTONE_PROGRESS status=ok checks=<n> next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1`, and `MILESTONES_SMOKE status=ok`.

## 7. Tests

- `core_city::advisor`: 14 tests, including healthy, service shortages, missing stores, budget/debt, bankruptcy ordering, vacancies/unemployment, disconnected roads/long commutes, empty city, and cap/determinism.
- `core_city`: **535 lib tests + 3 doctests**, including 43 district-policy tests.
- Bridge: **142 tests**. Thirty-three district-policy bridge tests exercise the lazy registry, create/update/remove/state, seed mismatch, rollback, placement denial and validation-preview parity, plus the D-030 tax and D-031 service-funding weights through pure payload/helper types; the advisor is covered by the scene smoke.
- Workspace: **1154 tests** (1149 unit/integration + 5 doctests), verified on 2026-11-23 at master `a39a6bd`.
- `cargo run --release -p townsmith-bench --bin city_loop -- --scenario mid` — checksum `623f39c61b71b68a`; the 3.9 matrix is in [[58 - Runner Matrix]].

## 8. Limits

- The **Resources & production** section is read-only over existing stores: stockpile flows use the industry tick's own per-worker output constants and food/resident/day consumption, scaled by the stored power supply share; construction materials report only the existing litres stock (no daily rates are modelled), and per-site stock remains city-wide because primary industry sites do not store individual inventories. Workshops/recipes, imports, and processed goods are not modelled in the core; the section does not invent them. Missing values render `—` with a localized reason, and calls never mutate a store or save field.
- Advisor advice is city-wide; the dashboard District section is read-only and centred by the explicit settlement selector, else `F6` building focus, else the camera (256 m). The Settlements section is a selector plus a read-only detail block, not a per-settlement simulation panel: the block repeats the selected record's identity, the same 256 m district metrics, and the containing policy; there are no per-settlement budgets, taxes, ownership, rename/merge, map view, or drill-down beyond those reads. It does not persist the choice in saves and does not follow a moving citizen. No building drill-down from advice.
- The heatmap is settlement/building/camera-centred (`_heatmap_center_xz`, 512 m), read-only, and does not aggregate cohorts or off-screen districts. It renders Population, Jobs, or Happiness (one at a time) and only nonzero cells; food, water, rest, employment, and housing are not heatmap modes. Headless Godot returns default MultiMesh transform/colour readback, so the smoke validates the deterministic payload-derived value/peak and colour helper instead of reading instance colours. The F7 overlay, metric line, status line, colorblind-safe legend, and unavailable/empty text are localized and pooled through one `MultiMesh`.
- District policies remain a developer-facing data surface plus one placement rule, with two narrow UI consumers. The standalone scene in §4.2 can create, update, remove, and list them; the dashboard's §5.3 compact editor can create a default, remove the containing policy, toggle construction, and step tax/funding, and the focused §5.3 row/modal can edit the containing policy's three zone rates and service funding percentage with explicit Confirm/Cancel, but the dashboard cannot rename, move, resize, or edit an allowlist. The bridge world save persists the registry as an optional `policies` object; neither scene saves or loads directly, and `New session` discards the editor's in-memory registry. The dashboard never shows a policy list, policy overlay, or selection rule beyond smallest-id. The treasury reads the tax and service-funding weights (D-030/D-031); no household, advisor, or other simulation code reads a policy, and saving or loading one applies no immediate tax or funding effect. The only enforcement is the blueprint construction/allowlist gate, which `world_place_blueprint` and the `world_validate_placement` preview share and which uses the smallest containing id; utility and service placement and roads are unaffected.
- The §4.3 district overview is a read-only developer scene, not the dashboard. It lists settlements and samples one fixed 256 m district around each settlement centre; it cannot found, edit, or remove a settlement or policy, does not save or load, and adds no save field, checksum, network message, or simulation effect. Its fixture data exists only in memory, and its panel digest is presentation-only. There is no map view, district selection on the world, per-settlement budget, or drill-down.
- The dashboard settlement selector is presentation-only: it changes which existing derived query is displayed and adds no save field, checksum, network message, simulation effect, permission, or ownership change. Its detail block reuses the same 256 m district and containing-policy reads for the selected record; it adds no per-settlement economy or policy state. It cannot select a settlement on the world map, and settlement names are not localized. It shows the owner id and member rows with roles/permissions, and the §5.9 controls can invite, cycle a role, or remove a non-owner member; D-033's core rules remain authoritative. The separate §5.12 District budgets readout is a read-only monthly attribution by named district policy / settlement fallback; it does not edit budgets, collect revenue, or persist a selection.
- Thresholds are fixed; no difficulty, policy, or player preference.
- The dashboard **Next milestone** row is read-only progress over the existing derived milestone payload; it never claims rewards, changes schedule, or adds a save field. The core still auto-claims on tick, and absence of a population runtime renders `—`.
- The **Happiness breakdown** panel is explanatory only: exactly five contributors (`food`, `water`, `rest`, `employment`, `commute`) reconcile with the reported score, while housing, utilities, civic services, sickness, crime safety, land value, condition, budget, and taxes are diagnostic-only readings with zero weight and do not change simulation happiness. Closed stores render `—` with a reason, thresholds are fixed/diagnostic, and future simulation wiring for diagnostic signals would need its own ADR and tolerance update.
- The dashboard **Service staffing** section is diagnostic only (D-051, Proposed): required staff uses the 100-capacity-units-per-worker formula and assigned staff comes from the last household tick's `staffing` map. It does not change coverage, research, upkeep, health, fire, police, waste, or education; staffing readiness can lag one tick, and the warning covers operational short/empty sites only.
- Advice is not persisted, acknowledged, or suppressed.
- Advisor action rows only focus camera/panels/read-only overlays; they never execute sim/economy/policy mutations, custom routing, or per-citizen actions.
- The dashboard rebuilds the full snapshot plus advisor while visible, throttled to 2 Hz rather than on every HUD update; no incremental caching yet.
- EN/DE covers the HUD, dashboard body, role-player modals, advisor, content names, and numbers; developer-only debug and console text stays English.
- `city.food_shortage`, `city.water_shortage`, `city.power_shortage`, and `city.unhappy` use one code for both critical and warning levels; the severity field distinguishes them.
- The advisor reports debt as information even when the daily net is positive.
- Advisor titles and details are localized by code (`base.advisor.<code>.title`/`.detail`); details use named params and fall back to the bridge English text for unknown codes.

## 9. Next

1. 3.9: runner matrix (early town, mid city, late city) and committed baselines.
2. Add persisted dismissal/acknowledgement history and optional district-level advice; advisor actions cover current building/overlay/panel jumps.
3. Add persisted acknowledgement and a notification history.
4. Finish number formatting, remaining content names, and error-code display.
5. Add editable or actionable per-settlement budgets and policy scoping on top of the dashboard settlement selector and the read-only §5.12 District budgets attribution; the selector and its detail block remain presentation-only, while the compact §5.3 editor covers the district centre.
6. Extend membership controls beyond the local developer roster (D-033 core model accepted; `place_blueprint` enforces `build`; settlement commands and all four permission bits are implemented; claim, tax, transfer, release, rename, invite, role cycle, and remove are wired; Q-112–Q-115 remain open). The server enforces them; the dashboard reads and hides actions.
7. Optionally integrate the §4.3 read-only settlement overview into the dashboard once policies have simulation effects; the standalone scene remains the developer harness and is not the dashboard.docs/100 B-105.hboard and Advisor
project: Townsmith
status: active
updated: 2026-12-28
tags:
  - townsmith
  - phase-3
  - dashboard
  - advisor
  - ui
---

# 57 — Dashboard and Advisor

> [!info] What this note is
> Phase 3.8 adds a city dashboard and a deterministic advisor. The dashboard is an overlay over the world scene; its data sections are read-only except the compact policy editor (§5.3), the in-game district policy rate/funding editor (§5.3), the settlement tax cycle (§5.4), the settlement claim control (§5.5), the settlement transfer control (§5.6), the settlement release control (§5.7), the settlement rename overlay (§5.8), and the settlement membership controls (§5.9), which mutate bridge data through explicit keyboard controls. The advisor turns the derived city snapshot into ranked messages. Neither layer runs simulation or writes a save.

> [!note] Current local surface; production settlement UI is planned
> This dashboard remains the **current local** settlement surface: it reads and mutates the local `TownsmithCore` bridge and never speaks protocol v1. The production connected settlement surface — list/detail/membership/tax/ownership screens, permission-gated controls, gamepad focus, and localized empty/error states — is planned in [[85 - Connected Settlement Surface]] §7. That section is planning only; it does not replace this dashboard, and a local bridge success here is not a server-accepted settlement mutation.

## 1. Scope

In:

- a `city_advisor` bridge call that gathers one city snapshot and returns ranked advice;
- a pure `core_city::advisor` module with stable message codes, severity, title, detail, and named params;
- rules for food, water, power, jobs, vacancies, happiness, commute, roads, construction, debt, and bankruptcy;
- an **Advisor actions** section under the dashboard body that turns every current `city_advisor` message into a focusable keyboard/pad row with one deterministic context action for its code family: nearest relevant utility/industry/service/workplace/home/construction placement (lower placement id breaks an exact distance tie), an F1 dashboard row (Budget breakdown income or loan-service row), a read-only overlay (`utility_lines`, `service_overlay`, `demand_hints`, or the `F7` congestion `traffic_overlay`), or the land-value panel; a row with no concrete target stays focusable but is visibly disabled with `—` and activation is a no-op, never fabricating a target. Up/Down/Tab and the D-pad move focus, Enter/A activates, Esc/B dismisses/returns, Reduced motion snaps any camera focus, photo mode refuses actions, and every action changes only camera/panel/overlay view state (§5.14);
- a `City Dashboard` overlay with population, district, policies, work, wellbeing, services, treasury, industry, roads, and construction sections;
- a read-only **Next milestone** section inside the dashboard body (directly below the Population section) showing the current population, claimed count, and the next unclaimed population milestone in threshold order with its localized name, threshold, percent progress (clamped 0–100%), remaining residents, reward funds, a clear `Ready` state when reached, an all-claimed state, and `—` for absent/unloaded/empty payloads; it adds no bridge mutation, save field, checksum, or focus control (§5.13);
- an expandable monthly **Budget breakdown** under the dashboard body, rendered from the treasury ledger's own categories with signed amounts, ranked utility/service/loan contributors, a `—` fallback for categories with no monthly window, and EN/DE keyboard/pad rows (§5.11);
- a focusable **Loans & debt** section below Maintenance that lists each active loan's original amount, remaining principal, daily interest and payment, next payment, remaining term, projected total, and projected payoff day from the additive `economy_state().loans` rows, shows a localized empty state when no loan is active, and opens a Cancel-default inline confirmation before calling `economy_repay_loan(seed, index, amount)` once; refusals name the reason and change nothing, and it adds no save field or global chord (§5.14);
- a read-only **Zone mix** section inside the dashboard (below the body and above Budget breakdown) showing painted cell counts and percentages for residential, commercial, industrial, park, total zoned cells, and the home/work mix for the selected settlement or the city-wide total; each 4 m cell is attributed to the nearest containing settlement by its centre, the section labels the scope honestly, shows a named `No zoned cells yet` empty state with `—`, is EN/DE and pad-focusable with bounded a11y names, and its `zone_mix_state(seed)` bridge payload adds no save field or checksum (§5.12);
- a read-only **District budgets** section below Zone mix that groups the existing monthly ledger by named district policy (smallest containing id first), falls back to the owning settlement, and adds one explicit outside row when needed; each focusable expandable row shows placement/completed counts, painted-cell mix, resident/business/settlement tax, wages, building/utility/civic upkeep, service funding percent/mean, and net contribution, reconciles to `budget_breakdown(seed)` within floating-point tolerance, reads `—` with a reason when the treasury is closed or construction is unwindowable, has a named empty state, polite expansion announcements, and adds no save field or checksum (§5.12);
- a player-facing **Zone growth** section beside the budget breakdown that reports painted candidate cells, ready/blocked counts, and per-reason blockers from `zone_growth_readiness(seed)` and maps the first ready cell to a matching starter blueprint through the read-only `zone_growth_plan(seed)` query; its focusable **Grow next** action opens a Cancel-default inline confirmation and commits the exact previewed blueprint/cell/rotation through the normal authoritative placement, first-installment charge, construction-site, ledger, and save path, with localized refusal reasons, `—` empty state, EN/DE labels, bounded a11y names, Reduced-motion instant reveal, and photo-mode blocking; a focusable **Auto-grow** opt-in toggle (default Off, persisted per profile as `[gameplay] zone_auto_grow` with no save field/checksum) attempts one ready cell per full simulated game day through the same handler while the simulation runs, with bounded catch-up, polite announcement, HUD status line, and reset on pause/photo/load/new city (§5.12);

- a read-only **Zone growth** section beside the budget breakdown that reports painted candidate cells, ready/blocked counts, and per-reason blockers from `zone_growth_readiness(seed)` with `—` empty state, EN/DE labels, bounded a11y names, and the always-focusable **Auto-grow** toggle as its focus stop (§5.12);
- a read-only **Season & weather** section after Maintenance that shows the current season/day/progress and next-season countdown, weather type/intensity, exact construction-speed/heating-demand effect rows, and three expandable forecast rows from `weather_sim_state()` + `weather_sim_for_day()`; off/missing states show neutral rows naming the toggle or `—` with a reason, rows join the pad chain with the gold focus ring, EN/DE + bounded a11y, Reduced-motion instant, photo-mode hidden, and no store/save/clock/checksum mutation (§5.14);
- an expandable read-only **Happiness breakdown** section after **Budget breakdown** showing the overall resident-weighted happiness, top-driver summary, factor/count summary, and 18 focusable factor rows (five exact formula contributors plus thirteen diagnostic store readings) with value/status/impact, per-row detail (weight, remediation, advisor title), `—`/reason unavailable states, polite live-region announcements, and a world-dashboard focus chain Budget breakdown → Happiness breakdown → Maintenance (§5.14);
- a compact, focusable **Sections** quick-jump index at the top of the dashboard (below the title) that lists visible sections in real top-to-bottom order, jumps focus to the chosen section's first focusable control with Enter/A/Space (Up/Down wrap), omits hidden/absent panels and marks empty/not-focusable ones disabled with a localized reason, announces jumps/refusals politely, hides with photo mode, stays instant under Reduced motion, and adds no save field, checksum, or write (§5.15);
- a read-only **Service staffing** section below Maintenance (`godot/service_staffing_panel.gd`) built from `service_staffing_state(seed)` at the 0.5 s cadence: four focusable kind rows plus per-site lines with required/assigned staff, staffing status, service supply, and uncovered buildings; closed stores and missing workers state show `—` with reason, a populated shortage warns once per signature through the existing toast/history/prefs path, and photo mode/Reduced motion/pad focus follow the dashboard contract (§5.14);
- a read-only **City context** section on the selected-building details card (not the dashboard) that reuses `settlements()`/`settlement_at`, `district_policies_state()` smallest-id containment, and the cached `land_value_state()` row to show the owning settlement, containing district or `Outside`, stored effective policy summary for the building kind, and band/score/rent with `—` + reason for absent stores/values, live refresh, focusable gold-ring rows, polite reveal, EN/DE bounded pseudo a11y, Reduced-motion instant, photo hiding, and no store/save/checksum writes (`BUILDING_CONTEXT`; §5.14, docs/100 B-125);
- a District section that queries `district_summary` around the Mayor camera target or the selected building with a 256 m radius once per dashboard rebuild;
- a Settlements section that lists every founded settlement in stable ascending-id order with name, owner, centre, radius, and a selected marker; `PageUp` / `PageDown` cycle a leading "none" entry plus every settlement, and an explicit selection overrides the District, Policies, and `F7` heatmap centres until cleared; a selected record adds a detail block under the list with its identity, its D-033 ownership/member/role/revision/tax-rate read model, the same 256 m district metrics, the smallest-id containing policy, and the district's completed/construction-site counts; `Shift+T` cycles an owned settlement's tax rate through `settlement_set_tax` (0 → 5 → … → 100 → 0), while unowned records reject locally without a bridge call; `Shift+C` claims the selected unowned record as the local `Mayor` player through `settlement_claim`; `Shift+Y` transfers the selected owned record to the lowest registered local player that is not the current owner through `settlement_transfer`; `Shift+X` releases the selected owned record through `settlement_release` after a second confirming press; `Shift+R` opens a rename overlay for the selected owned record and commits through `settlement_rename`; `Shift+I` invites the next local player, `Shift+M` cycles the lowest non-owner role, and `Shift+Delete` removes the lowest non-owner member after a second confirming press through the bridge membership mutations;
- a Policies section that calls `district_policies_state` once per dashboard rebuild and reports the registered policy count plus the smallest-id policy whose inclusive XZ circle contains the same settlement/building/camera centre, with a compact keyboard editor for that policy (create default, remove, construction toggle, tax ±0.25, service funding ±0.25) through the existing bridge CRUD, plus a focusable **District policy rates** row / `Shift+D` modal that edits the same containing policy's residential/commercial/industrial zone tax rates and service funding percentage through `district_policy_set_zone_tax_rates` and `district_policy_set_service_funding` with live bridge projections, pending old → new values, and explicit Confirm/Cancel;
- an `F6` District focus toggle: camera focus by default, selection focus when a building is selected, with the selected placement's centre as the query centre and an F6 return action; an explicit settlement selection takes precedence over building focus;
- an `F7` district heatmap overlay that queries `district_heatmap` at 512 m / 32 m around the same focus, renders up to 1,024 pooled cells, and shows a localized status/legend line; `Shift+F7` cycles Population, Jobs, Happiness, Congestion, and Road access with a colorblind-safe, luminance-ordered ramp and metric-aware peak values; Congestion reads loaded road edges from `traffic_congestion` and draws one cell per edge midpoint through the same pool; Road access reads whole-city `road_access_state()` classification, draws building markers through the pooled heatmap MultiMesh plus a pooled road layer (neutral main vs red isolated segments), and reports Connected/No road/Isolated road counts with a first-issue location;
- `F1` toggles the dashboard; `Esc` closes it; entering Architect Mode closes it;
- a world-scene smoke that checks the advisor warning, dashboard text, district values and labels, the camera/selection focus toggle, settlement list/selection/precedence/fallback and the per-settlement detail block including the unowned membership line and the owned role-count/tax format, policy count/name/tax/funding/allowlist rendering, compact policy create/toggle/clamp/preserve/remove/reject behavior, localized advisor titles, and the heatmap grid/instance/teardown contract;
- markers `dashboard=ok`, `district_ui=ok`, `settlement_select=ok`, `settlement_detail=ok`, `policy_ui=ok`, `policy_edit=ok`, `district_select=ok`, `heatmap_ui=ok`, and `heatmap_modes=ok`, enforced by `scripts/smoke_world_scene.sh`, plus `ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` from `scripts/smoke_road_access.sh`.

Out:

- player-facing standalone district or per-settlement panels outside the dashboard (the dashboard has one read-only Settlements section that selects one record for the existing 256 m District, containing-policy, and heatmap queries and renders a detail block from those same reads; per-settlement budgets, rename/merge, and drill-down beyond that block remain later; the developer-only policy editor in §4.2 and read-only district overview in §4.3 are separate scenes, not dashboard panels);
- settlement creation or removal in the dashboard (D-033's core model, the server commands, and the bridge mutation API are implemented; the tax-rate cycle, unowned claim, transfer, release, rename, invite, role cycle, and remove are wired here); the Settlements section remains a selector plus a detail block that shows the D-033 owner id and one row per member with role/permissions; the separate `owner` string it also shows remains a display label;
- acknowledged, dismissed, or persisted notifications;
- charts, history, trend lines, or time-series;
- a new standalone dashboard window or dock; the read-only Next milestone row (§5.13) lives inside the existing dashboard body and adds five localized strings, the read-only Zone mix section (§5.12) lives inside the existing dashboard, the focus and settlement controls live inside the existing District and Settlements sections, and the Policies section adds eight read-only strings plus six compact-editor strings while the settlement section adds eighteen selector/detail strings plus three tax-control strings; developer-only debug text stays English;
- automated pause or policy changes outside the compact dashboard editor;
- per-citizen or per-household advice.

## 2. Model

`core_city::advisor` is a pure function over a plain snapshot:

```rust
pub struct AdvisorInput {
    pub population: u64,
    pub housing_capacity: u64,
    pub vacancies: u64,
    pub jobs: u64,
    pub employed: u64,
    pub unemployed: u64,
    pub happiness: f32,
    pub food: f32,
    pub water: f32,
    pub rest: f32,
    pub average_commute_m: f32,
    pub food_supply: Option<f32>,
    pub water_supply: Option<f32>,
    pub power_supply: Option<f32>,
    pub food_stock: f64,
    pub wood_stock: f64,
    pub balance: Option<f64>,
    pub daily_net: Option<f64>,
    pub debt: Option<f64>,
    pub bankrupt: bool,
    pub traffic_components: Option<usize>,
    pub traffic_nodes: Option<usize>,
    pub active_sites: usize,
    pub stalled_sites: usize,
    pub completed_buildings: usize,
}
```

`advise(&input)` returns at most `MAX_ADVISOR_MESSAGES` (12) messages. Messages sort by severity (critical, warning, info) and then by stable code, so repeated snapshots produce identical reports.

A missing service store is treated as zero supply when residents exist: no industry, water, or power is a real shortage, not an unknown. A closed road store is treated as zero road nodes.

## 3. Rules

| Code | Severity | Trigger |
|---|---|---|
| `city.bankrupt` | critical | treasury bankrupt |
| `city.food_shortage` | critical / warning | food supply below 25% / below 99% |
| `city.water_shortage` | critical / warning | water supply below 25% / below 99% |
| `city.power_shortage` | critical / warning | power supply below 25% / below 99% |
| `city.unemployment` | warning | unemployed residents and employment below 90% |
| `city.vacant_homes` | warning | vacant housing while residents exist |
| `city.unhappy` | critical / warning | happiness below 35% / below 55% |
| `city.long_commutes` | warning | average commute above 120 m |
| `city.budget_deficit` | warning | daily net below zero and not bankrupt |
| `city.debt` | info | outstanding loans |
| `city.traffic_disconnected` | warning | more than one road component |
| `city.no_roads` | warning | no road nodes while residents exist |
| `city.construction_stalled` | warning | at least one stalled site |
| `city.construction_active` | info | active sites and no stalled sites |
| `city.no_residents` | info | housing exists but nobody has moved in |
| `city.healthy` | info | no other messages, all services at least 99%, happiness at least 70%, non-negative daily net |
| `city.services_healthy` | info | no other messages, all services at least 99%, happiness at least 70%, no treasury |
| `city.quiet` | info | no other messages and no snapshot |

The advisor is intentionally conservative: one clear message per problem, with a suggested action in the detail. It does not propose a specific tax rate or building.

## 4. Bridge

`TownsmithCore.city_advisor(seed)`:

1. rejects a seed mismatch against the placement store;
2. reads the city ledger;
3. reads utility, industry, economy, traffic, and construction summaries;
4. builds `AdvisorInput` and calls `advise`;
5. returns `{ ok, seed, critical, warnings, infos, healthy, messages[] }`.

Each message is `{ code, severity, title, detail, params }`; `params` carries named values for localized details. The call is derived state: no save field, no checksum, and no change to placements, households, or the treasury. It may refresh the derived utility supply, as `utilities_state()` does. It takes each store lock separately and holds none while calling the next summary.

`TownsmithCore.district_summary(seed, center_x, center_z, radius_m)` returns the same derived metrics restricted to one circular district:

```text
ok, seed, center, radius_m, population, housing_capacity, vacancies,
households, jobs, employed, unemployed, happiness, food, water, rest,
average_commute_m, completed_buildings, construction_sites, checksum
```

It validates a non-negative seed, finite centre, and radius in `0..=1,000,000 m`; rejects placement/population seed mismatches; and takes the world -> construction -> population locks in that order. Only completed sites contribute to the completed metrics; incomplete sites in the radius are counted separately. It is read-only, has no save field, and does not change the city-wide advisor. The dashboard calls it once per rebuild with the Mayor camera target and a **256 m** radius (`DISTRICT_RADIUS_M`), then renders the result in the District section.

`TownsmithCore.district_heatmap(seed, center_x, center_z, radius_m, cell_m)` returns a dense row-major grid for the same query:

```text
ok, seed, cell_m, cols, rows, center, radius_m,
cells:[{x,z,population,housing_capacity,jobs,employed,happiness,food,water,rest}],
checksum
```

The grid is square (`cols == rows`), derived as `ceil(2 * radius_m / cell_m)`, bounded to **4,096 cells**; `cell_m` must be 4–256 m. Cell `x,z` is the cell centre in metres. Placements outside the circle are zeroed rather than omitted, so `cells.len() == cols * rows` always. Only completed sites contribute, households are attributed by home placement, and needs are resident-weighted per cell. Invalid arguments return `ok=false` (`invalid_seed`, `invalid_center`, `invalid_radius`, `invalid_cell_size`, `invalid_grid`, `seed_mismatch`). The call is read-only and adds no save field. The `F7` overlay reads it; see §5.1.

### 4.1 District policy registry (persisted data, placement gate, and treasury weights)

`core_city::policy` provides a `DistrictPolicyStore`; the bridge exposes CRUD over one optional in-memory registry. **This remains a data contract plus three narrow rules, with two UI consumers.** The §4.2 developer scene and the dashboard's Policies section (§5.3) are the only GDScript consumers of these methods. The dashboard calls `district_policies_state` once per rebuild and renders the containing policy; editing is explicit and only through the compact keys, which create, update, or remove the smallest-id containing policy through the same CRUD. Every update re-sends the full record read from the state call. Policy values reach exactly three consumers: the `world_place_blueprint` placement gate in [[42 - World Placement Bridge]], the treasury's home/workplace-weighted tax multipliers (D-030, Proposed), and the treasury's completed-site service-funding weight (D-031, Proposed). Utility upkeep and every other policy field stay inert, and the dashboard never saves or loads a registry. The registry is persisted: `world_save` writes it as an optional `policies` object and `world_load` restores it, while a world without a registry omits the object and keeps its previous JSON and checksums.

Placement enforcement: `world_place_blueprint` resolves the **smallest-id** containing policy with `policy_at` and denies with `policy_construction_disabled` when `construction_allowed` is `false` or `policy_blueprint_not_allowed` when a non-empty allowlist lacks the exact blueprint id. `world_validate_placement` runs the same shared check at the same point after the `.tsbp` request is validated, so the ghost preview and placement return identical codes and the `district policy <id> blocks placing blueprint <id> here` message; a preview that passes cannot fail later on policy. A missing registry, a foreign seed, or a point outside every circle is neutral. The preview stays read-only (no placement, charge, or checksum change). Utility and service placement and roads are not gated.

```text
TownsmithCore.district_policy_create(seed, name, center_x, center_z, radius_m,
    tax_multiplier, service_funding, construction_allowed, allowlist)
  -> { ok, seed, policy }

TownsmithCore.district_policy_update(seed, id, name, center_x, center_z, radius_m,
    tax_multiplier, service_funding, construction_allowed, allowlist)
  -> { ok, seed, policy }

TownsmithCore.district_policy_remove(seed, id)
  -> { ok, seed, id, count, checksum }

TownsmithCore.district_policies_state(seed)
  -> { ok, seed, count, policies:[policy], checksum }
```

A `policy` is `{ id, name, center:[x,z], radius_m, tax_multiplier, service_funding, construction_allowed, blueprint_allowlist:[id] }`, in ascending id order in `policies`. The allowlist is a `PackedStringArray`; the state array is a Godot array of dictionaries. Ids are assigned by the store and never change on update. The registry is created lazily by the first successful `create` for a seed. A failed first create removes the lazy registry again (no empty store is left behind), while a failed create on an open registry keeps it; failed updates leave the record untouched. `seed` must be non-negative. A registry opened for one seed rejects `create`, `update`, `remove`, and `state` with `seed_mismatch` instead of switching seeds. `update`/`remove` on a missing registry or id return `not_found`. `state` for a seed with no registry is not an error: it reports `count: 0`, an empty `policies` array, and checksum `0000000000000000`.

Validated bounds:

| Field | Bound |
|---|---|
| Policies | 4,096 per registry |
| `id` | 1…`i64::MAX - 1` |
| `center` | finite, each axis within ±1,000,000 m |
| `radius_m` | 16–4,096 m, inclusive |
| `tax_multiplier` | 0.25–4.0 |
| `service_funding` | 0–2.0 |
| `name` | 1–64 trimmed characters, no control characters |
| `blueprint_allowlist` | ≤256 namespaced ids, `^[a-z0-9_]+:[a-z0-9_./-]+$` |

Invalid input returns the core error code as `code` (for example `invalid_radius`, `invalid_tax_multiplier`, `invalid_name`, `invalid_allowlist_entry`, `too_many_allowlist_entries`, `full`, `id_exhausted`). The FNV-1a `checksum` covers the format version, seed, next id, and every policy field; it is a deterministic bridge value, not the world-save checksum. The core store validates v1 JSON on load (version, seed, `next_id`, map-key/record-id agreement, and every field) and rejects a registry loaded for a different world seed. Overlapping circles are allowed; `policy_at` returns the smallest containing id. The bridge does not expose a containment call, so the dashboard scans the state array in GDScript: it treats the circle as inclusive, skips non-finite centres and radii, and picks the smallest id when several policies contain the district centre. The construction switch and allowlist are enforced for blueprint placement ([[42 - World Placement Bridge]]); the treasury reads the tax and service-funding multipliers through `PolicyTaxWeights` and `PolicyServiceWeight` (D-030, D-031). Overlap priority beyond smallest-id remains open design work. `core_city::policy_effect` adds pure `effective_policy` / `effect_at` helpers (smallest-id, clamped bases, unrounded rates, empty allowlist = unrestricted); the bridge treasury uses `effect_at` for tax weights, while the dashboard does not call them.

Persistence: `world_save` appends the registry as `"policies": { format_version, seed, next_id, policies }` only when a registry is open, after validating it and its seed. A save without the object is byte-identical to a pre-policy save, and `world_load` then closes the registry (clearing any loaded one). `world_load` rejects a malformed or non-object document with `invalid_json`, a malformed or invalid `policies` member with `invalid_policies`, and a registry whose seed differs from `expected_seed` with `seed_mismatch`; `world_save` reports a foreign seed as `seed_mismatch`, an invalid registry as `invalid_policies`, and a serialization failure as `save_failed`. The world result adds `district_policies` (count) and `district_policy_checksum`, keeping every existing key; both read `0` / `0000000000000000` when no registry is open. The registry is committed to the live slot only after the save file is durable, and only after a complete load has passed every other validation.

### 4.2 Standalone policy editor (developer scene)

**Presets.** The standalone policy editor also offers Residential, Commercial, Industrial, and Balanced templates. They only fill the pending form (tax, funding percent, construction, zone rates); Save/Confirm still owns every write, a manual edit marks the form **Custom values**, and Cancel restores the pre-preset form. Headless contract: `POLICY_PRESETS status=ok checks=55 residential=1 commercial=1 industrial=1 balanced=1 custom=1 cancel=1 pad=1 i18n=1`.

**Saved named presets.** The same editor lists user-saved named presets stored per profile (`user://policy_presets.cfg` for `default`, `user://profiles/<id>/policy_presets.cfg` for a named profile; folder created lazily on first save, never on load). **Save preset** captures the current pending form values (centre, radius, tax, funding percentage, construction, allowlist, and pending zone rates) after sanitizing and validating the name: trimmed/collapsed whitespace, 1–32 printable characters, no control characters, unique case-insensitively, at most 16 entries; refusals use stable `empty_name`, `duplicate_name`, `invalid_name`, and `preset_limit` codes. Numeric fields clamp to the same bridge bounds on save and on reload from a hand-edited file; the versioned `[presets]` config never enters a world save or calls the bridge. **Apply preset** fills pending values only, marks the form as that saved named preset until a manual edit flips to **Custom values**, and Cancel restores the pre-apply form; Create/Save changes/Confirm rates remain the only write paths. **Delete preset** opens an inline confirmation focused on **Cancel**; Cancel/`Esc`/pad `B` leave the list and file unchanged, restore focus to **Delete preset**, and stay open, while Confirm deletes only that profile preset and persists the removal. Saved controls are keyboard/pad reachable in the focus ring, status/prompt announcements are polite live regions, EN/DE labels come from `world_i18n.gd` with no raw keys, a11y names/descriptions stay within 120 characters after pseudo expansion, and all reveals are instant with no Tween (Reduced motion adds no branch). Headless contract: `POLICY_PRESETS_SAVE status=ok checks=138 save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1` and `POLICY_PRESETS_SAVE_SMOKE OK` (`scripts/smoke_policy_presets_save.sh`; isolated temp `XDG_DATA_HOME` + `--profile policy_presets_save_smoke`).

`godot/policy_editor.tscn` (with `godot/policy_editor.gd`) is a developer-only `Control` scene that exercises the §4.1 CRUD over one `TownsmithCore` instance. It runs outside the world scene and the dashboard and is not reachable from either. It is a bridge/validation harness, not a player-facing panel.

- **Toolbar.** Seed field, `Apply seed (new session)`, `Refresh`, `New session`, and a state line (`Seed … · N policies · checksum …`), with an overlap count when any circles overlap. `New session` and `Apply seed` replace the `TownsmithCore` instance, so the bridge's optional registry is dropped with it; nothing is saved or loaded.
- **Policy list.** One row per policy in ascending id order from `district_policies_state`, showing id, name, centre, radius, tax, funding, construction, and allowlist count. Selecting a row loads it into the form. Overlap is reported with a display-only `overlaps #…` suffix; the bridge accepts overlapping circles, so this is a hint, not validation.
- **Form.** Name, centre X/Z, radius, tax multiplier, service funding, construction-allowed, and a comma-separated blueprint allowlist. `Create from fields` creates from the form; `Create default` fills a deterministic radius-64 policy at the next slot of a 160 m ring around the origin and creates it; `Save changes` replaces every mutable field of the selected id; `Remove id` removes by id. Ids are assigned by the store and are never edited.
- **Validation.** The SpinBoxes deliberately allow values below/above their nominal range (`allow_lesser`/`allow_greater`), so the bridge stays authoritative and its stable error codes are testable through the UI. Name and allowlist are free text.
- **Messages.** The footer shows `Create: ok`, `Save failed: invalid_radius (…)`, and similar results with the bridge code, colour-coded; a bridge error never aborts the tool or exits the scene. A failed update leaves the registry and checksum untouched.
- **Numbers and strings.** Display numbers use `WorldI18n.format_int`/`format_float` so the tool already follows the EN/DE number rules. Developer labels and console text stay English; policy names, ids, allowlist entries, and bridge error codes stay verbatim.

Run the editor:

```bash
"${GODOT:-godot}" --path godot res://policy_editor.tscn
```

Headless smoke:

```bash
GODOT=/path/to/godot ./scripts/smoke_policy_editor.sh
```

The script builds the debug extension if it is missing, imports once, runs `res://policy_editor.tscn -- --smoke` twice, and compares every `POLICY_EDITOR*` line between runs. The walkthrough is:

1. A blank-name create returns `empty_name`, leaves no lazy registry behind, and keeps the zero checksum.
2. It creates `Smoke Riverside` (id 1, radius 64 m) and `Smoke Harbour` (id 2, radius 32 m) with centres 96 m apart, so the circles overlap.
3. It checks list order, ids, row text, overlap flags, and a non-zero registry checksum.
4. It updates id 1 and asserts the name, centre, radius, tax, funding, construction flag, two-entry allowlist, unchanged id, and changed checksum.
5. An invalid radius update returns `invalid_radius` and leaves the record, count, and checksum unchanged.
6. It removes both policies, checks the remaining counts 1 and 0, and confirms a second remove of the same id returns `not_found`.
7. It checks the final empty list, cleared selection, `No policy selected`, the zero checksum after removal, and a repeated `district_policies_state` checksum.

Markers (seed 2026, current deterministic walkthrough):

```text
POLICY_EDITOR_STATE empty=0000000000000000 created=98f0522ba97228e4 updated=c7625bf2a3f16749 final=8cc529a07d1c924f
POLICY_EDITOR_REJECT code=invalid_radius count=2
POLICY_EDITOR_OVERLAP touching=yes apart=no
POLICY_EDITOR status=ok policies=0 checksum=8cc529a07d1c924f
POLICY_EDITOR_A11Y status=ok checks=40
POLICY_EDITOR_GAMEPAD status=ok checks=15
POLICY_EDITOR_SMOKE OK status=ok policies=0 checksum=8cc529a07d1c924f
```

The final checksum is the empty-registry checksum after the walkthrough (seed plus the next id), not the world-save checksum. The script requires the exact `POLICY_EDITOR status=ok policies=0 checksum=[0-9a-f]{16}` contract. The scene also exposes screen-reader names and bounded descriptions for the title, list, form fields, buttons, state, and message; list and form title are polite, errors assertive. `accessibility_snapshot()` mirrors the model, and the script requires `POLICY_EDITOR_A11Y status=ok checks=40
POLICY_EDITOR_GAMEPAD status=ok checks=15`. No bridge, policy, or checksum behavior changed.

Gamepad navigation is deterministic and read-only-mirroring: Up/Down steps policy selection in id order with wrap, Left/Right moves a 17-stop focus ring across the list, toolbar, form fields, and form actions, Accept activates the focused control (or re-reads the selected row), and Cancel releases pad focus. Live joypad events route through `_unhandled_input`; the headless smoke uses `gamepad_action()`/`gamepad_snapshot()`. The walk adds no bridge command and leaves the count/checksum unchanged; the script requires `POLICY_EDITOR_GAMEPAD status=ok checks=15`.

### 4.3 Standalone district overview (developer scene)

`godot/district_panel.tscn` (with `godot/district_panel.gd`) is a developer-only, **read-only** `Control` scene over the settlement and district data. It owns one `TownsmithCore` instance and only reads `settlements`, `district_summary` (fixed 256 m radius around each settlement centre), and `district_policies_state`. It runs outside the world scene and the dashboard and is not reachable from either. It cannot found, edit, or remove a settlement, create/update/remove a policy, save, or load; `--fixture` and `--smoke` populate the in-memory bridge through `settlement_found`/`district_policy_create` before the page settles into display, and the page's own controls never mutate the bridge. Ownership is a display label in the list; D-033's core model defines membership and permissions and the server enforces `build` on placement. The overview renders the bridge's read-only membership summary (owner id, member count, role counts, revision), but this scene cannot invite, remove, rename, transfer, or change a role.

- **Settlement list.** One row per settlement in ascending id from `settlements()`, showing id, name, owner, centre, and radius. Selecting a row (or `Previous`/`Next` in id order, wrapping) loads its overview. The panel defaults to the lowest id and never creates a store just by reading: an untouched session reports `open:false`, zero rows, and the empty text.
- **Membership.** The overview reads `owned`, `owner_id`, `members`, and `membership_revision` from `settlements()`. An unowned record shows `Unowned · revision N`; an owned record shows the owner id, member count, role counts in stable sorted order, and the revision. The panel does not resolve display names, edit membership, or apply permissions.
- **Overview.** The 256 m `district_summary` around the settlement centre (`DISTRICT_RADIUS_M`) shows population, housing capacity/vacancies/households, jobs/employed/unemployed, happiness, food/water/rest, average commute, and completed buildings/construction sites. It is derived state, never applied.
- **Containing policy.** It scans `district_policies_state` for the smallest-id policy whose inclusive circle contains the settlement centre (the bridge has no containment call), matching `DistrictPolicyStore::policy_at`. Settlement 2 in the fixture sits outside both fixture circles and reports `No containing policy`.
- **States.** A failed read is displayed in the footer and summary with the bridge code instead of a `push_error` or a retry. A foreign seed is the same read-only `seed_mismatch` path for both the district and the policy state, and the next refresh recovers. Empty and unavailable states never abort the scene.
- **Digest.** The toolbar prints `Seed … · N settlements · selected … · policy … · checksum …`. The 8-hex panel digest is presentation-only FNV-1a over the seed, settlement checksum, selected id, district checksum, and containing policy id; it never enters saves, networking, or simulation.
- **Numbers and strings.** Display numbers use `WorldI18n.format_int`/`format_float`; developer labels and console text stay English. Settlement names, owners, bridge error codes, and policy ids stay verbatim.
- **Accessibility.** Every visible block has an `accessibility_name` and a bounded `accessibility_description`; list, selection, empty state, and status are live regions (polite for reads, assertive for errors). `accessibility_snapshot()` mirrors the model, and `DISTRICT_PANEL_A11Y status=ok checks=8` is printed by the smoke.
- **Gamepad.** Up/Down step the settlement list in id order with wrap, Left/Right focus the Previous/Next paging buttons, Accept presses the focused control (or re-reads the selected row), and Cancel releases pad focus. Every branch is read-only; `DISTRICT_PANEL_GAMEPAD status=ok checks=9` pins the walk and the unchanged bridge checksums.

Run:

```bash
"${GODOT:-godot}" --path godot res://district_panel.tscn
"${GODOT:-godot}" --path godot res://district_panel.tscn -- --fixture
```

Headless smoke:

```bash
GODOT=/path/to/godot ./scripts/smoke_district_panel.sh
```

The script builds the debug extension, imports once with a single retry, runs `--smoke` twice, requires the same `DISTRICT_PANEL*` lines and panel checksum from both runs, then runs `--empty` and requires its marker. The walkthrough:

1. A fresh session starts with the settlement layer closed, zero rows, no selection, no district query, and the empty label visible.
2. A blank settlement name returns `empty_name` and leaves no store behind.
3. It founds `Smoke Alpha` (id 1, radius 512 m at 0,0) and `Smoke Beta` (id 2, radius 256 m at 1,024,0), then creates `Smoke Core` (300 m) and `Smoke Outer` (400 m) around the origin, both containing settlement 1's centre.
4. Selecting id 1 returns an `ok` 256 m district with population 0, a 16-hex district checksum, and containing policy id 1 (smallest id, not id 2).
5. Selecting id 2 still returns an `ok` district but no containing policy, because it is 1,024 m from both circles.
6. `Next`/`Previous` step and wrap in id order.
7. A foreign seed makes both the district and the policy state unavailable (`seed_mismatch`) without a `push_error`; restoring the seed and refreshing recovers id 1's district and policy.
8. Repeated refreshes keep the panel digest and both bridge checksums stable.

Markers (seed 2026, current deterministic walkthrough):

```text
DISTRICT_PANEL_STATE seed=2026 settlements=2 policies=2 selected=1 centre=(0,0) district=8df352d4f9fa3add policy=1 reject=empty_name unavailable=seed_mismatch
DISTRICT_PANEL status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
DISTRICT_PANEL status=ok settlements=0 selected=none population=0 policy=none checksum=c85a90eb
DISTRICT_PANEL_SMOKE OK status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
```

The panel digest is not the settlement, district, or policy checksum; the district checksum is the derived `district_summary` value and the empty marker is the zero-data digest. The script requires `settlements=2 selected=1 population=0 policy=1` for `--smoke` and `settlements=0 selected=none population=0 policy=none` for `--empty`, each with an 8-hex checksum.

## 5. Dashboard

`F1` toggles a right-side panel. It shows:

```text
Population   2 residents / 2 housing (0 vacant)
Next milestone 2 residents · 0 / 6 claimed
             First hundred residents · 100 residents · 2% · 98 to go · +500 funds
District     Settlement focus: Settlement 1
             2 residents · 2 housing (0 vacant)
             2 jobs · 2 employed
             happiness 100% · food 100% · water 100% · rest 100% · commute 0 m
             Within 256 m of the settlement centre · completed buildings only
Settlements  1 founded · selected: Settlement 1
             ▸ 1. Settlement 1 · player · centre 169, 125 · radius 64 m · selected
             PageUp / PageDown: cycle settlements, including none
             Settlement detail
             Settlement 1 · owner player · id 1 · centre 169, 125 · radius 64 m
             Within 256 m · 2 residents · 2 housing (0 vacant)
             2 jobs · 2 employed · 0 unemployed
             happiness 100% · food 100% · water 100% · rest 100% · commute 0 m
             completed buildings 1 · construction sites 0
             Policy at the centre: Old Town · tax ×1.25 · funding 1.10
             construction allowed
             allowlist: 1
Policies     1 registered
             Old Town · tax ×1.25 · funding 1.10
             construction allowed
             allowlist: 1
Jobs         2 (2 employed, 0 unemployed)
Happiness    100% · commute 0 m
Needs        food 100% · water 100% · rest 100%
Treasury     99,979 balance · -21/day · debt 0
Utilities    water 100% · power 100% · food 100%
Civic        school 100% · clinic 100% · fire 100% · police 100%
Roads        2 nodes · 1 edges · 1 components
Construction 0 active · 0 stalled

Advisor
▲ The city is running a deficit — Raise taxes, borrow deliberately, or wait...
```

The District section is local, not city-wide: by default it uses the Mayor camera target as the centre (`_district_center_xz`) and the fixed `DISTRICT_RADIUS_M` of 256 m. With a building selected, `F6` switches the section to **Selection focus**: the centre becomes that placement's `center` XZ, a localized `District focus: selected building` lineage line is added, the radius hint names the selected building, and `F6: back to camera focus` is shown. A second `F6` returns to camera focus. `F6` with nothing selected does not switch focus; it only shows the existing localized select-a-building hint. Clearing the selection (a right-click miss, load, or clear placements) resets the focus to the camera, and a missing or malformed placement also falls back to the camera instead of querying a stale centre. `Esc` is deliberately unchanged: it keeps its existing precedence (stop follow, close the citizen panel, close the dashboard, cancel lot/road mode, clear the modal) and never toggles District focus. It shows resident count, housing capacity and vacancies, jobs and employed residents, population-weighted happiness and food/water/rest needs, and average commute. Counts use `WorldI18n.format_int`; percentages and metres use `format_float`. An empty district renders `—` for happiness and needs instead of a misleading `0%`. When `district_summary` returns `ok=false` (invalid radius, seed mismatch, or a missing store) the section shows the localized `base.ui.dashboard.body.district_unavailable` line plus the focus action when a building is selected; the UI does not log or retry, so a bad query cannot spam the error stream on every 2 Hz refresh.

Colors: critical red, warning amber, info green. `Esc` closes the panel before other modes; entering Architect Mode closes it. While the panel is visible, `_process` drives a refresh accumulator and rebuilds the panel at most every `0.5` s (2 Hz); opening still refreshes immediately, and closing resets the accumulator so a reopen is never stale. This keeps a world HUD update from triggering the full snapshot plus advisor while the panel is visible. A closed dashboard adds no snapshot cost. The advisor is still computed on demand by `city_advisor` on each refresh and is not cached, so dashboard advice can trail the HUD by up to about `0.5` s.

The **Settlements** section is a selector over `settlements()`, rendered directly after the District section, plus a detail block for the selected record and eight write controls: tax (§5.4), claim (§5.5), transfer (§5.6), release (§5.7), rename (§5.8), invite/role-cycle/remove (§5.9). It is not a separate panel and never creates, removes, or saves a settlement. See §5.2 for the list, detail block, keys, precedence, and fallback rules.

The **Policies** section follows the same centre as the District query (`_district_center_xz`: explicit settlement, then selected placement under `F6`, then camera target). `_update_dashboard` calls `district_policies_state(SEED)` exactly once per rebuild and passes the state to `_policies_section`. With no registry the bridge reports `ok=true`, `count=0`, and checksum `0000000000000000`; the section renders the localized count and the no-policy line. When `ok=false` (for example a seed mismatch) it renders the localized `base.ui.dashboard.body.policies_unavailable` line and does not log or retry. Otherwise it scans the returned array for the smallest-id policy whose **inclusive** XZ circle contains the centre (the bridge has no containment call; non-finite centres and radii are skipped), then shows the name, tax multiplier, service funding, construction allowed/blocked, and allowlist count (`—` when the allowlist is empty). The district context stays 256 m for population and jobs; policy containment uses each policy's own radius, so a policy entirely inside that district can be shown or omitted independently of the district counts. **Editing is explicit and keyboard-driven (§5.3):** the keys create, remove, and step the same containing record through `district_policy_create/update/remove`, and every update re-sends the full record from `district_policies_state`, so name, centre, radius, and allowlist stay unchanged unless the action says so. All fourteen policy strings are keyed in EN/DE; policy names, ids, and allowlist entries stay verbatim. Overlap priority beyond smallest-id and every policy effect beyond the placement gate and the treasury's weights remain out of scope. The treasury applies the home/workplace tax weight (D-030) and the completed-site service-funding weight (D-031); the dashboard itself does not compute either. The construction switch and allowlist are enforced by `world_place_blueprint` and `world_validate_placement` previews (see [[42 - World Placement Bridge]]); the dashboard only edits the stored switch.

### 5.1 District heatmap overlay (`F7`)

`F7` toggles a read-only in-world heatmap. It is independent of the dashboard: it does not open, close, or rebuild the panel, and the dashboard District section is unchanged.

**Metric modes.** `Shift+F7` cycles the displayed metric in the order **Population → Jobs → Happiness → Congestion → Road access**. Population and jobs are counted per cell; happiness is resident-weighted and shown as a percentage; congestion is the road graph's `load / capacity` ratio and is shown as a percentage of the fixed 1,000-trip daily edge capacity; road access is a read-only categorical building/road classification described below. The query radius/cell size stay fixed for the four numeric/heat modes, and each mode uses its own normalisation and rebuild key, so switching never reuses the previous mode's colours. The legend reports the active metric, the `Low → High` direction, and the peak for numeric modes. The smokes check all five modes, distinct rebuild keys, EN/DE labels, and teardown. A standalone pad **LB** tap toggles the overlay and **RB** cycles the metric; a shoulder held with a D-pad press remains the camera-preset chord.

**Road access mode.** The fifth mode reads whole-city `road_access_state(SEED)` (core `road_access::classify_road_access`). Completed/placed buildings are classified with the same frontage rule as lots, zone growth, and tourism — `RoadStore::frontage_roads(Placement::frontage_bounds, LOT_ROAD_GAP_M)` — against structural `RoadGraph` components. **Connected** (green marker) has frontage on the main component (most nodes; ties resolve to the smallest node), **No road** (red marker) has no corridor within the standard gap, and **Isolated road** (magenta marker) has frontage only on detached components. Main roads draw neutral grey, isolated road segments draw red in a second pool under `DistrictHeatmap`; both building markers and road segments are bounded at `HEATMAP_MAX_CELLS = 1,024` instances with deterministic ascending-id order. A missing road store is honest: every building reads No road (`Road access: — (no buildings placed)` when empty), never `unavailable`. A building on both main and detached frontage counts as Connected. The HUD shows the specialized status line, metric line, counts (`Connected … · No road … · Isolated road … · total …`), road counts, color legend, a `First issue: #{id} {kind} at ({x}, {z})` representative hint, and a polite <=120-character live a11y legend (clipped after pseudo expansion). Photo mode hides the layer/legend and restores them on exit; the layer is static under Reduced motion; opening, refreshing on the 0.5 s cadence, cycling, or closing changes no placement/road/construction/economy/population/traffic checksum or save. Rows are capped at 2,048 roads / 4,096 buildings with counts covering the whole store; classification is geometric and includes buildings under construction. Smoke: `ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_road_access.sh`; [[100 - Manual Test Checklist]] B-117).


- **Query:** Population, Jobs, and Happiness use `district_heatmap(SEED, center.x, center.z, 512.0, 32.0)`, where the centre is `_heatmap_center_xz()`: the explicitly selected settlement first, then `_materialization_center()` (the selected building or the Mayor camera target). `ceil(1024 / 32) = 32`, so the grid is 32 × 32 = **1,024 cells**, exactly the renderer cap. Congestion uses `traffic_congestion(SEED, center.x, center.z, 512.0, 256)` at the same centre and turns each returned `road_edges[]` record into one cell at the edge midpoint with `value = load / capacity`; congestion v0 routes one Dijkstra per flow, so the overlay caps the deterministic household-id sample at 256 to protect the 2 Hz cadence. Road access uses `road_access_state(SEED)` whole-city (no radius/cell grid); the graph and classification calls are derived and add no save field.
- **Refresh:** opening queries immediately; while visible `_process` refreshes on a `0.5 s` accumulator and marks the HUD dirty so the peak/cell text follows the cadence. Closing frees the pooled node and clears the height/state caches.
- **Render:** one `DistrictHeatmap` root owns one `MultiMeshInstance3D` with a flat `BoxMesh` (`31 m × 0.05 m × 31 m`). The pool grows `instance_count` once and uses `visible_instance_count` for the current nonzero cells, so panning reuses the same buffer. `use_colors` and an unshaded, translucent, vertex-color material tint each cell. In Road access mode the same pool swaps its mesh size to `3.6 m × 0.10 m × 3.6 m` building markers and a lazily created second pooled `MultiMeshInstance3D` (`RoadAccessRoadPool`) under the same root draws slender road boxes scaled to each segment's length/width; both reuse the `HEATMAP_MAX_CELLS` cap and terrain-height cache. Leaving Road access or closing the overlay frees the road pool; closing restores the root to zero children.
- **Cells:** Population, Jobs, and Happiness instance only cells with a positive value; zero cells stay hidden. Congestion instances one cell per loaded edge in range, so an unloaded road never gets a fabricated value. Cells whose sampled `world_height_at` is negative are skipped. Each visible cell sits at `ground + 0.15 m`.
- **Colors:** `metric / peak` interpolates the six-stop colorblind-safe ramp (dark purple → blue → teal → green → yellow) at alpha 0.62–0.74, so the peak cell is the brightest cell rather than the "reddest" and terrain/buildings remain readable. See the Colorblind-safe ramp note below for the stop values and rationale.
- **Bounds:** the pool is capped at `HEATMAP_MAX_CELLS = 1024` instances. The ground cache is keyed by rounded cell centre, capped at 2 × 1,024 entries, and invalidated by `terrain_delta_checksum` so terrain edits cannot leave stale heights.
- **Metrics:** `F7` opens on Population; `Shift+F7` cycles Population → Jobs → Happiness → Congestion → Road access. The four numeric modes normalise by their own positive peak and use the same luminance-ordered ramp; Road access is categorical and uses fixed class colors (green Connected, red No road, magenta Isolated road, grey main roads, red isolated roads) instead of a peak. Happiness and congestion are shown as percentages; population and jobs use integer counts. Congestion's peak is the highest visible edge `load / capacity`, so it matches the brightest rendered cell even when a busier road lies outside the query. Road access reports `—` for its peak/empty state and names the counts instead. The rebuild key includes the metric, so switching modes redraws the bounded pool without leaking instances. Hiding the overlay keeps the chosen metric for the next open.
- **HUD:** one localized status line is always present: `District heatmap: on/off · {cells} cells · peak {peak}` (`cells` is the number of rendered, nonzero cells), plus a metric line such as `Metric: Population · peak 2 · Shift+F7`. When on, a legend line names the active metric and the `Low → High` ramp direction plus the `512 m / 32 m` query, e.g. `Population · Low → High · dark purple to bright yellow · 512 m radius · 32 m cells`. With no data in range the localized empty line replaces the legend detail; a bridge error shows the localized `unavailable` line with its code. Congestion reports `no_roads` when no road store is open and the empty line when the graph has no assigned-worker load. Road access shows its own `Road access: on/off · {buildings} buildings · {roads} roads` status, the metric line with `—`, a `Connected {connected} · No road {no_road} · Isolated road {isolated} · total {total}` count line, `Roads: {main} main · {isolated} isolated`, the fixed-color legend, the honest `No roads yet — every building has no road` line when the store is missing, and `First issue: #{id} {kind} at ({x}, {z})`. The empty city shows `Road access: — (no buildings placed)`. The same legend is mirrored into a zero-alpha polite live region clipped to 120 characters (EN/DE, checked after pseudo expansion).

> [!note] Colorblind-safe ramp
> The overlay interpolates six viridis-like stops: dark purple `#440154` → blue `#414487` → teal `#2A788E` → green `#22A884` → green-yellow `#7AD151` → yellow `#FDE725`. sRGB luminance (`0.2126 R + 0.7152 G + 0.0722 B`) rises monotonically from `0.08` at the low stop to `0.87` at the peak stop, so value order survives red-green deficiency, blue-yellow deficiency, and monochrome viewing; no reading depends on a red/green hue pair. Alpha rises `0.62 → 0.74` (below `0.75`) so terrain and buildings stay visible. The legend spells out the direction and the active metric instead of assuming the player can separate hues: `Population · Low → High · dark purple to bright yellow · 512 m radius · 32 m cells` (EN) and `Bevölkerung · Niedrig → Hoch · dunkles Violett bis helles Gelb · 512 m Radius · 32 m Zellen` (DE). The smoke asserts at least five stops, distinct endpoints and adjacent stops, the alpha window, non-decreasing luminance over 17 samples across `0..1`, and both localized legend labels; it prints `HEATMAP_RAMP ... status=ok` and folds the result into `heatmap_modes=ok`.

### 5.2 Selectable settlements

> [!warning] Five write controls today
> The Settlements section cannot create or remove a settlement. `Shift+T` cycles the selected owned record's tax rate through `settlement_set_tax`; `Shift+C` claims the selected unowned record for the local `Mayor` player through `settlement_claim`; `Shift+Y` transfers the selected owned record to a deterministic local recipient through `settlement_transfer`; `Shift+X` releases the selected owned record after a second confirming press through `settlement_release`; `Shift+R` opens a rename overlay for the selected owned record and commits through `settlement_rename`; `Shift+I` invites the next local player as member; `Shift+M` cycles the lowest non-owner role; `Shift+Delete` removes the lowest non-owner member after a second press; everything else is read-only. The `owner` string it lists is a display label; the detail block separately shows the D-033 owner id, one row per member with role/permissions, member count, and membership revision. D-033 defines membership, `build`/`manage`/`tax`/`members`, claims, and transfer; the server enforces `build` on placement and the settlement protocol covers found/list/at/claim/rename/transfer/set-tax/release plus membership edits, and the bridge exposes both read and mutation APIs.

The dashboard **Settlements** section is a read-only selector over the bridge's `settlements()` list. Rows are ordered by ascending settlement id (the stable selector) and show id, name, owner, centre, and radius; the selected row is bold, prefixed with `▸`, and ends with the localized `selected`. The section also shows the founded count and the selected name, or localized none/unavailable lines. It never creates, renames, removes, or saves a settlement, and it adds no save field or bridge call beyond the existing `settlements()` read.

`PageUp` / `PageDown` cycle a `none, id1, id2, ...` list in id order and wrap; the keys work only while the dashboard is visible. The leading `none` entry is how the explicit override is cleared. There is no click selection because the dashboard body is a `RichTextLabel`, not a clickable list.

Selection precedence, highest first:

1. **Explicit settlement selection** (dashboard Settlements section).
2. **`F6` building focus** (selection focus) when no settlement is selected.
3. **Mayor camera target**.

The selected settlement drives `_district_center_xz()`, so the 256 m `district_summary` and the smallest-id containing-policy scan use its centre. `F6` still toggles building focus, but while a settlement is selected the district and policy centres stay on the settlement, the localized `Settlement focus: {name}` lineage replaces the building-focus lineage, and the `F6` action line is suppressed. Clearing the settlement restores the previous building/camera focus. `F7`, when visible, uses `_heatmap_center_xz()`: settlement centre first, then the selected building, then the camera; the `512 m / 32 m` query is unchanged. Selecting or clearing a settlement refreshes an open dashboard and an open heatmap immediately.

Selection is runtime UI state, not a save field. It survives dashboard rebuilds (2 Hz) and `F6` while the id exists. After a world load, `_rebuild_settlements` revalidates the id: a settlement that was removed, or a foreign or malformed id, clears to no settlement and the query falls back to `F6`/camera without a stale centre. `Shift+N` (clear settlements) also clears the selection.

**Detail block.** While a settlement is selected, the Settlements section appends a read-only block below the list and the `PageUp`/`PageDown` hint. It uses only the payloads the dashboard already queried this rebuild, so it adds no bridge call, payload field, save field, or checksum:

| Line | Source |
|---|---|
| `Settlement detail` + name/owner/id/centre/radius | the selected `settlements()` record |
| `Members — · revision N` (unowned) or `Owner #id · N members · revision N · role count ... · tax N%` (owned) | the same record's D-033 membership read model: `owned`, `owner_id`, `members`, `membership_revision`, `tax_rate`; role counts are sorted by role name |
| `Within 256 m · residents · housing · vacant` | the dashboard's `district_summary(SEED, settlement centre, 256)` |
| jobs · employed · unemployed | same district payload |
| happiness · food/water/rest · commute | same district payload; `—` for happiness/needs when population is 0 |
| completed buildings · construction sites | same district payload (`completed_buildings`, `construction_sites`) |
| policy name · tax · funding, construction allowed/blocked, allowlist count | the smallest-id policy whose inclusive circle contains the settlement centre, scanned from `district_policies_state` |

The block is presentation only: it never creates or removes a settlement or policy; the separate membership controls above change membership, roles, and permissions, while the block itself only renders them. It does not compute a per-settlement budget or simulation state; the only tax computation is the read-only D-039 projection line. The separate `Shift+T` control changes only the stored tax rate; `Shift+C` changes only ownership of an unowned record; `Shift+Y` changes only ownership of an owned record; `Shift+X` clears ownership and members only after the second press; `Shift+R` changes only the stored name. Neither collects revenue; the projection is a read-only D-039 preview and changes none of the detail block's stored values. The district counts are the same values the District section shows while the settlement is selected, repeated inside the settlement section for a single-record read. An empty population renders `—` for happiness and needs rather than a fake `0%`; the completed-buildings line is omitted if a payload ever lacks `completed_buildings`/`construction_sites`, rather than inventing a zero.

Clearing rules:

- `none`, a removed id, or a malformed/foreign id clears the selection through `_validate_settlement_selection`, so the block is not rendered at all and the section falls back to the list/none text.
- `district_summary` `ok=false` (invalid centre/radius or a foreign-seed `seed_mismatch`) keeps only the identity line and shows the existing localized `base.ui.dashboard.body.district_unavailable`; no district number survives.
- A `district_policies_state` `ok=false` keeps the identity and district lines and shows the existing localized `policies_unavailable` for the policy line only.
- A payload whose `center` does not match the selected settlement centre (malformed or stale state) is treated as unavailable, so values never render under the wrong header.
- Repeating the same selection rebuilds the identical block; the smoke compares the full dashboard text after a `none` → same-id cycle.

All seven new strings are keyed in EN/DE under `base.ui.dashboard.body.*`: detail title, identity, district, jobs, buildings, containing policy, and no-containing-policy. The world table floor is now **333** keys. The membership summary is one compact read-only status line built from the selected record: unowned records show `Members — · revision N`; owned records show the owner id, member count, role counts in stable sorted role-name order, the revision, and the data-only tax rate. It adds no member list, role, or permission control.

All ten selector strings are keyed in EN/DE: section title, founded count, none/unavailable, row, selected row, focus line, focus hint, and the `PageUp`/`PageDown` hint. Settlement names, owners, ids, and centres stay verbatim.


The Settlements section also exposes screen-reader proxies for the list, selected detail, and settlement status/error. List and detail are polite; errors are assertive. `accessibility_snapshot()` is scoped to those three, and the world-scene smoke requires `DASHBOARD_SETTLEMENT_A11Y status=ok checks=10`. Visible dashboard text and checksums are unchanged.

### 5.3 Compact dashboard policy editing

The dashboard edits only the **smallest-id policy whose inclusive XZ circle contains the district centre** (`_district_center_xz`: explicit settlement, then `F6` selected building, then the camera). There is no policy list selection; the read-only portion of the section already names the target. The keys work only while the dashboard is visible in Mayor Mode, so they do not collide with the existing world, camera, or dashboard bindings.

| Key | Action | Bridge call |
|---|---|---|
| `P` | create a default policy at the centre | `district_policy_create` |
| `Shift+P` | remove the containing policy | `district_policy_remove` |
| `J` | toggle `construction_allowed` | `district_policy_update` |
| `[` / `]` | `tax_multiplier` ∓/± 0.25, clamped 0.25–4.0 | `district_policy_update` |
| `,` / `.` | `service_funding` ∓/± 0.25, clamped 0–2.0 | `district_policy_update` |

The default create is deterministic: radius 64 m, tax 1.0, funding 1.0, construction allowed, empty allowlist, and the name `District {n}` for `n` = live policy count + 1. The bridge assigns the id, so a fresh registry creates id 1. `P` at a centre already covered by an older smaller-id policy creates a second record but leaves editing on the smaller id; overlapping circles are legal.

Every update rebuilds the full request from the state record: `name`, `center`, `radius_m`, and `blueprint_allowlist` are copied unchanged unless the action names them (no compact action changes them), and a missing or mistyped field rejects locally as `invalid_record` instead of inventing a value. Numeric steps snap to 0.01 after the 0.25 step; a step that clamps back to the current value sends nothing. A failed call shows the localized `base.ui.policies.failed` line with the bridge `error_code` and leaves the registry, the containing record, the dashboard text, and the world/population/construction checksums unchanged; the smoke exercises this with a foreign-seed `district_policy_update`. A successful call shows a localized created/updated/removed line and refreshes the dashboard immediately.

The footer adds the localized `base.ui.dashboard.policy_hint` line: `P create · Shift+P remove · J build · [ ] tax · , . funding · Shift+D rates`. The dashboard policy strings are keyed in EN/DE under `base.ui.policies.*`, `base.ui.district_policy.*`, and `base.ui.dashboard.policy_hint`; the world table floor is **2272** keys. The standalone §4.2 editor remains the full form for name, centre, radius, allowlist, and direct validation testing.

#### In-game zone tax rate and service funding editor

The dashboard appends a focusable **District policy rates** row (`dashboard_policy_button`) below the dashboard body. The row shows the containing policy's current residential/commercial/industrial zone rates (default neutral `100%`, clamped `50–150%`) and service funding percentage (`service_funding_percent`, `50–150%`), or the localized no-policy / unavailable line. `Enter`/pad `A` on the row or `Shift+D` while the dashboard is visible opens the focused modal (`godot/district_policy_panel.gd`). The modal edits the same smallest-id containing policy for the current district centre (explicit settlement selection, else `F6` building focus, else camera target).

Editing rules:

- Four focusable rows: Residential rate, Commercial rate, Industrial rate, and Service funding. Their pending values start from the stored record; an out-of-band legacy funding value starts clamped so Confirm can normalise it.
- Keyboard `Up`/`Down` or `Tab`/`Shift+Tab`, and pad D-pad up/down, move through the four rows, Confirm (only when changed), and Cancel, with a gold focus ring and wrap. Keyboard `Left`/`Right` and pad D-pad left/right step the focused value by 5 within `50–150%`. Stepping past a bound leaves the bound in place and shows a localized clamp reason naming the row and `50–150%`.
- A changed row shows `old% → new%`; unchanged rows show `value%`. `Confirm` is disabled until at least one value differs from the stored record; `Cancel` is always reachable. `Enter`/Space or pad `A` activates the focused Confirm/Cancel; `Esc`/pad `B` or Cancel discards pending edits and closes; reduced-motion reveals the panel instantly.
- Live projections are read-only bridge calls: `district_policy_zone_projection(seed, id, res, com, ind, 1000, 500)` supplies the monthly tax-income line (the same fixed reference base as the standalone editor), and `district_policy_service_funding_projection(seed, id, funding_percent, base_per_day)` supplies the civic-upkeep line. `base_per_day` comes from the existing `budget_breakdown(seed)` `service_funding` line divided by its month days; a closed or unavailable breakdown shows the unavailable line instead of a fabricated base.
- Previewing never writes a store or save. The modal reads no live mutation path except Confirm: Confirm sends only changed values through `district_policy_set_zone_tax_rates` and/or `district_policy_set_service_funding`; an unchanged request returns `unchanged` with no bridge call. A failure keeps the panel open, shows the localized error code, and rolls back an earlier rate setter if the funding setter fails. Success refreshes the dashboard row/sections and closes with focus back on the dashboard row.
- Neutral policies remain neutral: leaving every value at `100%` and confirming writes nothing, keeps byte-identical saves, and omits `zone_rates` from the policy JSON. Changed rates/funding persist through `world_save` / `world_load`. The panel is closed and added to the photo-mode hidden HUD list.
- Every label is keyed in EN/DE under `base.ui.district_policy.*`; no raw key or `!base.ui.` fallback appears. Screen-reader names/descriptions are capped at 92 raw characters so the 130% pseudo-locale expansion stays within 120 characters. The live region is polite.
- Headless contract: `DISTRICT_POLICY_UI status=ok checks=68 res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1` via `scripts/smoke_district_policy_ui.sh` (two identical runs, temp `XDG_DATA_HOME`, EN/DE table check). The world-scene smoke remains unchanged and green.

### 5.4 Settlement tax control (`Shift+T`)

`Shift+T` cycles the selected settlement's stored `tax_rate` by 5 percentage points: `0 → 5 → 10 → … → 100 → 0`. It works only while the dashboard is visible, a settlement is selected, and the record is owned. Plain `T` stays the policy-tax control, so the existing binding is unchanged.

The detail block also shows a read-only projected local multiplier using the pure D-039 helper: `Projected local multiplier: x1.05 (preview, D-039 accepted)`. It is a display-only preview of the proposed composition, has no treasury or save effect, and is hidden if the bridge rejects the rate. D-039 and Q-121/Q-122 remain Proposed/Open.

The control calls the bridge `settlement_set_tax(settlement_id, rate)`. The bridge uses the record's current `owner_id` as the local actor and enforces D-033's `tax` permission, ownership, and revision rules. A successful call refreshes the settlement list/detail in place, keeps the same selected id, and shows `Settlement tax: N% · checksum <hex>`. A bridge rejection shows `error_code: error` and leaves the displayed rate unchanged; an unowned record is rejected locally as `settlement.unowned` with no bridge call and no mutation.

The dashboard stores no tax collection state and adds no save field. The rate remains data-only until the treasury consumer lands; the city-wide economy is unchanged by this control. The new success/error strings are English literals for now; keying them in EN/DE is a follow-up because this slice was scoped away from `world_i18n.gd`.

### 5.5 Settlement claim control (`Shift+C`)

`Shift+C` claims the selected unowned settlement for the local developer player. It works only while the dashboard is visible and a record is selected; plain `C` remains the crew toggle. The dashboard registers the name `Mayor` once through the local bridge `players_register` API, caches the stable id, and calls `settlement_claim(settlement_id, player_id, membership_revision)` with the selected record's revision.

An owned record is rejected locally as `settlement.already_owned` with no bridge call. Success refreshes the list/detail in place, keeps the same selected id, and shows `Claimed settlement #id as player #id · checksum <hex>`; a bridge rejection shows the stable code/message and leaves state unchanged. The local registry is process-scoped and is not server authentication. Invite, set-role, remove, and role/permission views remain follow-ups.

### 5.6 Settlement transfer control (`Shift+Y`)

`Shift+Y` transfers the selected owned settlement to a deterministic local recipient. It works only while the dashboard is visible and a record is selected; plain `Y` remains the research action. The dashboard ensures `Mayor` is registered, then picks the lowest registered player id that is not the current owner; if no other id exists it registers `Builder` once and retries. It calls `settlement_transfer(settlement_id, recipient_id, membership_revision)` with the selected record's revision.

### 5.7 Settlement release control (`Shift+X`)

`Shift+X` releases the selected owned settlement through the local bridge `settlement_release(settlement_id, membership_revision)`. It is a two-press control: the first press only arms the selected id and shows a localized confirmation; the second press performs the release. Changing the selection, closing the dashboard, or pressing any other key clears the arm without a bridge call. Plain `X` remains the edit-target action. Unowned or unavailable records reject locally, and a stale revision or bridge failure renders the normal `code: message` modal. Success clears ownership and members, bumps the membership revision, keeps the same selected id, and refreshes the list/detail in place. This is a local developer control; it is not the server Admin `settlement_release` command.

Success refreshes the list/detail in place, keeps the selected id, and shows `Transferred settlement #id: player #from -> #to · revision <n>`. The previous owner is demoted to Manager by the core rule. An unowned record is rejected locally as `settlement.unowned` with no bridge call; a bridge rejection (unknown, stale revision, permission) shows the stable code/message and leaves the selection, dashboard text, and store unchanged. The control is local/developer-only and is not a server authentication claim.

### 5.8 Settlement rename overlay (`Shift+R`)

`Shift+R` opens a centered rename overlay for the selected owned settlement. It works only while the dashboard is visible and a record is selected; plain `R` remains the rotation action. The `LineEdit` is prefilled with the current name, and the overlay swallows every other hotkey while open: `Enter` commits, `Esc` cancels, and closing the dashboard or changing the selection dismisses it without a bridge call.

The commit path trims the name, rejects empty (`settlement.name_empty`) and unchanged (`settlement.name_unchanged`) values locally, then calls `settlement_rename(settlement_id, name, membership_revision)` with the selected record's revision. Success hides the overlay, keeps the same selection, refreshes the list/detail in place, and shows the returned name/revision/checksum; a bridge rejection (`settlement.unknown`, `settlement.unowned`, `settlement.revision_conflict`, duplicate name, or permission) keeps the overlay open and renders the stable `code: message` modal. This is a local developer control; it changes only the stored name and does not create, remove, or reassign a settlement.

### 5.9 Settlement membership controls (`Shift+I`, `Shift+M`, `Shift+Delete`)

The selected settlement's detail block now lists the owner id and one row per member with the player id, role, and granted permission tokens, plus the three control hints. Rows come from the same read-only `settlements()` payload; an unowned record keeps the compact `Members — · revision N` fallback and never invents an owner. The detail block shows at most 8 member rows plus an overflow count (the full roster remains in the settlement editor).

`Shift+I` invites the lowest registered local player that is not already a member as `member`, registering `Builder` when the roster only contains the owner. `Shift+M` cycles the lowest-id non-owner member through `member -> builder -> manager -> member`. `Shift+Delete` removes the lowest-id non-owner member with a two-press arm/confirm, cleared by any other key, selection change, or dashboard close. All three re-read `membership_revision` from the selected payload, call the bridge mutation, refresh the list/detail in place on success, and leave local state untouched on a bridge rejection. Member ids resolve to local bridge names when available and fall back to `#id`; the registry is local-only and is never used as server identity. The owner is never a candidate for role change or removal; core permissions, member limits, and revision checks remain authoritative. These are local developer controls, not a server identity claim.

### 5.10 Embedded settlement screen (`F10`)

`F10` opens the production settlement shell as a shared-core overlay. The host calls `configure_shared(core, SEED)` before adding the scene, so list paging, detail, names, mutations, and the D-039 tax projection all read the live world store; no second `TownsmithCore` is created. The overlay owns the keyboard while visible, `Esc` or `F10` closes it, and the dashboard refreshes after close. The standalone `settlement_screen.tscn` still creates its own core when launched directly. The shared-core lifecycle is covered by `scripts/smoke_settlement_embed.sh` (`SETTLEMENT_EMBED_SMOKE status=ok ...`), and the full world smoke remains green.

### 5.11 Monthly budget breakdown

The dashboard's budget area gains an expandable **Budget breakdown** section (`godot/budget_breakdown.gd`) below the rich-text body. It is refreshed by `_update_dashboard` once per existing 0.5 s rebuild with one `budget_breakdown(SEED)` payload; there is no per-frame recompute and no new save field.

The bridge builds the payload from `core_city::budget`, a pure accessor over the treasury's existing rates and the derived city counts. It reuses the ledger's own categories — resident tax, business tax, D-039 settlement tax, refunds, wages, building upkeep, utility upkeep, civic service funding, loan service, and construction — in a fixed income-then-expense order. Amounts are one 30-day game month at the current daily rates, so they match the treasury line's daily rates. District tax and service-funding weights are neutral in this projection, exactly as in `economy_state().daily_net`; applying live policy weights is a separate treasury change.

Income rows render with a leading `+`, expense rows with `−`, and the total is the sum of the available signed rows. When the bridge reports `zones_available`, three additive rows under income split the same resident and business totals by painted mix: `zone_residential` is the whole resident tax, while `zone_commercial` and `zone_industrial` divide the business tax by commercial and industrial cells and their per-zone rates. The zone rows never enter the total; with no zone paint they read `—`. Expanding a row (Enter/A or a click on a focusable row) reveals up to three ranked contributors from data the stores already expose: operational utility sites by kind, operational civic service sites by kind, and outstanding loans. Rows with no split show the localized "No contributor detail" line. A category the ledger cannot window reads `—`, never a fabricated zero: `construction_spent` and refunds are cumulative today, so those two rows report `available=false` until the ledger gains month buckets. A closed treasury renders every row and the total as `—`.

The period line reads `This month · day N of 30` (locale-formatted), and every row's screen-reader name carries the signed amount and the period phrase ("this month, 30 days"). All labels are keyed in EN/DE. The section is keyboard- and pad-navigable: Up/Down moves through the ten category rows plus the three zone rows, Enter/A toggles the focused row, and Down from the last Zone mix row or Up from the first budget row crosses into the Zone mix section; Up from its first row returns to Demand & capacity and Down from its last row enters Budget breakdown. The headless contract is `scripts/smoke_budget_breakdown.sh` (`BUDGET_BREAKDOWN status=ok checks=103 income=4 expense=6 total=1 expand=1 empty=1 pad=1 period=1 zones=1`); it covers both locales, signed amounts, the sum, contributors, the missing-category fallback, node reuse, and pad focus.

### 5.12 Zone mix readout

The dashboard adds a read-only **Zone mix** section (`godot/zone_mix_panel.gd`) below the dashboard text and above **Budget breakdown**. It is refreshed by `_update_dashboard` once per 0.5 s rebuild with one `zone_mix_state(SEED)` payload and the dashboard settlement selection; it never runs simulation, charges, or writes a save. For the selected settlement (or the city-wide total when no settlement is selected) it shows four focusable rows — Residential, Commercial, Industrial, and Park — with painted cell counts and locale-formatted percentages, a total zoned cells line, and the derived home/work mix with park neutral. A settlement or city with no painted cells shows the named localized `No zoned cells yet` empty state with `—` in the rows, total, and mix instead of fabricated zeros; an `ok=false` payload shows an explicit unavailable scope with dashes.

`zone_mix_state(seed)` is a small deterministic read-only bridge query added beside `zone_state(seed)`: it returns `{ ok, seed, cell_m, count, checksum, counts, mix, settlement_count, settlements[] }`, where top-level `counts`/`mix` cover every painted cell city-wide and each `settlements[]` record carries `{ id, name, counts, mix }` for one real settlement in ascending id order. Each 4 m cell is attributed through its world-space centre rounded to the nearest metre and resolved with `SettlementStore::owner_at` (nearest containing settlement, lower id on an exact tie); cells outside every settlement stay in the city-wide totals only. The panel labels the selected settlement scope `cells attributed by centre` and never invents district ids. The query takes no write locks and adds no save field; an empty or neutral city keeps its save bytes and checksums unchanged.

All Zone mix strings are keyed in EN/DE under `base.ui.zone_mix.*` and reuse the existing localized zone names. Rows reuse the gold focus ring and join the pad chain Demand & capacity → Zone mix → Budget breakdown; Accept is read-only. Screen-reader names are clipped to 120 characters after pseudo expansion. The headless contract is `scripts/smoke_zone_mix.sh` (`ZONE_MIX status=ok checks=<n> rows=4 empty=1 percent=1 multi=1 readonly=1 pad=1 i18n=1`); it drives the real bridge and panel across empty, multi-settlement, zero-kind, outside-settlement, unavailable, EN/DE, and pad fixtures.

### 5.12 District budgets readout

The dashboard adds a read-only **District budgets** section (`godot/district_budget_panel.gd`) directly below **Zone mix** and above the District policy rates row / **Budget breakdown**. `_update_dashboard` refreshes it once per existing 0.5 s rebuild with one deterministic `district_budget_state(SEED)` payload; it never runs simulation, charges, mutates a store, or writes a save field.

`district_budget_state(seed)` is a read-only projection over the stores the dashboard already reads. `core_city::district_budget` groups one record per placement, painted zone cell, operational utility/service site, resident, and employed worker by the **smallest-id containing district policy** first (`policy_at` at the placement/site point or cell centre); when no policy covers it, the location falls back to the **owning settlement** (`owner_at` on the rounded centre, nearest centre with lower-id tie) and finally to one explicit `outside` bucket. Every policy row is listed; a settlement row appears only when it receives at least one item; the outside row appears only when something lands outside both layers. Rows sort districts by ascending id, then settlements, then outside. Placement/site attribution uses the raw centre for policies and the rounded centre for settlements; zone cells use their world centre (`cell_center_world`) for both, matching `zone_mix_by_settlement`.

Monthly arithmetic reuses `core_city::budget::monthly_budget` for every row and for the citywide attributable reference: one fixed 30-day month at the live treasury rates, with neutral D-030/D-031 weights exactly like `budget_breakdown(seed)`. Each row reports `placement_count`, `completed_buildings`, `population`, `employed`, `cells { residential, commercial, industrial, park, total }`, `utility_sites`, `service_sites`, `service_funding_percent` (the stored policy percent, or the mean resolved funding percent over that row's operational service sites for a settlement/outside row), per-day `utility_upkeep_per_day`/`service_upkeep_per_day`/`settlement_tax_per_day`, and monthly `resident_tax`, `business_tax`, `settlement_tax`, `wages`, `building_upkeep`, `utility_upkeep`, `service_funding`, `income_total`, `expense_total`, and `net_contribution`. `net_contribution = income_total - expense_total`, where income is resident + business + settlement tax and expense is wages + building + utility + civic upkeep. `service_funding` is the raw monthly civic upkeep (operational service sites) so it matches the existing budget breakdown's neutral line; the funding percent is displayed beside it for context. `loan_service` stays a citywide cost excluded from every row and from net contribution; construction and refunds have no monthly ledger window and stay absent with reason `no_monthly_window` (the panel renders `—` and the reason, never `0`). `settlement_tax` uses the treasury's stored `settlement_tax_per_day` line (the same number `budget_breakdown` reports) and attributes its home/workplace shares through the existing `settlement_tax_basis` min/max owned settlements, so the rows sum to the citywide settlement tax. The payload includes `reconciles` (true when every attributable citywide line matches the row sums within `1e-6` relative/absolute tolerance) plus the citywide reference under `city`.

A closed treasury keeps the group counts, mix, and funding metadata but omits all monthly amounts and sets `open=false`; the panel shows `—` and the visible reason `Amounts unavailable: treasury is closed`. An empty or neutral no-district world reports no rows (the panel shows `No named districts or settlements yet`) or only the outside row when it has a placement; the query changes no store checksum and keeps neutral/empty save bytes identical. A failed/foreign-seed read shows the localized unavailable scope plus the bridge code. The payload adds no save field, checksum, or schema change.

The panel builds a bounded pool of eight expandable row blocks once in `_init()` and `refresh()` rewrites text/visibility/a11y only (no per-refresh node allocation). Each row is a focusable button with the shared gold focus ring; Up/Down (D-pad) moves and wraps, Enter/Space/A or click expands the row immediately into 11 detail lines (mix, placements/residents/employed, resident/business/settlement tax, wages, building/utility/civic upkeep with funding percent, construction `—` plus reason, net contribution) in an accordion, and expansion writes a polite zero-alpha live-region announcement. There is no Tween, so **Reduced motion** is inherently instant. When more than eight rows exist the panel shows a localized overflow count and the payload still carries every row. Focus order is Zone mix → District budgets → District policy rates row / Budget breakdown (and back); rows with no data are skipped by the focus chain. All 35 new strings live under `base.ui.district_budget.*` in EN/DE (world table floor **2520**); row/description a11y names stay within 120 characters and every English key stays within the pseudo-locale length budget. The headless contract is `scripts/smoke_district_budget.sh` (`DISTRICT_BUDGET status=ok checks=<n> rows=1 reconcile=1 funding=1 empty=1 readonly=1 pad=1 i18n=1`), covering a real bridge fixture (district, settlement fallback, outside, utilities, school, settlement surcharge), exact reconciliation to `budget_breakdown(seed)`, closed/empty/unavailable states, EN/DE labels, pad focus, polite live region, node reuse, and unchanged save bytes/checksums.

### 5.12 Zone growth readiness and Grow next

The dashboard's budget area gains a **Zone growth** section (`godot/zone_growth_panel.gd`) below the budget breakdown. `_update_dashboard` refreshes it once per 0.5 s rebuild with one `zone_growth_readiness(SEED)` payload and one `zone_growth_plan(SEED)` payload from `core_city::zone_growth`; there is no per-frame recompute and no new save field. The bridge evaluates painted residential, commercial, and industrial cells (park cells are excluded) in ascending `(x, z)` order, capped at 2048 cells with a `truncated` flag. Road frontage uses the existing road width and lot road gap, demand comes from the `city_summary()` housing/jobs gaps, water/power coverage uses operational utility site radii, and service sites only raise the bounded score.

Each cell carries its snapped `(x, z)` and kind, a `ready` flag, a priority reason (`no_road` → `no_demand` → `no_water` → `no_power` → `ready`), optional `road_distance_m`, coverage booleans, and a `0..=1` score. The section shows `Painted cells · ready · blocked`, the four blocker counts, a localized `—` empty state, and bounded (≤120 chars) screen-reader names.

`zone_growth_plan(seed)` is the deterministic read-only growth query. It orders ready cells by score descending then `(x, z)` ascending and maps each kind to a matching available starter blueprint: residential prefers the Cottage and falls back to the smaller Tent, while commercial and industrial share the Workshop (the catalog's `Industry` category covers both). It validates the starter's footprint at the snapped 4 m cell centre with the same terrain, water, slope, overlap, district-policy, and age/structure rules as `world_validate_placement`, trying rotation `0` then `90` (180/270 duplicate those footprints), and compares the treasury (or a fresh treasury's starting balance) with the first construction installment. The payload returns `{ ok, seed, cell_m, status, reason, can_grow, total, ready, blocked, truncated, placement_error, candidate }` with stable status codes `ready`, `no_painted_cells`, `no_ready_cells`, `no_blueprint`, `no_valid_placement`, `insufficient_funds`, and `bankrupt`; a candidate carries `{ x, z, kind, score, starter_id, blueprint_name, center_x, center_z, rotation_deg, footprint, bounds, material_cost, installment_cost }`. The query mutates no store, adds no save field, writes no starter package, and leaves the readiness marker and payload unchanged. With **Auto-grow** Off (the default), no simulation tick spawns buildings and an existing world without player action stays byte-identical.

The section renders the next candidate line (localized blueprint, cell, rotation, first installment) and a focusable **Grow next · cost** button only when the plan is affordable and valid; empty, refused, or unavailable plans keep the disabled button non-focusable so the empty/dashboard focus chain is unchanged. When a candidate exists, Down from the last budget row enters Zone growth, Up returns to the budget rows, and Down continues to Maintenance. Pressing **Grow next** (pointer, Enter, or pad A) opens an inline confirmation naming the exact blueprint, cell, rotation, and cost with **Cancel** focused by default; Cancel, Esc, B, or pad B close only the confirmation, keep the dashboard open, restore Grow focus, and mutate nothing. Confirming emits `grow_requested(candidate)` once; the world re-queries the plan, refuses a stale candidate with `plan_changed` without mutation, resolves `starter_blueprint(seed, id)`, and calls `world_place_blueprint` with the exact previewed centre and rotation, so the normal first-installment charge, construction site, ledger, and save behavior apply. It then refreshes the dashboard/HUD and announces the result through the existing toast; refusals (`no_ready_cells`, `no_valid_placement`, `insufficient_funds`, `bankrupt`, `no_blueprint`, or bridge errors) show a localized reason and leave placements, construction, economy checksums, and save bytes unchanged. Photo mode hides the dashboard and blocks the action; panel and confirmation reveals go through `UiMotion`, so **Reduced motion** is instant.

The section also carries a focusable **Auto-grow** toggle below **Grow next** (default Off, persisted per profile as `[gameplay] zone_auto_grow` in `settings.cfg` through a single-key write that leaves other settings and previews intact; no save field, no save/checksum change). It is always focusable, including empty/refused plans, and toggles with keyboard Enter or pad A/Left/Right; Up/Down move Grow next ↔ Auto-grow and cross to the adjacent dashboard sections without changing the existing confirmation semantics. Toggling updates a zero-alpha polite live region and the HUD status line while On, with EN/DE labels and bounded ≤120-char pseudo a11y names; Reduced motion adds no tween. While On and the simulation is actually running (not D-021 paused, pause overlay, photo mode, loading, settlement screen, or empty), a deterministic debounce driven only by simulated construction-tick seconds (no wall clock or timers) attempts one ready cell per full simulated game day (60 simulated seconds) through `_on_zone_growth_requested`: the same candidate re-query, first-installment charge/escrow, construction site, ledger, toast, dashboard/HUD refresh, and save behavior, never a bypass. A single construction tick consumes at most two cadence slots and drops excess backlog (no runaway in one frame; no duplicate spend per tick); no ready candidate, unaffordable/bankrupt, stale/blocked, or bridge refusal stays enabled and changes nothing until the next cadence. Load/new city/restart/pause/resume/photo entry/exit and toggle changes reset the debounce; loading a save with Auto-grow On never backfills missed days and waits a fresh full cadence. The headless contract is `scripts/smoke_zone_auto_grow.sh` (`ZONE_AUTO_GROW status=ok checks=<n> default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1`).

All new strings are keyed in EN/DE under `base.ui.zone_growth.*` and `base.ui.hud.zone_auto_grow`; the world table floor is now **3055** keys. The readiness contract remains `scripts/smoke_zone_growth.sh` (`ZONE_GROWTH status=ok checks=<n> ready=1 blocked=1 no_road=1 demand=1 empty=1 bounded=1 readonly=1 i18n=1`), the manual action is `scripts/smoke_zone_grow.sh` (`ZONE_GROW status=ok checks=<n> grow=1 ready=1 blocked=1 charge=1 site=1 confirm=1 cancel=1 pad=1 readonly=1 i18n=1`), and automatic growth is `scripts/smoke_zone_auto_grow.sh` (`ZONE_AUTO_GROW status=ok checks=<n> default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1`).

### 5.12 Maintenance batch repair

The dashboard's **Maintenance** section (`godot/maintenance_panel.gd`) sits below **Budget breakdown** and consumes one read-only `world_repair_all_preview(SEED)` payload per existing dashboard refresh. The bridge scans every placement once and returns the eligible completed, damaged items with unique ids, the summed single-repair `total_cost`, and per-reason `skips` (`not_complete`, `at_full_condition`); a zero-eligible batch reports `at_full_condition` (or `not_complete` when only sites are incomplete), and a closed/short treasury reports `treasury_closed`/`insufficient_funds`. The panel formats the eligible count and total cost with the locale formatter and disables **Repair all** with a localized reason when `can_repair` is false.

Pressing **Repair all** opens an inline confirmation that names the exact count and cost and focuses **Cancel** by default. Cancel, Esc, B, or pad B close only the confirmation, keep the dashboard open, and restore focus to **Repair all**. Confirming emits `repair_all_requested` once; the world calls `world_repair_all(SEED)` once, charges the previewed total through the same treasury path as single repair, restores each planned building with the same condition/anchor repair semantics, refreshes the dashboard/HUD, and announces the result through the existing toast and live region. Refusals keep the existing vocabulary and leave placements, treasury, construction, checksums, and save bytes untouched. The action is blocked while photo mode is active (the dashboard owns the hidden surface); panel and confirm reveals go through `UiMotion`, so **Reduced motion** is instant. Down from the last budget row or Up from the first Maintenance control crosses by pad, and the headless contract is `scripts/smoke_repair_all.sh` (`REPAIR_ALL status=ok checks=<n> preview=1 count=2 confirm=1 charge=1 atomic=1 funds=1 persist=1 cancel=1 pad=1 i18n=1`).
### 5.13 Next milestone progress row

The dashboard body includes a read-only **Next milestone** section directly after **Population** (`_milestones_section` in `godot/world_placement.gd`). `_update_dashboard` calls `core.milestones_state(SEED)` once per 0.5 s rebuild and passes that derived payload straight to the formatter; the call takes no writable state and adds no save field, checksum, toast, or second simulation. It renders as plain dashboard RichTextLabel text alongside Population, Age, Research, and Tutorial, so it adds no focusable Control to the keyboard or pad chain.

- **Header line:** current population and claimed count from the payload (`2 residents · 0 / 6 claimed`, locale-formatted).
- **Next unclaimed milestone:** entries are sorted by ascending threshold then stable id, so an unordered payload still picks the lowest unclaimed threshold. The line names the localized `name_key`, threshold, clamped `population / threshold` percentage, remaining residents, and reward (`First hundred residents · 100 residents · 2% · 98 to go · +500 funds`), with EN/DE number formatting (for example `+10.000 Staatskasse` in German).
- **Ready:** if the unclaimed entry has `available=true` or `population >= threshold`, the status reads `Ready` (EN) / `Bereit` (DE) instead of the remaining line; the display never marks the claim itself because the core auto-claims on tick.
- **Complete:** when all six entries are claimed the summary reads `6 / 6 claimed` and the row shows `All milestones claimed.` / `Alle Meilensteine eingelöst.`
- **Unavailable/empty:** a missing, `ok=false`, `open=false` (population runtime not open), malformed, or empty payload renders `—` instead of fabricated residents or rewards.
- **Lifecycle:** the section hides with the rest of the dashboard on `F1`/`Esc` close and in photo mode, and returns when photo mode exits. The row is not exposed as a separate a11y element because it is non-interactive dashboard text; nearby focusable panels keep the existing pad chain.

All five strings are keyed in EN/DE under `base.ui.dashboard.section.milestones` and `base.ui.dashboard.body.milestones_*`; the world table floor is **2505** keys. `scripts/smoke_milestones.sh` keeps the existing `MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1` contract and prints `MILESTONE_PROGRESS status=ok checks=<n> next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1` plus `MILESTONES_SMOKE status=ok` and `MILESTONE_PROGRESS_SMOKE status=ok`; it checks real empty/populated bridge payloads, synthetic partial/ready/complete states, `—` unavailable paths, EN/DE copy, dashboard open/close/photo hide, pad-chain behavior, and unchanged placement/population/construction/economy/road/settlement/terrain checksums.

### 5.14 Advisor actions

The dashboard's **Advisor actions** section (`godot/advisor_panel.gd`) sits after **Maintenance** and mirrors every message in the current `city_advisor(SEED)` report (capped at the bridge's 12) into one focusable row: localized severity/title, context action label, and a bounded (≤120 chars after pseudo expansion) screen-reader name plus detail description and a zero-alpha polite live summary region. The panel itself calls no bridge; the world passes a read-only context from payloads the dashboard already reads, adding `world_placements()`/`construction_sites()` only when a current message needs placement resolution.

The deterministic mapping is by code family:

| Code family | Action target |
|---|---|
| `city.food_shortage` | nearest industry site of kind `farm`/`hunt` (lower placement id tie-break), else disabled `—` |
| `city.water_shortage`, `city.power_shortage` | nearest operational-kind utility site (water/power), else open `utility_lines` overlay |
| `city.school_shortage`, `city.clinic_shortage`, `city.fire_shortage`, `city.police_shortage` | nearest service site of that kind, else open `service_overlay` |
| `city.unemployment` | nearest placement with job slots, else open `demand_hints` overlay |
| `city.vacant_homes`, `city.no_residents` | nearest placement with resident capacity, else `demand_hints` overlay for vacancy and disabled `—` for no residents |
| `city.budget_deficit` | focus Budget breakdown `resident_tax` row |
| `city.bankrupt`, `city.debt` | focus Budget breakdown `loan_service` row |
| `city.unhappy` | open the read-only land-value panel without mutating its cache (tick-free open) |
| `city.long_commutes`, `city.traffic_disconnected` | open the `F7` heatmap on the `congestion` metric (`traffic_overlay`) |
| `city.no_roads` | open `demand_hints` |
| `city.construction_stalled`, `city.construction_active` | nearest incomplete construction site placement (stalled/preferred), else disabled `—` |
| `city.healthy`, `city.services_healthy`, `city.quiet`, unknown | visibly disabled `—` with no target |

Activation is view-only: placement focus selects the placement and moves the Mayor camera through the shared `_fly_camera_to_focus` path (same-frame snap with **Reduced motion**), budget actions focus a row in the existing Budget breakdown, overlay actions enable the read-only overlay, and the land-value panel restores focus to the originating advisor row on Esc/B. Stale placement ids and unknown budget rows are refused; photo mode blocks every action before execution; all store/save checksums and save bytes are unchanged. The existing F1 pad chain extends from Maintenance down into the advisor rows, Up at the first row returns to Maintenance (or Budget last when Maintenance is not focusable), and the row focus style is the shared gold ring. `scripts/smoke_advisor_actions.sh` runs the world fixture twice and prints `ADVISOR_ACTIONS status=ok checks=<n> rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1` plus the locale and pseudo guards; docs/100 B-105.

### 5.14 Read-only minimap layers

The `M` corner minimap (docs/02, docs/100 B-96/B-98/B-82/B-109/B-129) is a compact read-only companion to the dashboard overlays: its focusable **Layer** button, focused `L`, or focused pad `X` cycles **Base** → **Services** → **Traffic** → **Zones** → **Districts** → **Base** without adding a global chord. Base keeps roads, kind-coloured placements, counts, and the Mayor camera marker/cone. Services projects operational utility/civic site radii and served/unserved/no-coverage homes from the same `services_state()` / `utilities_state()` / `world_placements()` reads as `Shift+F`; Traffic colours loaded road edges from the read-only `traffic_congestion` query with an overload/peak legend; Zones paints `zone_state()` residential/commercial/industrial/park cells; Districts draws named district policy circles with deterministic colour-coded fills and distinguishable outlines plus tinted settlement boundary rings from the existing read-only `district_policies_state()` / `settlements()` reads, with district and settlement counts in the compact legend. Missing or empty stores show `—` plus a localized reason rather than invented counts (the Districts empty state reports zero counts with its reason, and failed/missing sources fail closed), reads are lazy per active layer, bounded to 512 roads / 4,096 placements / 256 service sites / 512 traffic edges / 4,096 zone cells / 64 district policies / 64 settlements with aggregated `+N more` overflow, and refreshed on the existing 0.5 s static cadence; nothing writes a store, save, profile, or checksum. The layer choice is session-only and survives hide/show; photo mode hides and restores the panel. `MINIMAP_LAYERS status=ok checks=<n> base=1 services=1 traffic=1 zones=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_minimap_layers.sh`) and `MINIMAP_DISTRICTS status=ok checks=<n> districts=1 settlements=1 legend=1 cycle=1 empty=1 pad=1 readonly=1 i18n=1` (`scripts/smoke_minimap_districts.sh`) sit beside the existing `MINIMAP`, `MINIMAP_VIEW`, and `MINIMAP_RECENTRE` contracts.

### 5.14 Loans & debt early repayment

The dashboard's **Loans & debt** section (`godot/loans_panel.gd`) sits below **Maintenance** and reads the `economy_state()` payload already fetched by the 0.5 s dashboard rebuild; it runs no second simulation and writes no store or save field. When the treasury is open with active loans it lists each row in persisted loan order with the original amount, remaining principal, daily interest, scheduled daily payment, next payment (interest plus scheduled principal), remaining term in days, projected total remaining (principal plus whole-day simple interest), and projected payoff day derived by the bridge. A treasury with no active loans shows `No active loans.` and `—` summary dashes for an unavailable/closed treasury, never a fabricated zero.

Each active row has a focusable **Repay** button that opens an inline confirmation naming the exact charge and resulting treasury and remaining principal; focus defaults to **Cancel**. Cancel, Esc, B, or pad B closes only the confirmation, keeps the dashboard open, and restores focus to the row's **Repay** button. Confirming emits once and the world calls `economy_repay_loan(SEED, index, amount)` once, refreshes the panel/HUD, clears any prior refusal, and announces the localized success through the existing toast, history, and polite live region. A refusal leaves placements, treasury, loans, checksums, and save bytes unchanged, shows the localized reason in the section, and records the localized failure toast. The section is reached by Down from Maintenance and Up from its first row crosses back to Maintenance; Left/Right switch Confirm/Cancel while confirming. Photo mode hides the dashboard section and blocks the action, and Reduced motion makes the confirmation reveal instant. Strings live under `base.ui.debt.*` in EN/DE; pseudo-expanded screen-reader names are clipped to 120 characters. The headless contract is `scripts/smoke_debt_panel.sh` (`DEBT_PANEL status=ok checks=<n> rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1`; docs/100 B-116, docs/101).

### 5.14 Season & weather summary

The dashboard appends a read-only **Season & weather** section (`godot/season_panel.gd`) after **Maintenance**, refreshed inside the existing 0.5 s `_update_dashboard` rebuild from `weather_sim_state()` for the current day and three `weather_sim_for_day(day + offset, seed, enabled)` probes for the forecast. It adds no bridge query, simulation rule, RNG, save field, clock write, or checksum change. Season length and calendar order reuse the existing `weather.gd` constants (`DAYS_PER_SEASON = 30`, `SEASONS = 4`), matching `core_city::weather`; the current row shows season, day of season, elapsed percent, and next-season countdown (`Next: Summer in 30 days`, singular at one day).

The **Weather** row shows type/intensity and the enabled/off state naming **Weather affects simulation**; **Construction speed** and **Heating demand** rows show the bridge's exact modifiers (rain 75%, snow 60%, winter heating 135%, clear neutral, off neutral 100% naming the toggle). Three forecast rows name each day's season, weather, build/heating percentages, and are expandable with Enter/A or a press to reveal day/intensity detail; expansion announces through a bounded polite live region. All seven rows reuse the build strip's gold focus ring and join the pad chain Demand & capacity → Zone mix → policy row → Budget breakdown → Maintenance → Season & weather, with Up returning to Maintenance when its control is enabled or Budget breakdown otherwise. Missing, closed, or invalid payloads render `—` with a localized reason and missing forecast slots read `—` + `No forecast data.` rather than fabricated values; photo mode hides the panel with the dashboard and Reduced-motion reveal/expansion are instant. All new strings live under `base.ui.season.*` in EN/DE and the world table floor is **2516** keys. The headless contract is `scripts/smoke_season_panel.sh` (`SEASON_PANEL status=ok checks=165 season=1 effect=1 forecast=1 next=1 off=1 empty=1 readonly=1 pad=1 i18n=1`) and covers standalone and live-world fixtures, missing/closed/off states, pad navigation, photo-mode hide/restore, EN/DE/pseudo bounds, and unchanged store checksums and save bytes.

### 5.14 Happiness and needs factor breakdown

The dashboard adds a read-only **Happiness breakdown** section (`godot/happiness_breakdown_panel.gd`) after **Budget breakdown** and before **Zone growth**. `_update_dashboard` refreshes it once per existing 0.5 s rebuild with one `happiness_breakdown(SEED)` bridge query; there is no per-frame recompute, no new save store, and no checksum change. The section is built once in `_init()`; `refresh()` rewrites text and accessibility properties only and allocates no nodes.

The bridge payload reuses the exact `core_city::happiness` arithmetic now shared with `Household::happiness` ([docs/50 §2.1](50 - Households and Needs.md)). The five exact factors — `food`, `water`, `rest`, `employment`, and `commute` — are resident-weighted across completed households and sum to the reported `city_summary().happiness` within `RECONCILE_TOLERANCE` (`1e-4`); each row carries its raw value and unit, formula weight, signed contribution (score share, rendered as signed percentage points), status, and remediation key where the status is warn/bad. The other thirteen factors — `housing`, `water_service`, `power_service`, `school`, `clinic`, `fire`, `police`, `health`, `safety`, `land_value`, `condition`, `budget`, and `taxes` — are diagnostic only: they read existing stores, carry `weight = 0` and `contribution = 0`, and are clearly labelled `diagnostic` in the panel and payload. Utility and service supplies come from the cached store fields (the dashboard's existing refresh cadence updates them); health, crime, land-value, building-condition, and treasury values come from their existing stores. A closed or untracked store reports `available = false`, `status = unavailable`, a stable `reason` code, and a localized `reason_key` instead of a fabricated zero. A city with no residents or no world returns the fixed factor list as unavailable with `empty_reason = no_residents` or `no_world`.

The fixed factor list is sorted by id. The top driver is the available exact factor with the largest absolute contribution, ties broken by ascending id. The panel shows `Happiness: N%` (or `—`), a counts line (`18 factors · 5 scored · 13 diagnostic`), the top-driver line, and 18 rows in a vertically wired focus ring. Rows are focusable buttons using the shared gold focus ring; Up/Down move, Enter/A expands or collapses one detail line (accordion), and `ui_cancel` falls through so Esc/B closes the dashboard exactly like the other F1 panels. Expanded detail states the formula weight and impact for exact factors, `Diagnostic only · not in the formula` for diagnostics, the suggested remediation when present, and the existing advisor title when the factor reuses a `city.*` advisor code. Expand/collapse and top-driver/status changes announce politely through a zero-alpha live region; `reveal()` uses `UiMotion`, so Reduced motion is instant. The panel hides and returns with the rest of the dashboard in photo mode. The pad chain is Budget breakdown → Happiness breakdown → Maintenance (Up from the first Happiness row returns to Budget breakdown; Down from the last row enters Maintenance when available, otherwise it wraps inside the section).

EN/DE strings are keyed under `base.ui.happiness.*` (world table floor **2568** keys); all a11y names stay within 120 characters after pseudo expansion and descriptions within 240. The headless contract is `scripts/smoke_happiness_breakdown.sh` (`HAPPINESS_BREAKDOWN status=ok checks=<n> rows=1 reconcile=1 short=1 empty=1 missing=1 readonly=1 pad=1 i18n=1`). The smoke drives the real bridge query, real world fixture, panel, and dashboard focus chain across populated/low/closed/no-world states, EN/DE, pseudo localization, Reduced motion, and photo mode; it asserts every placement, construction, population, economy, utility, service, health, crime, and land-value checksum plus the save bytes are unchanged by repeated queries and dashboard refreshes.
All five strings are keyed in EN/DE under `base.ui.dashboard.section.milestones` and `base.ui.dashboard.body.milestones_*`; the world table floor is **2543** keys. `scripts/smoke_milestones.sh` keeps the existing `MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1` contract and prints `MILESTONE_PROGRESS status=ok checks=<n> next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1` plus `MILESTONES_SMOKE status=ok` and `MILESTONE_PROGRESS_SMOKE status=ok`; it checks real empty/populated bridge payloads, synthetic partial/ready/complete states, `—` unavailable paths, EN/DE copy, dashboard open/close/photo hide, pad-chain behavior, and unchanged placement/population/construction/economy/road/settlement/terrain checksums.

### 5.14 Resources & production panel

The dashboard's **Resources & production** section (`godot/production_panel.gd`) sits below the dashboard body text and above **Zone mix**. `_update_dashboard` refreshes it once per 0.5 s rebuild with one read-only `production_state(SEED)` payload; the bridge aggregates the existing industry, placement, construction, household, utility, and waste stores through the pure `core_city::production::production_overview` helper. The call never ticks, refreshes, creates, or mutates a store and adds no save field or checksum. A closed industry store returns explicit missing rows (`available=false`, `missing=true`, `None`/null amounts and rates, and a reason) rather than fabricated zeros; an open store with no sites reports `empty=true` and a named empty state.

- **Stockpile rows:** wood, food, hides, and construction materials show amount/unit, produced/consumed/net per game day, derived status (`surplus`, `deficit`, `balanced`, `not_modeled`, `missing`), and a `reason` for missing or unmodeled rows. Materials carry the construction stockpile in litres with `not_modeled` rates because the core does not expose daily material flows; wood/food/hides rates reuse `IndustryKind::output_per_worker_day` and `FOOD_PER_RESIDENT_PER_DAY` scaled by the current utility power share.
- **Site rows:** up to 12 industry sites are listed in stable `(placement_id, name, kind)` order with `overflow_sites` counting the remainder; header counts and stockpile flows cover every site. Each row names the placement/building id and name, kind, workers vs job slots, output/work status (`working`, `stalled` under construction, `no_workers`, `no_power`, `missing`), produced/day, and expandable detail with output per day, condition, lifetime produced, and explicit stock `—` (per-site stock is not modelled; the city stockpile is authoritative).
- **Context:** the section also shows food/water/power supply shares from the existing industry and utility stores, and the one-day waste/recycling/uncollected summary when the waste store has state; absent stores render `—` with reasons. Imports and recipe inputs are not modelled by the current core and are not invented here.
- **Interaction and lifecycle:** four stockpile rows plus visible site rows are focusable buttons reusing the shared gold focus ring; Up/Down moves with wrap, Accept toggles one expanded detail row and announces politely through a 120-character-clipped live region, and Cancel passes through to close the dashboard. Row and header a11y names stay within 120 characters and descriptions within 240 after pseudo expansion; EN/DE keys cover labels, kinds, resources, units, statuses, and reasons. The panel hides with the dashboard/photo mode, reveals instantly under Reduced motion, and opening/refreshing leaves placement, construction, population, economy, industry, utility, service, road, and save checksums unchanged. Pad focus chains Demand & capacity ↔ Resources & production ↔ Zone mix.

The headless contract is `scripts/smoke_production_panel.sh` (`PRODUCTION_PANEL status=ok checks=<n> stock=1 sites=1 net=1 stalled=1 empty=1 missing=1 readonly=1 pad=1 i18n=1`).

### 5.14 Service staffing section

The read-only **Service staffing** section (`godot/service_staffing_panel.gd`) sits below **Maintenance** in the F1 dashboard and refreshes once per 0.5 s dashboard rebuild from `service_staffing_state(SEED)`. The bridge call and diagnostic formula are specified in [[62 - Civic Services]] §7.1 and D-051 (Proposed); it changes no store, save field, tick, or checksum. The panel shows one focusable read-only row per kind in school/clinic/fire/police order, with status (`Staffed`, `Short`, `Empty`, `Building`, `Unavailable`, `No sites`), assigned/required workers, supply percent, uncovered buildings, and one non-focusable line per site in kind-then-placement-id order. A closed service store or missing household workers state renders `—` with a localized reason (`No civic service store is open.` / `No household workers state is available.`), never a fabricated zero.

The four kind rows reuse the build strip's gold focus ring and join the dashboard pad chain after Maintenance: Up from row 0 returns to Maintenance (or the budget row when Maintenance is unavailable), Down wraps inside the section, Accept is read-only, and Cancel closes the dashboard. The section hides with the dashboard in photo mode and its reveal goes through `UiMotion`, so **Reduced motion** snaps instantly. While the dashboard is closed, a 1 Hz derived refresh still checks the same payload; a populated city with an operational short/empty kind raises one localized warning toast/history row per distinct `kind:status` shortage signature through `_show_campaign_toast` (existing notification prefs, history, and polite live region, no second announcer). The signature stays quiet across repeated refreshes and the load history reset and clears only when the shortage clears. EN/DE strings are under `base.ui.service_staffing.*`; headless contract: `scripts/smoke_service_staffing.sh` prints `SERVICE_STAFFING status=ok checks=245 staffed=1 short=1 empty=1 missing=1 warn=1 dedupe=1 readonly=1 pad=1 i18n=1` plus `SERVICE_STAFFING_SMOKE status=ok`.

### 5.15 Dashboard sections quick-jump index

The top of the F1 dashboard, directly below the title and above **Demand & capacity**, carries a compact focusable **Sections** index (`godot/dashboard_index.gd`). Each 0.5 s dashboard rebuild refreshes it from the panels' actual visibility and focusability in the dashboard stack order: Demand & capacity → Resources & production → Zone mix → District budgets → District policy rates → Budget breakdown → Happiness breakdown → Zone growth → Maintenance → Advisor actions → Loans & debt → Season & weather → Service staffing. Hidden or absent panels are omitted. A visible panel with no focusable control yet (empty District budgets, empty/blocked Zone growth, Maintenance with no eligible repair, no Advisor rows, no active Loans) stays listed dimmed with that panel's localized reason from its existing read-only API. The index adds only local panel helpers and no new save field or bridge query.

Keyboard/pad reach: when the dashboard opens, focus still starts on the first Demand & capacity row exactly as before. `Home` while the dashboard is open focuses the first index row (catalogued as the fixed world action `dashboard_index` in `godot/keybind_conflicts.gd`; free in the world dashboard context, and listed in the controls references/help), and on a pad Up from the first Demand & capacity row moves focus to the index; `Tab`/`Shift+Tab` also reach its focusable rows as ordinary Controls. Inside the index Up/Down wrap across the listed rows, Enter/A/Space (or a click) jumps focus to the enabled section's first focusable control (`focus_first()` for panels, the dedicated policy row button for Policy), and Esc/B or pad B close the dashboard consistently with every other section. Activating a disabled row does not move focus: it announces the row's reason politely. A stale or hidden jump target is refused the same way, so focus never lands on a hidden or disabled control. The gold focus ring matches the other sections; a zero-alpha polite live region names the focused target or refusal clipped to 120 characters.

Photo mode hides the index with the dashboard and blocks jumps; exiting restores it and its refreshed order. Jumps have no animation or Tween, so Reduced motion is instant by construction (the index exposes `uses_motion() == false`). All strings for the new index live under `base.ui.dashboard.index.*` plus the controls/menu-action labels in EN/DE; screen-reader names stay within 120 characters and descriptions within 240 after pseudo expansion, and row/heading text never leaks raw keys. Opening, refreshing, focusing, jumping, photo toggling, and language switching leave placement, construction, population, economy, road, settlement, and terrain checksums plus save bytes unchanged. The headless contract is `scripts/smoke_dashboard_index.sh` (`DASHBOARD_INDEX status=ok checks=<n> open=1 jump=1 wrap=1 missing=1 pad=1 readonly=1 i18n=1` plus `DASHBOARD_INDEX_SMOKE OK`); docs/100 B-122, docs/101, docs/102 §5.
### 5.14 Selected-building city context

The selected-building **Building details** card appends a read-only **City context** section (`godot/building_detail.gd`, state assembled in `_building_context_state`) with four focusable rows sharing the gold focus ring and pad ring with Close. **Settlement** shows the owning settlement name and id from `settlements()` + `settlement_at` at the placement centre, or `—` with a reason when the layer is not open/unavailable or no containing settlement exists. **District** shows the smallest-id inclusive containing policy name/id from `district_policies_state()` or `Outside`. **Policy** summarizes the same stored record for the building kind (residential -> Residential zone rate; industry -> Industrial; commercial -> Commercial; civic omits the zone rate): zone rate, service funding percent, tax multiplier, and construction allowed/blocked, or `—` + reason outside a district; no new formula or policy rule is added. **Land value** reuses the cached per-placement `land_value_state()` row's score, existing low/fair/high band helper, and monthly rent without calling `land_value_tick` or recomputing, and shows `—` + reason when unassessed or absent. The existing 0.5 s open-card refresh re-reads the bridge so policy/settlement/land changes fill the rows live; reveal announces politely through a bounded live region, Reduced motion snaps instantly, photo mode hides/restores the card, and EN/DE strings live under `base.ui.building_detail.context.*` with ≤120-character pseudo a11y names and ≤200-character descriptions. Opening, refreshing, locale switching, photo mode, and closing change no placement, construction, population, economy, industry, utility, service, waste, settlement, policy, or land-value checksum or save bytes. Headless contract: `BUILDING_CONTEXT status=ok checks=<n> settlement=1 district=1 policy=1 land=1 empty=1 missing=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_building_context.sh`); docs/100 B-125, docs/101.

## 6. Smoke

`smoke_world_scene.sh` now checks:

- the advisor opens with the current seed;
- after house completion and standard taxes, it reports at least one warning and `city.budget_deficit`;
- the report is not marked healthy while the deficit exists;
- the dashboard panel starts hidden, opens with `F1`/`_toggle_dashboard`, contains `Advisor` and `deficit`, then closes;
- `district_summary` around the fixture house at a 256 m radius reports `ok`, population 2, jobs 2, a matching `radius_m`, and finite/non-negative values;
- the District section renders in EN (`District`, `Within 256 m of the camera target`) and DE (`Stadtteil`, `Im Umkreis von 256 m`), contains the fixture population/jobs values, and falls back to the localized unavailable line;
- world, population, and construction checksums are unchanged by the district query;
- `F6` starts in camera focus, switches to selection focus for the fixture building, and the query centre then equals the placement centre with the same population/jobs;
- the EN and DE focus lineage, selected-building hint, and camera-return action render, and a second `F6` restores the camera centre and camera hint;
- clearing the selection while in selection focus returns the query to the camera centre, and the world/population/construction checksums still match;
- an empty world reports a closed settlement layer, zero rows, no selection, the localized `No settlements founded.` line, and the localized unavailable line for a failed read; reading and cycling do not create a store;
- two settlements render in stable ascending-id order, the selected row is marked, and `PageUp`/`PageDown` cycle `none → id1 → id2 → none` deterministically;
- selecting the second settlement moves `_district_center_xz()` and the 256 m district to its centre (population/jobs 0, away from the fixture house), renders the settlement focus line/hint instead of the building-focus lineage, and keeps that centre while `F6` building focus is toggled;
- zero settlements render no detail block; selecting each of two settlements renders its own name, owner, id, centre, radius, district population/housing/vacancies/jobs/employment/needs/commute, completed-building and construction-site counts, and the smallest-id containing policy (name, tax, funding, construction allowed/blocked, allowlist count), with no row, value, or policy bleeding from the other record;
- a foreign-seed `district_summary` (`seed_mismatch`) and an explicit `ok=false` payload keep the identity line and show the localized unavailable line without district values; a malformed centre yields no block; a foreign/missing selected id clears the block and falls back to the camera;
- cycling `none` → the same settlement and rebuilding twice produces identical dashboard text;
- the selection survives repeated dashboard rebuilds and the load-path settlement rebuild, renders in EN and DE without `!base.ui.` leaks, and a foreign id (or selecting a missing id) clears to no settlement and falls back to the camera centre without crashing;
- `F7` uses the selected settlement centre when one is active, then returns to the pinned camera-centred checksum `3cba652232a478a0` when the selection is cleared (the smoke now asserts that pin);
- `F7` starts hidden (zero `DistrictHeatmap` children), opens with no error, and returns a 32 × 32 grid with 1,024 cells, a 512 m radius, and 32 m cells;
- the nonzero cell count equals `heatmap_cells`, the peak matches the bridge cells, the single pooled `DistrictHeatmapPool` node reports the same `visible_instance_count`, the pool stays at or below 1,024 instances, and the checksum is 16 hex characters and repeatable;
- the HUD shows the EN and DE on/off status, the metric-named `Low → High` / `Niedrig → Hoch` legend, the `F7` help text, and the localized empty line when the fixture has no populated cell;
- the ramp exposes six stops with distinct endpoints and adjacent stops, alpha stays inside 0.62–0.74, luminance (0.2126 R + 0.7152 G + 0.0722 B) is non-decreasing over 17 samples across `0..1`, and both EN and DE legend lines name the active metric; the smoke prints `HEATMAP_RAMP stops=6 low_high=diff adjacent=diff alpha=ok luminance=ok legend_en=ok legend_de=ok status=ok` and folds the result into `heatmap_modes=ok`;
- a second `F7` frees the pool and caches and returns the root to zero children;
- `Shift+F7` cycles jobs and happiness; each mode asserts the metric name, a distinct metric-prefixed rebuild key, the payload-derived peak and cell/instance counts, deterministic colour-helper output, and EN/DE labels before wrapping through congestion and road access back to population;
- Road access is covered by `scripts/smoke_road_access.sh`: empty/no-road honesty, connected/no-road/isolated classes, pooled marker+road caps and color mirrors, first-issue legend, polite <=120 a11y under pseudo text, 0.5 s cadence, cycle/hide/reopen, LB/RB pad, photo hiding, Reduced-motion static refresh, and unchanged placement/road/construction/economy/population/traffic checksums; marker `ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1`;
- a fresh registry reports count 0 and checksum `0000000000000000`; `P` creates the deterministic default (id 1, name `District 1`, radius 64 m, tax/funding 1.0, construction allowed, empty allowlist) and the section shows count 1;
- `J` flips `construction_allowed`; `[`/`]` step tax to the 4.0/0.25 clamps and `,`/`.` step funding to the 2.0/0.0 clamps, including the no-op steps at the bounds; every update preserves the seeded name, centre, radius, and one-entry allowlist;
- `Shift+P` removes the containing policy, the count returns to 0, and the section renders the localized no-policy line; a foreign-seed `district_policy_update` shows the localized failure with `seed_mismatch` and leaves the registry checksum/count, world checksum, population checksum, and construction checksum unchanged;
- `Shift+T` cycles `0→5→95→100→0` through the pure helper, rejects an unowned record with `settlement.unowned` and no bridge call, claims an owned fixture and performs a real `5% → 10%` round trip, and leaves the no-selection path inert; the smoke prints `DASHBOARD_TAX cycle=ok ... unowned=ok owned=5->10 checksum=...`;
- `Shift+C` registers the local `Mayor`, claims an unowned fixture through the real input handler (`revision=0->1`), rejects a second claim as already owned, leaves a hidden-dashboard claim inert, and preserves the heatmap/save pins; the smoke prints `DASHBOARD_CLAIM status=ok ... second=rejected hidden=untouched checksum=...`;
- `Shift+Y` transfers the claimed record to the lowest other local player, asserts the owner change and revision bump, transfers it back through the real key, rejects a stale direct call with `settlement.revision_conflict`, and rejects an unowned record locally without drift; the smoke prints `DASHBOARD_TRANSFER status=ok ...`;
- `Shift+X` arms, cancels with another key, re-arms, releases through the real key, asserts `owned=false`/revision bump/checksum change, then rejects the now-unowned record without drift; the smoke prints `DASHBOARD_RELEASE status=ok ...`;
- `Shift+R` opens the overlay with the current name, commits a renamed record through the real path, asserts the revision bump and checksum change, rejects empty/unchanged names locally, rejects a stale revision through the bridge, and cancels with `Esc` while leaving the dashboard open; the smoke prints `DASHBOARD_RENAME status=ok ...` and `DASHBOARD_RENAME_SMOKE ...`;
- `Shift+I` invites the next local player, `Shift+M` cycles member -> builder -> manager, `Shift+Delete` arms/cancels/stale-rejects/removes, and the final detail has no non-owner members with the owner unchanged; the smoke prints `DASHBOARD_MEMBERS status=ok ...` and asserts the member rows/hints in EN/DE;
- markers include `dashboard=ok`, `district_ui=ok`, `policy_ui=ok`, `policy_edit=ok`, `district_select=ok`, `settlement_select=ok`, `settlement_detail=ok`, `dashboard_tax=ok`, `dashboard_tax_projection=ok`, `dashboard_claim=ok`, `dashboard_transfer=ok`, `dashboard_release=ok`, `dashboard_rename=ok`, `dashboard_members=ok`, `heatmap_ui=ok`, `dashboard_member_cap=ok`, and `heatmap_modes=ok`; the script requires all seventeen.

Final marker:

```text
WORLD_SCENE rooms=4 preview=ok water=ok rotate=ok edits=ok chunk_cells=ok place=ok roads=ok lots=ok settlements=ok build=ok done=ok trades=ok render=ok structure=ok age=ok research=ok tutorial=ok starter=ok named=ok citizens=ok citizen_rows=ok content_i18n=ok content_ui=ok follow=ok citizen_i18n=ok materialization=ok materialization_step=ok materialization_fade=ok movement_scene=ok movement_pool=ok movement_routes=ok movement_lod=ok occupancy=ok industry=ok utilities=ok services=ok economy=ok dashboard=ok district_ui=ok policy_ui=ok policy_edit=ok district_select=ok settlement_select=ok settlement_detail=ok dashboard_tax=ok dashboard_tax_projection=ok dashboard_claim=ok dashboard_transfer=ok dashboard_release=ok dashboard_rename=ok dashboard_members=ok dashboard_member_cap=ok heatmap_ui=ok heatmap_modes=ok hud_i18n=ok hud_body_i18n=ok hud_status_i18n=ok dashboard_body_i18n=ok advisor_i18n=ok advisor_detail_i18n=ok modal_i18n=ok number_i18n=ok traffic=ok select=ok enter=ok return=ok save=ok load=ok guard=ok lifecycle_scene=ok campaign_hud=ok status=ok
```

`smoke_happiness_breakdown.sh` is a separate smoke for the §5.14 bridge query, standalone panel, and world dashboard wiring; it builds the debug extension, runs the fixture twice against an isolated `XDG_DATA_HOME`, requires identical `HAPPINESS_BREAKDOWN` markers and the EN/DE locale table, and covers the fixed factor list, reconciliation tolerance, top-driver tie-break, low-factor remediation/advisor reuse, closed-store/no-world/no-resident unavailable states, read-only checksums and save bytes, focus/pad/Esc/photo/Reduced-motion behavior, EN/DE labels, and ≤120/≤240 pseudo-expanded a11y bounds.

`smoke_policy_editor.sh` is a separate smoke for the standalone §4.2 scene; it does not run the world scene. It requires the bridge CRUD walkthrough (invalid create, create two, list, update, reject an invalid radius, remove both, reject a missing id), deterministic `POLICY_EDITOR*` lines across two runs, and these markers:

```text
POLICY_EDITOR_REJECT code=invalid_radius count=2
POLICY_EDITOR_OVERLAP touching=yes apart=no
POLICY_EDITOR status=ok policies=0 checksum=8cc529a07d1c924f
POLICY_EDITOR_SMOKE OK status=ok policies=0 checksum=8cc529a07d1c924f
```

`smoke_policy_presets_save.sh` is the companion smoke for saved named presets in the same §4.2 editor. It runs `godot/policy_presets_save_smoke.tscn` twice with isolated `XDG_DATA_HOME` directories under `--profile policy_presets_save_smoke`, checks the green EN/DE world table, and requires:
`POLICY_PRESETS_SAVE status=ok checks=138 save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1` and `POLICY_PRESETS_SAVE_SMOKE OK`.
It covers sanitizing/validating names (`empty_name`, `duplicate_name`, `invalid_name`), the 16-preset cap (`preset_limit`), clamp on save/reload, list/apply-pending/Cancel restore, built-in templates intact, polite live status with no Tween, EN/DE and pseudo-expanded ≤120-character a11y names, focus restore on Cancel/`Esc`/pad `B`, pad Confirm, persistent deletion across reopen, and unchanged bridge registry checksum before any explicit Save/Confirm.

`smoke_district_panel.sh` is a separate smoke for the standalone §4.3 scene; it does not run the world scene or the policy editor. It builds the debug extension, imports once with a single retry, runs `--smoke` twice, requires every `DISTRICT_PANEL*` line and the panel checksum to match between the two runs, then runs `--empty` and requires the empty-session marker. It checks the closed settlement layer, the blank-name rejection, the two-settlement/two-policy fixture, the 256 m district summary, the smallest-id containing policy, selection stepping and wrapping, the read-only `seed_mismatch` unavailable state and recovery, and stable repeated refreshes. It also requires `DISTRICT_PANEL_A11Y` and `DISTRICT_PANEL_GAMEPAD` status markers. Markers:

```text
DISTRICT_PANEL status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
DISTRICT_PANEL status=ok settlements=0 selected=none population=0 policy=none checksum=c85a90eb
DISTRICT_PANEL_SMOKE OK status=ok settlements=2 selected=1 population=0 policy=1 checksum=aa4860c5
```

The script requires `settlements=2 selected=1 population=0 policy=1` for `--smoke` and `settlements=0 selected=none population=0 policy=none` for `--empty`, each with an 8-hex checksum.

`smoke_milestones.sh` runs the world scene's `--milestones-smoke` twice against a temp `XDG_DATA_HOME`, requires identical markers, and checks the locale table. Besides the existing milestone toast contract it covers the §5.13 Next milestone progress row: real bridge empty/populated states, synthetic partial claimed, Ready via `available` and via population threshold, all-claimed, unavailable `—` payloads, EN/DE copy, dashboard open/close/photo hide, the unchanged non-interactive pad chain, and unchanged checksums. It requires `MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1`, `MILESTONE_PROGRESS status=ok checks=<n> next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1`, and `MILESTONES_SMOKE status=ok`.

## 7. Tests

- `core_city::advisor`: 14 tests, including healthy, service shortages, missing stores, budget/debt, bankruptcy ordering, vacancies/unemployment, disconnected roads/long commutes, empty city, and cap/determinism.
- `core_city`: **535 lib tests + 3 doctests**, including 43 district-policy tests.
- Bridge: **142 tests**. Thirty-three district-policy bridge tests exercise the lazy registry, create/update/remove/state, seed mismatch, rollback, placement denial and validation-preview parity, plus the D-030 tax and D-031 service-funding weights through pure payload/helper types; the advisor is covered by the scene smoke.
- Workspace: **1154 tests** (1149 unit/integration + 5 doctests), verified on 2026-11-23 at master `a39a6bd`.
- `cargo run --release -p townsmith-bench --bin city_loop -- --scenario mid` — checksum `623f39c61b71b68a`; the 3.9 matrix is in [[58 - Runner Matrix]].

## 8. Limits

- The **Resources & production** section is read-only over existing stores: stockpile flows use the industry tick's own per-worker output constants and food/resident/day consumption, scaled by the stored power supply share; construction materials report only the existing litres stock (no daily rates are modelled), and per-site stock remains city-wide because primary industry sites do not store individual inventories. Workshops/recipes, imports, and processed goods are not modelled in the core; the section does not invent them. Missing values render `—` with a localized reason, and calls never mutate a store or save field.
- Advisor advice is city-wide; the dashboard District section is read-only and centred by the explicit settlement selector, else `F6` building focus, else the camera (256 m). The Settlements section is a selector plus a read-only detail block, not a per-settlement simulation panel: the block repeats the selected record's identity, the same 256 m district metrics, and the containing policy; there are no per-settlement budgets, taxes, ownership, rename/merge, map view, or drill-down beyond those reads. It does not persist the choice in saves and does not follow a moving citizen. No building drill-down from advice.
- The heatmap is settlement/building/camera-centred (`_heatmap_center_xz`, 512 m), read-only, and does not aggregate cohorts or off-screen districts. It renders Population, Jobs, or Happiness (one at a time) and only nonzero cells; food, water, rest, employment, and housing are not heatmap modes. Headless Godot returns default MultiMesh transform/colour readback, so the smoke validates the deterministic payload-derived value/peak and colour helper instead of reading instance colours. The F7 overlay, metric line, status line, colorblind-safe legend, and unavailable/empty text are localized and pooled through one `MultiMesh`.
- District policies remain a developer-facing data surface plus one placement rule, with two narrow UI consumers. The standalone scene in §4.2 can create, update, remove, and list them; the dashboard's §5.3 compact editor can create a default, remove the containing policy, toggle construction, and step tax/funding, and the focused §5.3 row/modal can edit the containing policy's three zone rates and service funding percentage with explicit Confirm/Cancel, but the dashboard cannot rename, move, resize, or edit an allowlist. The bridge world save persists the registry as an optional `policies` object; neither scene saves or loads directly, and `New session` discards the editor's in-memory registry. The dashboard never shows a policy list, policy overlay, or selection rule beyond smallest-id. The treasury reads the tax and service-funding weights (D-030/D-031); no household, advisor, or other simulation code reads a policy, and saving or loading one applies no immediate tax or funding effect. The only enforcement is the blueprint construction/allowlist gate, which `world_place_blueprint` and the `world_validate_placement` preview share and which uses the smallest containing id; utility and service placement and roads are unaffected.
- The §4.3 district overview is a read-only developer scene, not the dashboard. It lists settlements and samples one fixed 256 m district around each settlement centre; it cannot found, edit, or remove a settlement or policy, does not save or load, and adds no save field, checksum, network message, or simulation effect. Its fixture data exists only in memory, and its panel digest is presentation-only. There is no map view, district selection on the world, per-settlement budget, or drill-down.
- The dashboard settlement selector is presentation-only: it changes which existing derived query is displayed and adds no save field, checksum, network message, simulation effect, permission, or ownership change. Its detail block reuses the same 256 m district and containing-policy reads for the selected record; it adds no per-settlement economy or policy state. It cannot select a settlement on the world map, and settlement names are not localized. It shows the owner id and member rows with roles/permissions, and the §5.9 controls can invite, cycle a role, or remove a non-owner member; D-033's core rules remain authoritative. The separate §5.12 District budgets readout is a read-only monthly attribution by named district policy / settlement fallback; it does not edit budgets, collect revenue, or persist a selection.
- Thresholds are fixed; no difficulty, policy, or player preference.
- The dashboard **Next milestone** row is read-only progress over the existing derived milestone payload; it never claims rewards, changes schedule, or adds a save field. The core still auto-claims on tick, and absence of a population runtime renders `—`.
- The **Happiness breakdown** panel is explanatory only: exactly five contributors (`food`, `water`, `rest`, `employment`, `commute`) reconcile with the reported score, while housing, utilities, civic services, sickness, crime safety, land value, condition, budget, and taxes are diagnostic-only readings with zero weight and do not change simulation happiness. Closed stores render `—` with a reason, thresholds are fixed/diagnostic, and future simulation wiring for diagnostic signals would need its own ADR and tolerance update.
- The dashboard **Service staffing** section is diagnostic only (D-051, Proposed): required staff uses the 100-capacity-units-per-worker formula and assigned staff comes from the last household tick's `staffing` map. It does not change coverage, research, upkeep, health, fire, police, waste, or education; staffing readiness can lag one tick, and the warning covers operational short/empty sites only.
- Advice is not persisted, acknowledged, or suppressed.
- Advisor action rows only focus camera/panels/read-only overlays; they never execute sim/economy/policy mutations, custom routing, or per-citizen actions.
- The dashboard rebuilds the full snapshot plus advisor while visible, throttled to 2 Hz rather than on every HUD update; no incremental caching yet.
- EN/DE covers the HUD, dashboard body, role-player modals, advisor, content names, and numbers; developer-only debug and console text stays English.
- `city.food_shortage`, `city.water_shortage`, `city.power_shortage`, and `city.unhappy` use one code for both critical and warning levels; the severity field distinguishes them.
- The advisor reports debt as information even when the daily net is positive.
- Advisor titles and details are localized by code (`base.advisor.<code>.title`/`.detail`); details use named params and fall back to the bridge English text for unknown codes.

## 9. Next

1. 3.9: runner matrix (early town, mid city, late city) and committed baselines.
2. Add persisted dismissal/acknowledgement history and optional district-level advice; advisor actions cover current building/overlay/panel jumps.
3. Add persisted acknowledgement and a notification history.
4. Finish number formatting, remaining content names, and error-code display.
5. Add editable or actionable per-settlement budgets and policy scoping on top of the dashboard settlement selector and the read-only §5.12 District budgets attribution; the selector and its detail block remain presentation-only, while the compact §5.3 editor covers the district centre.
6. Extend membership controls beyond the local developer roster (D-033 core model accepted; `place_blueprint` enforces `build`; settlement commands and all four permission bits are implemented; claim, tax, transfer, release, rename, invite, role cycle, and remove are wired; Q-112–Q-115 remain open). The server enforces them; the dashboard reads and hides actions.
7. Optionally integrate the §4.3 read-only settlement overview into the dashboard once policies have simulation effects; the standalone scene remains the developer harness and is not the dashboard.
