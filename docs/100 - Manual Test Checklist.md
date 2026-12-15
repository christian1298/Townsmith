---
title: Manual Test Checklist
project: Townsmith
status: active
updated: 2026-12-24
tags:
  - townsmith
  - qa
  - playtest
  - m0
---

# 100 — Manual Test Checklist

> [!summary]
> A repeatable manual pass over the **M0 first-settlement vertical slice**: start the game, follow seven routes, and report defects with enough detail to reproduce them. Every route ends with **Pass / Fail / Notes**. This is a player-flow checklist, not a performance gate.

## 1. Purpose and scope

> [!info] What this checklist covers
> The assembled **M0** loop described in [[94 - Vertical Slice M0]] and shipped in [[97 - M0 Release Note]]: New City, the founding marker, the curated starter kit, the five derived objectives, construction, move-in, saves, the blueprint editor, pause/time behavior, and the EN/DE + keyboard UX.

**In scope**

- The first 30–45 minute single-player session on a fresh save.
- The shipped blueprint editor as a standalone authoring tool ([[98 - Blueprint Editor Guide]]).
- Local saves, the three autosaving slots, rename/delete, and reload.
- Observable UI behavior: toasts, objective panel, HUD, focus, pause menu.
- Multiplayer **only** when a local `townsmith-server` is running.

**Out of scope**

- The 1M-population / RTX 3060 render gate ([[68 - Metropolis Gate]]). Do not use this checklist as 1M evidence.
- Phase 7 live-content behavior, mod-manager workflows, and the WASM sandbox.
- Benchmark scenes and runner matrices ([[15 - Benchmarks]], [[58 - Runner Matrix]]).
- Auth accounts, remote/WAN servers, TLS, and the production settlement shell. The offline ban CLI smoke (E-9) and served-ban smoke (E-10) are operator tools, not a play route.
- Visual polish beyond "readable and not broken".

> [!warning] M0 is not the metropolis gate
> A missing 1M city, a missing texture atlas, or a 20 ms autosave hitch is **not** an M0 blocker. Report those against their own docs, not against this route. The severity guide in §5 is the arbiter.

## 2. Setup

Run everything from the checkout you want to test. Use the **debug** build unless you are checking release-only behavior.

```bash
cd /media/Y/repos/Townsmith
git rev-parse --short HEAD        # paste this into every bug report
./run.sh                          # main menu
./run.sh world                    # straight into the world scene (fresh sandbox)
./run.sh editor                   # straight into the blueprint editor
```

- `./run.sh` builds the GDExtension if `godot/bin/libtownsmith_core.so` is missing or older than the Rust sources, imports the project once, then launches the main menu.
- `./run.sh world` opens `world_placement.tscn` **without** the New City hand-off. It is a sandbox: no founding marker, no curated campaign kit, no campaign objectives. Use it for construction and editor-adjacent experiments; use **New City** for Route A.
- `./run.sh editor` opens `editor.tscn` directly.
- `./run.sh release` uses the release extension; `./run.sh -- --playtest` forwards arguments after `--` to the game.

> [!tip] Godot is not always on `PATH`
> Point the script at the binary explicitly:
>
> ```bash
> GODOT=/path/to/godot ./run.sh
> GODOT=/path/to/godot ./run.sh world
> GODOT=/path/to/godot ./run.sh editor
> ```

**Where saves live**

Saves are written to Godot's user data directory, not the checkout, so they survive worktree changes and rebuilds:

```text
user://world_placement/slots/slot-1.json
user://world_placement/slots/slot-2.json
user://world_placement/slots/slot-3.json
user://world_placement/slots/slot-N.meta.json   # optional rename sidecar
user://world_placement/slots/slot-N.info.json   # population/day + thumbnail_pose
user://world_placement/slots/slot-N.thumb.png   # cached 320x180 preview
user://world_placement/world.json               # legacy slot-1 fallback
```

On this Linux workstation that resolves to:

```text
~/.local/share/godot/app_userdata/Townsmith Phase 0/world_placement/
```

The save JSON is never rewritten by rename or delete; only the sidecar changes. Zip the whole `slots/` folder into a bug report when a save is involved.

**Captured session (optional but recommended for Route A)**

```bash
GODOT=/path/to/godot ./scripts/playtest_session.sh [output-directory]
```

The wrapper writes three files under `playtest_sessions/<UTC>/` (or the directory you pass):

| File | Contents |
|---|---|
| `playtest_session.json` | Every non-echo key/mouse press with `t_s`, plus a snapshot every 10 s |
| `playtest_session.md` | Human-readable skeleton: metadata, end state, control usage, ratings, issue blocks |
| `godot.log` | Full terminal output, including the `PLAYTEST_PROBE status=ok` marker |

> [!note] The wrapper starts the sandbox world scene
> `playtest_session.sh` launches `world_placement.tscn` directly, so it does **not** create a New City campaign. Use it for free-play/construction evidence. For the M0 campaign form, run the standalone capture scene instead:
>
> ```bash
> GODOT=/path/to/godot
> "$GODOT" --path godot res://playtest_capture.tscn -- --profile m0
> ```
>
> Recordings are local only; do not commit them. See [[66 - Playtest Kit]].

**Captured editor session (Route D/G)**

```bash
GODOT=/path/to/godot ./scripts/editor_playtest_session.sh [output-directory]
```

This runs the editor with `--editor-playtest`, collects `editor_metrics.json` and `editor_session.md` (Session/Actions/Details tables, last-saved-package block, bug-report skeleton), and keeps the same no-coordinates/no-names privacy rule. Use it when reporting authoring friction; it does not replace the New City session for Route A.

**Both halves in one folder (recommended)**

```bash
GODOT=/path/to/godot ./scripts/full_playtest_session.sh [output-directory]
```

This runs the world and editor wrappers into `world/` and `editor/`, then writes `session_index.md` with both markers, file names, and a combined bug skeleton. The default folder is `full_playtest_sessions/<UTC>/`; `--smoke` runs the bounded headless check used by CI.

## 3. Pre-flight sanity

Run these **before** the routes. They prove the build and the headless contracts are healthy; a failure here is a build problem, not a gameplay finding.

```bash
GODOT=/path/to/godot ./scripts/smoke_m0.sh
```

Expect the aggregate line:

```text
M0_SMOKE status=ok smokes=16
```

Then the individual contracts:

| Command | Expected marker |
|---|---|
| `GODOT=/path/to/godot ./scripts/smoke_main_menu.sh` | `MAIN_MENU status=ok buttons=8 focus=new_city ... checksum=2cf1465e continue=1 disabled=1 newest=1 corrupt=1` |
| `GODOT=/path/to/godot ./scripts/smoke_campaign_panel.sh` | `CAMPAIGN_PANEL status=ok checks=19 founded=true` |
| `GODOT=/path/to/godot ./scripts/smoke_pause_menu.sh` | `PAUSE_MENU status=ok checks=46 a11y=1 focus=1 pad=1` |
| `GODOT=/path/to/godot ./scripts/smoke_bug_bundle.sh` | `BUG_BUNDLE status=ok checks=118 write=1 manifest=1 redact=1 consent=1 bounds=1 pad=1 stable=1` |
| `GODOT=/path/to/godot ./scripts/smoke_controls_overlay.sh` | `CONTROLS_OVERLAY status=ok checks=84 actions=16 rebind=1 groups=4 pad=1 scroll=1 focus=1` |
| `GODOT=/path/to/godot ./scripts/smoke_time_controls.sh` | `TIME_CONTROLS status=ok checks=48 pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1` |
| `GODOT=/path/to/godot ./scripts/smoke_day_night.sh` | `DAY_NIGHT status=ok checks=15 noon=1 dusk=1 night=1 floor=1 off=1 frozen=1 persist=1` |
| `GODOT=/path/to/godot ./scripts/smoke_toast_center.sh` | `TOAST_CENTER status=ok checks=67 history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1` |
| `GODOT=/path/to/godot ./scripts/smoke_toast_focus.sh` | `TOAST_FOCUS status=ok checks=63 target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1` |
| `GODOT=/path/to/godot ./scripts/smoke_toast_a11y.sh` | `TOAST_A11Y status=ok checks=55 polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1` |
| `GODOT=/path/to/godot ./scripts/smoke_quit_confirm.sh` | `QUIT_CONFIRM status=ok checks=48 cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1` |
| `GODOT=/path/to/godot ./scripts/smoke_save_slots.sh` | `SAVE_SLOTS status=ok checks=9 slots=3 current=1` |
| `GODOT=/path/to/godot ./scripts/smoke_thumb_repair.sh` | `THUMB_REPAIR status=ok checks=41 slots=3 repaired=2 skipped=1 corrupt=1 stable=1` |
| `GODOT=/path/to/godot ./scripts/smoke_slot_cards.sh` | `SLOT_CARDS status=ok checks=41 name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1` |
| `GODOT=/path/to/godot ./scripts/smoke_save_thumb.sh` | `SAVE_THUMBS status=ok checks=26 capture=1 show=1 fallback=1 repair=1 clear=1 stable=1` and `SAVE_THUMBS_SMOKE status=ok runs=2` |
| `GODOT=/path/to/godot ./scripts/smoke_editor_palette.sh` | `EDITOR_PALETTE status=ok checks=73 chips=9 active=1` |
| `GODOT=/path/to/godot ./scripts/smoke_editor_doors.sh` | `EDITOR_DOOR status=ok checks=8 open=1 closed=1 blocked=1` and `EDITOR_DOOR_REDO status=ok checks=11 undo=1 redo=1` |
| `cargo run -p townsmith-content -- validate content/mods` | `CONTENT_VALIDATE status=ok packs=2 documents=9 keys=19 order=…` + two `PACK` lines |
| `./scripts/smoke_content_parity.sh` | `CONTENT_PARITY status=ok packs=3 documents=22 ids=22 checksum=e2afced3…` |
| `./scripts/smoke_live_pack_pricing.sh` | `LIVE_PACK_PRICING status=ok base=1 pack=1 forged=1 derived=1 checksum=…` |
| `./scripts/smoke_restore_drill.sh` | `RESTORE_DRILL status=ok steps=7 backups=4 corrupt=1 restore=1 verify=1 checksum=…` and `RESTORE_DRILL_SMOKE status=ok` |
| `./scripts/smoke_verify_all.sh` | `SERVER_VERIFY_ALL status=degraded files=3 primary=error newest=world.json.bak checksum=…` and `VERIFY_ALL_SMOKE status=ok ok=1 degraded=1 failed=1 json=1` |
| `./scripts/smoke_playtest_triage.sh` | `PLAYTEST_TRIAGE_SELFTEST status=ok cases=11` and `PLAYTEST_TRIAGE_SMOKE status=ok` |
| `./scripts/smoke_chunk_budget.sh` | `CHUNK_BUDGET_SMOKE status=ok budget=1 defer=1 stable=1 marker=1` |

> [!warning] Marker drift is a finding
> These counts and checksums are pins for the current build. A different number means either your checkout differs from the tested commit or a contract regressed. Check `git rev-parse --short HEAD` first; do not "fix" the doc to match a local run.

The M0 aggregate is headless (no display needed). The editor smokes build the debug extension on first use; budget a few minutes for a cold worktree.

> [!note] Wave 66 editor contracts are separate
> These authoring contracts are not part of `M0_SMOKE smokes=16`; run them when testing Route D/G.
>
> | Command | Expected marker |
> |---|---|
> | `GODOT=/path/to/godot ./scripts/smoke_editor_metadata.sh` | `EDITOR_METADATA status=ok checks=21` |
> | `GODOT=/path/to/godot ./scripts/smoke_editor_history.sh` | `EDITOR_HISTORY_PANEL status=ok checks=18 rows=5 undo=1 redo=1` |
> | `GODOT=/path/to/godot ./scripts/smoke_editor_library_save.sh` | `EDITOR_LIBRARY_SAVE status=ok checks=15 inserted=1 existing=1` |
> | `GODOT=/path/to/godot ./scripts/smoke_editor_library_deps.sh` | `EDITOR_LIBRARY_DEPS status=ok checks=13 rows=2 blocked=1 loaded=1` |
> | `GODOT=/path/to/godot ./scripts/smoke_blueprint_browser.sh` | `BLUEPRINT_BROWSER status=ok checks=172 rows=3 thumbs=1 missing=1 filter=1 keys=1 sort=1 copy=1 deps=1 gallery=1 depsort=1`, `BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=7`, and `BLUEPRINT_ACTIVATION_PREVIEW status=ok blockers=2 adds=3 ready=1 blocked=1 order=1` |
> | `./scripts/smoke_dep_activation.sh` | `DEP_ACTIVATION status=ok order=1 cycle=1 atomic=1 persist=1 base=1 missing=1 sequence=activation_dep,activation_house` |
> | `./scripts/memory_probe.sh --scenario all --smoke` | `MEMORY_PROBE_SMOKE status=ok scenarios=3` |
> | `GODOT=/path/to/godot ./scripts/smoke_editor_thumbnail.sh` | `EDITOR_THUMBNAIL status=ok checks=11 bytes=425 overwrite=1 fallback=1` |
> | `GODOT=/path/to/godot ./scripts/smoke_editor_onboarding.sh` | `EDITOR_ONBOARDING status=ok checks=22 first=1 seen=1` |
> | `GODOT=/path/to/godot ./scripts/smoke_zoning.sh` | `ZONING status=ok checks=<n> paint=1 erase=1 overlay=1 legend=1 persist=1 mix=1 empty=1` |

## 4. Manual routes

Run them in order on one fresh campaign where possible. Mark each route independently so a failure in one does not invalidate the others.

> [!tip] Recording while you play
> Keep a terminal open with `./scripts/playtest_session.sh` or start an OBS/screenshot capture. When something looks wrong, note the route step (for example `B-4`) and the in-game clock before investigating.

### Route A — New City, founding marker, starter kit, objectives, free play

**Timebox:** 20–30 minutes. **Start:** main menu.

