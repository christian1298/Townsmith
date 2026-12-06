---
title: Blueprint Editor Guide
project: Townsmith
status: active
updated: 2026-12-06
tags: [editor, player-guide]
---

# 98 — Blueprint Editor Guide

> [!summary]
> The blueprint editor is the in-engine voxel workshop: build a small structure, save it as a `.tsbp` package, and place it in the world. This guide lists only controls verified in `godot/editor.gd` and `godot/editor_camera.gd`.

## 1. What it is

The editor is a capped sandbox volume (160 × 96 × 160 voxels at 10 cm, split into 32³ chunks) on a neutral pad. It is an authoring tool, not the live city; placed world buildings do not change when a blueprint is edited.

Open it from the main menu (**Blueprint Editor**) or the world Architect flow.

## 2. Controls

Movement uses a fly camera; the volume is only 16 m across, so the default speed is deliberately slow.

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
| Room overlay | `R` |
| Cycle structure | `H` |
| Previous / next room | `[` / `]` |
| Locale | `L` (EN/DE) |
| Close dialog / release mouse | `Esc` |

Gamepad: the palette takes `D-pad`/left stick, `A` selects, `B` cancels, and `X` cycles brushes once the pad focus is on the palette. Movement, look, and placing still need mouse and keyboard in this slice.

## 3. Materials

| Id | Key | Meaning |
|---|---|---|
| 1 | `1` | timber |
| 2 | `2` | stone |
| 3 | `3` | roof |
| 4 | `4` | glass |
| 5 | `5` | door |

The mesher writes per-material vertex colours; the editor renders them through a procedural surface shader that adds mortar/grain detail. This is **not** an authored texture atlas yet.

## 4. Brushes

- `1×1×1` — single voxel.
- `1×2×1 (door)` — two voxels tall, for a door opening.
- `2×1×1` — two voxels wide.

A brush placement validates every covered cell and applies atomically; removal clears every solid cell the brush covers. Each brush action is one undo batch.

> [!note]
> The door brush creates a two-voxel shape. It is not yet an open/close door entity in the editor; the `core_voxel::door` model exists but the interaction is a separate slice.

## 5. Saving and remeshing

- `F5` saves the current volume as a `.tsbp` package; `F9` loads one.
- Editing remeshes only the touched 32³ chunk, plus the neighbour chunk when the edit sits on a chunk boundary (0 or 31). Load, undo, redo, and accept still rebuild all 75 chunks.
- The editor does not autosave. The world scene has its own slot autosave.

## 6. Current limits

- Surface detail is procedural; there is no texture atlas or per-material authored texture.
- Doors are a brush shape, not a functional entity.
- No line, box-fill, mirror, or copy/paste tools yet.
- No blueprint metadata form, thumbnail, or save-to-library browser from inside the editor; save/load uses the dialogs.
- Undo history is a stack (max 500 batches), not a visible timeline panel.

## 7. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Camera feels too fast | The editor default is 2 m/s. Do not hold `Shift` unless you want 3×. |
| Blocks all look the same | Materials are per-material flat colours plus procedural detail; select a different material with `1`–`5`. |
| A block will not place | The brush crosses the volume boundary or a prop occupies the cell. |
| The door brush is unavailable | Press `X`; the status line names the active brush. |
| Edits feel heavy on load | Load/undo/redo rebuild all chunks; ordinary edits only rebuild the touched chunk. |

EAD
## 8. Blueprint metadata (2026-12-06)

The package manifest now accepts an optional `metadata` object, ready for an editor form:

```json
"metadata": { "name": "Timber Hall", "author": "Ada", "tags": ["wood", "timber"] }
```

- Limits: name/author ≤ 64 characters, ≤ 8 tags, each tag ≤ 24 characters; tags are trimmed and lowercased; duplicates are rejected; control characters are rejected.
- Byte compatibility: absent or empty metadata is omitted, so packages written before this feature stay byte-identical. Non-empty metadata is part of the canonical manifest and therefore the content hash.
- Loading rejects non-canonical metadata (untrimmed/uppercase/duplicate tags) with `blueprint.metadata_invalid` rather than rewriting it.
- No editor UI yet: the editor form, thumbnail, and save-to-library metadata are the next slices.

## 9. In-editor help

Press `?` (Shift+/) or `F12` to open the controls overlay; `Esc` closes it. It groups the verified Move / Build / Selection / System keys and is read-only: it does not pause the simulation or change the volume.

`EDITOR_HELP status=ok checks=8 rows=18` is the headless contract (`scripts/smoke_editor_help.sh`). The overlay is localized EN/DE and every row has a bounded screen-reader name/description.
