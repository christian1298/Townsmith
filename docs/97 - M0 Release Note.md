---
title: M0 Release Note
project: Townsmith
status: active
updated: 2026-12-26
tags: [release, m0, vertical-slice]
---

# 97 — M0 Release Note

> [!summary]
> M0 is the first playable Townsmith session: **First Settlement**. It runs from the main menu, guides five objectives over a curated starter kit, and ends with ten residents and free-play unlocked. This note records what is in it, how to run it, and what is deliberately missing.

## 1. Run it

```bash
cd /media/Y/repos/Townsmith
./run.sh                 # builds the extension if needed, then the main menu
./run.sh editor          # straight into the blueprint editor
```

`GODOT=/path/to/godot ./run.sh` works when Godot is not on `PATH`.

On this workstation the display needs the session's Wayland socket:

```bash
XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1 \
  /home/chris/.local/bin/godot --path godot
```

Start at **New City**. **Resume City** appears only when a valid save exists.

## 2. What M0 contains

- A fixed-seed 1 km region with streamed terrain and a founding-site marker.
- A curated starter kit: workshop, cottage, school (availability by age), with the workshop selected.
- Five derived tutorial objectives: lumber camp, farm, well, house, school.
- Building placement, phased construction, roads, treasury/loans, population, jobs, and needs from the existing core.
- An objective panel with a polite screen-reader live region and founded state.
- Toasts for objective completion, first residents, and settlement founded.
- A one-shot opening camera fly-in on a fresh city; free-play hint after completion.
- Esc pause menu: Resume, Save Now, Main Menu, Quit, master volume, mute.
- One autosaving slot, Resume with save timestamp, corrupt-save fail-closed handling.
- EN/DE for all player-facing M0 strings; a string audit with zero blockers.

## 3. Controls

| Input | Action |
|---|---|
| W/A/S/D or arrow keys | Pan the camera (cancels the intro fly-in) |
| Q/E | Rotate the camera |
| Mouse wheel | Zoom |
| Shift | Camera pan boost |
| Enter | Enter Architect placement |
| Esc | Leave a mode, close a panel, or open the pause menu |
| R | Rotate the placement 90° |
| B | Cycle the starter blueprint |
| Ctrl+B / HUD **Catalog** | Open the build catalog palette |
| I | Add an industry site to the selected completed job building |
| U | Add a utility site to the selected completed job building |
| K | Add a service site to the selected completed job building |
| ? or F12 | Controls help overlay |
| F1 | Dashboard |
| F2 | Citizen panel |
| F3 | Follow the selected citizen |
| F4 | Materialization view |
| F6 | District focus |
| F7 | Heatmap (Shift+F7 cycles metrics) |
| F5 / F9 | Save / load |
| F10 | Settlement screen |

The pause overlay (`Esc`) adds Resume, Save Now, Main Menu, and Quit, plus master volume and mute.

## 4. Verification

- Rust gate on `2bffc73` (after the Wave 66 editor work): exit 0, **2,422 tests** (2,406 unit/integration + 16 doctests), 92 binaries. The last Rust addition was the footprint helper in #763; the metrics slice is GDScript only.
- `scripts/smoke_m0.sh`: seventeen headless smokes, `M0_SMOKE status=ok smokes=17`.
- Markers: `CAMPAIGN_PANEL checks=19`, `CAMPAIGN_PANEL_A11Y checks=5`, `CAMPAIGN_PANEL_HINT checks=5`, `CAMPAIGN_PANEL_PROGRESS checks=3`, `CAMPAIGN_TOAST checks=12`, `CAMPAIGN_INTRO checks=10`, `CAMPAIGN_BALANCE checks=14`, `PAUSE_MENU checks=70`, `PAUSE_MENU_SETTINGS checks=22`, `SAVE_AS checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1`, `CONTROLS_HELP checks=19 rows=44`, `CAMPAIGN_TRADE checks=5`, `SAVE_SLOTS checks=9`, `MAIN_MENU_SLOTS checks=68 slots=3 readable=1`, `MAIN_MENU_RESUME`/`MAIN_MENU_SAVE` green; playtest capture `PLAYTEST_CAPTURE profile=m0 stages=8 checks=18 status=ok friction=1/5/2 marks=2 help=1/2/1`.
- Evidence-only campaign frame probe: `CAMPAIGN_PERF frames=240 avg_ms=23.185 p95_ms=39.826` (Ryzen 9 7950X class, debug build, not a release benchmark).
- CI consumes the same canonical list (scripts/m0_smoke_list.sh): the M0 smoke list job publishes it, the matrix joins each smoke, and the aggregate check name stays stable. `scripts/smoke_m0_list.sh` prints `M0_LIST status=ok entries=17 missing=0 stale=0` and fails on drift.

- CI runs all seventeen Godot M0 smokes individually (main menu, campaign panel, resume, world scene, pause menu, Save As, controls help, playtest capture, autosave UI, autosave dirty, async autosave, campaign intro, campaign toast, campaign trade, campaign balance, save slots, main-menu slots) plus the content validation job; the aggregate `scripts/smoke_m0.sh` remains the one-command local gate over the same list.

## 5. Known gaps

1. **No recorded human playtest yet.** The 30–45 minute completion claim is a design target, not measured evidence. M0.6 stays open until a full session is captured with `--profile m0`; use the [[playtest/README|M0 playtest handoff]] runbook.
2. Balance values are provisional (`docs/94 §20`); tune from the playtest, not from guesses.
3. Free-play after completion is a message and continued sandbox, not a second objective chain.
4. Population, industry, and needs are simplified cohorts behind the dashboard; M0 does not add new simulation depth.
5. Live content is structured, cataloged, selected, priced, and round-tripped: bridge `content_definition_json` returns authored fields for all six live kinds (`CONTENT_DEFINITIONS`), live-pack placement pricing is implemented on the server, bridge paths, and the real world scene (`--live-pack-dir/--live-pack-id` with localized HUD/preview cost UI, `WORLD_LIVE_PACK_SMOKE`), and base-only saves keep authored costs byte-for-byte. Wave 105 adds the read-only bridge catalog `content_live_packs_json` (`LIVE_PACK_CATALOG`), the placed-building outer-v3 save/load roundtrip (`LIVE_PACK_ROUNDTRIP`), the `townsmith-content definitions` CLI (`CONTENT_CLI_DEFINITIONS`), structured server `content_definition` over the debug MP client (`MP_CONTENT_DEFINITION`), bounded bridge batch listing (`CONTENT_DEFINITIONS checks=869`), and profile-local mod-manager live-pack selection/world activation (`LIVE_PACK_SELECTION`, `WORLD_LIVE_PACK_SELECTION_SMOKE`; 52 EN/DE keys; floor at that step `editor=399 world=7638 content=34`). Workshop recipes can be switched from F1 through the authoritative bridge mutation (`PRODUCTION_RECIPE`/`world_set_workshop_recipe`, covered by the Q-129 freeze table), from the authoritative `set_workshop_recipe` server command (`SERVER_RECIPE`), and through the opt-in connected recipe UI (`MP_RECIPE_UI`); Wave 106 also adds the read-only content browser with search/Copy/Export TSV over the held live pack (`CONTENT_BROWSER`, registered and reachable from the mod manager) and `townsmith-content compare` (`CONTENT_CLI_COMPARE`). Current locale floor is `editor=399 world=7982 content=34`. Still Phase 7 work: live definitions are not consumed by footprints, production, prop/room/building costs, or simulation; Q-130 adoption/switching/rebinding (D-056 proposed), multi-pack live selection, migration fixtures (D-036/D-037 proposed), and imports/content-pack recipes remain open. Validation now runs the same `core_city` loader/registry path as the runtime (`parity_matches_the_runtime_registry`, `CONTENT_PARITY`), so a clean pack tree and the runtime agree on packs, document counts, ID set, load order, and checksum.
6. Multiplayer protocol v1 ships with the authoritative server, loopback smokes, and a debug 3D client (opt-in `--time-vote`, scripted placement-tool `move_building`, opt-in `--content-definition`/`--content-definition-script` queries `MP_CONTENT_DEFINITION`, `--recipe-ui`, `--road-width-ui`, and `--move-ui`). The authoritative server also has additive `set_road_width` (`SERVER_ROAD_WIDTH`), `set_workshop_recipe` (`SERVER_RECIPE`), the `move_building` completion gate, and atomic batch `move_buildings` (`SERVER_BATCH_MOVE`); save-slot sidecars carry the display-only content-pack badge (`SAVE_PACK_BADGE`). A long-lived gameplay client, production gameplay multiplayer UI/tooling, server industry-site creation, and matchmaking remain later work. Mod-manager local selection, live-pack selection, and pack requirements ship; the WASM sandbox has a deny-by-default validator and host ABI specification (D-046 proposed) but execution is still disabled.
7. The M0 string audit found zero blockers; developer-only scenes stay English by design.
8. Three numbered autosaving slots exist with a legacy `world.json` fallback, rename/delete in the picker, an in-game save-to-slot action, and a first-class **Save As…** dialog with slot choice, name entry, and overwrite confirmation (`SAVE_AS status=ok checks=61`).
9. The objective panel shows a hint line and a progress badge; the world-side “press I/U/K” toast and house-step cottage auto-select are shipped. Async autosave shipped in Wave 68: serialization stays on the main thread and a worker thread performs the durable `.tmp`/fsync/`.bak` write (`AUTOSAVE_ASYNC status=ok checks=13 synced=1 busy=1 cleaned=1 prepare_ms=0.48`).

## 6. Next

Run one recorded New City session to completion, then tune balance and close M0.6. Phase 8 release-readiness work is tracked in [[101 - Phase 8 Release Readiness]]; the external 1M/RTX 3060 render gate, 24-hour four-player soak, released-build migration fixture, platform screen-reader pass, target-hardware visual/accessibility passes, and Q-101 human playtest remain open. The Phase 7 remainder is live-definition consumption (footprints, production, simulation, and non-placement costs), Q-130 adoption/switching/rebinding and multi-pack selection (D-056 proposed), migration fixtures (D-036/D-037 proposed), production gameplay multiplayer UI, server industry-site creation, congestion-aware integration into job allocation/saved commute/F7, and the WASM execution runtime behind D-044/D-046.

### Editor and save feedback (2026-12-06)

