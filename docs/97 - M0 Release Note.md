---
title: M0 Release Note
project: Townsmith
status: active
updated: 2026-12-12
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
- Markers: `CAMPAIGN_PANEL checks=19`, `CAMPAIGN_PANEL_A11Y checks=5`, `CAMPAIGN_PANEL_HINT checks=5`, `CAMPAIGN_PANEL_PROGRESS checks=3`, `CAMPAIGN_TOAST checks=12`, `CAMPAIGN_INTRO checks=10`, `CAMPAIGN_BALANCE checks=14`, `PAUSE_MENU checks=41`, `PAUSE_MENU_SETTINGS checks=12`, `SAVE_AS checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1`, `CONTROLS_HELP checks=19 rows=20`, `CAMPAIGN_TRADE checks=5`, `SAVE_SLOTS checks=9`, `MAIN_MENU_SLOTS checks=63 slots=3 readable=1`, `MAIN_MENU_RESUME`/`MAIN_MENU_SAVE` green; playtest capture `PLAYTEST_CAPTURE profile=m0 stages=8 checks=18 status=ok friction=1/5/2 marks=2 help=1/2/1`.
- Evidence-only campaign frame probe: `CAMPAIGN_PERF frames=240 avg_ms=23.185 p95_ms=39.826` (Ryzen 9 7950X class, debug build, not a release benchmark).
- CI consumes the same canonical list (scripts/m0_smoke_list.sh): the M0 smoke list job publishes it, the matrix joins each smoke, and the aggregate check name stays stable. `scripts/smoke_m0_list.sh` prints `M0_LIST status=ok entries=16 missing=0 stale=0` and fails on drift.

- CI runs all seventeen Godot M0 smokes individually (main menu, campaign panel, resume, world scene, pause menu, Save As, controls help, playtest capture, autosave UI, autosave dirty, campaign intro, campaign toast, campaign trade, campaign balance, save slots, main-menu slots) plus the content validation job; the aggregate `scripts/smoke_m0.sh` remains the one-command local gate over the same list.

## 5. Known gaps

1. **No recorded human playtest yet.** The 30–45 minute completion claim is a design target, not measured evidence. M0.6 stays open until a full session is captured with `--profile m0`.
2. Balance values are provisional (`docs/94 §20`); tune from the playtest, not from guesses.
3. Free-play after completion is a message and continued sandbox, not a second objective chain.
4. Population, industry, and needs are simplified cohorts behind the dashboard; M0 does not add new simulation depth.
5. Live content is readable but not yet consumed by placement costs or simulation (Phase 7 remainder). Validation now runs the same `core_city` loader/registry path as the runtime (`parity_matches_the_runtime_registry`, `CONTENT_PARITY`), so a clean pack tree and the runtime agree on packs, document counts, ID set, load order, and checksum.
6. Multiplayer, mod-manager selection, and the WASM sandbox remain later phases.
7. The M0 string audit found zero blockers; developer-only scenes stay English by design.
8. Three numbered autosaving slots exist with a legacy `world.json` fallback, rename/delete in the picker, an in-game save-to-slot action, and a first-class **Save As…** dialog with slot choice, name entry, and overwrite confirmation (`SAVE_AS status=ok checks=61`).
9. The objective panel shows a hint line and a progress badge; the world-side “press I/U/K” toast and house-step cottage auto-select are shipped. An async autosave remains deferred (the write is still ~20 ms).

## 6. Next

Run one recorded New City session to completion, then tune balance and close M0.6. After that, decide between Phase 7 live-content behavior and Phase 8 polish.

### Editor and save feedback (2026-12-06)

