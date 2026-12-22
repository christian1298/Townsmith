extends RefCounted

const LanguagePacks = preload("res://language_packs.gd")

## Slice-local editor string table and runtime lookup.
##
## Every user-facing editor string lives here under the `base.editor.` key
## namespace. The plan in `docs/16 - Localization.md` compiles JSON/CSV tables
## into a runtime format; this file is the single-table slice stand-in so the
## editor never hard-codes visible text. Node names, smoke markers, file paths,
## and internal ids stay English and are never passed through here.
##
## Lookup rules:
## - `t(key)` resolves against the active locale only.
## - A missing key returns `!key!`, a visible marker the locale smoke asserts
##   never reaches a rendered control.
## - Placeholders are `{0}`, `{1}`, ... for array parameters, or `{name}` for
##   a dictionary. Parameters are substituted verbatim; leftover placeholders
##   stay visible instead of failing silently.
##
## See `docs/38 - Editor Localization.md`.

const DEFAULT_LOCALE := "en"
const SUPPORTED_LOCALES := ["en", "de"]

const TABLES := {
	"en": {
		# Window and HUD.
		"base.editor.window.title": "Townsmith — Voxel Editor",
		"base.editor.hud.language": "Language: {0}  (L switches)",
		"base.editor.language.en": "English",
		"base.editor.language.de": "German",

		# Status line.
		"base.editor.status.capture_mouse": "Esc releases the mouse",
		"base.editor.status.click_to_capture": "Click to capture the mouse",
		"base.editor.status.language": "Language: {0}",
		"base.editor.status.no_voxel_in_reach": "No voxel in reach",
		"base.editor.status.pad_not_editable": "The pad is not editable; place a voxel first",
		"base.editor.status.remove_rejected": "Remove rejected at {0}",
		"base.editor.status.removed": "Removed {0} at {1}",
		"base.editor.status.no_surface_in_reach": "No surface in reach",
		"base.editor.status.no_empty_cell": "No empty cell against the hit face",
		"base.editor.status.outside_volume": "Placement outside the volume",
		"base.editor.status.cell_occupied": "Placement cell is occupied",
		"base.editor.status.place_rejected": "Place rejected at {0}",
		"base.editor.status.door_placed": "Door placed at {0}",
		"base.editor.status.door_opened": "Door opened",
		"base.editor.status.door_closed": "Door closed",
		"base.editor.status.door_blocked": "The door swing is blocked",
		"base.editor.status.door_hinge": "Door hinge: {0}",
		"base.editor.status.door_axis": "Door axis: {0}",
		"base.editor.door.hinge.left": "left",
		"base.editor.door.hinge.right": "right",
		"base.editor.door.axis.auto": "auto (camera)",
		"base.editor.door.axis.x": "x",
		"base.editor.door.axis.z": "z",
		"base.editor.palette.door_config": "door: hinge {0} · axis {1}",
		"base.editor.status.placed": "Placed {0} at {1}",
		"base.editor.status.no_prop_cell": "No empty cell for a prop",
		"base.editor.status.prop_place_rejected": "Prop placement rejected at {0}",
		"base.editor.status.prop_placed": "Placed {0} at {1}",
		"base.editor.status.no_prop_cell_in_reach": "No prop cell in reach",
		"base.editor.status.no_prop_at": "No prop at {0}",
		"base.editor.status.prop_removed": "Removed prop at {0}",
		"base.editor.status.nothing_to_undo": "Nothing to undo",
		"base.editor.status.undo_failed": "Undo failed at {0}",
		"base.editor.status.undo": "Undo",
		"base.editor.status.nothing_to_redo": "Nothing to redo",
		"base.editor.status.redo_failed": "Redo failed at {0}",
		"base.editor.status.redo": "Redo",
		"base.editor.status.structure_failed": "Structure change failed: {0}",
		"base.editor.status.room_view_off": "Room view off",
		"base.editor.status.room_overlay_failed": "Room overlay failed: {0}",
		"base.editor.status.room_view_summary": "Room view: {0} room(s), capacity {1}, jobs {2}  ([ ] select, R hide)",
		"base.editor.status.room_view_off_hint": "Room view is off (R)",
		"base.editor.status.no_rooms": "No rooms to select",
		"base.editor.status.room_selected": "Selected {0} · {1}  ([ ] cycle, R hide)",
		"base.editor.status.material_selected": "Material {0}: {1}",
		"base.editor.status.prop_selected": "Prop: {0}  (right click place, left click remove)",
		"base.editor.status.blueprint_name_empty": "Blueprint name is empty",
		"base.editor.status.save_failed": "Save failed: {0}",
		"base.editor.status.metadata_invalid": "Metadata rejected: {0}",
		"base.editor.status.saved": "Saved {0}  hash={1}",
		"base.editor.status.load_failed": "Load failed: {0}",
		"base.editor.status.loaded": "Loaded {0}  hash={1}",
		"base.editor.status.new_blueprint": "New blueprint",
		"base.editor.status.new_failed": "Could not clear the volume",
		"base.editor.status.grid_on": "Build grid on: 1 m lines, 8 m majors, ruler 0-160 m  (G hides)",
		"base.editor.status.grid_off": "Build grid off",

		# Build grid and dimension ruler.
		"base.editor.grid.readout": "x {0}  y {1}  z {2}  ·  {3} m",
		"base.editor.grid.readout_none": "no cell in reach",
		"base.editor.snap.toggle": "Snap",
		"base.editor.snap.tooltip": "Quantize the placement cursor to the grid (Shift+G).",
		"base.editor.snap.a11y": "Grid snap",
		"base.editor.snap.a11y_hint": "Toggles cursor snapping. Shift+G toggles it. The step list sets the spacing.",
		"base.editor.snap.step_tooltip": "Snap spacing for the placement cursor.",
		"base.editor.snap.step_a11y": "Snap step",

		# Selection.
		"base.editor.status.selection_on": "Selection mode: right click corner A, then B  (V exits)",
		"base.editor.status.selection_off": "Selection mode off",
		"base.editor.status.selection_cleared": "Selection cleared",
		"base.editor.status.selection_a": "Selection corner A {0} — right click corner B",
		"base.editor.status.selection_b": "Selection {0} x {1} x {2} cells — Ctrl+C copy, Ctrl+X cut, Ctrl+V paste",
		"base.editor.status.selection_required": "No selection: right click two corners first",
		"base.editor.status.selection_empty": "The selection has no solid cells",
		"base.editor.status.selection_copied": "Copied {0} cells",
		"base.editor.status.selection_cut": "Cut {0} cells",
		"base.editor.status.selection_cut_failed": "Cut failed",
		"base.editor.status.selection_clipboard_empty": "Clipboard is empty: copy or cut a selection first",
		"base.editor.status.selection_no_cell": "No paste cell under the crosshair",
		"base.editor.status.selection_paste_blocked": "Paste blocked: no free cells at the target",
		"base.editor.status.selection_pasted": "Pasted {0} cells ({1} skipped)",

		# Line, box, and mirror.
		"base.editor.shape.name.single": "1x1x1",
		"base.editor.shape.name.door": "1x2x1 (door)",
		"base.editor.shape.name.wide": "2x1x1",
		"base.editor.shape.name.line": "line",
		"base.editor.shape.name.box": "box",
		"base.editor.mirror.off": "mirror off",
		"base.editor.mirror.x": "mirror X",
		"base.editor.mirror.z": "mirror Z",
		"base.editor.mirror.xz": "mirror X+Z",
		"base.editor.status.shape_selected": "Shape: {0}  {1}  (X cycles, M mirror X, Shift+M mirror Z)",
		"base.editor.status.shape_mirror": "Shape: {0}  {1}  (M mirror X, Shift+M mirror Z)",
		"base.editor.status.line_a": "Line start {0} — click, Enter, or right click the end  (Esc cancels)  ·  {1}  ·  {2}",
		"base.editor.status.line_done": "Line: {0} cells  ·  {1}  ·  {2}",
		"base.editor.status.line_too_long": "Line is {0} cells; the cap is {1} — click closer",
		"base.editor.status.box_a": "Box corner A {0} — right click corner B  (Esc cancels)  ·  {1}  ·  {2}",
		"base.editor.status.box_done": "Box {0} x {1} x {2} = {3} cells  ·  {4}  ·  {5}",
		"base.editor.status.shape_cancelled": "Shape cancelled  ·  {0}  ·  {1}",
		"base.editor.status.shape_rejected": "Shape write rejected",
		"base.editor.status.shape_no_cell": "No shape cell under the crosshair",

		# Palette labels and content names.
		"base.editor.palette.materials": "Materials  (keys 1-5)",
		"base.editor.palette.material_row": "{0} {1}  {2}",
		"base.editor.palette.structure": "H  structure: {0} ({1}/{2} stories)",
		"base.editor.palette.structure_invalid": " — {0}",
		"base.editor.palette.props": "Props  (keys 6-9)",
		"base.editor.palette.prop_row": "{0} {1}  {2}",
		"base.editor.palette.chip": "{0}  {1}",

		# Recently used material chips (docs/98 §27).
		"base.editor.recent.title": "Recent materials",
		"base.editor.recent.empty": "No recent materials yet (pick one with 1–5)",
		"base.editor.recent.chip_a11y": "Recent material: {0}",
		"base.editor.recent.clear": "Clear recent",
		"base.editor.recent.clear_tooltip": "Clear the recent materials list for this profile",
		"base.editor.recent.clear_title": "Clear recent materials?",
		"base.editor.recent.clear_body": "Clear the recent materials list? This cannot be undone.",
		"base.editor.recent.clear_confirm": "Clear",
		"base.editor.recent.cleared": "Recent materials cleared.",
		"base.editor.recent.clear_failed": "Could not clear recent materials",

		"base.editor.material.timber": "timber",
		"base.editor.material.stone": "stone",
		"base.editor.material.roof": "roof",
		"base.editor.material.glass": "glass",
		"base.editor.material.door": "door",
		"base.editor.prop.bed": "bed",
		"base.editor.prop.stove": "stove",
		"base.editor.prop.toilet": "toilet",
		"base.editor.prop.desk": "desk",
		# One-line palette chip tooltips (docs/98 §13).
		"base.editor.material.timber.desc": "Structural timber for walls and frames",
		"base.editor.material.stone.desc": "Load-bearing masonry for solid walls",
		"base.editor.material.roof.desc": "Roof covering that sheds rain",
		"base.editor.material.glass.desc": "Glazing that brings daylight inside",
		"base.editor.material.door.desc": "A doorway you can open and close",
		"base.editor.prop.bed.desc": "A bed; a bedroom needs one",
		"base.editor.prop.stove.desc": "A stove for cooking in the kitchen",
		"base.editor.prop.toilet.desc": "A toilet for the bathroom",
		"base.editor.prop.desk.desc": "A desk for an office job",

		# Stats overlay.
		"base.editor.stats.solid_quads": "solid={0}  quads={1}  mesh={2} ms",
		"base.editor.stats.chunks_volume": "chunks={0}  volume={1} x {2} x {3} m",
		"base.editor.stats.cost": "cost={0}",
		"base.editor.stats.solid_quads_rooms": "solid={0}  quads={1}  rooms={2}",
		"base.editor.stats.footprint_cost": "footprint={0} m²  cost={1}",
		"base.editor.stats.chunks_mesh": "chunks={0}/{1}  mesh={2} ms",
		"base.editor.stats.build": "build={0} ms  builds={1}",
		"base.editor.stats.remesh_pending": "remesh pending...",
		"base.editor.stats.warning": "warning: {0}",
		"base.editor.stats.warn_no_rooms": "no enclosed room detected",
		"base.editor.stats.warn_structure": "structure: {0}",

		# Help / controls.
		"base.editor.help.move": "WASD move   Space/Ctrl up/down   Shift boost   Esc release mouse",
		"base.editor.help.edit": "Left click remove   Right click place   Keys 1-5 choose material",
		"base.editor.help.tools": "R room view   H structure   [ ] select room   L language   Ctrl+Z undo   Ctrl+Y redo   F5 save   F9 load",
		"base.editor.help.selection": "V selection   right click A/B   Ctrl+C copy   Ctrl+X cut   Ctrl+V paste   Esc clear",

		# In-editor controls reference (the `?` / F12 overlay).
		"base.editor.controls.title": "Editor controls",
		"base.editor.controls.group.move": "Move",
		"base.editor.controls.group.build": "Build",
		"base.editor.controls.group.selection": "Selection",
		"base.editor.controls.group.system": "System",
		"base.editor.controls.row.move": "Walk forward, left, back, right",
		"base.editor.controls.row.elevate": "Fly up / down",
		"base.editor.controls.row.boost": "Hold to move 3x faster",
		"base.editor.controls.row.look": "Look around (left click captures, Esc releases)",
		"base.editor.controls.row.place": "Place the selected voxel or prop",
		"base.editor.controls.row.remove": "Remove the voxel or prop under the crosshair",
		"base.editor.controls.row.materials": "Materials: timber, stone, roof, glass, door",
		"base.editor.controls.row.props": "Props: bed, stove, toilet, desk",
		"base.editor.controls.row.brush": "Cycle brush 1x1x1, 1x2x1 door, 2x1x1",
		"base.editor.controls.row.door": "Open or close the door under the crosshair",
		"base.editor.controls.row.door_config": "Door hinge / axis: Y toggles hinge, Shift+Y cycles axis",
		"base.editor.controls.row.undo": "Undo / redo the last edit",
		"base.editor.controls.row.rooms": "Toggle the room overlay",
		"base.editor.controls.row.room_cycle": "Previous / next room",
		"base.editor.controls.row.structure": "Cycle the structural system",
		"base.editor.controls.row.save_load": "Save / load a .tsbp blueprint",
		"base.editor.controls.row.language": "Switch language EN/DE",
		"base.editor.controls.row.release_mouse": "Release the captured mouse",
		"base.editor.controls.row.help": "Open or close this help",
		"base.editor.controls.hint": "Tab: focus · Up/Down: scroll · / or Ctrl+F: filter · Esc: clear/close",
		"base.editor.controls.filter.label": "Filter",
		"base.editor.controls.filter.placeholder": "Action, key, or group",
		"base.editor.controls.filter.a11y_name": "Filter shortcuts",
		"base.editor.controls.filter.a11y_desc": "Type to filter shortcuts by action, key, or group.",
		"base.editor.controls.filter.clear": "Clear filter",
		"base.editor.controls.filter.clear_desc": "Clear the filter and show every shortcut.",
		"base.editor.controls.filter.showing": "Showing {shown} of {total} shortcuts",
		"base.editor.controls.filter.empty": "No shortcuts match. Clear the filter to show all.",
		"base.editor.controls.filter.announce": "Showing {shown} of {total} shortcuts.",
		"base.editor.controls.filter.announce_empty": "No shortcuts match. Showing 0 of {total} shortcuts.",
		"base.editor.controls.filter.announce_all": "Showing all {total} shortcuts.",
		"base.editor.controls.filter.a11y_live": "Shortcut filter announcements",
		"base.editor.controls.a11y.title": "Editor controls",
		"base.editor.controls.a11y.group": "Control group",
		"base.editor.controls.a11y.keys": "Keys: {keys}",
		"base.editor.controls.a11y.hint": "Type to filter. Arrows or Page Up/Down scroll. Esc clears the filter or closes.",

		# First-run onboarding card (docs/98 §15).
		"base.editor.onboarding.title": "Welcome to the blueprint editor",
		"base.editor.onboarding.intro": "Build a structure, save it as a .tsbp, and place it in the world.",
		"base.editor.onboarding.row.move": "Walk and fly",
		"base.editor.onboarding.row.palette": "Pick a material or prop",
		"base.editor.onboarding.row.place_remove": "Place or remove",
		"base.editor.onboarding.row.save_load": "Save or load a blueprint",
		"base.editor.onboarding.row.undo": "Undo or redo",
		"base.editor.onboarding.row.help": "Open the full control list",
		"base.editor.onboarding.primary": "Start building",
		"base.editor.onboarding.controls": "Open controls",
		"base.editor.onboarding.a11y.title": "Welcome to the blueprint editor",
		"base.editor.onboarding.a11y.intro": "Build a structure, save it as a blueprint, and place it in the world.",
		"base.editor.onboarding.a11y.choice": "Choose Start building or Open controls.",
		"base.editor.onboarding.a11y.row": "Keys: {keys}",
		"base.editor.onboarding.a11y.primary": "Close this card and start building",
		"base.editor.onboarding.a11y.controls": "Close this card and open the full controls list",

		# First-run objective card (docs/98).
		"base.editor.objectives.title": "First steps",
		"base.editor.objectives.intro": "Three steps to a living town.",
		"base.editor.objectives.row.place": "Place a blueprint",
		"base.editor.objectives.row.build": "Build it",
		"base.editor.objectives.row.move_in": "Move a resident in",
		"base.editor.objectives.progress": "{done} of {total} done",
		"base.editor.objectives.done": "Done",
		"base.editor.objectives.pending": "Not done",
		"base.editor.objectives.dismiss": "Dismiss",
		"base.editor.objectives.show": "Show objectives",
		"base.editor.objectives.minimize": "Minimise",
		"base.editor.objectives.expand": "Expand",
		"base.editor.objectives.reset": "Reset objectives",
		"base.editor.objectives.reset.title": "Reset objectives?",
		"base.editor.objectives.reset.body": "Completed steps will be cleared and the first-steps card will show again.",
		"base.editor.objectives.reset.confirm": "Reset",
		"base.editor.objectives.reset.cancel": "Cancel",
		"base.editor.objectives.a11y.title": "First steps objectives",
		"base.editor.objectives.a11y.intro": "A three-step checklist: place a blueprint, build it, and move a resident in.",
		"base.editor.objectives.a11y.list": "Objectives checklist",
		"base.editor.objectives.a11y.row": "Step {index} of {total}: {title}. {state}.",
		"base.editor.objectives.a11y.dismiss": "Close the objectives card",
		"base.editor.objectives.a11y.minimize": "Collapse the checklist",
		"base.editor.objectives.a11y.expand": "Show the checklist",
		"base.editor.objectives.a11y.show": "Close the controls and show the first steps objectives",
		"base.editor.objectives.a11y.reset": "Clear completed objective steps and show the card again",

		# Objective card Copy / Export TSV (docs/86).
		"base.editor.objectives.copy": "Copy",
		"base.editor.objectives.export": "Export TSV",
		"base.editor.objectives.copied": "Copied {rows} objective rows.",
		"base.editor.objectives.copy_empty": "No objective data to copy.",
		"base.editor.objectives.copy_closed": "Objectives card closed; nothing to copy.",
		"base.editor.objectives.copy_clipboard_unavailable": "Clipboard unavailable; {rows} objective rows recorded.",
		"base.editor.objectives.export_empty": "No objective data to export.",
		"base.editor.objectives.export_closed": "Objectives card closed; nothing to export.",
		"base.editor.objectives.exported": "Exported {rows} objective rows to {file}.",
		"base.editor.objectives.export_too_large": "Objective data too large to export.",
		"base.editor.objectives.export_failed": "Export failed: {reason}.",
		"base.editor.objectives.export.summary": "{title} — {rows} objectives · {done}/{total} done",
		"base.editor.objectives.export.summary_rows": "Rows: {rows} · Missing: {missing}",
		"base.editor.objectives.export.column.order": "Order",
		"base.editor.objectives.export.column.id": "ID",
		"base.editor.objectives.export.column.title": "Title",
		"base.editor.objectives.export.column.description": "Description",
		"base.editor.objectives.export.column.state": "State",
		"base.editor.objectives.export.column.completed": "Completed",
		"base.editor.objectives.export.column.revealed": "Revealed",
		"base.editor.objectives.export.column.current": "Current",
		"base.editor.objectives.export.column.target": "Target",
		"base.editor.objectives.export.column.hint": "Hint",
		"base.editor.objectives.export.column.missing": "Missing",
		"base.editor.objectives.export.column.reason": "Reason",
		"base.editor.objectives.export.yes": "Yes",
		"base.editor.objectives.export.no": "No",
		"base.editor.objectives.export.missing.title": "Title unavailable.",
		"base.editor.objectives.export.missing.description": "Description unavailable.",
		"base.editor.objectives.export.missing.state": "State unavailable.",
		"base.editor.objectives.export.missing.hint": "Hint unavailable.",
		"base.editor.objectives.a11y.copy_desc": "Copy every objective row as TSV text.",
		"base.editor.objectives.a11y.export_desc": "Write every objective row to a TSV file.",
		"base.editor.objectives.a11y.status": "Objectives export status",

		# Blueprint bar and dialogs.
		"base.editor.blueprint.name_placeholder": "Blueprint name",
		"base.editor.blueprint.name_tooltip": "Name used for the saved .tsbp package",
		"base.editor.blueprint.default_name": "River House",
		"base.editor.blueprint.author_label": "Author",
		"base.editor.blueprint.author_placeholder": "Your name",
		"base.editor.blueprint.author_tooltip": "Author stored in the saved package metadata",
		"base.editor.blueprint.tags_label": "Tags",
		"base.editor.blueprint.tags_placeholder": "house, timber, two-story",
		"base.editor.blueprint.tags_tooltip": "Comma-separated search tags; up to 8, 24 characters each",
		"base.editor.blueprint.new": "New",
		"base.editor.blueprint.new_tooltip": "Start an empty blueprint; clears the current volume",
		"base.editor.blueprint.menu": "Menu",
		"base.editor.blueprint.menu_tooltip": "Return to the main menu (Ctrl+M)",
		"base.editor.blueprint.menu_title": "Leave the editor?",
		"base.editor.blueprint.menu_text": "Unsaved changes live only in this volume. Leave without saving?",
		"base.editor.blueprint.menu_confirm": "Leave",
		"base.editor.blueprint.new_title": "Start a new blueprint?",
		"base.editor.blueprint.new_text": "This clears the current volume and undo history.",
		"base.editor.blueprint.new_confirm": "Clear and start new",
		"base.editor.blueprint.cancel": "Cancel",
		"base.editor.blueprint.library_label": "Add to library",
		"base.editor.blueprint.library_tooltip": "Copy the saved package into the local content-addressed library",
		"base.editor.library.button": "Library",
		"base.editor.library.button_tooltip": "Load a blueprint from the local library",
		"base.editor.library.title": "Blueprint library",
		"base.editor.library.repair": "Repair",
		"base.editor.library.repair_done": "Thumbnails repaired: {0}, ready: {1}",
		"base.editor.library.delete": "Delete",
		"base.editor.library.delete_tooltip": "Delete the selected package(s). Shift+Up/Down or Ctrl+A selects more",
		"base.editor.library.delete_count": "Delete ({0})",
		"base.editor.library.delete_title": "Delete package?",
		"base.editor.library.delete_title_count": "Delete {0} packages?",
		"base.editor.library.delete_body": "Delete package {0}? This cannot be undone.",
		"base.editor.library.delete_body_count": "Delete {0} packages? This cannot be undone.",
		"base.editor.library.delete_confirm": "Delete",
		"base.editor.library.cancel": "Cancel",
		"base.editor.library.deleted": "Deleted {0}; {1} package(s) remain.",
		"base.editor.library.deleted_bulk": "Deleted {0} packages; {1} remain.",
		"base.editor.library.delete_partial": "Deleted {0} of {1}; stopped at {2}: {3}",
		"base.editor.library.delete_missing": "Package {0} was already missing; {1} remain.",
		"base.editor.library.delete_failed": "Could not delete {0}: {1}",
		"base.editor.library.export": "Export",
		"base.editor.library.export_tooltip": "Copy the selected package into the export folder",
		"base.editor.library.export_a11y": "Export the selected blueprint package.",
		"base.editor.library.export_none": "Select a package to export.",
		"base.editor.library.export_missing": "Package {0} is not in the library.",
		"base.editor.library.export_failed": "Could not export {0}.",
		"base.editor.library.export_ok": "Exported {0}.",
		"base.editor.library.export_canceled": "Export canceled.",
		"base.editor.library.export_replace_title": "Replace package?",
		"base.editor.library.export_replace_body": "A file named {0} already exists. Replace it?",
		"base.editor.library.export_replace": "Replace",
		"base.editor.library.refresh": "Refresh",
		"base.editor.library.close": "Close",
		"base.editor.library.empty": "The library is empty. Save a blueprint with Add to library.",
		"base.editor.library.count": "{0} package(s) · showing {1}",
		"base.editor.library.row": "{0} · {1} · {2} B",
		"base.editor.library.row_name": "Load {0}",
		"base.editor.library.deps_suffix": "[deps]",
		"base.editor.library.deps_blocked": "Cannot place yet: unresolved {deps}",
		"base.editor.library.deps_blocked_deferred": "Cannot place yet: declared dependencies are present, but activation is deferred",
		"base.editor.library.deps_a11y": "Unresolved dependencies; not placeable.",
		"base.editor.library.error": "Library unavailable: {0}",
		"base.editor.library.missing": "not in the library",
		"base.editor.library.load_failed": "Could not load {0}: {1}",
		"base.editor.library.copy_hash": "Copy hash",
		"base.editor.library.copy_hash_tooltip": "Copy the highlighted package's full content hash",
		"base.editor.library.copy_hash_a11y": "Copy the highlighted package's full content hash. Read-only.",
		"base.editor.library.copy_hash_copied": "Hash copied.",
		"base.editor.library.copy_hash_recorded": "Clipboard unavailable; hash recorded.",
		"base.editor.library.copy_hash_empty": "No package hash to copy.",
		"base.editor.library.copy_hash_none": "Select a package first.",
		"base.editor.library.status_a11y": "Library status",
		"base.editor.status.saved_library": "Saved {0} · library {1} · {2} packages",
		"base.editor.status.library_failed": "Saved locally; library failed: {0}",
		"base.editor.blueprint.save": "Save",
		"base.editor.blueprint.save_tooltip": "Save the current volume (F5)",
		"base.editor.blueprint.load": "Load",
		"base.editor.blueprint.load_tooltip": "Load a .tsbp package (F9)",
		"base.editor.blueprint.save_title": "Save Blueprint",
		"base.editor.blueprint.load_title": "Load Blueprint",
		"base.editor.blueprint.filter": "*.{0} ; Townsmith Blueprint",
		"base.editor.history.title": "Edit history",
		"base.editor.history.position": "{0} undo · {1} redo",
		"base.editor.history.empty": "No edits yet",
		"base.editor.history.row": "{0}. {1}",
		"base.editor.history.redo_row": "{0}. {1} (redo)",
		"base.editor.history.place": "Place {0} voxels",
		"base.editor.history.remove": "Remove {0} voxels",
		"base.editor.history.change": "Change {0} voxels",
		"base.editor.history.edit": "Edit {0} cells",
		"base.editor.history.door_place": "Place {0} doors",
		"base.editor.history.door_remove": "Remove {0} doors",
		"base.editor.history.door_open": "Open {0} doors",
		"base.editor.history.door_close": "Close {0} doors",
		"base.editor.history.door_change": "Change door",

		# Room panel and overlay.
		"base.editor.rooms.header": "ROOM STATS   [ ] select room   R hide",
		"base.editor.rooms.summary": "rooms {0} · capacity {1} · jobs {2} · class {3}",
		"base.editor.rooms.solid": "solid {0} · material kinds {1}",
		"base.editor.rooms.cost": "material cost {0}",
		"base.editor.rooms.none": "no enclosed rooms",
		"base.editor.rooms.unavailable": "stats unavailable: {0}",
		"base.editor.rooms.line": "{0} {1} · {2} · floor {3} · {4} m² · beds {5} · desks {6} · doors {7} · windows {8}",
		"base.editor.rooms.detail_selected": "selected {0} · {1} · floor {2}",
		"base.editor.rooms.detail_metrics": "area {0} m² · volume {1} m³ · cap +{2} · jobs +{3}",
		"base.editor.rooms.detail_bounds": "bounds x {0}–{1} m · z {2}–{3} m · y {4}–{5} m",
		"base.editor.rooms.label": "{0}{1}\n{2}\n{3} m²",

		# Structure names resolved from internal ids.
		"base.editor.structure.timber_frame": "Timber-frame",
		"base.editor.structure.timber_shed": "Timber shed",
		"base.editor.structure.tent": "Tent",
		"base.editor.structure.load_bearing_stone": "Load-bearing stone",
		"base.editor.structure.half_timber": "Half-timber",
		"base.editor.structure.load_bearing_brick": "Load-bearing brick",
		"base.editor.structure.reinforced_concrete": "Reinforced concrete",
		"base.editor.structure.steel_frame": "Steel frame",
		"base.editor.structure.composite_core": "Composite core",

		# Content names resolved from internal ids.
		"base.editor.room_type.bedroom": "bedroom",
		"base.editor.room_type.kitchen": "kitchen",
		"base.editor.room_type.bathroom": "bathroom",
		"base.editor.room_type.office": "office",
		"base.editor.room_type.living_dining": "living/dining",
		"base.editor.room_type.empty": "empty",
		"base.editor.room_type.room": "room",
		"base.editor.room_class.lower_middle": "lower middle",
		"base.editor.room_class.middle": "middle",
		"base.editor.room_class.upper": "upper",

		# Fallbacks.
		"base.editor.generic.unknown": "unknown",
		"base.editor.generic.unknown_error": "unknown error",
		"base.editor.generic.blueprint": "blueprint",
		"base.editor.generic.prop": "prop",
		"base.editor.generic.room": "room",
	},
	"de": {
		# Fenster und HUD.
		"base.editor.window.title": "Townsmith — Voxel-Editor",
		"base.editor.hud.language": "Sprache: {0}  (L: wechseln)",
		"base.editor.language.en": "Englisch",
		"base.editor.language.de": "Deutsch",

		# Statuszeile.
		"base.editor.status.capture_mouse": "Esc gibt die Maus frei",
		"base.editor.status.click_to_capture": "Klicken, um die Maus wieder zu erfassen",
		"base.editor.status.language": "Sprache: {0}",
		"base.editor.status.no_voxel_in_reach": "Kein Voxel in Reichweite",
		"base.editor.status.pad_not_editable": "Die Baufläche ist nicht editierbar – zuerst ein Voxel platzieren",
		"base.editor.status.remove_rejected": "Entfernen bei {0} abgelehnt",
		"base.editor.status.removed": "{0} bei {1} entfernt",
		"base.editor.status.no_surface_in_reach": "Keine Oberfläche in Reichweite",
		"base.editor.status.no_empty_cell": "Keine freie Zelle an der getroffenen Fläche",
		"base.editor.status.outside_volume": "Platzierung außerhalb des Volumens",
		"base.editor.status.cell_occupied": "Die Platzierungszelle ist belegt",
		"base.editor.status.place_rejected": "Platzieren bei {0} abgelehnt",
		"base.editor.status.door_placed": "Tür bei {0} platziert",
		"base.editor.status.door_opened": "Tür geöffnet",
		"base.editor.status.door_closed": "Tür geschlossen",
		"base.editor.status.door_blocked": "Der Türflügel ist blockiert",
		"base.editor.status.door_hinge": "Türangeln: {0}",
		"base.editor.status.door_axis": "Türachse: {0}",
		"base.editor.door.hinge.left": "links",
		"base.editor.door.hinge.right": "rechts",
		"base.editor.door.axis.auto": "automatisch (Kamera)",
		"base.editor.door.axis.x": "x",
		"base.editor.door.axis.z": "z",
		"base.editor.palette.door_config": "Tür: Angel {0} · Achse {1}",
		"base.editor.status.placed": "{0} bei {1} platziert",
		"base.editor.status.no_prop_cell": "Keine freie Zelle für ein Objekt",
		"base.editor.status.prop_place_rejected": "Objektplatzierung bei {0} abgelehnt",
		"base.editor.status.prop_placed": "{0} bei {1} platziert",
		"base.editor.status.no_prop_cell_in_reach": "Keine freie Zelle für ein Objekt in Reichweite",
		"base.editor.status.no_prop_at": "Kein Objekt bei {0}",
		"base.editor.status.prop_removed": "Objekt bei {0} entfernt",
		"base.editor.status.nothing_to_undo": "Keine Änderung zum Rückgängigmachen",
		"base.editor.status.undo_failed": "Rückgängig bei {0} fehlgeschlagen",
		"base.editor.status.undo": "Rückgängig",
		"base.editor.status.nothing_to_redo": "Keine Änderung zum Wiederholen",
		"base.editor.status.redo_failed": "Wiederholen bei {0} fehlgeschlagen",
		"base.editor.status.redo": "Wiederholen",
		"base.editor.status.structure_failed": "Tragwerk konnte nicht geändert werden: {0}",
		"base.editor.status.room_view_off": "Raumansicht aus",
		"base.editor.status.room_overlay_failed": "Raumansicht fehlgeschlagen: {0}",
		"base.editor.status.room_view_summary": "Raumansicht: {0} Raum/Räume erkannt · Kapazität {1} · Arbeitsplätze {2}  ([ ] wechseln, R ausblenden)",
		"base.editor.status.room_view_off_hint": "Die Raumansicht ist aus (R)",
		"base.editor.status.no_rooms": "Keine Räume zur Auswahl",
		"base.editor.status.room_selected": "Ausgewählt: {0} · {1}  ([ ] wechseln, R ausblenden)",
		"base.editor.status.material_selected": "Material {0}: {1}",
		"base.editor.status.prop_selected": "Objekt: {0}  (Rechtsklick platzieren, Linksklick entfernen)",
		"base.editor.status.blueprint_name_empty": "Der Bauplan-Name ist leer",
		"base.editor.status.save_failed": "Speichern fehlgeschlagen: {0}",
		"base.editor.status.metadata_invalid": "Metadaten abgelehnt: {0}",
		"base.editor.status.saved": "Gespeichert: {0}  Hash={1}",
		"base.editor.status.load_failed": "Laden fehlgeschlagen: {0}",
		"base.editor.status.loaded": "Geladen: {0}  Hash={1}",
		"base.editor.status.new_blueprint": "Neuer Bauplan",
		"base.editor.status.new_failed": "Volumen konnte nicht geleert werden",
		"base.editor.status.grid_on": "Bauraster an: 1-m-Linien, 8-m-Hauptlinien, Lineal 0-160 m  (G blendet aus)",
		"base.editor.status.grid_off": "Bauraster aus",

		# Bauraster und Maßlineal.
		"base.editor.grid.readout": "x {0}  y {1}  z {2}  ·  {3} m",
		"base.editor.grid.readout_none": "keine Zelle in Reichweite",
		"base.editor.snap.toggle": "Raster",
		"base.editor.snap.tooltip": "Setzt den Platzierungszeiger auf das Raster (Shift+G).",
		"base.editor.snap.a11y": "Rasterfang",
		"base.editor.snap.a11y_hint": "Schaltet den Rasterfang um. Shift+G schaltet ihn. Die Schrittliste setzt den Abstand.",
		"base.editor.snap.step_tooltip": "Rasterabstand für den Platzierungszeiger.",
		"base.editor.snap.step_a11y": "Rasterschritt",

		# Auswahl.
		"base.editor.status.selection_on": "Auswahlmodus: Rechtsklick Ecke A, dann B  (V beendet)",
		"base.editor.status.selection_off": "Auswahlmodus aus",
		"base.editor.status.selection_cleared": "Auswahl aufgehoben",
		"base.editor.status.selection_a": "Auswahl Ecke A {0} – Rechtsklick für Ecke B",
		"base.editor.status.selection_b": "Auswahl {0} x {1} x {2} Zellen – Strg+C kopieren, Strg+X ausschneiden, Strg+V einfügen",
		"base.editor.status.selection_required": "Keine Auswahl: zuerst zwei Ecken per Rechtsklick setzen",
		"base.editor.status.selection_empty": "Die Auswahl enthält keine festen Zellen",
		"base.editor.status.selection_copied": "{0} Zellen kopiert",
		"base.editor.status.selection_cut": "{0} Zellen ausgeschnitten",
		"base.editor.status.selection_cut_failed": "Ausschneiden fehlgeschlagen",
		"base.editor.status.selection_clipboard_empty": "Zwischenablage ist leer: zuerst eine Auswahl kopieren oder ausschneiden",
		"base.editor.status.selection_no_cell": "Keine Einfüge-Zelle unter dem Fadenkreuz",
		"base.editor.status.selection_paste_blocked": "Einfügen blockiert: keine freien Zellen am Ziel",
		"base.editor.status.selection_pasted": "{0} Zellen eingefügt ({1} übersprungen)",

		# Linie, Box und Spiegel.
		"base.editor.shape.name.single": "1x1x1",
		"base.editor.shape.name.door": "1x2x1 (Tür)",
		"base.editor.shape.name.wide": "2x1x1",
		"base.editor.shape.name.line": "Linie",
		"base.editor.shape.name.box": "Box",
		"base.editor.mirror.off": "Spiegel aus",
		"base.editor.mirror.x": "Spiegel X",
		"base.editor.mirror.z": "Spiegel Z",
		"base.editor.mirror.xz": "Spiegel X+Z",
		"base.editor.status.shape_selected": "Form: {0}  {1}  (X wechselt, M spiegelt X, Umschalt+M spiegelt Z)",
		"base.editor.status.shape_mirror": "Form: {0}  {1}  (M spiegelt X, Umschalt+M spiegelt Z)",
		"base.editor.status.line_a": "Linienstart {0} – Klick, Enter oder Rechtsklick für das Ende  (Esc bricht ab)  ·  {1}  ·  {2}",
		"base.editor.status.line_done": "Linie: {0} Zellen  ·  {1}  ·  {2}",
		"base.editor.status.line_too_long": "Die Linie hat {0} Zellen; die Grenze ist {1} – näher klicken",
		"base.editor.status.box_a": "Box-Ecke A {0} – Rechtsklick für Ecke B  (Esc bricht ab)  ·  {1}  ·  {2}",
		"base.editor.status.box_done": "Box {0} x {1} x {2} = {3} Zellen  ·  {4}  ·  {5}",
		"base.editor.status.shape_cancelled": "Form abgebrochen  ·  {0}  ·  {1}",
		"base.editor.status.shape_rejected": "Schreiben der Form abgelehnt",
		"base.editor.status.shape_no_cell": "Keine Formzelle unter dem Fadenkreuz",

		# Palette und Inhaltsnamen.
		"base.editor.palette.materials": "Materialien  (Tasten 1–5)",
		"base.editor.palette.material_row": "{0} {1}  {2}",
		"base.editor.palette.structure": "H  Tragwerk: {0} ({1}/{2} Geschosse)",
		"base.editor.palette.structure_invalid": " — {0}",
		"base.editor.palette.props": "Objekte  (Tasten 6–9)",
		"base.editor.palette.prop_row": "{0} {1}  {2}",
		"base.editor.palette.chip": "{0}  {1}",

		# Zuletzt verwendete Material-Chips (docs/98 §27).
		"base.editor.recent.title": "Zuletzt verwendete Materialien",
		"base.editor.recent.empty": "Noch keine zuletzt verwendeten Materialien (mit 1–5 wählen)",
		"base.editor.recent.chip_a11y": "Zuletzt verwendetes Material: {0}",
		"base.editor.recent.clear": "Verlauf leeren",
		"base.editor.recent.clear_tooltip": "Die Liste der zuletzt verwendeten Materialien für dieses Profil leeren",
		"base.editor.recent.clear_title": "Zuletzt verwendete Materialien leeren?",
		"base.editor.recent.clear_body": "Die Liste der zuletzt verwendeten Materialien leeren? Dies kann nicht rückgängig gemacht werden.",
		"base.editor.recent.clear_confirm": "Leeren",
		"base.editor.recent.cleared": "Zuletzt verwendete Materialien geleert.",
		"base.editor.recent.clear_failed": "Zuletzt verwendete Materialien konnten nicht geleert werden",

		"base.editor.material.timber": "Holz",
		"base.editor.material.stone": "Stein",
		"base.editor.material.roof": "Dach",
		"base.editor.material.glass": "Glas",
		"base.editor.material.door": "Tür",
		"base.editor.prop.bed": "Bett",
		"base.editor.prop.stove": "Herd",
		"base.editor.prop.toilet": "Toilette",
		"base.editor.prop.desk": "Schreibtisch",
		# Einzeilige Palette-Tooltips (docs/98 §13).
		"base.editor.material.timber.desc": "Bauholz für Wände und Rahmen",
		"base.editor.material.stone.desc": "Tragendes Mauerwerk für massive Wände",
		"base.editor.material.roof.desc": "Dachdeckung, die Regen abweist",
		"base.editor.material.glass.desc": "Verglasung, die Tageslicht hereinlässt",
		"base.editor.material.door.desc": "Eine Türöffnung zum Öffnen und Schließen",
		"base.editor.prop.bed.desc": "Ein Bett; ein Schlafzimmer braucht eines",
		"base.editor.prop.stove.desc": "Ein Herd zum Kochen in der Küche",
		"base.editor.prop.toilet.desc": "Eine Toilette für das Badezimmer",
		"base.editor.prop.desk.desc": "Ein Schreibtisch für einen Büroarbeitsplatz",

		# Statistik-Overlay.
		"base.editor.stats.solid_quads": "Voxel={0}  Quads={1}  Mesh={2} ms",
		"base.editor.stats.chunks_volume": "Chunks={0}  Volumen={1} x {2} x {3} m",
		"base.editor.stats.cost": "Kosten={0}",
		"base.editor.stats.solid_quads_rooms": "Voxel={0}  Quads={1}  Räume={2}",
		"base.editor.stats.footprint_cost": "Grundfläche={0} m²  Kosten={1}",
		"base.editor.stats.chunks_mesh": "Chunks={0}/{1}  Mesh={2} ms",
		"base.editor.stats.build": "Berechnung {0} ms · Durchläufe {1}",
		"base.editor.stats.remesh_pending": "Neuberechnung ausstehend …",
		"base.editor.stats.warning": "Warnung: {0}",
		"base.editor.stats.warn_no_rooms": "kein geschlossener Raum erkannt",
		"base.editor.stats.warn_structure": "Struktur: {0}",

		# Hilfe und Steuerung.
		"base.editor.help.move": "WASD: bewegen   Leertaste/Strg: hoch/runter   Umschalt: schneller   Esc: Maus freigeben",
		"base.editor.help.edit": "Linksklick entfernen   Rechtsklick platzieren   Tasten 1–5: Material wählen",
		"base.editor.help.tools": "R Raumansicht   H Tragwerk   [ ] Raum wechseln   L Sprache   Strg+Z rückgängig   Strg+Y wiederholen   F5 speichern   F9 laden",
		"base.editor.help.selection": "V Auswahl   Rechtsklick A/B   Strg+C kopieren   Strg+X ausschneiden   Strg+V einfügen   Esc aufheben",

		# Editor-Steuerungsübersicht (die `?`- / F12-Überlagerung).
		"base.editor.controls.title": "Editor-Steuerung",
		"base.editor.controls.group.move": "Bewegen",
		"base.editor.controls.group.build": "Bauen",
		"base.editor.controls.group.selection": "Auswahl",
		"base.editor.controls.group.system": "System",
		"base.editor.controls.row.move": "Vorwärts, links, rückwärts, rechts gehen",
		"base.editor.controls.row.elevate": "Hoch / runter fliegen",
		"base.editor.controls.row.boost": "Gedrückt halten: 3x schneller",
		"base.editor.controls.row.look": "Umsehen (Linksklick erfasst, Esc gibt frei)",
		"base.editor.controls.row.place": "Ausgewähltes Voxel oder Objekt platzieren",
		"base.editor.controls.row.remove": "Voxel oder Objekt unter dem Fadenkreuz entfernen",
		"base.editor.controls.row.materials": "Materialien: Holz, Stein, Dach, Glas, Tür",
		"base.editor.controls.row.props": "Objekte: Bett, Herd, Toilette, Schreibtisch",
		"base.editor.controls.row.brush": "Pinsel wechseln: 1x1x1, 1x2x1 Tür, 2x1x1",
		"base.editor.controls.row.door": "Tür unter dem Fadenkreuz öffnen oder schließen",
		"base.editor.controls.row.door_config": "Türangle/Achse: Y wechselt die Angel, Umschalt+Y die Achse",
		"base.editor.controls.row.undo": "Letzte Änderung rückgängig / wiederholen",
		"base.editor.controls.row.rooms": "Raumansicht ein-/ausblenden",
		"base.editor.controls.row.room_cycle": "Vorheriger / nächster Raum",
		"base.editor.controls.row.structure": "Tragwerk wechseln",
		"base.editor.controls.row.save_load": "Bauplan (.tsbp) speichern / laden",
		"base.editor.controls.row.language": "Sprache EN/DE wechseln",
		"base.editor.controls.row.release_mouse": "Erfasste Maus freigeben",
		"base.editor.controls.row.help": "Diese Hilfe öffnen oder schließen",
		"base.editor.controls.hint": "Tab: Fokus · Hoch/Runter: scrollen · / oder Strg+F: filtern · Esc: leeren/schließen",
		"base.editor.controls.filter.label": "Filter",
		"base.editor.controls.filter.placeholder": "Aktion, Taste oder Gruppe",
		"base.editor.controls.filter.a11y_name": "Kurzbefehle filtern",
		"base.editor.controls.filter.a11y_desc": "Tippen, um Kurzbefehle nach Aktion, Taste oder Gruppe zu filtern.",
		"base.editor.controls.filter.clear": "Filter leeren",
		"base.editor.controls.filter.clear_desc": "Den Filter leeren und alle Kurzbefehle anzeigen.",
		"base.editor.controls.filter.showing": "Zeige {shown} von {total} Kurzbefehlen",
		"base.editor.controls.filter.empty": "Keine Kurzbefehle passen. Filter leeren, um alle anzuzeigen.",
		"base.editor.controls.filter.announce": "Zeige {shown} von {total} Kurzbefehlen.",
		"base.editor.controls.filter.announce_empty": "Keine Kurzbefehle passen. Zeige 0 von {total} Kurzbefehlen.",
		"base.editor.controls.filter.announce_all": "Zeige alle {total} Kurzbefehle.",
		"base.editor.controls.filter.a11y_live": "Ansagen des Kurzbefehlsfilters",
		"base.editor.controls.a11y.title": "Editor-Steuerung",
		"base.editor.controls.a11y.group": "Steuerungsgruppe",
		"base.editor.controls.a11y.keys": "Tasten: {keys}",
		"base.editor.controls.a11y.hint": "Zum Filtern tippen. Pfeile oder Bild auf/ab scrollen. Esc leert den Filter oder schließt.",

		# First-run onboarding card (docs/98 §15).
		"base.editor.onboarding.title": "Willkommen im Bauplan-Editor",
		"base.editor.onboarding.intro": "Baue ein Bauwerk, speichere es als .tsbp und stelle es in die Welt.",
		"base.editor.onboarding.row.move": "Gehen und fliegen",
		"base.editor.onboarding.row.palette": "Material oder Objekt wählen",
		"base.editor.onboarding.row.place_remove": "Platzieren oder entfernen",
		"base.editor.onboarding.row.save_load": "Bauplan speichern oder laden",
		"base.editor.onboarding.row.undo": "Rückgängig oder wiederholen",
		"base.editor.onboarding.row.help": "Vollständige Steuerungsliste öffnen",
		"base.editor.onboarding.primary": "Bauen beginnen",
		"base.editor.onboarding.controls": "Steuerung öffnen",
		"base.editor.onboarding.a11y.title": "Willkommen im Bauplan-Editor",
		"base.editor.onboarding.a11y.intro": "Baue ein Bauwerk, speichere es als Bauplan und stelle es in die Welt.",
		"base.editor.onboarding.a11y.choice": "Wähle Bauen beginnen oder Steuerung öffnen.",
		"base.editor.onboarding.a11y.row": "Tasten: {keys}",
		"base.editor.onboarding.a11y.primary": "Diese Karte schließen und mit dem Bauen beginnen",
		"base.editor.onboarding.a11y.controls": "Diese Karte schließen und die vollständige Steuerung öffnen",

		# Erste-Schritte-Zielkarte (docs/98).
		"base.editor.objectives.title": "Erste Schritte",
		"base.editor.objectives.intro": "Drei Schritte zu einer lebendigen Stadt.",
		"base.editor.objectives.row.place": "Einen Bauplan platzieren",
		"base.editor.objectives.row.build": "Bauen",
		"base.editor.objectives.row.move_in": "Einen Bewohner einziehen lassen",
		"base.editor.objectives.progress": "{done} von {total} erledigt",
		"base.editor.objectives.done": "Erledigt",
		"base.editor.objectives.pending": "Offen",
		"base.editor.objectives.dismiss": "Schließen",
		"base.editor.objectives.show": "Ziele anzeigen",
		"base.editor.objectives.minimize": "Minimieren",
		"base.editor.objectives.expand": "Erweitern",
		"base.editor.objectives.reset": "Ziele zurücksetzen",
		"base.editor.objectives.reset.title": "Ziele zurücksetzen?",
		"base.editor.objectives.reset.body": "Erledigte Schritte werden gelöscht und die Erste-Schritte-Karte erscheint erneut.",
		"base.editor.objectives.reset.confirm": "Zurücksetzen",
		"base.editor.objectives.reset.cancel": "Abbrechen",
		"base.editor.objectives.a11y.title": "Erste-Schritte-Ziele",
		"base.editor.objectives.a11y.intro": "Eine Checkliste mit drei Schritten: einen Bauplan platzieren, bauen und einen Bewohner einziehen lassen.",
		"base.editor.objectives.a11y.list": "Zielliste",
		"base.editor.objectives.a11y.row": "Schritt {index} von {total}: {title}. {state}.",
		"base.editor.objectives.a11y.dismiss": "Die Zielkarte schließen",
		"base.editor.objectives.a11y.minimize": "Die Checkliste einklappen",
		"base.editor.objectives.a11y.expand": "Die Checkliste anzeigen",
		"base.editor.objectives.a11y.show": "Die Steuerung schließen und die Erste-Schritte-Ziele anzeigen",
		"base.editor.objectives.a11y.reset": "Erledigte Zielschritte löschen und die Karte erneut anzeigen",

		# Zielkarte Kopieren / TSV exportieren (docs/86).
		"base.editor.objectives.copy": "Kopieren",
		"base.editor.objectives.export": "TSV exportieren",
		"base.editor.objectives.copied": "{rows} Zielzeilen kopiert.",
		"base.editor.objectives.copy_empty": "Keine Zieldaten zum Kopieren.",
		"base.editor.objectives.copy_closed": "Zielkarte geschlossen; nichts zum Kopieren.",
		"base.editor.objectives.copy_clipboard_unavailable": "Zwischenablage nicht verfügbar; {rows} Zielzeilen gespeichert.",
		"base.editor.objectives.export_empty": "Keine Zieldaten zum Exportieren.",
		"base.editor.objectives.export_closed": "Zielkarte geschlossen; nichts zum Exportieren.",
		"base.editor.objectives.exported": "{rows} Zielzeilen nach {file} exportiert.",
		"base.editor.objectives.export_too_large": "Zieldaten zu groß für den Export.",
		"base.editor.objectives.export_failed": "Export fehlgeschlagen: {reason}.",
		"base.editor.objectives.export.summary": "{title} — {rows} Ziele · {done}/{total} erledigt",
		"base.editor.objectives.export.summary_rows": "Zeilen: {rows} · Fehlend: {missing}",
		"base.editor.objectives.export.column.order": "Reihenfolge",
		"base.editor.objectives.export.column.id": "ID",
		"base.editor.objectives.export.column.title": "Titel",
		"base.editor.objectives.export.column.description": "Beschreibung",
		"base.editor.objectives.export.column.state": "Status",
		"base.editor.objectives.export.column.completed": "Abgeschlossen",
		"base.editor.objectives.export.column.revealed": "Angezeigt",
		"base.editor.objectives.export.column.current": "Aktuell",
		"base.editor.objectives.export.column.target": "Ziel",
		"base.editor.objectives.export.column.hint": "Hinweis",
		"base.editor.objectives.export.column.missing": "Fehlend",
		"base.editor.objectives.export.column.reason": "Grund",
		"base.editor.objectives.export.yes": "Ja",
		"base.editor.objectives.export.no": "Nein",
		"base.editor.objectives.export.missing.title": "Titel nicht verfügbar.",
		"base.editor.objectives.export.missing.description": "Beschreibung nicht verfügbar.",
		"base.editor.objectives.export.missing.state": "Status nicht verfügbar.",
		"base.editor.objectives.export.missing.hint": "Hinweis nicht verfügbar.",
		"base.editor.objectives.a11y.copy_desc": "Alle Zielzeilen als TSV-Text kopieren.",
		"base.editor.objectives.a11y.export_desc": "Alle Zielzeilen in eine TSV-Datei schreiben.",
		"base.editor.objectives.a11y.status": "Status des Zielsexports",

		# Bauplanleiste und Dialoge.
		"base.editor.blueprint.name_placeholder": "Bauplan-Name",
		"base.editor.blueprint.name_tooltip": "Name der gespeicherten .tsbp-Datei",
		"base.editor.blueprint.default_name": "Flusshaus",
		"base.editor.blueprint.author_label": "Autor",
		"base.editor.blueprint.author_placeholder": "Dein Name",
		"base.editor.blueprint.author_tooltip": "Autor in den Metadaten der gespeicherten Datei",
		"base.editor.blueprint.tags_label": "Schlagwörter",
		"base.editor.blueprint.tags_placeholder": "haus, holz, zweigeschossig",
		"base.editor.blueprint.tags_tooltip": "Kommagetrennte Schlagwörter; bis zu 8, je 24 Zeichen",
		"base.editor.blueprint.new": "Neu",
		"base.editor.blueprint.new_tooltip": "Einen leeren Bauplan beginnen; leert das aktuelle Volumen",
		"base.editor.blueprint.menu": "Menü",
		"base.editor.blueprint.menu_tooltip": "Zurück zum Hauptmenü (Strg+M)",
		"base.editor.blueprint.menu_title": "Editor verlassen?",
		"base.editor.blueprint.menu_text": "Ungespeicherte Änderungen liegen nur in diesem Volumen. Ohne Speichern verlassen?",
		"base.editor.blueprint.menu_confirm": "Verlassen",
		"base.editor.blueprint.new_title": "Neuen Bauplan beginnen?",
		"base.editor.blueprint.new_text": "Dadurch werden das aktuelle Volumen und der Rückgängig-Verlauf gelöscht.",
		"base.editor.blueprint.new_confirm": "Leeren und neu beginnen",
		"base.editor.blueprint.cancel": "Abbrechen",
		"base.editor.blueprint.library_label": "Zur Bibliothek hinzufügen",
		"base.editor.blueprint.library_tooltip": "Die gespeicherte Datei in die lokale Bibliothek kopieren",
		"base.editor.library.button": "Bibliothek",
		"base.editor.library.button_tooltip": "Einen Bauplan aus der lokalen Bibliothek laden",
		"base.editor.library.title": "Bauplanbibliothek",
		"base.editor.library.repair": "Reparieren",
		"base.editor.library.repair_done": "Miniaturen repariert: {0}, vorhanden: {1}",
		"base.editor.library.delete": "Löschen",
		"base.editor.library.delete_tooltip": "Die ausgewählten Pakete löschen. Umschalt+Hoch/Runter oder Strg+A wählt mehrere",
		"base.editor.library.delete_count": "Löschen ({0})",
		"base.editor.library.delete_title": "Paket löschen?",
		"base.editor.library.delete_title_count": "{0} Pakete löschen?",
		"base.editor.library.delete_body": "Paket {0} löschen? Dies kann nicht rückgängig gemacht werden.",
		"base.editor.library.delete_body_count": "{0} Pakete löschen? Dies kann nicht rückgängig gemacht werden.",
		"base.editor.library.delete_confirm": "Löschen",
		"base.editor.library.cancel": "Abbrechen",
		"base.editor.library.deleted": "{0} gelöscht; {1} Paket(e) verbleiben.",
		"base.editor.library.deleted_bulk": "{0} Pakete gelöscht; {1} verbleiben.",
		"base.editor.library.delete_partial": "{0} von {1} gelöscht; Stopp bei {2}: {3}",
		"base.editor.library.delete_missing": "Paket {0} fehlte bereits; {1} verbleiben.",
		"base.editor.library.delete_failed": "{0} konnte nicht gelöscht werden: {1}",
		"base.editor.library.export": "Exportieren",
		"base.editor.library.export_tooltip": "Das gewählte Paket in den Exportordner kopieren",
		"base.editor.library.export_a11y": "Das gewählte Bauplanpaket exportieren.",
		"base.editor.library.export_none": "Wähle ein Paket zum Exportieren.",
		"base.editor.library.export_missing": "Paket {0} ist nicht in der Bibliothek.",
		"base.editor.library.export_failed": "{0} konnte nicht exportiert werden.",
		"base.editor.library.export_ok": "{0} exportiert.",
		"base.editor.library.export_canceled": "Export abgebrochen.",
		"base.editor.library.export_replace_title": "Paket ersetzen?",
		"base.editor.library.export_replace_body": "Eine Datei {0} existiert bereits. Ersetzen?",
		"base.editor.library.export_replace": "Ersetzen",
		"base.editor.library.refresh": "Aktualisieren",
		"base.editor.library.close": "Schließen",
		"base.editor.library.empty": "Die Bibliothek ist leer. Speichere einen Bauplan mit „Zur Bibliothek hinzufügen“.",
		"base.editor.library.count": "{0} Paket(e) · {1} angezeigt",
		"base.editor.library.row": "{0} · {1} · {2} B",
		"base.editor.library.row_name": "{0} laden",
		"base.editor.library.deps_suffix": "[Abhäng.]",
		"base.editor.library.deps_blocked": "Noch nicht platzierbar: ungelöste {deps}",
		"base.editor.library.deps_blocked_deferred": "Noch nicht platzierbar: deklarierte Abhängigkeiten sind vorhanden, die Aktivierung bleibt zurückgestellt",
		"base.editor.library.deps_a11y": "Ungelöste Abhängigkeiten; nicht platzierbar.",
		"base.editor.library.error": "Bibliothek nicht verfügbar: {0}",
		"base.editor.library.missing": "nicht in der Bibliothek",
		"base.editor.library.load_failed": "Konnte {0} nicht laden: {1}",
		"base.editor.library.copy_hash": "Hash kopieren",
		"base.editor.library.copy_hash_tooltip": "Den vollständigen Inhalts-Hash des markierten Pakets kopieren",
		"base.editor.library.copy_hash_a11y": "Den vollständigen Inhalts-Hash des markierten Pakets kopieren. Schreibgeschützt.",
		"base.editor.library.copy_hash_copied": "Hash kopiert.",
		"base.editor.library.copy_hash_recorded": "Zwischenablage nicht verfügbar; Hash erfasst.",
		"base.editor.library.copy_hash_empty": "Kein Paket-Hash zum Kopieren.",
		"base.editor.library.copy_hash_none": "Zuerst ein Paket auswählen.",
		"base.editor.library.status_a11y": "Bibliotheksstatus",
		"base.editor.status.saved_library": "Gespeichert {0} · Bibliothek {1} · {2} Pakete",
		"base.editor.status.library_failed": "Lokal gespeichert; Bibliothek fehlgeschlagen: {0}",
		"base.editor.blueprint.save": "Speichern",
		"base.editor.blueprint.save_tooltip": "Aktuelles Volumen speichern (F5)",
		"base.editor.blueprint.load": "Laden",
		"base.editor.blueprint.load_tooltip": "Eine .tsbp-Datei laden (F9)",
		"base.editor.blueprint.save_title": "Bauplan speichern",
		"base.editor.blueprint.load_title": "Bauplan laden",
		"base.editor.blueprint.filter": "*.{0} ; Townsmith-Bauplan",
		"base.editor.history.title": "Bearbeitungsverlauf",
		"base.editor.history.position": "{0} rückgängig · {1} wiederholen",
		"base.editor.history.empty": "Noch keine Änderungen",
		"base.editor.history.row": "{0}. {1}",
		"base.editor.history.redo_row": "{0}. {1} (wiederholen)",
		"base.editor.history.place": "{0} Voxel platzieren",
		"base.editor.history.remove": "{0} Voxel entfernen",
		"base.editor.history.change": "{0} Voxel ändern",
		"base.editor.history.edit": "{0} Zellen bearbeiten",
		"base.editor.history.door_place": "{0} Türen platzieren",
		"base.editor.history.door_remove": "{0} Türen entfernen",
		"base.editor.history.door_open": "{0} Türen öffnen",
		"base.editor.history.door_close": "{0} Türen schließen",
		"base.editor.history.door_change": "Tür ändern",

		# Raumstatistik und Overlay.
		"base.editor.rooms.header": "RAUMSTATISTIK   [ ] Raum wechseln   R ausblenden",
		"base.editor.rooms.summary": "Räume: {0} · Kapazität {1} · Arbeitsplätze {2} · Klasse {3}",
		"base.editor.rooms.solid": "Voxel {0} · Materialarten {1}",
		"base.editor.rooms.cost": "Materialkosten {0}",
		"base.editor.rooms.none": "keine geschlossenen Räume",
		"base.editor.rooms.unavailable": "Statistik nicht verfügbar: {0}",
		"base.editor.rooms.line": "{0} {1} · {2} · Ebene {3} · {4} m² · Betten {5} · Schreibtische {6} · Türen {7} · Fenster {8}",
		"base.editor.rooms.detail_selected": "ausgewählt: {0} · {1} · Ebene {2}",
		"base.editor.rooms.detail_metrics": "Fläche {0} m² · Volumen {1} m³ · Kapazität +{2} · Arbeitsplätze +{3}",
		"base.editor.rooms.detail_bounds": "Ausdehnung x {0}–{1} m · z {2}–{3} m · y {4}–{5} m",
		"base.editor.rooms.label": "{0}{1}\n{2}\n{3} m²",

		# Tragwerksnamen aus internen IDs.
		"base.editor.structure.timber_frame": "Holzrahmen",
		"base.editor.structure.timber_shed": "Holzschuppen",
		"base.editor.structure.tent": "Zelt",
		"base.editor.structure.load_bearing_stone": "Tragendes Steinmauerwerk",
		"base.editor.structure.half_timber": "Fachwerk",
		"base.editor.structure.load_bearing_brick": "Tragendes Ziegelmauerwerk",
		"base.editor.structure.reinforced_concrete": "Stahlbeton",
		"base.editor.structure.steel_frame": "Stahlrahmen",
		"base.editor.structure.composite_core": "Verbundkern",

		# Inhaltsnamen aus internen IDs.
		"base.editor.room_type.bedroom": "Schlafzimmer",
		"base.editor.room_type.kitchen": "Küche",
		"base.editor.room_type.bathroom": "Badezimmer",
		"base.editor.room_type.office": "Büro",
		"base.editor.room_type.living_dining": "Wohn-/Essbereich",
		"base.editor.room_type.empty": "Leer",
		"base.editor.room_type.room": "Raum",
		"base.editor.room_class.lower_middle": "untere Mittelschicht",
		"base.editor.room_class.middle": "Mittelschicht",
		"base.editor.room_class.upper": "Oberschicht",

		# Rückfalltexte.
		"base.editor.generic.unknown": "unbekannt",
		"base.editor.generic.unknown_error": "unbekannter Fehler",
		"base.editor.generic.blueprint": "Bauplan",
		"base.editor.generic.prop": "Objekt",
		"base.editor.generic.room": "Raum",
	},
}

