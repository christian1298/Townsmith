---
title: Start Here
project: Townsmith
status: active
updated: 2026-12-09
tags:
  - townsmith
  - moc
---

# 00 — Start Here

> [!info] What this vault is
> This is the single source of truth for **Townsmith**, a voxel city-builder with two play modes. Every design and technical decision should live here before it lives in code. Each new session — human or AI — should start with this note and follow the reading path that matches its task.

## The one-minute pitch

**Townsmith** is a first-person voxel city-builder.

- In **Mayor Mode** you fly over a living city, place buildings, draw roads, manage water, power, money, pollution, and the needs of up to **1M+ NPC citizens**.
- In **Architect Mode** you enter the world in first person and build houses, shops, and factories voxel by voxel at **10 cm resolution**. You save what you build as a **blueprint** in a shared asset library.
- Every blueprint is a real simulation object. Its beds determine how many people can live there. Its rooms determine its class. Its materials determine what it costs and how tall it can stand.
- **Ages** of technology unlock new materials, building types, and production chains. A wooden house cannot be three stories tall; a steel-framed tower can.
- The world is a **procedurally generated, chunked region** you can build anywhere in — from a forest clearing to a coastal inlet. Settlements grow from a handful of huts to a **1M+ metropolis**.
- The game is built for **modding, resource packs, and self-hosted multiplayer** from the start.

One sentence: *Minecraft's build-anywhere authorship, Cities: Skylines' management at metropolis scale, and Teardown's voxel detail, in one persistent world.*

## Current status

> [!warning] Read the phase table carefully
> "Phases 0–5 complete" and "Phase 6 implementation complete" describe **systems and verification**. The first assembled player flow now exists as M0; [[94 - Vertical Slice M0]] defines it and [[97 - M0 Release Note]] records what it does and does not cover.