| # | Do this | Expected result |
|---|---|---|
| A-1 | Launch `./run.sh`; choose **New City** and press Enter. | A fresh campaign opens with a one-shot ~2.5 s eased fly-in. The HUD names the starter blueprint (workshop). |
| A-2 | Press any movement key or use the mouse wheel during the fly-in. | The intro cancels immediately and leaves the camera under your control. It does not replay. |
| A-3 | Look at the marked site. | A torus ring and a `Founding site` label sit at the fixed campaign site. The top-center objective panel shows the first step (`lumber camp`), a `0/5` badge, and a control hint. |
| A-3b | Look at the top-right corner on this first New City launch. | A compact **First hour** card lists eight steps. Only its own panel stops clicks; clicking the terrain outside it still places. The active step is road (`Press G…`). Resume the save later and the card does not reopen. |
| A-3c | Press `F11` (or pad **Back**), then Tab/D-pad between Collapse and **Skip guide**. | Focus moves into the card without pausing; Esc/B releases focus. Collapse hides the step rows but keeps the title, progress, residents, and Skip link. After pressing **Skip guide**, the card closes and a later New City on the same profile (`--profile work`) does not show it. |
| A-4b | Press `Shift+K` to hide the tutorial, then `Shift+K` again. | The objective panel and tutorial toasts hide; a status line says how to replay. Pressing again restores the panel at the truthful current step, with no duplicate completion toasts. The choice persists across relaunch. |
| A-4 | Press `B` a few times. | The preview cycles the curated starters: workshop and cottage (school appears only when the age/availability allows it). Cycling is responsive and the HUD updates. |
| A-5 | Aim at the founding site and **left-click**. The first left click is an input guard and may be swallowed; click again to place. | A phased construction site appears; the founding marker hides; the modal says the construction site was created. The objective panel stays on a truthful step. |
| A-6 | Wait for construction. The default clock is developer seconds; `F8` switches to the slower campaign-day clock if you want to inspect phases. | The site rises through Survey → Foundation → Structure → Envelope → Utilities → Finish → Inspection and becomes the finished mesh. No final building pops in without a site. |
| A-7 | Right-click the completed workshop, then press `I`. | A lumberjack industry site is added and a toast confirms the objective. The badge advances to `1/5` and the next step (`farm`) is highlighted. |
| A-8 | Press `I` again on the same completed job building. | The industry cycles to farm; the badge advances to `2/5` and the next step (`well`) is highlighted. |
| A-9 | With a completed job building selected, press `U`. | A water utility site is added; the badge advances to `3/5` and the next step (`house`) is highlighted. |
| A-10 | Press `B` until the cottage is selected; place cottages and wait for them to complete. The starter cottage houses up to 4 residents. | The first residents toast appears on the first move-in. The house step completes; the panel tracks the progress honestly. |
| A-11 | With a completed job building selected, press `K`. | A school service site is added; the badge reaches `5/5`. |
| A-11b | After the fifth first-hour step, complete the three follow-on rows: select a completed job building near a home and press `U` twice (water, then power); select one near the homes and press `K` (school or clinic); press `F1` once. | The **First hour** card ticks **Connect water and power to your first home** only when the live utility radii cover a completed home, **Build a school or clinic near your homes** only when an operational school/clinic radius covers one, and **Check your monthly budget** when the dashboard's treasury block is shown (there is no separate monthly panel). **Show me** selects the nearest job building (or opens the dashboard) where a stable target exists. The three rows survive a reload per save slot, and **Reset steps** clears the stored ticks. |
| A-12 | Keep placing cottages until population reaches 10 (three starter cottages at 4 residents each is enough). | The `Settlement founded — free play unlocked.` toast appears once; the panel gains a persistent free-play hint. Resuming the save does not replay old toasts. |
| A-13 | Continue playing for a minute after completion. | The world remains interactive, the free-play hint stays visible (hidden behind a modal/pause), and no objective re-fires. |

| `./target/release/townsmith-server --verify-save PATH` | `SERVER_VERIFY status=ok version=… content=… checksum=… bytes=…` |
| `./target/release/townsmith-server --stats --save PATH [--json]` | `SERVER_STATS status=ok version=… buildings=… roads=… placements=… population=… checksum=…` |
| `./target/release/townsmith-server --status --save PATH` (or `--status-file PATH`) while the server runs | `SERVER_STATUS status=ok version=… commit=… tick=… day=… clients=… agents=… cohorts=… population=… tps=… save=world.json` and exit 0; `--json` carries `uptime`, `bytes`, and `last_save_unix`. A stopped server or a missing heartbeat prints `status=partial` with `-` for unknown fields and exits 1. `scripts/smoke_server_status.sh` prints `SERVER_STATUS_SMOKE status=ok ok=1 partial=1 json=1 stale=1` |

| B-22 | Arm the `Zone` tool (`O`), pick a kind, then press and drag across several cells and release. Repeat with a drag that runs off the map edge, then press `Ctrl+Z`. | Every cell the pointer crosses is painted in one batched stroke (<=256 per bridge call), the running count names how many cells changed, and a single click still paints exactly one cell. A drag that leaves the valid area stops at the first invalid cell and paints nothing past it. One `Ctrl+Z` restores every touched cell to its prior kind (including unpainted) and the zone checksum matches the pre-stroke value. Pad: A starts, the D-pad paints, A ends one undo step. EN/DE and the headless contract are covered by `scripts/smoke_zone_brush.sh` (`ZONE_BRUSH status=ok checks=<n> click=1 drag=1 batch=1 undo=1 invalid=1 pad=1`). |
| B-26 | Attach water and power to a completed Workshop, then complete a Cottage nearby and press `Shift+U` (plain `U` still cycles the utility kind). Toggle it off and on, then add a second site under construction. | Thin blue lines run from each operational water site and gold lines from each power site to every served building; lines from a site still under construction are not drawn, and a building is not linked to itself. Toggling off hides every line and the legend; toggling on restores exactly the same set. Adding or removing a site updates the lines immediately, and drawing them changes no placement, utility, or economy checksum. `Shift+U` never pauses or saves. EN/DE and the headless contract are covered by `scripts/smoke_utility_lines.sh` (`UTILITY_LINES status=ok checks=<n> water=1 power=1 skip=1 toggle=1 readonly=1 i18n=1`). |
| B-31 | Open the pause menu, choose **New City**, cancel once, then choose it again and confirm. | The row sits between Save slot and Main menu and is reachable with the keyboard and D-pad. The confirmation starts on Cancel, and Esc/B cancels with focus back on the New City row; cancelling changes no save, slot, or flag. Confirming sets the new-city hand-off for slot 1, closes/unpauses the menu, calls the world reload once, and never writes a save. EN/DE and the headless contract are covered by `scripts/smoke_pause_menu.sh` (`PAUSE_NEW_CITY status=ok checks=<n> button=1 cancel=1 confirm=1 focus=1 i18n=1`). |

| B-28 | Open `F2`, use Up/Down (or the D-pad) to move the gold `>` marker to a resident, press Enter/A, then close with Esc/B. Repeat for a resident with no assigned workplace and for a city with no movement payload. | The card names the citizen, age, home building number, workplace, current activity/route progress, food/water/rest, happiness, and commute. A field the state cannot supply reads `—` with a short reason rather than a fabricated value, and the card never changes a citizen, household, economy, or save checksum. Esc/B closes the card and returns focus to the panel, then closes the panel; pad `RB` focuses the card directly. EN/DE and the headless contract are covered by `scripts/smoke_citizen_detail.sh` (`CITIZEN_DETAIL status=ok checks=<n> hidden=1 select=1 fields=1 missing=1 close=1 pad=1 readonly=1 i18n=1`). |
| B-29 | Enter bulldoze (`X`), press and drag across two buildings and a road, then release. Read the prompt, confirm once, and press `Ctrl+Z`. Repeat with a 65-item rectangle and with a single click. | The drag draws a rectangle, counts every target and previews the summed refund before anything changes; one confirm removes the whole batch in one bridge call, credits exactly the previewed refund, and `Ctrl+Z` restores the placements, roads, construction sites, and balance so the placement and road checksums match the pre-drag values. A rectangle over 64 targets clamps to 64 and the toast names the cap; a single click still uses the existing single-target confirm flow. Pad: A starts, the D-pad expands, A confirms, B cancels. EN/DE and the headless contract are covered by `scripts/smoke_bulldoze.sh` (`BULLDOZE_DRAG status=ok checks=<n> rect=1 refund=1 undo=1 cap=1 pad=1`). |
| B-30 | Select a blueprint, press `Shift+B` to arm the stamp, then place three copies in a row with `R` rotation between them. Aim at water once, then exit with `Esc`. | The HUD chip names the armed blueprint and the running placed count. Each click/A places one copy, charges the normal first installment, and creates the usual construction site; the mode stays armed between copies and rotation applies to the next copy. An invalid (water) target shows the normal rejection and changes nothing, and the mode stays armed. `Esc`, right-click, or pad B exits without pausing, and arming is refused with a clear toast when no blueprint is selected. EN/DE and the headless contract are covered by `scripts/smoke_world_scene.sh` (`BLUEPRINT_STAMP status=ok checks=<n> arm=1 twice=1 charge=1 rotate=1 exit=1 invalid=1 pad=1`). |

| B-32 | Complete a building, open its details card, then load a save where the building is about 20 years old. | The Condition row reads `100%` for a new building with the Repair button disabled at full condition, and about `60%` for the aged one with a cost preview on the button. Repairing charges exactly the previewed amount, sets the condition back to 100%, and the button disables again; with an empty treasury the preview disables and the action refuses without charging. The row shows `—` with a reason when the record has no condition, and no citizen, household, or save checksum changes when the card is only read. EN/DE and the headless contract are covered by `scripts/smoke_repair_tool.sh` (`REPAIR_TOOL status=ok checks=<n> preview=1 charge=1 restore=1 funds=1 full=1 i18n=1`). |

| B-33 | In the save-slot picker, duplicate an occupied slot into a free one, try to duplicate into an occupied slot, then delete the copy and cancel one delete. | The copy carries the world file, metadata, population/day info, and thumbnail, and is named with the locale copy suffix; duplicating onto an occupied slot refuses and leaves it byte-identical. Delete defaults to Cancel and changes nothing when cancelled; confirming removes the world, metadata, info, and thumbnail so the slot reads Empty, and a partial or corrupt slot never crashes the picker. Pad focus reaches Duplicate, Delete, and the confirm buttons, and EN/DE labels differ. Headless contract: `SAVE_ACTIONS status=ok checks=<n> dup=1 dup_guard=1 del=1 del_cancel=1 corrupt=1 pad=1 i18n=1` via `scripts/smoke_save_slots.sh`. |
| B-34 | Open Settings → **Keybind profiles**, press Export, change a binding, then Import the exported file. Also try importing a hand-edited or truncated file. | Export writes a versioned JSON under the active profile folder and the status line names it. Import restores every key and pad binding (including modifiers and the movement scheme) and reports any conflicts without blocking; a malformed, modified, wrong-version, or unknown-action file is refused with a named reason and leaves every binding untouched. Cancel in Settings discards the import, and both buttons are reachable with Tab/D-pad and have a11y names. Headless contract: `KEYBIND_PROFILES status=ok checks=<n> export=1 import=1 roundtrip=1 malformed=1 version=1 conflict=1 pad=1 i18n=1` via `scripts/smoke_action_rebind.sh`. |
| B-35 | Open the standalone policy editor, select a district, set **Service funding (%)** to 50, 100, and 150, saving each time. Reopen the policy and watch the treasury upkeep line. | The field is a whole percentage clamped to 50–150 and stored as the existing multiplier (0.5–1.5), so saves stay byte-compatible at 100%. Raising funding increases the district service upkeep the treasury pays; lowering it cuts the same line, and the saved value reads back as the same percentage. Cancel discards a pending change, and the field is reachable with Tab/D-pad with a spoken percent label. Headless contract: `POLICY_SERVICE_FUNDING status=ok percent=1 bridge=1` via `scripts/smoke_policy_editor.sh`. |
| B-36 | Enter photo mode, press `[`/`]` a few times and `,`/`.` to tilt, then exit. Repeat with the D-pad. | The FOV steps 5° between 20° and 90° and stops at both ends; tilt steps 1° between −15° and +15° and stops. A caption names the active lens in EN/DE, the simulation and screenshot content are unaffected, and leaving photo mode restores the camera's exact previous FOV and pitch. Headless contract: `PHOTO_LENS status=ok checks=<n> fov=1 tilt=1 clamp=1 restore=1 i18n=1` via `scripts/smoke_photo_mode.sh`. |

| B-37 | Open the policy editor and press **Residential**, then **Commercial**, **Industrial**, and **Balanced**. Then change one field and press **Cancel**. | Each preset fills tax, service funding percent, construction, and the three zone rates as pending values only; nothing is written until Save/Confirm. A status line names the preset, a manual edit flips it to **Custom values**, and Cancel restores the whole pre-preset form including pending rates. Out-of-range template values clamp to the bridge bounds, and the buttons are reachable with Tab/D-pad with EN/DE labels. Headless contract: `POLICY_PRESETS status=ok checks=55 residential=1 commercial=1 industrial=1 balanced=1 custom=1 cancel=1 pad=1 i18n=1` via `scripts/smoke_policy_editor.sh`. |
| B-38 | Open **Settings** from the main menu (or the pause menu), focus **Screen reader announcements** with Tab or the D-pad, step down once to **Announcement verbosity**, and try Minimal, Normal, and Verbose. Trigger a blocked placement, save a camera preset with `Ctrl+1` and recall it with `Shift+1`, then press `G` in photo mode. | Minimal announces only the blocked placement and any toast that anchors a camera target; warnings, routine confirmations, and ordinary info stay silent. Normal is exactly the previous behaviour: the blocked placement and `View 1 saved` announce, while the recall and the filter caption do not. Verbose adds `View 1 recalled` and the filter caption (`Filter · Warm`). Setting announcements to Off silences every level. The choice persists per profile in `[accessibility] toast_verbosity` and defaults to Normal for an older file. EN/DE labels, a reachable keyboard/pad row, and the pseudo-locale length budget are covered by `scripts/smoke_toast_a11y.sh` (`A11Y_VERBOSITY status=ok checks=<n> minimal=1 normal=1 verbose=1 persist=1 off=1 pad=1 i18n=1`). |

