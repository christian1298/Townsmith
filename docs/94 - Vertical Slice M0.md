---
title: Vertical Slice M0
project: Townsmith
status: active
updated: 2026-12-25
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
| Objectives | The 5 existing tutorial steps + a move-in finale, with a prominent HUD panel |
| Economy | Treasury, construction cost, taxes, upkeep |
| Modes | Placement sandbox (Mayor view) with Architect entry for the house |
| Save | One autosaving slot + Resume from the main menu |
| Length | 30–45 minutes |

**M0 is successful when** a new player can start from the menu, follow the objectives, place the three buildings, connect them with a road, see residents move in, and reach "Settlement founded" without reading developer docs.

## 3. The loop

1. **Found.** New City opens the campaign at a marked site with a starter kit and the first objective visible.
2. **Lumber camp.** Place a starter building and add a lumberjack site; the existing tutorial marks the step.
3. **Farm.** Add a farm site.
4. **Well.** Add a water utility.
5. **House.** Place the starter home and wait for construction; residents move in.
6. **School.** Add a school service.
7. **Move in.** Population reaches 10; the campaign completes and switches to free play.

Out-of-order placement never blocks: the tutorial marks every satisfied step, and the panel always highlights the first incomplete one.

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
| M0.6 | Playtest capture and docs | A recorded session reaches completion (see [[playtest/README|M0 playtest handoff]]) |

### Status (2026-12-04)

