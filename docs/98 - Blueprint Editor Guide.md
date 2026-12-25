---
title: Blueprint Editor Guide
project: Townsmith
status: active
updated: 2026-12-25
tags: [editor, player-guide]
---

> [!note] Planning context
> The shipped-vs-remaining inventory and the prioritized next ten are in [[99 - Editor Roadmap]].

# 98 — Blueprint Editor Guide

> [!summary]
> The blueprint editor is the in-engine voxel workshop: build a small structure, save it as a `.tsbp` package, and place it in the world. This guide lists only controls verified in `godot/editor.gd` and `godot/editor_camera.gd`.

## 1. What it is

The editor is a capped sandbox volume on a neutral pad. The default is 160 × 96 × 160 voxels at 10 cm (5 × 3 × 5 chunks of 32³); `--volume-chunks XxYxZ` opens any valid larger grid up to the core cap of 4,096 chunks (the large smoke uses 512 × 256 × 512 = 16 × 8 × 16). Chunks are stored sparsely, so an empty large volume costs only its slot table, and full remeshes plus headless thumbnail generation visit only allocated non-empty chunks and occupied columns. It is an authoring tool, not the live city; placed world buildings do not change when a blueprint is edited.

Open it from the main menu (**Blueprint Editor**) or the world Architect flow.

## 2. Controls

Movement uses a fly camera; the default volume is only 16 m across, so the default speed is deliberately slow.

| Action | Keyboard / mouse |
|---|---|
| Move | `W` `A` `S` `D` |
| Up / down | `Space` / `Ctrl` |
| Boost | hold `Shift` (3×) |
| Look | move the captured mouse |
| Capture / release mouse | left click (first click captures) / `Esc` |
| Place voxel or prop | right click |
| Remove voxel or prop | left click (after capture) |
| Materials | `1` timber, `2` stone, `3` roof, `4` glass, `5` door |
| Props | `6` bed, `7` stove, `8` toilet, `9` desk |
| Brush shape | `X` cycles `1×1×1` → `1×2×1 (door)` → `2×1×1` |
| Undo / redo | `Ctrl+Z` / `Ctrl+Y` |
| Save blueprint | `F5` |
| Load blueprint | `F9` |
| Door open / close | `E` when aiming at a placed door |
| Door hinge / axis | `Y` toggles left/right hinge; `Shift+Y` cycles axis auto → x → z |
| Room overlay | `R` |
| Cycle structure | `H` |
| Grid and ruler | `G` toggles; the crosshair readout shows the 0-based cell and its base height |
| Grid snap | `Shift+G` toggles; the step list sets 10 cm / 50 cm / 1 m |
| Previous / next room | `[` / `]` |
| Selection mode | `V` toggles; right click sets corners A and B |
| Copy / cut / paste selection | `Ctrl+C` / `Ctrl+X` / `Ctrl+V` |
| Clear selection | `Esc` (before mouse release) |
| Locale | `L` (EN/DE) |
| Back to main menu | **Menu** button or `Ctrl+M` (confirmation) |
| Close dialog / release mouse | `Esc` |

Gamepad: the palette takes `D-pad`/left stick, `A` selects, `B` cancels, and `X` cycles brushes once the pad focus is on the palette. `LB` enters the recently used materials row when it has chips; Left/Right walk the chips, `A` selects, and `B` returns to the prior ring focus. Movement, look, and placing still need mouse and keyboard in this slice.

## 3. Materials

| Id | Key | Meaning |
|---|---|---|
| 1 | `1` | timber |
| 2 | `2` | stone |
| 3 | `3` | roof |
| 4 | `4` | glass |
| 5 | `5` | door |

The mesher writes per-material vertex colours and oriented per-face UVs; the editor samples a palette texture array with an authored 16×16 tile per material (timber boards, stone courses, roof shingles, glass pane, door leaf) and adds procedural mortar/grain on top. Tiles are generated in code, not committed as art, and a resource pack can override them.

## 4. Brushes

- `1×1×1` — single voxel.
- `1×2×1 (door)` — two voxels tall, for a door opening.
- `2×1×1` — two voxels wide.
- `line` — a straight 3D run between two points, up to 128 cells.
- `box` — an axis-aligned fill between two corners, up to 32³ cells.

`X` cycles the five modes in that order. A brush placement validates every covered cell and applies atomically; removal clears every solid cell the brush covers. Each brush or shape action is one undo batch.

> [!note]
> The door brush creates a real `DoorSpec`: two voxels tall with a hinge and swing state. Aim at it and press `E` to open or close it; blocked swing cells leave it closed with `door.blocked`. Undo/redo restores the entity with its state, and a plain voxel edit that orphans it prunes the stale entity. The next door uses the hinge/axis shown in the palette line: `Y` toggles the hinge and `Shift+Y` cycles auto → x → z; auto follows the camera. `EDITOR_DOOR_CONFIG status=ok checks=9 hinge=1 axis=1` covers both fields and their placement. A door and its open/closed state survive `.tsbp` save and load at a constant solid count; the round-trip is covered by `EDITOR_DOOR status=ok checks=11 open=1 closed=1 blocked=1 roundtrip=1`.

## 5. Selection

`V` toggles selection mode. In selection mode **right click**, the usual placement button, sets corner A; the next right click sets corner B. Left click does not edit while selection mode is on, and a third right click starts a new A.

Each corner is clamped to the current volume. The box is capped at **32 × 32 × 32 cells** (one chunk) per axis by pulling B toward A, so a larger sweep becomes a one-chunk box. An `ImmediateMesh` wireframe marks the box while both corners exist.

| Action | Key |
|---|---|
| Toggle selection mode | `V` |
| Set corner A / B | right click |
| Copy non-air cells | `Ctrl+C` |
| Cut non-air cells | `Ctrl+X` |
| Paste | `Ctrl+V` |
| Clear the box and corners | `Esc` |

- Copy stores only non-air cells as `(offset from corner A, material)` in an in-memory buffer.
- Cut copies, then clears every solid cell in the box as **one undo batch**.
- Paste anchors corner A at the crosshair's placement cell, the empty cell against the hit face. It writes into **air only**: occupied and out-of-bounds destination cells are skipped, and the status line reports how many cells were pasted and skipped. Paste is **one undo batch** and dirties only the chunks that received cells.
- `Ctrl+Z` reverses a cut or a paste in one step, like every other editor action.
- `Esc` clears the box and corners but keeps selection mode and the clipboard; `V` exits selection mode. The buffer is not saved into `.tsbp` packages or across sessions.

Headless contract: `godot --headless --path godot res://editor.tscn -- --selection-smoke` prints `EDITOR_SELECTION status=ok checks=N copy=1 cut=1 paste=1`. `scripts/smoke_editor_selection.sh` wraps that marker.

