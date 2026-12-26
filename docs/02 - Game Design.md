---
title: Game Design
project: Townsmith
status: draft
updated: 2026-12-26
tags:
  - townsmith
  - design
---

# 02 — Game Design

This is the design-level view of Townsmith. System-level details live in [[07 - Simulation and AI]]; voxel and performance details live in [[03 - Voxel and Scale]]; technical structure lives in [[12 - Technical Architecture]].

> [!info] Vocabulary
> **Mayor Mode (Mode A):** god's-eye city management. **Architect Mode (Mode B):** first-person voxel building. **Blueprint:** a saved voxel building plus metadata. **Prop:** a non-voxel functional object such as a bed or oven. **Lot:** a parcel where a building can stand. **Age:** a technology era. Full list: [[11 - Glossary]].

## 1. The two modes

### Mayor Mode (Mode A)

You are the mayor: a flying camera with authority. You see the city as a system. You place buildings, draw roads, manage utilities and budgets, and respond to the city's needs.

**Camera**
- Free-fly with WASD + mouse, orbit, zoom to cursor, smooth tilt.
- Click a building to inspect it; double-click to enter Architect Mode at its door.
- Optional tilt-shift and a "postcard" screenshot mode.
- Camera bookmarks for districts.

**Time**
- Pause, 1×, 2×, 4×. Day/night cycle. Months and years for the economy.
- **Single-player:** entering **Architect Mode** automatically pauses game time. Leaving Architect Mode restores the previous speed (or stays paused if it was paused before).
- **Multiplayer:** time is server-authoritative and never auto-pauses for one player's Mode B. An admin with `time.control`, or a vote of the online players, can pause, resume, or fast-forward. See [[05 - Multiplayer]] and D-021.
- **Pause is a design freeze, not a menu.** It stops simulation progress only: citizens, construction, production, needs, economy, and day/night freeze. Players can still fly, inspect, place/remove buildings, edit blueprints, and plan for as long as they want. Construction progress starts when time resumes.
- **No auto-resume timer.** In single-player, the pause lasts until you leave Architect Mode (or manually resume); in multiplayer, until an admin resumes or a resume vote passes.

> [!note] HUD time controls
> The world HUD now exposes these D-021 controls directly: a bottom-centre clock cluster with **Pause / 1× / 2× / 4×**, a visible paused banner that says editing is allowed, and **Space** + **1/2/4** keys. Single-player also auto-pauses on window-focus loss and never auto-resumes when focus returns; resuming is always explicit. In multiplayer the cluster is server-authoritative — a player without `time.control` sees the rate read-only, and the vote affordance appears only when a vote is possible. See [[102 - Settings and Accessibility]] §2.

> [!note] Night window lights
> Presentation-only warm windows appear on completed residential and commercial/workplace buildings, fading in from dusk to midnight and out toward dawn on the same simulated clock as the day/night cycle. Construction sites stay dark and completed homes with no residents yet are dimmer; rain and snow dim the lights, disabling day/night hides them completely, and photo-mode filters still render them. Lit windows are selected from the read-only near-camera `world_placements_near` query (240 m world-XZ radius of the bound camera, bounded cap) so distant buildings stay dark without crossing the full placement list. They write no save data or checksum. See [[100 - Manual Test Checklist]] B-52.

> [!note] Wet-surface shading
> Presentation-only wetness darkens and glosses the shared road and terrain materials in place on simulated rain/snow (rain faster than snow), caps at 100%, and dries gradually in clear weather back to the exact captured base values. **Weather visuals** Off suppresses it and restores the baseline immediately; D-021 pause and photo mode hold wetness frozen, Reduced motion changes nothing, and reset/exit restores baseline. No simulation rule, RNG, save field, wall clock, or checksum changes; see [[102 - Settings and Accessibility]] and [[57 - Dashboard and Advisor]] §5.14.

> [!note] Tourism attraction markers
> Completed landmarks, parks, civic buildings, and lodging get pooled above-ground world markers (gold prism, green sphere, violet box, blue cylinder) when the read-only `Shift+F`/`Shift+T` overlay is open. The legend names the marker count and visitor estimate; a neutral city hides them and reads `—`, photo mode hides both markers and legend, and no store or checksum changes. See [[100 - Manual Test Checklist]] B-63.

> [!note] Footpaths and shortcuts
> In Mayor view, `Shift+P` arms a 2 m-wide path tool: click-drag (or pad A twice) previews a straight start-to-end path with its quoted cost, and confirming charges the treasury per metre while drawing a thin ribbon (footpaths beige, shortcuts amber). `X` or pad Y switches Footpath ↔ Shortcut; shortcuts must join two public cells (roads, lots, or existing paths). `Delete` toggles remove mode, focuses an existing path, and refunds the 50% share. Successful adds and removals enter a bounded 8-entry LIFO undo history; `Ctrl+Z` reverts the newest operation, restoring exact path-store checksums, the full add charge or 50% removal-refund debit, ribbon/overlay counts, and the EN/DE chip undo-depth hint. Failed, cancelled, invalid, or no-op actions never push; the oldest entry evicts safely above depth 8; stale history against changed paths refuses without mutating state; and save/load or a New City resets the stack. Photo mode blocks undo while pause still allows editing; economy clear, a successful load, and path clear also invalidate bridge undo provenance so a stale entry cannot refund or debit a replacement treasury. Esc closes the tool, photo mode hides its chip and ribbons, and paths persist through save/load (`PEDESTRIAN_UNDO_STACK status=ok checks=<n> stack=1 undo=1 refund=1 cap=1 reset=1 stale=1 pad=1 i18n=1`; `scripts/smoke_pedestrian_undo.sh`). See [[100 - Manual Test Checklist]] B-58.

