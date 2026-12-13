---
title: Phase 8 Release Readiness
project: Townsmith
status: active
updated: 2026-12-12
tags:
  - townsmith
  - release
  - qa
  - phase8
---

# 101 — Phase 8 Release Readiness

> [!summary]
> A checklist for moving from the playable **M0 slice** to a release candidate. It is deliberately strict: each row names the evidence that exists today and the evidence still missing. "Green" here means a committed contract, not a promise.

## 1. How to read this

| Status | Meaning |
|---|---|
| **Ready** | A deterministic test or recorded report exists and is linked. |
| **Partial** | The system works, but the release-level evidence or the last polish slice is missing. |
| **Missing** | No implementation or no evidence yet. |
| **External** | Needs a human, hardware, or a service we cannot automate here. |

Do not mark a row ready from a manual impression alone. Link the marker, the doc, or the report.

## 2. Release-candidate matrix

### Performance

| Item | Status | Evidence | Missing |
|---|---|---|---|
| Voxel meshing and chunk remesh | **Ready** | `editor_remesh` bench: full ~77.0 ms, chunk ~0.97 ms; atlas layer/UV2 phase adds +0.03% full, +0.16% chunk (`EDITOR_REMESH_ATLAS_SMOKE status=ok mode=1 uv2=1 delta=0.02`); docs/15 | 1M render gate below |
| Chunk rebuild budget | **Ready** | `scripts/bench_chunk_budget.sh` + `CHUNK_BUDGET status=ok ...` 3-run baseline `benchmarks/baselines/chunk_budget.json` (p95 0.106 ms, max 0.506 ms, 92 rebuilds); `scripts/smoke_chunk_budget.sh` prints `CHUNK_BUDGET_SMOKE status=ok budget=1 defer=1 stable=1 marker=1`; docs/15 | Display-backed GPU mesh-upload time on target hardware |
| Voxel material texture array | **Partial** | Procedural five-layer array with a per-vertex `UV2` layer and nearest filtering (`VOXEL_TEXTURE_ARRAY status=ok tiles=5 layers=5 nearest=1 mode=off cvd=1`); resource-pack tiles via `RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1`; [[03 - Voxel and Scale]] §6, [[17 - Materials and Structure]] §10.1 | Authored (painted) tiles and per-material roughness/emissive; visual pass on target hardware |
| 1M population / 250k buildings / 2k agents | **Partial** | Cohort, save, streaming and metropolis harnesses; docs/68 | Recorded RTX 3060-class render result (F1-F4 gate) |
| Stable frame time on minimum hardware | **Partial** | `scripts/frame_probe.sh` + `FRAME_PROBE_SMOKE status=ok`; baseline compare via `scripts/frame_gate.sh` / `frame_compare.py` (`FRAME_GATE_SMOKE pass=1 fail=1`); headless path only | Run the probe on actual minimum-spec hardware with a display; 30 FPS target at 1080p |
| Memory ceiling | **Partial** | `MEMORY_PROBE` city/save/streaming in a child process (`scripts/memory_probe.sh --scenario all`); advisory budgets in [[15 - Benchmarks]] | VRAM on the 1M render gate; confirm budgets on target hardware |
| Dedicated-server simulation load | **Partial** | `townsmith-server` tick harness; `scripts/soak_24h.sh` + smoke; [[104 - Dedicated Server Runbook]] | 24-hour run, four players, no intervention |
| Live server process status | **Ready** | `townsmith-server --status [--json]` reads the listener heartbeat without connecting: version/commit, tick/day, clients, agents/cohorts, population, measured `tps`, save name/bytes/last-save time, and uptime; unknown fields are `null`/`-` and exit 1 is `partial` (`scripts/smoke_server_status.sh`: `SERVER_STATUS_SMOKE status=ok ok=1 partial=1 json=1 stale=1`); [[104 - Dedicated Server Runbook]] §2a | PID liveness probing and a long-run `tps` trend are follow-ups |
| Deterministic long-session soak | **Ready** | `SOAK days=1 ... drift=0 status=ok`; `scripts/soak_session.sh` | 24-hour real-time run on target hardware |
| Developer performance HUD (F3) | **Ready** | Opt-in compact overlay: 1 s FPS/frame avg+max, process RSS, draw calls, chunks, day/tick, and agents while F4 draws them; 4 Hz throttle, allocation-free frame path, per-profile toggle, SR-hidden by default (`PERF_HUD status=ok checks=30 toggle=1 persist=1 throttle=1 noninteractive=1 bench=1`); off by default and render-checksum stable | Visual pass on target hardware; not benchmark evidence |

### Saves and recovery