Paste carries doors and props as well as voxels: a door is re-created only when its two cells fit and are empty, a prop only on an empty destination cell, and an existing identical prop is not duplicated. The whole stamp is one undo entry and is refused atomically above the solid cap. `EDITOR_CLIPBOARD status=ok checks=12 copied=6 pasted=6 undo=1` (`scripts/smoke_editor_clipboard.sh`).

## 6. Line, box, and mirror

The last two `X` modes draw fills with the active material. **Right click** sets the first point: the line start or box corner A. The next right click writes the shape. A wireframe ghost follows the crosshair while the first point is set; **left click** or **`Esc`** cancels the pending point before the volume is touched (left click otherwise removes as usual). `Esc` cancels the shape before the selection and mouse-release handling. **`Shift+L`** opens the **line tool**: it keeps the brush that was active as the per-step footprint and anchors/commits with left click or `Enter`; plain `L` stays the locale toggle (D-022).

| Action | Key / mouse |
|---|---|
| Cycle `1×1×1` → `1×2×1 (door)` → `2×1×1` → `line` → `box` | `X` |
| Set the first point / complete the shape | right click |
| Line tool on/off (footprint fill) | `Shift+L` |
| Set the first point / complete (line tool; right click also works) | left click or `Enter` |
| Cancel the pending first point | `Esc` (left click outside the line tool) |
| Toggle mirror X | `M` |
| Toggle mirror Z | `Shift+M` |

- **Line** uses a Bresenham-style 3D walk between the two cells, both endpoints included. It is capped at **128 cells**; a longer span is rejected and keeps the first point so the next click can land closer.
- **Line tool** (`Shift+L`) fills the line with the active brush's footprint at every step: a `2×1×1` brush over the six line cells from `(1,0,1)` to `(1,0,6)` writes 12 solids. The footprint is never rotated (each step stays axis-aligned), is clamped to the volume, and is deduplicated, so a footprint at the volume edge cannot write a cell twice. The 128-cell cap counts line cells; an over-cap span reports the count and the cap and keeps the anchor. A run that writes nothing (every covered cell already holds the material) is a no-op with the rejected status, not a silent success. The whole line is **one undo batch** and redo reapplies it; solid counts, stats, and the chunk-local remesh follow the normal shape path.
- **Box** fills the axis-aligned box between A and B. B is pulled toward A to at most **32 cells per axis** (the same one-chunk cap as selection) and the box is clamped to the volume. A 32³ box is 32,768 cells.
- Shapes **replace** the cells they cover (unlike brush placement, which refuses occupied cells). Each completed shape is **one undo batch** and dirties only the chunks whose cells changed.
- **Mirroring** duplicates placement and shape writes across the volume centre plane: X maps `x → 159 − x`, Z maps `z → 159 − z`. With both on, a cell becomes four images. Mirrored cells are clamped to the volume and duplicates are skipped. The mirror map joins the same undo batch and dirty chunk set as the originating write.
- Mirroring is write-only in this slice: removal, prop placement, and door entities are not mirrored.

Headless contract: `godot --headless --path godot res://editor.tscn -- --shapes-smoke` prints `EDITOR_SHAPES status=ok checks=N line=1 box=1 mirror=1`. It covers the line cell count and cap, the box fill volume and 32³ cap, mirror duplication on one and both planes, one-batch undo/redo, and the dirty chunk count. `scripts/smoke_editor_shapes.sh` wraps that marker.

Headless contract for the line tool: `godot --headless --path godot res://editor.tscn -- --line-smoke` prints `EDITOR_LINE status=ok checks=N cells=12 undo=1 cap=1`. It covers the footprint fill, the anchor that writes nothing, one undo batch plus redo, `Esc` cancelling the anchor, the 128-cell cap and its bounded status, the empty-run no-op, the single-cell line on `X`, and EN/DE status strings. `scripts/smoke_editor_line.sh` wraps that marker.

## 7. Saving and remeshing

- `F5` saves the current volume as a `.tsbp` package; `F9` loads one.
- Editing remeshes only the touched 32³ chunk, plus the neighbour chunk when the edit sits on a chunk boundary (0 or 31). Load, undo, redo, accept, and New rebuild only allocated non-empty chunks (all 75 configured chunks of a populated default volume); untouched chunks in a sparse large volume are skipped, and a chunk whose last voxel is removed hides its mesh node.
- The editor does not autosave. The world scene has its own slot autosave.

## 8. Current limits

- Surface detail comes from a code-generated palette texture array (one authored pattern per material) sampled at per-face UVs plus a procedural grain/mortar overlay. Tiles are 16×16 and can be overridden by a resource pack; there is no imported art pipeline.
- Doors are functional entities placed by the door brush (`E` toggles open/closed).
- Line/box fills and X/Z mirror are capped (128 cells, 32³ cells) and there is no rotate tool yet.
- Saves write a 128×128 thumbnail; the metadata form covers name, author, and tags; a checked `Add to library` box copies each package into the local library (see §16). The library browser is a standalone scene (see §17), not an editor panel.
- Undo history is a stack (max 500 batches); the bottom-right panel shows the last eight entries and the redo tail but is read-only.
- **Right-to-left layout.** The 2D editor shell mirrors for RTL locales (docs/16 §11c): panels/buttons/containers, library popup, help/onboarding/objectives modals, and dialogs flip, while the 3D volume/grid/camera and mirror-plane tools stay unchanged. Numeric/coordinate readouts and blueprint text fields stay LTR-readable. Editor strings remain EN/DE only; full RTL translation, glyph review, and a recorded visual pass remain open.
- **Volume size.** The default volume is 160 × 96 × 160 voxels; `--volume-chunks XxYxZ` accepts any grid inside the core cap of 32 chunks per axis and 4,096 chunks total (for example 16 × 8 × 16 = 512 × 256 × 512, or the largest cube 16 × 16 × 16 = 512³). Memory, full remesh work, and headless thumbnail scans scale with occupied chunks, not the bounding box. The package's declared grid follows the same 4,096-chunk budget, while solid voxels stay capped at 8M per package.
- **Save size.** A `.tsbp` package is bounded by the 64 MiB voxel-stream cap and the library's 96 MiB policy. World saves are capped separately: the server refuses a write above **256 MiB** with `save.too_large` before touching `.tmp` or the backup, reads still accept up to 512 MiB, and the Godot bridge reports the same code for its **64 MiB** cap.
- **Autosave cost.** The world scene's autosave is synchronous. A ten-save probe records `AUTOSAVE_HITCH status=ok runs=10 median_ms=19.99 max_ms=22.89` (evidence only, no threshold), so expect a one-frame hitch of roughly 20 ms. The editor itself does not autosave.

