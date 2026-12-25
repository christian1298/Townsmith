---
title: Materials and Structure
project: Townsmith
status: proposed
updated: 2026-12-25
tags:
  - townsmith
  - building
  - materials
  - structure
  - progression
---

# 17 — Materials and Structure

> [!decision] D-024 — Material-based structural limits and composite construction
> Every material and structural system has a readable maximum height, span, and load. Buildings can mix systems — a stone ground floor with timber above — but the weakest support in the load path sets the limit. Glass facades are cladding, not structure.
>
> **Implementation:** Phase 4.2 ships the first readable subset in [[60 - Structural Limits]]: system tiers, story/height/span/foundation checks, and a stone-ground + timber-upper bonus. Full load-path and service-gate analysis remains future work.

## 1. Goals

- Start with **tents and simple wooden sheds**, then progress through wood, stone, half-timber, brick, concrete, steel, and glass.
- Make material choice a **structural** decision, not just a cosmetic one.
- Keep the rules readable: the player sees “timber frame: 3 stories max” and why.
- Allow **composite construction**: stone ground floor + timber upper floors, concrete podium + steel tower, etc.
- Make skyscrapers require more than strong material: foundations, bracing, elevators, fire safety, water pressure, and engineering.
- Keep the model simple enough for a city builder; no full finite-element stress simulation in v1.

## 2. Progression at a glance

| Stage | Typical building | Structural system | Initial max |
|---|---|---|---|
| **Camp** | Tent, lean-to | Poles + canvas | 1 temporary level |
| **Early wood** | Shed, hut | Timber posts + boards | 1 story |
| **Wood** | Family house | Timber frame / post-and-beam | **2–3 stories + roof** |
| **Stone** | Stone house, civic hall | Load-bearing stone walls | 2–3 stories + roof |
| **Half-timber** | Stone ground floor + timber upper | Composite stone/timber | **3–4 stories + roof** (one higher than timber alone) |
| **Brick** | Tenement, warehouse, school | Load-bearing brick / masonry | 4–6 stories |
| **Concrete** | Apartment block, office | Reinforced concrete frame | **20–30 stories** |
| **Steel** | Skyscraper | Steel frame | 40–80 stories |
| **Composite** | Supertall | Steel + reinforced concrete core | 80+ stories |
| **Glass facade** | Curtain-wall tower | Non-structural cladding on concrete/steel | Height set by the frame, not the glass |

These are **initial targets**, not final numbers. They should be tuned in the Phase 0/4 structural tests and playtests.

> [!important] Maximums, not minimums
> A material never forces a minimum height. A one-story concrete house is structurally valid, even if concrete is economically overkill. A one-story stone house is fine. Service gates are triggered by height, occupancy, and building systems — not by the material itself.

> [!note] Road surface tiers
> Road infrastructure has three surface tiers — **Dirt** (×1 cost, 1 lane, 1.25× travel time), **Paved** (×2 cost, 2 lanes, 1.0×), and **Avenue** (×4 cost, 4 lanes, 0.75×) — chosen with `Alt+R` while drawing or edited on an aimed/selected committed segment. Upgrades charge the difference and downgrades refund 50%. See [[100 - Manual Test Checklist]] B-58.

## 3. Material vs structural system

A material is not a building system by itself.

- **Timber** is strong in compression and tension, but combustible and limited in span.
- **Stone** is strong in compression, weak in tension; load-bearing walls must be thick and openings small.
- **Brick** is a masonry unit; strength depends on mortar, wall thickness, and reinforcement.
- **Reinforced concrete** combines concrete's compression with steel's tension; it needs rebar, formwork, and curing.
- **Steel** is strong in both directions and allows long spans and tall frames, but needs fire protection and bracing.
- **Glass** is a facade material, not a primary structure. A glass curtain wall hangs on a concrete/steel frame.

The structural system defines the actual limits:

| System | Materials | Max span | Max stories (initial) | Notes |
|---|---|---:|---:|---|
| Tent | Canvas, poles | 3 m | 1 | Temporary; no permanent foundation |
| Timber shed | Wood | 4 m | 1 | Cheap, fast, low comfort |
| Timber frame | Wood, joinery | 6–8 m | 2–3 + roof | Fire risk; needs bracing |
| Load-bearing stone | Stone, lime mortar | 4–6 m | 2–3 + roof | Thick walls; small windows |
| Half-timber composite | Stone ground floor + timber above | 6 m | 3–4 + roof | Stone base carries more load |
| Load-bearing brick | Brick, mortar | 6–8 m | 4–6 | Industrial density; needs pilasters |
| Reinforced concrete frame | Concrete, rebar | 8–12 m | 20–30 | Needs cement, steel, curing |
| Steel frame | Steel | 12–20 m | 40–80 | Needs fire protection, bracing |
| Composite core | Steel + concrete | 12–20 m | 80+ | Supertall engineering |
| Curtain wall | Glass, aluminum | n/a | n/a | Facade only; height from frame |