> [!note] City events and world markers
> Upcoming and active festivals, markets, and fairs place a warm pole + banner + beacon over their event cell, color-coded by kind; the beacon pulses only while Reduced motion is off. The world HUD shows a countdown line — the next event in N days, or the active event with days left — mirrored to a polite screen-reader proxy. Completed events remove their marker, loading a save rebuilds markers from `events_state()`, and photo mode hides the dedicated marker parent with the other 3D overlays. Markers are presentation-only and never change save or simulation state. The F1 dashboard appends a read-only **City events** summary listing active events first and the next scheduled events with localized kind, state, simulated-day countdown, and a per-event effect line showing day progress/total, recorded active attendance (or an honest pending `—` preview for upcoming events), treasury cost, and happiness boost (`—` when absent/invalid, never invented); rows are focusable and `Enter`/A/`Space` opens the existing events calendar, an empty city reads `—` / `No scheduled events.`, and no bridge write, save field, or checksum changes. See [[57 - Dashboard and Advisor]] §5.14 and [[100 - Manual Test Checklist]] B-63, B-130.

> [!note] Season & weather summary (F1)
> The F1 dashboard appends a read-only **Season & weather** section that explains the current season, day/progress, next-season countdown, weather type/intensity, and how the deterministic weather layer currently modifies the city: construction speed (rain 75%, snow 60%) and residential heating demand (winter 135%), with three forecast rows, neutral/off rows naming the **Weather affects simulation** toggle, and `—` + reason for missing data. It reuses the existing weather bridge payloads and calendar constants, adds no simulation rule, save field, or checksum change, and crop/growth modifiers remain outside the current weather contract. See [[57 - Dashboard and Advisor]] §5.14 and [[100 - Manual Test Checklist]] B-100.

**Tools**
- **Select / inspect:** buildings, citizens, vehicles, tiles.
- **Roads (two-way or one-way with a direction arrow, and Dirt / Paved / Avenue surface tiers):** draw with `Alt+R` cycling the pending tier, then aim or right-click a committed segment and press `Alt+R` to upgrade or downgrade it in place. Tiers cost ×1/×2/×4, cap traffic at 1/2/4, and move at 1.25/1.0/0.75× travel time; upgrades charge the difference, downgrades refund half. A committed one-way segment can be reversed in place without changing its id, tier, or charge; the next route preview, congestion query, and population tick rebuild from the new direction instead of keeping stale commute routes. Ribbons are tier-colored (avenue adds a centre line). Intersections, sidewalks, bridges/tunnels later.
- **Zoning:** residential, commercial, industrial, office; density; paint and erase.
- **Place blueprint:** choose from the library, preview, rotate, snap, validate.
- **Bulldoze:** target one building or road segment, review the name and refund, then remove it. A completed building refunds 100% of its material cost within the first 24 simulated hours after completion and 50% after that; an in-progress site refunds only the escrow already charged. Road segments follow the same window against the amount the segment actually charged. A zero refund or a completed building asks for confirmation, and no bulldoze undo exists.
- **Terraform:** raise/lower/flatten/smooth, with slope limits. Expensive; affects water.
- **Services:** place civic buildings and set their coverage/funding.
- **Policies:** taxes, subsidies, bans, service budgets, district rules.
- **Budget:** income/expenses, loans, tax rates, trade contracts.
- **Overlays:** power, water, sewage, garbage, noise, air pollution, happiness, land value, traffic, education, health, fire risk, commute time.

**Information**
- Hover tooltips explain *why*: "Happiness −8: noise from the steel mill; +4: park within 300 m."
- Notifications for problems, with a click-to-locate. Anchored history rows fly the Mayor camera to the recorded world target: event cells, settlement centres for land-value drops, service/landfill sites, building repair/upgrade results, road centres, zone-growth placements, first-hour Show me targets, and the existing stalled/fire/condition/construction/view anchors. Global notices (milestones, achievements, age transitions, batch/repair-all, debt, aggregate city/outside/hygiene warnings, and chat/reload/photo feedback) remain targetless rather than inventing a position.
- An advisor panel with the top three issues and suggested fixes.
- City dashboard: population, employment, budget, happiness, pollution, traffic, housing.

**Placement philosophy**
- **Direct placement** for civic buildings, infrastructure, and any specific blueprint the mayor wants.
- **Zoned growth** for residential/commercial/industrial: the city grows buildings automatically from the enabled blueprint library, matching lot size, density, age, and class. This is the bridge that makes player-authored buildings the city's default stock.
- The player can lock a lot to a specific blueprint or exclude blueprints from growth.

### Architect Mode (Mode B)

You are the architect: a first-person builder in a creative-mode-like space. You build with 10 cm voxels, place functional props, and save the result as a blueprint.

**Camera and movement**
- First-person walk, jump, crouch; creative flight toggle.
- No survival constraints. No fall damage. No inventory limits while authoring.
- "Enter building" from Mayor Mode drops you at the building's door.
- The **Workshop/creative editor is the default authoring space** at launch. Placement is build-anywhere; permissioned live editing of placed buildings comes later (D-026).

**Building tools**
- **Place voxel** with the selected material; brush sizes 1×1×1, 2×2×2, 3×3×3, and a line/box/plane mode.
- **Remove voxel.**
- **Paint / replace** a material without changing geometry.
- **Pick material** from an existing voxel.
- **Select** a box, then copy, paste, move, mirror, rotate 90°.
- **Undo/redo** with a generous history.
- **Symmetry** across X/Z.
- **Grid snap** and a faint 1 m / 10 cm grid overlay.
- **Structural overlay:** show unsupported or over-limit voxels in red.
- **Room overlay:** show detected rooms and their types.
- **Prop placement:** beds, stoves, toilets, machines, counters, shelves, doors, stairs, windows.

**Validation panel**
- Material cost in liters, by material.
- Labor cost and build time.
- Room list: type, area, height, occupancy.
- Derived stats: resident capacity, job slots, class, utility demand, production, storage.
- Structural warnings: unsupported spans, height over material limit, missing stairs/doors.
- Accessibility warnings: no entrance, no path to a room, blocked stairs.
- Fire warnings: kitchen without ventilation, single exit (later).

**Saving**
- Select a bounding box (or the whole build), name it, tag it, choose a thumbnail.
- Save to the local library, the server library, or publish to the Workshop (later).
- A saved blueprint is versioned. Existing city instances stay pinned to their version unless the player explicitly upgrades them.

**Testing**
- Walk through the building; check sightlines and room flow.
- Optional "test family" later: spawn a household and watch them use the space.
- A statistics readout that predicts the building's city impact before placement.

## 2. The core loop