## 9. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Camera feels too fast | The editor default is 2 m/s. Do not hold `Shift` unless you want 3×. |
| Blocks all look the same | Each material has its own generated tile pattern, but a colour-blindness mode can flatten contrast; switch the colour mode in Settings or select a different material with `1`–`5`. |
| A block will not place | The brush crosses the volume boundary or a prop occupies the cell. |
| The door brush is unavailable | Press `X`; the status line names the active brush. |
| Paste does nothing | Copy or cut first, aim at an empty placement cell, and remember paste skips occupied and out-of-bounds cells. |
| A line will not draw | The span is over 128 cells; click an end closer to the start, or press `Esc` to cancel. |
| A box is smaller than expected | The box is capped at 32 cells per axis; move corner B closer or draw several boxes. |
| Edits feel heavy on load | Load/undo/redo rebuild every occupied chunk; ordinary edits only rebuild the touched chunk, and sparse large volumes skip untouched chunks. |
| Saving fails with `save.too_large` | The serialized world save exceeded 256 MiB on the server (or 64 MiB through the bridge). The write fails closed before `.tmp`/`.bak` rotate; shrink the build, or raise the limit deliberately. |
| The game hitches for a frame on autosave | Autosave is synchronous; `AUTOSAVE_HITCH` measures a ~20 ms median. Not a build bug; async save is a later slice. |

## 10. Blueprint metadata (2026-12-07)

The save bar has **Author** and **Tags** fields beside the blueprint name. Author is a single display name; tags are comma-separated. `F5` writes them into the optional `metadata` object:

```json
"metadata": { "name": "Timber Hall", "author": "Ada", "tags": ["wood", "timber"] }
```

- Limits: name/author ≤ 64 characters, ≤ 8 tags, each tag ≤ 24 characters; tags are trimmed and lowercased; duplicates are rejected; control characters are rejected.
- Values are normalized on save. An invalid value is rejected before any file is written and the status line names `blueprint.metadata_invalid`; the dialog stays open.
- Byte compatibility: with no author and no tags, the editor calls the plain save path and writes no metadata object, so the package stays byte-identical. Non-empty metadata is part of the canonical manifest and therefore the content hash.
- Loading rejects non-canonical metadata (untrimmed/uppercase/duplicate tags) rather than rewriting it, and repopulates the form from a valid package.
- Headless contract: `godot --headless --path godot res://editor.tscn -- --metadata-smoke` prints `EDITOR_METADATA status=ok checks=N`. It covers the round-trip, normalization, duplicate and oversized rejection without writing, the empty-metadata hash equality, and form repopulation. `scripts/smoke_editor_metadata.sh` wraps that marker.

## 11. In-editor help

Press `?` (Shift+/) or `F12` to open the controls overlay; `Ctrl+F` opens it with the filter focused, and `/` or `Ctrl+F` while open focuses the filter from the list or footer. Every open resets the filter to empty, focuses the filter field, and restores the previous focus on close. The focusable Filter field filters the verified Move / Build / Selection / System groups live with a trimmed, case-insensitive substring over the localized action label, literal key tokens, and localized group title. Matching keeps deterministic row/group order, hides groups with zero matches, shows a localized `Showing X of Y shortcuts` status, and shows a distinct no-match state when nothing matches; Clear restores all 19 rows. Tab/Shift+Tab (or D-pad Left/Right) cycle filter, Clear, Show objectives, and Reset objectives; Enter/Space/A activate the focused control; the two footer actions stay visible and functional in every filter state. Arrow/Page/Home/End keys, the wheel, and the D-pad still scroll with clamps and filter changes reset the scroll. While the filter field owns focus, printable keys edit text and never trigger editor hotkeys or close the overlay; `Esc` clears a non-empty filter first and closes on the next press (or immediately when empty), and `B` mirrors `Esc`. The overlay is read-only: it never pauses the tree or mutates volume, history, camera state, or saves. It is localized EN/DE, mirrors under RTL through `UiDirection`, and every control/row keeps bounded (≤160 char) screen-reader names/descriptions with a polite live region for filter counts.

`EDITOR_HELP status=ok checks=8 rows=19` (`scripts/smoke_editor_help.sh`) and `EDITOR_HELP_FILTER status=ok checks=195 filter=1 key=1 action=1 group=1 clear=1 nomatch=1 esc=1 pad=1 a11y=1 i18n=1 readonly=1` (`scripts/smoke_editor_help_filter.sh`) are the headless contracts.

## 12. Grid and ruler

`G` shows a 160 × 160 m drafting sheet centred on the 16 × 16 m build volume, with 1 m cells and brighter lines every 8 m. Ruler labels run `0…160` every 8 m along the −X and −Z edges, so the volume occupies ruler 72–88 m. The sheet has no collision, does not affect raycasts or undo, and is built once on first show.

The crosshair readout below the reticle shows the aimed cell as `x, y, z` (0-based, matching the status line) plus the cell base height in metres. It refreshes at 10 Hz.

`EDITOR_GRID status=ok checks=15 visible=1 lines=644 labels=42` is the headless contract (`scripts/smoke_editor_grid.sh`).

**Grid snap** (2026-12-12) quantizes the placement cursor and ghost to the nearest 10 cm, 50 cm, or 1 m multiple of the volume origin. It is off by default, so the raw floored cell is unchanged for existing saves and smokes. The toggle and step sit under the palette chips, persist in `user://editor_prefs.cfg`, and `Shift+G` toggles snapping without disturbing the `G` grid. Snapping only changes the cursor cell; out-of-bounds snapped cells fall back to the raw cell, and committed voxels for a legal cell are unchanged. `GRID_SNAP status=ok checks=13 snap=1 off=1 persist=1` is the headless contract (`scripts/smoke_editor_snap.sh`).

## 13. Palette chips (2026-12-07)

The five materials and four props are shown as labeled chips with their number key, localized name, and a one-line description tooltip. The active chip is highlighted; selection order, keyboard shortcuts, and focus behavior are unchanged. `EDITOR_PALETTE status=ok checks=73 chips=9 active=1` covers labels, tooltips, highlight tracking, EN/DE, a11y bounds, and that palette use never adds undo history. `scripts/smoke_editor_palette.sh` runs it headless.

## 13b. Recent materials (2026-12-29, persisted 2026-12-30)

Under the grid-snap row, a per-profile **Recent materials** row mirrors which of the five authoritative `MATERIALS` entries were selected most recently. Selecting a material through any existing path (number keys `1`–`5`, pad Up/Down, pad Accept on the palette, or activating a chip) calls `_select_material`, which pushes that valid id to the front, deduplicates it, caps the list at **8**, and immediately persists the ordered id list. Before any selection (and with a missing, corrupt, legacy, wrong-version, or oversized file) the row is deterministically empty with a localized hint and no chips. Unknown ids, non-material props, duplicate ids, wrong-type entries, and entries past the cap are dropped/filtered; only valid selections write, and nothing enters `.tsbp` saves, checksums, history, or world state.