| B-39 | Watch the HUD weather line through several simulated days, then disable weather visuals in Settings. | A compact line names the next three days with `°` clear, `~` rain, and `*` snow marks and the localized state names; the screen reader reads a full sentence naming each state. The forecast follows the deterministic schedule (same on reload) and disappears when weather visuals are off. Headless contract: `WEATHER_FORECAST status=ok checks=<n> next=3 disabled=1 i18n=1 a11y=1 stable=1` via `scripts/smoke_weather.sh`. |
| B-41 | In the save-slot picker, select a slot and press **Rename**. Commit with Enter and again with **Save**; then clear the name, type 30 characters, and cancel a rename. | Empty names are refused with a localized hint and the field keeps focus; long names clamp to 24 characters with a `shortened` hint; Save and Enter commit the same live text; Cancel leaves the stored name untouched; renaming is refused while a delete confirmation is open; the world JSON stays byte-identical and duplicate names are allowed. Save joins the row pad ring and EN/DE labels differ. Headless contract: `SLOT_RENAME status=ok checks=<n> commit=1 cancel=1 empty=1 clamp=1 bytes=1 pad=1 i18n=1` via `scripts/smoke_save_slots.sh`. |
| B-43 | Open the benchmark screen and Tab to a route row, then press **Play**; press Space to pause, Esc to stop, R to reset. Then point `--playback-route` at a truncated file. | Playback advances the preview clock and camera, pause freezes it, stop returns to the first keyframe, reset clears progress; a malformed route is refused with a named reason and the report/gate lines do not change. Headless contract: `BENCH_PLAYBACK status=ok checks=<n> play=1 stop=1 reset=1 corrupt=1 noresult=1 pad=1 i18n=1`. |
| B-44 | Place a building and wait for it to finish, then press `Shift+M` (plain `M` is the minimap, so the chord is deliberate) or select the building and press `Shift+M` again to aim. Move the ghost, press `R`, click/A, then `Ctrl+Z`. Repeat over an occupied cell and with a pad. | A translucent footprint ghost in the build ghost's green/red palette follows the grid cell and names the building in the bottom-left chip with the reason when blocked. Moving is one cost-neutral bridge edit: the building keeps its id, blueprint, name, cost, condition, and repair stamp, a completed site stays complete, the treasury does not move (`charge = 0`), and the placement checksum changes once. An occupied or invalid cell refuses with the chip naming the reason and leaves the checksum untouched. `Ctrl+Z` restores the exact pre-move placement checksum, and undo is single-level. Pad `A` confirms, `B` cancels (after the detail card closes), `X` rotates, and the D-pad walks the ghost. EN/DE chip copy and bounded screen-reader labels are covered by `scripts/smoke_building_move.sh` (`BUILDING_MOVE status=ok checks=<n> move=1 id=1 overlap=1 undo=1 cost=0 pad=1 i18n=1`). |
| B-42 | Enter photo mode (`P` or pad **L3**), press `F12` twice without moving the clock, then press `L` (or pad **Y**) and browse with the arrows/D-pad. Preview with `Enter`/A, delete one photo (cancel the confirmation once first), and check a folder with no photos or a corrupt PNG. | Each `F12` writes its own timestamped PNG under `user://screenshots/` and the `Photos · N` counter rises; the second capture never replaces the first, even in the same tick. The gallery lists the newest 24 thumbnails, newest first, with the newest selected and focused; arrows/D-pad move the selection, the row steps six at a time, `Enter`/A previews full-frame and `Esc`/B closes the preview before the gallery. `Delete`/X asks first, the confirmation starts on **Cancel**, and cancelling removes nothing; confirming deletes exactly that PNG and re-lists. Zero photos and a missing folder show a localized empty line without an error, and a corrupt PNG is skipped instead of listed. `F12` and `G` do nothing while the gallery is open, and no placement, construction, or population checksum changes. EN/DE labels, hints, confirmation copy, and the polite live region are covered by `PHOTO_GALLERY status=ok checks=11 capture=1 list=1 nav=1 delete=1 cancel=1 corrupt=1 pad=1 i18n=1` in `scripts/smoke_photo_mode.sh`, alongside the existing `PHOTO_MODE` and `PHOTO_FILTERS` lines. |

| B-46 | Press `G`, drag a road, press `Q` to switch to one-way and `Q` again to reverse it, then commit. Save and reload. | The hint names the direction and the committed run draws amber arrows pointing along travel; arrows hide when the road tool closes; cost equals a two-way run of the same length; the direction survives save/reload; `Q` cycles two-way → forward → reverse → two-way. Headless contract: `ONE_WAY_ROADS status=ok checks=10 set=1 reverse_blocked=1 two_way=1 arrow=1 persist=1 pad=1 i18n=1` (two identical runs). |
| B-47 | Play through several simulated days with rain and winter, then open a construction site and the HUD weather line. Turn **Weather affects simulation** off. | Rain reads `build 75%` and snow `60%`, winter heating reads `135%`; ongoing sites show the modified speed, finished ones do not; clear days say no effect; turning the setting off returns every value to 100% without changing the save. Headless contract: `WEATHER_SIM status=ok checks=10 rain=1 winter=1 neutral=1 determinism=1 toggle=1 i18n=1 summary=1` (two identical runs). |

| B-47 | Open `F1` and read the **Demand & capacity** section: place a school and enough homes, let the sim run a few days, then remove the school. | An **Education** row shows students vs seats and a qualified percentage; the status reads Short / Balanced / Over capacity against seats; with no school it reads `—` rather than a fabricated 0; qualified share rises slowly with coverage and decays back toward the 50% baseline without it; the research rate is gated by `0.5 + 0.5 × qualified share` and is exactly neutral when no school exists. Pad focus reaches the row and EN/DE labels differ. Headless contract: `EDUCATION status=ok checks=23 cover=1 capacity=1 qualify=1 decay=1 neutral=1 i18n=1`. |
| B-48 | Place homes and let a few days pass without a landfill, then place a landfill and a recycling site and set recycling policy to 50%. | The F1 **Waste** rows show landfill fill with stored/capacity, the recycling share, and mean hygiene with low-hygiene homes; with no sites everything reads `—`. Uncollected waste drops hygiene below 50%, which raises the HUD warning and a polite toast; adding sites and recycling recovers it. Values persist through save/load, pad focus reaches the rows, and EN/DE labels differ. Headless contract: `WASTE status=ok checks=47 generate=1 landfill=1 recycle=1 hygiene=1 persist=1 i18n=1`. |
| B-49 | Build three homes and a workshop, attach a fire station to the workshop, then trigger a fire and wait. | The F1/HUD fire line names active and stalled buildings; a covered fire charges the response fee with no condition loss, while an uncovered one burns out after the response window, damages the structure, and stalls residents. A new fire raises one warning toast with a fly-to anchor; repeating reads stay silent. Values persist through save/load, and EN/DE labels differ. Headless contract: `FIRE_SERVICE status=ok checks=55 cover=1 risk=1 extinguish=1 uncovered=1 persist=1 i18n=1`. |

| B-50 | Place homes and a clinic, let the sim run, then remove the clinic and let it run again. | The F1 **Health** row shows sick residents, sick percent, health percent, and absent workers; with no clinic it reads — and nothing decays. A clinic lowers sickness and recovers health; removing it lets sickness rise (capped) and health decay. A sick share above 10% raises one polite warning. Values persist through save/load, pad focus reaches the row, and EN/DE labels differ. Headless contract: `HEALTH status=ok checks=46 clinic=1 sick=1 recover=1 neutral=1 persist=1 i18n=1`. |
| B-51 | Place two homes and two workshops in one large settlement, then attach one police station near the first home and let 30 game days pass. Add a second station near the other home and let 30 more pass. Open `F1` and read the **Safety** row. | With only one station the row reports a crime rate around the partial-coverage target, safety below full, and a tax multiplier below 100%; the second station lowers the rate and raises safety. The HUD raises one polite warning while the rate is high or police coverage is low, and never repeats it while the condition lasts. A world with no police stays neutral: the row reads `—`, no `crime` object is written, and the tax multiplier is exactly 1.0. Values persist through save/load, pad focus reaches the row, and EN/DE labels differ. Headless contract: `POLICE status=ok checks=<n> cover=1 crime=1 tax=1 neutral=1 persist=1 i18n=1`. |
| B-52 | Open the Mayor HUD or photo mode, press `Ctrl+T` with the service coverage, traffic heatmap, zones, or city summary active, then move with arrows/D-pad, press Tab to **Copy** and Enter/A, and close with Esc/B. Repeat in DE and at 150% UI scale. | A read-only data table modal opens for the active overlay: service coverage lists each site with radius and served-home count plus served/unserved/no-coverage summary rows; city lists housing/jobs/utilities plus waste/health/fire when those stores are open; traffic lists the road graph including edges; zones list painted cells and share. Arrows/D-pad move cells and each focused cell announces its row label, column header, and value through a polite live region; Tab reaches Copy and Close; Copy writes the table as TSV (Ctrl+C too), and an empty table shows the localized empty line with Copy disabled. Esc/B closes only the table, leaving the overlay and world untouched; existing store and render checksums do not change. EN/DE labels differ and the pseudo-locale budget holds. Headless contract: `DATA_TABLE status=ok checks=<n> empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1` (`scripts/smoke_data_table.sh`). |
| B-53 | Complete a Cottage and a Workshop, start a second Cottage site and leave it under construction, then watch the view at noon, dusk, midnight, and dawn. Turn **Day/night cycle** off in Settings and set rain/snow weather; enter photo mode and cycle the colour filters. | Completed homes and workplaces show warm lit windows that fade in from dusk to midnight and out toward dawn; the construction site stays dark. A completed home with no residents yet is visibly dimmer than an occupied one. Turning the day/night cycle off hides every window, rain and snow dim the lit windows, and photo-mode filters still render and tint them. Nothing changes placement, construction, population, or save checksums. Headless contract: `NIGHT_LIGHTS status=ok checks=<n> noon=1 midnight=1 construction=1 dim=1 off=1 stable=1` via `scripts/smoke_night_lights.sh` (two identical runs). |
| B-54 | Select a completed building, press `Shift+G` (or open the **Building details** card and Tab to **Upgrade**), then Tab to **Upgrade to …** and press Enter/A. Read the confirmation, choose **Cancel**, then repeat and choose **Confirm upgrade**. Repeat with an empty treasury, then save and reload, and switch to German. | The card's **Upgrade** section shows the current material tier, the next tier, the previewed cost, and the predicted max stories/height change (`1 → 3 stories · 3.0 → 11.0 m` for a completed tent/shed house). `Shift+G` opens the card and focuses the Upgrade button; plain `G` still opens the road tool. Opening the card is read-only. The confirmation names the tier and exact cost and says the upgrade cannot be undone; focus defaults to **Cancel**, and Esc/pad B cancels only the confirmation before closing the card. Confirm charges exactly the previewed cost and only moves the treasury; the placement id, condition, condition stamp, capacity, and residents stay intact while the tier name, next tier, and render node refresh. An unaffordable upgrade is refused and keeps the old tier and checksum. The tier survives save/load, the rows and button read EN/DE, a11y names stay bounded, and pad focus reaches the Upgrade and confirmation controls. Headless contract: `UPGRADE status=ok checks=<n> preview=1 apply=1 cost=1 funds=1 detail=1 pad=1 persist=1 i18n=1` (`scripts/smoke_upgrade.sh`). |

| B-49 | Run `cargo run -p townsmith-content -- save inspect <save.json>`, then `save migrate <save.json> /tmp/out.json`, then inspect the output; try migrating to the input path and to an existing file. | Inspect prints the version, day, population, section list, and checksum without modifying the input; migrate writes a new file with the registered versions applied and a diff summary; same-path and existing-output are refused with stable codes; a save newer than this build is refused; the input file is byte-identical afterwards. |

| B-53 | Complete a park, a landmark, and a hotel, then press `Shift+T` (or open `F1` and read the Tourism row). Run a few days and save/reload. | The overlay highlights attractions with a legend naming visitors/day, overnight beds vs capacity, and spend; the F1 **Tourism** row shows the same numbers and `—` with no attractions; the dashboard section and economy keys add spend without changing happiness; `Shift+T` again or Esc closes the read-only layer; values persist after reload and EN/DE labels differ. Headless contract: `TOURISM status=ok checks=76 visitors=1 overnight=1 spend=1 empty=1 persist=1 i18n=1`. |
| B-55 | Press `Ctrl+E` and schedule a Market for tomorrow, then cancel another event and let a scheduled one run. | The calendar lists upcoming, active, and completed events with kind, day range, status, and quote; scheduling charges the quoted cost and cancel refunds it; the active event appears on the HUD and start/finish toasts announce it; attendance and the happiness delta arrive after the day tick; pad focus reaches every button and EN/DE labels differ. Headless contract: `EVENTS_PANEL status=ok checks=100 schedule=1 cancel=1 active=1 pad=1 persist=1 i18n=1`. |

| B-57 | Close the dashboard, press `Shift+T`, then confirm with Enter/A. Set a target height, place the brush on flat grass, and confirm; then press `Ctrl+Z`/Undo. Repeat over water and over a completed building. | The overlay tints green when the plan is valid and red with a named reason (`water`, `placement_blocked`, `slope_budget`, `height_limit`) when not; the HUD names cells, cut/fill, and cost before committing; confirming charges exactly the quoted cost and flattens (or levels, preserving the height sum) inside the radius; undo restores the exact terrain-delta checksum once and never refunds; a refused plan changes nothing. Pad: D-pad adjusts radius/target, X toggles mode, A confirms, B cancels. Headless contract: `TERRAFORM status=ok checks=57 preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1`. |
| B-58 | Close the dashboard, press `Shift+P`, drag from one grass cell to another, then confirm with Enter/A. Press `X` (or pad **Y**) to switch to Shortcut and build one between two paths, then press `Delete` and remove a focused path. Save and reload, and switch to German. | A translucent preview line follows the drag (green when valid, red with a named reason when water, steep, duplicate, or non-public for a shortcut); the HUD chip names the kind, length, and quoted cost, and confirming charges exactly that cost while drawing a thin ribbon (footpath beige, shortcut amber). Shortcut kind is stored in the path store and drawn separately; remove mode focuses an existing path, shows the 50% refund, and removing credits exactly that share. Pad A starts/commits a run and B cancels; Esc closes the tool; photo mode hides chip and ribbons; EN/DE labels differ and a11y names are bounded. Headless contract: `PEDESTRIAN_UI status=ok checks=85 arm=1 preview=1 commit=1 shortcut=1 charge=1 remove=1 persist=1 pad=1 i18n=1`. |

| B-60 | Press `G`, press `Alt+R` to cycle the pending surface tier (or pad `Y`), drag a run, and commit; repeat for Paved and Avenue. Then aim or right-click a committed road and press `Alt+R` to upgrade/downgrade it, and repeat with an unknown id and an empty treasury. | The hint names the tier and cost multiplier (`Surface: Paved ×2 · Alt+R`); preview and charge scale ×1/×2/×4; committed payloads carry `tier`/`tier_name` and roads draw dirt brown, paved grey, and dark avenue ribbons with a centre line. Aiming a committed road shows the next tier and delta cost; `Alt+R` charges upgrades and refunds 50% on downgrades without changing the segment id. Unknown ids and unaffordable upgrades show a refusal toast and leave the segment, checksum, and treasury untouched. Pad `library`/Y cycles in road mode; EN/DE and a11y names are covered by `scripts/smoke_road_tier.sh` (`ROAD_TIER status=ok checks=<n> cycle=1 charge=1 upgrade=1 refund=1 funds=1 pad=1 i18n=1`). |