var _locale: String = DEFAULT_LOCALE
## Test-only pseudo-RTL table and explicit direction override (docs/16 §11c).
## Empty in play: `direction()` then resolves through `LanguagePacks` so a
## future RTL editor locale follows the shared resolver without new tables.
var _override_table: Dictionary = {}
var _direction_override := ""


func _init(locale: String = DEFAULT_LOCALE) -> void:
	set_locale(locale)


## Switch the active locale. Unknown codes are rejected and leave it unchanged.
func set_locale(locale: String) -> bool:
	if not TABLES.has(locale):
		return false
	_locale = locale
	return true


func locale() -> String:
	return _locale


## Resolved layout direction for the active editor locale (`ltr` / `rtl`).
## EN/DE resolve to `ltr`; the shared `LanguagePacks` table and pack overrides
## remain the single source of truth for future RTL locales.
func direction() -> String:
	if not _direction_override.is_empty():
		return _direction_override
	return direction_for(_locale)


## Direction of a locale using the shared closed table and pack overrides.
static func direction_for(locale: String) -> String:
	return LanguagePacks.direction(locale)


## Test-only override used by the pseudo-RTL editor smoke. Empty or unknown
## values clear the override so production direction follows the locale.
func set_direction_override(direction: String) -> void:
	var value := direction.strip_edges().to_lower()
	_direction_override = value if LanguagePacks.DIRECTIONS.has(value) else ""