Persistence uses a dedicated versioned `ConfigFile` per active profile: `default` keeps `user://editor_recent_materials.cfg`, while a named profile uses `user://profiles/<id>/editor_recent_materials.cfg` (`[recent_materials] version = 1`, `ids = [...]`, max 4 KiB, atomic `<path>.tmp` rename). Loading is lazy and never creates the profile directory; missing, corrupt, unreadable, oversized, wrong-version/non-integer-version, legacy, or wrong-type files fall back cleanly to an empty list, and invalid/duplicate/unknown ids sanitize deterministically. Saving an empty list removes the profile file; `clear_recent_materials()` removes only the active profile file first and clears the live row only when removal succeeds, so a failure preserves both list and file (missing is clean/idempotent), and a new profile starts with no file and an empty row. A focusable localized **Clear recent** button in the row header opens a cancel-first confirmation (Cancel focused, Esc/pad Cancel preserves list, file, and focus); confirming atomically clears the live list and active profile file, updates the empty state, moves focus to the still-focusable Clear recent button, and leaves other profiles' files and all other editor settings untouched. The action refuses cleanly with no dialog or write when the list is already empty. Save failures return/ignore cleanly without interrupting selection. The file is per profile and independent of world saves, checksums, and `MenuSettings.save_to`.

The chips are focusable `Button`s in their own `HFlowContainer` (pool of 8, visible prefix only); the nine palette chips remain non-focusable labels, and the six-entry `GAMEPAD_FOCUS_RING` is unchanged. Tab reaches the chips, wrapping Left/Right/Up/Down move focus inside the visible chips, and Enter/Space or pad `A` calls the same `_select_material` path; focus is restored to the moved material after reorder, and hidden/invalid chips are no-ops. Pad `LB` (`pad_recent`, mapped when no rebindable editor action owns it) enters the row, Left/Right wrap chips, Accept selects, and Cancel restores the prior pad-ring focus and real focused control. Number keys keep selecting materials even while a chip has focus.

New locale keys (editor table now **345** keys, EN/DE parity): `base.editor.recent.title`, `base.editor.recent.empty`, `base.editor.recent.chip_a11y`, `base.editor.recent.clear`, `base.editor.recent.clear_tooltip`, `base.editor.recent.clear_title`, `base.editor.recent.clear_body`, `base.editor.recent.clear_confirm`, `base.editor.recent.cleared`, and `base.editor.recent.clear_failed` (the dialog Cancel button reuses `base.editor.blueprint.cancel`); chip text, accessible names/descriptions, the row live region (`polite`), and empty-state wording follow EN/DE and stay within the 160-character accessibility bound, reusing existing localized material names/descriptions. The row is anchored in the existing 300 px left column below the snap row, wraps through `HFlowContainer`, keeps its minimum width inside the column at 100% and 150% UI scale, and inherits the editor root `layout_direction` so RTL mirroring flips anchored placement/chip flow and restores exact LTR geometry. It adds no transitions, so reduced motion has nothing to suppress.

Headless contract: `scripts/smoke_editor_recent_materials.sh` runs `--recent-materials-smoke` and prints `EDITOR_RECENT_MATERIALS status=ok checks=49 empty=1 order=1 dedupe=1 cap=1 select=1 pad=1 i18n=1 clear=1`, covering empty state, Clear recent confirm/cancel/pad/keyboard/focus/empty-refusal and atomic file removal, most-recent-first order/dedupe/cap helper, chip/number-key/pad selection with focus restoration, unknown-material fallback, EN/DE divergence and bounds, 150% wrapping, RTL-compatible anchor mirroring, and no volume/history mutation. Both recent smokes isolate `XDG_DATA_HOME` so they never touch a developer's profile files.

Persistence contract: `scripts/smoke_editor_recent_persist.sh` runs `--recent-persist-smoke --phase seed` then a fresh `--phase verify` process under isolated `XDG_DATA_HOME` and `--profile editor_recent_persist_smoke`, printing `EDITOR_RECENT_PERSIST status=ok checks=51 persist=1 reload=1 isolate=1 cap=1 corrupt=1 clear=1 pad=1 i18n=1 clearui=1` and `EDITOR_RECENT_PERSIST_SMOKE OK`. It covers startup restore across processes, immediate MRU/dedupe/cap persistence through number-key/chip/pad paths, valid-only writes, per-profile isolation and lazy new-profile empty state, missing/corrupt/legacy/no-version/wrong-version/oversized/wrong-type/invalid-mixed fallback, Clear recent UI cancel/confirm/reload/profile-isolation/empty-refusal/failure-preservation plus clear/idempotent empty-file removal, fail-clean save errors, EN/DE/a11y bounds, and no volume/history mutation.

## 14. Undo history panel (2026-12-07)

The bottom-right panel shows the undo depth, the redo depth, and up to eight recent entries newest-first. Each row is a summary derived from the batch: place/remove/change voxel counts plus door place/remove/open/close. Redo entries are marked `(redo)`. The panel is read-only and mouse-ignored; it never pushes, pops, clears, or reorders history, and it adds no focus stops.

`EDITOR_HISTORY_PANEL status=ok checks=18 rows=5 undo=1 redo=1` is the headless contract (`scripts/smoke_editor_history.sh`). It covers the empty state, placement rows, undo moving an entry to the redo tail, redo restoring it, door summaries, render-twice stability, EN/DE, and a11y bounds.

## 15. First-run card (2026-12-07)

The first time the editor opens, a card lists the six core controls (move, palette, place/remove, save/load, undo/redo, help) with **Start building** and **Open controls** buttons. `Esc`, Enter, or Space dismisses it, and dismissal writes `seen=true` to `user://editor_onboarding.cfg`; later sessions start straight in the editor. It does not pause the tree or touch the volume/history. Delete that file to see the card again.

`EDITOR_ONBOARDING status=ok checks=22 first=1 seen=1` is the headless contract (`scripts/smoke_editor_onboarding.sh`, which isolates `XDG_DATA_HOME`). It covers fresh visibility, six rows, primary focus, Esc dismissal plus the seen flag, a hidden second start, the controls hand-off, a11y bounds, and no mutation.

## 16. Save to library (2026-12-07)

`Save` writes the `.tsbp` and, when `Add to library` is checked, copies it into the local content-addressed library. The default root is `user://blueprints/library`; `--library-root <absolute path>` overrides it, and the checkbox/root choice persist in `user://editor_library.cfg`. The bridge validates the package before inserting, so a repeated save of identical content reports `inserted=false` and does not add a second copy. A library failure never fails the file save: the status line reports the error and the package stays on disk where the dialog wrote it. `EDITOR_LIBRARY_SAVE status=ok checks=15 inserted=1 existing=1` covers first insert, repeat no-op, unchecked skip, invalid root, and config round-trip; `scripts/smoke_editor_library_save.sh` runs it headless.