```mermaid
flowchart LR
  A["Mayor Mode<br/>spot a need"] --> B["Architect Mode<br/>design or edit"]
  B --> C["Save blueprint<br/>to library"]
  C --> D["Mayor Mode<br/>place and pay"]
  D --> E["Citizens move in<br/>and work"]
  E --> F["Needs, taxes,<br/>pollution change"]
  F --> A
```

The loop has two nested rhythms:

- **Short loop (minutes):** place a building, fix a utility, respond to a complaint.
- **Long loop (hours):** unlock an age, redesign the city's building stock, watch the skyline change.

The blueprint library is the memory of the loop. It is also the multiplayer and modding surface: everything the city can contain is a blueprint or a piece of infrastructure.

## 3. City model

### World and terrain

The world is not a fixed city tile. It is an **effectively infinite**, procedurally generated world that the player can build anywhere in. This is the Minecraft fantasy applied to a city builder.

| Property | v1 target |
|---|---|
| World | Procedurally generated from a seed; chunked and streamed |
| Extent | **Effectively infinite**; no hard map edge; practical limits are streaming radius, save size, and server resources (Q-063 answered) |
| Terrain | Heightmap at **1 m** resolution; slopes, water, cliffs |
| Biomes | Forest, plains, hills, coast, river valley (3–4 at launch) |
| Resources | Forests, stone, coal, iron, farmland, wildlife |
| Build anywhere | Yes, with terrain/access validation; no hard city tile |
| Regions | 512 m × 512 m simulation units; active, aggregate, or dormant |
| Chunks | 256 m world chunks; 32³ voxel building chunks |
| Population | **1M+** late-game across settlements; cohort simulation |
| Target hardware | 8-core/16-thread CPU + RTX 3060-class GPU; 16–32 GB RAM; **~30 FPS at 1080p for 1M**; dedicated server recommended |
| Outside connections | Highway, rail, river port at settlement edges; imports/exports |
| Expansion | The world is the map; new settlements can be founded anywhere |

> [!decision] Terrain resolution
> The 1 m terrain grid is confirmed (Q-004). It keeps the world tractable while buildings use 10 cm detail. At 1M+ scale, 10 cm terrain is effectively impossible.

### Settlements, regions, and chunks

- **Regions** are 512 m × 512 m simulation units. A region near a player is **active** and ticks at full detail; a region outside the active set is **aggregate** (slower statistics) or **dormant** (no ticks, advanced when the player returns).
- **Settlements** are player-named clusters of buildings and roads. Boundaries are soft, derived from density and service coverage, not fixed walls. A player can found multiple settlements; at late game they can merge into one continuous metropolis. In multiplayer, each player may manage their own settlement(s), and one player may manage several.
- **Districts** are sub-areas within a settlement for statistics, policies, and overlays.
- **World chunks** (256 m) are the streaming unit for terrain, vegetation, and resources. **Building chunks** (32³ voxels) store 10 cm building data where the player has built.
- Only player edits and dynamic state are persisted: terrain deltas, roads, buildings, harvested resources, and wildlife changes. The procedural base is regenerated from the seed.

### Build anywhere

- The player can place roads and buildings anywhere the terrain allows: a forest clearing, a coastal inlet, a mountain shelf.
- Placement validation checks slope, water, foundation depth, road access, and utility connection. Steep or unstable terrain needs terraces, stilts, or retaining walls.
- Wilderness placement is **direct**: the player chooses the building and position. Inside settlements, **zoning** can grow buildings from the library.
- Off-grid buildings are possible but expensive: they need their own water, power, and waste solutions.
- Terrain is edited at 1 m resolution; building foundations are cut/filled to fit. 10 cm terrain sculpting is not in v1.
- The world is large enough that the player can start over somewhere else, but connected settlements are usually more efficient.

### Roads and lots

- Roads are drawn as segments with lanes, sidewalks, and intersections. A grid snap is available but not mandatory.
- In settlements, lots are generated along roads: frontage, depth, slope, and access determine buildable area.
- In the wilderness, there are no lots; buildings are placed directly and must satisfy access/slope rules.
- Lot size and shape constrain which blueprints fit. A 10 m × 12 m lot cannot hold a 30 m × 30 m tower.
- Corner lots, alley access, and shared walls are later refinements.
- Roads carry utilities (water, sewage, power) or require separate pipes/line placement. v1 proposal: roads carry water and sewage; power uses above-ground lines or buried cables.

### Zoning and growth

| Zone | Purpose | Growth source |
|---|---|---|
| Residential | Housing | Library blueprints matching density, age, class, lot |
| Commercial | Shops, services, offices | Library blueprints matching demand and lot |
| Industrial | Production, refining, warehousing | Library blueprints matching industry type and lot |
| Office | High-density service jobs | Library blueprints, later age |
| Civic | Schools, clinics, fire, police, parks | Direct placement only |
| Infrastructure | Power, water, sewage, transit, waste | Direct placement only |