## 4. What the validator checks

Full stress simulation is out of scope for v1. The validator uses readable rules:

1. **Load path:** every solid voxel/room must trace support to the ground through walls, columns, or beams.
2. **Story/height limit:** the structural system's max stories and max height.
3. **Span:** beams, slabs, and openings cannot exceed the material/system span.
4. **Wall thickness and continuity:** load-bearing walls must be thick enough and continuous to the foundation.
5. **Openings:** doors/windows reduce wall strength; large openings need lintels/beams.
6. **Cantilever:** overhangs are limited by material and depth.
7. **Bracing:** tall/large buildings need lateral bracing (timber diagonals, shear walls, steel bracing).
8. **Foundation:** taller/heavier buildings need deeper foundations and better soil.
9. **Fire and egress:** higher buildings need fire separation, stairs, and sprinklers.
10. **Services:** elevators, water pressure, HVAC, and structural engineering gate very tall buildings.

The validator highlights the **first failing rule** with a clear reason, not a generic "invalid structure."

Validation is an **editor/save-time** operation. The resulting structural summary is cached in the blueprint and building instance; it is not re-run per voxel per tick. Revalidation happens when the blueprint, material properties, or content version changes.

## 5. Composite construction

Players can mix systems by floor or by element:

- Stone ground floor + timber upper floors: the stone base supports the timber; the timber's 2–3 story limit applies above the stone.
- Concrete podium + timber upper floors: the podium can carry more, but the timber above still has its own limit.
- Steel frame + concrete core: the core provides stiffness and services; the steel frame carries floors.
- Glass curtain wall: attaches to the frame; it does not add structural height.

Rules:

- The limit is determined by the **weakest support in the load path**, not the strongest material anywhere.
- A stronger lower floor can add height only if it actually carries the upper load and provides lateral stability.
- Mixing materials changes cost, construction trades, fire risk, and maintenance.
- The editor shows the effective limit, e.g. “Timber frame: 3 stories. Stone ground floor: +1 story. Effective: 4 stories.”

## 6. Service gates vs utility connections

These are related but not the same thing.

### Utility connections

Utilities are **connections to city networks**. They are required for a building to function, but they are not height gates by themselves.

| Utility | Required for | If missing |
|---|---|---|
| **Potable water** | Drinking, cooking, sanitation, firefighting | Cannot occupy; construction/commissioning blocked |
| **Wastewater/sewage** | Toilets, sinks, drains | Cannot occupy unless a septic/composting alternative exists |
| **Electricity** | Lighting, pumps, elevators, HVAC, production | Early buildings can use candles/wood; modern buildings cannot occupy without it |
| **Telecom/data** | Telephone, fiber, cable, offices, happiness | Optional; lowers land value/office efficiency/happiness |
| **Gas/district heat** | Heating, cooking, industry (later) | Building can use alternatives; higher cost/pollution |

These are separate from:

### Building service systems

Building service systems are **inside the building or site** and are triggered by height, occupancy, and use.

| Height / use | Requirement | Hard or soft? |
|---|---|---|
| Any occupied building | Potable water, wastewater, safe egress | **Hard** |
| 4+ stories | Fire stairs, fire separation, structural continuity | **Hard** |
| 6+ stories | Elevator (or severe walk-up penalty for unusual low-rise designs) | **Hard** for normal occupancy |
| 6+ stories | Water pressure/pumps/water tower for upper floors | **Hard** above the pressure limit |
| 10+ stories | Fire suppression, wind bracing, structural engineer | **Hard** |
| 20+ stories | High-speed elevators, deep foundation, curtain-wall systems, HVAC | **Hard** for occupancy |
| 40+ stories | Core services, refuge floors, advanced engineering, backup power | **Hard** for occupancy |
| Any height | Telecom/fiber, parking, HVAC efficiency, backup power | **Soft** (penalties, not occupancy blocks) |

### Buildable vs occupiable