| Slice | State |
|---|---|
| M0.1 objective state | **Superseded** by the existing derived `tutorial_state()`; the parallel state machine was closed unmerged (#683) |
| M0.2 objective panel | **Merged** (#686): top-center panel, EN/DE, screen-reader text, founded state, `CAMPAIGN_PANEL` smoke |
| M0.3 campaign entry | **Merged** (#687): New City consumes a one-shot flag and shows a founding welcome |
| M0.4 resume + autosave | **Merged** (#684): Resume City entry, one-shot `AppState` hand-off, 30 s autosave, `RESUME` smoke |
| M0.5 completion | **Merged** (#687): tutorial complete + population 10 announces free play once |
| M0.6 playtest | **Pending**: a recorded session must reach completion |

What is still missing for a true first-session test: a curated starter set that puts a job-capable building, the well, and the school within easy reach; a visible founding-site marker; and a recorded playtest. The current flow reuses the full starter library and the developer HUD.

## 6. Objective contract

The objective source of truth is the existing derived tutorial, not a new saved state machine:

- `core_city::tutorial` exposes five steps in fixed order: `lumber_camp`, `farm`, `well`, `house`, `school`.
- `TownsmithCore.tutorial_state(seed)` returns `{ok, completed, total, current, current_title, complete}` from the current city; it is derived, never saved.
- The panel renders `current` and `completed/total`, using `ContentI18n.tutorials()` for titles and the step hint keys.
- `move_in` (population ≥ 10) is a session finale checked by the same HUD read, not a sixth tutorial step.

This keeps one checklist: a sandbox save can become a campaign save and vice versa, and no objective progress can diverge from the city.

## 6a. First-hour guide

New City also opens a compact, non-modal **first-hour guide** in the top-right
corner. It is deliberately narrower than a full tutorial: it teaches the exact
controls for the first road and first hut, then continues past the first
building into utilities, civic service, and the treasury. Resume never opens
it (a save keeps its stored ticks).

| Step | Live state that completes it | Control the card names |
|---|---|---|
| Place a road | `core.road_count() > 0` | `G`, then click a start and end cell |
| Place a hut blueprint | a curated residential starter (`base:cottage`, `base:tent`, …) is selected | `B` until the Cottage is selected |
| Commit the construction | that starter has a real placement/construction site | click a cell, or `A` on a pad |
| Wait for it to finish | the site reports `complete` | wait, or `C` if crew-stalled |
| Reach 5 residents | the household/city summary reports population ≥ 5 | wait, and place another hut if the first is full |
| Connect water and power | a completed home lies inside both a water and a power site radius | `U` twice on a completed job building |
| Build a school or clinic | an operational school/clinic radius covers a completed home | `K` on a completed job building |
| Check your monthly budget | the dashboard's treasury block has rendered (there is no separate monthly panel) | `F1` |

The card advances itself on false → true edges and shows one short
confirmation toast per step. It is collapsible, never pauses the tree, and only
its own panel stops pointer input. **Skip guide** writes a per-profile
`first_hour.cfg` dismissal, so a later New City on the same profile stays
quiet. Completion is sticky per profile and save slot
(`[objectives] completed_slot_<slot>`); **Reset steps** clears it, and a
genuine New City clears that slot's list. `F11` (or
pad **Back**) focuses the card; Tab/D-pad moves between the controls;
Esc/B releases focus without dismissing. **Show me** appears only where a
stable target exists: it selects the nearest completed job building for the
utility and service rows, and opens the dashboard for the budget row.

**Copy** and **Export TSV** project every modeled row of both pages in fixed
order (step index, ID, page, localized title and hint, state, done, Show me,
Missing, Reason) with a localized header. The projection is read-only and
independent of the active page, current step, collapse state, and focus; an
unrenderable field becomes `—` with a localized Missing reason. Export writes
`user://exports/first_hour_guide.tsv` atomically under 1,024-row / 1 MiB caps,
and a headless clipboard reports unavailable while still recording the exact
text. `scripts/smoke_first_hour_guide_export.sh` covers the contract.

If the selected hut's 3% first installment is above the treasury balance, the
card names the real way forward: `L` for the emergency loan when one is
available, and the cheaper available starter (the Tent) when one exists.
Otherwise it says to save up from taxes and jobs. It is never a dead end.

## 7. Non-goals

No new ages, no 300-citizen target, no multiplayer, no mod-authored objectives, no tutorial cinematics, no art pass beyond readable placeholders, no new save schema version, no changes to the deterministic benchmark scenes.

## 8. Definition of done

- [x] Menu → M0 entry exists and shows the objective panel.
- [x] All five tutorial steps render and complete out of order (derived state).
- [x] Resume restores the settlement and objective progress.
- [x] Existing world/placement/locale smokes stay green; panel and resume have their own smokes.
- [ ] A curated starter kit and founding-site marker make the first ten minutes self-explanatory.
- [ ] A playtest capture records completion and time-to-complete.
- [x] `docs/00` distinguishes "systems implemented" from "playable slice".

## 9. Verification

The M0 contracts run as one headless gate:

```bash
TMPDIR=/path/to/tmp GODOT=/path/to/godot ./scripts/smoke_m0.sh [log-dir]
```

`scripts/smoke_m0.sh` reads the canonical list in `scripts/m0_smoke_list.sh`
and runs the seventeen smokes in order — main menu, campaign panel, resume,
world scene, pause menu, save as, controls help, playtest capture, autosave UI,
autosave dirty, autosave async, campaign intro, campaign toast, campaign trade,
campaign balance, save slots, and the main-menu slot picker — writes each one's
output under `log-dir` (default: a fresh `mktemp -d`), and prints exactly one
summary line on stdout:

```text
M0_SMOKE status=ok smokes=17 log=<dir>
```

It fails fast on the first non-zero step and prints
`M0_SMOKE status=error step=<name>`; the per-smoke log holds the diagnostics.
`GODOT` and `TMPDIR` follow the same conventions as the individual scripts.
Every smoke uses its own isolated save directory, so the order groups the
player loop for readability rather than sharing state.

The **Godot M0 smokes** job (`.github/workflows/ci.yml`) does not duplicate the
list either. A small `m0-smokes-list` job runs
`scripts/m0_smoke_list.sh --json` and guards drift; the smoke matrix consumes
the same canonical list through `scripts/run_m0_smokes.sh SHARD 4` across four
`Godot M0 smokes (<shard>)` jobs. Each shard runs its deterministic modulo
slice (five-minute timeout per smoke), writes `m0-smoke-<shard>.log`, and
uploads it as `m0-smoke-log-<shard>` even when a smoke fails. A final
`Godot M0 smokes` aggregate job keeps the check name stable while the four
shards isolate failures. Each Godot job uses the shared
`.github/actions/setup-godot` composite action: strip the hosted runner's
broken third-party Microsoft apt source, install runtime libraries and Godot
4.7.2, build `godot_ext` and copy the library into `godot/bin/`, build the
debug server when requested, and import the project once before the smokes.

`scripts/smoke_m0_list.sh` is the drift guard. It requires every marked
`# m0-smoke` script to appear in the list and every listed entry to exist, stay
marked, be tracked, and keep git mode 100755; it prints
`M0_LIST status=ok entries=17 missing=0 stale=0` and runs in the
`m0-smokes-list` CI job. Adding an M0 smoke is therefore one list edit plus the
header marker, not two independent lists (Q-133, answered 2026-12-12).

`scripts/smoke_m0_list.sh --json` reports the same guard as one deterministic
compact JSON object on stdout with stable key order:

```json
{"status":"ok","entries":17,"missing":0,"stale":0}
```

| Field | Meaning |
|---|---|
| `status` | `ok` or `error` |
| `entries` | Canonical list entry count (`0` when the list command fails) |
| `missing` | Marked smokes absent from the canonical list |
| `stale` | Listed entries that are absent, untracked, unmarked, or not mode 100755 |
| `error` | Failure category: `drift`, `list_error`, or `invalid_argument` |
| `code` | Stable failure token (for example `drift`, `list_command_failed`, `duplicate_json`, `invalid_json_value`, `unknown_option`, `unexpected_positional`) |

Exit codes are `0` for a clean guard, `1` for drift or a canonical-list command
failure, and `2` for invalid arguments. Drift with `--json` prints, for example:

```json
{"status":"error","error":"drift","code":"drift","entries":17,"missing":1,"stale":0}
```

A list command failure prints
`{"status":"error","error":"list_error","code":"list_command_failed","entries":0,"missing":0,"stale":0}`.
Invalid arguments (unknown options, positionals, `--json=VALUE`, duplicate
`--json` or `--self-test`) exit 2; when JSON was requested or implied they print
`{"status":"error","error":"invalid_argument","code":"<code>","entries":0,"missing":0,"stale":0}`
on stdout. Without `--json`, the text marker, drift markers, stderr
diagnostics, and exit codes are unchanged. `scripts/smoke_m0_list.sh --self-test`
runs deterministic fixture checks and prints
`M0_LIST_SELF_TEST status=ok checks=14` (`--self-test --json` prints
`{"status":"ok","checks":14}`).

The editor authoring contracts are separate from this M0 list. The same
`godot-smoke` job also runs all sixteen editor contracts in one bounded step
(`palette`, `stats`, `metadata`, `history`, `onboarding`, `library_save`,
`thumbnail`, `metrics`, `playtest_session`, `doors`, `shapes`, `grid`,
`selection`, `help`, `surface`, `chunk_mesh`); no editor contract is
local-only. [[99 - Editor Roadmap]] §2 lists the set and its 33 s runtime.

The standalone UI smoke registry has its own drift guard,
`scripts/check_ui_smoke_registry.sh`: every tracked `scripts/smoke_*.sh` must
be in `scripts/run_standalone_ui_smokes.sh`, the canonical M0 list, a CI job,
or `scripts/ui_smoke_registry_allowlist.txt` with an explicit category and
reason. It also validates registry uniqueness, executable scripts, and stale
allowlist rows (`UI_SMOKE_REGISTRY status=ok scripts=427 registered=227
m0=17 ci=134 allowlisted=59 missing=0 duplicate=0 unregistered=0 stale=0
malformed=0`). `--json` prints one compact strict-JSON object with the same
counts or a bounded `{"status":"error","code":...,"message":...}` object, and
`--self-test --json` prints `{"status":"ok","cases":17}`.

## 10. M0 playtest capture (2026-12-05)

For the current fresh-tester procedure — profile setup, default-save protection, capture form, export, validation, and after-session checklist — use [[playtest/README|M0 playtest handoff]].

The standalone Q-101 form now has an M0 profile; the default Q-101 route and marker are unchanged.

```bash
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_playtest_m0.sh
godot --path godot res://playtest_capture.tscn -- --profile m0
```

- Stages: `orient` 0–3, `lumber_camp` 3–8, `farm` 8–14, `road` 14–18, `house` 18–24, `move_in` 24–30, `free_play` 30–35, `ratings` 35–40.
- The report adds top-level `profile` and `route_id` (`m0`), and `route.id/title/source/total_minutes` reflect the 40-minute M0 route.
- `--smoke --profile m0` prints `PLAYTEST_CAPTURE profile=m0 stages=8 checks=11 status=ok`; `scripts/smoke_playtest_m0.sh` runs it twice, validates the identity and all eight stages, and diffs the payloads without `captured_at`.
- Marking a stage complete and the free-play transition still require a human session; the smoke validates the form, not the game.

M0.6 remains open until a recorded session reaches the `free_play` stage with the M0 build.

## 11. Campaign starter kit and founding marker (2026-12-05)

A fresh **New City** session now starts with a curated kit and a visible site:

- Curated order is `base:workshop`, `base:cottage`, `base:school`. Only ids the starter catalog reports `available` are cycled, so a Wood-age start cycles workshop then cottage; the school joins once Masonry unlocks it. `curated=3` reports the configured kit size, not the currently available count.
- The first curated id (workshop) is selected automatically at campaign start; the sandbox still cycles the full starter library.
- A torus ring and a `Label3D` (`base.ui.campaign.site_marker`, EN "Founding site" / DE "Gründungsort") sit at `(169, 41.5, 125)` in the `campaign_site_marker` group. The marker hides after the first successful campaign placement.
- `scripts/smoke_campaign_starter.sh` prints `CAMPAIGN_STARTER status=ok curated=3 first=base:workshop marker=1`; existing world, panel, menu, and resume smokes keep their pins.

Resume and `--scene-smoke` never enable the campaign kit or marker.

## 12. Pause menu (2026-12-05)

Esc in the world scene (with no modal, panel, or mode consuming it) opens an in-engine pause overlay. It pauses the tree, owns the keyboard/gamepad until Resume or Main Menu, and offers Resume, Save Now, Main Menu, and Quit.

- `Save Now` calls the world's existing save path and reports success/failure in the overlay.
- Main Menu unpauses before changing scenes; Quit uses the same exit path as the window close.
- The overlay is a modal focus surface with localized names/descriptions (EN/DE) and a bounded screen-reader status.
- Below the four buttons sits an audio row: a master-volume slider (0–100, step 1) and a mute toggle. The focus ring continues into both; Left/Right (or `ui_left`/`ui_right`) adjust the focused slider, Enter/A toggles mute, and Esc/B still resumes. The world stays paused throughout.
- Both controls reuse `MenuSettings` (the shared `user://settings.cfg`, defaults, sanitizing, and save errors) and apply to the `Master` bus immediately. Changes persist once per discrete key press or slider drag end — never per frame — and a successful write is silent, so the status line is reserved for a failed save.
- The slider and toggle carry localized names and descriptions that include the current volume and mute state (≤160 chars).
- `scripts/smoke_pause_menu.sh` runs headless against an isolated `user://pause_settings_smoke.cfg` and pins `PAUSE_MENU status=ok checks=25`, `PAUSE_MENU_SETTINGS status=ok checks=12`, and `PAUSE_MENU_SMOKE status=ok`; it is part of `scripts/smoke_m0.sh`.

## 13. Status (2026-12-05)

**Playable.** The M0 loop is assembled end to end:

| Slice | State |
|---|---|
| M0.1 objectives | Superseded by the derived `core.tutorial_state` (#685) |
| M0.2 panel | Merged; polite live region with founded state (#686/#692) |
| M0.3 New City entry | Merged; welcome text, curated starter kit, founding marker (#687/#691) |
| M0.4 resume/autosave | Merged; Resume entry, 30 s autosave, one-shot load (#684) |
| M0.5 completion | Merged; free-play message at tutorial complete + population 10 (#687) |
| M0.6 playtest | Profile merged (#690); a recorded human session is still open |
| Pause menu | Merged; Esc overlay with save/resume/main-menu/quit (#693) |
| CI | One canonical list (`scripts/m0_smoke_list.sh`) feeds both `scripts/smoke_m0.sh` and four sharded `Godot M0 smokes` CI jobs (`scripts/run_m0_smokes.sh`); `M0_LIST` guards drift |

**Still open:** a recorded first-session playtest (M0.6), difficulty/economy balance from that session, free-play polish, and the external Phase 5/6 evidence. The five-step tutorial is functional content, not a final campaign.

## 15. Save state in the front end (2026-12-05)

The main menu now shows when the save was written (`Continue from {date}`) and refuses to offer Resume for a save that is not a readable JSON object. A corrupt save is left in place with an explanatory footer; the world scene maps `corrupt_save` / `invalid_json` to `This save is corrupt and cannot be loaded.` The isolated smoke pins both the valid and corrupt states as `MAIN_MENU_SAVE`.

## 16. Campaign feedback (2026-12-05)

The world scene shows a transient top-center toast for campaign progress:

- `Objective complete: {title}` when the derived tutorial's completed count increases.
- `The first residents have moved in.` on the first transition to population ≥ 1.
- `Settlement founded — free play unlocked.` when the tutorial completes.

Toasts are non-focus, mouse-ignored, last 3.5 s, and are seeded from the first derived state so loading or resuming a save does not replay old notifications. EN/DE keys live beside the other `base.ui.campaign.*` keys.

`scripts/smoke_campaign_toast.sh` runs headless and pins `CAMPAIGN_TOAST status=ok checks=12`; it is part of `scripts/smoke_m0.sh`.

## 17. Wave status (2026-12-05)

Merged: M0 plan and status (#682/#688/#694), resume/autosave (#684), derived five-step objectives (#685), objective panel and a11y (#686/#692), New City entry and free-play completion (#687), starter kit and founding marker (#691), playtest capture profile (#690), M0 smoke aggregate and CI (#689), pause menu with audio settings (#693/#699), campaign toasts (#698), menu save state and corrupt-save rejection (#697).

Final gate: `TMPDIR=/var/tmp ./scripts/check.sh` exit 0, **2,391 tests** (2,375 unit/integration + 16 doctests), 92 binaries, on master `934de36`.

Still open: recorded human playtest (M0.6), balance from that evidence, playtest-capture friction fields (now captured), a campaign-scene performance capture (evidence probe added), and a hardcoded-string/EN-DE review.

## 19. Playtest evidence (2026-12-05)

The M0 capture profile now records per-stage friction (`smooth`/`ok`/`stuck`), a bounded note, time to the first placement, and completion time. The report shape is in [[66 - Playtest Kit]] §Export schema; the smoke pins the fields and two-run determinism.

`scripts/smoke_campaign_perf.sh` provides an evidence-only headless frame-time sample (`CAMPAIGN_PERF frames=240 avg_ms=... p95_ms=... status=ok checks=N`). It is deliberately not part of `smoke_m0.sh` or CI: headless timing is not a render gate and must not be compared across machines.

Still open: recorded human playtest (M0.6), balance from that evidence, playtest-capture friction fields, a campaign-scene performance capture, and a hardcoded-string/EN-DE review.

## 18. Opening and free play (2026-12-05)

- A fresh New City launch gets a one-shot ~2.5 s eased camera move from a wider/higher pose to the normal editor pose. It never runs on resume/load, headless, or the scene smokes; the first movement key or wheel press cancels it and leaves the current pose under player control.
- After the tutorial completes, the objective panel gains a persistent free-play hint ("place roads, homes, and workplaces; F1 opens the dashboard"), hidden while a modal or the pause overlay is open. It does not duplicate the settlement-founded toast.
- `scripts/smoke_campaign_intro.sh` pins `CAMPAIGN_INTRO status=ok checks=10`; it is part of `scripts/smoke_m0.sh`.

## 20. Balance table (2026-12-05)

M0 tuning lives in one place: `godot/campaign_balance.gd`. `BALANCE` carries the value, inclusive range, and kind for each knob; `validate()` reports missing, non-numeric, out-of-range, or non-integer-count entries. `world_placement.gd` and `campaign_panel.gd` alias the constants, so a tuning change is a data edit with no behavior code churn.

| Knob | Default | Range | Meaning |
|---|---:|---:|---|
| `starting_treasury` | 100,000 | 0–10,000,000 | New campaign treasury |
| `loan_amount` | 50,000 | 0–1,000,000 | Loan action amount |
| `founded_population` | 10 | 1–1,000,000 | Free-play completion threshold |
| `toast_seconds` | 3.5 | 0.5–15 | Campaign toast duration |
| `intro_seconds` | 2.5 | 0–10 | Opening camera move duration |
| `intro_distance_scale` | 2.6 | 1–6 | Opening camera distance multiplier |

Values are unchanged from the previous literals; this slice is a refactor, not a rebalance. Rebalance only from the recorded M0 playtest evidence. `scripts/smoke_campaign_balance.sh` pins `CAMPAIGN_BALANCE status=ok checks=14 treasury=100000 loan=50000 founded=10`; it is part of the nine-smoke aggregate.

- `scripts/smoke_campaign_intro.sh` pins `CAMPAIGN_INTRO status=ok checks=10`; it is part of `scripts/smoke_m0.sh`.

## 21. M0 string audit (2026-12-05)

The player-visible M0 surface was audited for hardcoded English and EN/DE parity: **0 blockers**, 725 keys in each locale, 0 missing keys, and 12 acceptable literals (smoke fixtures, fallback arguments, a percentage format). See [[96 - M0 String Audit]]. The follow-up is an automated parity gate, not translation work.

## 22. M0 release status (2026-12-05)

The implementation checklist is complete except for the recorded human playtest. See [[97 - M0 Release Note]] for the run instructions, controls, verification markers, and known gaps.

- M0.1–M0.5, pause, opening/free-play guidance, audit, balance table, and CI are merged.
- `scripts/smoke_m0.sh` runs sixteen smokes.
- The game is playable from **New City** to settlement founded; the remaining evidence item is one captured 30–45 minute session with `--profile m0`.

## 23. Step hints (2026-12-05)

The objective panel now shows the current step's control hint under the checklist, using `base.ui.campaign.hint.<step>`:

- lumber camp — "Select a job building and press I to add a lumberjack."
- farm — "Select a job building and press I to add a farm."
- well — "Select a completed job building and press U to add water."
- house — "Place a starter home and wait for construction to finish."
- school — "Select a completed job building and press K to add a school."

The hint is hidden when the tutorial is complete, is not a focus stop, and has a bounded screen-reader description. `CAMPAIGN_PANEL_HINT status=ok checks=5` covers EN, DE, hidden state, accessibility bounds, and input pass-through; `CAMPAIGN_PANEL checks=19` is unchanged.

## 24. Controls help (2026-12-05)

`?` (Shift+/) or F12 opens an in-game controls reference grouped as Movement, Build, Simulation, and System. It does not pause the tree; it traps focus and ignores world input until Esc/B closes it. `F1` remains the dashboard and `H` remains lot mode.

| Group | Keys |
|---|---|
| Movement | WASD, Shift, Q/E, wheel, right-drag look |
| Build | Enter (Architect), Esc (Mayor/back), G road, R rotate, I/U/K trades, 1/2/3 zones |
| Simulation | F2 citizens, Shift+F3/F6/F7/F8 views, N found, M Mayor |
| System | F5 save, F9 load, F10 settlements, `?`/F12 controls |

`CONTROLS_HELP status=ok checks=19 rows=45` covers open/close, focus trap, key coverage, EN/DE, and accessibility bounds. The overlay is part of `scripts/smoke_m0.sh`.

**Copy / Export TSV.** Copy and Export are focusable buttons in the overlay's short focus ring: Tab/Shift+Tab walk root → Copy → Export → root, pad Left/Right walk the same ring, A activates (from the root it enters the ring), Enter/Space activate the focused button, and Up/Down still scroll while a button keeps focus. Both actions read the full modeled list in render order (`Movement`…`System`, row order), independent of scroll offset, focus, or selection. The export has a localized six-column header (`Group`, `Action`, `ID`, `Keyboard`, `Gamepad`, `Missing`); action ids are the stable `base.ui.controls.row.*` suffixes, the gamepad cell resolves the live pad map, and an absent binding stays `—` with a localized reason in `Missing`. Copy uses the same text with an honest headless/no-clipboard fallback. Export writes atomically (`.tmp` + rename) to `user://exports/controls_help.tsv`, supports an injected directory and 1,024-row / 1 MiB test bounds, and refuses empty/unavailable/oversized/IO-failed writes without clobbering the existing file. Copy/export never mutate bindings, the overlay model, or focus. New strings live under `base.ui.controls.*` in EN and DE.

`CONTROLS_HELP_EXPORT status=ok checks=105 copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1` covers order, escaping, refusals, focus/pad, EN/DE/pseudo bounds, and read-only behavior; `scripts/smoke_controls_help_export.sh` runs it twice with isolated user data and requires identical markers.

## 25. Save slots (2026-12-05)

The M0 campaign now uses three numbered save slots instead of one file.

- Layout: `user://world_placement/slots/slot-1.json` … `slot-3.json`; the pre-slot `world.json` stays readable as a slot-1 fallback and is never rewritten.
- `--slot N` selects the starting slot (clamped to 1–3); `AppState.selected_slot` carries the menu's choice across the scene change; `--world-save PATH` remains a full override.
- The menu probes all three slots plus the legacy file and resumes the newest readable one, setting the slot before the scene opens.
- `--slot-smoke` writes slot 1, falls back to a copied legacy file, switches to slot 2, reloads, and checks bound clamping; it prints `SAVE_SLOTS status=ok checks=9 slots=3 current=1`.
- `scripts/smoke_save_slots.sh` wraps it; the aggregate gate includes it as the fifteenth of sixteen smokes.

A slot picker (choose/copy/delete) and an in-game slot switch remain follow-ups.

## 26. Visible progress badge (2026-12-05)

The objective panel now shows a visible `completed/total` badge under the title (`0/5` … `5/5`), using the same tutorial summary as the screen-reader description. The bridge exposes no per-step count, so the badge is session progress only; the row hint still teaches the current control.

`CAMPAIGN_PANEL_PROGRESS status=ok checks=3` covers `0/5`, `2/5`, and `5/5`; `CAMPAIGN_PANEL checks=19`, `CAMPAIGN_PANEL_HINT checks=5`, and `CAMPAIGN_PANEL_A11Y checks=5` are unchanged.

The world-side "press I/U/K" toast and automatic cottage selection for the house step were scoped out of this slice; they need the placement-selection hook and are tracked as the next guided-flow task.

## 27. Save slot picker (2026-12-05)

The three autosaving slots now have a chooser. When more than one readable slot exists, the main menu opens a modal picker with `Empty` / `Corrupt save` / `date · size` rows; the newest readable slot is focused, empty and corrupt rows are disabled, and choosing a slot hands its number to the world scene through `AppState`. One readable slot keeps the one-click Resume path, and slot 1 still falls back to the legacy `world.json`.

The picker can also duplicate the focused readable slot into the first free slot with a byte-identical save JSON and a fresh `(copy)` sidecar; `MAIN_MENU_SLOTS_COPY status=ok checks=18 copied=1 full=1` covers the copy, timestamp, source immutability, and full-slot refusal. Marker: `MAIN_MENU_SLOTS status=ok checks=39 slots=3 readable=1`; `scripts/smoke_main_menu_slots.sh` runs it twice and diffs the marker, and the aggregate gate runs it last (`M0_SMOKE status=ok smokes=16`). The existing menu pins (`buttons=8`, `checksum=2cf1465e`) and `SAVE_SLOTS checks=9` are unchanged.

## 28. Guided trade actions (2026-12-06)

The campaign watches the current tutorial step and teaches the matching action without adding simulation:

- Selecting a **completed job building** during `lumber_camp` or `farm` shows `Press I to add: <step>` once per step; `well` shows `Press U`, `school` shows `Press K`. Re-selecting in the same step does not repeat the toast.
- When the `house` step becomes current, the starter cycle selects `base:cottage` once. An explicit `B` cycle in that step wins and is not overridden.
- Step transitions reset the per-step toast/selection flags; resume does not replay them because the guided step starts empty.

Markers: `CAMPAIGN_TRADE status=ok checks=5`; `scripts/smoke_campaign_trade.sh` echoes `CAMPAIGN_TRADE_SMOKE status=ok`; `scripts/smoke_m0.sh` includes it (`M0_SMOKE status=ok smokes=16`).

## 29. Playtest help evidence (2026-12-06)

The standalone capture form now records how much help the session needed and lets the observer mark friction live:

- `F11` appends a `friction_marks` entry (`stage`, `value="stuck"`, `at_s`, `note="live marker"`) and sets that stage's `friction` to `stuck`. `F8` remains the construction clock.
- `help_use` counts `hints_shown`, `help_opened`, and `slot_switches`, with first-use timestamps.
- Both fields are additive to schema v1; `friction[]` stays one entry per stage.

Smoke pins: `PLAYTEST_CAPTURE profile=m0 stages=8 checks=18 status=ok friction=1/5/2 marks=2 help=1/2/1`, `M0_PLAYTEST_SMOKE status=ok runs=2 stages=8`, and the generic `PLAYTEST_CAPTURE_SMOKE OK stages=8`. Schema details are in [[66 - Playtest Kit]] §9.

## 30. Chunked editor remesh (2026-12-06)

The blueprint editor previously remeshed the whole 160 × 96 × 160 volume (75 chunks) after every voxel edit, which caused a one-second freeze. Edits now remesh only the affected chunk.

- `VoxelVolume::mesh_chunk(chunk)` meshes one 32³ chunk with boundary faces culled against neighbouring chunks; positions stay volume-relative.
- `build_editor_chunk_mesh(x, y, z)` exposes it to the editor.
- The editor keeps one `MeshInstance3D` per chunk under an `EditorVolume` root. A dirty set is filled from the edited cell; an edit on a chunk border also dirties the neighbour on that axis. The existing debounce flushes only the dirty set. Load, undo/redo, and acceptance still rebuild everything.
- Greedy quads cannot merge across chunk boundaries, so a chunked mesh can contain a few more quads than the whole-volume mesh. The visual result is the same.
- `EDITOR_CHUNK_MESH status=ok checks=9 dirty=1 neighbour=2 chunks=N`; `scripts/smoke_editor_chunk_mesh.sh` runs it headless.

## 31. Door model foundation (2026-12-06)

`core_voxel::door` now describes a 1×2×1 door as data, independent of the editor and the save format. It is the foundation for a future door entity, not a wired feature.

- A `DoorSpec` stores the lower cell `origin`, a horizontal `axis` (`X` or `Z`), a `hinge` (`Left`/`Right`), and a `state` (`Closed`/`Open`).
- `cells()` returns the closed footprint, lower then upper: `[x, y, z]` and `[x, y + 1, z]`.
- `swing()` returns the open footprint: the same two-cell band rotated 90° about the hinge column into the neighbouring cell across the door's thickness. `axis: X` makes the door thin along Z, so `Left` is `z - 1` and `Right` is `z + 1`; `axis: Z` makes it thin along X, so `Left` is `x - 1` and `Right` is `x + 1`. `Left`/`Right` name the negative/positive side of the axis perpendicular to `axis`, not a view-relative handedness.
- `validate(bounds)` requires the origin, the upper cell, and both swing cells inside the half-open `bounds` extent; a one-voxel-high bound is therefore rejected as `door.out_of_bounds`. Doors need at least two voxels of height.
- Errors use stable codes `door.out_of_bounds` and `door.invalid_axis`; the latter is returned by the data-first tag decoder (`DoorAxis::from_tag`, tags `x`/`z`) so future save and network decoding can reject bad input without a panic.
- Nothing calls this yet. The 1×2×1 editor brush still writes plain voxels: wiring the door would require runtime entity state, an editor toggle, mesh/visibility handling for the open leaf, and a save schema change, none of which belong in a pure model PR.

Tests: 13 in `core_voxel::door` cover cell order, all four axis/hinge swing combinations, state independence, origin/upper/swing bounds failures, the one-voxel height case, validation success, and code stability.

## 32. Autosave state and retry (2026-12-06)

Saving now reports itself:

- `Saving…` while the write is in flight, `Saved HH:MM` for 12 s after success, `Save failed` sticky on failure.
- Autosave uses the same path but suppresses the success modal; manual F5 keeps the detailed saved modal.
- A failed save keeps its modal open. `R`, Enter, or keypad Enter retries; Esc does not dismiss the failure (it would hide the only recovery path).
- The indicator lives bottom-right, mouse-ignored and non-focus, with EN/DE keys under `base.ui.save.*`.

`--autosave-ui-smoke` forces a failure by pointing the save at a directory, asserts the sticky state, retries through the real input handler, checks that a nested save during an in-flight write is refused, and prints `AUTOSAVE_UI status=ok checks=N retry=ok`. `scripts/smoke_autosave_ui.sh` wraps it; the aggregate gate includes it and prints `M0_SMOKE status=ok smokes=16`.

### Unchanged-world skip (2026-12-07)

`world_state_signature()` combines the stable checksum of every bridge store a save writes (placements, terrain deltas, construction, roads, lots, settlements, policies, population, named citizens, economy, utilities, services, industry, research). The 30 s autosave only writes when that signature differs from the last successful save; a failed save, a freshly loaded world, or a manual save always writes. The skip removes the ~20 ms hitch when nothing changed; an actively simulating city still saves because its ticks move a checksum. `--autosave-dirty-smoke` covers a clean skip, an edit re-arming the write, failure/retry, manual save, and load, and prints `AUTOSAVE_DIRTY status=ok checks=13 skipped=1 saved=1`; `scripts/smoke_autosave_dirty.sh` wraps it. The aggregate and the CI job both run it, so the gate is now `M0_SMOKE status=ok smokes=16`.

## 33. Voxel surface detail (2026-12-06)

The blueprint editor volume now uses `godot/voxel_surface.gdshader` instead of a flat StandardMaterial3D:

- `COLOR` vertex colour remains the material albedo, so timber/stone/roof/glass/door stay distinct.
- Three triplanar procedural taps add grain and mortar seams from world position and normal; no textures, no UVs, no loops.
- Uniforms: `tint` (neutral by default, reserved for selection), `detail_scale`, `grain_strength`, `mortar_strength`.
- `world_placement` was deliberately not switched: its pins assert a `StandardMaterial3D` override and `vertex_color_use_as_albedo`, so moving it needs a separate pin review.

`EDITOR_SURFACE status=ok checks=N shader=ok atlas=1 uv=1 fallback=1` checks the shader loads, the volume material is a `ShaderMaterial`, the palette array is bound with one layer per material, every vertex has an oriented per-face UV and a UV2 layer selector, the no-atlas fallback path is intact, and five palette materials are distinct. The shipped inventory and remaining editor work are tracked in [[99 - Editor Roadmap]].

### Authored palette pass (2026-12-22)

The surface pass now uses the palette array as the primary albedo instead of relying only on world-space triplanar detail:

- `godot/voxel_materials.gd` assigns each palette material an authored pattern (`MATERIAL_PATTERNS`: timber boards, stone courses, roof shingles, a glass pane, a door leaf) drawn from `TILE_PATTERNS` and normalised to mean 1. Tiles are still generated in code; no binary art is committed.
- `godot/editor.gd` rebuilds `ARRAY_TEX_UV` per vertex from the position and face normal (dominant axis picks the plane, the sign flips the horizontal axis so the tile is not mirrored when seen from outside) and keeps `UV2.x` as the array layer. Greedy quads stay continuous because the UV is position-based.
- `godot/voxel_surface.gdshader` samples the array at that UV when `atlas_layers > 0` and the layer is in range; otherwise it shades `COLOR.rgb` plus the procedural grain/mortar. The editor sets `atlas_layers` beside `atlas`, so resource-pack tile overrides keep working.
- Saved blueprint bytes, the volume size, and editor controls are untouched: the UV/layer pass is render-only. `BLUEPRINT_SMOKE` keeps its committed hash.

## 34. Doors in the editor (2026-12-06)

The 1×2×1 brush with the door material now creates a real door entity instead of two loose voxels.

- The bridge records a `DoorSpec` keyed by the lower origin cell; the volume still stores plain door voxels, so meshing and save are unchanged. Undo/redo now carry the entity alongside the voxels.
- Placement derives the axis from the camera's horizontal facing (`x` when looking mostly along X, otherwise `z`) and uses a left hinge. `editor_place_door` validates the origin, upper cell, and both swing cells against the volume bounds.
- `E` toggles the door under the crosshair. Opening moves the leaf into the swing cells; closing moves it back. A toggle is atomic: if either swing cell is occupied the door stays closed and reports `door.blocked`.
- Each history entry stores its voxel batch plus a door delta per affected origin: the previous and next `DoorSpec`. Undo replays the old voxels, removes an entity placed by the batch, and restores the closed spec of an undone toggle; redo replays the new voxels and re-inserts the recorded spec, so a redone door stays toggleable. Every plain voxel edit still prunes doors whose voxels no longer match, so a stale entity cannot outlive its voxels.
- `EDITOR_DOOR status=ok checks=8 open=1 closed=1 blocked=1` covers place, cell ownership, open/close, blocked swing, and state lookup. `EDITOR_DOOR_REDO status=ok checks=11 undo=1 redo=1` covers place/toggle undo and redo, entity absence after undoing the placement, and prune on a plain voxel edit. `scripts/smoke_editor_doors.sh` wraps both.
- The axis is camera-derived rather than a dedicated rotate key; a door rotate control is a follow-up.

## 35. Editor controls help (2026-12-06)

The blueprint editor opens a modal controls overlay with `?` (Shift+/) or `F12`; `Esc` closes it. It lists the verified 18 key rows in Move / Build / Selection / System groups, blocks editor input while open, freezes the camera without pausing the tree, and is localized EN/DE with bounded screen-reader text.

`EDITOR_HELP status=ok checks=8 rows=19` is pinned by `scripts/smoke_editor_help.sh`; `EDITOR_SMOKE` and `BLUEPRINT_EDITOR_A11Y` are unchanged. Door placement also exposes hinge/axis selection (`Y` / `Shift+Y`, `EDITOR_DOOR_CONFIG status=ok checks=9 hinge=1 axis=1`).

## 36. Save write cap and autosave hitch (2026-12-06)

The server refuses to write a serialized save larger than **256 MiB** (`save.too_large`) before rotating the backup or creating `.tmp`; reads still accept up to 512 MiB so an older larger document loads. The bridge keeps its own 64 MiB read/write cap and now reports the same `save.too_large` code.

`scripts/smoke_autosave_hitch.sh` is evidence-only (not in `smoke_m0.sh` or CI): it places one blueprint, runs ten `world_save` calls, and prints `AUTOSAVE_HITCH status=ok runs=10 median_ms=… max_ms=…`. No threshold is asserted.

## 37. Save to slot from pause (2026-12-06)

The pause overlay now has a `Save to slot N` action between `Save Now` and `Main Menu`. It writes the current session to slot 1–3, cycles 1→2→3→1 on success, and keeps the slot on failure. The world owns the path; a failed save restores the previously selected slot and path. The HUD indicator reads `Saved HH:MM · slot N`.

`PAUSE_SAVE_SLOT status=ok checks=4 slot=2` covers the focus row, first save, cycle, and the label/status text. Pause pins: `PAUSE_MENU checks=29`, `PAUSE_MENU_SETTINGS checks=12`.

## 38. Objective panel Copy / Export TSV (2026-12-21)

The first-settlement objective panel now has read-only, focusable **Copy** and **Export TSV** actions while the root panel keeps its mouse-ignored, non-focusable contract. Both render the five fixed tutorial steps (`lumber_camp`, `farm`, `well`, `house`, `school`) in deterministic order as localized TSV with columns Order, ID, Title, State, Current, Hint, Progress, Population, Founded, Free play, Finale, Missing, and Reason. Rows are derived from the modeled tutorial state and population snapshot, independent of reveal, focus, UI width, or completed/replayed state; absent, wrong-type, or unavailable model fields render `—` with explicit localized Missing reasons. TSV quoting escapes tabs, newlines, CR, and quotes with a trailing LF; the summary lines carry the localized title, step count, progress, population, row count, and missing count.

Copy uses an injectable recorded clipboard seam (the default headless path records the exact text and reports the clipboard unavailable honestly); Export writes atomically through `.tmp` + rename to `user://exports/campaign_objectives.tsv` with injectable directory/path, 1,024-row / 1 MiB caps, overwrite safety, and closed/hidden/empty/unavailable/directory/IO refusals that leave existing files untouched. The action pair joins Left/Right, Enter/Space/A, click, pad A/Left/Right/B, and Ctrl+C only while the action pair owns focus; Esc/B releases focus without pausing, and unfocused world shortcuts are unchanged. Status and polite live feedback are bounded, EN/DE keys sit beside the existing `base.ui.campaign.*` entries, and copy/export never touch saves, profiles, stores, checksums, or campaign progress.

`CAMPAIGN_OBJECTIVES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` and `CAMPAIGN_OBJECTIVES_EXPORT_SMOKE OK` are pinned by `scripts/smoke_campaign_objectives_export.sh` (isolated `XDG_DATA_HOME`, two identical runs); existing campaign panel/intro/toast/skip/starter/balance markers are unchanged.
