---
title: Editor Roadmap
project: Townsmith
status: active
updated: 2026-12-25
tags: [editor, roadmap, phase-7]
---

# 99 — Blueprint Editor Roadmap

> [!summary]
> The blueprint editor is now a working authoring tool: fly camera, materials and props, shaped brushes, doors, selection copy/paste, line/box/mirror, grid/ruler, help overlay, room/structure overlays, chunk-local remesh, undo/redo, metadata, save-to-library, thumbnails, and save/load. This note inventories what shipped, records the exact verification markers, and ranks the remaining work. It is not an ADR; it does not change D-026 or D-038.

## 1. Shipped inventory

| Area | State |
|---|---|
| Camera | 2 m/s fly speed (Shift 3×), captured-mouse look, Space/Ctrl height |
| Materials | Timber, stone, roof, glass, door on 1–5; bed/stove/toilet/desk on 6–9 |
| Brushes | `1×1×1`, `1×2×1 (door)`, `2×1×1`, plus line (128-cell cap) and box (32³ cap) on `X`; `Shift+L` is a footprint line tool (`EDITOR_LINE checks=11 cells=12 undo=1 cap=1`), `L` stays the locale toggle |
| Doors | Door brush creates a `DoorSpec`; `E` toggles open/closed with an atomic blocked check; `Y` flips the hinge, `Shift+Y` cycles axis auto→X→Z; undo/redo restores the entity |
| Selection | `V` box select, `Ctrl+C` / `Ctrl+X` / `Ctrl+V`, 32³ cap, air-only paste |
| Mirror | `M` mirrors X, `Shift+M` mirrors Z; mirrored cells join the same undo batch |
| Grid | `G` toggles a 160×160 m drafting sheet, 1 m cells, 8 m majors, 42 ruler labels |
| Help | `?` or `F12` opens the in-editor controls overlay; live filter by action/key/group, Clear, two-step Esc, focus-ring/main focus |
| Overlays | Room (`R`), structure (`H`), room cycling (`[` / `]`) |
| History | Undo/redo 500 steps; shapes and selection are one batch each; visible history panel lists the last eight entries |
| Onboarding | First-run card with Start building / Open controls, dismissed once |
| Remesh | Only the edited chunk plus a boundary neighbour; 75-chunk full rebuild on load/accept |
| Surface | Palette texture array sampled at oriented per-face UVs, with an authored pattern per material and a procedural grain/mortar fallback |
| Metadata | Package name/author/tags form binds to save; empty author+tags keeps the old byte-identical hash |
| Save/load | F5/F9, three slots, metadata, save-to-library |
| Library | `Add to library` copies each save into the content-addressed library; **Library** popup imports any entry with newest-first rows (D-pad highlight, A loads, B closes), has a focusable **Copy hash** action (`Enter`/`Space`/`A`/click or `Ctrl+C` while open), and offers Export/Delete/Repair; standalone browser lists name/hash/size/footprint and 24 px thumbnails plus a 128 px preview, with deterministic Copy hash (`Y`/`Ctrl+C`) and Copy details (`Ctrl+Shift+C` or focused click/Enter/Space/A) actions |
| Thumbnails | 128×128 PNG per saved package under `user://blueprints/thumbnails/<hash>.png`; viewport capture in windowed runs, deterministic volume render headless |
| New blueprint | **New** / `Ctrl+N` clears voxels, history, selection, name/author/tags after a confirmation (A confirms, B cancels); camera and bounds stay |
| Stats warnings | The stats readout warns when a non-empty volume has no enclosed room or the structure state is invalid |
| Save cap (world) | Server write path rejects a serialized save above **256 MiB** with `save.too_large` before touching the primary, `.bak`, or `.tmp`; reads still accept up to 512 MiB. The Godot bridge reports the same code for its **64 MiB** read/write cap. |
| Autosave cost (world) | Evidence-only ten-save probe: `AUTOSAVE_HITCH status=ok runs=10 median_ms=19.99 max_ms=22.89`. The ~20 ms median is a real frame hitch; async save is a later slice, and the probe asserts no threshold. |

## 2. Verification markers