- You can **build** a 20-story concrete shell without elevators or fire systems. It is a construction project, not a usable building.
- It becomes **occupiable** only after commissioning passes the hard gates.
- Soft gates do not block occupancy; they reduce happiness, land value, office efficiency, health, or resilience.
- A 1-story concrete building is allowed; it simply has more structural capacity than it needs.

### Basements, cellars, and underground parking

Sub-ground floors are supported from the start of the building editor, with vehicle parking as a later content/system layer.

| Type | Use | Launch |
|---|---|---|
| **Cellar** | Storage, root cellar, pantry, workshop | ✅ v1 |
| **Utility basement** | Boiler, electrical, water tanks, sewage ejector | ✅ v1 |
| **Habitable basement** | Extra rooms, laundry, recreation | Later; needs egress/light/ventilation |
| **Underground parking** | Cars, service vehicles, deliveries | Later, after traffic |
| **Underground transit/service** | Tunnels, metro, logistics | Post-launch |

**Rules**

- Basements are **levels below grade**, not stories above ground. They do not count toward the material's max stories, but they add load, foundation depth, and excavation cost.
- Initial blueprint depth cap: **32 m**; practical early-game basements are 1–2 levels (3–6 m). Deeper levels need engineering, waterproofing, and stronger retaining walls. The cap is enforced by `core_structure::MAX_FOUNDATION_DEPTH_M` with the stable `structure_foundation_depth` error, so a declared depth above 32 m is rejected (see [[60 - Structural Limits]]).
- Basements can use different materials from the superstructure (e.g., concrete retaining walls under a timber house).
- **Water table and soil** affect cost, flooding risk, and maximum depth. High groundwater needs dewatering and tanking.
- **Excavation** is a construction phase: excavate, shore, foundation, waterproof, backfill. It creates jobs for excavator operators, foundation crews, and waterproofers.
- **Access:** stairs and/or elevator from the building; vehicle parking needs a ramp with clearance, lighting, ventilation, and fire separation.
- **Services:** sump pumps, drainage, sewage ejector (if below the sewer line), ventilation, and power. A cellar without these may flood or be unusable.
- **Egress:** habitable basements need a safe escape route; storage/utility cellars have lower requirements.
- **Validation:** retaining walls, depth vs. soil/water table, ventilation, egress, and vehicle ramp geometry.
- **Rendering:** underground spaces are culled when not visible/entered; interior lighting is local; no sky exposure.
- **Save/load:** underground voxels, terrain edits, ramp connections, and service state are persisted with the building/site.

**Vehicles later**

- Underground parking is a **parking capacity** with a ramp connection to the road network.
- Near the camera, vehicles can drive in/out; distant parking can be abstracted as capacity.
- Vehicle pathfinding adds ramp nodes, clearance checks, and garage-level routing.
- This is intentionally later: first ship cellars and utility basements, then parking.

These are **site/building** requirements, not utility connections.

## 7. Editor and player-facing UX

- **Structure overlay:** load-bearing walls/columns, span warnings, bracing, foundation depth.
- **Height meter:** “3 / 3 stories (timber frame)” or “4 / 4 (stone ground floor + timber).”
- **Material comparison:** cost, max stories, fire risk, insulation, maintenance, construction trades.
- **Upgrade preview:** “Replace timber frame with reinforced concrete: +17 stories, +cost, +construction time, +steel/cement demand.”
  - **In-game (v0):** the selected-building card's Upgrade section previews the next D-024 material tier from `core_city::tier_system` (tent/shed → timber → stone → half-timber → brick → concrete → steel/glass): tier name, previewed cost, and the predicted max stories/height change (`from_max_stories`/`from_max_height_m` → `to_max_stories`/`to_max_height_m`), with an explicit confirm that cannot be undone. `Shift+G` opens it. The v0 bridge applies the tier change immediately and charges the full cost; phased construction sites, temporary closure, and crew work are not modeled by the upgrade call yet.
  - **World visuals (v0):** a completed placement with `upgrade_tier > 0` renders with a taller body (12% scale per tier) plus an extra storey band proportional to the tier, a palette tint (timber → stone → half-timber → brick → concrete → steel/glass), and a subtle top-corner marker. Tier 0 keeps the original geometry and material untouched. The visual rebuilds on placement, upgrade refresh, save/load, and bulldoze-batch undo, and reloading a tier-0 save restores the tier-0 signature; the existing detail-card tier badge remains the only text label (no new i18n keys). See [[100 - Manual Test Checklist]] B-93 and `scripts/smoke_upgrade_visuals.sh`.