**Pass / Fail / Notes:**

| Pass | Fail | Notes |
|---|---|---|
|  |  |  |

### Route B — Construction, crews, materials, stalls, jobs, needs, wages

**Timebox:** 10–15 minutes. **Start:** `./run.sh world` (sandbox) or a New City campaign.

| # | Do this | Expected result |
|---|---|---|
| B-1 | Place a starter building and watch the HUD construction line. | The HUD shows active/stalled sites, crew, trades, materials, and the clock mode. A translucent rising site is visible immediately. |
| B-2 | Watch one site through its phases. | The phase label advances in order; progress is monotonic; the finished mesh replaces the site only at completion. |
| B-3 | Press `C` to set crew capacity to 0. | Sites that still need crew stall; the HUD stalled count rises. Press `C` again to restore capacity and confirm work resumes. |
| B-4 | Press `V` to add 10,000 L of materials. | The HUD materials value rises by 10,000 L. Place another building and confirm the stock falls as material is delivered. |
| B-5 | Place several buildings in a row with a small crew/material pool. | At least one site reports a stall (crew or materials) instead of silently freezing. The advisor/construction section names the stalled state. |
| B-6 | Press `F8`. | The clock switches between developer seconds and campaign days (60 s per game day by default); the HUD label and construction speed change. Press again to return. |
| B-7 | Select a completed job building and press `I`, then `U`, then `K`. | Industry, utility, and service sites attach to the selected building; the HUD trades count and world markers update. |
| B-8 | Wait for a cottage to complete and residents to arrive. | The first-residents toast fires once; population rises; the home shows occupied residents. |
| B-9 | Right-click a completed home and press `F2`. | The citizen panel lists households, residents, employed/unemployed state, commute and income/day, and food/water/rest percentages. |
| B-10 | Press `F1` and inspect Population, Jobs, Needs, and Construction sections. | Housing/vacancy, jobs/employed, happiness/needs, and construction counts are consistent with the HUD and citizen panel. Numbers format per locale. |
| B-11 | Use `L` to borrow (optional) or `T` to cycle tax policy, then reopen the dashboard. | The treasury balance and income/upkeep lines change coherently; no NaN, negative overflow, or stale value. |
| B-11a | Open the district policy editor, select a policy, and edit the **Residential**, **Commercial**, and **Industrial** rate rows. | Each row shows old → new while editing, the monthly-income projection updates live, and nothing is stored until **Confirm rates**; **Cancel** restores the committed values. Entering `999` clamps to `150%` with a visible reason. Changing residential moves only resident income; commercial/industrial move the business side. The values survive a world save/reload, while a neutral policy omits `zone_rates`. Headless: `TAX_SLIDERS status=ok checks=38 res=1 com=1 ind=1 clamp=1 cancel=1 persist=1 projection=1 pad=1` (`scripts/smoke_tax_sliders.sh`). |
| B-12 | Press `F1` and inspect the **Demand & capacity** section; focus it with Tab/arrow keys or the D-pad. | Housing, jobs, and utilities show live demand vs capacity with units, a Short/Balanced/Over capacity text label, and `—` instead of a number when data is unavailable. The section uses the same gold focus ring as the build strip. |
| B-13 | Press `G`, then press and drag on flat ground from A to B and release (or press `Enter` twice / pad `A` twice). | One straight run previews with a live length and cost; valid cells are green. Release commits it and charges exactly that cost; `Ctrl+Z` removes the run and refunds the same amount. A run over water greys out, names `water`, and commits nothing. Esc, right-click, or pad `B` cancels an armed run. |
| B-14 | Place and complete a starter building, then press `X` (or the HUD **Bulldoze** button, or pad **Back**) and aim at it. Click/A once, read the prompt, then click/A again. Repeat with a fresh site still under construction and with a road segment. | The target gets a red outline and the HUD/button name it with the exact refund: 100% of material cost within 24 simulated hours of completion, 50% after, and escrow-only while construction is in progress. A completed building (and any zero-refund road) asks for confirmation; the second activation removes it and credits the treasury. Esc/B before the second press leaves the world, balance, and population untouched, and `Ctrl+Z` does not restore it. Bulldozing an occupied home warns that residents are displaced and population drops. Run `scripts/smoke_bulldoze.sh` for the headless contract (`BULLDOZE status=ok checks=24 early=1 late=1 escrow=1 road=1 occupied=1 cancel=1 ledger=1`). |
| B-15 | Press `F1` and inspect the **Budget breakdown** section below the dashboard text; Tab to a row or use the D-pad to move between rows, then press Enter/A. | The period line names the month and day count. Income rows (resident, business, settlement tax, refunds) show `+` amounts and expense rows (wages, building/utility/service upkeep, loan service, construction) show `−` amounts in the locale's number format; the signed total equals the sum of the visible rows. Expanding a row lists up to three top contributors, e.g. the utility and service sites driving upkeep. With painted zones, three additional income rows split the resident tax into residential and the business tax into commercial and industrial without changing either total; with no zone paint they read `—`. Construction and refunds read `—` (never `0`) until the ledger gains a monthly window, and the rows use the same gold focus ring as the build strip. Run `scripts/smoke_budget_breakdown.sh` for the headless contract (`BUDGET_BREAKDOWN status=ok checks=103 income=4 expense=6 total=1 expand=1 empty=1 pad=1 period=1 zones=1`). |
| B-16 | Right-click a building under construction, then read the **Building details** card on the left. Press `E` (or pad `RB`) to focus it, and `Esc`/`B` to close. Repeat after the building finishes and residents move in. | The card shows name/kind, footprint, the full Survey → Foundation → Structure → Envelope → Utilities → Finish → Inspection → Complete strip with the current phase and overall/phase progress, the assigned crew trade and headcount, material delivered/outstanding, and next inspection. A finished building also shows occupancy (residents/capacity and jobs/workers) and the service-connections row. Any field the state cannot supply shows `—` with a reason, never a fabricated value. Esc/B closes the card, leaves the building selected, and returns focus to the build strip. EN/DE, bounded screen-reader labels, and Reduced-motion instant open are covered by `scripts/smoke_building_detail.sh` (`BUILDING_DETAIL status=ok checks=<n> phases=1 crew=1 materials=1 occupancy=1 missing=1 pad=1 focus=1`). |
| B-17 | Place two buildings, watch their sites through the phases, pause with Space mid-build, then save and reload. | Each site draws its own procedural placeholder: nothing during Survey, then a material pile and a rising shell with a scaffold frame and crane mast that grow and change between phases. Nothing is drawn for a completed building. While paused the placeholders freeze and keep their shape; after a reload they are rebuilt from the saved site state, not from stale geometry. Run `scripts/smoke_construction_visuals.sh` for the headless contract (`CONSTRUCTION_VISUALS status=ok checks=<n> sites=2 foundation_meshes=<n> structure_meshes=<n> placement_checksum=<hex>`). |
| B-18 | In a city with residents but a housing or jobs gap, press `F` (or open `F1` and activate the **Demand hints** row with Enter/A). Then place a house or a workplace and watch the overlay update. | Large flat cells appear on free land with road frontage (plus free residential lots); small flat cells appear beside existing workplaces and industry sites. Their count never exceeds the gap named in the F1 dashboard row, and the row's "Why:" line gives the largest gap with numbers (housing or jobs) — with no unmet demand it says so and names the spare capacity instead. Toggling off removes every marker; an empty or unknown city shows `—` in the row, legend, and why line rather than `0`. `F` works with the dashboard open or closed, the overlay never pauses, charges, or saves anything, and nothing animates (Reduced motion adds no branch). EN/DE and the appended pad row are covered by `scripts/smoke_demand_hints.sh` (`DEMAND_HINTS status=ok checks=<n> hints=1 off=1 empty=1 both=1 jobs=1 legend=1 pad=1`). |
| B-20 | In a world, press `F3`, then `Ctrl+F3`, then `Ctrl+F3` again. Compare the City rows against `F1` (placements and construction sites) and the World rows against the Basic chunk row. | The overlay switches between **Basic** and **Detail** without hiding, and Basic is unchanged. Detail adds read-only Renderer (draw calls, primitives, objects), Frame time (FPS, process, physics), World (chunks loaded, chunks queued), City (placements, citizens materialized, construction sites), and Memory (static, video). Every metric the shell cannot read shows `—`, never `0`: with no drawing device the renderer and video-memory rows read `—`, and citizens do while the F4 layer is not drawing them. Numbers use the locale formatter (`1.234` in DE). `Ctrl+F3` while the overlay is hidden does nothing, `F3` still toggles, `Shift+F3` still follows a citizen, and the page is never written to the profile, so a restart opens on Basic. `./scripts/smoke_perf_hud.sh` prints `PERF_HUD status=ok checks=<n> toggle=1 persist=1 throttle=1 noninteractive=1 bench=1` and `PERF_HUD_DETAIL status=ok checks=<n> page=1 cycle=1 render=1 world=1 city=1 dash=1 i18n=1`. |
| B-24 | Reach 100 residents, then reload the save. | The milestone banner fires once with the localized name and funds amount; the treasury rises by exactly 500 and the claim persists across the reload with no second banner. Below 100 nothing fires. Headless: `MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1` (`scripts/smoke_milestones.sh`) and `MILESTONES_SMOKE status=ok`. |
| B-19 | Place a Cottage and a Workshop, complete both, then press `Shift+F`. Attach water/power with `U` twice and a school with `K`, and press `Shift+F` again. | The first press shows the coverage legend with `Coverage sites: 0`, `Served: 0`, and a non-zero `No coverage` count: a city with no site never reads a home as served. After the utility and school sites exist, translucent ground discs appear at each site's radius (blue water, amber power, green school, plus clinic/fire/police when present), the completed home turns green, and the counts split served/unserved/no-coverage. `Shift+F`, `Esc`, or pad **B** closes the layer and its legend; plain `F` stays the demand-hints overlay. The store checksums do not change. Run `scripts/smoke_service_overlay.sh` for the headless contract (`SERVICE_OVERLAY status=ok checks=<n> sites=<n> served=<n> unserved=<n> none=<n> legend=1 a11y=1 locale=1 dismiss=1 readonly=1`). |
| B-21 | In a world, press `P` (or pad **L3**) to enter photo mode, then press `G` five times, watching the small caption above the hint. Exit with `P`, re-enter, and open a German locale. | Each `G` press swaps the look instantly, with no animation and no delay under Reduced motion: **None → Warm → Cool → Sepia → Monochrome → None**. The caption names the active filter (`Filter · Warm`) and disappears on None; the look applies to the live frame and to an `F12` screenshot, while the caption itself is excluded from the capture. Every entry starts on None (nothing is persisted), exiting restores the day/night `Environment` and the HUD exactly, and the simulation stores and render checksum are unchanged. EN and DE name the filters (`Warm`, `Kühl`, `Sepia`, `Monochrom`) and the caption is a polite live region with its own screen-reader name. Run `scripts/smoke_photo_mode.sh` for both headless contracts (`PHOTO_MODE status=ok checks=15 hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1` and `PHOTO_FILTERS status=ok checks=12 cycle=1 restore=1 caption=1 i18n=1 instant=1`). |
| B-22 | In a world with at least one road and two buildings, press `M` in Mayor view. Pan and rotate the camera (`WASD`, `Q`/`E`), then press `M` again. Repeat with the `F1` dashboard open. | A small read-only map appears in the bottom-left corner with a title, road lines, one footprint per building coloured by kind (green home, blue workplace, gold civic), the expected `roads · buildings` count, and a red dot plus view cone for the camera target. Panning moves the dot; rotating turns the cone. `M` hides it and `M` again restores the same snapshot, with the dashboard open or closed. An empty city still shows the panel and its empty text, never a fabricated count. Nothing is charged, simulated, or saved, and `Esc` leaves it as-is. Run `scripts/smoke_minimap.sh` prints `MINIMAP status=ok checks=<n> roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1` and `MINIMAP_SMOKE status=ok`. |
| B-23 | Place one building, wait for it to finish, then place three more so they complete together. Repeat with the construction notification category set to **Banner + history**, **Banner only**, and **Off** (pause menu Notifications, or the main-menu settings). Listen with a screen reader, or read the Notifications history. | A single completion announces the building's own name and, when the site sits inside a named district, that district. Three sites finishing together announce once as `3 buildings completed`, never three lines in a row. Each completion is announced once: pausing, refreshing the HUD, and saving then reloading the city never repeat an old line. **Off** silences the line completely (no live-region text, no history row); **Banner only** still announces but writes no history row. Reduced motion changes nothing — the completion is text, not motion. EN/DE. Headless: `CONSTRUCTION_A11Y status=ok checks=48 single=1 batch=1 pref=1 dup=0 i18n=1` (`scripts/smoke_construction_a11y.sh`). |
| B-24 | Open a world with the clock running and watch the view for a few simulated days. Note the weather, pause with Space, enter photo mode (`L3`/`P`), zoom the Mayor camera out to its limit, then set `weather_visuals = false` under `[gameplay]` in the active profile's `settings.cfg` and reload. | Rain falls as thin blue-grey streaks and snow as soft white points that follow the camera; clear days draw no particles at all. Intensity varies within a day's forecast but never changes the simulation, economy, save file, or checksum. The same save at the same simulated day always shows the same type and intensity (deterministic seed), and the weather changes only when the simulated day rolls over, never on wall-clock time. Space (D-021 pause) freezes the falling particles in place and they resume where they were; photo mode keeps them animating so a still can show weather. Zooming out past ~240 m hides the layer, and `weather_visuals = false` hides every particle while the forecast still exists. `./scripts/smoke_weather.sh` prints `WEATHER status=ok checks=<n> clear=1 rain=1 snow=1 clamp=1 toggle=1 deterministic=1 readonly=1 i18n=1` and `WEATHER_SMOKE status=ok`. |
| B-27 | Open **Settings** from the pause menu (or the main menu) and set **Edge scroll** and **Zoom to cursor** to On, then **Save**. Return to the world and push the pointer into the right screen edge, then the top edge; move it back to the middle and wheel-zoom at an off-centre point. Open the pause menu and repeat. | Edge scroll pans toward the edge (right edge → +X at yaw 0, top edge → forward) at no more than the existing camera speed, stops the moment the pointer leaves the 8 px band, and never pans while the pause menu is open. Zoom keeps the ground point under the cursor approximately fixed (within 5 cm) and still clamps at 10 m and 420 m. Both default to Off, so an untouched install pans with WASD only and zooms toward the screen centre, and nothing in the simulation, save, or checksum changes. EN/DE labels (`Edge scroll` / `Rand-Scrollen`, `Zoom to cursor` / `Zoom auf Cursor`), screen-reader names, and the focus ring between Invert Y and Colour mode are covered by `scripts/smoke_camera_settings.sh` (`CAMERA_SETTINGS status=ok checks=<n> edge=1 zoom=1 deadzone=1 persist=1 menu=1 i18n=1`). |
| B-33 | In a city with roads and buildings, press `M`, then wheel over the map, hold the middle button and drag, click the map and press the arrow keys, and press `Home`. Repeat with a pad: `LT`/`RT` zoom, then hold a trigger. Repeat in DE. | The map zooms between `0.5×` and `4×` in wheel or trigger steps and stops at both limits, and the chip names the factor (`Zoom 2.0×`). A trigger steps once per press; holding it does not run away. Middle-drag or the arrow keys (while the map has focus) move the window, and it never leaves the fitted city rect: at `1×` or below it stays centred, and at `4×` the same road lines, footprints, camera dot, and cone keep their relative positions (one shared world→panel transform). `Home` returns to `1×`. Nothing is persisted, charged, simulated, or saved, the view survives hiding and showing the panel for the session, and nothing animates (Reduced motion adds no branch). `scripts/smoke_minimap.sh` prints `MINIMAP_VIEW status=ok checks=<n> zoom=1 clamp=1 pan=1 reset=1 layers=1 pad=1` beside the existing `MINIMAP` marker. |
| B-36 | Place a building and press `C` to set crew capacity to 0; wait past 20 simulated seconds, then press `C` again to restore it. Repeat with an empty treasury and with an exhausted material stockpile. | A site that stays stalled past 20 simulated seconds raises exactly one warning toast that names the building and the reason — funds (the treasury cannot pay the next installment), trade (no free crew of the required trade), or materials — and never repeats while the stall lasts. The toast carries the site's own anchor, so the Notifications history row flies the camera back to the site. Restoring crew (or funds, or stock) clears the hint and the episode; a later stall is a new single line. Completion, bulldoze, and a reload forget the episode, and the construction preference **Off** silences the toast and the history row while the passive bottom-left chip keeps counting every stalled site. EN/DE. Headless contract: `STALLED_SITES status=ok checks=<n> detect=1 dedupe=1 resume=1 clear=1 pref=1 focus=1 i18n=1` via `scripts/smoke_stalled_sites.sh`. |