|---|---|---|---|
| Atomic world save and backup | **Ready** | `save.rs` matrices, `.tmp`/`.bak` rotation, docs/75 | — |
| Async durable write off the main thread | **Ready** | `AUTOSAVE_ASYNC checks=13` | — |
| First-class Save As dialog | **Ready** | `SAVE_AS status=ok checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1` | — |
| Dirty-world autosave skip | **Ready** | `AUTOSAVE_DIRTY checks=13` | — |
| Quit-to-main-menu confirmation | **Ready** | Main Menu opens a Cancel-first modal that names the unsaved loss when the world's dirty flag is set (`QUIT_CONFIRM status=ok checks=48 cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1`); confirm calls the main-menu path once and never auto-saves | — |
| Save compatibility goldens | **Ready** | `SAVE_GOLDEN files=4 roundtrip=4 status=ok`; docs/75 §7.4 | A released old build to migrate from |
| Corruption and truncation corpus | **Ready** | Save/blueprint corruption corpora; menu backup restore (`SAVE_RECOVERY checks=13`) | — |
| Cross-version migration | **Partial** | `SAVE_MIGRATION file=migration_v1_min.json migrated=1 roundtrip=1 status=ok`; docs/75 §7.5 | A released old build to migrate from |
| Crash reporting and logging | **Partial** | `scripts/collect_logs.sh` support bundle; `scripts/crash_report.sh` local capture gated by `[privacy] crash_reports` (`CRASH_REPORT_SMOKE status=ok`; `CRASH_CONSENT skipped=1 reason=off`) | Platform crash upload, opt-in telemetry, and a native first-crash dialog remain external |
| In-game bug report bundle | **Ready** | Pause **Report a problem** writes a bounded, atomic, redacted folder under `user://reports/<timestamp>/` with `manifest.json`, an optional screenshot, and consent-gated `save.json`/`log.txt`; Off still allows a manifest-only bundle, Ask prompts once per bundle, Always includes both; two unchanged-world bundles have byte-identical manifests apart from the timestamp (`BUG_BUNDLE status=ok checks=118 write=1 manifest=1 redact=1 consent=1 bounds=1 pad=1 stable=1`); [[107 - Privacy and Crash Consent]] §8 | A native folder picker and an upload/share path remain external; the screenshot is local only |

### Onboarding and tutorial

|---|---|---|---|
| M0 campaign tutorial | **Ready** | Five derived objectives, `CAMPAIGN_PANEL checks=19` | — |
| Bulldoze with refunds | **Ready** | Target, red outline, exact quote, confirmation-only rules, resident displacement, and authoritative treasury refunds through `Economy::refund_construction`; `BULLDOZE status=ok checks=24 early=1 late=1 escrow=1 road=1 occupied=1 cancel=1 ledger=1` (`scripts/smoke_bulldoze.sh`); [[02 - Game Design]] §demolition | Recorded physical-controller demolition pass; road charging (the current slice places roads free, so a road refund is 0) |
| Guided first hour | **Ready** | Non-modal eight-step card driven by the real road/placement/construction/household, utility-coverage, civic-coverage, and treasury state (`FIRST_HOUR status=ok checks=28 steps=5 road=1 hut=1 commit=1 finish=1 residents=1 skip=1 pad=1`, `FIRST_HOUR_SERVICE status=ok checks=23 steps=8 water=1 service=1 budget=1 persist=1 reset=1 pad=1`); EN/DE, bounded per-step screen-reader labels and a live progress region, F11/pad Back focus, Reduced-motion instant reveal, per-profile Skip persistence, per-slot sticky completion with Reset, Show me only where a stable target exists, and a funds warning that names the L loan or the cheaper Tent | A recorded human session using it without help |
| Tutorial skip and replay | **Ready** | `CAMPAIGN_SKIP checks=9 skip=1 replay=1` | — |
| Editor first-run card | **Ready** | `EDITOR_ONBOARDING checks=22` | — |
| Editor objective card state | **Ready** | Per-profile dismissal, completed rows, and Minimise/Expand persist; Help → Reset objectives clears them with a completion-only confirmation. `OBJECTIVE_CARD status=ok checks=39 rows=3 dismiss=1 reopen=1 persist=1 complete=1 reset=1 first=1` | — |
| Zoning paint, overlay, and persistence | **Ready** | The Mayor `Zone` tool (`O`) paints and erases 4 m residential/commercial/industrial/park cells in straight drag runs with a one-cell cursor and `Esc` cancel; `Shift+O` toggles a semi-transparent colour layer and a text legend. Cells persist in the optional `zones` save object and drive D-030's home/work mix (D-050). `ZONING status=ok checks=<n> paint=1 erase=1 overlay=1 legend=1 persist=1 mix=1 empty=1` (`scripts/smoke_zoning.sh`); [[02 - Game Design]], [[10 - Decisions]] | Zoned growth from painted cells, per-district mix readouts, and a painted-zone visual pass on target hardware |
| New-player completion without help | **External** | Manual checklist docs/100 | Recorded 30–45 minute session |
| In-game help and controls | **Ready** | `CONTROLS_HELP`, `EDITOR_HELP rows=19` | — |