- **Clear failure reasons:** “Remove this wall or add a beam: 8 m span exceeds timber's 6 m limit.”
- **Sandbox override:** allow invalid blueprints in sandbox/testing, clearly marked and not placeable in normal play.

The goal is that a player can reason about structure without an engineering degree.

## 8. Construction and trades

Material progression changes the construction process:

- Timber: carpenters, joiners, roofers; fast, low equipment.
- Stone: masons, stonecutters, laborers; slow, heavy.
- Half-timber: carpenters + masons; composite scheduling.
- Brick: bricklayers, scaffolders; repetitive, weather-sensitive.
- Concrete: formwork carpenters, rebar workers, concrete pump crews, inspectors; curing time.
- Steel: steelworkers, crane operators, welders, fireproofing crews.
- Glass facade: glaziers, curtain-wall crews, sealant workers; high-skill, weather-sensitive.
- Tall buildings: tower cranes, hoists, surveyors, structural engineers, safety inspectors.

This connects D-023 (construction crews/trades) to material progression.

## 9. Costs and building class

Material choice affects more than height:

- **Cost:** material liters + labor + equipment + permits.
- **Build time:** stone and concrete are slow; timber is fast; steel is fast but crane-dependent.
- **Fire risk:** timber/half-timber high; stone/brick lower; steel needs fireproofing; concrete good.
- **Insulation/comfort:** brick/stone good thermal mass; glass needs shading/HVAC; timber needs insulation.
- **Maintenance:** wood rots; stone weathers; concrete cracks; steel rusts; glass breaks.
- **Class/prestige:** glass facades and fine materials raise class; cheap materials lower it.
- **Environmental impact:** embodied carbon, quarrying, logging, mining (later).

### 9.1 Condition wear and output efficiency

Building condition wears linearly at 2% per simulated year from completion (a 50-year structure reaches zero). Condition is no longer cosmetic: the deterministic efficiency factor is `0.25 + 0.75 × clamp(condition)` on the linear band `0.25..=1.0`, so a pristine structure (`condition = 1.0`) is exactly `1.0` and leaves existing arithmetic, save bytes, and goldens unchanged, while lower condition monotonically reduces completed-building tax income and industry production to the quarter floor. Wages, upkeep, and other expenses do not change with condition.

Repair restores condition and its anchor at `material_cost × 25% × (1 - condition)`. The building detail card shows condition, efficiency, and the monthly tax income the repair recovers; the F1 **Maintenance** batch preview reports total repair cost and total monthly gain. A completed building below 50% condition raises one warning toast per drop episode naming the building and Repair action through the existing notification sink/history; loading a save that is already damaged seeds that warning silently. Repair and upgrade result notifications (success or refusal) carry the requested building id's centre anchor, and condition/stalled/fire/construction notices reuse the same placement focus path, while the batch Repair all summary stays targetless. EN/DE copy and the deterministic contract `CONDITION_EFFECT status=ok checks=<n> decayed=1 factor=1 revenue=1 repair=1 restore=1 pristine=1 toast=1 i18n=1` live in `scripts/smoke_condition_effects.sh`; the expanded focus contract is `NOTIFICATION_FOCUS status=ok checks=<n> target=1 missing=1 global=1 pad=1 readonly=1 i18n=1` in `scripts/smoke_notification_focus.sh`; the policy is recorded as **D-051 (Proposed)** in [[10 - Decisions]].

### 9.2 Live-pack placement pricing

A blueprint package carries an authored `stats.material_cost`. Base-only worlds charge that number exactly: the field is validated as finite and non-negative, and nothing else recomputes it, so base-only saves stay byte-identical.

When a live content pack is active, the pack's `materials.json` owns the unit prices. Each `cost_per_litre` must be finite and non-negative; `core_city::pricing::material_price` returns the validated value or the stable `content.material_price_invalid` error. The blueprint volume stores numeric material ids, so a live server maps them through the registry palette: `0` is air and `1..=N` are the runtime materials in ascending content-id order (`RuntimeContent::material_palette`).

`core_blueprint::estimate_material_cost` is pure: it counts solid voxels per numeric material and returns the authored cost, an optional derived total, and one `(material, count, unit)` line per material. An empty table, a missing material, or an invalid unit price leaves `derived: None`; the server rejects that placement rather than falling back to a client-authored cost. A successful derivation flows through `first_construction_payment` and `ConstructionStore::add_priced_site` unchanged.