- Zoning applies **inside settlements**. In the wilderness, the player places buildings directly.
- The player paints zone cells on the ground with the **Zone** tool (`O`): 4 m residential, commercial, industrial, or park cells, selected with `1`–`4` and erased with `0`. A drag paints a straight run; `Esc` cancels the run or leaves the tool. `Shift+O` toggles the semi-transparent colour layer and its legend, which names residential green, commercial blue, industrial amber, and park teal in text.
- While the Zone tool is open, painted cells with road frontage carry a subtle static demand tint derived from the same housing/jobs gap math as the demand hints overlay: green when that zone kind is in demand, amber when balanced, red when over-supplied (park cells, off-road cells, and a city with no data stay untinted). The zone legend names the three colors and current gaps, the tint refreshes at ~1 Hz, hides on exit and in photo mode, and never mutates the zone store.
- Painted cells are stored per cell in the world save and are the source of truth for a district's home/work mix (D-050). Residential cells weight the resident side of D-030's tax multiplier, commercial and industrial cells the business side, and park cells stay neutral. A world with no painted cells writes no `zones` object and keeps its previous save bytes.
- The F1 dashboard's **Zone mix** section is a read-only readout of painted cells: with no settlement selected it shows the city-wide residential, commercial, industrial, and park counts and percentages, the total zoned cells, and the home/work mix; selecting a settlement switches to the counts attributed to that settlement by cell-centre containment (nearest containing settlement, lower id on a tie) and labels the attribution honestly. A settlement or city with no painted cells shows `No zoned cells yet` with `—` instead of fabricated zeros. The standalone district overview and the F1 District/settlement detail blocks also show the **per-district** 256 m circle breakdown from the read-only `district_zone_mix` query (4 m cell centres inside the inclusive circle), with deterministic largest-remainder integer percentages that sum to 100 for any non-empty district, `0 cells · 0%` for a zero kind, and `—` plus a named empty/unavailable state when no cells exist. It never runs simulation, charges, or writes a save.
- Zoned growth consumes demand: citizens need housing, shops need customers, factories need workers and freight.
- The readiness model evaluates each painted residential/commercial/industrial cell (parks excluded) in deterministic coordinate order. A cell is `ready` only when it has road frontage, a positive housing/jobs demand gap for its kind, water coverage, and power coverage; otherwise it reports the first blocker in priority order (`no_road`, `no_demand`, `no_water`, `no_power`). Service coverage contributes to a bounded score but never blocks. The F1 dashboard shows these counts beside a deterministic read-only growth plan query and a player-facing **Grow next** action: the plan maps the first ready cell (score descending, then x,z) to a matching available starter blueprint (residential Cottage/Tent, commercial/industrial Workshop) at the snapped 4 m cell centre with rotation and footprint validation (terrain, water, slope, overlap, policy, age) plus a first-installment funds check. Confirming the exact previewed blueprint/cell/rotation uses the normal authoritative placement path, charging the first installment and creating a construction site; refusals show localized reasons without mutating any store or save. No simulation tick spawns buildings automatically: an untouched world stays byte-identical, and automatic tick-driven growth remains a later slice.
- The player can steer growth with taxes, policies, district rules, and blueprint allowlists.
- If the library has no suitable blueprint, the city can fall back to a small set of **starter blueprints** shipped with the game. Modders and players can replace them.
- This makes the library a strategic asset: a city built from well-designed blueprints is more efficient and more beautiful.

### Buildings as instances

A placed building is an **instance** of a blueprint plus local state:

- Blueprint ID and version.
- Position, rotation, lot.
- Condition/quality (maintenance, damage).
- Residents, workers, visitors.
- Inventory (inputs, outputs, goods).
- Utility connections and service assignments.
- Upgrades and overrides.
- Ownership/rent.

Two instances of the same blueprint can diverge through upgrades, damage, and occupancy. The blueprint is the template; the instance is the living thing.

### Construction and demolition

- **No instant pop-in.** Placing a building creates a **construction site**, not a finished building. The site is built over game time by NPC crews, with materials, phases, and inspections.
- **Cost:** material liters + labor + permits. The cost is computed from the blueprint and scaled by age/quality. The project budget is committed at placement; materials and wages draw down as phases progress, and delays/contractor premiums can cause overruns.
- **Time:** based on volume, complexity, trade availability, materials, weather, and site access. A small house takes days; a factory takes months.
- **Phasing:** survey/site prep → foundation → structure → envelope → utility rough-in → interior finish → commissioning/inspection. Scaffolding, cranes, material piles, and partial buildings are visible; the building is not occupied until it passes inspection.
- **Jobs:** each phase creates temporary job slots for the relevant trades — laborers, carpenters, masons, steelworkers, roofers, glaziers, electricians, plumbers, HVAC technicians, painters, surveyors, and inspectors. The exact mix depends on the blueprint, materials, age, and installed systems.
- **Crews:** construction offices/public works provide crew capacity and vehicles. If no crew or trade is available, the site stalls with a visible reason; the player can build more capacity, train workers, or pay for expensive outside contractors.
- **Materials:** deliveries are progressive. A site has a stockpile; missing materials stall the phase. This connects construction to the forestry, mining, manufacturing, and freight chains.
- **Demolition:** bulldozing a completed building refunds 100% of its material cost within the first 24 simulated hours after completion; after that it refunds 50%. The refund is never more than the treasury actually charged, and an in-progress construction site refunds only the escrow already paid. Roads follow the same per-segment rule once they carry a charge; this slice places roads free, so a road segment refunds 0 and always confirms. Occupied buildings warn that residents are displaced and the population drops, and they always require confirmation. Demolition also requires crews and time in the full design; hazardous materials cost extra to remove (later). See [[10 - Decisions]] D-028/D-029 for billing and the clock.
- **Upgrades:** renovate a building to a new blueprint version, add a floor, replace a roof, install insulation. Temporary closure, crews, and cost. Editing a blueprint in the library is design work; applying it to a placed building is a renovation project, not an instant swap.
- **Pause:** construction progress freezes while paused, but players can still place/design. See [[05 - Multiplayer]] and D-021.

> [!note] Time scale (D-029, Proposed)
> The developer slice keeps seconds-based construction. Campaign play is proposed to use the same simulated clock as population and economy, at 1 game day = 60 real seconds, with phase durations authored in game days and a 30-day cap per phase. See [[10 - Decisions]] D-029 and Q-102.

> [!note] Design goal
> Construction should make the city feel built by people, not spawned by the player. It also creates a visible demand for trades, training, and logistics — and a reason to care about the construction sector.

## 4. Blueprints

### What a blueprint contains

| Layer | Contents |
|---|---|
| Voxel data | Sparse 10 cm voxel volume: material index per solid voxel |
| Palette | Material IDs, colors/textures, physical properties |
| Props | Functional objects with footprints, tags, costs, utility demand |
| Rooms | Detected enclosed volumes: type, area, height, doors, windows |
| Structure | Support graph, load-bearing elements, material limits |
| Metadata | Name, author, description, tags, age tier, thumbnail, version |
| Dependencies | Required base game version, mod IDs, resource pack IDs |
| Economics | Material cost, labor cost, upkeep, expected stats |

### Cost model

- Count solid voxels by material: `cost = Σ (voxels_material × price_per_liter)`.
- Add props: `Σ prop_cost`.
- Add labor: a function of volume, complexity (rooms, stairs, machines), and age.
- Add permits and utility connections.
- Deconstruction returns a fraction.
- **Resource quantities are in liters** because one 10 cm cube is exactly 1 L. A 10 m × 10 m × 10 m solid block is 1,000,000 L (1,000 m³) — but buildings are mostly air, so the actual material count is much smaller.