### Settings, input, and accessibility

|---|---|---|---|
| Master volume and mute | **Ready** | `PAUSE_MENU_SETTINGS checks=17` | — |
| Window mode | **Ready** | `MENU_DISPLAY checks=13` | — |
| VSync and FPS cap | **Ready** | `MENU_VSYNC checks=21 vsync=1 cap=1`; docs/86 | — |
| Camera sensitivity and invert Y | **Ready** | `MENU_CAMERA checks=14 sensitivity=1 invert=1 cancel=1` | — |
| Camera view presets | **Ready** | Four views per save slot in `world_settings.cfg`; `Ctrl+1–4` store and `Shift+1–4` recall through named actions, with `LB/RB + D-pad` on a pad (`CAMERA_PRESETS status=ok checks=94 save=1 recall=1 empty=1 persist=1 pad=1 instant=1`); recall eases ~250 ms through `UiMotion` and snaps under Reduced motion; docs/102 | The pad chord is a code-level modifier, not an InputMap chord; preset recall keeps its fixed `Ctrl`/`Shift` modifiers |
| Time controls (D-021) | **Ready** | Bottom-centre HUD cluster with `Day N · HH:MM`, Pause / 1× / 2× / 4×, a visible paused banner, Space + 1/2/4 keys, and Back/A/D-pad on a pad. Single-player focus loss auto-pauses and never auto-resumes; pause freezes construction and citizen ticks while edit/remove still work. Server mode is read-only without `time.control`, exposes the vote affordance only when the host reports one is possible, and admin presses emit the existing `time_control` commands (`TIME_CONTROLS status=ok checks=48 pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1`; `scripts/smoke_time_controls.sh`); docs/102 | Mounting the server-mode cluster in a long-lived multiplayer gameplay client; recorded screen-reader pass |
| UI/text scale | **Ready** | `MENU_UI_SCALE checks=14`; `LAYOUT_150 status=ok checks=14 en=ok de=ok pseudo=ok scale=1.5` covers all 15 settings rows in EN, DE, and long pseudo text | Visual pass at 150% on minimum hardware |
| Settings reset to defaults | **Ready** | `MENU_RESET checks=7 reset=1 cancel=1` | — |
| Settings before a city | **Ready** | The main menu opens the same settings panel the pause menu points at with no world loaded: display, audio, language, accessibility, movement/rebind. Changes preview live, Save writes the active profile, Cancel restores, Esc returns focus to the button, and the world-only **Autosave** row is shown disabled with an explanation (`MENU_SETTINGS status=ok checks=22 open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1`, `scripts/smoke_menu_settings.sh`) | — |
| Per-profile settings files | **Partial** | `--profile <id>` / `TOWNSMITH_PROFILE` resolve sanitized ids; `default` keeps the legacy `settings.cfg`/`input_bindings.cfg`/`editor_prefs.cfg` and named profiles use `user://profiles/<id>/` (`PROFILE_SETTINGS status=ok checks=43 default=1 legacy=1 isolate=1 sanitize=1 persist=1`); docs/102 | In-game profile picker; saves and crash reports stay global |
| Autosave cadence | **Ready** | Off/30 s/5 min/15 min, saved as `[gameplay] autosave_seconds` (`MENU_AUTOSAVE checks=16`); a running world hot-swaps the live timer through the shared `MenuSettings.autosave_bus`, resets the accumulator, and never saves on the change itself (`AUTOSAVE_HOTSWAP status=ok checks=10 apply=1 off=1 reset=1 nosave=1 persist=1`); the pause menu exposes the same row (`PAUSE_MENU_SETTINGS checks=17`) | Per-profile cadence (settings are machine-global today) |
| Slot readability | **Ready** | Real 320×180 thumbnails captured after each successful save (pause Save, Save As, autosave, quick save), with the camera pose stored in `slot-N.info.json`; the picker and Save As rows show the image, a corrupt image falls back to the placeholder, and **Repair previews** regenerates only readable slots while a focusable **Settings → Clear thumbnails** action removes the local cache after confirmation. Saves and save checksums are unchanged (`SAVE_THUMBS status=ok checks=26 capture=1 show=1 fallback=1 repair=1 clear=1 stable=1`). Thumbnail, population, and simulated-day sidecars on the picker, plus a focusable **Name/Population/Age** sort persisted as `[gameplay] slot_sort` (`MAIN_MENU_SLOTS`, `SLOT_META`, `SLOT_SORT status=ok name=1 population=1 age=1 missing=1 persist=1`); the old bytes are kept as `<thumb>.corrupt` and valid images are untouched (`THUMB_REPAIR status=ok checks=41 slots=3 repaired=2 skipped=1 corrupt=1 stable=1`) | — |
| Main-menu Continue | **Ready** | Permanent first action; disabled and focus-skipped with the `No saved city yet` a11y description when nothing is saved, newest-readable-by-Age selection with corrupt fall-through, a `Riverton · 3,277 · 12 min ago` summary in EN/DE, and the picker's own `_resume_slot` hand-off (`MAIN_MENU status=ok buttons=8 focus=new_city checksum=2cf1465e continue=1 disabled=1 newest=1 corrupt=1`) | Recorded physical-controller pass |
| Key rebinding | **Complete** | WASD/arrow movement schemes plus per-action capture for movement and six non-movement actions (`build`, `rotate`, `delete`, `snap`, `camera_preset_1`, `camera_preset_2`) with conflict/reserved rejection, Escape cancel, Save persistence, and Reset (`MENU_KEYCAPTURE status=ok checks=17 captured=1 conflict=1 cancel=1`; `ACTION_REBIND status=ok checks=58 actions=6 captured=1 conflict=1 cancel=1 persist=1 reset=1`). The global catalog also checks every camera/build/editor/UI/system action in its context: a capture that would shadow another live action is refused with the action named, saved collisions appear in **Keybind conflicts** with a one-click reset, and headless boot prints one `KEYBIND_CONFLICTS` line (`KEYBIND_CONFLICTS status=ok checks=107 detect=1 refuse=1 list=1 reset=1 context=1 pad=1 boot=1`, docs/102 §5). The editor reads build/delete/snap and the world reads build/rotate/delete from the same map. | Fixed keys that remain: menu/modal navigation (Esc, Tab, Enter), debug/playtest F-keys, dashboard and simulation hotkeys (F1-F10, P, J, T, Y, ...), save/load (F5/F9), and camera-only Q/E rotation. |
| Reduced motion | **Ready** | Campaign intro, settlement follow, camera easing, and the pause/Save As/restart-dialog/campaign-panel transitions snap when On (`MENU_REDUCED_MOTION checks=16`, `REDUCED_MOTION_UI status=ok checks=66 pause=1 dialog=1 campaign=1 instant=1 focus=1`) | Visual pass on target hardware |
| Notification history | **Ready** | Every toast is appended to a bounded 50-entry in-memory history with severity, localized text, and the simulated day/clock; duplicates in the same simulated second collapse with a count; the pause overlay's **Notifications** panel is a scrollable, focus-trapped list with Clear all and an instant Reduced-motion open (`TOAST_CENTER status=ok checks=67 history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1`); history never enters the save file and resets on load/New City, docs/102 | Recorded platform screen-reader pass |
| Toast announcements | **Ready** | Every toast also announces through a 1×1 zero-alpha live region with an ordered 2 s queue; polite info/completion and assertive errors, 2 s identical-text dedupe, and an Off/Polite/Assertive per-profile toggle defaulting to Polite (`TOAST_A11Y status=ok checks=55 polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1`); opening Notifications does not re-announce and the region leaves the render checksum unchanged, docs/102 | Recorded platform screen-reader pass |
| Notification category preferences | **Ready** | Five per-profile categories (Construction, Economy, Citizens/needs, Multiplayer/chat, System/errors) with Off / Banner / Banner+history; the world sink reads the live `[notifications]` dictionary on the next toast, Banner skips the history row, and System/errors always records errors even with banners Off (`TOAST_PREFS status=ok checks=83 banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1`); Category rows are focus stops with EN/DE labels and Cancel/Reset/Save semantics, docs/102 | Multiplayer/chat and economy call sites are wired to their categories as those surfaces emit toasts |
| Photo mode | **Ready** | `P` (or pad **L3**) hides every HUD/overlay/outline, freezes the sim exactly like a pause, and keeps the camera live while refusing edits. `F12` in the mode writes `user://screenshots/<city>-<day>-<tick>.png` with a naming toast; the hint (3 s, then fade) and toast are excluded from the capture. Exit restores the exact prior visibility (including a hidden HUD), the perf-HUD preference, and the remembered 1x/2x/4x rate; entry/exit announce once through a zero-alpha live region (`PHOTO_MODE status=ok checks=15 hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1`, `scripts/smoke_photo_mode.sh`); render checksum unchanged while off; docs/102 §4 | Recorded GPU screenshot read and physical-controller pass on target hardware |
| Notification camera focus | **Ready** | An anchored toast stores a fixed six-field world target (position, 1 m cell, optional radius); its row shows `· Look`, and Enter/A or a click closes the panel, unpauses, restores gameplay focus, and eases the Mayor camera onto the recorded cell through the camera-preset path; a row without an anchor is read-only and does nothing. Reduced motion snaps, and a serialized/restored history focuses the same cell (`TOAST_FOCUS status=ok checks=63 target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1`), docs/100 F-4k2, docs/102 | Anchored today: the guided construction-complete/add-trade toast (site centre + half-diagonal radius) and the camera-view-saved toast (saved target). Objective, first-resident, settlement-founded, and other site-less call sites stay non-actionable until their emitter owns a world position |
| Colorblind and contrast options | **Partial** | Off/High contrast/three CVD modes for UI and editor accents, the voxel texture-array palette remap (`MENU_COLOR_MODE checks=19`, `VOXEL_TEXTURE_ARRAY ... cvd=1`), and a per-widget WCAG audit in all five modes (`CONTRAST_AUDIT status=ok modes=5 rows=25 min=5.43 fails=0 large=4`) | Visual pass on target hardware |