**Pass / Fail / Notes:**

| Pass | Fail | Notes |
|---|---|---|
|  |  |  |

### Route C — Saves, autosave, three slots, rename/delete, reload

> [!note] Slot previews and stats
> After a successful save the game captures a 320×180 thumbnail of the current world view as `slots/slot-N.thumb.png` and records the camera pose (`thumbnail_pose`) in `slots/slot-N.info.json` beside `{population, age_days}`. The HUD and pause layers are hidden for that one capture, the save has already been written, and no simulation state or clock advances. The picker and the Save As dialog show the image as a 64×36 row image. Each load-menu card reads the city name, the simulated day, the population, and a local save stamp, and marks an occupied slot with `Occupied`; a day or population the sidecars do not provide renders as `—`, never a fake zero. A headless or empty viewport leaves the placeholder without failing the save, and deleting a slot removes the save, both sidecars, and the image.
>
> **Repair previews** regenerates a missing image and replaces an unreadable one from the save itself, but only for slots whose save is a readable JSON object; a corrupt save is never touched. Valid images keep their exact bytes. The old corrupt file is kept as `slot-N.thumb.png.corrupt`, the saves are never modified, and the status line reports the count without closing the picker.
>
> **Settings → Clear thumbnails** asks for confirmation and removes every cached slot image (including `.corrupt` quarantines) under `user://world_placement/slots/`; saves, names, stats, and the slot sort setting are untouched, and the list falls back to placeholders until the next save or Repair.


**Timebox:** 10–15 minutes. **Start:** a campaign with at least one placement (autosave arms only after a placement).

| # | Do this | Expected result |
|---|---|---|
| C-1 | Place one building, then wait up to 30 s. | The HUD autosave indicator shows `Saving…`, then `Saved HH:MM`. Failure would be sticky and offer retry; success clears. |
| C-2 | Press `F5` for a manual save. | A save modal reports success and the timestamp; the slot file exists under `user://world_placement/slots/`. |
| C-3 | Press `Esc`, choose **Save to slot 1**. | The pause status says it saved to slot 1; the HUD reads `Saved HH:MM · slot 1`. |
| C-4 | Press **Save to slot** again twice. | The label cycles 1 → 2 → 3 → 1, and each success writes the matching `slot-N.json`. |
| C-4b | In the pause overlay choose **Save As…**, pick an empty slot, type a name, and Save. | The dialog lists three slots with name/`Pop · Day`/`Occupied` or `Empty`; the save writes `slot-N.json`, `slot-N.meta.json`, `slot-N.info.json`, and `slot-N.thumb.png`. Choose an occupied slot and Save: an overwrite confirmation appears with Cancel focused; Cancel or Esc leaves every file untouched. After Save or Cancel, focus returns to the Save As row. |
| C-5 | Launch with no saved city. | **Continue** is the first action but disabled; its screen-reader description says `No saved city yet`, Up/Down, Tab, and the D-pad skip it, and focus starts on **New City**. |
| C-5b | Save once, return to the main menu, then corrupt that save (keep a copy first). | Continue stays present so a press explains `No saved city can be read…` inline; it never changes scenes or crashes. With a second readable slot it falls through to that slot instead. |
| C-6 | Save a city, return to the menu, and read the line under **Continue**. | The one-line summary shows `Riverton · 3,277 · 12 min ago` (city name, population, relative save age), localized in EN and DE. Activating Continue loads the newest readable slot by the picker's **Age** rule without prompting when only one slot is readable. |
| C-6b | With more than one readable slot, choose **Continue**, then reopen the menu and choose **Load Game**. | Continue still loads the newest readable slot directly; **Load Game** opens the picker so another slot can be chosen. Cards show `Empty`, `Corrupt save`, or the city name, `Pop <n> · Day <n>`, the local save stamp, size, and `Occupied`; a missing day or population reads `—`; the newest readable slot is focused; empty/corrupt cards cannot be resumed. A screen reader announces the focused card as `city, day N, population N, saved <date>`. |
| C-7 | With at least two readable slots, rename one, type a name, press Enter. | The row name changes immediately; `slots/slot-N.meta.json` is created/updated; the save JSON bytes are unchanged. Esc cancels the rename without saving. |
| C-8 | With at least two readable slots, choose **Delete** on a slot, press **Cancel** first, then repeat and confirm. | Cancel leaves the slot intact; confirm removes only that slot's save and sidecar and the row becomes `Empty`. |
| C-11 | With a free slot, focus a readable save and press `C` (or **Duplicate**). | The first free slot receives a byte-identical save; a named source gets a ` (copy)` name; source and other slots are unchanged. With all slots full the button is disabled and reports `No free slot to duplicate into.` |
| C-9 | Resume a slot, then press `F9` to reload it. To open a different slot, return to the main menu and choose **Load Game**. | Placements, construction progress, treasury, population, and objective progress match the slot; no duplicate buildings appear. |
| C-10 | Quit, relaunch, and resume again. | The same settlement and objective state return. The world does not silently start a new city. |
| C-13 | In the picker, switch **Sort** to Population, then Age, then back to Name; relaunch and reopen the picker. | Population lists the highest population first, Age the highest simulated day first, and rows without valid stats move last; equal values keep slot order. The choice survives a relaunch, and Rename after sorting still updates that row's own `slot-N.meta.json`. |
| C-14 | Enter a world, place a building, press `Esc`, and change the **Autosave** row from 30 seconds to 5 minutes (and back to Off). Resume, wait a minute, then return to the pause menu and pick 30 seconds again. | The new cadence applies without leaving the world: the 5-minute setting does not fire after 30 s, Off stops periodic saves, re-enabling does not save instantly, and the pause-menu row always shows the live value. |
| C-15 | Keep a copy of the `slots/` folder, delete one `slot-N.thumb.png`, overwrite another with a few text bytes, then press **Repair previews** (focusable with D-pad/Tab). | The missing and corrupt rows gain a preview, the corrupt file is preserved as `slot-N.thumb.png.corrupt`, and the valid row's PNG bytes are unchanged. The status line reports `Repaired 2 previews · replaced 1 corrupt`; the picker stays open and Resume/Delete still work. A second press reports `Previews are up to date`. |
| C-17 | Save once from the pause menu, once with `F5`, and once through **Save As…**; open **Load Game** and the Save As dialog after each. Then open **Settings → Clear thumbnails** and confirm. | Each save produces a 320×180 image of the current world view (HUD and pause overlay hidden), the picker and Save As rows show it at 64×36, and `slot-N.info.json` carries the matching `thumbnail_pose`; the save JSON bytes and checksum do not change. A captured image survives a relaunch. Before confirming, Cancel leaves the images in place; after confirming, every cached image and `.corrupt` copy is gone and the rows fall back to placeholders. The next save (or **Repair previews**) restores an image, and a corrupt save is skipped by Repair. |
| C-18 | Open **Load Game** with at least two named saves and type into the **Search** field above **Sort**: a part of a name (`mull` for `Müllerstadt`), a city fragment, `3`, and a query that matches nothing (`zzz`). Then press `Esc` once and again, and walk the ring with Tab/D-pad. | Matching is case- and diacritic-insensitive (`muller` finds `Müllerstadt`, `strasse` finds `Straße`) and every space-separated token must match; empty slots and `Corrupt save` rows stay findable by their detail text. A query that matches nothing replaces the list with a localized `No saves match "zzz"` line instead of a blank panel, and clearing it restores all rows in the current sort. The unfiltered slot set still decides **Duplicate** and its free-slot test. The ring is search ⇄ Sort ⇄ rows ⇄ footer (Cancel) ⇄ search. `Esc` clears the query first and only closes the picker on the second press; the query is memory-only and never survives a reopen. Sorts and the `Name` default are unchanged. Headless evidence: `SAVE_SEARCH status=ok checks=<n> search=1 nomatch=1 fold=1 escape=1 i18n=1 pad=1`. |

> [!warning] Do not "test" corruption on your only save
> Corrupt-slot handling is already covered headlessly. If you want to try it manually, copy the `slots/` folder first and corrupt a copy. A corrupt slot should be visible as `Corrupt save`, non-resumable, and deletable — not silently loaded.

**Pass / Fail / Notes:**

| Pass | Fail | Notes |
|---|---|---|
|  |  |  |

### Route D — Blueprint editor: palette, brushes, mirror, grid, selection, doors, metadata, library, save/load

**Timebox:** 20–25 minutes. **Start:** `./run.sh editor`.

> [!note] First editor launch
> A six-row first-run card covers the editor. **Start building** dismisses it and records `seen=true` in `user://editor_onboarding.cfg`; **Open controls** opens the help overlay. It should appear once per profile, not on every launch. Clear that config file to re-test.

| # | Do this | Expected result |
|---|---|---|
| D-1 | Inspect the palette. | Nine labelled chips (five materials, four props) show their number key, localized name, one-line description tooltip, and an active highlight. Keys `1`–`5` and `6`–`9` select them. |
| D-2 | Place and remove a single voxel with right-click / left-click (capture the mouse first). | Placement is immediate; removal clears the aimed cell; the status line names the active brush/material. |
| D-3 | Press `X` to cycle `1×1×1` → `1×2×1 (door)` → `2×1×1` → `line` → `box`. | The status line names each brush. A brush placement validates all covered cells and applies as one undo batch. |
| D-4 | Draw a `2×1×1` block, a line (two right-clicks), and a box (two right-clicks). | The line is a straight run up to 128 cells; the box fills at most 32³ cells; `Esc` or left-click cancels a pending first point. |
| D-5 | Toggle mirror X with `M`, then Z with `Shift+M`, and place a single cell. | Mirror X maps `x → 159 − x`; Z maps `z → 159 − z`; with both on, one write produces four images (clamped/skipped at bounds). The mirrored writes join the same undo batch. |
| D-6 | Press `G`. | A 160 × 160 m drafting sheet appears with 1 m cells, brighter 8 m majors, and ruler labels. The crosshair readout shows 0-based cell `x, y, z` and base height. Press `G` again to hide. |
| D-7 | Press `V`, right-click corner A, right-click corner B, then `Ctrl+C`; move and press `Ctrl+V`. | A wireframe box marks the selection; copy stores non-air cells; paste anchors at the crosshair, writes into air only, and reports pasted/skipped counts. `Ctrl+X` cuts as one batch. `Esc` clears the box but keeps the clipboard. |
| D-8 | Select material `5` (door), press `X` to the `1×2×1 (door)` brush, place a door, then press `E`. | A two-voxel door entity is created and `E` toggles open/closed. If the swing cells are blocked, the door stays closed and reports `door.blocked`. |
| D-9 | With the door placed/toggled, press `Ctrl+Z` then `Ctrl+Y`. | Undo restores the prior voxels and door state; redo restores the voxels **and** the door entity. A plain voxel edit that orphans a door prunes the stale entity. |
| D-10 | Press `F5`, save as a `.tsbp` package under `user://`; change the volume (remove a few voxels or undo), then press `F9` and load the saved package. | The saved package loads back with the same shape, rooms, props, and material count. The editor does not autosave. |
| D-11 | Enter a name, author, and tags in the save bar, press `F5`, save, then inspect the package: `unzip -p <file>.tsbp manifest.json`. | The manifest contains a `metadata` object with the trimmed values; tags are lowercased, at most eight, 24 characters each; name/author cap at 64. Empty metadata keeps the package byte-identical to a save without the fields. `F9` load restores the fields. |
| D-12 | Tick **Add to library** before saving. Save the same volume twice unchanged. | The package lands under `user://blueprints/library`; the second identical save reports `inserted=false` and does not create a duplicate. A thumbnail appears at `user://blueprints/thumbnails/<hash>.png` (128×128). An unwritable library or thumbnail root only warns; the `.tsbp` save still succeeds. |
| D-13 | Place and remove a voxel, place a door, and toggle it with `E`; watch the bottom-right history panel after each action. | The panel lists up to eight actions newest-first with a readable summary (place/remove/change, door open/close); `Ctrl+Z` marks the tail `(redo)`; undo/redo updates the list. It is read-only and never steals focus. |
| D-14 | Press `Ctrl+M` or the **Menu** button, cancel once, then confirm. | Cancel keeps the volume; confirm returns to the main menu without saving. |
| D-15 | Open **Library**, import a saved package, then press **New** / `Ctrl+N` and confirm. | The popup lists newest-first entries and loading one replaces the volume and clears history; **New** clears voxels/history/name/author/tags and keeps the camera and bounds. Cancelling New changes nothing. |
| D-16 | With the door brush active, press `Y` and `Shift+Y`, then place a door. | `Y` flips the hinge; `Shift+Y` cycles axis auto → x → z; the palette line shows the current choice and the placed door uses it. `E` still toggles the door. |
| D-17 | Press `?` or `F12` for editor help; press `H` and `R` for structure/room overlays; press `L` for EN/DE. | Help lists the verified controls and closes on `Esc`; overlays toggle; locale switches all editor chrome, palette chip names/tooltips, history summaries, and save-bar labels without changing the volume. |
| D-20 | Select a region containing a door and a prop (`Ctrl+Shift+C`, two corners), `Ctrl+C`, aim five cells away, `Ctrl+V`. | The paste adds the same voxels, one closed door, and one prop, skips occupied destinations instead of overwriting, and is one undo entry. A second paste at the same spot reports the blocked run. `EDITOR_CLIPBOARD copied=6 pasted=6 undo=1`. |
| D-18 | Press `Shift+L` for the line tool (with the `2×1×1` brush active), then left click or `Enter` at `(1,0,1)` and again at `(1,0,6)`. | The line fills the 2-cell footprint at every step (12 solids) and is one undo entry: `Ctrl+Z` clears the whole line, `Ctrl+Y` restores it. `Esc` drops a pending anchor without writing, a span over 128 cells reports the cap instead of truncating, and a run over cells that already hold the material is a no-op. `L` still switches EN/DE. |