- Blueprint editor: 2 m/s fly speed (Shift 3×), per-material vertex colours, X-cycled `1x1x1` / `1x2x1 (door)` / `2x1x1` / `line` / `box` tools, `M`/`Shift+M` mirror X/Z, and chunk-local remesh (75 chunks → touched chunk + boundary neighbour). The brush cycle was unbound in #719 and is fixed in #725. Markers: `EDITOR_SMOKE ... status=ok`, `EDITOR_CHUNK_MESH checks=9`, `EDITOR_SURFACE checks=8 shader=ok`, `EDITOR_SHAPES checks=16 line=1 box=1 mirror=1`.
- Doors: the door brush places a real `DoorSpec` (camera-derived axis, left hinge) and `E` toggles open/closed with an atomic `door.blocked` check; undo/redo restores the door entity (closed/open) with the voxels; a plain voxel edit still prunes orphan doors. Marker: `EDITOR_DOOR status=ok checks=8 open=1 closed=1 blocked=1`.
- Editor guide: [[98 - Blueprint Editor Guide]] documents the verified controls, materials, brushes, remesh, limits, and troubleshooting.
- Authoring: optional package metadata (`name`/`author`/`tags`, #729), an in-editor controls overlay on `?`/F12 (`EDITOR_HELP checks=8 rows=19`, #730), rectangular selection copy/cut/paste on `V` (`EDITOR_SELECTION checks=13 copy=1 cut=1 paste=1`, #731), and line/box/mirror tools (`EDITOR_SHAPES checks=16`, #734).
- Saves: `Saved HH:MM · slot N` HUD indicator, pause-menu `Save to slot` cycling 1→2→3, sticky failure with R/Enter retry; `AUTOSAVE_UI status=ok checks=7 retry=ok`; M0 has sixteen smokes. Server writes above 256 MiB fail with `save.too_large` before touching `.tmp`/`.bak`; the bridge uses the same code for its 64 MiB cap.
- Autosave cost (pre-async): `AUTOSAVE_HITCH status=ok runs=10 median_ms=19.99 max_ms=22.89` (evidence only) measured the synchronous durable write. Unchanged worlds skip the write (`AUTOSAVE_DIRTY status=ok checks=13 skipped=1 saved=1`); Wave 68 (below) then moved the durable write to a worker thread (`AUTOSAVE_ASYNC status=ok checks=13 synced=1 busy=1 cleaned=1 prepare_ms=0.48`), so the ~20 ms main-thread hitch is historical, not the current autosave path.
- Saves: named slots with `slots/slot-N.meta.json`, rename, confirmed delete, and **Duplicate** (`C`) in the picker (`MAIN_MENU_SLOTS checks=39`, `MAIN_MENU_SLOTS_COPY checks=18 copied=1 full=1`), plus `Saved HH:MM` and sticky retry (`AUTOSAVE_UI checks=6`). The save JSON is never rewritten by rename/delete; duplicate copies it byte-for-byte into a free slot.
- Grid and ruler: `G` toggles a 160×160 m drafting sheet (1 m cells, 8 m majors, 42 labels) with a 10 Hz cell/height readout. Marker: `EDITOR_GRID status=ok checks=15 lines=644 labels=42` (#738).
- Editor metadata: optional `name` / `author` / `tags` in the package manifest (`blueprint.metadata_invalid` on bad input); no editor form yet (#729).
- Menu Continue summary: named/unnamed/multi hints plus a bounded `Slots: n/3 · newest …` line. Marker: `MAIN_MENU_SUMMARY status=ok checks=4 named=1 multi=1` (#737).
- Known gaps after Wave 66: authored textures (the shader detail is procedural), async autosave, wider editor volumes, and the recorded human playtest. (The in-game Save As dialog landed in Wave 76.)

### Wave 66 editor and test wave (2026-12-07)

- **Launcher.** `./run.sh` builds the GDExtension when needed, imports a fresh checkout, and opens the main menu; `./run.sh world` and `./run.sh editor` jump to those scenes (#750).
- **Manual test kit.** [[100 - Manual Test Checklist]] has seven routes (A–G), a bug template, severity guide, pre-flight markers, and a library round-trip route (#751/#762).
- **Metadata form.** Name/author/tags in the save bar, normalized and validated (`blueprint.metadata_invalid`), empty metadata stays byte-identical; `EDITOR_METADATA status=ok checks=21` (#752).
- **Dirty autosave.** `world_state_signature()` skips an unchanged autosave; manual saves and failures still write; `AUTOSAVE_DIRTY status=ok checks=13 skipped=1 saved=1` (#753).
- **Undo history panel.** Bottom-right read-only list, eight rows newest-first, redo tail marked; `EDITOR_HISTORY_PANEL status=ok checks=18 rows=5 undo=1 redo=1` (#755).
- **First-run card.** Six rows, Start building / Open controls, dismissal persists; `EDITOR_ONBOARDING status=ok checks=22 first=1 seen=1` (#756).
- **Library.** `Add to library` inserts into the content-addressed library without duplicating (`EDITOR_LIBRARY_SAVE checks=15`), the standalone browser is read-only (`BLUEPRINT_BROWSER checks=54 rows=2`), and every save writes a 128×128 thumbnail (`EDITOR_THUMBNAIL checks=11 bytes=425 overwrite=1 fallback=1`) (#758–#760).
- **Palette and stats.** Nine labelled chips with tooltips (`EDITOR_PALETTE checks=73 chips=9`), and a live readout of solids/quads/rooms/footprint/cost/chunks/mesh (`EDITOR_STATS checks=27 solids=1 quads=6 cost=0.4`) (#747/#763).
- **Accessibility.** `BLUEPRINT_EDITOR_A11Y status=ok checks=144 labelled=24` covers the 15 core entries, nine chips, the visible-only grid readout, 160-character budgets, and the first-run card (#765).
- **Editor metrics.** `--editor-playtest` writes `user://editor_metrics.json` with coarse counts and no coordinates or names (`EDITOR_METRICS checks=18`) (#766).
- **CI parity.** `smoke_m0.sh` and the CI job now run all fifteen M0 smokes, including autosave UI/dirty and both slot smokes (#754/#757).

### Wave 67 authoring and evidence wave (2026-12-08)

- **Library round-trip.** The editor save bar gained a **Library** popup that lists library packages newest-first (up to eight rows) and imports one into the volume (`EDITOR_LIBRARY_IMPORT checks=19 rows=2 loaded=1`, #769). The standalone browser now shows 24 px row thumbnails and a 128 px preview with an explicit missing state (`BLUEPRINT_BROWSER checks=80 rows=2 thumbs=1 missing=1 filter=1`, #770/#780).
- **New blueprint.** **New** / `Ctrl+N` confirms, then clears voxels, history, selection, name/author/tags and remeshes while keeping the camera and bounds (`EDITOR_NEW checks=10 solids=0`, #771).
- **Menu.** The main menu has a **Blueprints** entry that opens the browser and returns to the menu from it (`MAIN_MENU status=ok buttons=7 checks=18 checksum=349ec532`, #773).
- **Door configuration.** `Y` flips the hinge and `Shift+Y` cycles axis auto→X→Z; the placement call already accepted both (`EDITOR_DOOR_CONFIG checks=9 hinge=1 axis=1`, #775). Help grew to 19 rows.
- **Stats warnings.** The readout warns when a non-empty volume has no enclosed room or the structure state is invalid (`EDITOR_STATS_WARNINGS checks=7 warnings=1 cleared=1`, #776).
- **Save guard.** A nested save while one is in flight is refused without changing state (`AUTOSAVE_UI checks=7 retry=ok`, #774).
- **Editor evidence.** `--editor-playtest` now records the last saved package's solid count and rooms (`EDITOR_METRICS checks=20`), and `scripts/editor_playtest_session.sh` wraps a windowed session into a directory with `editor_metrics.json`, `godot.log`, and `editor_session.md` (#772).
- **CI.** Every Wave 66/67 authoring contract runs in the `Godot headless smoke` job, including the playtest wrapper smoke; the remaining local-only contracts are listed in [[99 - Editor Roadmap]].
- **Deferred.** Async autosave is profiled but not split: prepare is 0.27–0.44 ms, the durable write 19–45 ms, so the fsync/rename still runs on the main thread.
- **Verification.** Full gate on `d5c258d`: exit 0, **2,422 tests** (2,406 unit/integration + 16 doctests), 92 binaries. Locale: editor 267 / world 796 / content 34, 0 missing. M0 aggregate: sixteen smokes.

### Wave 68 save, browser, and evidence wave (2026-12-08)

- **Async autosave.** Autosave serializes on the main thread, then a Rust worker thread performs the durable `.tmp`/fsync/`.bak` write; `world_save_poll` finishes the HUD state, manual saves join an in-flight write, and exit joins. Marker `AUTOSAVE_ASYNC status=ok checks=13 synced=1 busy=1 cleaned=1 prepare_ms=0.48`; M0 is now **sixteen smokes** (#781).
- **CI parity.** `Run editor contract smokes` runs all sixteen editor contracts in ~33 s; the seven remaining wrappers were made executable (#779).
- **Browser.** Case-insensitive name/id/hash filter (`BLUEPRINT_BROWSER checks=80`) and full keyboard navigation with wrap, Home/End, filter/list focus transfer, two-step Esc, and a read-only Enter notice (`checks=97 ... keys=1`, #780/#787). The menu **Blueprints** entry reaches it.
- **Editor.** Gamepad input drives the Library popup and New confirmation (`EDITOR_GAMEPAD_DIALOGS checks=20`, #782); **Menu**/`Ctrl+M` confirms leaving to the main menu (`EDITOR_BACK checks=9`, #788); thumbnails hide the editor HUD for the capture (`EDITOR_THUMBNAIL checks=13 crop=1`).
- **Slots.** The picker duplicates the focused slot into the first free slot with byte-identical JSON and a fresh ` (copy)` sidecar; full slots are refused (`MAIN_MENU_SLOTS_COPY checks=18`, #784).
- **Evidence.** `scripts/full_playtest_session.sh` captures world+editor in one folder with an index (`FULL_PLAYTEST_SESSION status=ok`, #783); `editor_session.md` explains Session/Actions/Details/last-save (#785); `bench_editor_remesh` measures ~78.5 ms full vs ~0.99 ms chunk-local (~79×) on the developer machine (#786).
- **Gate.** Master `8618998`: exit 0, **2,424 tests** (2,408 unit/integration + 16 doctests, 93 binaries); the new binary is `editor_remesh`. M0 aggregate: `M0_SMOKE status=ok smokes=16`.
- **Deferred.** Authored textures, wider volumes, and the recorded human playtest.

### Tutorial skip and replay (2026-12-09)

`Shift+K` in campaign mode hides the objective panel and suppresses tutorial toasts without touching the derived objectives. Pressing it again restores the panel at the current truthful step and reseeds the toast baseline, so no completion toast re-fires. The preference lives in `user://tutorial_skip.cfg`; plain `K` still cycles services. Marker: `CAMPAIGN_SKIP status=ok checks=9 skip=1 replay=1` (`scripts/smoke_campaign_skip.sh`). Panel pins stay `CAMPAIGN_PANEL checks=19`.

### Pause restart (2026-12-09)

The pause menu gained **Restart City** after Save Now. It opens an in-panel confirmation (Cancel is the safe default), then reloads the world scene as a fresh New City campaign at the founding site. Saved slots are untouched until the next save, so the old city remains recoverable. Marker: `PAUSE_MENU status=ok checks=34`; the confirmation and cancel paths are covered by that contract (`PAUSE_MENU_SETTINGS checks=12` unchanged).

### Wave 69 settings and release-readiness wave (2026-12-09)

- **Thumbnails.** The library popup can regenerate missing previews from the packages (`EDITOR_THUMBNAIL_REPAIR status=ok checks=14 repaired=2 skipped=0`).
- **Browser.** Sort by hash/name/recent/size (`BLUEPRINT_BROWSER checks=101`), copy the selected full hash (`checks=107`), filter and keyboard navigation unchanged.
- **Pause.** Confirmed **Restart City** resets to a fresh campaign; saved slots stay untouched until the next save (`PAUSE_MENU status=ok checks=34`).
- **Tutorial.** `Shift+K` skips or replays the campaign tutorial with truthful derived state and no duplicate toasts (`CAMPAIGN_SKIP status=ok checks=9 skip=1 replay=1`).
- **Saves.** Committed compatibility goldens cover v1, legacy, optional stores, v3 content identity, future-version and malformed negatives (`SAVE_GOLDEN files=4 roundtrip=4 status=ok`).
- **Soak.** `townsmith-bench --bin soak` runs a deterministic mid-city loop with save/reload checkpoints and checksum-drift assertions (`SOAK drift=0`); `scripts/soak_session.sh` writes a local JSON report. CI runs both the save goldens and the soak smoke in the Rust job.
- **Settings.** Persisted window mode (`MENU_DISPLAY checks=13`), VSync/FPS cap (`MENU_VSYNC checks=21`), and UI scale (`MENU_UI_SCALE checks=14 scale=1 cancel=1`). See [[102 - Settings and Accessibility]].
- **Planning.** [[101 - Phase 8 Release Readiness]] maps the remaining release gates.
- **Deferred.** Camera sensitivity/invert, a settings reset-defaults action, and deleting a library package from the editor. The recorded human playtest remains the last M0 gate item.

### Wave 70 mod and tooling additions (2026-12-09)

- **Example mod.** `examples/mod/tutorial_town/` is a data-only pack (one material, room, prop) validated on a temporary clean root; `scripts/check_example_mod.sh` prints `MOD_EXAMPLE status=ok entries=3 pack=tutorial:town` and CI runs it in the content job.
- **Support bundle.** `scripts/collect_logs.sh` gathers environment, settings, save inventory (names/sizes/checksums only), and the latest playtest report; save JSON is opt-in and the script uploads nothing. See [[103 - Troubleshooting and Support Bundles]].

### Wave 70 settings and evidence wave (2026-12-09)

- **Settings.** Camera sensitivity (0.25–3.0) and Invert Y persist and apply through the shared `CameraLook` mapping (`MENU_CAMERA status=ok checks=14`). A **Reset defaults** action restores every value live without saving until Save (`MENU_RESET status=ok checks=7 reset=1 cancel=1`).
- **Support.** `scripts/collect_logs.sh` builds a local bundle with environment, settings, save-slot inventory, and latest playtest markdown/log; save JSON is opt-in and warned. See [[103 - Troubleshooting and Support Bundles]].
- **Editor library.** Delete a package with confirmation from the Library popup; count and files update, volume/history untouched (`EDITOR_LIBRARY_DELETE status=ok checks=17 deleted=1 cancel=1`).
- **Example mod.** A data-only `tutorial:town` pack validates on a clean root with one material, room, and prop (`MOD_EXAMPLE status=ok entries=3 pack=tutorial:town`).
- **Saves and soak.** Committed save goldens now run in CI (`SAVE_GOLDEN files=4 roundtrip=4`), and the deterministic soak smoke runs there too (`SOAK drift=0`).
- **Performance.** `scripts/frame_probe.sh` records per-run and median FPS plus p50/p95/p99 frame times, hitches, route hash, and hardware; the headless smoke is evidence plumbing, not a hardware result.
- **Deferred.** WASM mod sandbox, export/package presets, key rebinding, colorblind/contrast modes, 24-hour four-player soak, save-slot thumbnails, texture atlas, and blueprint dependency activation (read-only inspection now ships; see Wave 77).

### Wave 71 release-operations evidence (2026-12-10)

- **Four-player soak.** `scripts/soak_24h.sh` starts one server and four headless hold-mode clients, samples RSS, restarts a crashed server at most once per hour, and writes a JSON/Markdown report. `SOAK_24H_SMOKE status=ok clients=4 server=ok`; a real 24-hour run on target hardware remains external.
- **Runbook.** [[104 - Dedicated Server Runbook]] covers pre-flight, start flags, monitoring, backups, soak, and incident recovery.
- **Mod sandbox.** A deny-by-default `sandbox.json`/WASM header validator ships with no runtime dependency (`MOD_SANDBOX status=ok checks=19 imports=0`); execution remains disabled and needs its own ADR.
- **Packaging.** `godot/export_presets.cfg` defines Linux and Windows Desktop presets with an embedded PCK; `scripts/package_build.sh --check` validates presets/templates (`PACKAGE_BUILD status=ok presets=2`) and `--export` writes `build/<platform>/`. A local Linux export produced 72 MiB; signing/store metadata remain external.
- **Support.** `scripts/crash_report.sh` captures a local report on non-zero exit/signal (`CRASH_REPORT_SMOKE status=ok`), complementing the support bundle and [[103 - Troubleshooting and Support Bundles]].
- **Save migration.** `benchmarks/saves/migration_v1_min.json` pins an older optional-store shape (`SAVE_MIGRATION migrated=1 roundtrip=1 status=ok`); docs/87 §4 now matches the actual unknown-field behavior.

- **Memory probe.** `scripts/memory_probe.sh --smoke` measures the city scenario in an isolated child (`MEMORY_PROBE scenario=smoke peak_mb=5.8 delta_mb=2.7 status=ok`); save/streaming and VRAM remain follow-ups.

### Wave 72 save recovery, layout, and movement keys (2026-12-10)

- **Corrupt-save recovery.** The menu offers an explicit Restore backup action when a corrupt save has a readable `.bak`; it keeps the bad primary as `.corrupt`, restores atomically, and enables Resume (`SAVE_RECOVERY status=ok checks=13 restored=1 cancel=1`).
- **Small-screen layout.** Settings scrolls vertically; `LAYOUT_150 status=ok checks=21 en=ok de=ok scale=1.5` covers EN/DE at a 1280×720 window with 1.5 scale.
- **Movement keys.** WASD or arrow schemes persist in `user://input_bindings.cfg`, apply to the editor and Mayor cameras, and reset with the other settings (`MENU_KEYBINDS status=ok checks=11 scheme=1 cancel=1`).
- **Deferred.** Colorblind/contrast modes, slot thumbnails, texture atlas, dependency activation (read-only browsing/editor inspection landed), auth bans/kick, reconnect stress, per-profile settings, browser gallery/bulk delete, playtest triage, long-text pass, 1M dry-run, WASM host ABI, and the recorded human playtest.

### Wave 73 accessibility, evidence, and authoring polish (2026-12-10)

- **Accessibility.** Colorblind/high-contrast modes (`MENU_COLOR_MODE checks=19`), reduced motion that snaps the campaign intro, settlement follow, and camera easing (`MENU_REDUCED_MOTION checks=16`), an autosave cadence setting (`MENU_AUTOSAVE checks=16`), and a 150% layout contract that now covers all eleven Settings rows in EN, DE, and long pseudo text (`LAYOUT_150 checks=14 en=ok de=ok pseudo=ok`).
- **Saves.** Each slot can show a preview (`MAIN_MENU_SLOTS checks=42`); the image is best-effort and never blocks a save.
- **Browser and editor.** The browser lists declared dependencies with an explicit unresolved state and offers a thumbnail gallery (`BLUEPRINT_BROWSER checks=135 ... deps=1 gallery=1`). The editor marks dependent packages `[deps]`, refuses to load them (`EDITOR_LIBRARY_DEPS checks=11`), and deletes multiple packages at once (`EDITOR_LIBRARY_BULK checks=20`).
- **Server.** Admin `ban`/`unban` persist to the ban sidecar before taking effect; `--ban-list`/`--ban-remove` manage it offline; a four-client reconnect stress covers rotation, replay revocation, and grace expiry (`RECONNECT_STRESS clients=4 rounds=3`).
- **Evidence.** 1M gate dry run (`ONE_M_DRYRUN steps=4 render_inputs=0 render_gate=0`) and a playtest triage script (`PLAYTEST_TRIAGE_SELFTEST cases=11`).
- **Mods.** Host ABI v0 is specified in `crates/core_city/src/mod_abi.rs` with **D-046 (Proposed)**; the sandbox still executes nothing.
- **Gate.** `./scripts/check.sh` on `9465f25`: exit 0, **2,488 tests** across 92 test targets. `M0_SMOKE status=ok smokes=16`; locale editor 291 / world 873 / content 34; pseudo-locale green.
- **Deferred.** Per-profile settings, save population/age metadata, the 1M render gate on target hardware, and the recorded human playtest.

### Wave 75 build, ops, and authoring (2026-12-12)

- **Build identity.** `scripts/version.sh` reports `version`/`commit`/`dirty`; `townsmith-server --version` prints `SERVER_VERSION`; Godot builds emit `BUILD_INFO`; packages write `version.json` and print `PACKAGE_VERSION` (`VERSION_SMOKE status=ok`).
- **Rollback.** `scripts/rollback_check.sh` inventories the primary, `.bak`, and rotated backups newest-first, verifies each, and names the newest restorable save (`ROLLBACK_CHECK status=ok current=ok verified=1`); [[106 - Rollback Runbook]] covers the restore drill.
- **Server stats.** `townsmith-server --stats --save PATH [--json]` loads a save read-only and prints counts, population, and checksum without a listener or writes (`SERVER_STATS status=ok version=1 content=base ... checksum=…`).
- **Library export.** The editor's library popup exports a package and its thumbnail to `user://exports` (or `--export-dir`), with a replace confirmation and byte-identical output (`EDITOR_LIBRARY_EXPORT checks=16 exported=1 replace=1 cancel=1`).
- **Pause menu.** Every pause control has bounded a11y text, a closed Tab/D-pad ring, and a polite open announcement; a disabled Settings row explains that full settings live in the main menu (`PAUSE_MENU checks=41 a11y=1 focus=1 pad=1`).
- **Movement key capture.** Settings gained per-action **Rebind movement keys** capture on top of the WASD/arrow schemes: forward, back, left, right, with conflict/reserved rejection, Escape cancel, Save persistence, and Reset defaults (`MENU_KEYCAPTURE checks=17 captured=1 conflict=1 cancel=1`).
- **Grid snap.** The editor has a `Shift+G` snap toggle with 10 cm / 50 cm / 1 m steps, persisted in `user://editor_prefs.cfg`, applied to the cursor, shape points, and ghost (`GRID_SNAP checks=13 snap=1 off=1 persist=1`).
- **First-run objectives.** A dismissible objective card (place a blueprint, build it, move a resident in) reads real counters and persists in `user://onboarding.cfg` (`OBJECTIVE_CARD checks=26 rows=3 dismiss=1 reopen=1`).
- **Deferred.** Dependency activation, gamepad-only playthrough, restart/resume soak, palette remap, and the recorded human playtest.

### Wave 76 voxel texture array (2026-12-12)

The editor voxel faces now sample a procedural five-layer texture array instead of a single vertex-colour material: `godot/voxel_materials.gd` builds deterministic 16×16 tiles from the `ColorMode` palette (no binary art), `godot/editor.gd` writes the layer into `UV2`, and `godot/voxel_surface.gdshader` uses a nearest-filtered `sampler2DArray`. The default look stays within 0.02 of the old flat colour, and a CVD mode recolours the tiles (`VOXEL_TEXTURE_ARRAY status=ok tiles=5 layers=5 nearest=1 mode=off cvd=1`). Authored (painted) tiles remain deferred; data-only per-tile roughness/emissive overrides ship through `voxel/tiles`.

The atlas cost on the remesh path is now measured: `editor_remesh --runs 5 --atlas-uv2` reports the full volume at +0.03% (19.3 µs of layer assignment over 1,220 vertices) and the edited chunk at +0.16% (1.55 µs over 96 vertices), with the `UV2` attribute inside the noise. `scripts/smoke_editor_remesh_atlas.sh` pins the marker shape (`EDITOR_REMESH_ATLAS_SMOKE status=ok mode=1 uv2=1 delta=0.02`), and the advisory record is `benchmarks/baselines/editor_remesh_atlas.json`. The Rust-equivalent measurement excludes the engine-side surface rebuild, so moving UV2 emission into the Rust mesh builder stays a deferred cleanup, not a measured need ([[15 - Benchmarks]] "Atlas remesh cost").

### Wave 76 expiring and IP bans (2026-12-12)

- **Server.** Identity bans take an optional expiry (`--for 30m|24h|7d|never`, plus the legacy `--ban-minutes`); single-address IP bans live in the same `0600` sidecar and are normalized (`::ffff:1.2.3.4` → `1.2.3.4`). Expired records stop blocking immediately, are dropped on load with the injected clock, and are pruned again on write. `--ban-list` prints both kinds with `expires=<unix|never>`; `--ban-ip`/`--ban-remove-ip` manage IP records offline; `auth_join` and `resume` consult the IP list before credentials. Legacy files without expiry or `ip_bans` re-save byte-identically (`BAN_EXPIRY status=ok identity=1 ip=1 expired=1 permanent=1`).
- **Deferred.** CIDR/network bans, `created_by`, and a served IP-ban command.

### Wave 76 sortable save list (2026-12-12)

The save picker gained a focusable **Sort** row: **Name** (slot order, the previous behaviour), **Population**, and **Age** (simulated days), both descending. Missing or invalid `slot-N.info.json` values sort last, ties fall back to slot number, and the choice persists as `[gameplay] slot_sort` with a safe Name fallback for a hand-edited bad value. Sorting is display-only, so rename/delete/duplicate still target the row's own slot file. Marker: `SLOT_SORT status=ok name=1 population=1 age=1 missing=1 persist=1` (`MAIN_MENU_SLOTS checks=63`).

- **Deferred.** A sort-direction toggle, sorting the pause-menu Save-to-slot cycle, and per-profile sort preferences.

### Wave 76 content validation parity (2026-12-12)

`townsmith-content validate` now calls `core_city::content_validate::validate_content_tree`, which runs the runtime path once: load order, one document read per pack, the `(kind, id)` merge conflict rule, `RuntimeContent::build`, cross-pack reference validation, and `documents_checksum`. The CLI JSON report gained a `registry` object (`packs`, `documents`, `ids`, `checksum`, per-kind `kinds`) beside the unchanged top-level fields and failure codes. `parity_matches_the_runtime_registry` compares the report against a registry built independently through `discover_packs` → `merge_content_documents` → `RuntimeContent::build` for `content/mods` and `examples/mod`; `scripts/smoke_content_parity.sh` prints `CONTENT_PARITY status=ok packs=3 documents=22 ids=22 checksum=e2afced3…` and runs in the CI content job. Still deferred: footprints/production/simulation consumption of live-pack definitions, multi-pack live selection, Q-130 adoption/switching/rebinding, and migration fixtures; structured bridge definitions (`CONTENT_DEFINITIONS`), world-scene live-pack CLI/cost UI (`WORLD_LIVE_PACK_SMOKE`), workshop recipe switching (`PRODUCTION_RECIPE`, `SERVER_RECIPE`, `MP_RECIPE_UI`), live-pack placement pricing on server/bridge ([[17 - Materials and Structure]] §9.2), and the read-only content browser/compare CLI ship (Wave 106). Mod-manager local selection ships (`MOD_SELECTION`).

### Privacy and crash consent (2026-12-12)

- **Setting.** Settings gained **Crash reports** with `off`, `ask` (default), and `always`, persisted as `[privacy] crash_reports`; EN/DE copy states that this build has no upload path (`PRIVACY_CONSENT status=ok default=ask off=1 ask=1 always=1 persist=1 capture=1`).
- **Wrapper.** `scripts/crash_report.sh` reads the same setting through `scripts/privacy_consent.sh` (`--settings` / `TOWNSMITH_SETTINGS` / Godot user dir); `off` writes nothing and prints `CRASH_CONSENT skipped=1 reason=off` while still running the child. Reports stay local and now record the consent mode.
- **Docs.** [[107 - Privacy and Crash Consent]] covers collected data, storage, deletion, and the store-submission checklist. Localized store-policy copy, platform crash upload, and a native first-crash dialog remain external.

### Wave 77 deterministic restore drill (2026-12-12)

`scripts/restore_drill.sh` rehearses the [[106 - Rollback Runbook]] procedure against a real chain: five saves through the listen path with `--save-rotate 4`, checksum-ordered backups, a truncated primary that `--verify-save` refuses, then copy-aside restores from `.bak` and `.bak.1`. It prints `RESTORE_DRILL status=ok steps=7 backups=4 corrupt=1 restore=1 verify=1 checksum=…`, echoes every command as `RESTORE_DRILL_CMD`, and confines itself to a temp workspace. The four-case stub self-test covers the happy path plus the missing-backup (3), unreadable-backup (4), and corrupt-chain (5) exits (`RESTORE_DRILL_SELFTEST status=ok cases=4`); `scripts/smoke_restore_drill.sh` runs in the CI Rust job.

- **Deferred.** A live drill on a staging host with its real disk, permissions, running-service swap, and an off-host backup copy.

### Wave 77 gamepad-only build loop (2026-12-12)

`InputBindings.ensure_gamepad_bindings()` adds A/B to the built-in `ui_accept`/`ui_cancel` actions once per process, so a pad can leave the main menu. `world_placement.tscn` gained a focusable build strip and a pad-only blueprint library picker: D-pad or the left stick moves the ghost, X rotates, A places, Y opens the library, Start opens pause/save, and B resumes. A new headless contract drives the real menu and world nodes with synthetic joypad button and motion events: `GAMEPAD_PLAYTHROUGH status=ok steps=7 menu=1 library=1 place=1 rotate=1 build=1 save=1 focus=1` (`scripts/smoke_gamepad_playthrough.sh`). Keyboard, mouse, and the existing pad contracts are unchanged.

**Deferred.** A recorded physical-controller pass and pad shortcuts beyond the existing contracts for the dashboard, settlement, and chat panels.

### Wave 76 single M0 smoke list (2026-12-12)

The local aggregate and CI no longer hold separate M0 smoke lists (Q-133). `scripts/m0_smoke_list.sh` is the only list: `scripts/smoke_m0.sh` reads `--names`, while a `m0-smokes-list` CI job publishes `--json` as the include matrix for `godot-m0-smokes`. `scripts/smoke_m0_list.sh` guards drift and prints `M0_LIST status=ok entries=16 missing=0 stale=0`; the aggregate still prints `M0_SMOKE status=ok smokes=16`. The per-smoke matrix legs are named `Godot M0 smokes (<name>)`, and an aggregate `Godot M0 smokes` job preserves the required check name.

### Autosave cadence hot-swap (2026-12-12)

- **Live cadence.** Settings now pushes an autosave change into the running world through a tiny shared `MenuSettings.autosave_bus` (no autoload). The world updates its interval, recomputes the Off/session gate, and resets the accumulator; a change never writes by itself, and Off leaves an in-flight async write alone. Marker: `AUTOSAVE_HOTSWAP status=ok checks=10 apply=1 off=1 reset=1 nosave=1 persist=1`.
- **Pause menu.** The in-game pause overlay exposes the same four Autosave choices, focusable by keyboard and gamepad; a change applies live and persists with the other pause settings (`PAUSE_MENU_SETTINGS checks=17`, `PAUSE_MENU checks=46`).
- **Deferred.** The cadence is machine-global (no per-profile settings), and a future Settings redesign may add an explicit Apply/Cancel inside the pause overlay instead of the immediate-apply audio model.

### Wave 76 first-class Save As (2026-12-12)

The pause menu gained **Save As…** directly after Save Now. It opens an in-panel dialog with three slot rows (name, `Pop n · Day n`, and an explicit `Occupied`/`Empty` marker), a name field, Save, and Cancel. Saving into a free slot writes the normal save, the `slot-N.meta.json` name sidecar, the `slot-N.info.json` population/day sidecar, and a thumbnail; an occupied slot raises an inline overwrite confirmation whose safe default is Cancel. Cancel and Esc write nothing and return focus to the Save As row. Save As uses the same world write and shared `godot/save_slots.gd` sidecar helpers as the picker and quick Save, and the chosen slot becomes the current quick-save target. Marker: `SAVE_AS status=ok checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1`. The M0 aggregate is now **seventeen smokes**; `PAUSE_MENU` stays `checks=41`.

### Wave 77 blueprint dependency inspection (2026-12-12)

`core_blueprint::inspect` answers the read-only question the deny-all loader could not: for every declared mod and resource pack, is a matching id present in the supplied local index? The browser renders one `present`/`missing` line per id in declared order instead of a single unresolved line (`BLUEPRINT_BROWSER checks=160 ... deps=1`; `BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=7`). The editor's `[deps]` refusal now names only the missing ids (`EDITOR_LIBRARY_DEPS status=ok checks=13 rows=2 blocked=1 loaded=1`). Inspection never loads, resolves, or mutates content; browser activation is a separate session-only action and server placement activates the dependency set (`DEP_ACTIVATION`).

### Wave 77 widget contrast audit (2026-12-12)

`godot/contrast_audit.gd` now owns the shared main-menu, pause, HUD, and editor tones plus a WCAG AA `AUDIT_ROWS` table. The widgets read those constants, `audit_rows(mode)` resolves the mode-dependent accents, and `scripts/smoke_contrast_audit.sh` evaluates all 25 pairs in `off`, `high_contrast`, `protanopia`, `deuteranopia`, and `tritanopia` while asserting white-on-black = 21.0 and same-colour = 1.0. Marker: `CONTRAST_AUDIT status=ok modes=5 rows=25 min=5.43 fails=0 large=4`. One `off` failure was fixed: the main-menu footer moved from 4.12:1 to 5.90:1; the HUD panel is now near-opaque so terrain cannot wash out its label; Settings accents follow the selected colour mode but keep the shipped gold in `off`. `MENU_COLOR_MODE checks=19` and `MAIN_MENU checksum=349ec532` are unchanged.

- **Deferred.** A visual contrast pass on target hardware (the audit is mathematical, not a display measurement), plus authored voxel tiles and a full platform screen-reader pass.

### Slot preview repair (2026-12-12)

The slot picker gained a focusable **Repair previews** action and a pure `repair_previews(dir)` scan in `godot/save_slots.gd`. Missing images are generated as 128×72 RGBA PNGs from stable save facts (slot number, population, age, and a SHA-256 digest of the save bytes); an unreadable PNG is copied to `<thumb>.corrupt` and regenerated; a valid PNG keeps its exact bytes; a slot with no save is skipped. No viewport or clock is involved, so the same save and facts produce byte-identical output, and a second scan repairs nothing. The picker reports `Repaired 2 previews · replaced 1 corrupt` in its status line without closing or blocking. Marker: `THUMB_REPAIR status=ok checks=41 slots=3 repaired=2 skipped=1 corrupt=1 stable=1` (`scripts/smoke_thumb_repair.sh`, two identical runs).

### Wave 78 per-profile settings storage (2026-12-12)

`godot/profile.gd` resolves a profile id from `--profile <id>` (user args, after `--`), then `TOWNSMITH_PROFILE`, then `default`; it lowercases and sanitizes to `[a-z0-9_-]{1,32}` and falls back to `default` for anything malformed. `MenuSettings`, `InputBindings`, and the editor prefs now read and write the resolved paths. `default` keeps `user://settings.cfg`, `user://input_bindings.cfg`, and `user://editor_prefs.cfg` byte-for-byte; a named profile uses `user://profiles/<id>/` and creates the directory only on its first save. An existing install is never copied or moved, and a named profile starts from built-in defaults. Contract: `PROFILE_SETTINGS status=ok checks=43 default=1 legacy=1 isolate=1 sanitize=1 persist=1` (`scripts/smoke_profile_settings.sh`, including a two-process restart).

- **Shipped (2026-12-28).** The main-menu **Profile** picker cycles local settings profiles and creates sanitized names, persisting only `user://profile.cfg`; `--profile` / `TOWNSMITH_PROFILE` still win and lock it. Saves, slots, and crash reports remain global (docs/86, docs/102, `PROFILE_PICKER status=ok checks=22 show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1`).

### Wave 78 quit-to-main-menu confirmation (2026-12-12)

**Main Menu** in the Esc overlay no longer changes scenes on the first press. It opens a Cancel-first modal in the same overlay, so the tree pause state is unchanged while the player decides. The body reads **Unsaved changes will be lost** when the world's existing dirty flag (`_autosave_should_write()`, the save-signature comparison the autosave skip already uses) reports a difference from the last save; a clean world gets plain copy. Confirm calls the main-menu path exactly once, closes the overlay, and unpauses before the scene change; it never auto-saves. Cancel, Esc, or pad B returns focus to the **Main Menu** row. The dialog uses the same 100 ms `UiMotion` fade/slide as the restart confirmation and settles instantly under Reduced motion. Contract: `QUIT_CONFIRM status=ok checks=48 cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1` (`scripts/smoke_quit_confirm.sh`).

- **Deferred.** Quit-to-desktop still closes immediately; only the in-world **Main Menu** row asks first. Unsaved-copy text is deliberately short and does not list what changed.

### Wave 76 reduced-motion UI transitions (2026-12-12)

Reduced motion now reaches the UI itself. `godot/ui_motion.gd` is the single gate (`duration()` returns `0.0` when the setting is On, otherwise clamps to 150 ms), and four real surfaces opt in: the Esc pause menu open/close, the Save As dialog, the pause restart-confirmation dialog, and the campaign objective panel when it returns after `Shift+K` replay. Focus is claimed before the transition starts, and `cancel()` writes the target alpha/resting position so a control is never stranded mid-fade. Marker: `REDUCED_MOTION_UI status=ok checks=66 pause=1 dialog=1 campaign=1 instant=1 focus=1` (`scripts/smoke_reduced_motion_ui.sh`, CI settings loop).

- **Deferred.** A visual pass on target hardware; future animation must opt in through `UiMotion`. The main menu itself stays unanimated.

### Wave 78 right-to-left groundwork (2026-12-12)

- **Resolver.** `LanguagePacks.direction(locale, packs)` returns `ltr`/`rtl` from the closed `ar`/`he`/`fa`/`ur` table (regions included). A pack `direction` field wins in either direction and an invalid value is skipped; unknown locales are ltr. `WorldI18n.direction()` resolves against the discovered packs.
- **Godot.** `godot/ui_direction.gd` applies `Control.layout_direction` to the main-menu root and its Settings, slot-picker, and recovery overlay roots on every locale change; child containers, labels, option buttons, and anchored panels mirror with it. `UiDirection.mirror_anchors()` is the fallback for controls outside an RTL root.
- **Pseudo-RTL.** `scripts/check_pseudo_locale.py --rtl` reverses words, keeps placeholders, adds `RLI`/`RLM`/`PDI` bidi controls, and prints `PSEUDO_LOCALE_RTL editor=324 world=960 content=34 long=13 dir=rtl status=ok`.
- **Smoke.** `RTL_LAYOUT status=ok checks=85 dir=1 mirror=1 fallback=1 pseudo=1` (`scripts/smoke_rtl_layout.sh`) covers the resolver, pack override, mirrored roots, and no clipping in the Language/Volume/UI-scale/Sensitivity rows at 100% and 150%.
- **Deferred.** RTL translations, per-pack fonts with Arabic/Hebrew glyph coverage, world HUD/dashboard/editor mirroring, and a recorded RTL visual pass. The main menu is the only production surface mirrored in this slice.

### Wave 78–79 build, playability, and authoring pass (2026-12-12)

Wave 78 landed sixteen mutually-blocking slices as one integration train (#905); Wave 79 added the playability, authoring, and operator polish below. Every entry names the player- or operator-visible outcome and the contract marker that pins it. The chunk-budget slice is measurement only; nothing here changes the 1M render gate or the recorded-playtest gate.

#### World stats (`--stats`)

`townsmith-server --stats --save PATH [--json]` loads a save read-only and prints save version, content identity, bytes, building/road/placement/population/district counts, and the checksum without opening a listener or writing anything. A corrupt save fails closed. Contract: `SERVER_STATS status=ok version=1 content=base bytes=… buildings=… population=… checksum=…` and `SERVER_STATS_SMOKE status=ok text=1 json=1 corrupt=1 readonly=1`.

#### Served bans

Admins can now ban and unban IP addresses over the live connection. `ban_ip` normalizes IPv4-mapped addresses, persists before it takes effect, reports the expiry, and evicts the victim on its next command; a fresh join from that address is refused with `auth.banned`, `list_bans` shows the record, and `unban_ip` lets the account back in. Non-admins get `role.forbidden`. Contract: `SERVED_BANS status=ok admin=1 ip=1 evict=1 reject=1 list=1 unban=1 deny=1`.

#### Read-only `--verify-all`

Operators can verify a whole save chain without touching it: `--verify-all` hashes each file, names the newest restorable save, and exits 0 (`ok`), 1 (`degraded`), 2 (usage), or 3 (`failed`) with an optional JSON report. Contract: `SERVER_VERIFY_ALL status=ok files=3 primary=ok newest=world.json checksum=<64 hex>`, with the three-case wrapper `VERIFY_ALL_SMOKE status=ok ok=1 degraded=1 failed=1 json=1`.

#### Live-pack placement pricing (D-049)

When a live content pack is active its `materials.json` owns unit prices: the server counts the blueprint's voxels per registry material, derives the cost, and charges that through the construction path. Base-only worlds keep the authored `stats.material_cost` byte-for-byte, and the authoritative server recomputes the table so a forged low client cost cannot lower the charge. Contract: `LIVE_PACK_PRICING status=ok base=1 pack=1 forged=1 derived=1 checksum=…`; the bridge derives the same live-pack cost in placement info/preview/plan/placement paths (`pricing_source`, `blueprint_package_invalid`), and the real world scene consumes it through `--live-pack-dir/--live-pack-id` with localized HUD/preview cost UI (`WORLD_LIVE_PACK_SMOKE checks=88`, `WORLD_LIVE_PACK_SMOKE OK`); [[17 - Materials and Structure]] §9.2.

#### Action rebinding

Settings gained per-action capture beyond movement: `build`, `rotate`, `delete`, `snap`, `camera_preset_1`, `camera_preset_2`, and the four rebindable D-021 time controls (`time_pause`, `time_1x`, `time_2x`, `time_4x`; defaults Space/1/2/4) can be rebound with conflict/reserved rejection, Escape cancel, Save persistence, and Reset defaults. The editor reads build/delete/snap and the world reads build/rotate/delete and the live time keys from the same map. Contracts: `MENU_ACTION_REBIND status=ok checks=17 rows=10 capture=1 conflict=1 reserved=1 cancel=1 reset=1`, `ACTION_REBIND status=ok checks=88 actions=10 captured=1 conflict=1 cancel=1 persist=1 reset=1`, and `TIME_REBIND status=ok checks=91 default=1 capture=1 conflict=1 pause=1 speed1=1 speed2=1 speed4=1 persist=1 reset=1 export=1 controls=1 pad=1 i18n=1`.

#### Gamepad button rebinding

**Settings → Rebind gamepad buttons** adds nine non-movement pad rows under `[pad_actions]` in the same per-profile `input_bindings.cfg`: `build` (A), `rotate` (X), `delete` (MISC5), `snap` (RB, editor), `library` (Y), `detail` (RB, world), `guide` (R3), `time_focus` (Back), and `save` (Start). Defaults preserve every shipped world/editor mapping and are conflict-free; editor-only Snap and world-only Detail share RB only across disjoint contexts. Capture accepts the next pressed button (not stick motion), Esc/B and a deterministic delta timeout cancel, duplicates in a shared context plus reserved/navigation B/D-pad/L3/Guide are refused with the owner named, and Reset restores defaults. World and editor read the live map on the next input, the controls overlay Pad column and controls help Gamepad column reflect custom buttons, `keybind_conflicts.gd` includes the Gamepad group, keybind profiles carry the `pad_*` rows, and no save bytes or world checksums change. Contract: `GAMEPAD_REBIND status=ok checks=<n> default=1 capture=1 persist=1 conflict=1 cancel=1 reset=1 live=1 overlay=1 isolate=1 readonly=1 i18n=1` (`scripts/smoke_gamepad_rebind.sh`).

#### Resource-pack voxel tiles

A data-only resource pack can override the five editor palette tiles without shipping binary art: the pack declares `voxel/tiles`, the loader validates each `pattern`/`color` row plus optional `roughness`/`emissive` fields, and `voxel_materials.gd` applies the overrides while the procedural layer remains the fallback. Contract: `RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1 roughness=1 emissive=1`; [[17 - Materials and Structure]] §10.1.

#### Blueprint dependency inspection

The browser answers the deny-all loader's open question per declaration: each declared mod and pack is marked `present` or `missing` in declared order instead of one opaque unresolved line, and the editor's `[deps]` refusal names only the missing ids. Inspection never loads or mutates content. Contract: `BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=7`.

#### Blueprint activation preview

Before activation, a pure preview reports whether a package would load, the definitions it would add, and deterministic blockers for all five codes (`deps.missing`, `id.duplicate`, `kind.conflict`, `content.mismatch`, `package.corrupt`). The browser shows the localized blockers and add-list; activation is still a separate step. Contract: `BLUEPRINT_ACTIVATION_PREVIEW status=ok blockers=2 adds=3 ready=1 blocked=1 order=1`.

#### Dependency activation

Placement can now activate a package's declared dependencies: the server resolves each id to a library package, orders dependencies first with a lexicographic tie-break, refuses cycles, and registers the set only after every preview check and the funds settle. The set persists in the optional `activation` save field, and a configured library missing a recorded id fails closed as `activate.missing`; base-only saves stay byte-identical. Contract: `DEP_ACTIVATION status=ok order=1 cycle=1 atomic=1 persist=1 base=1 missing=1 sequence=activation_dep,activation_house`.

#### Local pack selection

The mod manager toggles local packs and saves a stable `user://mods.cfg` selection; unknown ids are ignored with a warning, Reset restores all packs, and a D-034 world whose pack is now disabled is refused through the existing content-mismatch screen. Multiplayer stays server-authoritative. Contract: `MOD_SELECTION status=ok checks=35 toggle=1 persist=1 apply=1 reset=1 mismatch=1 deny=1`.

#### Household demand panel

The F1 dashboard gained a housing/jobs/utilities section that reads live `city_summary` and `utilities_state` demand and capacity, labels each row Short, Balanced, or Over capacity, and shows `—` when data is absent. Rows carry units, EN/DE labels, and screen-reader names. Contract: `DEMAND_PANEL status=ok checks=59 housing=1 jobs=1 utilities=1 short=1 balanced=1 pad=1`.

#### Camera view presets

Four named views per save slot are stored in `world_settings.cfg`: `Ctrl+1–4` stores and `Shift+1–4` recalls through named actions, with `LB/RB + D-pad` on a pad. Recall eases ~250 ms through `UiMotion` and snaps under Reduced motion; empty slots are explicit. Contract: `CAMERA_PRESETS status=ok checks=94 save=1 recall=1 empty=1 persist=1 pad=1 instant=1`; [[102 - Settings and Accessibility]].

#### Objective-card persistence

The first-run objective card now keeps per-profile dismissal, completed rows, and Minimise/Expand state; Help → Reset objectives clears them behind a completion-only confirmation. Contract: `OBJECTIVE_CARD status=ok checks=39 rows=3 dismiss=1 reopen=1 persist=1 complete=1 reset=1 first=1`.

#### Main-menu Continue

**Continue** is a permanent first action in the main menu. With no save it is disabled and focus-skipped with the `No saved city yet` description; with saves it picks the newest readable slot by Age, falls through corrupt slots, and shows a localized `Name · population · time ago` summary. The picker's own `_resume_slot` path is reused. Contract: `MAIN_MENU status=ok buttons=8 focus=new_city checksum=… continue=1 disabled=1 newest=1 corrupt=1`.

#### Opt-in performance HUD

`F3` toggles a compact developer overlay with 1 s FPS/frame average and max, process RSS, draw calls, chunks, day/tick, and agent count while F4 materializes agents. It updates at 4 Hz on an allocation-free frame path, is per-profile, hidden from screen readers by default, off by default, and leaves the render checksum unchanged. Contract: `PERF_HUD status=ok checks=30 toggle=1 persist=1 throttle=1 noninteractive=1 bench=1`.

#### CIDR range bans

IP bans accept CIDR ranges alongside exact hosts: IPv4 and IPv6, host-route `/32`/`/128`, equivalent boundaries, expiry, and exact-key removal. Malformed prefixes (host bits set, too-wide masks) exit 2 with `ban.cidr_invalid`; removing an exact host leaves a covering range in force, and removing the range leaves exact hosts inside it intact. Contract: `CIDR_BANS status=ok v4=1 v6=1 boundary=1 expired=1 malformed=1 precedence=1`.

#### `--status` operational heartbeat

`townsmith-server --status [--json]` reads the listener's heartbeat file without connecting and prints version/commit, tick/day, clients, agents/cohorts, population, measured `tps`, save name/bytes/last-save time, and uptime. Missing or unreadable fields become `null`/`-` and exit 1 (`partial`); a stale heartbeat is flagged. Contract: `SERVER_STATUS status=ok …` / `SERVER_STATUS status=partial …`, and `SERVER_STATUS_SMOKE status=ok ok=1 partial=1 json=1 stale=1`; [[104 - Dedicated Server Runbook]] §2a.

#### Notification history centre

Every toast is appended to a bounded 50-entry in-memory history with severity, localized text, and the simulated day/clock; duplicates in the same simulated second collapse with a count. The pause overlay's **Notifications** panel is a scrollable, focus-trapped list with Clear all and an instant Reduced-motion open. History never enters the save file and resets on load/New City. Contract: `TOAST_CENTER status=ok checks=67 history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1`.

#### Accessible toast live regions

Toasts now announce through a 1×1 zero-alpha live region with an ordered 2 s queue: polite for info/completion and assertive for errors, with 2 s identical-text dedupe. An Off/Polite/Assertive per-profile toggle defaults to Polite; opening Notifications does not re-announce, and the region leaves the render checksum unchanged. Contract: `TOAST_A11Y status=ok checks=55 polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1`.

#### Notification category preferences

Five per-profile categories (Construction, Economy, Citizens/needs, Multiplayer/chat, System/errors) each choose Off, Banner, or Banner+history. The world sink reads the live `[notifications]` dictionary on the next toast, Banner skips the history row, and System/errors always records errors even with banners off. Category rows are EN/DE focus stops with Cancel/Reset/Save. Contract: `TOAST_PREFS status=ok checks=83 banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1`.

#### Per-pack fonts

A language pack may supply `font`, `fonts.body`, `fonts.display`, and up to four fallbacks. Valid fonts apply to the locale UI; an invalid or missing font is reported (`font_valid: false`) and the default is kept. An RTL pack keeps its own font and resolves Latin fallback per glyph. Contract: `PACK_FONTS status=ok checks=60 apply=1 fallback=1 invalid=1 rtl=1 default=1`.

#### First-hour guided build

A non-modal five-step card walks a new city from the first road through hut placement, construction commit, move-in, and the first residents, driven by real road/placement/construction/household state rather than scripted clicks. It is EN/DE, has bounded per-step screen-reader labels, takes focus on F11 or pad Back, reveals instantly under Reduced motion, persists Skip per profile, and its funds warning names the available loan or the cheaper Tent. Contract: `FIRST_HOUR status=ok checks=29 steps=5 road=1 hut=1 commit=1 finish=1 residents=1 skip=1 pad=1`.

#### Main-menu Settings

The main menu opens the same Settings panel the pause menu points at, before any city is loaded: display, audio, language, accessibility, and movement/rebind. Changes preview live, Save writes the active profile, Cancel restores, Esc returns focus to the button, and the world-only **Autosave** row is shown disabled with an explanation. Contract: `MENU_SETTINGS status=ok checks=22 open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1`.

#### Camera pointer settings

`[gameplay] camera_edge_scroll` and `camera_zoom_to_cursor` (both default Off) expose optional pointer camera behaviours: edge scroll pans from an 8 px screen-edge band with an interior dead zone, speed cap, and modal/text/drag blocking; zoom to cursor keeps the ground point under the pointer fixed inside the 10–420 m clamp. Both rows appear in the main-menu Settings overlay and the pause menu, are EN/DE localized and keyboard/pad reachable, and leave simulation, saves, and checksums untouched; Off/Off is the shipped camera. Contract: `CAMERA_SETTINGS status=ok checks=99 edge=1 zoom=1 deadzone=1 persist=1 menu=1 i18n=1`, `SETTINGS_ROWS status=ok checks=99 rows=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1 pause=1`; [[102 - Settings and Accessibility]].

#### Road drag-build

Roads can be drawn as a run: press-drag-release or two-click previews per-cell validity and live cost with one fixed 512-cell MultiMesh (no mesh rebuild), then commits one straight segment atomically through the charged bridge path. Esc, right-click, or pad B cancels; `Ctrl+Z` removes the run and refunds exactly the charged amount; invalid water/duplicate/overlap/unaffordable runs keep the run armed and change nothing. Contract: `ROAD_DRAG status=ok checks=10 preview=1 cost=1 atomic=1 cancel=1 undo=1 refund=1 pad=1`; [[46 - Road Network]].

#### Keybind conflict detection

A global catalog now checks every camera/build/editor/UI/system action in its context. A capture that would shadow another live action is refused and names the action; saved collisions appear in **Keybind conflicts** with a one-click reset, and headless boot prints one `KEYBIND_CONFLICTS status=ok conflicts=N` line. Contract: `KEYBIND_CONFLICTS status=ok checks=107 detect=1 refuse=1 list=1 reset=1 context=1 pad=1 boot=1`; [[102 - Settings and Accessibility]] §5.

#### Bulldoze with refunds

The bulldoze tool targets a placed building or road, draws a red outline, quotes the exact refund before confirmation, and applies demolition rules: early construction refunds escrowed installments, completed work refunds its ledger value, occupied homes displace residents through the normal path, and roads refund their charged segment. All refunds are authoritative through `Economy::refund_construction`. Contract: `BULLDOZE status=ok checks=24 early=1 late=1 escrow=1 road=1 occupied=1 cancel=1 ledger=1`; [[02 - Game Design]] §demolition.

#### Save thumbnails

Every successful save (pause Save, Save As, autosave, quick save) now captures a real 320×180 world thumbnail and stores the camera pose in `slot-N.info.json`. The picker and Save As rows show it; a corrupt image falls back to the placeholder; **Repair previews** regenerates only readable slots, and a focusable **Clear thumbnails** action removes the cache after confirmation. Saves and save checksums are unchanged. Contract: `SAVE_THUMBS status=ok checks=26 capture=1 show=1 fallback=1 repair=1 clear=1 stable=1`.

#### HUD time controls (D-021)

A bottom-centre HUD cluster shows `Day N · HH:MM` with Pause / 1× / 2× / 4×, a visible paused banner, default Space and 1/2/4 keys (rebindable per profile), and Back/A/D-pad on a pad. Single-player focus loss auto-pauses and never auto-resumes; pause freezes construction and citizen ticks while editing/removal still work. Server mode is read-only without `time.control`, exposes the vote affordance only when the host allows it, and admin presses emit the existing `time_control` commands; rebound keys route through the cluster with the same rules. Contracts: `TIME_CONTROLS status=ok checks=48 pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1` and `TIME_REBIND status=ok checks=91 default=1 capture=1 conflict=1 pause=1 speed1=1 speed2=1 speed4=1 persist=1 reset=1 export=1 controls=1 pad=1 i18n=1`; [[102 - Settings and Accessibility]].

#### Bug-report bundle

The pause menu gained **Report a problem**, which writes a bounded, atomic, redacted folder under `user://reports/<timestamp>/` with `manifest.json`, an optional screenshot, and consent-gated `save.json`/`log.txt`. Crash-report Off still allows a manifest-only bundle, Ask prompts once per bundle, and Always includes both; two unchanged-world bundles produce byte-identical manifests apart from the timestamp. Contract: `BUG_BUNDLE status=ok checks=118 write=1 manifest=1 redact=1 consent=1 bounds=1 pad=1 stable=1`; [[107 - Privacy and Crash Consent]] §8.

#### Mod pack requirements

Content manifests can declare exact requirements (`requires: ["ns:pack@1.2.0"]`). The manager resolves the transitive closure, auto-enables required packs, persists that closure, and refuses missing, version-mismatched, cyclic, and self-referential cases while treating `base` as a no-op. Disabling a required pack prompts to disable its dependents (Cancel keeps state); a D-034 world whose closed pack set would grow is refused with the existing content-mismatch identity error. Contract: `MOD_REQUIRES status=ok checks=53 closure=1 missing=1 version=1 cycle=1 disable=1 identity=1`.

#### Chunk rebuild budget (measurement only)

`scripts/bench_chunk_budget.sh --runs 3` flies the fixed `chunk_budget_v1` route and records per-frame chunk commits, p50/p95/max apply time, deferred/dropped counts, and queue depth. The 3-run baseline is p95 0.106 ms and max 0.506 ms over 92 rebuilds; the 2 ms default guard deferred 0 chunks, so no tuning was justified. The profiler is exposed in the streamer's developer `stats()` block, not as a permanent HUD row. Contract: `CHUNK_BUDGET status=ok frames=… rebuilt=92 p50=0.066 p95=0.106 max=0.506 dropped=0 budget_ms=2.000`; baseline `benchmarks/baselines/chunk_budget.json`; [[15 - Benchmarks]].

#### Photo mode

`P` (or pad **L3**) enters a photo mode that hides every HUD, overlay, and outline, freezes the simulation exactly like a pause, keeps the camera live, and refuses edits. `F12` writes `user://screenshots/<city>-<day>-<tick>.png` with a naming toast, excluding the hint and toast from the capture. Exit restores the exact prior visibility (including a hidden HUD), the perf-HUD preference, and the remembered 1×/2×/4× rate; entry and exit announce once through the zero-alpha live region. Contract: `PHOTO_MODE status=ok checks=15 hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1`; [[102 - Settings and Accessibility]].

#### Mayor build catalog

`Ctrl+B` (or the focusable HUD **Catalog** button above Bulldoze) opens a modal palette of all 20 starter blueprints from `starter_library(SEED)`, grouped Residential/Industry/Civic with localized name, category, age, age-lock availability, and HUD-formatted cost. The active starter is marked `Selected ·` and focused; Up/Down or the D-pad moves the gold ring, Enter/A selects an available row through the existing starter path (ghost/preview and HUD update; plain `B` still cycles the starter kit), and locked rows refuse locally with a localized reason. Esc/B closes without pausing and restores focus; photo mode hides it and blocks `Ctrl+B`; empty/failed catalogs show localized reasons; EN/DE labels differ and a11y names stay within 120 characters under pseudo expansion; Reduced motion reveals instantly. Selection is session state only and leaves store checksums and saves unchanged. Contract: `BUILD_CATALOG status=ok checks=<n> open=1 rows=20 select=1 locked=1 cost=1 close=1 pad=1 readonly=1 i18n=1`; `scripts/smoke_build_catalog.sh`; docs/100 B-77, docs/101, docs/102.

#### Process fixes

- **Conflict-marker merge.** A Wave 78 merge carried `<<<<<<<` markers into `docs/86`, `docs/101`, and `docs/104`. #910 removed them and added a `Conflict markers` CI job that scans tracked files with `grep -rIn -E '^(<<<<<<< |>>>>>>> )'` and fails with `CONFLICT_MARKERS status=error` (success prints `CONFLICT_MARKERS status=ok`). The local pre-push guard is `git grep -c '^<<<<<<< ' -- .` returning nothing. No blame is implied: the job now makes the failure impossible to merge unnoticed.
- **Integration train.** #905 (`chore/wave78-train`) landed the sixteen mutually-blocking Wave 78 PRs through one integration branch and one merge to master. Table-heavy docs and save/protocol edits were resolved once, the full gate ran once on the integrated tree instead of sixteen times on stale bases, and master stayed releasable between slices.
- **Windows temp-path test fix.** The server's corrupt-save stats test built its temp directory name from the test thread name, which contains `::` on Windows and is not a valid path component. The test now uses `townsmith_stats_<pid>` only, so it runs cross-platform without a Windows-only skip.

### Wave 87 environment settings rows (2026-12-26)

The shared Settings panel now exposes all three existing environment gameplay toggles as keyboard/gamepad focus stops with EN/DE labels and bounded screen-reader descriptions: **Day/night cycle**, **Weather visuals**, and **Weather affects simulation**. Each row reflects the live value, previews immediately (day/night pins noon, weather visuals hide/show rain and snow, weather affects simulation applies on the next simulated tick and stays neutral Off), restores on Cancel, resets with Reset defaults, and persists on Save beside the existing camera/toast choices under `[gameplay]` in the active profile's `settings.cfg`; the pause menu's audio save preserves them. Defaults stay On/On/On and leave save bytes, world checksums, and existing smoke markers unchanged. Contract: `ENV_SETTINGS_ROWS status=ok checks=33 daynight=1 weather=1 sim=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1` (`scripts/smoke_env_settings.sh`); docs/100 B-81, docs/101, docs/102.

### Wave 84–86 integration waves (2026-12-26)

The Wave 84–86 integration trains merged the following player-facing slices; each entry names the committed contract in [[101 - Phase 8 Release Readiness]] (details and follow-ups stay there).

- **Roads, terrain, and zoning** — one-way roads (`ONE_WAY_ROADS status=ok checks=10 set=1 reverse_blocked=1 two_way=1 arrow=1 persist=1 pad=1 i18n=1`), road surface tiers (`ROAD_TIER status=ok checks=<n> cycle=1 charge=1 upgrade=1 refund=1 funds=1 pad=1 i18n=1`), drag road runs (`ROAD_DRAG status=ok checks=10 preview=1 cost=1 atomic=1 cancel=1 undo=1 refund=1 pad=1`), freehand zone brush (`ZONE_BRUSH status=ok checks=<n> click=1 drag=1 batch=1 undo=1 invalid=1 pad=1`), per-settlement zone mix (`ZONE_MIX status=ok checks=<n> rows=4 empty=1 percent=1 multi=1 readonly=1 pad=1 i18n=1`), zone demand heat hints (`ZONE_HEAT status=ok checks=<n> empty=1 demand=1 legend=1 readonly=1 pad=1 i18n=1`), and the terraform brush (`TERRAFORM status=ok checks=57 preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1`).
- **Buildings and construction** — building details with construction/occupancy fields (`BUILDING_DETAIL status=ok checks=32 phases=1 crew=1 materials=1 occupancy=1 missing=1 pad=1 focus=1`) and per-network service rows (`BUILDING_SERVICES status=ok checks=40 water=1 power=1 waste=1 school=1 clinic=1 police=1 fire=1 missing=1 readonly=1 pad=1 i18n=1`), condition repair (`REPAIR_TOOL status=ok checks=<n> preview=1 charge=1 restore=1 funds=1 full=1 i18n=1`), material upgrades (`UPGRADE status=ok checks=<n> preview=1 apply=1 cost=1 funds=1 detail=1 pad=1 persist=1 i18n=1`), upgraded building visuals (`UPGRADE_VISUALS status=ok checks=<n> base=1 tier1=1 height=1 persist=1 pad=1 i18n=1`), one-step building move (`BUILDING_MOVE status=ok checks=45 move=1 id=1 overlap=1 undo=1 cost=0 pad=1 i18n=1`), construction phase visuals (`CONSTRUCTION_VISUALS status=ok checks=<n> sites=2 foundation_meshes=<n> structure_meshes=<n> placement_checksum=<hex>`), stalled-site hints (`STALLED_SITES status=ok checks=<n> detect=1 dedupe=1 resume=1 clear=1 pref=1 focus=1 i18n=1`), and completion announcements (`CONSTRUCTION_A11Y status=ok checks=48 single=1 batch=1 pref=1 dup=0 i18n=1`).
- **City economy and overlays** — population milestone rewards (`MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1`), achievements and claims (`ACHIEVEMENTS status=ok checks=92 earn=1 claim=1 locked=1 persist=1 pad=1 i18n=1`), festivals and markets (`EVENTS_PANEL status=ok checks=100 schedule=1 cancel=1 active=1 pad=1 persist=1 i18n=1`), event markers and countdown (`EVENT_MARKERS status=ok checks=<n> upcoming=1 active=1 countdown=1 clear=1 persist=1 pad=1 i18n=1`), land value and rent (`LAND_VALUE_UI status=ok checks=<n> open=1 rows=1 signals=1 pad=1 persist=1 i18n=1`), tourism readout and markers (`TOURISM status=ok checks=76 visitors=1 overnight=1 spend=1 empty=1 persist=1 i18n=1`; `TOURISM_MARKERS status=ok checks=<n> markers=1 empty=1 legend=1 readonly=1 pad=1 i18n=1`), police (`POLICE status=ok checks=<n> cover=1 crime=1 tax=1 neutral=1 persist=1 i18n=1`), fire (`FIRE_SERVICE status=ok checks=55 cover=1 risk=1 extinguish=1 uncovered=1 persist=1 i18n=1`), health (`HEALTH status=ok checks=46 clinic=1 sick=1 recover=1 neutral=1 persist=1 i18n=1`), waste (`WASTE status=ok checks=47 generate=1 landfill=1 recycle=1 hygiene=1 persist=1 i18n=1`), education (`EDUCATION status=ok checks=23 cover=1 capacity=1 qualify=1 decay=1 neutral=1 i18n=1`), and budget breakdown (`BUDGET_BREAKDOWN status=ok checks=103 income=4 expense=6 total=1 expand=1 empty=1 pad=1 period=1 zones=1`).
- **Transit, coverage, and accessibility overlays** — bus line tool (`BUS_UI status=ok checks=<n> arm=1 stops=1 commit=1 charge=1 riders=1 remove=1 pad=1 i18n=1`), bus stop markers and riders (`BUS_MARKERS status=ok checks=76 stops=1 riders=1 stable=1 reduced=1 readonly=1 pad=1 i18n=1`), footpath/shortcut tool (`PEDESTRIAN_UI status=ok checks=85 arm=1 preview=1 commit=1 shortcut=1 charge=1 remove=1 persist=1 pad=1 i18n=1`) and overlay (`PEDESTRIAN_OVERLAY status=ok checks=72 paths=1 shortcut=1 legend=1 readonly=1 pad=1 i18n=1`), utility lines (`UTILITY_LINES status=ok checks=<n> water=1 power=1 skip=1 toggle=1 readonly=1 i18n=1`), service coverage (`SERVICE_OVERLAY status=ok checks=<n> sites=<n> served=<n> unserved=<n> none=<n> legend=1 a11y=1 locale=1 dismiss=1 readonly=1`), demand hints (`DEMAND_HINTS status=ok checks=<n> hints=1 off=1 empty=1 both=1 jobs=1 legend=1 pad=1`), traffic heatmap (`TRAFFIC_OVERLAY status=ok checks=72 metric=1 peak=1 empty=1 unavailable=1 legend=1 pad=1`), road-access diagnostics overlay (`ROAD_ACCESS status=ok checks=125 connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1`), read-only data table (`DATA_TABLE status=ok checks=<n> empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1`), and the minimap with zoom/pan and click recentre (`MINIMAP status=ok checks=<n> roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1`; `MINIMAP_VIEW status=ok checks=<n> zoom=1 clamp=1 pan=1 reset=1 layers=1 pad=1`; `MINIMAP_RECENTRE status=ok checks=<n> click=1 clamp=1 outside=0 readonly=1 pad=1 i18n=1`).
- **Shell, settings, photos, and guidance** — Mayor build catalog (`BUILD_CATALOG status=ok checks=<n> open=1 rows=20 select=1 locked=1 cost=1 close=1 pad=1 readonly=1 i18n=1`), district policy editor rates/funding (`DISTRICT_POLICY_UI status=ok checks=68 res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1`), policy presets (`POLICY_PRESETS status=ok checks=55 residential=1 commercial=1 industrial=1 balanced=1 custom=1 cancel=1 pad=1 i18n=1`), service funding percent (`POLICY_SERVICE_FUNDING status=ok percent=1 bridge=1`), tax sliders (`TAX_SLIDERS status=ok checks=38 res=1 com=1 ind=1 clamp=1 cancel=1 persist=1 projection=1 pad=1`), camera pointer settings (`CAMERA_SETTINGS status=ok checks=99 edge=1 zoom=1 deadzone=1 persist=1 menu=1 i18n=1`; `SETTINGS_ROWS status=ok checks=99 rows=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1 pause=1`), environment settings rows (`ENV_SETTINGS_ROWS status=ok checks=33 daynight=1 weather=1 sim=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1`), procedural sound cues (`SOUND_CUES status=ok checks=<n> synth=1 ui=1 place=1 error=1 completion=1 mute=1 off=1 persist=1 pause=1 readonly=1 pad=1 i18n=1`), day/night and night window lights (`DAY_NIGHT status=ok checks=15 noon=1 dusk=1 night=1 floor=1 off=1 frozen=1 persist=1`; `NIGHT_LIGHTS status=ok checks=<n> noon=1 midnight=1 construction=1 dim=1 off=1 stable=1`), weather visuals/wind/simulation (`WEATHER status=ok checks=55 clear=1 rain=1 snow=1 clamp=1 toggle=1 deterministic=1 readonly=1 i18n=1`; `WEATHER_WIND status=ok checks=14 deterministic=1 bounded=1 neutral=1 rain=1 snow=1 day=1 season=1 seed=1 freeze=1 readonly=1 max_speed=5.0`; `WEATHER_SIM status=ok checks=10 rain=1 winter=1 neutral=1 determinism=1 toggle=1 i18n=1 summary=1`), photo lens/gallery/time scrub (`PHOTO_LENS status=ok checks=8 fov=1 tilt=1 clamp=1 restore=1 i18n=1`; `PHOTO_GALLERY status=ok checks=11 capture=1 list=1 nav=1 delete=1 cancel=1 corrupt=1 pad=1 i18n=1`; `PHOTO_TIME status=ok checks=11 day=1 night=1 readonly=1 restore=1 capture=1 i18n=1 pad=1`), next-steps tutorial tools (`TUTORIAL_TOOLS status=ok checks=76 steps=5 show_me=1 done=1 persist=1 reset=1 pad=1 i18n=1`), citizen job/absence details (`CITIZEN_DETAIL status=ok checks=<n> hidden=1 select=1 fields=1 missing=1 close=1 pad=1 readonly=1 i18n=1`; `CITIZEN_ASSIGN status=ok checks=43 job=1 commute=1 unassigned=1 pad=1 i18n=1`), and the per-second UI refresh guard (`UI_PERF status=ok checks=<n> closed=1 throttle=1 stable=1 render=1 pad=1 i18n=1`).

### Wave 88 integration wave (2026-12-28)

The Wave 88 integration train merged twenty player-facing slices; details and follow-ups stay in [[101 - Phase 8 Release Readiness]] and the manual routes in [[100 - Manual Test Checklist]] B-120 through B-139.

- **Ages, dashboard, and guidance** — F1 **Age roadmap** (`AGE_ROADMAP status=ok checks=148 rows=5 current=1 next=1 locked=1 empty=1 readonly=1 pad=1 i18n=1`, B-120), one-shot upward **Age transition** announcements with load baseline/preferences (`AGE_TRANSITION status=ok checks=114 edge=1 baseline=1 once=1 jump=1 pref=1 history=1 readonly=1 i18n=1`, B-121), and the focusable F1 **Sections** quick-jump index (`DASHBOARD_INDEX status=ok checks=189 open=1 jump=1 wrap=1 missing=1 pad=1 readonly=1 i18n=1`, B-122).
- **City growth, policy, and context** — opt-in per-profile automatic zone growth on one ready cell per simulated day (`ZONE_AUTO_GROW status=ok checks=229 default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1`, B-123), saved named district policy presets (`POLICY_PRESETS_SAVE status=ok checks=138 save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1`, B-124), and building-card settlement/policy/land-value context (`BUILDING_CONTEXT status=ok checks=59 settlement=1 district=1 policy=1 land=1 empty=1 missing=1 readonly=1 pad=1 i18n=1`, B-125).
- **Feedback, overlays, and search** — notification history fly-to rows (`NOTIFICATION_ACTIONS status=ok checks=172 anchor=1 activate=1 disabled=1 stale=1 pad=1 reduced=1 readonly=1 i18n=1`, B-126), F1 **City events** summary (`EVENTS_SUMMARY status=ok checks=126 active=1 upcoming=1 order=1 empty=1 countdown=1 pad=1 readonly=1 i18n=1`, B-130), district-grouped completion bursts (`COMPLETION_GROUPS status=ok checks=124 single=1 group=1 outside=1 order=1 cap=1 pref=1 baseline=1 readonly=1 i18n=1`, B-131), bounded stalled-chip grouping (`STALLED_CHIP_GROUP status=ok checks=62 small=1 large=1 cycle=1 clamp=1 bounded=1 pref=1 photo=1 pad=1 readonly=1 i18n=1`, B-132), F1 construction queue with camera jumps (`CONSTRUCTION_QUEUE status=ok checks=139 rows=1 order=1 stalled=1 cap=1 jump=1 empty=1 photo=1 pad=1 readonly=1 i18n=1`, B-136), `Ctrl+F` building search (`LOCATE_BUILDING status=ok checks=285 open=1 search=1 filter=1 order=1 jump=1 empty=1 pad=1 readonly=1 i18n=1`, B-137), and a fifth minimap **Districts** layer (`MINIMAP_DISTRICTS status=ok checks=353 districts=1 settlements=1 legend=1 cycle=1 empty=1 pad=1 readonly=1 i18n=1`, B-129).
- **Locale, profiles, input, and simulation** — pack-supplied number formats (`PACK_NUMBERS status=ok checks=116 default=1 custom=1 negative=1 invalid=1 fallback=1 remove=1 i18n=1 readonly=1`, B-127), main-menu profile picker with persisted `user://profile.cfg` (`PROFILE_PICKER status=ok checks=22 show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1`, B-128), rebindable gamepad buttons for nine non-movement actions (`GAMEPAD_REBIND status=ok checks=69 default=1 capture=1 persist=1 conflict=1 cancel=1 reset=1 live=1 overlay=1 isolate=1 readonly=1 i18n=1`, B-135), one-way segment reversal and live route recalculation (`ONE_WAY_RECALC status=ok checks=12 forward=1 reverse=1 invalidate=1 live=1 persist=1 readonly=1`, B-133), and authoritative server `move_building` (`SERVER_MOVE status=ok placed=1 incomplete=1 moved=1 overlap=1 policy=1 funds=1 unauthorized=1 save=1 reload=1 checksum=21d7e8ec04543c94`, B-134; the Godot multiplayer placement-tool wiring followed in #1333 with `MP_PLACE_UI_MOVE_SMOKE`, while a production move UI remained a follow-up and the server completion gate followed later).
- **Audio and RTL** — procedural UI/city sound cues with per-profile On/Off and volume/mute gating (`SOUND_CUES status=ok checks=101 synth=1 ui=1 place=1 error=1 completion=1 mute=1 off=1 persist=1 pause=1 readonly=1 pad=1 i18n=1` + `SOUND_CUES_SYNTH cues=8 rate=22050 total_bytes=71006 max_ms=390 hash=5c2a4849`, B-138) and world HUD/dashboard RTL mirroring under `UiDirection` (`RTL_WORLD_HUD status=ok checks=339 hud=1 dashboard=1 chips=1 toast=1 panel=1 switch=1 pad=1 layout=1 readonly=1 i18n=1`, B-139).

### Wave 89 integration wave (2026-12-29)

The Wave 89 integration train merged twenty player-facing slices; details and follow-ups stay in [[101 - Phase 8 Release Readiness]] and the manual routes in [[100 - Manual Test Checklist]] B-140 through B-159.

- **Construction and economy** — per-site construction ETA (`CONSTRUCTION_ETA status=ok checks=24 active=1 stalled=1 unknown=1 duration=1 i18n=1 readonly=1`, B-140), partial loan repayment flow (`LOAN_PARTIAL status=ok checks=416 partial=1 default=1 refuse=1 persist=1 pad=1 i18n=1`, B-149), and richer event summaries with cost/attendance/happiness/day details (`EVENTS_SUMMARY status=ok checks=160 active=1 upcoming=1 order=1 empty=1 countdown=1 pad=1 readonly=1 i18n=1` + `EVENTS_SUMMARY_EFFECTS status=ok checks=160 attendance=1 revenue=1 happiness=1 days=1 fallback=1 pad=1 i18n=1`, B-151).
- **Overlays, rendering, and performance** — bounded construction overlay budget (`CONSTRUCTION_BUDGET status=ok checks=69 budget=256 distance=1 modest=1 nearest=1 tie=1 truncated=1 camera=1 stale=1 leak=1 readonly=1`, B-143), photo-gallery thumbnail cache (`PHOTO_GALLERY_CACHE status=ok checks=25 grid24=1 reopen=1 bound=1 mtime=1 size=1 delete=1 corrupt=1 missing=1 access=1`, B-144), F7 land-value heatmap (`LAND_VALUE_HEATMAP status=ok checks=320 ramp=1 legend=1 empty=1 outlier=1 pad=1 readonly=1 i18n=1 cells=1 cache=1 fallback=1`, B-158), and district zone-mix readouts (`DISTRICT_ZONE_MIX status=ok checks=44 rows=4 empty=1 rounding=1 sum=1 multi=1 select=1 pad=1 i18n=1 readonly=1`, B-152).
- **Shell, accessibility, and navigation** — city event venue picker (`EVENT_LOCATION status=ok checks=43 default=1 pick=1 cancel=1 focus=1 invalid=1 i18n=1`, B-141), per-profile sound-cue volume slider (`SOUND_CUE_VOLUME status=ok checks=27 default=1 clamp=1 persist=1 isolate=1 apply=1 zero=1 off=1 ui=1 pad=1 i18n=1`, B-142), advisor warning dismissal (`ADVISOR_DISMISS status=ok checks=138 dismiss=1 isolate=1 rearm=1 focus=1 pad=1 i18n=1`, B-148), profile deletion with confirmation (`PROFILE_DELETE status=ok checks=39 confirm=1 refuse=1 remove=1 refresh=1 pad=1 i18n=1`, B-150), notification focus anchors (`NOTIFICATION_FOCUS status=ok checks=163 target=1 missing=1 global=1 pad=1 readonly=1 i18n=1`, B-154), and notification history filters (`NOTIFICATION_FILTER status=ok checks=172 category=1 severity=1 empty=1 pad=1 focus=1 i18n=1`, B-155).
- **Localization, content, server, and editor** — RTL blueprint editor and RTL settlement/policy editors (`RTL_EDITOR status=ok checks=802 root=1 mirror=1 modals=1 state=1 pad=1 layout=1 switch=1 readonly=1 i18n=1`, `RTL_EDITORS status=ok checks=513 policy=1 settlement=1 rtl=1 en=1 pad=1 i18n=1`, B-145/B-146), pack-supplied date/clock token formats (`PACK_DATES status=ok checks=163 default=1 override=1 reject=1 hud=1 rtl=1 i18n=1`, B-147), crime/police per-settlement breakdown (`CRIME_SETTLEMENTS status=ok checks=135 coverage=1 crime=1 empty=1 pad=1 readonly=1 i18n=1`, B-153), server status PID liveness/TPS trend (`SERVER_STATUS_SMOKE status=ok ok=1 partial=1 json=1 stale=1`, B-156), `save inspect --content-dir` validation (`SAVE_CONTENT status=ok|missing|mismatch`, B-157), and editor recent materials (`EDITOR_RECENT_MATERIALS status=ok checks=38 empty=1 order=1 dedupe=1 cap=1 select=1 pad=1 i18n=1`, B-159).

### Wave 90 integration wave (2026-12-30)

The Wave 90 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-160–B-179 in [[100 - Manual Test Checklist]].

- **RTL and navigation** — mirrored connected settlement screen (`RTL_SETTLEMENT_SCREEN checks=1170`, B-160), mirrored standalone chat panel (`RTL_CHAT_PANEL checks=324`, B-161), minimap sixth Transit layer (`MINIMAP_TRANSIT status=ok checks=178 lines=2 cycle=1 empty=1 color=1 coordinates=1 pad=1 readonly=1 i18n=1`, B-162), and keybind import picker (`KEYBIND_IMPORT_PICKER checks=47`, B-167).
- **Persistence and accessibility** — per-profile advisor acknowledgements/history (`ADVISOR_HISTORY checks=177`, B-163), persisted notification unread/acks (`NOTIFICATION_UNREAD checks=144`, `NOTIFICATION_ACK checks=144`, B-164), save slot metadata rows (`SLOT_METADATA checks=27`, `SLOT_METADATA_WRITE checks=24`, B-171), persisted editor recent materials (`EDITOR_RECENT_PERSIST`, B-174), live controls filter (`CONTROLS_FILTER checks=251`, B-172), and locate kind/age filters (`LOCATE_FILTER checks=360`, B-173).
- **Simulation tools and rendering** — bus line name/service editor (`TRANSIT_LINE_EDIT checks=54`, B-168), deterministic wet-surface shading (`WET_SURFACE checks=35`, B-169), bounded terraform undo stack (`TERRAFORM_UNDO_STACK checks=47`, B-175), bounded pedestrian undo (`PEDESTRIAN_UNDO_STACK checks=158`, B-176), selectable road width (`ROAD_WIDTH checks=111`, B-178), and construction queue status filter (`CONSTRUCTION_FILTER checks=42`, B-179).
- **Server, data, and multiplayer** — ban `created_by` attribution (B-170), overlay data-table Copy/Export TSV (`DATA_TABLE_EXPORT checks=182`, B-165), photo gallery preview slideshow (`PHOTO_GALLERY_SLIDESHOW checks=54`, B-166), and multiplayer debug client `move_building` wiring (`MP_MOVE_SMOKE status=ok ...`, B-177).

### Wave 91 integration wave (2026-12-31)

The Wave 91 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-180–B-199 in [[100 - Manual Test Checklist]].

- **Server and content safety** — bounded per-IP failed handshake/auth attempt budget (10 per 60 s, canonical IPv4-mapped keying, `auth.rate_limited`; D-054/Q-132, B-180), opt-in `--accept-missing-content` read-only world load with `content_read_only` save/mutation refusal (`SERVER_CONTENT_READ_ONLY`; B-181), read-only local content-mismatch screen (`LOCAL_CONTENT_MISMATCH checks=104`; B-183), and offline `save diff` CLI (`SAVE_DIFF`; B-182).
- **Accessibility and RTL** — color-mode-aware world overlay/marker palettes with Off exact (`OVERLAY_PALETTE checks=497`, B-186), RTL benchmark/report screens (`RTL_BENCHMARK_SCREENS checks=2224`, B-184), and RTL mod manager (`RTL_MOD_MANAGER checks=1182`, B-185).
- **Search, filters, and sorting** — achievements status filters (`ACHIEVEMENTS_FILTER checks=226`, B-187), locate sort modes (`LOCATE_SORT checks=188`, B-188), notification text search (`NOTIFICATION_SEARCH checks=183`, B-189), overlay data-table row filter with filtered TSV export (`DATA_TABLE_FILTER checks=205`, B-190), research tree search (`RESEARCH_SEARCH checks=266`, B-191), events kind filter (`EVENTS_KIND_FILTER checks=282`, B-192), photo gallery sort (`PHOTO_GALLERY_SORT checks=92`, B-193), settings live search (`SETTINGS_SEARCH checks=50`, B-194), catalog sort (`CATALOG_SORT checks=237`, B-195), and land value sort (`LAND_VALUE_SORT checks=211`, B-199).
- **World and operations** — civic/industrial night lights (`NIGHT_LIGHTS_EXPANDED checks=40`, B-196), bus line editor delete with Cancel-first confirmation (`BUS_LINE_DELETE checks=45`, B-197), and `--status` save-storage footprint (`SERVER_STATUS_SMOKE`, B-198).


### Wave 92 integration wave (2026-12-31)

The Wave 92 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-200–B-219 in [[100 - Manual Test Checklist]].

- **Overlays, RTL, and world presentation** — minimap color-mode palettes (`MINIMAP_COLOR_MODE checks=519`, B-200), per-layer minimap legend (`MINIMAP_LEGEND checks=3188`, B-201), minimap one-way arrows (`MINIMAP_ONEWAY checks=139`, B-216), RTL multiplayer time-vote/placement panels (`RTL_MP_PANELS checks=2252`, B-202), and deterministic weather wind row (`WEATHER_WIND_ROW checks=130`, B-215).
- **Copy, export, filters, and sorting** — controls reference TSV Copy/Export (`CONTROLS_COPY_EXPORT checks=212`, B-203), notification history TSV Copy/Export (`NOTIFICATIONS_EXPORT checks=184`, B-204), budget breakdown TSV export (`BUDGET_EXPORT checks=111`, B-209), construction queue sort (`CONSTRUCTION_SORT checks=114`, B-205), service staffing filter (`SERVICE_STAFFING_FILTER checks=378`, B-206), research status filter (`RESEARCH_STATUS_FILTER checks=302`, B-207), production site filter (`PRODUCTION_FILTER checks=174`, B-208), and locate district/settlement filters (`LOCATE_DISTRICT_FILTER checks=224`, B-210).
- **Settings, profiles, and simulation tools** — safe local profile rename (`PROFILE_RENAME checks=67`, B-211), versioned settings export/import (`SETTINGS_EXPORT_IMPORT checks=116`, B-212), custom loan borrow flow (`LOAN_BORROW checks=409`, B-213), and bus line duplicate (`BUS_LINE_DUPLICATE checks=63`, B-214).
- **Server operations** — extended `--verify-all --json` counts/errors/usage (`VERIFY_ALL_JSON_SMOKE`, B-217), status content/auth identity (`SERVER_STATUS_IDENTITY_SMOKE`, B-218), and read-only journal summary CLI (`JOURNAL_SUMMARY_SMOKE`, B-219).

### Wave 93 integration wave (2026-12-20)

The Wave 93 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-220–B-233 / E-12–E-15 in [[100 - Manual Test Checklist]].

- **Server, accounts, and content CLI** — parked pre-auth peer-IP race fixed so banned-IP eviction cannot lose a closed-parked connection's listener-assigned IP; offline account list/remove/set-role CLI (`SERVER_ACCOUNT_LIST`/`REMOVE`/`ROLE`, E-12); deterministic `--ban-list --json` (E-13); `--verify-save --json` (E-14); and JSON output for `--check-content-registry` / `--check-content-packs` (E-15).
- **Minimap and world presentation** — Base construction-site markers (`MINIMAP_CONSTRUCTION checks=107`, B-223) and seventh Events layer with active/upcoming markers (`MINIMAP_EVENTS checks=118`, B-224); transit operating-hours schedules in the bus line editor and model (`TRANSIT_LINE_EDIT checks=61`, B-220).
- **Copy/export, sorting, and filters** — research TSV export (`RESEARCH_EXPORT checks=94`, B-226), construction queue TSV export (`CONSTRUCTION_QUEUE_EXPORT checks=109`, B-227), district budget TSV export (`DISTRICT_BUDGET_EXPORT checks=42`, B-228), events summary TSV export (`EVENTS_SUMMARY_EXPORT checks=43`, B-230), land value TSV export (`LAND_VALUE_EXPORT checks=220`, B-231), production site sort (`PRODUCTION_FILTER checks=223`, B-225), and save-slot Saved sort (`SLOT_SORT`, B-222).
- **Settings, profiles, and editor** — per-profile settings export paths (`SETTINGS_EXPORT_IMPORT`, B-233), editor Clear recent materials with confirmation (`EDITOR_RECENT_MATERIALS checks=49`, B-232), photo gallery confirmed Delete all (`PHOTO_GALLERY_DELETE_ALL checks=55`, B-229), and persisted advisor per-warning mutes (`ADVISOR_MUTE checks=224`, B-221).

### Wave 94 integration wave (2026-12-20)

The Wave 94 integration train merged nineteen further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-234–B-249 / E-16–E-18 in [[100 - Manual Test Checklist]].

- **Copy/export and sorting** — deterministic TSV Copy/Export actions for production sites (`PRODUCTION_EXPORT checks=151`, B-234), service staffing (`SERVICE_STAFFING_EXPORT checks=172`, B-235), locate (`LOCATE_EXPORT checks=205`, B-236), city events (`EVENTS_EXPORT checks=87`, B-238), maintenance preview (`MAINTENANCE_EXPORT checks=85`, B-239), happiness breakdown (`HAPPINESS_EXPORT checks=131`, B-241), zone mix (`ZONE_MIX_EXPORT checks=150`, B-242), zone growth (`ZONE_GROWTH_EXPORT checks=264`, B-244), season weather (`SEASON_EXPORT checks=325`, B-246), and age roadmap (`AGE_ROADMAP_EXPORT checks=99`, B-248); achievements sort modes (`ACHIEVEMENTS_SORT checks=303`, B-237) and budget breakdown sort modes (`BUDGET_SORT checks=138`, B-240).
- **Minimap, editor, blueprints, and photos** — focusable minimap Zoom +/−/Reset controls with keyboard zoom/reset (`MINIMAP_ZOOM checks=387`, B-245), editor controls-help live filter (`EDITOR_HELP_FILTER checks=195`, B-243; editor table 357 keys), blueprint browser Copy details (`BLUEPRINT_COPY_DETAILS checks=74`, B-247), and photo gallery Copy path (`PHOTO_COPY_PATH checks=55`, B-249).
- **Server and tooling** — offline account `--account-add --role viewer|mayor|admin` provisioning, ban-mutation `--json` output, and deterministic support-bundle `manifest.json` (`REPO_TOOLING_SMOKE checks=87`; E-16–E-18, docs/83/103/104).

### Wave 95 integration wave (2026-12-21)

The Wave 95 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-250–B-264 / E-19–E-23 in [[100 - Manual Test Checklist]].

- **Copy/export, filters, and sorting** — deterministic TSV Copy/Export actions for achievements (`ACHIEVEMENTS_EXPORT checks=110`, B-250), loans/debt (`LOANS_EXPORT checks=90`, B-251), demand (`DEMAND_EXPORT checks=523`, B-252), advisor (`ADVISOR_EXPORT checks=94`, B-253), build catalog (`BUILD_CATALOG_EXPORT checks=168`, B-254), citizen details (`CITIZEN_DETAIL_EXPORT checks=83`, B-255), building details (`BUILDING_DETAIL_EXPORT checks=76`, B-256), minimap legend/status (`MINIMAP_EXPORT checks=108`, B-257), blueprint browser (`BLUEPRINT_EXPORT checks=125`, B-260), chat transcript (`CHAT_COPY checks=65`, B-261), server status snapshot (`SERVER_STATUS_COPY checks=49`, B-262), dashboard sections index (`DASHBOARD_INDEX_EXPORT checks=130`, B-263), and time-vote status (`TIME_VOTE_COPY checks=56`, B-264); mod manager pack filter (`MOD_MANAGER_FILTER checks=69`, B-258); and editor Library popup Copy hash (`EDITOR_LIBRARY_COPY_HASH checks=78`, B-259; editor table 365 keys).
- **Server and tooling JSON output** — `--journal-check --json` with bounded errors/strict flags and unchanged text/read-only behavior (E-19), `--account-add --json` with secret-free schema and strict flags (E-20), `scripts/version.sh --json` (E-21), `scripts/compare_bench.py --json` with 24-case self-test (E-22), and `scripts/smoke_m0_list.sh --json` with drift/error JSON and 14-case self-test (E-23).

### Wave 96 integration wave (2026-12-21)

The Wave 96 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-265–B-276 / E-24–E-31 in [[100 - Manual Test Checklist]].

- **Copy/export and sorting** — deterministic TSV Copy/Export actions for the policy editor (`POLICY_EXPORT checks=46`, B-265), district panel (`DISTRICT_PANEL_EXPORT checks=213`, B-266), bus line editor (`BUS_LINE_EXPORT checks=165`, B-267), photo gallery metadata (`PHOTO_METADATA_EXPORT checks=70`, B-268), save slots (`SAVE_SLOTS_EXPORT checks=145`, B-269), settings rows (`SETTINGS_EXPORT checks=55`, B-270), campaign objectives (`CAMPAIGN_OBJECTIVES_EXPORT checks=82`, B-271), and mod manager pack detail (`MOD_DETAIL_EXPORT checks=72`, B-276); notification history sort modes (`NOTIFICATION_SORT checks=144`, B-272), research panel sort modes (`RESEARCH_SORT checks=238`, B-273), overlay data table column sort (`DATA_TABLE_SORT checks=155`, B-274), and events calendar sort modes (`EVENTS_SORT checks=90`, B-275).
- **Server and tooling JSON output** — pseudo-locale audit (`--json`, self-test 37), content schema (`28`), playtest report (`27`), save goldens (`7`), support-bundle JSON summary (`REPO_TOOLING_SMOKE checks=87`; E-24), `townsmith-server --version --json` with five integration tests (E-25), `check_mod_sandbox.sh --json` with an 18-case self-test (E-26), and `check_example_mod.sh --json` with a 24-case self-test (E-27); the remaining script JSON modes are E-28–E-31.

### Wave 97 integration wave (2026-12-22)

The Wave 97 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-277–B-284 / E-32–E-39 in [[100 - Manual Test Checklist]].

- **Editor and authoring** — sparse chunked volume storage lifts the editor to 512×256×512 cells with per-chunk allocation (`EDITOR_LARGE_VOLUME checks=22`, B-284); blueprint dependency activation resolves declared library dependencies deterministically and activates them session-only (`BLUEPRINT_DEPS checks=88`, B-283); the photo gallery gains a persistent bounded L2 thumbnail cache (`PHOTO_THUMB_CACHE checks=14`, B-282).
- **Copy/export and sorting** — time-vote Copy/Export TSV (`TIME_VOTE_EXPORT checks=76`, B-277), settlement-screen Copy/Export TSV (`SETTLEMENT_SCREEN_EXPORT checks=55`, B-281), and sort modes for loans (`LOANS_SORT checks=53`, B-278), maintenance (`MAINTENANCE_SORT checks=65`, B-279), and seasons (`SEASON_SORT checks=119`, B-280).
- **Tooling JSON output** — `check_locale.sh` (self-test 10), `check_save_migration.sh` (7), `check_metropolis_gate.py` (17), `smoke_m0.sh` (12), `bench_core.sh` (16, now honoring `CARGO_TARGET_DIR`), `run_standalone_ui_smokes.sh` (17), `run_m0_smokes.sh` (17), and `bench_godot.sh` (18) each keep their text contract and add a strict machine-readable mode; E-32–E-39.
- **Docs and decisions** — D-055 is proposed for TLS channel binding on resume tokens (Q-131 stays open); Q-129's exact read-only simulation freeze list is recorded in [[93 - Live Content and Save Identity]]; docs/00, 08, 79, and 99 are reconciled to current master.

### Wave 98 integration wave (2026-12-22)

The Wave 98 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-285–B-293 / E-40–E-45 in [[100 - Manual Test Checklist]].

- **Editor and production** — the editor chunk mesh samples an authored palette atlas with per-face UVs (`EDITOR_SURFACE checks=11`, B-291); workshop recipes add processed goods with input stalls, worker/condition scaling and additive save fields (`PRODUCTION_PANEL ... recipe=1`, B-293); the photo thumbnail cache gains a global 8-shard/32 MiB sweep (`PHOTO_THUMB_CACHE checks=20`, B-292).
- **Copy/export and sorting** — settlement editor (`SETTLEMENT_EDITOR_EXPORT checks=55`), notification history (`TOAST_EXPORT checks=91`), bus lines overview (`BUS_LINES_EXPORT checks=135`), and advisor history (`ADVISOR_HISTORY_EXPORT checks=51`) Copy/Export TSV; age roadmap (`AGE_ROADMAP_SORT checks=98`) and happiness breakdown (`HAPPINESS_SORT checks=119`) sort modes.
- **Tooling JSON output** — `frame_gate.sh` (14), `frame_probe.sh` (14), `package_build.sh` (11), `playtest_session.sh` (10) / `full_playtest_session.sh` (9), `restore_drill.sh` (4), and `check_metropolis_gate.sh` pass-through (4); `scripts/check.sh` now runs all Wave 97-98 self-tests.
- **Docs, decisions, and the render gate** — D-056 proposes offline content rebinds and the D-036/D-037 migration matrix is planned; docs/105 and docs/101 are reconciled; and D-057 accepts the RTX 4080 extrapolation as the M5 render-gate planning estimate (586 FPS average on the box fixture; even a 10x slowdown clears the 30/22/15 thresholds), while the formal gate remains open on 3060-class hardware.

### Wave 99 integration wave (2026-12-22)

The Wave 99 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-294–B-305 / E-46–E-51 in [[100 - Manual Test Checklist]].

- **Copy/export and sorting** — deterministic TSV Copy/Export for the bus lines sort (`BUS_LINES_SORT checks=68`), district policy editor (`DISTRICT_POLICY_EXPORT checks=143`), minimap legend key (`MINIMAP_LEGEND_EXPORT checks=69`), placement stats (`PLACEMENT_STATS_EXPORT checks=64`), camera view presets (`CAMERA_PRESETS_EXPORT checks=102`), chat panel (`CHAT_EXPORT checks=66`), overlay palette (`OVERLAY_PALETTE_EXPORT checks=763`), keybind profiles (`KEYBIND_PROFILES_EXPORT checks=43`), and language packs (`LANGUAGE_PACKS_EXPORT checks=32`); sort modes for advisor history (`ADVISOR_HISTORY_SORT checks=76`), events summary (`EVENTS_SUMMARY_SORT checks=47`), and demand (`DEMAND_SORT checks=73`).
- **Tooling JSON output** — `crash_report.sh --json` (self-test 15), `privacy_consent.sh --json`, `soak_session.sh --json`, `soak_24h.sh --json`, `metropolis_gate_summary.py --json` (self-test 15), and `assemble_gate_result.sh --json` (self-test 23), each with strict flags, deterministic objects, bounded errors, and unchanged text output.
- **Docs** — open-question statuses reconciled (Q-002 clarified, Q-131 records proposed D-055) and the ADR index restored to match D-031's recorded Proposed status.

### Wave 100 integration wave (2026-12-22)

The Wave 100 integration train merged twenty further slices; details, markers, and follow-ups stay in [[101 - Phase 8 Release Readiness]] and manual routes B-306–B-318 / E-52–E-56 in [[100 - Manual Test Checklist]].

- **Copy/export and sorting** — TSV Copy/Export for server status (`SERVER_STATUS_EXPORT checks=66`), resource packs (`RESOURCE_PACKS_EXPORT checks=40`), mod selection (`MOD_SELECTION_EXPORT checks=79`), keybind conflicts (`KEYBIND_CONFLICTS_EXPORT checks=44`), stalled sites (`STALLED_EXPORT checks=81`), controls help (`CONTROLS_HELP_EXPORT checks=105`), objective card (`OBJECTIVE_CARD_EXPORT checks=49`), color mode (`COLOR_MODE_EXPORT checks=266`), photo mode (`PHOTO_MODE_EXPORT checks=49`), bug bundle (`BUG_BUNDLE_EXPORT checks=143`), and first-hour guide (`FIRST_HOUR_GUIDE_EXPORT checks=65`); sort modes for keybind conflicts (`KEYBIND_CONFLICTS_SORT checks=87`) and resource packs (`RESOURCE_PACKS_SORT checks=106`).
- **Tooling JSON output** — `build_godot_ext.sh --json` (`REPO_TOOLING_SMOKE checks=117`), `gen_pack_test_font.py --json`, `gen_dev_tls.sh --json`, `check.sh --json` (26-step summary), and `editor_playtest_session.sh --json`, each with strict flags, deterministic objects, bounded errors, and unchanged text output.
- **Docs** — Q-116/Q-118 no longer claim Answered while D-036/D-037 are proposed, and the future-dated D-054/D-055/Q-132 timestamps were corrected to their real landing dates.

### Wave 101 integration wave (2026-12-23)

The Wave 101 integration train merged twenty further slices; details stay in [[101 - Phase 8 Release Readiness]] and routes B-319/B-320 and E-57–E-59 in [[100 - Manual Test Checklist]].

- **UI design system completion** — light theme with a persisted Dark/Light setting, validated pack theme overrides, WCAG AA faint text, minimap focus de-duplication, and design-system migrations for building detail, citizen detail, save slots, language packs, district policy, keybind profiles, first-hour guide, chat, and the perf HUD.
- **Tooling** — docs validator (`DOCS files=111 errors=0`), screenshot regression harness (`VISUAL images=6 changed=0`), `check.sh --filter/--list`, and a full SCRIPT ERROR sweep across the UI and M0 smokes.
- **Docs** — status refresh in [[00 - Start Here]] and the docs/13 design-system inventory.

### Wave 102-103 integration wave (2026-12-23)

Two further integration trains merged the UI hardening slices; details stay in [[101 - Phase 8 Release Readiness]] and routes B-321–B-324 / B-329 / E-60–E-63 in [[100 - Manual Test Checklist]].

- **Theme completeness** — High contrast became a third theme, the editor and the pause/controls/mod surfaces now follow every mode, resource packs can supply validated theme overrides, and the 1.05:1 light-start pause case is fixed (14.12:1).
- **Large-scale layout** — 200% UI scale is fully reachable: HUD instructions wrap, the catalog footer stays on-screen, the district overview stacks, and the main menu scrolls to Quit.
- **Tooling and tests** — docs validator, visual capture matrix and regression harness, focus-ring audit (0 orphans), theme matrix smoke, theme build benchmark, seeded save property tests, and content-CLI theme validation on one shared schema.

### Wave 104 integration wave (2026-12-25)

Twenty further slices merged (#1325–#1344); details, markers, and open follow-ups stay in [[101 - Phase 8 Release Readiness]], manual routes B-325–B-329 in [[100 - Manual Test Checklist]], and the Wave 94–103 bug-hunt record in [[110 - Bug Hunt Findings]] (all 7 findings fixed in Wave 105).

- **UI, accessibility, and layout** — 26-surface theme matrix across Dark/Light/High contrast, 44-scene/642-control focus audit (0 orphans), all 16 newer F1 panels mirrored under RTL (`RTL_PANELS checks=4915`), 200% layout audit for those panels (`LAYOUT_200_PANELS checks=2484`) with clipping fixes, text-input/hotkey isolation (`INPUT_ISOLATION checks=2547 fields=56`, extended in Wave 105 from the Wave 104 9-field/458-check baseline), and a standalone UI smoke registry drift guard.
- **Content, pricing, and industry** — bridge-wide Q-129 read-only freeze across 107 mutators, live-pack material pricing in bridge info/validation/placement, world CLI live-pack opt-in with localized live cost UI, structured live definitions for all six kinds, and workshop recipe switching from the F1 Production panel (`PRODUCTION_RECIPE checks=104`).
- **Performance, traffic, and overlays** — width-scaled road capacity, near-camera placement query for construction/condition/night-light overlays, compact bounded placement query for minimap/coverage/utility overlays, sparse large-editor remesh/thumbnail skip (2,048 → 4 chunk builds on the sparse fixture), and editor remesh null guards.
- **Multiplayer and tooling** — opt-in world-client time-vote/time-control path (`smoke_mp_time_vote`), completed-building `move_building` through the MP placement tool (`smoke_mp_placement_move`), and docs/97/100/101/16 reconciliation plus the docs/110 bug-hunt findings (7 confirmed: 2 P2, 5 P3).

### Wave 105 integration wave (2026-12-25)

Wave 105 merged PRs #1346–#1365 (tasks 1–21; final integration verified on the combined branch). Details, feature rows, and open follow-ups stay in [[101 - Phase 8 Release Readiness]], routes B-330–B-338 / E-65–E-66 in [[100 - Manual Test Checklist]], and all 7 findings fixed in [[110 - Bug Hunt Findings]].

- **Bug-hunt fixes and tooling hardening** — frame/visual finite-value guards with strict JSON (`FRAME_COMPARE_SELFTEST cases=71`, `VISUAL_SELFTEST cases=35`), honest clipboard refusal on refused export seams (#1348), run-scoped visual-matrix staging/cleanup and strict JSON (`VISUAL_MATRIX_SELFTEST cases=11`), UI smoke registry allowlist-category/executable-CI hardening and strict JSON (`UI_SMOKE_REGISTRY_SELFTEST cases=17`; clean registry `scripts=441 registered=235 m0=17 ci=141 allowlisted=59`), and editor-help filter/F12 isolation.
- **Content, multiplayer, and rendering** — `townsmith-content definitions` CLI (`CONTENT_CLI_DEFINITIONS checks=589`), structured server `content_definition` + debug MP client path (`MP_CONTENT_DEFINITION`), bounded bridge live definition listing (`CONTENT_DEFINITIONS checks=869`), read-only live-pack catalog (`LIVE_PACK_CATALOG checks=79`), placed-building roundtrip (`LIVE_PACK_ROUNDTRIP`), mod-manager live-pack selection/activation (`LIVE_PACK_SELECTION checks=120`, `WORLD_LIVE_PACK_SELECTION_SMOKE`; 52 EN/DE keys; locale floor `editor=399 world=7638 content=34`; pseudo LTR/RTL), authoritative server `set_road_width` (`SERVER_ROAD_WIDTH`), resource-pack tile roughness/emissive (`RP_TILES ... roughness=1 emissive=1`), and the 56-field input-isolation audit (`INPUT_ISOLATION checks=2547 fields=56`).
- **Traffic, land value, and placement queries** — deterministic congestion-aware routing diagnostic (#1358; `core_city::traffic` 86 tests; bench checksum `e9b4f02ae50e4ba7`), read-only per-cell `land_value_cell` query (#1359), and cached 32 m placement query index/counters/bench (#1360; near 16,384 candidates/256 cells and compact 6,400/100 at 250k placements).
- **Integration verification** — full local `./scripts/check.sh` exited 0 on the combined branch; registry `UI_SMOKE_REGISTRY status=ok scripts=441 registered=235 m0=17 ci=141 allowlisted=59 missing=0 duplicate=0 unregistered=0 stale=0 malformed=0`; locale floors `LOCALE_CHECK editor=399 world=7638 content=34` with pseudo LTR/RTL green; docs `DOCS files=112 errors=0 warnings=0 status=ok`; docs/110 findings 7/7 fixed. New/affected smokes green: `LIVE_PACK_CATALOG checks=79`, `LIVE_PACK_ROUNDTRIP checksum=fb09e8522bada50d`, `LIVE_PACK_SELECTION checks=120`, `SERVER_ROAD_WIDTH checksum=57df6fb31d6fef46`, `MP_CONTENT_DEFINITION checksum=1b2a5b601a734d37` / `MP_CONTENT_DEFINITION_SMOKE failfast=7`, `CONTENT_CLI_DEFINITIONS checks=589`, `CONTENT_DEFINITIONS checks=869`, `INPUT_ISOLATION checks=2547 fields=56`, `RP_TILES ... roughness=1 emissive=1`, `TRAFFIC_OVERLAY checks=75`, `LAND_VALUE_UI checks=236` / `LAND_VALUE_OVERLAY checks=157` / `LAND_VALUE_HEATMAP checks=320` / `LAND_VALUE_EXPORT checks=220` / `LAND_VALUE_SORT checks=211`, `FOCUS_AUDIT scenes=44 controls=642 orphans=0`, `THEME_MATRIX modes=3 surfaces=26 checks=184`, `LAYOUT_200_PANELS panels=16 checks=2484 overflow=0`, `PLACEMENT_QUERIES selected_checksum=150697fad1369b2c`, and traffic v0/congestion-aware checksums `f66838cce3f64c57` / `e9b4f02ae50e4ba7`.
- **Still missing at Wave 105 end** — live definitions not yet consumed by footprints, production, simulation, or non-placement costs; Q-130 adoption/switching/rebinding (D-056 proposed), multi-pack live selection, and migration fixtures (D-036/D-037 proposed); production gameplay multiplayer UI/tooling (the opt-in debug 3D-client recipe/road-width/move UIs shipped in Wave 106) and server industry-site creation; congestion-aware routing not wired into job allocation, saved commute time, or the F7 overlay; placement-query target-hardware frame evidence; GPU-rendered visual pass for tile roughness/emissive; Q-101 human playtest, formal 1M/RTX 3060 render gate, manual screen-reader pass, and 24-hour four-player soak remain external.

### Wave 106 integration wave (2026-12-26)

Wave 106 merged PRs #1371–#1389 (tasks 1–19; final integration verified on the combined branch). Details, feature rows, and open follow-ups stay in [[101 - Phase 8 Release Readiness]], routes B-340–B-349 / E-67–E-69 in [[100 - Manual Test Checklist]].

- **Authoritative server, bridge, save, and content** — `set_workshop_recipe` (`SERVER_RECIPE`), `move_building` construction-completion gate, atomic batch `move_buildings` (`SERVER_BATCH_MOVE`), bridge `world_move_placements_batch` with `Shift+M` multi-select (Shift-click/drag-box) and one-undo batch move (`BUILDING_MOVE`), placement-store derived checksum cache, tracked `CrimeStore` land-value safety/penalty policy, save-slot sidecar content-pack badge (`SAVE_PACK_BADGE`), `townsmith-content compare` (`CONTENT_CLI_COMPARE`), and the content-definition/land-value-cell benches (`CONTENT_DEFINITIONS_BENCH`, `LAND_VALUE_CELL_BENCH`).
- **UI, accessibility, and layout** — read-only standalone content browser with search, Copy/Export TSV, and mod-manager entry (`CONTENT_BROWSER checks=839`), F7 per-cell land-value heatmap (`LAND_VALUE_HEATMAP checks=320`), read-only land-value cell hover/click inspector (`LAND_VALUE_INSPECTOR checks=320`), opt-in multiplayer recipe/road-width/interactive building-move debug UIs (`--recipe-ui`, `--road-width-ui`, `--move-ui`), 48-scene/673-control focus audit (`FOCUS_AUDIT`), 30-surface theme matrix (`THEME_MATRIX`), `LAYOUT_200_WAVE106` 200% coverage (`panels=4 checks=170`), and expanded RTL multiplayer panel checks (`RTL_MP_PANELS checks=4987`). Locale floors `editor=399 world=7982 content=34` (pseudo LTR/RTL green).
- **Integration verification** — `./scripts/check.sh` exited 0 with 3,470 tests passed / 0 failed (122 test-result blocks including doctests), fmt/clippy clean; registry `UI_SMOKE_REGISTRY status=ok scripts=450 registered=238 m0=17 ci=147 allowlisted=59 missing=0 duplicate=0 unregistered=0 stale=0 malformed=0`; `FOCUS_AUDIT scenes=48 controls=673`, `THEME_MATRIX surfaces=30 checks=212`, `LAYOUT_200_WAVE106 panels=4 checks=170`, `RTL_MP_PANELS checks=4987`; all affected server/MP/UI/bench smokes green (exact markers in [[101 - Phase 8 Release Readiness]] Wave 106 integration row). External/manual gates (Q-101 human playtest, platform screen-reader pass, target-hardware visual/frame captures, 1M/RTX 3060 render gate, released-build migration fixture, 24-hour four-player soak) remain open.

### Compact icon-first UI rework (2026-12-25)

- **Icon system and main menu:** 38 custom monochrome SVG icons (`godot/icons/`, 2 px 24x24 grid) back a compact three-column main-menu tile grid; **Continue** stays a labelled primary icon action, while remaining actions/profile tiles are 88x62 icon-only controls with localized hover tooltips, accessibility names/descriptions, and preserved legacy label metadata (`MAIN_MENU checksum=2cf1465e`).
- **Compact HUD:** the old full-height top-left debug card is now a compact summary card (Mayor/Architect · seed; population/jobs/happiness) with an icon-only details toggle that reveals the full stats/instructions scroll. HUD actions became edge-anchored 34 px icon-only rails (Bulldoze/Catalog/Research/Land values/Locate/Heatmap on the right; Bus/Bus markers/Bus edit/Stamp/Build pad on the left) with hover tooltips and a11y names; the centred time cluster uses icon controls, the First Settlement card is 300 px with a two-column step grid and icon-only Copy/Export actions, and the minimap/chips stay clear above the bottom row. Five new EN/DE keys raise the locale floor at that step to `editor=399 world=7643 content=34` (the current floor after Wave 106 is `editor=399 world=7982 content=34`; see [[16 - Localization]]).
- **Import-cache fix:** `UiTheme.icon()` rasterizes the committed SVG source at runtime (2x `ImageTexture` cache owned by the `UiTheme` autoload and cleared on `_exit_tree()`) before falling back to imported textures, so fresh checkouts never render blank icon tiles when `.godot/imported` predates the new assets and cached textures never outlive the renderer; modal notices stay one ellipsized caption line in the compact summary card.
- **Verification:** `HUD_LIGHT status=ok checks=362 hud=1 chips=1 time=1 minimap=1 toast=1 switch=1 hc=1 layout=1 contrast=1 readonly=1` (icon/tooltip/details assertions included), `MAIN_MENU_SMOKE status=ok`, `LAYOUT_200_SMOKE status=ok`, `RTL_WORLD_HUD_SMOKE OK`, plus bus/land-value/heatmap/locate/research/campaign/theme/focus/input smokes and `check_locale.sh`/`check_docs.py` green.