| Save slot cards | **Ready** | Each load-menu card shows the city name, simulated day, population, a local save stamp, and the thumbnail when present; a missing day or population reads `—` (never a fake zero), occupied and empty slots differ by text, and the card's screen-reader name is `city, day N, population N, saved <date>` (`SLOT_CARDS status=ok checks=41 name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1`) | — |
| Pause controls reference | **Ready** | The pause menu's **Controls** row opens a read-only Camera/Build/Time/UI list generated from the live `input_bindings.gd` model and the engine `InputMap`; a rebind changes the next open, the Gamepad column appears only with a connected pad, the wheel/arrows clamp, Esc/B returns focus to the Controls row, and the tree stays paused (`CONTROLS_OVERLAY status=ok checks=84 actions=16 rebind=1 groups=4 pad=1 scroll=1 focus=1`, `scripts/smoke_controls_overlay.sh`; docs/102 §2.2) | Recorded physical-controller scroll pass; rebinding time controls remains future work |
| Screen-reader contracts | **Partial** | Headless a11y smokes; manual procedure [[105 - Screen Reader Pass]] | Recorded platform screen-reader pass |
| Gamepad coverage | **Ready** | Editor palette/dialogs, menus, chat, settlement screens, and a pad-only build loop (`GAMEPAD_PLAYTHROUGH status=ok steps=7 menu=1 library=1 place=1 rotate=1 build=1 save=1 focus=1`) | Recorded physical-controller pass; non-movement rebinding for build actions |
| Road drag-run placement | **Ready** | Press-drag-release and two-click road runs preview per-cell validity and live cost with one fixed 512-cell MultiMesh (no mesh rebuild), commit one straight segment atomically through the charged bridge path, and cancel with Esc/right-click/pad B. `Ctrl+Z` removes the run and refunds exactly the charged amount; invalid water/duplicate/overlap/unaffordable runs keep the run armed and change nothing. Keyboard `Enter` and pad `A` reuse the existing primary action (`ROAD_DRAG status=ok checks=10 preview=1 cost=1 atomic=1 cancel=1 undo=1 refund=1 pad=1`; `scripts/smoke_road_drag.sh`); the preview pulse is skipped under Reduced motion; [[46 - Road Network]], [[102 - Settings and Accessibility]] | Recorded pointer/pad pass on target hardware; elbow/L-shaped runs remain out of scope |
| Household demand and capacity panel | **Ready** | F1 dashboard section reads live `city_summary` housing/jobs and `utilities_state` demand/capacity; labels Short, Balanced, and Over capacity; shows `—` when data is absent; EN/DE rows carry units and a11y names (`DEMAND_PANEL status=ok checks=59 housing=1 jobs=1 utilities=1 short=1 balanced=1 pad=1`) | Visual pass at 150% UI scale and a recorded screen-reader announcement |
| Monthly budget breakdown | **Ready** | F1 dashboard section reads one `budget_breakdown(seed)` payload built from the treasury's own categories (resident/business/settlement tax, refunds, wages, building/utility/service upkeep, loan service, construction) over one 30-day month at the live rates; income and expense rows show signed amounts, expanding a row reveals ranked utility, service, or loan contributors from the existing stores, a category with no monthly window reads `—` (never a fabricated zero), and the period line names the day and month length. Keyboard/pad rows reuse the gold ring; EN/DE labels plus signed-amount a11y names (`BUDGET_BREAKDOWN status=ok checks=85 income=4 expense=6 total=1 expand=1 empty=1 pad=1 period=1`; `scripts/smoke_budget_breakdown.sh`) | Windowed monthly construction/refund counters in the ledger; visual pass at 150% UI scale |