The authoritative server always recomputes the table from its own `RuntimeContent`, so a forged low `stats.material_cost` cannot lower the charge. Marker: `LIVE_PACK_PRICING status=ok base=1 pack=1 forged=1 derived=1 checksum=…` (`scripts/smoke_live_pack_pricing.sh`).

The Godot bridge mirrors the same rule when `load_live_content` holds an active pack (`crates/godot_ext`). `world_blueprint_info`, `world_validate_placement`, `zone_growth_plan` starter previews, and `world_place_blueprint` derive `material_cost` from counted voxels with the same palette mapping; info/validation add `pricing_source` (`"live"` or `"authored"`) and validation exposes the effective `material_cost`. A placement whose counted material has no usable live price (or whose price table is invalid) fails closed with bridge code `blueprint_package_invalid` and the server's `blueprint package <hash> cannot be priced: …` message before any world, construction, or treasury mutation. Base-only worlds keep the authored cost and byte-identical saves; clearing the live slot restores authored pricing. Relocation (`world_validate_move`, `world_move_placement`), refunds, repairs, and upgrades are cost-neutral and read the stored `placement.material_cost` (which carries the live-derived price saved at placement). Placements and construction sites save the live-derived price. Footprints, production, and simulation prices are still authored or base-only; starter catalog building costs remain base-authored.

The world scene consumes the same bridge prices through the opt-in `--live-pack-dir <abs> --live-pack-id <id>` flags. Active pack identity shows in the HUD, the placement preview cost row carries a localized live-pricing tag, and the refusal modal surfaces the full bridge `blueprint_package_invalid` message; clearing/switching the slot clears cached info and refreshes the ghost/HUD so no stale authored or live price remains. `scripts/smoke_world_live_pack.sh` proves the derived preview cost, direct placement charge/site/treasury, forged authored override, unpriced refusal, clear/revert, EN/DE strings, and two-run determinism (`WORLD_LIVE_PACK_SMOKE status=ok checks=<n> ... checksum=<16 hex>`).

## 10. Modding

- Materials are data: density, compressive/tensile strength, span, fire rating, cost, insulation, maintenance, age tier.
- Structural systems are data: max stories, max height, max span, required bracing/foundation, allowed materials.
- Mods can add materials and systems, but must declare properties and pass the same validator.
- Existing blueprints are revalidated when material properties or content versions change; invalid blueprints are marked “needs review,” not silently broken.
- No mod may bypass the structural validator on a multiplayer server.

### 10.1 Voxel tile overrides (resource packs)

A resource pack can replace an editor palette tile without shipping a binary asset. The pack declares the existing logical presentation key `voxel/tiles` in `resource_pack.json`, pointing at a pack-relative JSON document:

```json
{
  "format_version": 1,
  "id": "clay:tiles",
  "version": "1.0.0",
  "namespace": "clay",
  "name": "Clay Tiles",
  "overrides": { "voxel/tiles": "tiles.json" }
}
```

`tiles.json` holds one entry per palette material. Ids are the editor palette ids from `godot/color_mode.gd`: `1` timber, `2` stone, `3` roof, `4` glass, `5` door. They are palette ids, not content ids, because the texture array is the editor palette.

```json
{
  "format_version": 1,
  "tiles": [
    { "material": 1, "pattern": "planks", "color": [0.62, 0.44, 0.26] }
  ]
}
```

Each entry is exactly one of:

| Form | Shape | Rule |
|---|---|---|
| `pattern` | one of `solid`, `checker`, `noise`, `bricks`, `planks` | Generated from `color` |
| `rows` | array of exactly 16 strings | Each row is exactly 16 lowercase hex digits |
| `cells` | one string | Exactly 256 lowercase hex digits, row-major |

Two optional additive fields may accompany any form:

| Field | Shape | Default | Effect |
|---|---|---|---|
| `roughness` | finite number in `0.0..=1.0` | `1.0` | Per-layer PBR roughness |
| `emissive` | object with `color` (three finite numbers in `0.0..=1.0`) and `energy` (finite number in `0.0..=8.0`) | absent (no emission) | Emission is `color * energy` |

Every form requires `color`, an array of three finite numbers in `0.0..=1.0`. Hex digits `0..f` map to 25%..100% of that colour, so the spec is deterministic without embedded pixels. A full `rows` example lives in `godot/tests/resource_packs/tiles/tiles.json`, which also exercises both optional fields. Duplicate material ids, unknown fields (including unknown keys inside `emissive`), non-finite or out-of-range values, more than 16 entries, and any other shape are rejected. The closed set and limits are fixed: this slice ships no binary assets and no hot shader edits; roughness and emissive are data-only values bound to the shared shader's per-layer uniforms.

