---
title: Editor Roadmap
project: Townsmith
status: active
updated: 2026-12-06
tags: [editor, roadmap, phase-7]
---

# 99 — Blueprint Editor Roadmap

> [!summary]
> The blueprint editor is now a working authoring tool: fly camera, materials and props, shaped brushes, doors, selection copy/paste, line/box/mirror, grid/ruler, help overlay, room/structure overlays, chunk-local remesh, undo/redo, and save/load. This note inventories what shipped, records the exact verification markers, and ranks the remaining work. It is not an ADR; it does not change D-026 or D-038.

## 1. Shipped inventory

| Area | State |
|---|---|
| Camera | 2 m/s fly speed (Shift 3×), captured-mouse look, Space/Ctrl height |
| Materials | Timber, stone, roof, glass, door on 1–5; bed/stove/toilet/desk on 6–9 |
| Brushes | `1×1×1`, `1×2×1 (door)`, `2×1×1`, plus line (128-cell cap) and box (32³ cap) on `X` |
| Doors | Door brush creates a `DoorSpec`; `E` toggles open/closed with an atomic blocked check |
| Selection | `V` box select, `Ctrl+C` / `Ctrl+X` / `Ctrl+V`, 32³ cap, air-only paste |
| Mirror | `M` mirrors X, `Shift+M` mirrors Z; mirrored cells join the same undo batch |
| Grid | `G` toggles a 160×160 m drafting sheet, 1 m cells, 8 m majors, 42 ruler labels |
| Help | `?` or `F12` opens the in-editor controls overlay |
| Overlays | Room (`R`), structure (`H`), room cycling (`[` / `]`) |
| History | Undo/redo 500 steps; shapes and selection are one batch each |
| Remesh | Only the edited chunk plus a boundary neighbour; 75-chunk full rebuild on load/accept |
| Surface | Triplanar procedural grain/mortar over per-material vertex colours |
| Save/load | F5/F9, three slots, package metadata model (no editor form yet) |

## 2. Verification markers

| Marker | Covers |
|---|---|
| `EDITOR_SMOKE solid=257 quads=14 surfaces=1 status=ok` | Base editor scene and mesh |
| `BLUEPRINT_SMOKE solid=257 props=1 hash=blake3:5c73f3532f7e6608ee61308baf86d66244b9172002e1eb5628a158ca3ac9d098 status=ok` | Blueprint roundtrip |
| `EDITOR_SELECTION status=ok checks=13 copy=1 cut=1 paste=1` | Selection copy/cut/paste |
| `EDITOR_SHAPES status=ok checks=16 line=1 box=1 mirror=1` | Line, box, mirror |
| `EDITOR_CHUNK_MESH status=ok checks=7 dirty=1 neighbour=2 chunks=1` | Chunk-local remesh |
| `EDITOR_SURFACE status=ok checks=8 shader=ok` | Procedural surface |
| `EDITOR_GRID status=ok checks=15 visible=1 lines=644 labels=42` | Grid and ruler |
| `EDITOR_HELP status=ok checks=8 rows=18` | In-editor help |
| `EDITOR_DOOR status=ok checks=8 open=1 closed=1 blocked=1` | Door place/toggle |
| `BLUEPRINT_EDITOR_A11Y status=ok checks=57` | Screen-reader contract |
| `BLUEPRINT_EDITOR_GAMEPAD status=ok checks=20` | Gamepad navigation |
| `VOXEL_EDITOR_SMOKE status=ok revision=2 code=ok undone=1` | Placed-blueprint voxel panel |
| `VOXEL_EDITOR_A11Y status=ok checks=24` | Voxel panel a11y |

## 3. Honest gaps

1. **Textures.** Surfaces use procedural grain/mortar, not an authored texture atlas. A real atlas needs mesher UVs, a palette, and a material pass.
2. **Door history.** Undo removes the door entity; redo restores the voxels but not the `DoorSpec`. The editor prunes stale doors rather than resurrecting them.
3. **Metadata UI.** The package model accepts name/author/tags, but the editor has no form and saving does not pass metadata through.
4. **Library.** No thumbnail capture, no save-to-library dialog, no library browser inside the editor.
5. **History panel.** Undo/redo is keyboard-only; no visible stack or named actions.
6. **Palette labels.** Chips are being labelled with names/tooltips; until that lands the palette is colour + number only.
7. **First-run guidance.** New authors get the help overlay but no short guided card.
8. **M0 Save As.** In-game pause menu still saves to the session slot only.
9. **A11y coverage.** Grid/palette/readout are newer than the 57-check contract; they need their own assertions.
10. **Width.** The editor volume is 160×96×160 cells; larger blueprints need a different storage strategy.

## 4. Prioritized next ten

| Rank | Slice | Size | Facing | Depends on |
|---|---|---|---|---|
| 1 | Palette chips with names/tooltips + stats readout | S | Authoring | — |
| 2 | Metadata form (name/author/tags) bound to save | S | Authoring | Metadata model |
| 3 | Save-to-library + thumbnail capture | M | Authoring | Metadata form |
| 4 | Library browser in the editor | M | Authoring | Save-to-library |
| 5 | Undo/redo history panel | M | Authoring | — |
| 6 | Door redo entity restoration | S | Authoring | Door model |
| 7 | Texture atlas pass | L | Visual | Mesher UVs, palette |
| 8 | First-run editor card | S | Player | — |
| 9 | M0 pause Save As | S | Player | Slot model |
| 10 | Editor a11y pass for grid/palette/stats | S | Accessibility | 1 |

## 5. Non-goals for editor v1

No scripting in the editor, no multiplayer co-authoring, no terrain editing, no automatic room solving beyond the existing overlay, no asset import pipeline, no Workshop upload.

## 6. Related

- [[98 - Blueprint Editor Guide]] — controls, materials, limits, troubleshooting.
- [[94 - Vertical Slice M0]] §30–§35 — remesh, doors, surface, help.
- [[79 - Voxel Edit Sync]] — placed-blueprint edit model and bridge calls.
- D-026 in [[10 - Decisions]] — authoring direction.