### Localization

|---|---|---|---|
| Text expansion / clipping | **Partial** | `LAYOUT_SMOKE checks=24`; `LAYOUT_150 ... pseudo=ok` runs a long-text pass at 150% | Visual pass on target hardware |
| Content pack validation | **Ready** | `townsmith-content validate` runs the shared `core_city` loader/registry path; `parity_matches_the_runtime_registry` pins packs, per-kind documents, id set, order, and checksum; `CONTENT_PARITY status=ok packs=3 documents=22 ids=22 checksum=e2afced3…` (`scripts/smoke_content_parity.sh`) | Live-pack adoption: placement costs and simulation still do not consume pack definitions (Phase 7 remainder) |
| Live-pack placement pricing | **Ready** | A live pack's `materials.json` `cost_per_litre` prices placements from counted voxels; base-only worlds keep the authored `stats.material_cost` byte-for-byte. The server recomputes and overrides a forged low authored cost (`LIVE_PACK_PRICING status=ok base=1 pack=1 forged=1 derived=1 checksum=18157d67c4bc8305`, `scripts/smoke_live_pack_pricing.sh`); [[17 - Materials and Structure]] §9.1 | Footprints, production, and simulation prices; bridge live pricing |
| Language packs / mod strings | **Partial** | `user://languages/*.json` data packs load on the first frame without a directory change, EN fallback per key, removal restores EN (`LANGUAGE_PACK packs=1 fallback=1`; `PACK_DISCOVERY status=ok startup=1 idempotent=1 fallback=1 removed=1`; docs/16). Packs may supply `font` / `fonts.body` / `fonts.display` plus up to four `fallbacks`; validation reports `font_valid: false` and the UI keeps the default (`PACK_FONTS status=ok checks=60 apply=1 fallback=1 invalid=1 rtl=1 default=1`; `scripts/smoke_pack_fonts.sh`) | Pack-supplied number formats; reviewed Arabic/Hebrew glyph coverage |
| Right-to-left groundwork | **Partial** | `RTL_LAYOUT status=ok checks=85 dir=1 mirror=1 fallback=1 pseudo=1` (`scripts/smoke_rtl_layout.sh`); `LanguagePacks.direction()` closed table + pack `direction` override; `PSEUDO_LOCALE_RTL ... dir=rtl`; main-menu root/overlay mirroring. An RTL pack keeps its font, mirrors covered anchors, keeps numeric runs LTR, and resolves Latin fallback (`PACK_FONTS ... rtl=1`) | RTL translations, reviewed Arabic/Hebrew glyph coverage, world HUD/dashboard/editor mirroring, recorded RTL visual pass |