- Blueprint editor: 2 m/s fly speed (Shift 3×), per-material vertex colours, X-cycled `1x1x1` / `1x2x1 (door)` / `2x1x1` / `line` / `box` tools, `M`/`Shift+M` mirror X/Z, and chunk-local remesh (75 chunks → touched chunk + boundary neighbour). The brush cycle was unbound in #719 and is fixed in #725. Markers: `EDITOR_SMOKE ... status=ok`, `EDITOR_CHUNK_MESH checks=7`, `EDITOR_SURFACE checks=8 shader=ok`, `EDITOR_SHAPES checks=16 line=1 box=1 mirror=1`.
- Doors: the door brush places a real `DoorSpec` (camera-derived axis, left hinge) and `E` toggles open/closed with an atomic `door.blocked` check; undo/redo restores the door entity (closed/open) with the voxels; a plain voxel edit still prunes orphan doors. Marker: `EDITOR_DOOR status=ok checks=8 open=1 closed=1 blocked=1`.
- Editor guide: [[98 - Blueprint Editor Guide]] documents the verified controls, materials, brushes, remesh, limits, and troubleshooting.
- Authoring: optional package metadata (`name`/`author`/`tags`, #729), an in-editor controls overlay on `?`/F12 (`EDITOR_HELP checks=8 rows=19`, #730), rectangular selection copy/cut/paste on `V` (`EDITOR_SELECTION checks=13 copy=1 cut=1 paste=1`, #731), and line/box/mirror tools (`EDITOR_SHAPES checks=16`, #734).
- Saves: `Saved HH:MM · slot N` HUD indicator, pause-menu `Save to slot` cycling 1→2→3, sticky failure with R/Enter retry; `AUTOSAVE_UI status=ok checks=7 retry=ok`; M0 has sixteen smokes. Server writes above 256 MiB fail with `save.too_large` before touching `.tmp`/`.bak`; the bridge uses the same code for its 64 MiB cap.
- Autosave cost: `AUTOSAVE_HITCH status=ok runs=10 median_ms=19.99 max_ms=22.89` (evidence only). The ~20 ms median is a real hitch. Unchanged worlds now skip the write (`AUTOSAVE_DIRTY status=ok checks=13 skipped=1 saved=1`), but an actively simulating city still writes on the 30 s cadence, so async save remains a later slice.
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

The editor voxel faces now sample a procedural five-layer texture array instead of a single vertex-colour material: `godot/voxel_materials.gd` builds deterministic 16×16 tiles from the `ColorMode` palette (no binary art), `godot/editor.gd` writes the layer into `UV2`, and `godot/voxel_surface.gdshader` uses a nearest-filtered `sampler2DArray`. The default look stays within 0.02 of the old flat colour, and a CVD mode recolours the tiles (`VOXEL_TEXTURE_ARRAY status=ok tiles=5 layers=5 nearest=1 mode=off cvd=1`). Authored (painted) tiles and per-material roughness/emissive remain deferred; resource packs can now replace a palette tile (Wave 78).

The atlas cost on the remesh path is now measured: `editor_remesh --runs 5 --atlas-uv2` reports the full volume at +0.03% (19.3 µs of layer assignment over 1,220 vertices) and the edited chunk at +0.16% (1.55 µs over 96 vertices), with the `UV2` attribute inside the noise. `scripts/smoke_editor_remesh_atlas.sh` pins the marker shape (`EDITOR_REMESH_ATLAS_SMOKE status=ok mode=1 uv2=1 delta=0.02`), and the advisory record is `benchmarks/baselines/editor_remesh_atlas.json`. The Rust-equivalent measurement excludes the engine-side surface rebuild, so moving UV2 emission into the Rust mesh builder stays a deferred cleanup, not a measured need ([[15 - Benchmarks]] "Atlas remesh cost").

### Wave 76 expiring and IP bans (2026-12-12)

- **Server.** Identity bans take an optional expiry (`--for 30m|24h|7d|never`, plus the legacy `--ban-minutes`); single-address IP bans live in the same `0600` sidecar and are normalized (`::ffff:1.2.3.4` → `1.2.3.4`). Expired records stop blocking immediately, are dropped on load with the injected clock, and are pruned again on write. `--ban-list` prints both kinds with `expires=<unix|never>`; `--ban-ip`/`--ban-remove-ip` manage IP records offline; `auth_join` and `resume` consult the IP list before credentials. Legacy files without expiry or `ip_bans` re-save byte-identically (`BAN_EXPIRY status=ok identity=1 ip=1 expired=1 permanent=1`).
- **Deferred.** CIDR/network bans, `created_by`, and a served IP-ban command.

### Wave 76 sortable save list (2026-12-12)

The save picker gained a focusable **Sort** row: **Name** (slot order, the previous behaviour), **Population**, and **Age** (simulated days), both descending. Missing or invalid `slot-N.info.json` values sort last, ties fall back to slot number, and the choice persists as `[gameplay] slot_sort` with a safe Name fallback for a hand-edited bad value. Sorting is display-only, so rename/delete/duplicate still target the row's own slot file. Marker: `SLOT_SORT status=ok name=1 population=1 age=1 missing=1 persist=1` (`MAIN_MENU_SLOTS checks=63`).

- **Deferred.** A sort-direction toggle, sorting the pause-menu Save-to-slot cycle, and per-profile sort preferences.

### Wave 76 content validation parity (2026-12-12)

`townsmith-content validate` now calls `core_city::content_validate::validate_content_tree`, which runs the runtime path once: load order, one document read per pack, the `(kind, id)` merge conflict rule, `RuntimeContent::build`, cross-pack reference validation, and `documents_checksum`. The CLI JSON report gained a `registry` object (`packs`, `documents`, `ids`, `checksum`, per-kind `kinds`) beside the unchanged top-level fields and failure codes. `parity_matches_the_runtime_registry` compares the report against a registry built independently through `discover_packs` → `merge_content_documents` → `RuntimeContent::build` for `content/mods` and `examples/mod`; `scripts/smoke_content_parity.sh` prints `CONTENT_PARITY status=ok packs=3 documents=22 ids=22 checksum=e2afced3…` and runs in the CI content job. Still deferred: live-pack adoption by placement costs and simulation, and a mod-manager selection flow.

### Privacy and crash consent (2026-12-12)

- **Setting.** Settings gained **Crash reports** with `off`, `ask` (default), and `always`, persisted as `[privacy] crash_reports`; EN/DE copy states that this build has no upload path (`PRIVACY_CONSENT status=ok default=ask off=1 ask=1 always=1 persist=1 capture=1`).
- **Wrapper.** `scripts/crash_report.sh` reads the same setting through `scripts/privacy_consent.sh` (`--settings` / `TOWNSMITH_SETTINGS` / Godot user dir); `off` writes nothing and prints `CRASH_CONSENT skipped=1 reason=off` while still running the child. Reports stay local and now record the consent mode.
- **Docs.** [[107 - Privacy and Crash Consent]] covers collected data, storage, deletion, and the store-submission checklist. Localized store-policy copy, platform crash upload, and a native first-crash dialog remain external.

### Wave 77 deterministic restore drill (2026-12-12)

`scripts/restore_drill.sh` rehearses the [[106 - Rollback Runbook]] procedure against a real chain: five saves through the listen path with `--save-rotate 4`, checksum-ordered backups, a truncated primary that `--verify-save` refuses, then copy-aside restores from `.bak` and `.bak.1`. It prints `RESTORE_DRILL status=ok steps=7 backups=4 corrupt=1 restore=1 verify=1 checksum=…`, echoes every command as `RESTORE_DRILL_CMD`, and confines itself to a temp workspace. The four-case stub self-test covers the happy path plus the missing-backup (3), unreadable-backup (4), and corrupt-chain (5) exits (`RESTORE_DRILL_SELFTEST status=ok cases=4`); `scripts/smoke_restore_drill.sh` runs in the CI Rust job.

- **Deferred.** A live drill on a staging host with its real disk, permissions, running-service swap, and an off-host backup copy.

### Wave 77 gamepad-only build loop (2026-12-12)

`InputBindings.ensure_gamepad_bindings()` adds A/B to the built-in `ui_accept`/`ui_cancel` actions once per process, so a pad can leave the main menu. `world_placement.tscn` gained a focusable build strip and a pad-only blueprint library picker: D-pad or the left stick moves the ghost, X rotates, A places, Y opens the library, Start opens pause/save, and B resumes. A new headless contract drives the real menu and world nodes with synthetic joypad button and motion events: `GAMEPAD_PLAYTHROUGH status=ok steps=7 menu=1 library=1 place=1 rotate=1 build=1 save=1 focus=1` (`scripts/smoke_gamepad_playthrough.sh`). Keyboard, mouse, and the existing pad contracts are unchanged.

**Deferred.** A recorded physical-controller pass, non-movement rebinding for build actions, and pad shortcuts beyond the existing contracts for the dashboard, settlement, and chat panels.

### Wave 76 single M0 smoke list (2026-12-12)

The local aggregate and CI no longer hold separate M0 smoke lists (Q-133). `scripts/m0_smoke_list.sh` is the only list: `scripts/smoke_m0.sh` reads `--names`, while a `m0-smokes-list` CI job publishes `--json` as the include matrix for `godot-m0-smokes`. `scripts/smoke_m0_list.sh` guards drift and prints `M0_LIST status=ok entries=16 missing=0 stale=0`; the aggregate still prints `M0_SMOKE status=ok smokes=16`. The per-smoke matrix legs are named `Godot M0 smokes (<name>)`, and an aggregate `Godot M0 smokes` job preserves the required check name.

### Autosave cadence hot-swap (2026-12-12)

- **Live cadence.** Settings now pushes an autosave change into the running world through a tiny shared `MenuSettings.autosave_bus` (no autoload). The world updates its interval, recomputes the Off/session gate, and resets the accumulator; a change never writes by itself, and Off leaves an in-flight async write alone. Marker: `AUTOSAVE_HOTSWAP status=ok checks=10 apply=1 off=1 reset=1 nosave=1 persist=1`.
- **Pause menu.** The in-game pause overlay exposes the same four Autosave choices, focusable by keyboard and gamepad; a change applies live and persists with the other pause settings (`PAUSE_MENU_SETTINGS checks=17`, `PAUSE_MENU checks=46`).
- **Deferred.** The cadence is machine-global (no per-profile settings), and a future Settings redesign may add an explicit Apply/Cancel inside the pause overlay instead of the immediate-apply audio model.

### Wave 76 first-class Save As (2026-12-12)

The pause menu gained **Save As…** directly after Save Now. It opens an in-panel dialog with three slot rows (name, `Pop n · Day n`, and an explicit `Occupied`/`Empty` marker), a name field, Save, and Cancel. Saving into a free slot writes the normal save, the `slot-N.meta.json` name sidecar, the `slot-N.info.json` population/day sidecar, and a thumbnail; an occupied slot raises an inline overwrite confirmation whose safe default is Cancel. Cancel and Esc write nothing and return focus to the Save As row. Save As uses the same world write and shared `godot/save_slots.gd` sidecar helpers as the picker and quick Save, and the chosen slot becomes the current quick-save target. Marker: `SAVE_AS status=ok checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1`. The M0 aggregate is now **seventeen smokes**; `PAUSE_MENU` stays `checks=41`.

### Wave 77 blueprint dependency inspection (2026-12-12)

`core_blueprint::inspect` answers the read-only question the deny-all loader could not: for every declared mod and resource pack, is a matching id present in the supplied local index? The browser renders one `present`/`missing` line per id in declared order instead of a single unresolved line (`BLUEPRINT_BROWSER checks=160 ... deps=1`; `BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=7`). The editor's `[deps]` refusal now names only the missing ids (`EDITOR_LIBRARY_DEPS status=ok checks=13 rows=2 blocked=1 loaded=1`). Inspection never loads, resolves, or mutates content; dependency activation remains deferred.

### Wave 77 widget contrast audit (2026-12-12)

`godot/contrast_audit.gd` now owns the shared main-menu, pause, HUD, and editor tones plus a WCAG AA `AUDIT_ROWS` table. The widgets read those constants, `audit_rows(mode)` resolves the mode-dependent accents, and `scripts/smoke_contrast_audit.sh` evaluates all 25 pairs in `off`, `high_contrast`, `protanopia`, `deuteranopia`, and `tritanopia` while asserting white-on-black = 21.0 and same-colour = 1.0. Marker: `CONTRAST_AUDIT status=ok modes=5 rows=25 min=5.43 fails=0 large=4`. One `off` failure was fixed: the main-menu footer moved from 4.12:1 to 5.90:1; the HUD panel is now near-opaque so terrain cannot wash out its label; Settings accents follow the selected colour mode but keep the shipped gold in `off`. `MENU_COLOR_MODE checks=19` and `MAIN_MENU checksum=349ec532` are unchanged.

- **Deferred.** A visual contrast pass on target hardware (the audit is mathematical, not a display measurement), plus authored voxel tiles and a full platform screen-reader pass.

### Slot preview repair (2026-12-12)

The slot picker gained a focusable **Repair previews** action and a pure `repair_previews(dir)` scan in `godot/save_slots.gd`. Missing images are generated as 128×72 RGBA PNGs from stable save facts (slot number, population, age, and a SHA-256 digest of the save bytes); an unreadable PNG is copied to `<thumb>.corrupt` and regenerated; a valid PNG keeps its exact bytes; a slot with no save is skipped. No viewport or clock is involved, so the same save and facts produce byte-identical output, and a second scan repairs nothing. The picker reports `Repaired 2 previews · replaced 1 corrupt` in its status line without closing or blocking. Marker: `THUMB_REPAIR status=ok checks=41 slots=3 repaired=2 skipped=1 corrupt=1 stable=1` (`scripts/smoke_thumb_repair.sh`, two identical runs).

### Wave 78 per-profile settings storage (2026-12-12)

`godot/profile.gd` resolves a profile id from `--profile <id>` (user args, after `--`), then `TOWNSMITH_PROFILE`, then `default`; it lowercases and sanitizes to `[a-z0-9_-]{1,32}` and falls back to `default` for anything malformed. `MenuSettings`, `InputBindings`, and the editor prefs now read and write the resolved paths. `default` keeps `user://settings.cfg`, `user://input_bindings.cfg`, and `user://editor_prefs.cfg` byte-for-byte; a named profile uses `user://profiles/<id>/` and creates the directory only on its first save. An existing install is never copied or moved, and a named profile starts from built-in defaults. Contract: `PROFILE_SETTINGS status=ok checks=43 default=1 legacy=1 isolate=1 sanitize=1 persist=1` (`scripts/smoke_profile_settings.sh`, including a two-process restart).

- **Deferred.** An in-game profile picker (this slice is launch-flag only); saves, slots, and crash reports remain global.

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

- **Deferred.** A visual contrast pass on target hardware (the audit is mathematical, not a display measurement), plus authored (painted) voxel tiles and a full platform screen-reader pass.

### Wave 78 resource-pack voxel tiles (2026-12-12)

A resource pack can now replace an editor palette tile without a binary asset. The pack declares the existing presentation key `voxel/tiles` in `resource_pack.json`, pointing at a data-only `tiles.json` (`format_version: 1`) keyed by palette material id `1..5`; each entry uses a closed pattern (`solid`, `checker`, `noise`, `bricks`, `planks`) or a deterministic 16×16 `rows`/`cells` hex spec plus an RGB base colour. `godot/resource_packs.gd::load_stack` reads and validates the document after manifest path validation and exposes `tile_overrides()`/`tile_status()`; `godot/voxel_materials.gd::build_texture_array(mode, overrides)` applies valid entries and keeps the procedural tile for unknown ids, bad colours, malformed patterns, or malformed rows/cells with stable `voxel.tile_*` codes. The editor loads `--resource-packs <dir>` at startup and re-applies through `refresh_resource_packs()` after a pack change. Marker: `RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1`; the no-pack contract stays `VOXEL_TEXTURE_ARRAY status=ok tiles=5 layers=5 nearest=1 mode=off cvd=1`. Painted/binary tiles, per-material roughness/emissive, and shader overrides remain deferred.