## Test-only pseudo-RTL text table, keyed like `TABLES[locale]`. Empty restores
## the normal EN/DE table.
func set_override_table(table: Dictionary) -> void:
	_override_table = table


func has_override_table() -> bool:
	return not _override_table.is_empty()


## Switch to the next supported locale, wrapping around.
func toggle() -> String:
	var index := SUPPORTED_LOCALES.find(_locale)
	_locale = SUPPORTED_LOCALES[(index + 1) % SUPPORTED_LOCALES.size()]
	return _locale


## Resolve a key in the active locale, substituting `{0}` / `{name}` params.
##
## Returns `!key!` when the key is absent so a missing translation is visible
## in the UI and in the locale smoke instead of silently falling back.
func t(key: String, params = []) -> String:
	if not _override_table.is_empty() and _override_table.has(key):
		return _apply_params(str(_override_table[key]), params)
	var table: Dictionary = TABLES.get(_locale, {})
	if not table.has(key):
		return "!%s!" % key
	return _apply_params(str(table[key]), params)


func has_key(key: String, locale: String = "") -> bool:
	var code := locale if not locale.is_empty() else _locale
	if not _override_table.is_empty() and code == _locale and _override_table.has(key):
		return true
	var table: Dictionary = TABLES.get(code, {})
	return table.has(key)