> [!example] Why liters are nice
> A timber wall 10 m long × 3 m high × 0.2 m thick = 6 m³ = 6,000 voxels = 6,000 L of timber. A player can reason about that. A steel beam is priced per liter of steel, which is dense and expensive. The units stay consistent from the voxel editor to the city budget.

### Derived stats

| Stat | Derived from |
|---|---|
| Resident capacity | Beds; bedroom privacy; floor area per person |
| Building class | Area per resident, amenities, material quality, pollution, noise, services, views |
| Job slots | Workstations, machines, counters, offices |
| Production | Machines + recipes + staff + inputs + power |
| Storage | Shelves, tanks, silos, cold rooms |
| Utility demand | Occupants, appliances, machines; peak vs average |
| Upkeep | Condition, age, services, elevators, heating |
| Fire risk | Materials, kitchens, heating, exits, sprinklers |
| Structural validity | Support graph, cantilever, height, material strength |
| Accessibility | Doors, stairs, elevators, corridor width |

### Versioning

- Editing a blueprint creates a new version (`v2`, `v3`, …).
- Existing instances remain pinned to the version they were built from.
- The player can apply an upgrade to an instance: pay the difference, close temporarily, update stats.
- Mod updates can invalidate a blueprint if a required material or prop is removed. The game must show a clear error and offer a fallback, not crash.
- Blueprint files store their dependencies and a content hash for multiplayer.

### Library

- **Local library:** the player's own blueprints, available in every save.
- **Server library:** shared among players on a server; permissions control who can add or edit.
- **Workshop library:** subscribed content, later.
- Search and filter by: name, author, age, category, size, capacity, class, cost, tags, mod dependencies.
- Preview: 3D thumbnail, stats, room list, required materials.
- Favorites, collections, and "recently used."
- A blueprint can be marked **private**, **server-shared**, or **public**.

## 5. Simulation overview

The full system design is in [[07 - Simulation and AI]]. At the design level:

### Population scale: 1M+

- A **town** is a few hundred to a few thousand people. A **city** is 100k. A **metropolis** is 1M+.
- 1M+ is a **late-game target** on 8-core/16-thread + RTX 3060-class hardware, with an expected **~30 FPS at 1080p**; a dedicated server can run the simulation and free the client CPU. It is not the starting scale, and it is not a promise on minimum hardware.
- Every citizen has a record and a household, but the population is simulated in **cohorts** grouped by district, building type, and needs band. Individual agents are used near the camera and for selected citizens. The full model is in [[07 - Simulation and AI]] §3.
- The player manages **districts and systems**, not a million individual people: heatmaps, statistics, policies, service coverage, and sampled citizen stories.
- The city's UI scales from a village dashboard to a metropolitan region dashboard. The same panels work at every size; the aggregation changes.

### Citizens

- Citizens are NPCs. They are not player-controlled.
- They live in households, work jobs, need food/rest/hygiene/social/fun/safety, and form opinions about the city.
- Off-screen citizens are simulated statistically; visible citizens are simulated and rendered as agents.
- Citizens move between buildings via the road/sidewalk network and transit. They do not pathfind through building interiors in v1; a building's rooms are abstracted once they enter.

### Needs and happiness

- **Needs:** hunger, rest, hygiene, social, fun, safety, health.
- **Happiness** is a weighted aggregate plus modifiers (housing quality, noise, pollution, commute, services, taxes).
- Unmet needs cause complaints, health problems, and eventually move-out.
- Happiness is a feedback signal, not a win condition.

### Jobs and production

- Buildings provide job slots. Citizens have skills and commute to work.
- Workplaces consume inputs, labor, and power to produce outputs.
- Commercial buildings sell goods to citizens; industrial buildings produce goods and pollution; offices provide services and tax revenue.
- Production chains are data-driven: recipes, inputs, outputs, byproducts, time, workers, power.

### Primary industries and the living world

The first economy is built on the land around the settlement. These jobs are not abstract income sources; they have workplaces, tools, routes, and visible work loops.

| Job | Workplace | Work loop | Outputs | World interaction |
|---|---|---|---|---|
| **Lumberjack** | Lumber camp, sawmill | Find mature tree → chop → carry logs → replant sapling | Logs, timber, branches, saplings | Harvests and regrows forests; overlogging depletes the area |
| **Farmer** | Farmhouse, barn, silo | Plow → plant → water/tend → harvest → store; livestock later | Grain, vegetables, milk, eggs, meat, wool | Fields have soil, water, crop growth, pests, and seasons |
| **Hunter** | Hunting lodge | Patrol → track → hunt → carry meat/hide home | Meat, hides, fur, pest control | Wildlife populations; overhunting depletes; predators and pests affect farms |

- **Forestry:** trees are entities with species, growth stage, and wood volume. A lumberjack replants; a managed forest is sustainable; clear-cutting is fast but depletes the land.
- **Agriculture:** fields are plots with crop type, soil quality, water, growth stage, and pests. Farmers plant, tend, and harvest; livestock (cows, chickens, sheep) are a later sub-system. Seasons are at launch with a toggle and matter for growth.
- **Hunting:** wildlife lives in populations per region, with habitat, food, predators, and migration. A hunter can take a contract to thin rabbits or boars that damage crops, or to cull predators threatening livestock.
- **Early loop:** wood + food + hides → houses, a sawmill, a market, a well → a village that can survive winter.
- **Late loop:** primary industries move outward, become specialized, and feed a metropolis through freight and trade. The player can choose sustainable forestry, intensive agriculture, or import-dependent growth.

The living-world layer is intentionally **light**: regrowth, depletion, pests, and predators, not a full ecology simulation. The goal is meaningful decisions, not a biology paper.

### Utilities

| Utility | Model | Failure mode |
|---|---|---|
| Power | Generation + capacity + consumption + storage; grid connectivity | Brownouts; buildings lose function |
| Water | Pumps + pipes + towers + consumption | No water; hygiene and health collapse |
| Sewage | Pipes + treatment + discharge | Pollution; health penalties |
| Garbage | Generation + trucks + landfills/recycling | Overflow; pollution; happiness |
| Food | Farms, hunting, fishing, imports + grocery coverage | Hunger; unrest |
| Noise | Emitters + propagation + insulation | Sleep/health penalties |
| Air pollution | Emitters + diffusion + weather | Health penalties; land value drop |
| Transit | Bus/tram/metro lines + capacity | Commute time; traffic; happiness |