| Marker | Covers |
|---|---|
| `EDITOR_SMOKE solid=257 quads=14 surfaces=1 status=ok` | Base editor scene and mesh |
| `EDITOR_LARGE_VOLUME status=ok checks=36 chunks=16,8,16 voxels=512,256,512 allocated=4 solid=4 bytes=1125 hash=blake3:... roundtrip=1` | 512 × 256 × 512 sparse volume: far-corner writes, 4 of 2,048 chunks allocated, sparse full remesh builds/rebuilds only 4 chunks, deterministic bounded thumbnail, `.tsbp` save/clear/load with a stable hash |
| `bench_editor_remesh --runs 3` | Full vs chunk-local remesh: ~78.5 ms vs ~0.99 ms median, ~79x speedup (developer machine) |
| `BLUEPRINT_SMOKE solid=257 props=1 hash=blake3:5c73f3532f7e6608ee61308baf86d66244b9172002e1eb5628a158ca3ac9d098 status=ok` | Blueprint roundtrip |
| `EDITOR_SELECTION status=ok checks=13 copy=1 cut=1 paste=1` | Selection copy/cut/paste |
| `EDITOR_SHAPES status=ok checks=16 line=1 box=1 mirror=1` | Line, box, mirror |
| `EDITOR_CHUNK_MESH status=ok checks=17 dirty=1 neighbour=2 chunks=2` | Chunk-local remesh, empty-chunk skip, and cleared-node hiding |
| `EDITOR_SURFACE status=ok checks=N shader=ok atlas=1 uv=1 fallback=1` | Palette atlas, per-face UVs, procedural fallback |
| `EDITOR_GRID status=ok checks=15 visible=1 lines=644 labels=42` | Grid and ruler |
| `EDITOR_PALETTE status=ok checks=73 chips=9 active=1` | Labelled palette chips |
| `EDITOR_HELP status=ok checks=8 rows=19` | In-editor help |
| `EDITOR_HELP_FILTER status=ok checks=195 filter=1 key=1 action=1 group=1 clear=1 nomatch=1 esc=1 pad=1 a11y=1 i18n=1 readonly=1` | In-editor help live filter, Clear/no-match, Esc/B, focus/scroll, typed-key isolation, EN/DE/pseudo, RTL, read-only |
| `EDITOR_DOOR status=ok checks=8 open=1 closed=1 blocked=1` | Door place/toggle |
| `EDITOR_DOOR_REDO status=ok checks=11 undo=1 redo=1` | Door entity across undo/redo |
| `EDITOR_DOOR_CONFIG status=ok checks=9 hinge=1 axis=1` | Door hinge/axis selection |
| `EDITOR_METADATA status=ok checks=21` | Metadata form and package round-trip |
| `EDITOR_HISTORY_PANEL status=ok checks=18 rows=5 undo=1 redo=1` | Visible undo/redo stack |
| `EDITOR_ONBOARDING status=ok checks=22 first=1 seen=1` | First-run card |
| `EDITOR_LIBRARY_SAVE status=ok checks=15 inserted=1 existing=1` | Save-to-library and repeat no-op |
| `BLUEPRINT_BROWSER status=ok checks=107 rows=2 thumbs=1 missing=1 filter=1 keys=1 sort=1 copy=1` | Read-only library browser: filter, previews, keyboard |
| `BLUEPRINT_COPY_DETAILS status=ok checks=74 copy=1 details=1 deps=1 blockers=1 ready=1 empty=1 focus=1 pad=1 i18n=1 readonly=1` | Read-only library browser: deterministic localized Copy details summary; hash copy unchanged |
| `BLUEPRINT_EXPORT status=ok checks=125 export=1 full=1 filter=1 sort=1 gallery=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Read-only library browser: atomic localized full-catalog TSV export independent of view; hash/details copy preserved |
| `EDITOR_LIBRARY_IMPORT status=ok checks=19 rows=2 loaded=1` | In-editor library popup and package import |
| `EDITOR_GAMEPAD_DIALOGS status=ok checks=20 library=1 new=1 cancel=1` | Gamepad Library popup and New confirmation |
| `EDITOR_THUMBNAIL status=ok checks=13 bytes=425 overwrite=1 fallback=1 crop=1` | HUD-free thumbnail capture |
| `EDITOR_THUMBNAIL_REPAIR status=ok checks=14 repaired=2 skipped=0` | Regenerate missing previews from packages |
| `EDITOR_LIBRARY_DELETE status=ok checks=17 deleted=1 cancel=1` | Delete a library package with confirmation |
| `EDITOR_LIBRARY_EXPORT status=ok checks=16 exported=1 replace=1 cancel=1` | Export a library package with replace confirmation |
| `EDITOR_LIBRARY_COPY_HASH status=ok checks=78 copy=1 hash=1 empty=1 focus=1 pad=1 i18n=1 readonly=1` | Copy the highlighted library package full hash (headless records exact text) |
| `EDITOR_BACK status=ok checks=9 menu=1 requests=1` | Confirmed return to the main menu |
| `MAIN_MENU_SLOTS_COPY status=ok checks=18 copied=1 full=1` | Duplicate save slot from the picker |
| `EDITOR_STATS status=ok checks=27 solids=1 quads=6 cost=0.4` | Live solids/quads/rooms/footprint/cost readout |
| `EDITOR_STATS_WARNINGS status=ok checks=7 warnings=1 cleared=1` | No-room / structure warnings |
| `EDITOR_METRICS status=ok checks=20 place=2 remove=1 undo=1 redo=1 save=1 load=1` | Opt-in editor usage metrics + last-save summary |
| `FULL_PLAYTEST_SESSION status=ok world=ok editor=ok` | Combined world+editor capture (`FULL_PLAYTEST_SESSION_SMOKE status=ok`) |
| `EDITOR_PLAYTEST_SESSION status=ok dir=<path> actions=<n> duration_s=<n>` | Windowed editor playtest wrapper |
| `EDITOR_NEW status=ok checks=10 solids=0` | Confirmed new-blueprint reset |
| `BLUEPRINT_EDITOR_A11Y status=ok checks=144 labelled=24` | Screen-reader contract (controls, chips, grid readout, card) |
| `BLUEPRINT_EDITOR_GAMEPAD status=ok checks=20` | Gamepad navigation |
| `VOXEL_EDITOR_SMOKE status=ok revision=2 code=ok undone=1` | Placed-blueprint voxel panel |
| `VOXEL_EDITOR_A11Y status=ok checks=24` | Voxel panel a11y |
| `LAYOUT_SMOKE en=ok de=ok checks=24 status=ok` | Editor/UI layout in EN and DE |
| `LOCALE_SMOKE en=ok de=ok keys=267 status=ok` | Editor and world strings present |
| `M0_SMOKE status=ok smokes=17` | Full local M0 aggregate |
| `AUTOSAVE_ASYNC status=ok checks=13 synced=1 busy=1 cleaned=1 prepare_ms=0.40` | Async durable write |
| `AUTOSAVE_HITCH status=ok runs=10 median_ms=19.99 max_ms=22.89` | Sync autosave cost (evidence only; not a gate) |

### CI coverage (2026-12-08)

The `Godot headless smoke` job runs every editor contract in one bounded
step (`Run editor contract smokes`, 12-minute step timeout; each script keeps
its own Godot timeout) after the editor shell smoke. The step now runs
**twenty-seven** editor contracts in roughly **45 s** cold or warm once the
project import exists:

`smoke_editor_palette`, `smoke_editor_stats`, `smoke_editor_metadata`,
`smoke_editor_history`, `smoke_editor_onboarding`, `smoke_objective_card`,
`smoke_editor_gamepad_dialogs`, `smoke_editor_library_save`,
`smoke_editor_library_import`, `smoke_editor_library_delete`,
`smoke_editor_library_export`, `smoke_editor_snap`, `smoke_editor_library_bulk`,
`smoke_editor_library_deps`, `smoke_editor_thumb_repair`, `smoke_editor_thumbnail`,
`smoke_editor_metrics`, `smoke_editor_playtest_session`, `smoke_editor_doors`,
`smoke_editor_shapes`, `smoke_editor_line`, `smoke_editor_grid`,
`smoke_editor_selection`, `smoke_editor_help`, `smoke_editor_surface`,
`smoke_voxel_texture_array`, and `smoke_editor_chunk_mesh`.

`smoke_editor.sh` (base scene, room overlay, undo, gamepad, a11y) runs in the
same job, and `smoke_blueprint_browser.sh` runs in the standalone UI loop, and `smoke_blueprint_export.sh` covers the browser's Export TSV contract.
Settings contracts run in a separate five-script step (`smoke_camera_settings`,
`smoke_settings_reset`, `smoke_display_settings`, `smoke_vsync_settings`,
`smoke_ui_scale`). No editor or settings contract is local-only now; a new one
must be added to these loops in the same PR that adds the script.

## 3. Honest gaps

The authoring loop is complete enough to build and share a package. The remaining gaps are visual depth, scale, and evidence.

| # | Gap | Status |
|---|---|---|
| 1 | **Textures.** Surfaces sample a code-generated palette texture array at oriented per-face UVs, with an authored pattern per material (boards, courses, shingles, pane, door leaf) and a procedural grain/mortar fallback. Painted art remains a follow-up; data-only per-tile roughness/emissive overrides ship through `voxel/tiles`. | Shipped (v1): `EDITOR_SURFACE status=ok checks=N shader=ok atlas=1 uv=1 fallback=1` |
| 2 | **Stats readout.** The live solid/quad/room/footprint/cost panel shipped in #763 (`EDITOR_STATS checks=27`). | Shipped |
| 3 | **A11y coverage.** The contract shipped at 144 checks / 24 labelled surfaces in #765, including chips and the visible-only grid readout. | Shipped |
| 4 | **Library in the editor.** Save-to-library, the Library popup, and package import shipped in #769 (`EDITOR_LIBRARY_IMPORT checks=19`); the standalone browser remains for larger catalogs. | Shipped |
| 5 | **Playtest evidence.** The editor writes coarse usage counts with `--editor-playtest` (`EDITOR_METRICS checks=18`); the world probe remains separate. | Shipped |
| 6 | **Async save.** `world_save_prepare` serializes on the main thread (~0.4 ms) and a Rust worker owns the durable write; `world_save_poll` finishes on a later frame. Manual saves and exit join, a second start is refused with `save.busy`, and the sticky failure path is unchanged (`AUTOSAVE_ASYNC checks=13 synced=1 busy=1 cleaned=1 prepare_ms=0.40`). | Shipped |
| 7 | **Width.** The editor derives its bounds from the live core volume and `--volume-chunks` opens any valid grid up to 32 chunks per axis / 4,096 total; the large smoke builds 512 × 256 × 512 and round-trips it (`EDITOR_LARGE_VOLUME status=ok ... roundtrip=1`). Storage was already chunk-sparse; the package's declared-grid cap now follows the same chunk budget, and sparse remeshing/thumbnail generation visit only allocated non-empty chunks and occupied columns. | Shipped |
| 8 | **Thumbnail repair.** The browser shows row icons and a preview with an explicit missing state, and #790 regenerates missing previews from packages (`EDITOR_THUMBNAIL_REPAIR status=ok checks=14 repaired=2 skipped=0`). | Shipped |
| 9 | **Recorded human playtest.** No 30–45 minute recorded session exists yet; this is the remaining M0 gate evidence. | Blocked on a human session |

## 4. 2026-12-07 status

Wave 66 closed the authoring loop. #752 added the metadata form (`EDITOR_METADATA checks=21`), #755 a visible undo/redo panel (`EDITOR_HISTORY_PANEL checks=18`), #756 the first-run card (`EDITOR_ONBOARDING checks=22`), #758 save-to-library (`EDITOR_LIBRARY_SAVE checks=15`), and #759 the standalone library browser (`BLUEPRINT_BROWSER checks=54`). Earlier in the wave, #747 labelled the palette (`EDITOR_PALETTE checks=73`), #745 made doors survive undo/redo (`EDITOR_DOOR_REDO checks=11`), #753 skipped unchanged autosaves, #754/#757 brought every M0 contract into CI and grew the aggregate to fifteen smokes, and #751 added the manual test checklist in [[100 - Manual Test Checklist]]. Thumbnail capture shipped as #760 (`EDITOR_THUMBNAIL checks=11`). #762 refreshed the manual checklist, #763 added the live stats readout (`EDITOR_STATS checks=27`), #764 recorded the locale totals, #765 widened the a11y contract (`BLUEPRINT_EDITOR_A11Y checks=144 labelled=24`), and #766 added opt-in usage metrics (`EDITOR_METRICS checks=18`). The full gate on `2bffc73` is exit 0 with **2,422 tests** (2,406 unit/integration + 16 doctests, 92 binaries). Still open: texture atlas, async autosave, wider volumes, library import/embedding, a thumbnail gallery, and the recorded playtest.

## 5. Prioritized next ten

| Rank | Slice | Size | Facing | Depends on | State |
|---|---|---|---|---|---|
| 1 | Live stats readout beside the palette chips | S | Authoring | Palette | Shipped (#763): `EDITOR_STATS checks=27` |
| 2 | Editor a11y pass for grid/palette/stats/history | S | Accessibility | Palette, history | Shipped (#765): `BLUEPRINT_EDITOR_A11Y checks=144 labelled=24` |
| 3 | Playtest probe: editor tool/material/history usage | S | Evidence | Q-101 probe | Shipped (#766): `EDITOR_METRICS checks=18`, opt-in `--editor-playtest` |
| 4 | Async world save to remove the ~20 ms hitch | M | Performance | Dirty signature | Open |
| 5 | Import a package from the library into the editor | M | Authoring | Library save/browser | Shipped (#769): `EDITOR_LIBRARY_IMPORT checks=19` |
| 6 | Embed the library browser in the editor | M | Authoring | Standalone browser | Shipped (#769): bounded Library popup |
| 7 | Authored texture atlas pass | L | Visual | Mesher UVs, palette | Shipped (v1): `EDITOR_SURFACE ... atlas=1 uv=1 fallback=1` |
| 8 | Wider volume / larger-blueprint storage strategy | L | Scale | Volume format | Shipped: `EDITOR_LARGE_VOLUME` (512 × 256 × 512) |
| 9 | Thumbnail gallery and repair pass | S | Authoring | Thumbnails | Shipped (#770: browser gallery; #790: repair/regenerate pass, `EDITOR_THUMBNAIL_REPAIR checks=14`) |
| 10 | Recorded 30–45 minute human playtest | S | Evidence | Build, checklist | Blocked on a human session |

## 6. Non-goals for editor v1

No scripting in the editor, no multiplayer co-authoring, no terrain editing, no automatic room solving beyond the existing overlay, no asset import pipeline, no Workshop upload.

## 7. Related

- [[98 - Blueprint Editor Guide]] — controls, materials, limits, troubleshooting.
- [[100 - Manual Test Checklist]] — routes, bug template, and severity guide.
- [[94 - Vertical Slice M0]] §30–§37 — remesh, doors, surface, help, metadata, saves.
- [[79 - Voxel Edit Sync]] — placed-blueprint edit model and bridge calls.
- [[87 - Save Schema Freeze]] — save read/write limits and the autosave probe.
- D-026 in [[10 - Decisions]] — authoring direction.

## 8. 2026-12-08 status (Wave 67)

Wave 67 closed the library round-trip and evidence gaps. #768 moved the authoring contracts into one CI step; #769 added the in-editor **Library** popup and package import (`EDITOR_LIBRARY_IMPORT checks=19`); #770 put thumbnails in the standalone browser (`BLUEPRINT_BROWSER checks=64 rows=2 thumbs=1 missing=1`); #771 added the confirmed **New** reset (`EDITOR_NEW checks=10`); #772 wrapped a windowed playtest session (`EDITOR_PLAYTEST_SESSION`); #773 added the menu **Blueprints** entry (`MAIN_MENU checks=18 checksum=349ec532`); #774 refuses nested saves (`AUTOSAVE_UI checks=7`); #775 added door hinge/axis (`EDITOR_DOOR_CONFIG checks=9`, help rows 19); #776 added stats warnings (`EDITOR_STATS_WARNINGS checks=7`); and #777 records the last saved package summary (`EDITOR_METRICS checks=20`). Locale: editor 267 / world 796 / content 34, 0 missing. Gate on `d5c258d`: exit 0, **2,422 tests** (2,406 unit/integration + 16 doctests, 92 binaries). Still open: authored textures, the async write thread (profiled: prepare 0.27–0.44 ms, durable write 19–45 ms), wider volumes, thumbnail repair, and the recorded human playtest.

## 8.1 2026-12-08 Wave 68 status

The save, browser, and evidence wave added: all sixteen editor contracts in CI (#779); browser filter (#780) and keyboard navigation (#787); editor gamepad dialogs (#782); back-to-menu and HUD-free thumbnails (#788); slot duplication (#784); the combined world+editor playtest wrapper (#783); a readable session report (#785); and the chunk-vs-full remesh benchmark (#786). Open gaps are now authored textures, thumbnail repair/regeneration, an embedded library browser, wider volumes, and the recorded human playtest; async autosave shipped.

## 9. 2026-12-09 Wave 69 status

Wave 69 closed the thumbnail and browser gaps and added release evidence. #790 regenerates missing previews (`EDITOR_THUMBNAIL_REPAIR checks=14`); #791 adds deterministic sorting (`BLUEPRINT_BROWSER checks=101`); #797 copies the full hash (`checks=107`); #788 already made captures UI-free (`EDITOR_THUMBNAIL checks=13 crop=1`). #795 adds a confirmed Restart City (`PAUSE_MENU checks=34`). The save layer gained committed compatibility goldens (`SAVE_GOLDEN files=4 roundtrip=4`) and a deterministic mid-city soak (`SOAK drift=0`). Settings gained window mode, VSync/FPS, and UI scale; see [[102 - Settings and Accessibility]]. Remaining editor gaps: authored textures, wider volumes, deleting a library package from the editor, and the recorded human playtest. Locale: editor 274 / world 837 / content 34, 0 missing. Gate on `469f3d7`: exit 0, **2,436 tests** (2,420 unit/integration + 16 doctests, 95 binaries).

## 10. 2026-12-09 Wave 70 status

Wave 70 added release evidence and the last authoring library action. The Library popup can delete a package with confirmation (`EDITOR_LIBRARY_DELETE checks=17`) while import and thumbnail repair stay unchanged. The standalone browser is read-only and now lists packages that declare dependencies: `inspect_archive` validates the package but reports the declaration instead of failing it, and the details pane marks the package unresolved (`BLUEPRINT_BROWSER ... rows=3 ... deps=1`). Resolving or activating those dependencies remains open. Copy/paste now carries voxels, doors, and props with one undo entry (`EDITOR_CLIPBOARD`); mirroring already shipped in the shape tool. Remaining editor gaps: authored textures, wider volumes, dependency activation, and the recorded human playtest. Locale: editor 283 / world 845 / content 34, 0 missing.

## 11. 2026-12-21 Wave 97 status

Gap 7 (width) closed. The editor no longer hard-codes its volume geometry: `_volume_chunks`, `_volume_voxels`, `_volume_bounds`, and `_volume_origin` are read from the live core volume, the pad and camera frame the actual footprint, and `--volume-chunks XxYxZ` opens any grid inside the core cap (32 chunks per axis, 4,096 total). The large contract runs at 512 × 256 × 512 (16 × 8 × 16 chunks): it writes the origin, a chunk boundary, the centre, and the far corner, asserts only 4 of 2,048 chunks are allocated, then saves, clears, and reloads a `.tsbp` package with a stable content hash (`EDITOR_LARGE_VOLUME status=ok checks=36 chunks=16,8,16 voxels=512,256,512 allocated=4 solid=4 bytes=1125 hash=blake3:5540dd632b497934833509ecfb0f34070efc515ea3b508a57a1bb4504568c5d1 roundtrip=1`). The volume was already chunk-sparse; the package's declared-grid cap now follows the same 4,096-chunk budget (a load policy, not a v1 format change), so old `.tsbp` packages and the small-volume golden hashes are unchanged. The default editor volume stays 160 × 96 × 160. Sparse remeshing now asks the bridge for allocated non-empty chunks, so the same 4-voxel large volume performs 4 chunk builds instead of 2,048; partial remesh skips emptied chunks while still hiding their stale nodes; and `core_voxel::VoxelVolume::topmost_columns` feeds the headless thumbnail from allocated chunks only (4, not the 512 × 512 × 256 bounding box) with identical RGBA output pinned against the old scan in `cargo test -p godot_ext editor_`.

Dependency activation (the Wave 70 gap) shipped in the standalone browser. `core_blueprint::resolve_dependencies` resolves a package's declared content ids against the library in deterministic dependency-first order with a stable id tie-break and fails closed with `deps.missing`, `deps.cycle`, `deps.duplicate`, `deps.ambiguous`, `deps.version`, or `package.corrupt`. The browser's **Activate dependencies** action names the packages in order in a confirmation, records them in a session-only activation set (a repeat is idempotent), and refreshes the catalog through `blueprint_library_entries_with_active`; cancel and every refusal write nothing. Marker: `BLUEPRINT_DEPS status=ok checks=<n> resolved=1 order=1 missing=1 cycle=1 idempotent=1 duplicate=1 cancel=1 pad=1 a11y=1 i18n=1 readonly=1` (`scripts/smoke_blueprint_deps.sh`, run twice with identical markers).