**Choice.** The tile document is an ordinary pack override rather than a new field on `content/materials.json`. Materials in that document are gameplay definitions with namespaced content ids, while the texture array is keyed by the editor palette; the override map already owns presentation keys, last-pack-in-ID-order precedence, and `res://` path validation. This shape changes no gameplay schema and lets a tile-only pack declare exactly one override.

**Loading and fallback.** `godot/resource_packs.gd::load_stack` reads the winning `voxel/tiles` path after manifest validation and exposes `tile_overrides()` plus `tile_status()`. Each entry is validated again by `godot/voxel_materials.gd::tile_override_error`; an unknown id, bad colour, malformed pattern, malformed rows/cells, invalid roughness, or invalid emissive is rejected with a stable code (`voxel.tile_unknown_material`, `voxel.tile_invalid_color`, `voxel.tile_invalid_pattern`, `voxel.tile_invalid_spec`, `voxel.tile_invalid_roughness`, `voxel.tile_invalid_emissive`) and that layer keeps its procedural tile. A duplicate material id is rejected per entry (`resource.tile_duplicate`). Optional `roughness`/`emissive` fields never change the 16×16 RGBA tile bytes; absent fields keep roughness `1.0` and zero emission. Document-level failures (`resource.tile_invalid`, `resource.tile_io`, `resource.tile_too_large`, `resource.tile_too_many`) drop the whole document and also leave the procedural array intact.

**Editor.** The editor accepts `--resource-packs <dir>` at startup (a `res://` path or a filesystem path inside the project) and calls `refresh_resource_packs()` after a pack change. Refreshing rebuilds the shared array and updates both new and existing chunk materials, including the shader's per-layer `tile_roughness`/`tile_emissive` arrays (gated by `tile_material_overrides` so a material with no palette atlas keeps the original roughness `1.0` and zero emission). `world_placement.gd`'s content reload hook applies the same parameters to opt-in `voxel_chunk` materials through `VoxelMaterials.apply_shader_parameters`. With no pack configured the procedural array is restored unchanged. The deterministic headless contract is `RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1 roughness=1 emissive=1` (`scripts/smoke_rp_tiles.sh`); the no-pack contract remains `VOXEL_TEXTURE_ARRAY status=ok tiles=5 layers=5 nearest=1 mode=off cvd=1`.

## 11. Testing

| Test | What it proves |
|---|---|
| Height limit | A 4-story pure timber blueprint fails; a 4-story stone+t timber passes |
| Load path | A floating room fails; a supported room passes |
| Span | A long timber beam fails; a steel beam passes |
| Openings | A wall with an oversized opening fails without a lintel |
| Composite | Stone ground floor + timber upper gets the expected effective limit |
| Service gate | A 20-story concrete tower without elevators is blocked or penalized |
| Mod material | A modded material with declared limits is validated and saved |
| Save/load | Structural graph and material data roundtrip |

## 12. Open questions

- **Q-090:** How strict should structural validation be? Rule-based limits (proposal) or stress simulation later?
- **Q-091 (answered):** Are the initial max stories/height targets right? **Yes for now** (wood 2–3, half-timber 3–4, concrete 20–30, steel 40–80). Tune later if needed.
- **Q-092:** Does a roof count as a story? Proposal: no, but it adds height/load.
- **Q-093:** Can players mix materials per floor/wall freely? Proposal: yes, with load-path and weakest-link rules.
- **Q-094:** Are glass facades only cosmetic, or do they affect energy/comfort/class? Proposal: all three, but non-structural.
- **Q-095:** Which service gates should be hard blocks vs penalties? Proposal: water/wastewater/egress/fire/elevator/water-pressure/structural are hard for occupancy; telecom, parking, HVAC efficiency, backup power are soft.
- **Q-096:** How do modded materials/systems migrate existing blueprints when properties change?
- **Q-097:** Basement launch scope: cellars/utility basements first, habitable basements and parking later?
- **Q-098:** Maximum basement depth and groundwater/flood model?
- **Q-099:** When do underground parking and vehicle ramps arrive?
- **Q-100:** Should underground tunnels/transit connect buildings later, or stay separate?

See [[09 - Open Questions]] and [[10 - Decisions]].