### Safety and crime

- Police stations cover completed homes and workplaces within their radius. A settlement's **crime rate** rises with density and an unemployment proxy and falls as police coverage grows; **safety** follows the rate more slowly and recovers while coverage holds.
- Crime is neutral without police: no crime state is written, the F1 **Safety** row reads `—`, and tax income is unchanged. With police, the per-settlement multiplier scales the settlement surcharge and feeds the demand panel.
- The local settlement screen (`F10`) shows the read-only per-settlement breakdown from `crime_settlements_state(seed)`: each settlement row carries its police coverage percentage/counts with explicit zero/no-coverage fallbacks, and the selected detail adds population served, crime rate, safety, tax penalty, and incident count; connected mode reports a localized unavailable reason instead of inventing values.
- The HUD raises one warning when the crime rate is high or coverage is low. Per-placement land value and monthly rent are modeled from coverage, parks, crime safety, industry and road proximity, and building condition; `Ctrl+V` opens a read-only panel with one row per settlement (average value and low/fair/high band, rent total, top drivers) and a deduped drop-band toast. The selected-building details card also shows the cached per-placement land-value band, score, and rent as a read-only context row, alongside the owning settlement, containing district policy, and stored policy summary (zone rate for the building kind, service funding percent, tax multiplier, and construction switch), or `—` with a reason when a store or value is absent; it never ticks or invents a value. Land value itself remains informational, while building condition separately drives the economic efficiency band described under Fire, damage, and decay. The F7 heatmap's **Land value** mode renders those cached per-placement scores read-only on a fixed `0–3` color ramp with Low/Fair/High threshold counts and legend range, clamps counted out-of-range finite values, skips missing/unpaired rows without fabricated values, and never ticks or writes the store. A read-only per-cell bridge query, `land_value_cell(seed, cell_x, cell_z)`, derives the same score, 11 signals, and per-m² rent factor/rates for any whole-metre world cell on demand (pristine condition on open ground, live completed-building condition inside a footprint) without ticking, opening the cache, writing a store, or changing a save/checksum; non-finite/fractional/out-of-range coordinates are rejected and an unloaded world reports `no_world` without a fabricated score. Tracked per-settlement `CrimeStore` states now feed this model: a cell/placement centre attributed to a settlement with a same-seed covered `CrimeState` uses that state's actual `safety` for `crime_safety` (keeping `police_coverage` from coverage) and multiplies the clamped core score by `CrimeState::land_value_penalty()` as a final policy multiplier, with cached monthly rents derived from the penalized value; the additive cell payload reports `crime_tracked`/`crime_land_value_penalty`/`crime_safety_source`. Neutral/untracked/outside-settlement points or absent crime stores keep the exact police-coverage fallback and neutral `1.0` penalty, leaving existing values, checksums, saves, and the `LandValueStore` v1 schema byte-identical. Cached rows derive the same policy without mutating stored entries, `advance` preserves tracked safety and the derived policy, read-only queries never tick or write, and `land_value_tick` still refuses under `content_read_only` (docs/57, docs/62 §7.3, docs/100 B-345).

### Transit lines

- The Mayor bus tool (`Shift+L`) draws a polyline of stops along road cells: click/A adds a stop, dragging paints consecutive road cells, `Enter`/A commits a line with a fixed 5,000 build cost, and `Esc`/B cancels. Backspace removes the last pending stop; aiming at a committed stop or line and pressing the tool key or Backspace starts a removal confirmation that refunds 50% (2,500).
- A committed line carries 40 passengers, a 600 s headway, and a 2.0 fare. The overlay draws deterministic per-line colored ribbons and named stop discs (`Line N · Stop K`); the HUD chip reads live lines, stops, riders/day, and coverage from `transit_state()`.
- Committed lines can be edited from the focusable **Edit lines** HUD button or `Ctrl+L`: the modal lists lines in ascending id order, selects one, edits its optional custom name (trimmed, at most 48 characters, no control characters; empty restores `Line N`) plus headway (30–86,400 s), vehicle capacity (1–1,000), fare (0–1,000), and optional operating hours (start/end minutes of day, both blank = 24h full-day service), applies through `transit_update_line_with_schedule`, and reports localized refusal codes without mutating or ticking. Both schedule minutes must lie in 0–1440 with start before end; invalid, partial, or inverted windows refuse with stable `invalid_service_window`/`incomplete_service_window` codes. A line with hours derives trips/day and daily capacity from the service window (`(end-start)*60 / headway`, floored at 1), while legacy lines omit the fields, serialize byte-identically, and stay 24h; clearing both bounds restores full-day service. Duplicating a line copies its operating hours atomically alongside stops/capacity/headway/fare. Esc/B cancels, focus returns to the opener, and the panel is pad/keyboard accessible, EN/DE, live-announced, reduced-motion safe, and hidden/restored by photo mode. `transit_lines()` adds `name` and `label`; names persist only in the existing transit store with an omitted empty field, so unnamed saves stay byte-identical. See [[100 - Manual Test Checklist]] B-54 follow-up; headless contract `TRANSIT_LINE_EDIT status=ok checks=<n> name=1 headway=1 capacity=1 fare=1 persist=1 refuse=1 pad=1 i18n=1` (`scripts/smoke_bus_line_editor.sh`).
- `Ctrl+M` (or the focusable **Bus markers** HUD button, or pad MISC1) toggles a read-only stop-post and rider overlay: one post per snapped stop cell coloured by line and one rider capsule per line moving deterministically by `game_seconds` modulo the line headway. Reduced motion pins the rider phase; the toggle never mutates the transit, placement, or economy stores, photo mode hides and restores the layer/chip/button, save/load clears it, and the localized legend names line/stop/rider counts. See [[100 - Manual Test Checklist]] B-76.
- Ridership is aggregate: a deterministic share of commute trips whose home and workplace lie within 250 m of a line's stops, capped by daily line capacity. The store writes no `transit` save key while empty.