### Content, mods, and multiplayer

|---|---|---|---|
| Data-first content IDs | **Ready** | Namespaced IDs, schema gate | — |
| Resource-pack voxel tiles | **Ready** | Data-only `voxel/tiles` document loaded through `resource_packs.gd` and applied by `voxel_materials.gd`; `RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1`; [[17 - Materials and Structure]] §10.1 | Painted/binary tiles, shader and per-material roughness overrides remain out of scope |
| In-game content hot reload | **Ready** | Pause-menu **Reload content packs** plus `--hot-reload`; staged validation, one toast + reasons, identity refusal, and a single tile apply pass (`PACK_HOT_RELOAD status=ok checks=<n> tiles=1 strings=1 atomic=1 identity=1 remesh=1 noclockskip=1`, `scripts/smoke_pack_hot_reload.sh`); [[06 - Modding and Resource Packs]] §6.4 | Editor chunk hot reload uses its existing `refresh_resource_packs()`; a live world has no voxel chunk meshes until building rendering adopts the atlas |
| Example mod on a clean install | **Ready** | `MOD_EXAMPLE status=ok entries=3 pack=tutorial:town`; `examples/mod/` | A released build + store install path |
| WASM mod sandbox | **Partial** | Deny-by-default validator (`MOD_SANDBOX checks=19 imports=0`); host ABI v0 specified with **D-046 (Proposed)**; the content-kind allowlist (**D-047**, six kinds + schema version + pinned view) and event bounds (**D-048**, 256/4096, drop-newest) are accepted and enforced as types in `crates/core_city/src/mod_abi.rs` (15 tests) | D-046 acceptance, execution runtime, import activation, blueprint dependency activation |
| Blueprint dependency inspection | **Ready** | Read-only `core_blueprint::inspect` reports each declaration as present/missing (mods before packs, stable order); the browser renders per-id markers (`BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=7`) and the editor refusal names only missing ids (`EDITOR_LIBRARY_DEPS checks=13 rows=2 blocked=1 loaded=1`); the loader stays deny-all | Dependency activation/resolution and a live content registry in the browser/editor |
| Blueprint activation preview | **Ready** | Pure `core_blueprint::preview_activation` returns dependency statuses, `would_load`, the definitions a package would add, and deterministic blockers for all five codes (`deps.missing`, `id.duplicate`, `kind.conflict`, `content.mismatch`, `package.corrupt`; 11 unit tests). The bridge adds `preview_blockers`/`preview_adds`/`preview_would_load` to the catalog and the details pane localizes them EN/DE (`BLUEPRINT_ACTIVATION_PREVIEW status=ok blockers=2 adds=3 ready=1 blocked=1 order=1`); activation stays unavailable | An actual activate/apply path, a live registry in the browser, and package insertion into a running world |
| Local pack selection | **Ready** | The mod manager toggles packs and saves a stable `user://mods.cfg` selection; unknown ids are ignored with a warning, Reset restores all, and a D-034 world whose pack is disabled is refused through the existing content-mismatch screen (`MOD_SELECTION status=ok checks=35 toggle=1 persist=1 apply=1 reset=1 mismatch=1 deny=1`; `scripts/smoke_mod_selection.sh`). Multiplayer stays server-authoritative. | Live-pack adoption by placement costs/simulation; server-side selection UI or command |
| Pack requirements and closure | **Ready** | Manifests declare exact `requires: ["ns:pack@1.2.0"]`; the manager resolves the transitive closure, auto-enables required packs, persists that closure, and refuses missing/version/cycle/self cases while treating `base` as a no-op (`MOD_REQUIRES status=ok checks=53 closure=1 missing=1 version=1 cycle=1 disable=1 identity=1`; `scripts/smoke_mod_requires.sh`). Disabling a required pack prompts to disable its dependents (Cancel keeps state) and a D-034 world whose closed pack set grows is refused with the existing `content_pack_mismatch` identity error. Core: `resolve_selection_closure` + `verify_world_pack_identity`. | Server-side selection/closure command; live-pack adoption still pending |
| Blueprint dependency activation | **Ready** | Pure `core_blueprint::activate_with_dependencies` resolves declared ids to library packages, returns a deterministic dependency-first order with a lexicographic tie-break, reports `deps.cycle`, and forwards every preview blocker (`DEP_ACTIVATION status=ok order=1 cycle=1 atomic=1 persist=1 base=1 missing=1 sequence=activation_dep,activation_house`). Server placement registers the set only after all checks and funds settle, saves it in the optional `activation` field, and a configured library missing a recorded id fails closed as `activate.missing`; base-only saves stay byte-identical | Browser-side activation UI and a live content-registry manifest merge |
| 2-player and 4-player co-op | **Partial** | Loopback/interest/vote smokes; `RECONNECT_STRESS clients=4 rounds=3`; `SOAK_24H_SMOKE` wrapper | 24-hour run on target hardware with four real clients |
| Authoritative placement and time | **Ready** | `SERVER_PLACEMENT`, time-vote smokes | — |
| Remote transport / TLS / auth | **Partial** | TLS listener, accounts, logout, admin kick, persisted admin ban/unban with expiry, served `ban_ip`/`unban_ip`/`list_bans` with expiry and a bounded page, exact-host and CIDR range IP bans (IPv4/IPv6, host routes, expiry, exact-key removal, `BAN_CIDR` list lines and `ban.cidr_invalid` for malformed prefixes), `--ban-list`/`--ban-add`/`--ban-remove`/`--ban-ip`/`--ban-remove-ip` CLI (`auth_ban_command_listen`, `served_ban_ip_listen`, `ban_cli`, `BAN_EXPIRY`, `SERVED_BANS`, `CIDR_BANS status=ok v4=1 v6=1 boundary=1 expired=1 malformed=1 precedence=1`) | `created_by`, production cert flow, and a real WAN soak |