func keys(locale: String = "") -> PackedStringArray:
	var table: Dictionary = TABLES.get(locale if not locale.is_empty() else _locale, {})
	var result := PackedStringArray()
	for key in table.keys():
		result.append(str(key))
	result.sort()
	return result


## Raw table text without parameter substitution, for lint and smoke checks.
func raw(key: String, locale: String = "") -> String:
	var table: Dictionary = TABLES.get(locale if not locale.is_empty() else _locale, {})
	return str(table.get(key, ""))


## Display name of a locale, rendered in the active locale.
func locale_name(locale: String = "") -> String:
	var code := locale if not locale.is_empty() else _locale
	return t("base.editor.language.%s" % code)


## Keys present in `reference` but missing from `target`.
func missing_keys(reference: String, target: String) -> PackedStringArray:
	var reference_table: Dictionary = TABLES.get(reference, {})
	var target_table: Dictionary = TABLES.get(target, {})
	var missing := PackedStringArray()
	for key in reference_table.keys():
		if not target_table.has(key):
			missing.append(str(key))
	missing.sort()
	return missing


## `{name}` placeholders in a raw string, sorted and unique.
static func placeholders(text: String) -> PackedStringArray:
	var found := PackedStringArray()
	var regex := RegEx.new()
	if regex.compile("\\{([a-z0-9_]+)\\}") != OK:
		return found
	for match_result in regex.search_all(text):
		var name := match_result.get_string(1)
		if not found.has(name):
			found.append(name)
	found.sort()
	return found


func _apply_params(text: String, params) -> String:
	var result := text
	if params is Dictionary:
		for key in params.keys():
			result = result.replace("{%s}" % str(key), str(params[key]))
	elif params is Array:
		for index in params.size():
			result = result.replace("{%d}" % index, str(params[index]))
	elif params != null:
		result = result.replace("{0}", str(params))
	return result