### Traffic

- The road network is a graph. Vehicles are visual agents; traffic flow is simulated per segment.
- Commute demand comes from households going to jobs and services.
- Congestion increases commute time, which reduces happiness and economic output.
- v1 uses a simplified lane/segment model with visual cars, not full per-vehicle physics.

### Economy

- **Treasury:** income (taxes, trade, fees) minus expenses (upkeep, loans, construction).
- **Taxes:** residential/commercial/industrial/office rates; districts set per-zone rates at 50–150% of the base rate, with a live monthly-income projection and explicit Confirm/Cancel; happiness and growth effects. In-game, the F1 **District policy rates** row (or `Shift+D`) opens the containing policy's residential/commercial/industrial zone rate and service funding `50–150%` editor with pending old → new values, live bridge tax-income and civic-upkeep projections, clamp reasons, and explicit Confirm/Cancel; neutral policies omit `zone_rates`.
- **Trade:** import/export at the map edge; prices fluctuate; contracts later.
- **Loans:** fixed-rate loans with simple daily interest and scheduled principal; early repayment from the F1 **Loans & debt** section charges only the outstanding principal (capped, no interest penalty) and removes a paid-off loan; bankruptcy triggers emergency measures, not a game-over screen.
- **Construction:** project budget committed at placement; materials/wages draw down as work progresses; financing later.
- **Balance goal:** the player should feel pressure but always have a lever to pull.

## 6. Progression and ages

Ages are the long-term arc. They change materials, structural limits, building types, jobs, and the visual language of the city.

### Draft age table

| Age | Unlock trigger | Materials | Typical max stories | Signature buildings | New systems |
|---|---|---|---|---|---|
| **Wood** | Start | Timber, thatch, stone, clay, lime | 3 | Tent, shed, hut, timber house, lumber camp, farm, hunting lodge, well, market stall | Forestry, agriculture, hunting, water, food, basic housing |
| **Masonry** | 250 population + research | Brick, stone, glass, mortar | 6 | Stone house, half-timber house, town hall, bakery, school, sawmill, aqueduct, chapel | Education, sanitation, fire risk, masonry construction |
| **Industrial** | 20,000 population + coal | Steel, concrete, coal, iron | 12 | Factory, refinery, rail depot, power plant, tenement | Power, rail, heavy pollution, mass housing |
| **Modern** | 150,000 population + electricity | Reinforced concrete, steel, glass, aluminum | 30 | Office tower, apartment block, hospital, subway | Density, transit, health, high-rise construction |
| **Information** | 750,000 population + research | Composites, electronics, solar | 80+ | Data center, solar farm, monorail, university, supertall | High-tech jobs, sustainability, 1M+ metropolis |

> [!note] Implementation
> Population-driven ages (4.1), structural limits (4.2), and the research pool/tech tree with structural age gates (4.3) are implemented in [[59 - Progression and Ages]], [[60 - Structural Limits]], and [[61 - Research]].

> [!warning] Draft numbers
> Population thresholds, story limits, and building names are placeholders. They exist to test the progression curve and the structural-rule system, not to lock the design. The 1M+ target means the late ages must support a very long campaign or a very large sandbox city.

### How ages work

- **Research** is generated by schools, universities, libraries, and specific buildings. It is a city-wide pool, not a per-building tech tree (v1).
- **Population milestones** gate the big transitions; research gates specific unlocks.
- **Materials** unlock with ages; a blueprint that uses steel cannot be placed in the Wood age.
- **Structural limits** are material-based, not purely age-based. Wood is limited to 2 stories; brick to 4; steel to 8; reinforced concrete to 20; composites to 40. A player can build a 4-story brick building in the Masonry age, but not a 4-story timber one.
- **Blueprints carry an age tier.** The library can show "unlocked in: Industrial." Placing an out-of-age blueprint is blocked or warned.
- **Visual progression:** roads, roofs, windows, streetlights, and vehicles change with age. The city should *look* like it has progressed.
- **Obsolescence:** older buildings remain usable but become less efficient, more polluting, or more expensive to maintain. The player can retrofit them.

### Technology tree

- Nodes: materials, building types, services, policies, infrastructure, efficiency.
- Example branches: construction, water/sanitation, power, transport, education, health, commerce, industry, environment.
- Dependencies are data-driven so mods can add nodes.
- The UI is a graph with clear prerequisites and a search box.

## 7. Building rules

### Rooms

- A room is an enclosed air volume inside a building, detected by flood fill from the exterior.
- Doors and windows are boundary elements. Doors connect rooms; windows provide light and ventilation.
- A room's type is inferred from its props: bed → bedroom; stove/oven → kitchen; toilet/shower → bathroom; sofa/table → living/dining; machine → workshop/factory; counter/shelf → shop/storage; desk/blackboard → office/classroom.
- Multi-function rooms are allowed. A studio apartment can be bedroom + kitchen + living in one volume.
- Room quality: area, height, light (windows), ventilation, finish materials, privacy, noise, pollution.

### Capacity

- Residential capacity = beds, modified by room sharing and floor area per person.
- A house with one bed cannot hold more than one resident (unless the design allows couples sharing a double bed).
- Overcrowding is possible but penalized: more residents than beds/area → happiness and health penalties.
- Commercial/industrial capacity = job slots from workstations and machines.

### Class

Building class is a score, not a single threshold:

```
class_score =
  area_per_resident
  + amenity_score (private bath, kitchen, living room, balcony, garden)
  + material_quality
  + service_access (schools, clinic, park, transit)
  - noise
  - pollution
  - overcrowding
  - commute_time
```

- **Lower class:** small, shared facilities, few amenities, poor services.
- **Middle class:** private kitchen/bath, adequate space, some amenities.
- **Upper class:** generous space, high-quality materials, views, private outdoor space, excellent services.
- Class affects rent, tax revenue, happiness, and demand.
- The player can intentionally build affordable housing; it should be viable, not a trap.

### Structure

- Every solid voxel must be connected to the ground through a support path, or be within a material's cantilever limit.
- Materials have strength, weight, maximum unsupported span, fire rating, and foundation/bracing requirements.
- **Height is set by the structural system**, not just the material:

| System | Initial max |
|---|---|
| Tent / lean-to | 1 temporary level |
| Timber shed | 1 story |
| Timber house | **2–3 stories + roof** |
| Load-bearing stone | 2–3 stories + roof |
| Half-timber with stone ground floor | **3–4 stories + roof** |
| Brick masonry | 4–6 stories |
| Reinforced concrete | **20–30 stories** |
| Steel frame | 40–80 stories |
| Composite steel/concrete | 80+ stories |
| Glass curtain wall | Non-structural; height set by the frame |

- **Composite construction is allowed**: stone ground floor + timber upper, concrete podium + steel tower, etc. The weakest support in the load path sets the limit.
- **Glass facades are cladding, not structure.** They can improve light, prestige, energy, and class, but do not add height.
- Tall buildings also need service gates: elevators, water pressure, fire suppression, wind bracing, structural engineering, and HVAC.
- Load-bearing walls and columns can be marked explicitly; the validator can also infer them.
- The validator highlights problems in Architect Mode and blocks placing a structurally invalid blueprint (with a sandbox override).
- Advanced structural simulation (stress, buckling, settlement) is out of scope for v1.
- **No material minimum height:** a one-story concrete or stone building is valid. Materials have maximums, not minimums; service gates are separate.
- **Basements:** cellars and utility basements are supported from the start; habitable basements and underground parking come later. Basements do not count toward above-ground stories but add load, depth, and excavation cost. See D-025.
- Full details: [[17 - Materials and Structure]].

### Interior access

- Buildings need at least one exterior door at ground level (or a valid entrance).
- Rooms need a path to the entrance through doors/stairs/elevators.
- In v1, NPCs do not pathfind through interiors; the building is abstracted once entered. The validator still checks that the layout is plausible for the player and for future citizen mode.
- Elevators are required above a certain height (e.g., 5 stories) or the building is unreachable for some citizens.
- Accessibility (wheelchairs, elderly) is a later refinement.

### Fire, damage, and decay

- **Fire risk** from materials, kitchens, heating, and exits. Fire spread and firefighting are later; v1 can use a risk stat and insurance cost.
- **Damage** from disasters is later. v1 has condition/maintenance, not destruction.
- **Decay:** completed buildings lose 2% condition per simulated year; maintenance budget affects it, and neglect raises upkeep and lowers class. Condition now has a real economic effect: efficiency follows the linear band `0.25 + 0.75 × condition` (exactly `1.0` at full condition), scaling completed-building tax income and industry production to as low as 25%; the F1 Resources & production overview reads the same live placement condition and applies the same condition factor to reported daily output, while full-condition worlds stay byte-identical. A completed building below 50% condition raises one deduped warning toast naming it and the Repair action. The details card shows condition, efficiency, and the monthly income repair recovers; the F1 **Maintenance** section lists damaged completed buildings, skip reasons, total repair cost, and total monthly income gain. **Repair all** repairs every eligible building after a Cancel-default confirmation that names the exact count and cost and charges the total once.

## 8. Multiplayer roles

Full architecture: [[05 - Multiplayer]].

| Role | Can do |
|---|---|
| **Host / Admin** | Everything: time control, speed, permissions, mods, save management |
| **Mayor** | Budget, taxes, policies, place/demolish buildings, roads, zones, services |
| **Architect** | Architect Mode building, save blueprints, edit unlocked blueprints |
| **Builder (player role)** | Place/remove voxels in Architect Mode but cannot save to the shared library; not an NPC construction trade |
| **Viewer** | Fly/walk, inspect, chat; no edits |

- Permissions are configurable per player or per role.
- Shared treasury by default; separate treasuries are a server option (later).
- Blueprint editing uses a lock/claim to avoid simultaneous conflicting edits.
- **Time control:** an admin with `time.control` can pause, resume, or set speed directly. Other players can start a time vote; a simple majority of online players passes it. One vote at a time, with a cooldown.
- `time.control` is admin-only by default and can be granted to other roles.
- Text chat and ping system at launch; voice later.

## 9. Sandbox vs campaign

| Mode | Description |
|---|---|
| **Sandbox** | Infinite money optional, all ages unlockable, no fail state. The creative mode of the city builder. |
| **Standard** | Normal economy, progression, failure pressure. The default. |
| **Scenario / campaign** | Authored maps with goals and constraints. v1 ships one tutorial scenario; more later. |
| **Challenge** | Modifiers: limited water, harsh winter, no imports, etc. Later. |

## 10. UX principles

1. **Readable at a glance.** A player should identify a building's function from silhouette, materials, and signage.
2. **Few clicks to place.** Blueprint → preview → confirm. Stats before purchase.
3. **Undo everything.** Placement, demolition, painting, blueprint edits.
4. **Explain the why.** Tooltips show causes, not just numbers.
5. **Warn before failure.** Placement validation, budget warnings, utility shortages.
6. **No hidden math.** The player can inspect the formula behind a stat.
7. **Search and filter everywhere.** The library and build menus will be large.
8. **Colorblind-safe overlays.** Never rely on red/green alone.
9. **Tutorial by doing.** The first scenario teaches by placing a lumber camp, a farm, a well, and a house.
10. **Respect the player's time.** Fast-forward, blueprints, copy/paste, and templates.
11. **Localize from day one.** English + German at launch; all user-facing strings are keys; each player picks their own language, including in multiplayer. See [[16 - Localization]].

## 11. Open design questions

These are tracked formally in [[09 - Open Questions]]. The design-critical ones:

- **Q-002:** Target multiplayer scale: 8-player co-op, or public servers with more players?
- **Q-066:** Multiple settlements with per-player ownership; how are permissions and shared services handled?
- **Q-007:** Campaign, sandbox, or both at launch?
- **Q-009:** Furniture as props, voxels, or both? The current proposal is both: voxels for structure, props for function.
- **Q-011:** Global grid vs local grid with rotation? Sloped terrain?
- **Q-021:** Direct placement only, zoning only, or both? The current proposal is both, with zoning growing from the library.
- **Q-022:** Real-time with pause, or turn-based? The current assumption is real-time.
- **Q-023:** Day/night cycle? v1 has it; seasons are accepted with a toggle, weather is later.
- **Q-024:** Disasters? v1 has risk stats but not active disasters.