### Release operations

|---|---|---|---|
| CI gate | **Ready** | Format, clippy, workspace tests, 17 editor contracts, 16 M0 smokes from one canonical list (CI matrix plus `M0_LIST` drift guard), save goldens, deterministic soak smoke | — |
| Reproducible benchmark scenes | **Ready** | docs/15 fixed routes/settings | Minimum-spec hardware run |
| Store build and packaging | **Partial** | Linux/Windows export presets + `PACKAGE_BUILD status=ok`; reproducible `manifest.json` beside `version.json` (`PACKAGE_MANIFEST status=ok ... target=dryrun`) with `PACKAGE_MANIFEST_SMOKE status=ok stable=1 sorted=1 sha=1`; local 72 MiB Linux export verified | Code signing, store metadata, CI templates, and license/NOTICE choice ([[09 - Open Questions]] Q-136) |
| Steam achievements / Workshop / cloud | **Missing** | — | Integration + store configuration |
| Marketing trailer and store page | **Missing** | — | — |
| Privacy and crash-consent copy | **Partial** | `[privacy] crash_reports` off/ask/always with EN/DE Settings copy and local-only reports (`PRIVACY_CONSENT status=ok default=ask off=1 ask=1 persist=1 capture=1`); [[107 - Privacy and Crash Consent]] | Platform crash upload, a native first-crash dialog, and localized store-policy copy remain external |
| Rollback plan | **Ready** | Atomic `.bak`, `--save-rotate 0..=10` chain, `--verify-save` (`SERVER_VERIFY`), `--verify-all` read-only chain report (`SERVER_VERIFY_ALL status=ok/degraded/failed`, SHA-256 per file, exit 0/1/2/3; `scripts/smoke_verify_all.sh`: `VERIFY_ALL_SMOKE status=ok ok=1 degraded=1 failed=1 json=1`), `scripts/rollback_check.sh` chain inventory (`ROLLBACK_CHECK status=ok`), and a deterministic rehearsal (`scripts/restore_drill.sh`: `RESTORE_DRILL status=ok steps=7 backups=4 corrupt=1 restore=1 verify=1 checksum=…`); [[106 - Rollback Runbook]] | A real drill on a staging server (its disk, permissions, live-service swap, and off-host copy) is still recommended |
| Server world stats | **Ready** | `townsmith-server --stats --save PATH [--json]` loads a save read-only and prints counts, population, and checksum (`SERVER_STATS status=ok version=1 content=base bytes=… checksum=…`); [[104 - Dedicated Server Runbook]] | — |