| Item | State |
|---|---|
| Phase | **Phases 0–5 complete; Phase 6 implementation complete (external exit evidence pending); Phase 7 partial; Phase 8 not started.** At master `75c7f44` (2026-12-02): protocol v1 and the authoritative executor, bounded interest views (#262/#266/#308), D-021 server-side time votes (#287), D-032 authoritative blueprint placement (#306/#308/#309), bridge content-addressed placement references (#311/#313), the full Godot placement UI (#318), and the D-033 settlement slice — core model (#319), server persistence (#321), bridge read model (#322), placement `build` enforcement (#323), protocol commands found/list/at/claim/rename/transfer/set-tax/release and membership invite/set-role/remove (#325–#330), and the read-only district-overview membership display (#333) — are merged. #331 adds the server `--content-hash` hello pin, #332 implements the D-035 bridge v1 read-only missing-pack inspection, #334 corrects the audit ledger, #336 adds dashboard membership detail, #337 adds the admin audit-log command, #338 adds the settlement tax-rate model, #340 adds the fail-closed client content-mismatch screen, #341 adds bridge settlement rename, #342 adds the settlement set-tax command plus dashboard/bridge tax display, #343 adds the bridge settlement mutation API, #344 adds a bounded pollable chat log, #345 adds a standalone settlement editor, #346 adds a synthetic chat panel, #339 proposes D-036/D-037, and #347 refreshes the Phase 6 docs. #348 adds the opt-in 3D chat client, #349 advisory blueprint locks, #350 the two-connection chat loopback smoke, #351 fail-closed content-aware placement, #352 proposes D-038 (placed-blueprint voxel edits) with Q-119/Q-120, #353 runs the standalone UI contract smokes in CI, #354 shows the settlement tax rate in the district overview, #355 localizes the chat panel EN/DE, #356 adds the dashboard `Shift+T` settlement tax cycle, #357 adds the capped settlement-store scale harness, #358 plans the remaining Phase 6 order in [[80 - Phase 6 Remaining Work]], #359 reconciles the wave, #360 proposes D-039 settlement-tax composition with Q-121/Q-122, #361 freezes the server save schema, #362 adds the settlement loopback smoke, #363 exposes blueprint locks in the placement UI, and #364 localizes the settlement editor and dashboard tax strings. #366 adds the pure D-039 tax-composition helper, #367 runs the multiplayer client smokes in CI, #368 fixes the nested content-mismatch smoke that path exposed, #369 adds bounded leases to advisory blueprint locks, #370 shows full owner/member/permission rows in the read-only district panel, and #371 proposes D-040 journal/rollback with Q-123/Q-124, #373 adds the bounded outbound queue foundation, #374 shows the lock lease in the placement badge, #375 adds opt-in lock retention across disconnect, #376 adds the local bridge player registry, and #377 proposes D-041 remote transport/auth with Q-125/Q-126, #379 adds server-side content-dependent placement validation, #380 adds `--retain-locks`, #381 selects settlement players from the local bridge registry, #382 adds the dashboard `Shift+C` claim, and #383 wires the outbound queue into the listen path, #385 makes an Admin force-unlock explicit and audited, #386 adds the `--content-ids` server registry flag, #387 adds local settlement release, #388 adds the dashboard `Shift+Y` transfer, and #389 pushes chat to live sessions over concurrent listen. #391 proposes D-042 server content registry modes with Q-127/Q-128, #392 adds the dashboard `Shift+X` settlement release, #393 scopes blueprint lock release to the player across concurrent sessions, #394 consumes pushed chat in the 3D client with a passive listener smoke, and #395 adds five concurrent-listener stress tests (backpressure, shutdown, session cap); #396 reconciles that wave, #397 fixes the Windows stress bound, #398 adds the chat unread HUD, #399 filters `audit_log` reads, #400 adds the D-042 content-registry manifest parser, #401 adds dashboard settlement rename, #402 extends the listener stress matrix, #404 wires opt-in `--content-registry` startup loading, #405 adds the read-only bridge manifest reader, #406 adds the chat panel unread badge, #407 adds dashboard settlement invite/role/remove controls, and #408 adds two-client lock loopback coverage. #410 adds a non-binding `--check-content-registry` CLI mode, #411 exposes `chat_seq` on welcome/snapshot, #412 proves chat catch-up across session resume, #413 merges catch-up batches deterministically in the chat panel, and #414 adds a read-only D-039 tax-projection preview to the dashboard, #416 resolves local member names in the dashboard, #417 adds the server save crash/restart matrix, #418 adds a deterministic malformed-frame corpus, #419 adds a blueprint corruption corpus, and #420 lists all blueprint locks in the placement UI; #422 adds the optional-store save matrix, #423 a content-manifest corruption corpus, #424 a connected-client settlement readout, #425 a content-identity envelope corpus, #426 district-panel member names, and #427 a settlement rejection corpus; #428 adds settlement list paging, #429 a settlement-list benchmark, #430 the connected-settlement reference doc, and #431 connected-client settlement mutations, #433 read-only bridge settlement paging, #434 a settlement paging fault corpus, #435 settlement-editor paging, #436 a bridge save/load composition matrix, and #437 connected-client transfer plus paged lists; #439 caps dashboard member rows, #440 wires the chat panel badge, #441 adds the `server_status` read, #442 plans the production settlement UI, and #443 adds a chat rejection corpus. #445 adds a standalone server-status panel, #446 a paged Viewer player roster, #447 save-before-exit on SIGINT/SIGTERM, #448 a content-registry parser benchmark, and #449 the first read-only production settlement screen shell; #451 adds a bridge player-registry matrix, #452 a content-registry startup security matrix, #453 a player-roster fault corpus, and #454 local mutation actions on the production settlement shell; #456 adds a 256-player registry benchmark, #457 roster/settlement paging TCP integration, #458 a connected settlement wire probe, #459 server-status failure coverage, and #460 retained-lock reconnect proof, #462 a content-manifest reader fault matrix, #463 shutdown-under-load coverage, #464 deterministic chat-panel focus, #465 the connected settlement screen adapter (read/paging/rename/tax), and #466 a UI localization audit; #468 the D-038 placed-blueprint voxel-edit log, #469 the D-040 journal record/chain, #470 a bridge settlement mutation fault matrix, #471 a concurrent chat load smoke, #472 the full connected settlement mutation set, #473 serial shutdown-load tests, and #474 shutdown-handler readiness. #476 adds bridge save/load composition faults, #477 degraded-network listener cases, #478 server-status watch mode, and #479 a layered settlement rejection smoke, #481 the local roster save/load matrix, #482 server-status watch fault handling, #483 the newer-command protocol corpus, #484 connected-transport resilience, and #485 the production screen focus model, #487 cross-checks server content-registry selection, #488 embeds the production settlement screen with a shared core, #489 adds bridge settlement-page parity, and #490 adds chat-panel gamepad navigation, #492 hardens the pure voxel-edit model, #493 adds concurrent server-status watcher load, #494 automates the four-player exit script, #495 hardens the pure journal model, #496 adds `--lock-lease-ticks`, #497 adds settlement-screen gamepad navigation, and #498 removes accidentally committed generated uid files; #500 adds a stalled status-watcher isolation test, #501 chat-panel virtual-keyboard intent, #502 fail-closed future-version saves plus a version matrix, #503 the settlement-screen modality footer, and #504 the Admin command-surface harness; #506 exposes pause in `snapshot`/`server_status`, #507 adds the start menu, #508 adds chat screen-reader semantics, #509 adds segmented-transport coverage, #510 adds the connected roster picker, and #511 fixes the cross-PR match; #514 pins additive `paused` wire compatibility, #515 adds time-vote screen-reader semantics, #516 shows pause state in the 3D client HUD, #517 adds pause to the status panel, #518 adds settlement-screen screen-reader semantics, and #519 adds a bounded step-count latency proxy. #521 pins pause persistence across restart, #522 adds status-panel screen-reader semantics, #523 adds district-panel a11y/gamepad navigation, #524 adds settlement-editor a11y/gamepad navigation, #525 adds the destructive-confirmation modal, and #526 adds persisted master-volume settings to the start menu. #528 adds screen-reader semantics to the 3D world client HUD, and #529 adds them to the start menu and Settings overlay. #531 adds the settlement stale-revision badge and retry, and #533 makes the retry reachable from keyboard and gamepad. #535 adds the bounded four-player soak, and #536 adds placement-lock screen-reader semantics. Locale world keys are 665. #540 pins the F-029 population seed guard; #541 adds policy-editor gamepad navigation. #543 records the F-030 lot-seed fix, #544 pins the `seed_mismatch` preview code, and #545 records that test; #546 adds the read-only `terrain_chunk_cells(chunk_x, chunk_z)` bridge query, #547 records it, #548 pins chunk-local delta edit order, #549 adds the `TERRAIN_CHUNK_CELLS` border-edit smoke (F-036 fixed; `cells=256`), and #550 adds blueprint-editor screen-reader semantics (`BLUEPRINT_EDITOR_A11Y status=ok checks=57`). #553 pins the preview-level F-030 lot seed guard (`lot_preview_result` world → roads → lots ordering, matching and foreign stores), and #554 adds deterministic blueprint-editor gamepad navigation (`BLUEPRINT_EDITOR_GAMEPAD status=ok checks=20`); #555 reconciles wave 38, and #556 exposes the configured blueprint-lock lease and retention policy as read-only additive `server_status` fields (`lock_lease_ticks`, `retain_locks`), which are server configuration and excluded from the world checksum; #557 reconciles wave 39, and #558 adds the `status_lock_policy` integration coverage for those fields, leaving the suite at 1981 tests (1974 unit/integration + 7 doctests), #560 reads the world-scene chunk cells from the bridge (F-036 follow-up), and #561 renders the lock-policy rows in the server status panel (`SERVER_STATUS_PANEL_POLICY`); #562 reconciles wave 41, and #563 pins that the transport-only session rejects `server_status` with `status.unavailable` without moving tick or checksum, leaving the suite at 1982 tests (1975 unit/integration + 7 doctests). This wave (#567–#575) adds the kind-aware content-registry lookup (`ContentRegistryManifest::exact_entry`/`provides_kind`, #567), the standalone account-file and session-token modules (#568), the crash-safe journal runtime over the pure journal model (#569), the settlement tax resolver with owner attribution (#570), the kind-aware blueprint dependency provider (#571), the `--accounts` startup check plus `--account-add` provisioning CLI (#572), the kind-provider package loader (#573), the journal CLI open/check/close helpers (#574), and persisted settlement tax accrual in `Economy` (#575), leaving the suite at 2064 tests (2053 unit/integration + 11 doctests). The follow-on wave (#585–#590) lands the rustls transport foundation with PEM loading, `tls.*` codes, ALPN `townsmith/1`, and a handshake deadline (#585), the D-038 placement-edit protocol types and bounds with wire-page cap `PLACEMENT_EDITS_PAGE_CAP` (#586), live append of decided commands to the D-040 journal with `canonical_command_checksum` and a non-fatal `SERVER_JOURNAL status=error action=append` path (#587), the settlement-tax city-loop matrix plus `scripts/bench_settlement_tax.sh` (#588), the accepted-D-038–D-042 docs propagation (#589), and Windows skips for the POSIX truncation probes (#590), leaving the suite at 2124 tests (2112 unit/integration + 12 doctests) after wave 45; the Phase 6 exit gate measures **2173 tests** (2161 unit/integration + 12 doctests, including the `townsmith-bench` bin tests) on master `75c7f44` (2026-12-02). D-038–D-042 are all **Accepted** (2026-11-30) with Q-119–Q-128 answered Option A each, and D-043 is **Accepted** (2026-12-02); their implementation is merged except the D-041 ban/logout/kick remainder. D-038 (placed-blueprint voxel edits) is specified in [[79 - Voxel Edit Sync]]: the pure core model (#468/#492), protocol types (#586), server apply path (#587), save store (#598/#602), interest revisions (#599/#603), bridge call (#610), and in-engine editor with add-only undo (#620/#627) are merged. D-033 is **Accepted** (core model + server protocol/persistence/bridge read model/build enforcement); the dashboard has settlement tax, claim, transfer, release, rename, invite, role-cycle, and remove controls, and the placement client exposes package locks; the server and bridge economy ticks collect the tax rate. D-039 (settlement-tax composition) is **Accepted** with the pure helper (#366), the read-only preview (#414), persisted accrual (#575), and the city-loop surcharge matrix (#588); the server economy tick (#582) and bridge tick (#597) collect the rate. D-040 (authoritative command journal and Admin rollback) is **Accepted** with the core record/chain (#469/#495), the crash-safe runtime (#569), the CLI helpers (#574), live append (#587), bounded Admin rollback with a 32-boundary ring (#604), and the deterministic rollback smoke (#609). D-041 (remote transport and authentication) is **Accepted** with accounts/tokens (#568), the `--accounts` check and provisioning (#572), the rustls foundation (#585), the TLS listener (#596), authenticated join with 24 h rotating tokens (#600), and the TLS world view (#622) are merged; bans and kick remain. D-042 (server content registry modes) is **Accepted** with the parser (#400), the opt-in startup path (#404), the bridge reader (#405), the check mode (#410), and the kind-aware lookup/provider (#567/#571); the Q-127 namespace policy is closed out (#619) and multi-pack merging is explicitly out of scope for v1. D-034 is **Accepted** with bridge v1 in #313. Phase 6 gaps: auth bans/logout/kick and the combined TLS+auth client (in progress), plus the external evidence; the D-038, D-039, D-040, D-041, and D-042 implementation gaps are closed; the connected settlement surface (readout, mutations, transfer, paging, wire probe, destructive confirmation), dashboard member cap, chat badge, `server_status`, player roster, retained-lock reconnect, shutdown save, and bridge save/load matrix are done; the stale-revision badge/retry is implemented (#531). [[80 - Phase 6 Remaining Work]] is the dependency order. Phase 7 is de-risked only (D-027 `.tsbp`; D-006 accepted 2026-12-03; D-035 accepted 2026-12-03; D-036/D-037 Proposed; Q-129 records the D-035 follow-ups). The remaining external gates are Q-101, the one-hour four-player session, real WAN hardware, and the Phase 5 1M/RTX 3060 render gate; see [[89 - Phase 6 Exit Summary]]. |
| Playable slice | **Playable (M0).** New City → founding marker → curated starter kit → five-step tutorial panel → pause menu → resume/autosave → toasts/free-play guidance, with a one-shot opening fly-in (#687/#689–#693/#697–#704). `M0_SMOKE status=ok smokes=16` is the local aggregate gate; CI runs all sixteen individually. Remaining: one recorded human playtest and the external Phase 5/6 gates. See [[97 - M0 Release Note]]. |
| Code | Rust workspace plus a Godot 4 shell. City, world, server, and benchmark paths are implemented; see [Code inventory](#code-inventory). |
| Engine | **Accepted:** Godot 4 shell + Rust core via GDExtension. The Phase 0 spike passed; the 3060-class 1M 30 FPS gate remains open for Phase 5. See [[04 - Engine and Stack]] and [[10 - Decisions]]. |
| Team | **Accepted:** 2–3 full-time generalists; Rust/Godot experience or willingness to learn. |
| Language | **Accepted:** Rust is the primary implementation language from Phase 0; GDScript is shell/UI only; C++ is the fallback. See D-011. |
| Voxel size | **Accepted:** 10 cm × 10 cm × 10 cm = 1 liter. See [[03 - Voxel and Scale]]. |
| World | **Accepted:** procedurally generated, chunked, effectively infinite, build anywhere; 1 m terrain + 10 cm buildings. See D-016. |
| Population | **Accepted target:** 1M+ citizens in a late-game metropolis, via cohort simulation, on 8-core/16-thread + RTX 3060-class hardware. **Expectation: ~30 FPS at 1080p**; dedicated server recommended for simulation. See D-017. |
| Benchmark | **Accepted:** deterministic Early/Mid/Late scenes, fixed camera routes, player results + JSON/CI. See [[15 - Benchmarks]]. |
| Time control | **Accepted:** single-player Mode B auto-pauses; multiplayer uses admin `time.control` or a simple-majority online vote. Pause is a shared design freeze: simulation stops, editing continues, no auto-resume. See D-021. |
| Localization | **Accepted:** English + German at launch; key-based, moddable language packs; per-player locale. See [[16 - Localization]]. |
| Construction | **Accepted:** placing a building creates a phased construction site, built by trade crews over time; no pop-in. See D-023. |
| Building progression | **Accepted:** tent/shed → timber → stone → half-timber → brick → concrete → steel/glass; material-based max stories/height/span; composite allowed. See [[17 - Materials and Structure]]. |
| Basements | **Accepted:** cellars/utility basements at launch; underground parking later; no material minimum height. See D-025. |
| Authoring | **Accepted:** workshop/creative editor first; build-anywhere placement; permissioned live editing later. See D-026. |
| Destruction | **Accepted:** none in v1; cosmetic damage and repair later. See D-008. |
| Server placement | **Accepted and implemented (D-032, #306):** server-authoritative `place_blueprint` with a pre-seeded content-addressed `.tsbp` library, hash-only command, JSON policy registry, deterministic placeholder terrain, and optional `ServerSave` placement/construction fields. The server record uses the content-addressed reference `tsbp:blake3:<hex>` and never exposes a filesystem path. The **bridge/world save** keeps the recorded absolute `blueprint_path`; the opt-in `world_save_with_library` (#311) adds an optional `tsbp:blake3:<hex>` `blueprint_ref`, and a default plain `world_save` still writes no reference. Portable load (#302) remains opt-in. Upload/fetch, mod auto-download, rollback, demolition/refunds, per-settlement permissions, ghost preview, and a full Godot placement UI were **not v1**; #309 added a debug client path, and #318 replaces it with a catalog-driven placement UI (ghost, rotation, authoritative results); #331 adds the server `--content-hash` hello pin, which rejects a mismatched client content hash before registering a player or mutating session state. |
| Biggest open risk | Whether 1M+ at ~30 FPS on RTX 3060-class hardware with real 10 cm building detail is tractable. The box-city MultiMesh path is measured well above target on an RTX 4080; the target 3060-class run and voxel building LOD remain. See [[03 - Voxel and Scale]], [[23 - City Rendering Benchmark]], and [[09 - Open Questions]]. |
| Next action | **M0 is playable; the recorded human playtest is the only open M0 acceptance item.** [[97 - M0 Release Note]] covers the session, verification, and known gaps. The next implementation wave is M0 guided flow and save depth (step hints, controls help, starter-step highlighting, named save slots); Phase 7 still has live definitions in placement/simulation, mod-manager enable/disable/reorder, and migration fixtures open, and the external Phase 5/6 gates are unchanged. See [[94 - Vertical Slice M0]] and [[91 - Phase 7 Modding Plan]]. |

> [!note] Wave 45 (2026-12-02)
> The Phase 6 remainder closed its implementation gaps: provider loader and registry placement coverage, the crash-safe journal CLI and live append, the settlement-tax treasury consumer (#597), the rustls TLS listener (#596), account roles with `auth_join`, the plain-`hello` gate, and 24 h tokens with rotation/revocation (#600), the authenticated Godot client probe (#605) and four-player account-role harness (#606), the D-038 voxel-edit protocol, in-memory apply, save store, persistence, and save matrix (#587/#598/#602), per-building `placement_revision` in interest views (#599) and the 3D client (#603), and the bounded D-040 Admin rollback with a 32-boundary ring, checksum-matched preview/apply, confirm gate, audit, and client resync (#604). `[[82 - Journal and Rollback]]` §5 and `[[83 - Remote Transport and Authentication]]` describe the shipped behavior; `[[79 - Voxel Edit Sync]]` now lists only the bridge call and editor UI as remaining. The full Rust suite is green, including the new `journal_rollback_listen`, `four_player_auth`, and `placement_edit_matrix` integration tests.

> [!note] Wave 46 (2026-12-02)
> The Phase 6 exit wave merged #607–#630: 3D placement-edit deltas (#608) and the bridge voxel-edit call (#610), the deterministic rollback smoke (#609), the save-schema freeze draft (#611) and D-043 acceptance (#621), chat reconnect catch-up (#612), the voxel-edit batch benchmark (#613), developer TLS certificates (#614) and the pinned-CA TLS probe (#615), four-player settlement ownership (#616), CI rollback/TLS smokes (#617), the deterministic WAN-jitter harness (#618), the Q-127 namespace close-out (#619), the in-engine voxel editor (#620) with add-only undo (#627), the TLS world view (#622), the docs/82 rollback sync (#623), the docs/80 audit (#624), the benchmark-baseline refresh (#625), blueprint-lock renewal on resume (#626), the voxel editor accessibility contract (#628), and the authenticated client over TLS (#629). Phase 6 is implementation-complete; the verification pins, external evidence, and accepted gaps are in [[89 - Phase 6 Exit Summary]] and [[80 - Phase 6 Remaining Work]].

> [!note] Wave 53 (2026-12-05)
> M0 playable-slice wave plus the post-Phase-6 audit fixes. The first assembled loop ships: New City entry, founding-site marker, curated starter kit, five-step objective panel with screen-reader live region, campaign toasts, pause menu with audio settings, autosave/resume, corrupt-save rejection, and free-play completion (#682–#699). The security/performance audit branch merged as #695/#696 across 51 Rust files (protocol bounds, save-read caps, flow caching, benchmark argument validation). Wave 53 gate: **2,391 tests** (**2,375 unit/integration + 16 doctests**, 92 binaries) on master `934de36`, exit 0. Still open: recorded human playtest, balance from it, founding camera/free-play polish, playtest capture friction fields, performance evidence, and live-content definitions in simulation (Phase 7).

> [!note] Wave 64 (2026-12-06)
> Save-flow and door-history wave. The pause menu can save to a chosen slot (cycle 1→2→3, status `Saved slot N`, HUD `Saved HH:MM · slot N`), restoring the previous slot if the save fails (`PAUSE_SAVE_SLOT checks=4`, #744). Editor undo/redo now restores door entities, not just their voxels, via a door delta in each history entry (`EDITOR_DOOR_REDO checks=11 undo=1 redo=1`, #745). The editor roadmap/guide gained the save-cap and autosave-cost evidence (#743). Wave 64 locale: editor 181 / world 794 keys, 0 missing. Wave 64 gate: exit 0, **2,420 tests** (**2,404 unit/integration + 16 doctests**, 92 binaries) on master `f4aba1b`. Remaining: palette chips/stats, metadata form, thumbnail/library save, undo history panel, first-run card, editor a11y, recorded human playtest.

> [!note] Wave 68 (2026-12-08)
> Save, browser, and evidence wave. Autosave writes off the main thread (`AUTOSAVE_ASYNC checks=13 synced=1 busy=1 cleaned=1 prepare_ms=0.48`, #781) and M0 is now sixteen smokes. CI runs all sixteen editor contracts (#779); the browser gained a filter (`BLUEPRINT_BROWSER checks=80`), full keyboard navigation (`checks=97 ... keys=1`, #787), and a menu entry; the editor gained gamepad dialogs (#782), a confirmed Back to menu, and HUD-free thumbnails (`EDITOR_BACK checks=9`, `EDITOR_THUMBNAIL checks=13 crop=1`, #788). Save slots can be duplicated (`MAIN_MENU_SLOTS_COPY checks=18`, #784), the playtest wrapper captures world+editor (`FULL_PLAYTEST_SESSION`, #783), the session report explains its metrics (#785), and a chunk-vs-full remesh benchmark measures ~79× (`bench_editor_remesh`, #786). Locale: editor 272 / world 803 / content 34, 0 missing. Gate on `8618998`: exit 0, **2,424 tests** (2,408 unit/integration + 16 doctests, 93 binaries). Remaining: thumbnail repair, authored textures, wider volumes, and the recorded human playtest.

> [!note] Wave 67 (2026-12-08)
> Authoring round-trip and evidence wave. The editor gained a **Library** popup that imports library packages (`EDITOR_LIBRARY_IMPORT checks=19`), a confirmed **New** reset (`EDITOR_NEW checks=10`), door hinge/axis controls (`EDITOR_DOOR_CONFIG checks=9`), stats warnings (`EDITOR_STATS_WARNINGS checks=7`), and a last-save summary in metrics (`EDITOR_METRICS checks=20`). The browser shows thumbnails (`BLUEPRINT_BROWSER checks=64`), the menu opens it (`MAIN_MENU checks=18 checksum=349ec532`), a nested save is refused (`AUTOSAVE_UI checks=7`), and `scripts/editor_playtest_session.sh` wraps a recorded editor session (#772). CI now runs nine authoring contracts. Locale: editor 267 / world 796 / content 34, 0 missing. Gate on `d5c258d`: exit 0, **2,422 tests** (**2,406 unit/integration + 16 doctests**, 92 binaries); M0 aggregate fifteen smokes. Deferred: async autosave thread split, missing-thumbnail repair, and the recorded human playtest.

> [!note] Wave 66 (2026-12-07)
> Authoring-completion wave. The editor gained a metadata form (`EDITOR_METADATA checks=21`), a read-only undo history panel (`EDITOR_HISTORY_PANEL checks=18`), a first-run card (`EDITOR_ONBOARDING checks=22`), save-to-library (`EDITOR_LIBRARY_SAVE checks=15`), a standalone library browser (`BLUEPRINT_BROWSER checks=54`), 128×128 thumbnails (`EDITOR_THUMBNAIL checks=11`), labelled palette chips (`EDITOR_PALETTE checks=73`), a live stats readout (`EDITOR_STATS checks=27`), a widened a11y contract (`BLUEPRINT_EDITOR_A11Y checks=144 labelled=24`), and opt-in usage metrics (`EDITOR_METRICS checks=18`). The world skip-unchanged autosave (`AUTOSAVE_DIRTY checks=13`), the fifteen-smoke M0 aggregate, full CI parity, the `./run.sh` launcher, and the seven-route manual checklist ([[100 - Manual Test Checklist]]) landed alongside. Locale: editor 235 / world 794 / content 34, 0 missing. Gate on `2bffc73`: exit 0, **2,422 tests** (**2,406 unit/integration + 16 doctests**, 92 binaries). Remaining: authored textures, async autosave, wider volumes, a Save As dialog, and the recorded human playtest.

> [!note] Wave 65 (2026-12-07)
> Editor palette and M0 suite honesty wave. The editor palette now renders nine labelled chips with number, localized name, one-line description tooltip, and active highlight (`EDITOR_PALETTE status=ok checks=73 chips=9 active=1`, #747). The M0 aggregate now runs fourteen smokes: it includes `autosave_ui` (previously counted but never run), plus `save_slots` and `main_menu_slots` (`M0_SMOKE status=ok smokes=14`, #748). The CI `Godot M0 smokes` job gained the matching Autosave UI, Save slots, and Main menu slots steps because it never ran the aggregate. Rust is unchanged since the `f4aba1b` gate: exit 0, **2,420 tests** (**2,404 unit/integration + 16 doctests**, 92 binaries). Remaining: metadata form, thumbnail/library save, undo history, first-run card, editor a11y, async save, and the recorded human playtest.

> [!note] Wave 63 (2026-12-06)
> Editor roadmap and save-safety wave. `docs/99 - Editor Roadmap` inventories the shipped authoring tools, exact verification markers, honest gaps, and a prioritized next ten (#740). Server save writes now fail closed above 256 MiB with `save.too_large` before any `.tmp` or backup rotation; reads still accept 512 MiB, and the bridge reports the same code for its 64 MiB cap (#741). An evidence-only autosave probe times ten saves at a ~20 ms median (`AUTOSAVE_HITCH status=ok runs=10 median_ms=19.99 max_ms=22.89`), which is a real frame hitch and the basis for a later async save slice. Wave 63 gate: exit 0, **2,420 tests** (**2,404 unit/integration + 16 doctests**, 92 binaries) on master `ee9d32c`. Remaining: palette chips, metadata form, thumbnail/library save, undo history, in-game Save As, and the recorded human playtest.

> [!note] Wave 62 (2026-12-06)
> Editor authoring and save clarity wave. The editor gained a 160×160 m drafting grid with 1 m cells, 8 m majors, 42 ruler labels, a `G` toggle, and a 10 Hz cell/height readout (`EDITOR_GRID checks=15 lines=644 labels=42`, #738). The main menu now summarizes what Continue opens (`Continue “<name>” — <date>` / multi-save count) with a bounded `Slots: n/3` line (`MAIN_MENU_SUMMARY checks=4`, #737). The string audit was refreshed to 0 missing keys and records two minor German gaps (`docs/96` §8, #736). Wave 62 locale: editor 181 / world 791 keys, 0 missing. Rust is unchanged since the `1f5473c` gate: exit 0, **2,419 tests** (2,403 unit/integration + 16 doctests), 92 binaries. Remaining: named palette chips, metadata form, thumbnail/library save, undo history, editor a11y pass, in-game Save As, and the recorded human playtest.

> [!note] Wave 61 (2026-12-06)
> Editor authoring and save-management wave. The editor gained a verified in-editor help overlay, rectangular selection copy/cut/paste, `line` and `box` shape brushes, and `M`/`Shift+M` mirroring across X/Z with the same undo batch and dirty set (#730/#731/#734). Save slots can now be renamed through a `slots/slot-N.meta.json` sidecar and deleted with confirmation; the save JSON itself is never rewritten, and corrupt slots can be deleted (#733). Optional package metadata remains manifest-only (#729). EN/DE is 177 editor / 786 world keys with 0 missing. Rust is unchanged since the 2,419-test gate on `1f5473c`; #733/#734 are Godot/docs only. Remaining editor gaps: grid/ruler, named palette chips, metadata form, thumbnail, save-to-library, undo history, editor a11y pass; M0 Save As; recorded human playtest.

> [!note] Wave 60 (2026-12-06)
> Blueprint authoring wave. Optional package metadata (`name`, `author`, `tags`) is validated and part of the canonical manifest only when present, so old packages stay byte-identical (#729). The editor has an in-editor controls overlay (`?`/F12, 18 verified rows, `EDITOR_HELP checks=8 rows=18`, #730) and rectangular selection copy/cut/paste (`V`, 32³ cap, air-only paste, one undo batch, `EDITOR_SELECTION checks=13`, #731). EN/DE editor keys are 158. Wave 60 gate: exit 0, **2,419 tests** (**2,403 unit/integration + 16 doctests**, 92 binaries) on master `1f5473c`. Remaining editor gaps: line/box fill, mirror, grid, named palette chips, metadata form, thumbnail, save-to-library, undo history; M0 slot rename/delete and Save As; recorded human playtest.

> [!note] Wave 59 (2026-12-06)
> Blueprint editor follow-through. The `X` brush cycle shipped unbound in #719 and is now bound (#725); the door brush places a real `DoorSpec` and `E` toggles it open/closed with an atomic blocked check (#727); [[98 - Blueprint Editor Guide]] documents the verified controls (#726). Markers: `EDITOR_DOOR status=ok checks=8 open=1 closed=1 blocked=1`, with `EDITOR_SMOKE`, `EDITOR_CHUNK_MESH checks=7`, and `EDITOR_SURFACE checks=8 shader=ok` unchanged. EN/DE editor keys are 115 with 0 missing. Wave 59 gate: exit 0, **2,408 tests** (**2,392 unit/integration + 16 doctests**, 92 binaries) on master `5d739d9`. Remaining: authored textures, line/fill/mirror/copy-paste/grid, metadata/thumbnail/library save, slot rename/delete and Save As, and the recorded human playtest.

> [!note] Wave 58 (2026-12-06)
> Editor and M0 robustness wave. The blueprint editor fly camera dropped from 6 to 2 m/s (Shift 3×) and the volume renders per-material vertex colours instead of a beige override (#718); the X-cycled brushes add `1x2x1` door and `2x1x1` shapes with atomic undo (#719); edits now remesh only the touched chunk plus a boundary neighbour instead of all 75 chunks (#720). A pure `core_voxel::door` model defines the 1×2×1 cell pair, hinge, swing, and `door.*` codes (#721) but is not wired to the editor yet. The world HUD shows `Saved HH:MM`, keeps failures sticky, and retries with R/Enter (`AUTOSAVE_UI checks=6`, #722). A procedural triplanar shader gives voxel surfaces mortar/grain detail without an atlas (`EDITOR_SURFACE checks=8 shader=ok`, #723). EN/DE is 773 keys with 0 missing. Wave 58 gate: exit 0, **2,408 tests** (**2,392 unit/integration + 16 doctests**, 92 binaries) on master `beee4f2`. Remaining honest gaps: authored textures/atlas, door editor wiring and open/close interaction, line/fill/mirror/copy-paste, slot rename/delete, and the recorded human playtest.

> [!note] Wave 57 (2026-12-06)
> Guided play and playtest evidence. The campaign now teaches the next trade action (select a completed job building and press I/U/K) once per step, and auto-selects the cottage on the house step unless the player cycles starters (#715). The playtest capture records `help_use` counters (hints, controls help, slot switches) and F11 live friction marks without breaking the per-stage friction schema (#716). `M0_SMOKE` now runs twelve headless smokes. The Rust gate remains **2,391 tests** on `9ad5364`; Rust is unchanged through `098c6f0`, and every change since is Godot/docs only. Remaining: recorded human playtest, slot rename/delete, autosave indicator/retry, in-game Save As, and first-run onboarding.

> [!note] Wave 56 (2026-12-05)
> M0 guided-flow and save-depth wave: objective hints (`base.ui.campaign.hint.*`) and an in-game controls overlay (`?`/F12) teach the loop; the panel shows a `completed/total` badge; three autosaving slots gain a menu picker with timestamps and corrupt-slot handling. The EN/DE audit refresh measures 768 keys per locale, 0 missing, and the `check_locale.sh` gate is green. Gate: **2,391 tests** (2,375 unit/integration + 16 doctests), 92 binaries on `9ad5364`, exit 0. Remaining M0 acceptance evidence is the recorded 30–45 minute human playtest; deferred polish: world-side trade toast/cottage auto-select, autosave indicator, save retry, Save As, playtest hint/help counters.

> [!note] Wave 55 (2026-12-05)
> M0 guided-flow wave. The objective panel now teaches the control for the current step (`CAMPAIGN_PANEL_HINT`), an in-game controls overlay opens with `?` or F12 (`CONTROLS_HELP`), and three numbered autosaving slots replace the single save file with a legacy `world.json` fallback (`SAVE_SLOTS`). `scripts/smoke_m0.sh` runs eleven smokes. Docs/94 §23–§25 record the behavior; the recorded human playtest (M0.6) remains the only M0 acceptance gap.

> [!note] Wave 54 (2026-12-05)
> M0 playable close-out. The pause menu gained master volume/mute (#699); the main menu probes the save and hides Resume for a corrupt file, with a save timestamp hint (#697); campaign toasts cover objective completion, first residents, and settlement founded (#698); a one-shot opening fly-in and a persistent free-play hint landed (#702); playtest capture gained per-stage friction, notes, time-to-first-placement, and completion time, with an evidence-only `CAMPAIGN_PERF` frame probe (#701); all six M0 balance knobs moved into `godot/campaign_balance.gd` and `smoke_m0.sh` runs nine smokes (#704); and the M0 string/EN-DE audit found 725 keys per locale with zero blockers (#703). The Rust gate is exit 0 at **2,391 tests** (2,375 unit/integration + 16 doctests), 92 binaries on `69b29bc`; #697–#704 are Godot/docs only. **Playable slice: M0**, with the recorded human playtest still open. See [[97 - M0 Release Note]].

> [!note] Wave 52 (2026-12-04)
> Phase 7 live-content integration wave. The authoritative world can hold a resolved live pack as process-only state and answer `content_definition { kind, id }` reads for materials, props, rooms, recipes, buildings, and tech; blueprint dependency resolution accepts the live pack id as a `mod` provider (#678). The bridge can resolve, hold, read, and clear the same pack without applying it to rendering or simulation (`load_live_content`, `live_content_json`, `content_definition_json`, #680). A 1,000-pack runtime-content benchmark records a 4.6–5.4 ms build median and 5.1–6.8M lookups/s (#679). Wave 52 gate: **2,313 tests** (**2,297 unit/integration + 16 doctests**, 90 binaries) on master `f978007`, exit 0. Live definitions are still not consumed by placement costs, footprints, production, or simulation; mod-manager live-pack selection, EN/DE, migration fixtures, and D-036/D-037/D-044 remain open.

> [!note] Wave 51 (2026-12-04)
> Phase 7 live-content wave. D-045 is accepted (#670); `RuntimeContent` resolves a base layer plus one live pack with fail-closed conflicts and a canonical `documents_checksum` (#671); the server save gained an outer v3 `content { pack_id, pack_version, documents_checksum }` identity and a fail-closed load matrix (#672); `--content-packs DIR --live-pack ID` resolves the opt-in pack at startup and prints `SERVER_CONTENT_LIVE` (#673); `townsmith-content resolve` emits the merged runtime checksum (#674); CI now gates both resolve paths (#675); D-037 stays Proposed with sequencing after live world resolution (#676). Wave 51 gate: **2,303 tests** (**2,287 unit/integration + 16 doctests**, 89 binaries) on master `f3e579d`, exit 0. Live definitions are still not consulted by placement or simulation; that, the bridge mirror, mod-manager selection/EN-DE, and migration fixtures remain open.

> [!note] Wave 49 (2026-12-04)
> Phase 7 live-content planning wave. D-045 is **Accepted (2026-12-04)** for one opt-in live content pack per server world with a saved identity (outer v3), and [[93 - Live Content and Save Identity]] records its implementation contract and load matrix (#664/#668). The Copper Age pack now demonstrates every document kind — recipe, building, and tech — with `CONTENT_VALIDATE status=ok packs=2 definitions=19 ... errors=0` (#665). The mod manager reads `content_packs_json` by default with a source marker and fixture fallback (#666), and the real 3D world scene applies `world/road_albedo` / `world/building_albedo` resource overrides with a magenta placeholder for missing assets (#667). Wave 50 gate: **2,282 tests** (**2,267 unit/integration + 15 doctests**, 87 binaries), exit 0. Live-pack application, adoption/switching (Q-130), mod-manager enable/reorder plus EN/DE, and migration fixtures remain open.

> Phase 7 content-document wave. Typed materials/props/rooms/recipes/buildings/tech documents and document merge with cross-reference validation (#654/#660), a Godot resource texture-override preview (#655), a read-only mod-manager panel (#656), the bridge `content_packs_json` feed (#657), a 1,000-pack content-merge benchmark (#658), a non-binding server `--check-content-packs` startup check (#659), and `townsmith-content validate` (#661). A bench compile break from the new document kinds was fixed (#662). Mod-manager localization was attempted and reverted (developer-only surface). Wave 49 gate: **2,282 tests** (**2,267 unit/integration + 15 doctests**, 87 binaries) on master `9c85149`, exit 0. See [[91 - Phase 7 Modding Plan]] §9.

> [!note] Wave 48 (2026-12-03)
> Phase 7 foundation wave while the D-041 remainder closed. The deterministic content loader gained a scale benchmark (#641: 1,000 packs discover in ~110 ms, resolve under 1 ms), the Copper Age demo pack (#645), a core resource-pack loader with path confinement and last-wins precedence (#648), a core merge/conflict application that fails closed on differing definitions (#649), and a `Content validation` CI job covering packs, schema, loader smoke, and CLI tests (#650). Auth closed: admin kick (#643), persistent bans (#646), and accepted-join audit (#652). ADR reviews: D-006 and D-035 accepted (#642/#644), D-036/D-037 deferred (#647), D-044 sandbox deferred behind three gates (#651). Wave 48 gate: **2,242 tests** (**2,228 unit/integration + 14 doctests**, 85 binaries) on master `5a09a48`, exit 0.

> [!note] Wave 47 (2026-12-03)
> Phase 7 planning starts while the Phase 6 remainder closes. The deterministic content pack loader core (`core_city::content_loader`, #634) discovers packs, orders dependencies with stable ties, and reports `content.*` codes; the listener-level TLS matrix (#633) proves TLS + auth + interest + placement and fixes a dropped `goodbye` on TLS close; the two-client edit-while-place matrix (#632) covers package-hash lock rejection, independent revisions, unknown ids, and stale revisions. Auth logout, the validator CLI, and the Copper Age example pack are the next slices. This note is the dependency order for Phase 7: [[91 - Phase 7 Modding Plan]]. Wave 47 gate: **2209 tests** (2196 + 13 doctests, 74 binaries) on master `4076fca`, exit 0.

## Current capabilities

- **World and save:** full-world 1M core save/load envelope (182.8 MB JSON, **232.5 ms save / 694.7 ms load** baseline; #292's shared-host rerun measured 304.8/818.2 ms) and atomic `.tmp`/`.bak` bridge writes; a 100 km² streaming data harness (525 chunks, ~281 MB peak mesh bytes), extended by #279 with 250,000 deterministic 8-byte building records (data only; no meshes, LOD, or render path). See [[68 - Metropolis Gate]] and [[75 - Save Load Stress]].
- **City and economy:** live phase-driven financing and campaign construction clock (D-028/D-029 still proposed), utility/service build lead time, infrastructure costs, district summary, the F7 heatmap with #263 metric modes (**Shift+F7** cycles Population → Jobs → Happiness; F7 opens Population; #300's colorblind-safe ramp; world localization keys 665), and #260/#265/#268 district policy registry, pure `DistrictPolicyEffect` resolution, standalone `policy_editor.tscn`, #297's compact keyboard-driven dashboard policy editor for the smallest-id containing policy, and #294's selectable dashboard Settlements section with a read-only per-settlement detail block that drives the 256 m district and F7 heatmap centre; #333 adds the read-only membership line (owner id, member count, role counts, revision) to the developer district panel. Policies persist through #271's optional world-save `policies` object; #277/#286 enforce `construction_allowed` and the blueprint allowlist at `world_place_blueprint` and `world_validate_placement` previews (smallest containing id), the treasury applies home/workplace tax weights (D-030, Proposed) and a completed-site service-funding weight (D-031, Proposed), and #289 indexes policy circles for point queries. Utility upkeep and every other policy field stay inert. `F6` provides camera/selection district focus. See [[53 - Treasury and Taxes]], [[57 - Dashboard and Advisor]], and [[77 - Infrastructure Costs]].
- **Multiplayer/server:** protocol v1, authoritative executor with server-owned `place_blueprint` (pre-seeded content-addressed library, district policy gate, D-028 charge, optional placement/construction save fields), atomic world save/load, dev roles/rate limits/audit, viewport interest filtering with #262 `InterestView` (at most 64 roads whose midpoints fall inside the circle, plus at most 64 building records that are placement-backed when a non-empty placement store exists and deterministic synthetic fixtures otherwise), the #266 Godot interest preview (`interest_render=ok roads=1 checksum=88903a371d42b367`) with #288 building boxes, #269 reconnect (`--reconnect`; server `--listen PORT --sessions N`; resumed `welcome`), #287 multi-connection session state plus the `--vote-smoke` loopback (F-003 fixed), and #293's 3D world client (`mp_world_client.tscn`, 1 unit = 1 m) that renders the bounded interest payload with road/building boxes, a grid, ring, and HUD. The Godot MP client loopback smoke covers the normal, interest, and reconnect blocks; #309 added an opt-in `place_blueprint` path and #318 replaced the one-hash path with a catalog-driven placement UI (ghost, rotation, scripted input, authoritative results). The D-033 settlement protocol covers found/list/at/claim/rename/transfer/release and invite/set-role/remove (#325–#330), with stable player ids, server persistence, and `build` enforcement. #331 adds the optional `--content-hash` hello pin, which rejects a mismatched client before registering a player or mutating session state. Resume, interest, and the world client are loopback/debug paths, and the synthetic building fixture applies only to worlds with no placement store or an empty one (in-progress construction sites are included; completion is not modelled): no interpolation, entity/terrain streaming, authentication, or restart persistence. See [[05 - Multiplayer]].
- **Scale and rendering evidence:** 250k voxel-proxy setup, crowd LOD, 2k movement-marker stress, and #261 frame-time graphs in the benchmark screen. #258 adds the 1M gate-result evaluator (`./scripts/check_metropolis_gate.py`, PASS/FAIL/insufficient, optional `--require-hardware`), which evaluates recorded results but does not create reference-hardware evidence. #280 adds `./scripts/assemble_gate_result.sh`, which composes recorded cohort/save/streaming JSON into a `late_metropolis_v1` result and leaves render fields null (status `insufficient`) without a recorded render run; #290 makes the assembler fail closed on a missing run shape or route. #292 records local cohort/save/streaming evidence at `4822f54` (cohort p99 3.42 ms, 174.34 MiB save, 304.8 ms save / 818.2 ms load, 280.9 MB peak mesh bytes) on a shared 16c/32t host with no render capture; the assembled result remains `insufficient`. The 1M/RTX 3060 gate remains open. See [[68 - Metropolis Gate]] and [[73 - Materialization Core]].
- **Playtest tooling:** #259 adds the standalone Q-101 capture form (`playtest_capture.tscn`) and #267 the capture summarizer (`./scripts/check_playtest_report.sh`, `PLAYTEST_SUMMARY`). Both are observer aids; the human session and the Q-101 verdict remain open. See [[66 - Playtest Kit]].
- **Content and blueprints:** in-memory mod content pack v0 with #295's bridge runtime registry (`content_load_dir`, `content_registry_summary`, `content_registry_clear`; base checksum `c2df0f242f5e78d2`, one local pack at a time), and #298's content-addressed local blueprint library (`core_blueprint::BlueprintLibrary` with insert/resolve/summary bridge calls; 96 MiB package cap). #302 adds an opt-in portable world save/load (`world_save_with_library` / `world_load_with_library`, sidecar library beside the save), #303 exposes the resolved package path as bridge-only `resolved_blueprint_path`, and #311 adds an optional content-addressed `blueprint_ref` (`tsbp:blake3:<64hex>`) to bridge placement records. Portable load is **opt-in**: a default plain `world_save` still records only absolute `blueprint_path` values and no reference; `world_save_with_library` stamps `blueprint_ref` on the saved clone, and `world_load_with_library` resolves a reference first (a resolving reference wins even when the recorded path also works); a legacy record uses the recorded path, then the library by hash (a plain `world_load` remains non-portable). The save JSON is never rewritten by a load. #299 proposed D-034, which is **accepted** (2026-11-23) and implemented at the bridge level by #313: base-only saves keep outer v1 and are byte-identical, a save made with one live pack writes outer v2 plus a top-level `content` identity, and load verifies pack ID and both checksums before any store or `.tsbp`. The server and `ServerSave` remain identity-free; #331 adds only the optional content-hash hello pin. #332 implements the D-035 bridge v1 read-only inspection: strict load still fails closed, while `world_load_content_checked(..., true)` opens a missing/mismatched pack read-only, keeps unknown IDs opaque, and refuses saves with `content_read_only`. Q-116/Q-118 have proposed answers in D-036/D-037 (no loader code); Q-117 is answered by accepted D-035, with the server CLI, client mismatch screen, and simulation freeze list tracked as Q-129. 4 content schema files with 32 entries (verified 2026-11-23). See [[06 - Modding and Resource Packs]] and [[28 - Blueprint Package]].

## Code inventory

`cargo test --workspace`: **2,282 tests**, all passing (**2,267 unit/integration + 15 doctests**, 87 test binaries, including the `townsmith-bench` bin tests and the `townsmith-content` CLI); `cargo fmt --all --check` and `cargo clippy --workspace --all-targets -- -D warnings` are clean. Measured on 2026-12-04 on master `9c85149` with `TMPDIR=/var/tmp ./scripts/check.sh` (exit 0).

| Area | Tests |
|---|---:|
| `core_city` | 733 |
| `townsmith-server` | 614 |
| `godot_ext` (bridge) | 381 |
| `townsmith-bench` (28 bins; 18 with tests + lib) | 114 |
| `core_blueprint` | 84 |
| `core_world` | 79 |
| `core_voxel` | 55 |
| `core_sim` | 53 |
| `core_structure` | 22 |
| `core_rooms` | 13 |
| doctests (7 crates) | 15 |
| **Total** | **2282** |

The per-crate rows above are last distributed at `75c7f44` (2,160) and were not re-distributed after waves 47–49; only the workspace total is re-measured at `9c85149`.

CI also runs two headless server smokes as their own `rust` job steps after `cargo test`: `cargo run -p townsmith-server -- --rollback-smoke` (`SERVER_ROLLBACK ... status=ok`, [[82 - Journal and Rollback]]) and `bash scripts/gen_dev_tls.sh --self-test` (`DEV_TLS_SELF_TEST status=ok`, [[88 - Developer TLS Certificates]]). They are not `cargo test` cases and are not counted above; both are debug-only and need no display or extra packages.

Bench bins: `city_loop` 15, `cohort_1m` 9, `cohort_validate` 9, `dormant` 5, `financing` 8, `industrial` 4, `infra_cost` 2, `materialization` 2, `metropolis` 4, `metropolis_balance` 4, `modern` 5, `movement` 6, `placements` 2, `save_1m` 6, `save_stress` 11, `settlements` 0, `streaming_scale` 13, `traffic` 4, `worldgen` 3, bench lib 2; `agents`, `city_layout`, `cohort`, `content_registry`, `jobs`, `players`, `rooms`, `terrain`, and `volume` register none. Those 20 rows sum to the 114 above.

Static gates at the same commit: locale editor **111** / world **665** / content **34**, pseudo-locale `long=11`, content schema **4 files / 32 entries**.

> [!warning] This is a plan, not a commitment
> Numbers in these docs are **planning targets**, not measured results. Anything marked *Assumption* or *Proposed* must be validated before it becomes an accepted decision.

## Read this first

| If you want to… | Read |
|---|---|
| Understand the game | [[01 - Vision]], [[02 - Game Design]] |
| Work on voxel tech | [[03 - Voxel and Scale]], [[12 - Technical Architecture]] |
| Work on worldgen or open-world streaming | [[03 - Voxel and Scale]], [[12 - Technical Architecture]], [[07 - Simulation and AI]], [[41 - Phase 2 Slice Plan]], [[42 - World Placement Bridge]], [[43 - Terrain Edits]], [[44 - Mayor Mode]], [[45 - Construction Sites]], [[46 - Road Network]], [[47 - Lots and Zoning]], [[48 - Settlement Boundaries]], [[49 - Phase 3 Slice Plan]] |
| Work on primary industries or wildlife | [[07 - Simulation and AI]], [[02 - Game Design]], [[54 - Primary Industries]], [[55 - Utilities]] |
| Validate or change the engine | [[04 - Engine and Stack]], [[10 - Decisions]] |
| Work on simulation or AI | [[07 - Simulation and AI]], [[02 - Game Design]], [[49 - Phase 3 Slice Plan]], [[52 - Headless City Loop]], [[53 - Treasury and Taxes]], [[63 - Starter Library]], [[54 - Primary Industries]], [[55 - Utilities]], [[56 - Traffic]], [[57 - Dashboard and Advisor]], [[58 - Runner Matrix]], [[59 - Progression and Ages]], [[60 - Structural Limits]], [[61 - Research]], [[62 - Civic Services]], [[64 - Construction Trades]], [[65 - Tutorial]] |
| Work on multiplayer | [[05 - Multiplayer]], [[12 - Technical Architecture]] |
| Work on modding or resource packs | [[06 - Modding and Resource Packs]], [[12 - Technical Architecture]] |
| Measure performance or design benchmarks | [[15 - Benchmarks]], [[03 - Voxel and Scale]], [[07 - Simulation and AI]] |
| Work on localization or translations | [[16 - Localization]], [[06 - Modding and Resource Packs]] |
| Work on building materials or structure | [[17 - Materials and Structure]], [[02 - Game Design]], [[03 - Voxel and Scale]] |
| Plan the next milestone | [[08 - Roadmap]], [[09 - Open Questions]] |
| Know what is already decided | [[10 - Decisions]] |
| Look up a term | [[11 - Glossary]] |

### Reading paths

| Role | Path |
|---|---|
| New contributor | 00 → 01 → 02 → 11 → 09 |
| Engine / tools developer | 00 → 04 → 03 → 12 → 18 → 10 |
| Game designer | 00 → 01 → 02 → 07 → 09 |
| Content / modding developer | 00 → 02 → 06 → 11 |
| Performance / QA | 00 → 15 → 03 → 07 → 08 → 66 |
| Playtest / usability | 00 → 65 → 66 → 40 → 09 |
| Localization / community | 00 → 16 → 06 → 02 |
| Building / art | 00 → 17 → 13 → 02 |
| Producer / planner | 00 → 08 → 09 → 10 |
| Artist / audio | 00 → 01 → 13 → 02 |

## Design pillars

1. **Build it yourself, anywhere, then see it lived in.** Buildings are authored, not just selected from a menu. The world is open: start a settlement in a forest, on a coast, or on a mountain. The city's stock of homes and workplaces is player-made.
2. **Two perspectives, one world.** Mayor Mode and Architect Mode operate on the same save, the same buildings, and the same citizens.
3. **Space is data.** Beds, rooms, doors, machines, materials, and height drive simulation outcomes. A floor plan is a gameplay decision.
4. **A city that grows up.** Ages change materials, structural limits, jobs, needs, and the look of the city.
5. **Yours to keep.** Full modding, resource packs, and dedicated servers. No live-service dependency.
6. **A living region.** Forests, fields, and wildlife are simulated resources. The early economy is built on them, and a careless metropolis can exhaust them.

## Key decisions at a glance

| ID | Decision | Status |
|---|---|---|
| D-001 | 1 voxel = 10 cm cube = 1 liter | Accepted |
| D-002 | Multi-scale world: 1 m terrain macro-grid + 10 cm building micro-grid | Accepted |
| D-003 | Godot 4 shell + Rust simulation/voxel core via GDExtension | Accepted; 3060 gate open |
| D-004 | Authoritative server; co-op scale first; single-player runs a local server | Accepted |
| D-005 | Blueprints are the bridge between the two modes | Accepted |
| D-006 | Data-first content with namespaced IDs | Accepted |
| D-007 | Off-screen citizens are simulated in aggregate | Proposed |
| D-008 | No per-voxel physics or destruction in v1 | Accepted |
| D-009 | This vault is the source of truth; decisions are recorded as ADRs | Accepted |
| D-016 | Chunked, procedurally generated, effectively infinite world; build anywhere | Accepted |
| D-017 | 1M+ late-game population via cohort simulation; active agents near camera | Accepted |
| D-018 | Living world layer: forestry, agriculture, wildlife; seasons with toggle | Accepted |
| D-019 | Settlements and regions are soft units; multiple settlements per player | Accepted |
| D-020 | Deterministic benchmark mode with fixed saves, routes, and settings | Accepted |
| D-021 | Time control: single-player Mode B pauses; multiplayer admin/vote | Accepted |
| D-022 | English + German at launch; key-based, moddable localization | Accepted |
| D-023 | Construction is a phased, crew-driven process with trade jobs | Accepted |
| D-024 | Material-based structural limits and composite construction | Accepted |
| D-025 | Basements and sub-ground floors; underground parking later | Accepted |
| D-026 | Workshop-first blueprint authoring; permissioned live editing later | Accepted |

Full context and consequences: [[10 - Decisions]].

## Active questions

These block or shape the next phase. Full list and assumptions: [[09 - Open Questions]].

| ID | Question | Why it matters |
|---|---|---|
| Q-002 | Target multiplayer scale: 2–8 co-op, or public servers with dozens of players? | Changes the networking architecture. Current default: 8-player co-op. |
| Q-116 | How stable must a pack checksum be across pack versions, and can a save accept a compatible newer pack? | Exact match remains the default; **D-036 (Proposed)** adds a bounded prior-checksum list plus an explicit per-load opt-in. No loader code yet. |
| Q-117 | How does a content-bound world load when the required pack is missing? | **Answered 2026-12-03 by D-035 (Accepted):** strict load stays fail-closed; `world_load_content_checked(..., true)` opens a read-only inspector with `missing`/`mismatch`, keeps IDs opaque, and blocks saves. Q-129 tracks the server CLI, client screen, and simulation freeze list. |
| Q-118 | How are renamed or removed content IDs migrated in saves and blueprints? | **D-037 (Proposed):** manifest-declared, versioned `from -> to` maps; unmapped IDs fail and nothing is substituted. No loader code yet. |

## Conventions used in this vault

- **Frontmatter:** every doc has `title`, `status`, `updated`, and `tags`.
- **Status values:** `draft`, `proposed`, `accepted`, `superseded`.
- **Decisions:** `D-xxx`, recorded in [[10 - Decisions]]. Do not silently contradict an accepted decision; write a new one.
- **Questions:** `Q-xxx`, tracked in [[09 - Open Questions]].
- **Assumptions:** `A-xxx`, listed in [[09 - Open Questions]]. If an assumption is wrong, the plan changes.
- **Links:** use Obsidian wikilinks, e.g. `[[03 - Voxel and Scale]]`.
- **Callouts:** `> [!info]`, `> [!warning]`, `> [!question]`, `> [!decision]`.
- **Diagrams:** Mermaid code blocks render in Obsidian.
- **No plugin dependency:** the vault must read correctly without Dataview, Templater, or community plugins.

## For AI agents and new sessions

> [!important] Read before writing code
> 1. Read this note, [[01 - Vision]], [[02 - Game Design]], [[10 - Decisions]], and [[09 - Open Questions]].
> 2. This repo is **planning-stage**. Do not scaffold the full game or add heavy dependencies without a milestone from [[08 - Roadmap]].
> 3. If you make a technical choice, add or update an ADR in [[10 - Decisions]].
> 4. Keep the simulation/voxel core engine-agnostic where possible. The shell may change; the core should not have to.
> 5. When you change a plan, update the `updated` field and the relevant doc. Do not leave stale numbers.
> 6. Use the vocabulary in [[11 - Glossary]] consistently.

## Next actions

1. Give the D-033 settlement tax rate a treasury consumer after D-039 acceptance; the pure helper and read-only preview exist, but no treasury calculation consumes the rate yet.
2. Finish the connected production settlement shell: claim/transfer/release/invite/set-role/remove over the wire, the full global-role ceiling, and canonical navigation. Read/paging/rename/tax are merged (#465); local mutations are complete (#454).
3. Review proposed D-036/D-037 (pack compatibility and content-ID migration), then implement the loader paths if accepted. Q-117 is answered by accepted D-035; Q-129 tracks the server `--accept-missing-content` CLI, the client mismatch screen, and the simulation freeze list.
4. Resolve D-042/Q-127/Q-128 resource-pack policy; D-042 is accepted (2026-11-30), and the parser, opt-in startup manifest, bridge reader, check mode, and kind-aware loader are merged.
5. Implement D-038 (placed-blueprint voxel edits) after its acceptance (2026-11-30) and the Q-119/Q-120 answers; the pure model (#468/#492) and the protocol types/bounds (#586) exist, the server apply path does not. See [[79 - Voxel Edit Sync]].
6. Implement journal replay/rollback after D-040 acceptance (2026-11-30) and the Q-123/Q-124 answers; the core model (#469/#495), the crash-safe runtime (#569), the CLI helpers (#574), and live listener append (#587) exist. See [[82 - Journal and Rollback]].
7. Wire the D-041 TLS listener and join authentication after its acceptance (2026-11-30) and the Q-125/Q-126 answers; accounts/tokens (#568), the `--accounts` check (#572), and the rustls transport foundation (#585) exist, but the listener still binds plaintext. See [[83 - Remote Transport and Authentication]].
8. Blocked gates: run the Q-101 30-minute playtest in [[66 - Playtest Kit]] (capture form in §9; summarize with `./scripts/check_playtest_report.sh`), and record reference-hardware evidence for the 1M/RTX 3060 render gate with [[68 - Metropolis Gate]] (`./scripts/check_metropolis_gate.py`). Neither tool substitutes for the human session or the reference machine.
9. Use the production settlement surface: the shell, local/connected mutations, shared-core embedding, gamepad navigation, modality footer, and connected roster picker are implemented; see [[85 - Connected Settlement Surface]]. Screen-reader behavior and full destructive dialogs remain.

> [!note] Accepted and implemented (staged v1)
> D-032 (server-authoritative blueprint placement) is **Accepted** (2026-11-23) and implemented by #306 (then at master `61449ce`): a pre-seeded content-addressed server `.tsbp` library, a hash-only `place_blueprint` command, server-configured JSON district policies, deterministic placeholder terrain, and optional `ServerSave` placement/construction fields. The authoritative record stores `tsbp:blake3:<hex>` and never exposes a filesystem path; the bridge/world save keeps the recorded absolute `blueprint_path`, the opt-in library save (#311) adds an optional content-addressed `blueprint_ref`, and a default plain `world_save` still writes no reference. Portable load (#302) remains opt-in. Package upload/fetch, mod auto-download, rollback/history, demolition/refunds, and per-settlement dashboard write controls and a treasury consumer for the tax rate are **not** v1; the `manage`/`members`/`tax` command paths and `build` placement gate are implemented. #309 added the debug 3D-client path; #318 replaces it with a catalog-driven placement UI (ghost, rotation, scripted input, authoritative results). D-033 (settlement ownership and permissions; stable identity is Q-111) is **Accepted (core model + server protocol/persistence/bridge read model/build enforcement)**: #319 core model, #321 server persistence, #322 bridge read-only membership, #323 placement `build` enforcement, #325–#330 settlement and membership commands. Dashboard write controls and a treasury consumer for the tax rate remain. D-034 (content-pack identity in world saves) is **Accepted** (2026-11-23) with its bridge v1 implemented by #313: the optional outer-v2 `content` object, byte-identical base-only saves, and fail-closed load. D-035 (read-only missing-pack inspection) is **Accepted** (2026-12-03) and implemented at the bridge level by #332/#405; #331 adds the optional server content-hash hello pin. Q-116/Q-118 have proposed answers in D-036/D-037; Q-117 has only the bridge v1.

## Document map

| File | Purpose | Read when |
|---|---|---|
| [[01 - Vision]] | Pitch, pillars, inspirations, non-goals | You need the "why" |
| [[02 - Game Design]] | Modes, blueprints, city model, simulation, ages | You need the "what" |
| [[03 - Voxel and Scale]] | 10 cm decision, scale math, data structures, LOD | You touch voxels or performance |
| [[04 - Engine and Stack]] | Engine research, comparison, recommendation, spike | You touch the tech stack |
| [[05 - Multiplayer]] | Authoritative server, roles, sync, persistence | You touch networking |
| [[06 - Modding and Resource Packs]] | Content registry, package format, scripting, Workshop | You touch content or mods |
| [[07 - Simulation and AI]] | Citizens, needs, jobs, utilities, traffic, economy | You touch gameplay systems |
| [[08 - Roadmap]] | Phases, milestones, vertical slice, risks | You plan work |
| [[09 - Open Questions]] | Blocking/non-blocking questions and assumptions | You need to decide something |
| [[10 - Decisions]] | ADR log with context and consequences | You need the current ruling |
| [[11 - Glossary]] | Shared vocabulary | Any term is unclear |
| [[12 - Technical Architecture]] | Modules, data flow, threading, saves, repo layout | You write code |
| [[13 - Art Direction]] | Visual/audio identity at 10 cm | You make art or UI |
| [[14 - References]] | Sources and further reading | You need evidence |
| [[15 - Benchmarks]] | Deterministic benchmark scenes, routes, metrics, player results, CI | You measure performance |
| [[16 - Localization]] | English/German, key-based strings, language packs, per-player locale | You touch UI text or translations |
| [[17 - Materials and Structure]] | Material progression, structural limits, composite construction, service gates | You design buildings or materials |
| [[18 - Phase 0 Implementation]] | Current code, test status, limitations, next steps | You are working on the Phase 0 spike |
| [[19 - Active Agent Benchmark]] | 2,000-agent tick benchmark, dense stress case, results | You touch active agents or movement |
| [[20 - Water]] | Water shader, uniforms, cost, limitations | You touch water or shoreline rendering |
| [[21 - LOD Seams]] | Perimeter skirts for terrain LOD seams | You touch terrain meshing or LOD |
| [[22 - Synthetic City Layout]] | Deterministic Early/Mid/Late box-city layout for rendering benchmarks | You work on the 1M render benchmark |
| [[23 - City Rendering Benchmark]] | MultiMesh box-city scenes, Early/Mid/Late routes, build metrics | You measure city rendering |
| [[24 - Voxel Instance Benchmark]] | 200-instance greedy-meshed hut route and results | You measure real voxel geometry |
| [[25 - Phase 0 Results]] | Measured Phase 0 results and D-003 recommendation | You close Phase 0 or plan the vertical slice |
| [[26 - Vertical Slice Spec]] | First playable editor/house/blueprint scope and acceptance tests | You start Phase 1 |
| [[27 - Voxel Volume]] | Chunked editable volume, cross-chunk meshing, limits, benchmark | You edit or mesh buildings |
| [[28 - Blueprint Package]] | `.tsbp` v1 zip, voxel stream, BLAKE3 hash, save/load security | You save, load, or share a building |
| [[29 - Volume Editor Bridge]] | GDExtension volume API, packed mesh upload, smoke | You wire the first-person editor |
| [[30 - Editor Shell]] | First-person editor controls, raycast, palette, debounce, smoke | You work on the editor |
| [[31 - Room Detection]] | Room flood fill, props, capacity, material stats | You work on rooms or stats |
| [[32 - Blueprint Save Load]] | Editor `.tsbp` save/load bridge, UI, smoke, limits | You work on blueprint persistence |
| [[33 - Blueprint Room Metadata]] | Save-time rooms, materials, capacity/jobs in `.tsbp` | You work on blueprint gameplay metadata |
| [[34 - Room Overlay]] | Editor room boxes/labels, bridge bounds/centers, smoke | You work on room visualization |
| [[35 - Editor Undo Redo]] | Single-edit undo/redo, history shape, smoke | You work on editor history |
| [[36 - Editor Props]] | Bed/stove/toilet/desk placement, metadata, room effects | You work on props or room inference |
| [[37 - Room Stats Panel]] | Room totals, room list, selection, panel smoke | You work on the room inspector |
| [[38 - Editor Localization]] | 111-key EN/DE editor tables, toggle, placeholder checks, layout smoke | You touch editor text or translations |
| [[39 - Slice House Benchmark]] | 21-house MultiMesh benchmark, post-winding results, limits | You measure the slice render path |
| [[40 - Slice Acceptance Results]] | Acceptance matrix, commands, cost model, open playtest | You close Phase 1 or plan Phase 2 |
| [[41 - Phase 2 Slice Plan]] | Phase 2 slices, world placement, terrain edits, acceptance | You start or close Phase 2 |
| [[42 - World Placement Bridge]] | Bridge placement/preview calls, terrain deltas, smoke coverage | You wire placement from the shell |
| [[43 - Terrain Edits]] | Chunk-local terrain deltas, border edits, persistence, limits | You edit terrain or chunks |
| [[44 - Mayor Mode]] | Mayor camera, placement flow, overlays, interaction model | You work on the management view |
| [[45 - Construction Sites]] | Phased construction sites, trade crews, progress, saves | You work on building construction |
| [[46 - Road Network]] | Road graph, connectivity, flow fields, costs | You work on roads or routing |
| [[47 - Lots and Zoning]] | Lot carving, zoning rules, orientation, deterministic seeds | You work on lots or zoning |
| [[48 - Settlement Boundaries]] | Settlement extents, membership, regions, soft units | You work on settlement extent or ownership |
| [[49 - Phase 3 Slice Plan]] | Phase 3 slices, dependencies, acceptance | You start or close Phase 3 |
| [[50 - Households and Needs]] | Household formation, needs, satisfaction, aggregation | You work on population or needs |
| [[51 - Jobs and Wages]] | Job assignment, wages, workplace links, vacancy rules | You work on employment or wages |
| [[52 - Headless City Loop]] | 30-day headless construction/move-in/jobs/needs/wages loop | You validate city simulation end to end |
| [[53 - Treasury and Taxes]] | Treasury, loans, tax income, district weights, construction billing | You work on the economy or taxes |
| [[54 - Primary Industries]] | Forestry, agriculture, wildlife, seasons | You work on resources or the living world |
| [[55 - Utilities]] | Water, power, utility networks, coverage, upkeep | You work on utilities or service coverage |
| [[56 - Traffic]] | Road graph, flow fields, route/movement budgets | You work on traffic or movement |
| [[57 - Dashboard and Advisor]] | Dashboard sections, advisor, heatmaps, keyboard controls | You work on the management UI |
| [[58 - Runner Matrix]] | Early/Mid/Late runner matrix and baseline comparison | You tune balance or run the matrix |
| [[59 - Progression and Ages]] | Age progression, unlocks, tech eras | You work on ages or unlocks |
| [[60 - Structural Limits]] | Material-based stories/height/span limits and composites | You tune building limits |
| [[61 - Research]] | Research tree, unlocks, costs | You work on research progression |
| [[62 - Civic Services]] | School/clinic/fire/police coverage and upkeep | You work on civic services |
| [[63 - Starter Library]] | Curated starter buildings and blueprints | You seed a new city |
| [[64 - Construction Trades]] | Builder/engineer/electrician/plumber crews and inspections | You work on construction jobs |
| [[65 - Tutorial]] | Five-step tutorial, onboarding flow, M0 guidance | You work on first-run teaching |
| [[66 - Playtest Kit]] | 30-minute route, observer checklist, ratings, Q-101 recording | You run or record the human playtest |
| [[67 - Named Citizens]] | Identity layer, materialization budget, persistence, staged slices | You work on named citizens or agents |
| [[68 - Metropolis Gate]] | 1M/RTX 3060 scenes, thresholds, protocol, pass/fail | You measure or plan the Phase 5 gate |
| [[69 - Localization Audit]] | EN/DE coverage, hard-coded strings, phased localization plan | You localize UI or content |
| [[70 - Named Persistence]] | Named save v1, validation, old-save behavior | You work on named-citizen saves |
| [[71 - Degraded City Matrix]] | no-water/power/industry/roads/utilities scenarios and baselines | You test failure modes or balance |
| [[72 - Industrial Balance]] | 20k Industrial operating balance and financing gap | You tune the Industrial economy |
| [[73 - Materialization Core]] | Active/detailed selection budgets and deterministic nearest rules | You work on named materialization |
| [[74 - Modern Balance]] | 150k Modern operating balance and financing gap | You tune the Modern economy |
| [[75 - Save Load Stress]] | 120-placement/60-cycle save/load stress harness and atomic writes | You stress or change save/load |
| [[76 - Advisor Services]] | School/clinic/fire/police shortage advice | You work on the city advisor |
| [[77 - Infrastructure Costs]] | Utility/civic construction and upkeep tables | You tune infrastructure economics |
| [[78 - Code Audit Findings]] | Post-audit status, fixes, and the remaining ledger | You check code health or plan hardening |
| [[79 - Voxel Edit Sync]] | Accepted (D-038) placed-blueprint edit batches, locks, replication, saves | You work on live voxel editing or blueprint locks |
| [[80 - Phase 6 Remaining Work]] | Phase 6 dependency order, implementation gaps, exit sequence | You plan or audit Phase 6 |
| [[81 - Settlement Tax Composition]] | Accepted (D-039) settlement-tax composition, preview, persisted accrual | You work on settlement tax |
| [[82 - Journal and Rollback]] | Accepted (D-040) authoritative command journal, reconnect replay, Admin rollback | You work on journal, rollback, or reconnect replay |
| [[83 - Remote Transport and Authentication]] | Accepted (D-041) TLS/account identity, session tokens, bans, and remote exposure | You work on remote servers, auth, or TLS |
| [[84 - Content Registry Modes]] | Accepted (D-042) server registry kinds, checksums, mods/resource packs, CLI/manifest | You work on server content, mods, or pack dependencies |
| [[85 - Connected Settlement Surface]] | Connected client settlement readout, planned mutation actions, markers, limits | You work on the settlement client probe |
| [[86 - Front End Shell]] | Start menu, scene map, controls, smoke, limits | You work on the first-run shell or scene navigation |
| [[87 - Save Schema Freeze]] | Accepted (D-043) frozen v1 save fields, version rules, change process | You change a save field |
| [[88 - Developer TLS Certificates]] | Local certificate minting, SANs, self-test | You run TLS locally |
| [[89 - Phase 6 Exit Summary]] | Phase 6 shipped areas, verification pins, external evidence, known gaps | You close or audit Phase 6 |
| [[90 - Network Jitter Benchmarks]] | Deterministic WAN latency/jitter/loss simulation and results | You tune command timeouts or retries |
| [[91 - Phase 7 Modding Plan]] | Phase 7 slices, dependencies, exit-criteria evidence, not-v1 list | You plan modding, packs, or the script sandbox |
| [[92 - Content Documents and Merge]] | Typed content documents, merge rules, validation codes | You add or merge pack content |
| [[93 - Live Content and Save Identity]] | D-045 (Accepted) live-pack startup, outer v3 save identity, load matrix | You apply a pack to a server world |
| [[96 - M0 String Audit]] | Hardcoded player strings and EN/DE parity for the M0 surface | You audit localization before release |
| [[97 - M0 Release Note]] | What M0 includes, how to run it, verification, known gaps | You play M0 or share it |
| [[98 - Blueprint Editor Guide]] | Verified editor controls, materials, brushes, limits, troubleshooting | You build or test a blueprint |
| [[99 - Editor Roadmap]] | Shipped editor inventory, exact markers, save-cap/autosave evidence, honest gaps, prioritized next ten | You plan or review editor work |
| [[100 - Manual Test Checklist]] | Setup, seven manual routes, exact markers, bug template, known gaps | You test M0 or report a bug |
| [[101 - Phase 8 Release Readiness]] | Release-candidate matrix, evidence, exit-criteria gate, next order | You plan or review release work |
| [[94 - Vertical Slice M0]] | First playable slice: New City, starter kit, five-step tutorial, pause/autosave | You work on the first playable campaign flow |
| [[95 - Code Audit Findings]] | Second full-codebase audit (2026-12-05): 51 confirmed findings with fixes + regression tests; four areas in progress | You check code health or plan the fix session |