## 17. Library browser (2026-12-08)

The main menu **Blueprints** entry opens the same read-only browser and Back/Esc returns to the menu; `godot --path godot res://blueprint_browser.tscn` opens a standalone copy for the local library (default `user://blueprints/library`; `--root <absolute path>` overrides). It lists each package with its name, short hash, size, and footprint, and a Filter field matches case-insensitive text against name, id, short hash, or full hash (zero matches show a dedicated message; hiding the selected package selects the first visible row), shows id, hash, size, bounds, and details for the selection, and renders the package thumbnail in the details pane and as a 24 px row icon. Thumbnails default to the sibling `thumbnails/` directory of the library root (matching `user://blueprints/library` → `user://blueprints/thumbnails`); `--thumbnails <absolute path>` points an external library at another store. A missing or unreadable preview is an explicit "No preview available" state, never an error. Empty and error roots are explicit, and a relative root is rejected. The browser never writes at runtime; only the smoke fixture inserts packages. A **Sort** selector orders the filtered rows by hash (default), name, recent modification time, size, or dependency state; ties fall back to hash so the order is deterministic. The dependency order groups packages the library can activate first, then unresolved ones, with the same hash tiebreak inside each group (a package whose declared dependencies did resolve is not special). Keyboard: Up/Down move the visible selection with wrap, Home/End jump to the edges, Tab moves focus between Filter and list, Enter shows the read-only notice, Esc clears a non-empty filter first and then leaves. The current row and key hints have bounded screen-reader labels. Packages that declare mod or resource-pack dependencies are listed too: `core_blueprint::inspect_archive` runs every container, hash, bounds, and voxel check but skips dependency resolution, and the catalog's read-only `core_blueprint::inspect` marks each declared id present or missing against the same local library index. The details pane shows `Dependencies:` with one indented `present`/`missing` line per id (prefixed `pack:` for resource packs) or `Dependencies: none`, while a declaring package keeps its `[deps]` row suffix. Presence is a read-only hint; dependency activation is a separate session-only action (below). Below the dependency lines, a **Preview activation** section lists every blocker as a localized human line (`deps.missing`, `id.duplicate`, `kind.conflict`, `content.mismatch`, `package.corrupt`), reports the definitions activation would add (kind and id), and says a clean package is ready to activate. The preview section itself is display-only; the separate **Activate dependencies** action never writes the library or a world. Placement still hides those entries, so its catalog output and ghost behaviour are unchanged. A **Gallery** toggle (click, or `G` on the list) switches the same visible entries to a grid of thumbnail cards: image (or an explicit no-preview tile), name, short hash, and a `deps` badge for a package that cannot be activated. Card selection and the details pane are shared with the list, the thumbnail cache is reused (no re-decode), and toggling back preserves the selection. The gallery follows the current sort order, including dependency state. A **Copy details** action sits beside **Copy hash** in the details action row, visible and enabled only while a package with details is selected; it is focusable by click, keyboard, and D-pad, and copies a deterministic localized multi-line plain-text summary in details order (name, id, full hash, byte size, footprint, bounds, explicit preview state, dependencies with `present`/`missing` markers and `pack:` prefixes, then the activation preview heading, readiness or blocked count, localized blocker lines, and definitions-added lines). Absent fields render `—` and absent dependencies render the explicit none line; the summary contains no paths and never writes the library, a package, a thumbnail, or a world. Activate it by click, focused `Enter`/`Space`/`A`, or `Ctrl+Shift+C`; `Y` and `Ctrl+C` still copy the full hash (including while the Copy details button is focused), and `Enter` on the list remains read-only. The status line and its polite bounded live announcement report success (`Details copied.`), headless or clipboard-less recording (`Clipboard unavailable; details recorded.`; headless still records the exact text for tests), an empty selection (`No package details to copy.`), and no selection (`Select a package first.`). RTL locales mirror the action row through the shared `UiDirection` helper, and a11y names/descriptions stay bounded (≤120/160, checked against pseudo-expanded EN/DE). `BLUEPRINT_COPY_DETAILS status=ok checks=74 copy=1 details=1 deps=1 blockers=1 ready=1 empty=1 focus=1 pad=1 i18n=1 readonly=1` covers exact EN/DE summaries, absent values, headless clipboard recording and status/live messages, click/focus/keyboard/pad activation, hash-copy preservation, filter focus rules, RTL mirroring, pseudo a11y bounds, and unchanged library/thumbnail checksums; `scripts/smoke_blueprint_copy_details.sh` runs it headless twice and requires identical markers. An **Export TSV** action sits beside **Copy hash** and **Copy details** in the same action row, visible and enabled only while the browser models a package catalog (hidden, disabled, and unfocusable on empty, error, relative, and unloaded roots) and independent of the active Filter, Sort, Gallery/list mode, selection, visible row count, and payload order. It writes the full modeled catalog in stable ascending full-hash order to `user://exports/blueprint_browser.tsv` (injectable directory and 1,024-row / 1 MiB bounds for tests) atomically through a `.tmp` sibling plus rename, overwriting deterministically and refusing empty, unavailable, oversized, or failed exports with localized status and polite bounded live messages without touching the final file. The TSV has localized summary header lines and a stable localized column set (hash, short hash, name, id, bytes, footprint, bounds, dependencies with present/missing markers, activation readiness, blockers, definitions added, preview state, modified time, and trailing Missing), quotes tabs/newlines/carriage returns/quotes with doubled-quote escaping, uses LF endings with a trailing newline, and renders absent, invalid, wrong-type, or non-finite fields as `—` with explicit localized Missing reasons instead of fabricated values or rows. Export joins the keyboard/D-pad action ring without changing `Y`/`Ctrl+C` hash copy, `Ctrl+Shift+C` details copy, filter text ownership, or list `Enter` read-only behavior; RTL mirrors the ring through `UiDirection`, and a11y names/descriptions stay bounded. `BLUEPRINT_EXPORT status=ok checks=125 export=1 full=1 filter=1 sort=1 gallery=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` covers exact EN/DE TSV, full-catalog independence, escaping, absent/invalid fields, atomic overwrite/directory/failure cleanup, caps and refusals, focus/keyboard/pad preservation, RTL/pseudo bounds, and unchanged library/thumbnail files; `scripts/smoke_blueprint_export.sh` runs it headless twice and requires identical markers. `BLUEPRINT_BROWSER status=ok checks=172 rows=3 thumbs=1 missing=1 filter=1 keys=1 sort=1 copy=1 deps=1 gallery=1 depsort=1`, `BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=7`, and `BLUEPRINT_ACTIVATION_PREVIEW status=ok blockers=2 adds=3 ready=1 blocked=1 order=1` cover declared details with per-id present/missing markers, the ready/blocked preview, blocker ordering, the definition list, the none line, resolved-before-unresolved grouping with the hash tiebreak inside each group, selection survival across the order change, gallery/list order parity, and the plain-package controls. The older marker prose below describes the pre-dependency contract: `BLUEPRINT_BROWSER status=ok checks=107 rows=2 thumbs=1 missing=1 filter=1 keys=1 sort=1` covers sorting, details, both preview states, row icons, name/short-hash/full-hash filters, zero-match and clear states, selection fallback, list wrap/edges, focus transfer, two-step Esc, current-row/hint labels, the per-refresh decode cache, empty/missing/relative roots, idempotent refreshes, A11y bounds, EN/DE parity, and the menu return target; `scripts/smoke_blueprint_browser.sh` runs it headless.