**Pass / Fail / Notes:**

| Pass | Fail | Notes |
|---|---|---|
|  |  |  |

| C-12 | Corrupt a throwaway save (never your only save), keep its `.bak`, and relaunch. | The menu offers **Restore Backup** instead of only the corrupt-save message. Cancel changes nothing; Restore makes the slot readable again and Continue returns. |
| C-16 | Corrupt a throwaway save with no `.bak`. | No Restore action appears; the fail-closed message stays. |

### Route E — Pause and time control

**Timebox:** 5–10 minutes. **Start:** a campaign for single-player; add a local server only for the multiplayer block.

**Single-player**

| # | Do this | Expected result |
|---|---|---|
| E-1 | In the world, press `Esc` with no modal/panel open. | The pause overlay opens with Resume focused, Save Now, Save As…, Restart City, Save to slot N, Main Menu, Quit, the audio row, and a Settings row explaining that full settings live in the Main Menu. Tab/Shift+Tab and D-pad cycle only the overlay; the world freezes (construction progress stops). |
| E-1b | Look at the bottom-centre HUD cluster and press `Space`, then `1` / `2` / `4`. | The cluster shows `Day N · HH:MM`, a Pause button, and 1×/2×/4×. Space toggles a visible **PAUSED** banner (`editing allowed`); 1/2/4 resume explicitly at that speed. While paused, place and remove a building: the edit succeeds and construction progress stays frozen. Pressing a rate while paused is an explicit resume. |
| E-1c | With the cluster visible, switch to another window and come back. | Losing focus auto-pauses with the **window lost focus** banner; returning focus does **not** resume. Only Pause, a rate button, or an admin/vote action resumes. Headless evidence: `TIME_CONTROLS status=ok checks=<n> pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1` (`scripts/smoke_time_controls.sh`). |
| E-2 | Wait 10–15 s, then Resume. | No time passes while paused; construction resumes from the same progress. There is no auto-resume. |
| E-3 | While paused, check the audio slider and mute with Left/Right and Enter. | Volume/mute apply immediately; settings persist to `user://settings.cfg`; Esc/Resume still exits the overlay. |
| E-4 | With the pause overlay open, move to **Main Menu** and activate it. | A confirmation opens with Cancel focused (safe default). Cancel or Esc returns to the Main Menu row without leaving; confirm unpauses before the scene change so the menu appears without a frozen world behind it. |
| E-4b | Reopen pause, choose **Restart City**, then Cancel; repeat and confirm. | Cancel keeps placements, the founding state, and the current city. Confirm reloads a fresh New City campaign at the founding site; saved slots keep the old city until the next save. |
| E-4c | Place a building (or let a minute pass) so the world is dirty, open **Main Menu**, and read the dialog; save, reopen it, and confirm. | Dirty world: the copy says **Unsaved changes will be lost** and confirming does not auto-save. Clean world: plain copy. Confirm leaves once; Cancel, Esc, or pad B keeps the world open with focus back on the Main Menu row. |

> [!note] D-021 local time controls, not an Architect auto-pause
> The bottom-centre HUD cluster now exposes the accepted D-021 single-player controls: pause/1×/2×/4×, a visible paused banner, and focus-loss auto-pause with no auto-resume. The Architect entry remains a read-only inspection view and does **not** auto-pause; the design freeze is manual (Space or the cluster) or caused by focus loss. Simulation stops while editing continues. See [[05 - Multiplayer]] and D-021 in [[10 - Decisions]].

**Multiplayer (only with a server)**

| # | Do this | Expected result |
|---|---|---|
| E-5 | Start a server: `cargo run --release -p townsmith-server -- --listen 47015`. | The server binds and prints its startup lines; no client is required yet. |
| E-6 | Launch the client: main menu → **Multiplayer**, or `GODOT=/path/to/godot` then `"$GODOT" --path godot res://mp_world_client.tscn -- --port 47015`. | The HUD connects, shows tick/population/balance, road/building counts, the world checksum, and the authoritative time state (`RUNNING`/`PAUSED`). |
| E-7 | Inspect the time state; if the server is paused, confirm the HUD says `PAUSED` and the status panel agrees. | HUD and server agree; the client adds no optimistic pause lie. |
| E-8 | Run `cargo run --release -p townsmith-server -- --vote-smoke`. | Terminal prints `SERVER_TIME_VOTE sessions=7 votes=3 passed=1 failed=1 cancelled=1 paused=false checksum=<hex> status=ok`; the vote path works without the UI. |
| E-9 | Run `./scripts/smoke_ban_expiry.sh`. | The offline ban CLI adds an expiring identity ban, a permanent identity ban, and a normalized IP ban; `--ban-list` prints both kinds with `expires=<unix\|never>`, and the script ends with `BAN_EXPIRY status=ok identity=1 ip=1 expired=1 permanent=1`. No listener or accounts file is needed. |
| E-10 | Run `./scripts/smoke_served_bans.sh`. | The served path runs over real loopback TCP: a non-admin `ban_ip` is denied, an Admin `ban_ip` normalizes and persists the address, the live victim is evicted, a reconnect is refused, `list_bans` shows the IP record, and `unban_ip` lets the account back in. It ends with `SERVED_BANS status=ok admin=1 ip=1 evict=1 reject=1 list=1 unban=1 deny=1`; only a temporary ban file is written. |
| E-11 | Run `./scripts/smoke_cidr_bans.sh`. | The offline CLI adds IPv4 and IPv6 CIDR ranges; `--ban-list` shows ranges as `BAN_CIDR` distinct from exact-host `BAN_IP`, expired ranges are pruned, malformed prefixes exit 2 with `ban.cidr_invalid`, and exact/range removal stays independent. The script ends with `CIDR_BANS status=ok v4=1 v6=1 boundary=1 expired=1 malformed=1 precedence=1`. No listener or accounts file is needed. |

> [!warning] The vote UI is not wired into the shipped client
> The 3D client displays authoritative pause state and can host a developer time-vote panel in a smoke, but it sends no vote command. The same client is a short-lived deterministic exchange and does not mount the HUD time cluster. The cluster's `MODE_SERVER` contract — read-only unless `time.control`, vote affordance only when the host reports one is possible, and admin signal → existing `time_control` command — is covered by `TIME_CONTROLS` and the protocol/vote harnesses. Wiring the cluster into a long-lived multiplayer gameplay client remains a known scope gap, not an E-route blocker.

**Pass / Fail / Notes:**

| Pass | Fail | Notes |
|---|---|---|
|  |  |  |

### Route F — UI and accessibility: EN/DE, keyboard-only, focus, controls help, pause menu

**Timebox:** 10 minutes. **Start:** main menu, then a world session.