## 3. Exit-criteria gate

The Phase 8 exit criteria from [[08 - Roadmap]] map to these gates:

- [ ] Release candidate passes performance targets on minimum and recommended hardware — **requires the 1M render gate and a minimum-spec capture**.
- [ ] No known save-corruption or crash-on-load bugs — **goldens, corruption corpus and a clean 24-hour run must all be green**.
- [ ] A new player completes the tutorial without external help — **requires the recorded human playtest**.
- [x] The mod example works on a clean install — **validated headlessly; store install path still manual**.
- [ ] A 4-player dedicated server runs 24 hours without intervention — **not started**.

The automated half of this gate was rehearsed end to end on 2026-12-12 at `54a53e0`; every smoke, Rust/server test, save golden, and determinism pair passed, and the recorded human playtest remains the only M0 acceptance item. See [[108 - M0 Gate Evidence]].

## 4. Next order

1. Record the human playtest (docs/100) and close M0 acceptance.
2. Finish accessibility: key rebinding, colorblind/contrast, and a full screen-reader pass.
3. Add a migration fixture produced by a released build; the committed save goldens already pin current formats.
4. Build the WASM execution runtime/ABI behind its ADR; the validator and a data-only example pack already exist.
5. Run the minimum-spec render gate and the 24-hour four-player soak.
6. Build export presets and store packaging, then Steam integration and marketing.

## 5. Related

- [[08 - Roadmap]] — Phase 8 goals and exit criteria.
- [[15 - Benchmarks]] — routes, scenes, and benchmark rules.
- [[68 - Metropolis Gate]] — the 1M render gate.
- [[75 - Save Load Stress]] — atomic writes and corruption coverage.
- [[104 - Dedicated Server Runbook]] — server runbook and soak guidance.
- [[94 - Vertical Slice M0]] — the playable slice this checklist starts from.
- [[97 - M0 Release Note]] — what M0 ships and its known gaps.
- [[100 - Manual Test Checklist]] — the human session procedure.
- [[107 - Privacy and Crash Consent]] — consent modes, local-only evidence, deletion, and the store-submission checklist.
- [[108 - M0 Gate Evidence]] — the 2026-12-12 automated gate rehearsal and the remaining external playtest.