**Activate dependencies (2026-12-21).** A selected package that declares dependencies now has a focusable **Activate dependencies** action beside Copy hash, Copy details, and Export TSV. It calls the read-only bridge `blueprint_library_resolve_dependencies`, which walks the declaration closure against the same library catalog and returns a deterministic dependency-first order (Kahn's algorithm with an ascending package-id tie-break). The core pass fails closed with stable codes: `deps.missing` (no provider), `deps.cycle`, `deps.duplicate` (two packages claim the exact id), `deps.ambiguous` (several packages match the namespace), `deps.version` (a `dependencies.game` expression does not accept the supplied version; no supplied version skips the check), and `package.corrupt`. Exact id matches win over namespace matches and identical stored entries collapse, so the result never depends on library order. A clean plan opens an inline confirmation that names every package in activation order with its short hash and lists already-satisfied ids; **Activate** records those ids in a session-only activation set (never the library or a world) and refreshes the catalog through `blueprint_library_entries_with_active`, so present markers and the read-only preview see them. **Cancel**, Esc, or pad B closes it without writing anything, and a missing, cyclic, duplicate, or ambiguous plan never opens it. Activation is idempotent: a repeat resolves every id as satisfied and reports `Dependencies already satisfied.` instead of duplicating the set. The action is keyboard/pad focusable, its status is polite, its a11y names and descriptions stay within 120 characters, and the confirmation fades in through `UiMotion` (instant under Reduced motion). `BLUEPRINT_DEPS status=ok checks=<n> resolved=1 order=1 missing=1 cycle=1 idempotent=1 duplicate=1 cancel=1 pad=1 a11y=1 i18n=1 readonly=1` (`scripts/smoke_blueprint_deps.sh`, run twice with identical markers) covers chain order, confirmation content, cancel, the pad and keyboard paths, the missing/cycle/duplicate refusals, the idempotent repeat, Reduced motion, bounded a11y text, EN/DE parity, and an unchanged library checksum; Rust unit tests cover order independence, exact-id preference, version ranges, and duplicate entries.

## 18. Thumbnails (2026-12-07)

Every successful `.tsbp` save writes a 128×128 PNG preview to `user://blueprints/thumbnails/<hash>.png`. Windowed runs hide the editor UI for one forced draw before capturing the 3D viewport, so the preview contains no HUD; headless runs use a deterministic top-down render of the volume with the palette colours, so the thumbnail still matches the saved shape. The headless render projects only occupied columns gathered from allocated chunks, keeping byte-identical output for existing volumes while sparse large volumes skip unwritten chunks. Re-saving identical content overwrites the same file through a `.tmp` rename, and a thumbnail failure only warns: the package save stays successful. `EDITOR_THUMBNAIL status=ok checks=13 bytes=425 overwrite=1 fallback=1 crop=1` covers the generated preview, PNG signature, UI-hidden capture with the HUD restored, overwrite path, and a bad root; `scripts/smoke_editor_thumbnail.sh` runs it headless.

## 19. Live stats (2026-12-07)

The top-right readout tracks the volume as you author, without a remesh:

```text
solid=257  quads=14  rooms=0
footprint=2.56 m²  cost=102.4
chunks=3/75  mesh=0.8 ms
```

- **solid** counted voxels; **quads** the summed faces across allocated chunk meshes (updated after a chunk rebuild); **rooms** from the same room detector the overlay uses.
- **footprint** is the ground area covered by at least one solid voxel (distinct X/Z columns × 0.01 m²), so a wall and a floor tile of equal plan area agree.
- **cost** is the priced material total; **chunks** allocated out of capacity; **mesh** the last chunk/volume mesh time.
- The readout refreshes after edits, undo/redo, load, and room detection. It is read-only, never allocates history, and its screen-reader description is bounded to 160 characters.
- A warning line appears for a non-empty volume with no enclosed room, or a structure over its limits; it clears when the condition does. `EDITOR_STATS_WARNINGS status=ok checks=7 warnings=1 cleared=1` covers both directions and EN/DE.

`EDITOR_STATS status=ok checks=27 solids=1 quads=6 cost=0.4` covers initial values, a placement changing solids and footprint, undo restoring the prior numbers, redo reapplying, the total quad count after a remesh, a load refresh, EN/DE labels, and a11y bounds. `scripts/smoke_editor_stats.sh` runs it headless.

## 20. Accessibility contract (2026-12-07)

Every labelled editor surface carries a stable English name and a localized, bounded description:

- the 15 core entries (title, palette, stats, status, language, help, name/author/tags, library, save/load, room panel/text, history);
- the nine palette chips, each with its number/name/description and `FOCUS_NONE`;
- the grid cell readout, which is labelled only while the grid is visible and falls back to the "no cell" text when hidden;
- stats and history descriptions capped at 160 characters;
- the first-run card, asserted separately so it never changes the main labelled count.

`BLUEPRINT_EDITOR_A11Y status=ok checks=154 labelled=24` covers names/descriptions, the 160-character budget, chip focus, visible-only readout labelling, EN/DE divergence for chips/stats/history/recent row, live-region modes, and no key leak; the recent row's own labelled group and chips are reported separately in `recent` so the 15-core + 9-chip labelled count stays 24. `scripts/smoke_editor.sh` runs it with the other editor contracts.

## 21. Usage metrics for playtests (2026-12-07)

Run the editor with `--editor-playtest` to record coarse authoring usage:

```bash
./run.sh editor -- --editor-playtest
```

On exit the editor writes `user://editor_metrics.json` with `duration_s`, `actions`, `details`, `history_max`, and a `last_save` summary (`solid_voxels`, `rooms`). Counted actions are place/remove/change, undo/redo, save/load, library insert/existing, door place/remove/open/close, material/prop selections, brush cycles, grid/help toggles, and first-run card dismissal. `details` holds only stable tags such as material ids and brush names. The snapshot stores **no cell coordinates, blueprint names, or any other free text**, so it is safe to attach to a bug report. Normal sessions and the headless smokes never write the file.

`EDITOR_METRICS status=ok checks=20 place=2 remove=1 undo=1 redo=1 save=1 load=1` drives the real authoring paths, checks each counter plus the material detail and history depth, round-trips the JSON, and asserts the snapshot contains no cell keys. `scripts/smoke_editor_metrics.sh` runs it headless.

## 22. Load from the library (2026-12-08)

The save bar now has a **Library** button next to Save/Load. It opens a read-only popup listing up to eight packages newest-first, each with its name, short content hash, and byte size. Selecting a row resolves the canonical hash through the bridge and loads it through the same `F9` path, so history, selection, room cache, stats, and remesh reset exactly as a file load. The popup also works while a different package is open, shows an explicit empty state before the first save, and reports a missing or unreadable hash without changing the volume. It never inserts, deletes, or rewrites a package.

`EDITOR_LIBRARY_IMPORT status=ok checks=19 rows=2 loaded=1` covers the empty state, two seeded packages, the newest-first rows, row a11y bounds, a successful load replacing the current volume and clearing history, a missing hash leaving the volume unchanged, and EN/DE labels. `scripts/smoke_editor_library_import.sh` runs it headless with a temporary `--library-root`.

With a gamepad the popup owns input until it closes: D-pad Up/Down move a visible row highlight with wraparound, A/Accept loads the highlighted package through the same click handler, and B/Cancel closes the popup. Left/Right are consumed as no-ops, so the main six-entry focus ring and the palette underneath never move while the popup is up. The highlight is the row's native focus ring plus a colour override, so the state is identical windowed and headless.

`EDITOR_GAMEPAD_DIALOGS status=ok checks=20 library=1 new=1 cancel=1` opens the popup through the real **Library** button against a temp `--library-root`, checks the pads' initial highlight, both wrap directions, popup input ownership, a successful accept load (name and non-empty volume), and a cancel that leaves the volume untouched; `scripts/smoke_editor_gamepad_dialogs.sh` runs it headless with a temporary `XDG_DATA_HOME`.

## 23. New blueprint (2026-12-08)

**New** in the save bar (also `Ctrl+N`) asks for confirmation, then clears the volume and all undo/redo state, restores the default name, empties author/tags, and rebuilds the mesh. The camera and the current volume bounds stay put. The reset is destructive and has no undo path, which is why it always goes through the confirmation dialog.

`EDITOR_NEW status=ok checks=10 solids=0` covers the clear, empty history, default name, empty metadata, zero-quad remesh, unchanged bounds, EN/DE dialog strings, and the button a11y bound. `scripts/smoke_editor_new.sh` runs it headless.

With a gamepad the confirmation window takes focus on its confirm button when it opens, A/Accept confirms the reset, and B/Cancel closes it without touching the volume or history. The headless contract drives explicit handlers, so it does not depend on native window focus. The same `EDITOR_GAMEPAD_DIALOGS status=ok checks=20 library=1 new=1 cancel=1` run covers the cancel path (volume and history unchanged) and the confirm path (volume, history, name, and metadata cleared) after both dialogs close.

## 24. Editor playtest sessions (2026-12-08)

`scripts/editor_playtest_session.sh [output-directory]` launches the editor with `--editor-playtest`, tees the run to `godot.log`, moves `editor_metrics.json` into the session directory, and writes `editor_session.md`: a **Session** table (build, start/end, wall and editor durations, actions total, history max), an **Actions** table sorted by count, a **Details** table for material/brush tags, a **Last saved package** block (solid voxels/rooms or an explicit "no save this session"), a privacy note, and a bug-report skeleton. Pipes and newlines are escaped, missing legacy keys render zero/`_None_`, and a fixed snapshot renders deterministically. The default directory is `editor_playtest_sessions/<UTC>/` (gitignored). `--smoke` runs headless for about two seconds with an isolated `XDG_DATA_HOME`, which is how CI checks the wrapper without opening a window.

`EDITOR_PLAYTEST_SESSION status=ok dir=<path> actions=<n> duration_s=<n>` and `EDITOR_PLAYTEST_SESSION_SMOKE status=ok` are the text markers; `scripts/smoke_editor_playtest_session.sh` runs the headless check. The wrapper stores the same privacy-safe counters as §21: no coordinates, names, or free text.

`--json [--smoke] [output-directory]` replaces the wrapper's text markers with one compact deterministic object on stdout, for tooling that consumes a session:

```json
{"actions":6,"duration_s":12.5,"files":["editor_metrics.json","editor_session.md"],"history_max":7,"last_save":{"rooms":3,"solid_voxels":128},"session":"editor","status":"ok"}
```

`files` lists the captured files that exist, relative to the session directory (a render-only run has no `godot.log`), and `last_save` is `null` when nothing was saved. The object carries no timestamp or absolute path, so repeated runs over one snapshot are byte-identical. Godot output moves to stderr and `godot.log`. Errors print one bounded `{"code":"...","message":"...","status":"error","step":"..."}` object on stdout, keep a bounded diagnostic on stderr, and keep the text exit code. Arguments are strict: duplicate flags, `--json=VALUE`, unknown flags, and a second positional exit 2.

## 25. Back to the main menu (2026-12-08)

**Menu** in the save bar (also `Ctrl+M`) asks for confirmation before leaving the editor for the main menu. Cancel keeps the volume untouched; confirm leaves without saving unless you saved first. The button and tooltip are localized and its screen-reader description stays within 160 characters.

`EDITOR_BACK status=ok checks=9 menu=1 requests=1` covers the button/dialog text, cancel being non-destructive, confirm recording exactly one request, EN/DE labels, and the a11y bound. `scripts/smoke_editor_back.sh` runs it headless.

### Repair missing thumbnails (2026-12-09)

The Library popup has a **Repair** button. It scans the local library, skips packages whose `<hash>.png` already has a valid PNG signature, and regenerates the rest from the saved package through the deterministic bridge render. It writes through `.tmp` + rename and never opens the package into the editor, so the volume, selection, stats, and undo/redo history stay untouched. A package whose preview cannot be rendered counts as failed and the scan continues.

`EDITOR_THUMBNAIL_REPAIR status=ok checks=14 repaired=2 skipped=0` covers the regenerated files, a second run that repairs nothing and leaves bytes unchanged, no volume/history mutation, and EN/DE button text. `scripts/smoke_editor_thumb_repair.sh` runs it headless with an isolated library root.

## 22a. Library deletion (2026-12-09)

The Library popup has a **Delete** button next to Repair, Refresh, and Close. It deletes the package under the highlighted row after a confirmation; Cancel leaves both the package and the volume untouched. Deletion removes only the resolved `.tsbp` file, so shard directories and unrelated files survive, and a repeated delete reports `removed=false` instead of failing. The popup count refreshes immediately.

`EDITOR_LIBRARY_DELETE status=ok checks=17 deleted=1 cancel=1` covers the confirmation cancel/accept paths, shard survival, repeat deletion, unchanged volume/history, EN/DE button text, and a11y bounds (`scripts/smoke_editor_library_delete.sh`).

## 22c. Dependency warnings (2026-12-10)

A package that declares mod or resource-pack dependencies is listed but marked
`[deps]`, and selecting it does **not** load it: the popup status names the
declared ids (mods first, `pack:` for resource packs) and says it cannot be
placed yet, leaving the current volume and history untouched. Plain packages
load exactly as before. This is a display/guard only — the editor never
resolves or activates a dependency, and the placement path still hides those
packages. `EDITOR_LIBRARY_DEPS status=ok checks=13 rows=2 blocked=1 loaded=1`
(`scripts/smoke_editor_library_deps.sh`).

## 22b. Multi-package delete (2026-12-10)

The editor library popup deletes more than one package at a time. Shift+click or
Shift+Up/Down marks a run, **Ctrl+A** marks every visible row, and the delete
button shows the count (`Delete (3)`); a single row keeps the plain **Delete**
label and the old behaviour. The confirmation names the count with Cancel
focused, deleting stops on the first bridge error and reports how many were
removed, marks are pruned to surviving rows, and Esc clears the marks first and
closes the popup second. The read-only browser is unchanged.
`EDITOR_LIBRARY_BULK status=ok checks=20 deleted=2 kept=1 cancel=1`
(`scripts/smoke_editor_library_bulk.sh`).

## 22d. Export a library package (2026-12-12)

The editor library popup has an **Export** button. It copies the highlighted
package (or the first visible row when nothing is highlighted) into
`user://exports`, or the directory passed as `--export-dir <absolute path>`.
The file is named from the package name with path separators, `..`, and the
usual reserved characters replaced; the matching `<hash>.png` thumbnail is
copied beside it when present. Writes go through `.tmp` + rename, and the
library, editor volume, and undo history are never touched.

Exporting a name that already exists opens a replace confirmation: Cancel
keeps the old file byte-for-byte, Replace overwrites it. Failures (no
selection, a missing package, an unwritable directory) are status-line
messages, not crashes.

`EDITOR_LIBRARY_EXPORT status=ok checks=16 exported=1 replace=1 cancel=1`
covers the button and a11y label, a byte-identical copy plus thumbnail,
the replace prompt, Cancel keeping the old bytes, Replace writing the same
content, an unwritable target, no volume/history mutation, and EN/DE.
`scripts/smoke_editor_library_export.sh` runs it headless.

Only the package and its thumbnail are exported. World references, mod
dependencies, and resource packs are not bundled.

## 22e. Copy a library hash (2026-12-20)

The editor library popup action row has a focusable **Copy hash** button between
Repair and Export. It is visible only while the popup is open and enabled only
while a highlighted package row has a non-empty full content hash; on an empty
library or a missing/closed selection it is disabled and focus falls back to a
valid popup control. Activating it by click, focused `Enter`/`Space`/`A`, or
gamepad A copies the exact full hash (for example `blake3:…`) as the clipboard
text, with no package name, path, or extra prose. `Ctrl+C` copies the highlighted
hash while the popup is open and keeps copying the voxel selection outside it.
Left/Right walk the action row and the existing Up/Down row highlight, A load,
B/Esc close, Shift+Up/Down marks, Ctrl+A mark-all, and repair/export/delete/
refresh/close behavior stay unchanged.

The clipboard seam matches the standalone browser: a real
`DisplayServer.clipboard_set` write is attempted only when the display is not
headless and advertises the clipboard feature. Headless or clipboard-less runs
record the exact copied hash for tests and assistive technology and show the
localized "Clipboard unavailable; hash recorded." status instead of claiming a
write. The popup status line is a bounded polite live region; EN/DE labels and
pseudo-expanded a11y names/descriptions stay within 120/240/160 bounds. Copying
never writes the library, packages, thumbnails, volume, selection, undo/redo
history, or editor config.

`EDITOR_LIBRARY_COPY_HASH status=ok checks=78 copy=1 hash=1 empty=1 focus=1 pad=1 i18n=1 readonly=1`
covers empty/closed/disabled states and focus fallback, exact full-hash click
and focused Enter/Space/A/Ctrl+C copy for the highlighted row, headless
recording with honest status, gamepad A and action-row ring traversal,
preserved row pad behavior, EN/DE labels and pseudo a11y bounds, and unchanged
library/thumbnail/config/volume/history checksums. `scripts/smoke_editor_library_copy_hash.sh`
runs it headless twice under isolated data/library roots and requires identical
markers; it prints `EDITOR_LIBRARY_COPY_HASH_SMOKE OK ...`.


## 26. Right-to-left shell mirroring (2026-12-29)

The editor 2D shell follows the shared locale direction resolver through
`UiDirection`. On every locale change (`L` or programmatic), `_apply_direction()`
sets the full-rect `_ui_root` direction and mirrors the palette, snap row,
language/help/status/stats readouts, room and history panels, blueprint and
metadata bars, library popup, help/onboarding/objectives modal roots, and every
dialog window (`ConfirmationDialog`, `FileDialog`, snap `OptionButton` popup).
Anchored panels move to the opposite edge and HBox/Grid rows reverse. The
blueprint name/author/tags fields keep explicit LTR layout/text direction, and
the coordinate/stats readouts keep LTR text direction so numbers and tokens
stay readable.

The 3D volume, build grid, camera, selection/room overlays, and mirror-plane
tool semantics are untouched; direction changes add no undo entry, save write,
or volume mutation. EN/DE layouts, focus order, keyboard/pad behavior, and a11y
names/descriptions are preserved; editor string tables remain EN/DE only and a
future RTL editor locale uses the shared resolver.

Headless contract: `scripts/smoke_rtl_editor.sh` runs the pseudo-RTL gate and
`godot/rtl_editor_smoke.gd` at 1920×1080 under an isolated data directory. It
prints `RTL_EDITOR status=ok checks=<n> root=1 mirror=1 modals=1 state=1 pad=1
layout=1 switch=1 readonly=1 i18n=1` and `RTL_EDITOR_SMOKE OK`, covering exact
EN baseline rects, mirrored shell/library/modal/dialog controls, preserved
grid/tool/camera state, keyboard/pad focus acceptance, pseudo-RTL bidi text at
100% and 150% scale, EN/DE parity and restore, a11y bounds, and no mutation.