| # | Do this | Expected result |
|---|---|---|
| F-1 | From launch, use only the keyboard: Up/Down, Enter, Esc. | A visible focus ring moves between every menu item; Enter activates; Esc closes Settings or returns focus to New City. No action requires a mouse. |
| F-2 | Open **Settings**, change volume, mute, and window mode, then Cancel; repeat and close with **Save**. | Volume/mute preview live; window mode switches between windowed/fullscreen/borderless; Cancel restores all three; Save persists to `user://settings.cfg`. Focus never disappears. |
| F-2b | From launch, before any city is loaded, open **Settings** with the keyboard (Up/Down to the row, Enter). Change volume, window mode, and language; then Cancel. Repeat and **Save**, then relaunch with `-- --profile work` and reopen Settings. | The same panel the pause menu points at opens with no world behind it; display/audio/language/accessibility rows preview live and the menu labels switch language without a restart; **Autosave** is visible but disabled with the explanation that it applies while a city is open; Cancel restores every pre-open value and returns focus to the Settings button; Save writes only the active profile (`user://profiles/work/settings.cfg` for the named run). Headless evidence: `MENU_SETTINGS status=ok checks=<n> open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1` (`scripts/smoke_menu_settings.sh`). |
| F-3 | Enter a world, press `?` (Shift+/) or `F12`. | The controls overlay opens, traps focus, lists Movement/Build/Simulation/System rows, and ignores world input. Esc closes it. It does **not** pause the tree. |
| F-3b | On a New City, press `F11` (or pad **Back**), then Tab/D-pad to **Skip guide**; repeat with a screen reader and with Reduced motion On. | Focus enters the card without pausing; each of the five rows is announced with its step, state, and exact control; the reveal is instant under Reduced motion; Esc/B leaves focus. |
| F-3c | Enter a world, press `Esc`, move to **Controls**, and press Enter/A. Rebind Build to `B` in **Settings → Rebind actions**, then reopen the pause reference. | The read-only list shows Camera, Build, Time, and UI groups with the current keyboard keys from `input_bindings.gd`; Build now reads `B`. With a pad connected a Gamepad column shows `Left stick`, `A`, `X`, and the time hints. Up/Down, Page Up/Page Down, Home/End, the mouse wheel, and the D-pad scroll and clamp at both ends. Esc/B closes and returns focus to the Controls row without resuming the city; with **Reduced motion** On the panel appears instantly. Headless evidence: `CONTROLS_OVERLAY status=ok checks=<n> actions=16 rebind=1 groups=4 pad=1 scroll=1 focus=1` (`scripts/smoke_controls_overlay.sh`). |
| F-3b | In a world, press `F3`; wait a second for the sampling window; press `F3` again; then restart with the overlay left on and off. | A compact top-left overlay toggles. It shows FPS and 1 s frame avg/max, process RSS in MB, draw calls, chunks, and simulated day/tick; agents appear as a value only while the F4 movement layer is drawing citizens, otherwise `—`. It refreshes at most four times a second, never takes the mouse or focus, and does not appear on a fresh profile. A left-on overlay returns after restart; `--perf-hud` forces it on for one run. `./scripts/smoke_perf_hud.sh` prints `PERF_HUD status=ok checks=<n> toggle=1 persist=1 throttle=1 noninteractive=1 bench=1`. |
| F-4y | In a world, hide one HUD element (for example leave the F1 dashboard closed and the F3 overlay off), press `P`, orbit/pan/zoom, try to place or enter Architect, press `F12`, then press `P` again. Repeat once with a gamepad **L3**. | Every HUD/overlay layer disappears (build strip, clock/status panel, toasts, objective card, dashboard/citizen panels, performance HUD if it was on, ghost/selection/outline) and a `Photo mode · P to exit` hint shows for 3 s, then fades; the simulation clock stops and no construction day/tick advances while it is frozen. The camera still moves, but placing, clearing, Architect, roads, lots, bulldoze, and pad build actions are refused. `F12` writes `user://screenshots/<city>-<day>-<tick>.png` with nonzero bytes and a toast names the file; outside photo mode `F12` still opens controls help. `P`/`Esc`/pad **L3** exits and restores the exact prior visibility (including the hidden HUD), the perf-HUD preference, and the prior 1x/2x/4x rate without auto-resuming; the screen reader announces entry and exit once each. Headless evidence: `PHOTO_MODE status=ok checks=<n> hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1` (`./scripts/smoke_photo_mode.sh`). |
| F-4c | In **Settings**, move the sensitivity slider and toggle Invert Y, then Cancel; repeat and Save. | Look speed previews live, Cancel restores both values, Save persists them, and a restart keeps the saved feel. |
| F-4g | Press `Esc` in a world and set the pause-menu **Autosave** row from 30 seconds to 5 minutes, then to Off; Save (or leave) and reload. Confirm the main-menu **Settings** row is visible but disabled with the pause-menu explanation. | The saved choice survives restart; a world with Off writes no periodic autosave while manual saves still work; the pause-menu change reaches the running world immediately without an immediate save, and the HUD indicator does not fire early. |
| F-4a | In **Settings**, turn **Reduced motion** On, open a settlement and start a campaign intro, then Cancel and repeat with Save. | Camera and intro move to the final pose without easing; Cancel restores Off; Save keeps it after restart. |
| F-4i | In **Settings → Crash reports**, cycle Off / Ask / Always, Save, restart, and confirm the choice stuck. Then run `TOWNSMITH_SETTINGS="$HOME/.local/share/godot/app_userdata/Townsmith Phase 0/settings.cfg" ./scripts/crash_report.sh --out /tmp/townsmith-crash-check -- --menu-smoke` with **Off** saved. | The setting persists; with **Off** the wrapper writes no `/tmp/townsmith-crash-check` log or report and prints `CRASH_CONSENT skipped=1 reason=off`; Ask/Always capture locally and nothing is uploaded. |
| F-4b | With **Reduced motion** On, press Esc, open **Save As…** and close it, open **Restart City** and close it, open **Main Menu** and close it, then replay the objectives with `Shift+K` twice; repeat with the setting Off. | On: the pause menu, Save As dialog, restart dialog, Main Menu confirmation, and objective panel appear instantly with no fade or slide, and focus is on Resume/Cancel immediately. Off: the same surfaces use a short (<150 ms) transition that never blocks input. Cancelling mid-transition never leaves a control half-faded. |
| F-4d | Set display scaling to **150%** and a long-text locale (or the pseudo-locale build), then open **Settings**. | Every row and its control stay inside the panel, labels wrap rather than clip, and the Save/Cancel buttons stay reachable by scrolling. |
| F-4e | Drop a language pack into `user://languages/fr.json`, restart, and pick it under **Settings → Language**. Run `./scripts/smoke_pack_discovery.sh` for the headless equivalent. | The pack is active on the first frame without opening a directory picker (the script prints `PACK_DISCOVERY status=ok startup=1 idempotent=1 fallback=1 removed=1`), appears after EN/DE, applies immediately, keeps English for keys it omits, is not duplicated by a reload, and is still selected after a restart; removing the file and restarting falls back to English, and a malformed file is ignored rather than crashing. |
| F-4j | With **Reduced motion** On, press Esc, open **Save As…** and close it, open **Restart City** and close it, open **Main Menu** and close it, then replay the objectives with `Shift+K` twice; repeat with the setting Off. | On: the pause menu, Save As dialog, restart dialog, Main Menu confirmation, and objective panel appear instantly with no fade or slide, and focus is on Resume/Cancel immediately. Off: the same surfaces use a short (<150 ms) transition that never blocks input. Cancelling mid-transition never leaves a control half-faded. |
| F-4k | Play until a few toasts fire (for example a completed objective or the first residents), then press Esc and choose **Notifications**. Scroll the list with Up/Down or the D-pad, press **Clear all**, close with Esc/B, then reopen the panel; repeat with **Reduced motion** On, then load a city and start a New City. | Every toast appears newest first with severity, message, and age (`just now`, `2 min ago`, `day 4 · 09:12`); an identical toast inside the same simulated second shows one row with a count; the list holds at most 50 rows; Clear all empties it and disables itself; Esc/B returns focus to the Notifications row and the history survives open/close; opening the panel does not change the pause state; with Reduced motion On the panel appears instantly; loading a city or starting New City starts an empty history. Headless evidence: `TOAST_CENTER status=ok checks=67 history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1`. |
| F-4k2 | Complete the guided construction site so the `Press I to add: …` message fires (or save a camera view), and also fire an objective or first-resident toast. Press Esc, open **Notifications**, and activate the anchored row with Enter/A and by clicking it; repeat for the row without an anchor, with **Reduced motion** On, and after loading a save. | Only the anchored row shows `· Look`; activating it closes the panel, unpauses, returns focus to the build strip, and eases the camera onto the site's recorded cell (a view-saved row returns to its saved target). A row without a world anchor has no action and activating it leaves the panel, pause state, and camera untouched. With Reduced motion On the fly-to snaps with no Tween. Headless evidence: `TOAST_FOCUS status=ok checks=63 target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1`. |
| F-4h | Set display scaling to **150%** and a long-text locale (or the pseudo-locale build), then open **Settings**. | Every row and its control stay inside the panel, labels wrap rather than clip, and the Save/Cancel buttons stay reachable by scrolling. |
| F-4l | Drop a language pack into `user://languages/fr.json`, restart, and pick it under **Settings → Language**. Run `./scripts/smoke_pack_discovery.sh` for the headless equivalent. | The pack is active on the first frame without opening a directory picker (the script prints `PACK_DISCOVERY status=ok startup=1 idempotent=1 fallback=1 removed=1`), appears after EN/DE, applies immediately, keeps English for keys it omits, is not duplicated by a reload, and is still selected after a restart; removing the file and restarting falls back to English, and a malformed file is ignored rather than crashing. |
| F-4x | In **Settings → Screen reader announcements**, cycle Off / Polite / Assertive with Save and restart. With a platform screen reader running, fire several toasts in a row (objective completion, a warning, and an error). | Polite reads informational/completion lines politely and errors assertively; Assertive reads every line assertively; Off announces nothing and clears the queue; a rapid burst is read in order without interruption or loss; an identical line repeated inside 2 s is read once; the Notifications panel opening does not repeat the live line. The setting persists per profile and defaults to Polite. Headless evidence: `TOAST_A11Y status=ok checks=55 polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1`. |
| F-4y | In **Settings → Notification categories**, set Construction to **Off**, Economy to **Banner**, Citizens to **Banner + history**, Multiplayer to **Off**, and System/errors to **Off**. Fire one toast of each kind (a completed build, tax income, a move-in, a chat line, and a blocked build or other error), then press Esc and open **Notifications**; repeat with Save and a restart. | Construction and chat show no banner and no row; Economy shows a banner but no row; Citizens shows both; System/errors shows no banner but the error is still listed, because errors always keep history even when banners are off. Cancel restores the opening values, Reset returns to Banner + history, and Save keeps the choices per profile after a restart; a hand-edited unknown value falls back to the default. Headless evidence: `TOAST_PREFS status=ok checks=83 banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1`. |
| F-4y2 | Press `Esc`, focus **Report a problem** with the keyboard or D-pad, and activate it. Read the **Will include** line, toggle the screenshot and (with **Ask**) the save/logs row, then choose **Write bundle**. Open the revealed folder. Repeat with **Crash reports** set to Off and to Always, and once with an unsaved city. | The dialog names exactly what will be written before anything lands: `manifest.json`, the optional `screenshot.png`, and — only when consent allows — `save.json` plus the redacted `log.txt` (or the too-large/unsaved note). Off still writes a manual bundle but never the save or logs; Ask prompts once per bundle and starts unchecked; Always includes both. After a successful write the pause status reveals the absolute `user://reports/<timestamp>/` path; nothing is uploaded. Every file stays under 64 MiB (a larger save is noted and skipped) and contains no tokens, credentials, or absolute home paths. Headless evidence: `BUG_BUNDLE status=ok checks=118 write=1 manifest=1 redact=1 consent=1 bounds=1 pad=1 stable=1` (`scripts/smoke_bug_bundle.sh`); consent background in [[107 - Privacy and Crash Consent]] §8. |
| F-4m | Run `./scripts/smoke_rtl_layout.sh`; then drop a pack with `"direction": "rtl"` (for example `ar`) into `user://languages/` and select it. | The smoke prints `RTL_LAYOUT status=ok checks=85 dir=1 mirror=1 fallback=1 pseudo=1`. The menu and its Settings/slot overlays mirror, the covered rows do not clip at 100% or 150%, and the pack direction wins over the built-in table. World HUD and editor surfaces remain LTR in this slice. |
| F-4z | Run `./scripts/smoke_pack_fonts.sh`; then drop a pack with `"font": "res://tests/fonts/pack_test_body.ttf"` (or your own `res://` FontFile), restart, and select it. Repeat with `"fonts": {"body": ..., "display": ...}` and with an invalid `res://` path. | The smoke prints `PACK_FONTS status=ok checks=60 apply=1 fallback=1 invalid=1 rtl=1 default=1`. The pack font reaches the menu title (display role), menu controls, world HUD, and editor; a glyph missing from the pack font renders from the default font; an invalid path warns, reports `font_valid: false`, and keeps the default; an RTL pack still mirrors with numeric runs LTR; a no-font pack looks exactly as before. |
| F-4n | In multiplayer chat, type `/ignore <player>` and send a message from that player; then `/unignore <player>`. | The ignored player's lines disappear from the transcript and a `Ignored: 1` indicator appears; nothing is sent to the server; `/unignore` restores the lines. |
| F-4f | In **Settings**, cycle **Color mode** through High contrast and one colorblind mode, then Cancel; repeat and Save, and restart. | Accent, warning, and selection colors change immediately and stay distinguishable; Cancel restores Off; Save keeps the mode after restart. |
| F-4o | Run `./scripts/smoke_contrast_audit.sh`, then visually scan the main menu, Settings, pause menu, HUD, and editor in each colour mode. | `CONTRAST_AUDIT status=ok modes=5 rows=25 min=5.43 fails=0 large=4`; no audited text looks dim or washes into its panel on the target display. |
| F-4p | In **Settings**, switch **Movement keys** between WASD and Arrow keys, then Cancel; repeat and Save, restart, and move the camera. | Preview applies immediately; Cancel restores; Save persists across restart; both editor and world cameras use the chosen keys. |
| F-4q | In **Settings → Rebind actions**, open the list and rebind **Build** to `B`, **Rotate** to `T`, **Delete** to `Y`, and **Snap** to `H`; try to bind **Build** to `T`, then press Esc during a capture, then **Reset actions**. Save, restart, and use the new keys in the editor and world. | Each row shows its current key and captures one key; a duplicate is rejected with a visible message; Esc restores the previous key; **Reset actions** restores the defaults; Cancel restores the opening keys; Save persists across restart; the editor places/removes/snaps with the new keys and the world rotates/clears with them. |
| F-4q2 | Run `./scripts/smoke_keybind_conflicts.sh`. Then hand-edit the active profile's `input_bindings.cfg` to `movement_scheme="arrows"` and `build=4194320` (`KEY_UP`), restart, and open **Settings**. Try to rebind **Build** to `R`, then use the **Keybind conflicts** row. | The smoke prints `KEYBIND_CONFLICTS status=ok checks=107 detect=1 refuse=1 list=1 reset=1 context=1 pad=1 boot=1`. In the menu, a menu-only `Enter` and the world/editor `Enter` are not reported, the saved Build/Forward collision appears as **Keybind conflicts (1)** with “Forward conflicts with Build”, the **Reset Build** button restores Build to `Enter` and hides the row, and rebinding Build to `R` is refused with “That key is already used for another action (Rotate).” while capture stays active. The headless boot line is either `KEYBIND_CONFLICTS status=ok conflicts=0` or `status=warn conflicts=N`, and never blocks the menu. |
| F-4r | In a world, move the camera and press `Ctrl+1`; move somewhere else and press `Shift+1`. Repeat for slots 2–4, overwrite one slot, then save, restart, and load the same slot. With a gamepad, focus a HUD button and hold `RB` + a D-pad direction; repeat with **Reduced motion** On. | Every store shows `View N saved` with no overwrite prompt; recall eases over ~250 ms and never jumps to the target in one frame; an empty slot does nothing; values survive restart and belong to the save slot; Reduced motion snaps instantly; the pad recalls while focus is outside the camera. Headless evidence: `CAMERA_PRESETS status=ok checks=94 save=1 recall=1 empty=1 persist=1 pad=1 instant=1`. |
| F-4s | Run `./scripts/rollback_check.sh --save <world.json>` against a live save, then corrupt a copy and rerun. | Healthy: `current=ok`; corrupted: `current=invalid` with the newest verified backup named; exit 1. |
| F-4t | Run `townsmith-server --version` and `./scripts/package_build.sh --dry-run /tmp/pkg`; compare `version`/`commit` with `./scripts/version.sh`. | All three agree; `dirty=1` on a modified tree; `version.json` sits in both `linux/` and `windows/`. |
| F-4u | In **Settings**, change several values, press **Reset defaults**, then Cancel; repeat and Save. | The preview returns to defaults, Save persists them, Cancel restores the opening values, and the reset is not persisted on its own. |
| F-4 | Press `Esc` for the pause menu and move through every row with the arrow keys (Tab where the control supports it), including the audio slider and mute. | Focus cycles in a predictable order, wraps at the ends, and the ring is always visible. Left/Right adjusts volume; Enter toggles mute; Esc resumes. |
| F-4v | In Settings, cycle **UI scale** 100 → 125 → 150%, then Cancel; repeat and Save. | The window content scales live, Cancel restores the opening scale, Save persists it across a relaunch. |
| F-4w | Launch a world with a configured pack root (`-- --resource-packs res://tests/resource_packs/hot_reload/base`) or put `[packs] dir=...` in `user://packs.cfg`. Press Esc → **Reload content packs** once with unsaved edits, then again. Change a `voxel/tiles` colour and a `user://languages/*.json` string, reload, then break the pack JSON, the tile path, and the pack font and reload after each. | The first press only warns that unsaved changes are not saved; the second reloads. A tile edit changes the visible voxel surface without duplicating chunks, a string edit updates the HUD without a restart, and the world's simulated clock does not move. A malformed manifest, missing tile document, or bad font shows one toast and a reasons list and leaves the previous tiles and strings active; swapping the pack id is refused with the existing identity code. Headless evidence: `PACK_HOT_RELOAD status=ok checks=<n> tiles=1 strings=1 atomic=1 identity=1 remesh=1 noclockskip=1` (`scripts/smoke_pack_hot_reload.sh`). |
| F-4w | Launch with `-- --profile work`, change volume, Save, and restart the same way. Then launch without the flag. | The named run writes only `user://profiles/work/settings.cfg` (and the matching bindings/editor prefs on save); the default run still reads the legacy `user://settings.cfg` and is unchanged. `--profile ../evil` falls back to `default`. |
| F-5 | In the editor, press `?`/`F12`. | The editor help overlay opens (18 verified rows), blocks editing, freezes the camera without pausing the tree, and closes on Esc. |
| F-6 | Switch to German in the editor with `L`. For the menu/world, relaunch with the OS locale set to German (on Linux, `LANG=de_DE.UTF-8 ./run.sh` is the usual way). | All player-facing text is German, not mixed EN/DE; no label is clipped or overlapping; numbers use German separators (for example `1.234,5`). |
| F-7 | Check the objective panel, toasts, autosave indicator, dashboard, citizen panel, pause menu, and controls help in both locales. | Every surface is translated; fallback is English only for a genuinely missing key; no raw `base.ui.*` key or `!key!` appears. |
| F-7b | In a world with at least one road and one completed home/workplace pair, press `F7`, then `Shift+F7` until the legend reads **Congestion** (or tap pad **LB**, then **RB**). Move the camera, wait for a refresh, then hide and reopen the overlay. | The overlay keeps the existing ramp and reports the real road graph's edge load/capacity as per-road cells, with the active metric, `Low → High` legend, and peak percentage in the HUD. With no road store it shows `District heatmap unavailable: no_roads`; a road with no assigned workers shows the localized empty line; no value or peak is invented when the report is empty. `Shift+F7` cycles Population → Jobs → Happiness → Congestion; hiding and reopening keeps Congestion selected; EN and DE name the metric (Congestion/Stau). Headless evidence: `TRAFFIC_OVERLAY status=ok checks=<n> metric=1 peak=1 empty=1 unavailable=1 legend=1 pad=1` (`./scripts/smoke_traffic_overlay.sh`). |
| F-8 | Resize the window or play at a different resolution (optional), and test at 150% UI scale on a small window. | HUD/panel text remains readable and inside the viewport; the Settings overlay scrolls and every row remains reachable; focus ring remains visible. |
| F-9 | With a gamepad only, from launch: D-pad to **New City**, A; in the world press Y, D-pad to a saved blueprint, A; move with the left stick, X to rotate, A to place; Start, D-pad Down to **Save Now**, A; B to resume. | Every step advances with the pad alone, a visible focused Control exists after each transition (menu button, library row, build strip, pause row), the save file is written, and no key press is required. Headless evidence: `GAMEPAD_PLAYTHROUGH status=ok steps=7 menu=1 library=1 place=1 rotate=1 build=1 save=1 focus=1`. |
| F-10 | Run `./scripts/check_locale.sh`, `GODOT=/path/to/godot ./scripts/smoke_locale.sh`, and `GODOT=/path/to/godot ./scripts/smoke_layout_150.sh`. Then switch to German and open the objective guide, Controls → camera presets, the F1 demand panel, Notifications + Settings → notification categories, the time cluster, bulldoze, a road run, the save picker thumbnails, Settings, Settings → Keybind conflicts, and a pack-font language. | `LOCALE_CHECK editor=335 world=1196 content=34 missing_de=0 status=ok`, `LOCALE_SMOKE en=ok de=ok keys=335 status=ok`, `LAYOUT_150_SMOKE status=ok`, and `MAIN_MENU … status=ok`. Every surface is German (no EN fallback, no raw key, no formal `Sie`), terminology matches the docs/16 glossary (Bauplan, Stadtteil, Staatskasse, Abriss, Automatisch speichern), placeholders still interpolate, and no label clips at 150%. |

