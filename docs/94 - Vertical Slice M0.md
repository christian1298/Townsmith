---
title: Vertical Slice M0
project: Townsmith
status: active
updated: 2026-12-04
tags: [phase-8, vertical-slice, gameplay]
---

# 94 — Vertical Slice M0

> [!summary]
> M0 is the first **assembled player loop**: a single-player "First Settlement" session of 30–45 minutes that starts on empty terrain and ends with a working settlement. It uses the systems already in the Rust core and the placement sandbox. It adds flow, objectives, and presentation — not new simulation depth.

## 1. Why M0 exists

Milestone bookkeeping counts systems: terrain, placement, construction, economy, population, multiplayer, modding. Those systems exist and are tested, but the project has never joined them into a playable session. Launching the game currently offers a terrain demo, a placement sandbox, an editor, and benchmark scenes.

M0 closes that gap. It is deliberately small: one map, one settlement, three building types, five objectives, one save slot. Success is measured by a playtest, not by test count.

## 2. Session target

| Property | M0 target |
|---|---|
| Map | 1 km × 1 km procedural region, fixed seed |
| Start | Empty terrain with a highlighted founding site |
| Buildings | Lumber camp, farm, house (starter blueprints) + roads |
| Citizens | 10 visible residents |
| Objectives | 5, sequential, with HUD progress |
| Economy | Treasury, construction cost, taxes, upkeep |
| Modes | Placement sandbox (Mayor view) with Architect entry for the house |
| Save | One autosaving slot + Resume from the main menu |
| Length | 30–45 minutes |

**M0 is successful when** a new player can start from the menu, follow the objectives, place the three buildings, connect them with a road, see residents move in, and reach "Settlement founded" without reading developer docs.

## 3. The loop

1. **Found.** New City opens the campaign at a marked site with a starter kit and the first objective visible.
2. **Lumber camp.** Place the lumber camp near the site; construction completes through the existing phased site flow.
3. **Farm.** Place the farm; food production starts.
4. **Road.** Connect the three sites; the objective checks road adjacency.
5. **House.** Enter Architect mode, place the starter house, return to Mayor mode.
6. **Move in.** Residents arrive; population reaches 10; the campaign completes and switches to free play.

Out-of-order placement never blocks: objectives complete when their condition is met, and the HUD always shows the next incomplete one.

## 4. What M0 reuses

- `world_placement.tscn` ghost, footprint validation, placement persistence, and camera.
- The bridge construction clock, treasury, population, jobs, and settlement stores.
- The existing save path (`user://world_placement/world.json`).
- The blueprint package format and the starter `acceptance_house.tsbp`.
- The localization table and screen-reader patterns.

M0 adds no new Rust simulation mechanics. If a condition cannot be read from an existing bridge call, the slice adds a read-only query rather than a new rule.

## 5. Slices

| Slice | Deliverable | Acceptance |
|---|---|---|
| M0.1 | `godot/campaign.gd`: objective state machine, pure and deterministic | `CAMPAIGN status=ok checks=N` headless smoke |
| M0.2 | Objective panel + HUD wiring in the world scene | Panel shows current objective, progress, and completion toast |
| M0.3 | "New City" campaign entry, founding site, starter kit | Menu starts the campaign at the site with three blueprints |
| M0.4 | Autosave slot + Resume entry in the menu | Relaunch resumes the same settlement and objective |
| M0.5 | Completion state and free-play switch | Finishing the fifth objective shows "Settlement founded" |
| M0.6 | Playtest capture and docs | A recorded session reaches completion |

## 6. Objective contract

Each objective has a stable id, a localization key pair (title, hint), and one predicate over campaign state:

| Id | Predicate |
|---|---|
| `lumber_camp` | one completed placement tagged `lumber_camp` |
| `farm` | one completed placement tagged `farm` |
| `road_link` | a road connects the lumber camp and the farm |
| `house` | one completed placement tagged `house` |
| `move_in` | population ≥ 10 |

State is a plain dictionary (`population`, `completed` placement tags, `road_linked`), so the state machine is testable without a scene. Placement tags come from the starter kit and are stored per placed blueprint id.

## 7. Non-goals

No new ages, no 300-citizen target, no multiplayer, no mod-authored objectives, no tutorial cinematics, no art pass beyond readable placeholders, no new save schema version, no changes to the deterministic benchmark scenes.

## 8. Definition of done

- [ ] Menu → M0 → completion in one session without developer tools.
- [ ] All five objectives complete in order and out of order.
- [ ] Resume restores the settlement, treasury, placements, and objective progress.
- [ ] The campaign smoke and the existing world/placement smokes stay green.
- [ ] A playtest capture records completion and time-to-complete.
- [ ] `docs/00` distinguishes "systems implemented" from "playable slice".