> [!note] Screen-reader semantics are headless contracts
> The project asserts accessibility names/descriptions in `MAIN_MENU_A11Y`, `CAMPAIGN_PANEL_A11Y`, `CONTROLS_HELP`, `BLUEPRINT_EDITOR_A11Y`, and related smokes. A manual tester can check **visible focus and keyboard reachability**; full screen-reader output needs a platform screen reader and is a separate pass. Do not mark F as failed only because you did not run a screen reader.

**Pass / Fail / Notes:**

| Pass | Fail | Notes |
|---|---|---|
|  |  |  |

### Route G — Blueprint library round-trip and browser

**Timebox:** 10 minutes. **Start:** `./run.sh editor`.

| # | Do this | Expected result |
|---|---|---|
| G-1 | Build a small shape, set a name/author/tag, tick **Add to library**, and press `F5`. | The save dialog writes a `.tsbp`; the status line confirms the save and library insert; a thumbnail is written for the package hash. |
| G-2 | Save the identical volume again with **Add to library** still ticked. | The library reports the package already exists (`inserted=false`); the file count does not grow and the existing entry is not rewritten with a new identity. |
| G-3 | Close the editor and open the browser: `GODOT=/path/to/godot "$GODOT" --path godot res://blueprint_browser.tscn`. | The browser opens read-only. The default root is `user://blueprints/library`; the summary shows package count/bytes/checksum and the list shows name, short hash, bytes, and footprint. |
| G-4 | Select the saved package and inspect the details. | The details pane matches the package (id, full hash, size, bounds); it shows `Dependencies: none`; Refresh re-scans; Back/Esc closes; changing to a missing or relative root shows an explicit error, not an empty list. |
| G-7 | Press `G` (or the **Gallery** button) with several packages present, then switch the **Sort** selector (including **Dependencies**). | The same packages appear as thumbnail cards in the current sort order, resolved before unresolved in the dependency order; packages without a preview show the explicit no-preview tile; selecting a card updates the details pane; pressing `G` again returns to the list with the selection intact. |
| G-10 | Press **Shift+G**, set the step to 50 cm, and aim at a spot that is not on the step; press **Shift+G** again. | The snap toggle shows in the palette column; the ghost and crosshair land on 50 cm multiples; turning snap off restores the raw cell; the choice survives a restart. |
| G-9 | In the editor **Library** popup, select a package and press **Export**; press it again. | The first press writes the `.tsbp` and its thumbnail to the export folder; the second asks before replacing. Cancel keeps the old bytes; Replace overwrites. The library and volume are unchanged. |
| G-11 | Start the editor on a fresh profile; dismiss the objective card; restart; then reopen it from Help. | Three rows show **Place a blueprint / Build it / Move a resident in**; rows tick as those actions happen; Dismiss hides the card and a restart does not show it; Help → Show objectives reopens it. |
| G-12 | Run `GODOT=/path/to/godot "$GODOT" --path godot res://mod_manager.tscn -- --mods-dir content/mods`, toggle one pack off, press **Save selection**, close, and reopen the panel. | The row's checkbox and the state line show the disabled pack; the applied count drops by one; the reopened panel restores the same choice from `user://mods.cfg`; **Reset to all** re-enables both and rewrites the file. An unknown id in the file appears as a warning line, not a crash. A world saved with the disabled pack is refused through the content-mismatch screen, and the footer still says the server is authoritative in multiplayer. |
| G-12b | Run `./scripts/smoke_mod_requires.sh`, then open the manager with the requires fixture (`godot/tests/mod_manager/packs_requires.json`) and enable `charlie:app`. | The smoke prints `MOD_REQUIRES status=ok checks=53 closure=1 missing=1 version=1 cycle=1 disable=1 identity=1`. The panel auto-checks `alpha:core` and `bravo:lib`, writes all three to `mods.cfg`, names the missing/version/cycle dependency in the error list for the bad fixtures, and shows `base` as a no-op. Disabling `bravo:lib` asks first and names `charlie:app`; Cancel keeps both, confirm disables both and leaves `alpha:core`. A world saved with only `charlie:app` is refused with `content_pack_mismatch` and the extra packs listed. |
| G-13 | Start the editor on a fresh profile; dismiss the objective card; restart; then reopen it from Help. Complete a row, toggle Minimise, and try Help → Reset objectives. | Three rows show **Place a blueprint / Build it / Move a resident in**; rows tick as those actions happen and a completed row stays ticked after restart; Dismiss hides the card and a restart does not show it; the Minimise/Expand choice survives too; Help → Show objectives reopens it; Help → Reset objectives asks first only when a step was completed, then clears the state and shows the fresh card again. A new profile or New City shows first-run again. |
| G-8 | In the editor library popup, hold Shift and click two rows (or Ctrl+A), then press Delete. | The button reads `Delete (2)`, the confirmation names the count, and confirming removes exactly those two while the rest stay. Esc once clears the marks; Esc again closes the popup. |
| G-4c | In the editor **Library** popup, look for a row with a `[deps]` suffix and select it. | The package is not loaded; the status names only the declared ids that are missing locally and says it cannot be placed yet. The current volume is unchanged. |
| G-4b | Add a package that declares mod dependencies to the browser root (the smoke fixture writes one present and one missing id). | The row still appears, with a `[deps]` suffix; details list each declared id with a `present` or `missing` marker and no `Unresolved` summary line. It is not placed by the placement UI. |
| G-4d | In the browser, compare a package that declares an id present in the library index with one that declares an unknown id, then open the editor **Library** popup. | The browser marks the first `present` and the second `missing` in declared order; the editor refusal names only the unknown id. Dependency activation itself is still deferred. |
| G-4e | In the browser, select the `[deps]` package and read the **Preview activation** section, then select a plain package. | The declaring package lists each blocker as a human line (missing dependency) plus the definitions it would add; the plain package says it is ready to activate. The browser stays read-only: activation happens only on the authoritative server when a package is placed. |
| G-4f | With a server library that stores both a dependency package and a package declaring it, place the declaring package; save, restart, then remove the dependency package from the library and restart again. | The placement succeeds and activates the dependency first; the save contains an `activation` set and reloads with the same checksum; the second restart fails closed with `activate.missing` naming the removed id, and no placement was charged. A dependency-free world omits the field. |
| G-5 | With the browser open, use only the keyboard: Up/Down, Home/End, Tab between filter and list, Esc twice. | Selection wraps and jumps; Tab moves focus; the first Esc clears a non-empty filter and the second leaves the browser. Enter does not modify anything. |
| G-6 | Point the editor at an unwritable library root (`--library-root /proc/townsmith-none`), save with **Add to library**. | The editor warns about the library/thumbnail failure but the `.tsbp` file save still succeeds. This is expected, not a blocker. |

> [!note] The browser is deliberately not in the main menu yet
> The browser also opens from the main menu **Blueprints** entry. The standalone command above remains available; both paths read the same read-only library.

**Pass / Fail / Notes:**

| Pass | Fail | Notes |
|---|---|---|
|  |  |  |

## 5. Bug report template

Use one block per defect. Put the route step in the title so duplicates are obvious.

> [!bug] Title format
> `[M0][Route B-4] Materials do not decrease when a second site starts`

```markdown
### [M0][Route <step>] <one-line symptom>

- **Build commit:** `<git rev-parse --short HEAD>`
- **Route / step:** e.g. `B-4`
- **Severity:** blocker / major / minor
- **Environment:** OS, Godot version, GPU, locale (EN/DE), debug/release
- **Expected:**
- **Actual:**
- **Exact repro:**
  1.
  2.
  3.
- **Frequency:** always / intermittent (n of m) / once
- **Evidence:**
  - Terminal log: `godot.log` or the captured launch output
  - Screenshot / short GIF:
  - Session JSON + markdown: `playtest_sessions/.../playtest_session.json` / `.md`
  - Save slot zip: `slots/` folder (if the defect involves persistence)
- **Suspected cause:** (optional, one sentence)
- **One-line fix candidate:** (optional, one sentence)
- **Notes / workaround:**
```

### Severity guide

| Severity | Use when | Examples |
|---|---|---|
| **Blocker** | The route cannot continue, the game crashes, or work is lost/corrupted. | New City never leaves the menu; a save silently loses placements; the editor cannot save or load; a hard crash on pause. |
| **Major** | The route continues but the player misunderstands a system, loses progress with a workaround, or a core expectation is false. | Construction never completes; move-in never happens; rename deletes the save; the objective panel reports a completed step that is not complete. |
| **Minor** | Friction, wording, layout, or polish; the loop still works. | A tooltip overflows, a toast lingers too long, a focus ring is hard to see, a German string is awkward but correct. |

> [!tip] What to attach
> Attach the **full** terminal log from launch to failure (not a screenshot of the last line), one screenshot or short GIF, the session JSON when you used a capture wrapper, and the `slots/` folder when saves are involved. Include the commit and the exact in-game clock/step. A report with a save and a log is worth ten reports without them.

**Do not attach:** generated build output, `godot/.godot/` caches, secrets, or personal data. Playtest recordings stay local unless the team asks for them.

## 6. Known gaps / not yet testable

| Area | Status in this build | What to do |
|---|---|---|
| **Textures / atlas** | Surfaces use a procedural per-material texture array (16×16 tiles built in code from the palette) plus a triplanar grain/mortar shader. There is no authored art. | Do not report flat/procedural surfaces as missing art. Report a broken shader only if `EDITOR_SURFACE` or `VOXEL_TEXTURE_ARRAY` fails, or surfaces render magenta/untextured. |
| **Thumbnail repair** | Slot previews now have a focusable **Repair previews** action that regenerates missing or corrupt PNGs from the save facts and keeps the old corrupt bytes as `.corrupt`. Blueprint library previews keep their existing editor repair action. | Report a preview that stays missing after Repair, a valid PNG whose bytes changed, or a save that was modified by the repair. |

| **Textures / atlas** | Surfaces use a procedural per-material texture array (16×16 tiles built in code from the palette) plus a triplanar grain/mortar shader. There is no authored art. A resource pack may replace a palette tile with a data-only `voxel/tiles` document. | Do not report flat/procedural surfaces as missing art. Report a broken shader only if `EDITOR_SURFACE`, `VOXEL_TEXTURE_ARRAY`, or `RP_TILES` fails, or surfaces render magenta/untextured. |
| **Thumbnail repair** | Thumbnails are written on save and shown by the browser; a save whose thumbnail failed has no repair/regenerate action, only the explicit missing state. | Report a wrong/blank thumbnail, not the absent repair button. |
| **Async save** | The world autosave is synchronous; a ten-save probe records a ~20 ms median hitch (`AUTOSAVE_HITCH`). The profile shows serialization is 0.3–0.4 ms and the durable write 19–45 ms; the thread split is still open. | Expect a one-frame hitch every ~30 s. Report a freeze over ~1 s, a failed write, or a lost save — not the expected ~20 ms. |
| **Recorded human playtest** | Still the only open M0 acceptance item. This checklist is how to produce that evidence. | Complete one 30–45 minute New City session, capture it, and attach the JSON/markdown/log. |
| **Multiplayer** | The menu client is a debug path. A server is required; there is no account UI, matchmaking, or in-client vote command. | Start `townsmith-server --listen 47015` first. Use the server harness for votes and the HUD for authoritative pause state. Do not report missing matchmaking as an M0 bug. |
| **1M / render gate** | Not covered by M0. No 1M city, no 3060-class render evidence from this route. | Use [[68 - Metropolis Gate]] and the benchmark suite separately. |
| **Editor scope** | 160 × 96 × 160 voxel volume, no terrain editing, no rotate tool, undo is a 500-batch stack (the visible history panel is read-only). | Report only behavior that contradicts the shipped controls in [[98 - Blueprint Editor Guide]] / [[99 - Editor Roadmap]], except where this checklist says the build is newer. |

> [!question] When in doubt
> If a behavior is not listed here and not covered by an accepted decision in [[10 - Decisions]], report it as an observation first. Non-blocking questions belong in [[09 - Open Questions]]; do not silently broaden M0 scope.

## 7. Related docs

- [[94 - Vertical Slice M0]] — the M0 contract, loops, slices, and status.
- [[97 - M0 Release Note]] — what ships, how to run it, verification markers, known gaps.
- [[98 - Blueprint Editor Guide]] — verified editor controls, materials, brushes, limits, troubleshooting.
- [[99 - Editor Roadmap]] — shipped editor inventory, exact markers, honest gaps, next ten.
- [[66 - Playtest Kit]] — 30-minute route, observer checklist, ratings, Q-101 capture.
- [[75 - Save Load Stress]] — save/load stress harness and atomic write behavior.
- [[86 - Front End Shell]] — menu, scene map, settings, slot picker.
- [[16 - Localization]] — EN/DE policy, key-based strings, per-player locale.
- [[45 - Construction Sites]] — phases, crews, materials, stalls.
- [[64 - Construction Trades]] — trade crews and inspections.
- [[50 - Households and Needs]] / [[51 - Jobs and Wages]] — move-in, needs, employment, income.
- [[53 - Treasury and Taxes]] — treasury, taxes, construction billing.
- [[05 - Multiplayer]] — authoritative time, votes, roles, and the server path.
- [[10 - Decisions]] — D-021 time control, D-023 construction, D-026 authoring, D-032 placement.
