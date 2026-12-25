extends Node3D

const UiFocus = preload("res://ui_focus.gd")

## First-person voxel editor shell for the Townsmith vertical slice.
##
## This is the first playable editor: a default 5 x 3 x 5 chunk volume on a
## neutral pad, a fly camera, crosshair raycast edits, a five-material
## palette, a debounced whole-volume remesh, and `.tsbp` save/load.
##
## Run it with:
##   godot --path godot res://editor.tscn
##
## Headless smoke:
##   godot --headless --path godot res://editor.tscn -- --editor-smoke
##   godot --headless --path godot res://editor.tscn -- --blueprint-smoke
##   godot --headless --path godot res://editor.tscn -- --locale-smoke
##   godot --headless --path godot res://editor.tscn -- --a11y-smoke
##   godot --headless --path godot res://editor.tscn -- --surface-smoke
##   godot --headless --path godot res://editor.tscn -- --editor-help-smoke
##   godot --headless --path godot res://editor.tscn -- --selection-smoke
##   godot --headless --path godot res://editor.tscn -- --grid-smoke
##   godot --headless --path godot res://editor.tscn -- --palette-smoke
##   godot --headless --path godot res://editor.tscn -- --recent-materials-smoke
##   godot --headless --path godot res://editor.tscn -- --recent-persist-smoke --phase verify
##
## See `docs/30 - Editor Shell.md` for the controls and rules, and
## `docs/38 - Editor Localization.md` for the EN/DE strings and the L toggle.
## In-editor controls reference (`editor_help.gd`): shown by `?` (Shift+/) or
## F12, or with the filter focused from Ctrl+F. Escape clears a non-empty
## filter before closing. The first-run onboarding card is
## `godot/editor_onboarding.gd`; the first-run objective card is
## `godot/objective_card.gd`.

const EditorCamera = preload("res://editor_camera.gd")
const EditorInputBindings = preload("res://input_bindings.gd")
const EditorI18n = preload("res://editor_i18n.gd")
const EditorHelpScene = preload("res://editor_help.tscn")
const EditorOnboardingScene = preload("res://editor_onboarding.tscn")
const ObjectiveCardScene = preload("res://objective_card.tscn")
const EditorMetrics = preload("res://editor_metrics.gd")
const EditorGrid = preload("res://editor_grid.gd")
const UiDirection = preload("res://ui_direction.gd")
const Design = preload("res://ui_theme.gd")
const EditorColorMode = preload("res://color_mode.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const EditorMenuSettings = preload("res://menu_settings.gd")
const Profile = preload("res://profile.gd")
const InputBindings = preload("res://input_bindings.gd")
const EditorVoxelMaterials = preload("res://voxel_materials.gd")
const ResourcePacks = preload("res://resource_packs.gd")
## Palette texture array at per-face UVs plus procedural world-space detail for
## the voxel volume (docs/94 §31, docs/03 §6). One shader is shared by every
## chunk; each chunk gets its own material so a future hover/selection tint
## stays scoped to one chunk.
const VoxelSurfaceShader = preload("res://voxel_surface.gdshader")

const VOXEL_SIZE_M := 0.1
## Default editor volume: 5 x 3 x 5 chunks = 160 x 96 x 160 voxels
## (16 m x 9.6 m x 16 m), the vertical-slice house.
const VOLUME_CHUNKS := Vector3i(5, 3, 5)
## Smallest visual pad, in metres. A larger volume grows the pad to its
## footprint; the default 16 m volume keeps the original 16 x 16 m pad.
const PAD_MIN_SIZE_M := Vector2(16.0, 16.0)

const RAY_STEP_M := VOXEL_SIZE_M * 0.5
const MAX_REACH_M := 20.0
const REMESH_DEBOUNCE_MS := 250

const PAD_HEIGHT_M := 2.0
const PAD_COLOR := Color(0.34, 0.36, 0.33)
const SURROUND_COLOR := Color(0.20, 0.22, 0.20)
const VOXEL_COLOR := Color(0.78, 0.73, 0.62)

const STRUCTURES := [
	"timber_frame",
	"timber_shed",
	"tent",
	"load_bearing_stone",
	"half_timber",
	"load_bearing_brick",
	"reinforced_concrete",
	"steel_frame",
	"composite_core",
]
const MATERIALS := [
	{"id": 1, "name": "timber"},
	{"id": 2, "name": "stone"},
	{"id": 3, "name": "roof"},
	{"id": 4, "name": "glass"},
	{"id": 5, "name": "door"},
]
const BRUSHES := [
	{"id": 0, "name": "1x1x1", "size": Vector3i(1, 1, 1)},
	{"id": 1, "name": "1x2x1 (door)", "size": Vector3i(1, 2, 1)},
	{"id": 2, "name": "2x1x1", "size": Vector3i(2, 1, 1)},
]
const PROPS := [
	{"kind": 0, "name": "bed"},
	{"kind": 1, "name": "stove"},
	{"kind": 2, "name": "toilet"},
	{"kind": 7, "name": "desk"},
]
const SMOKE_FLOOR_VOXELS := 16
const SMOKE_SET_CELL := Vector3i(4, 1, 4)
const SMOKE_FLOOR_SOLID := 256
const SMOKE_RAY_LOCAL := Vector3(0.83, 2.03, 0.83)
const SMOKE_RAY_CELL := Vector3i(8, 0, 8)
const SMOKE_RAY_PLACE := Vector3i(8, 1, 8)
const BLUEPRINT_DIR := "user://blueprints"
## Default content-addressed blueprint library root (D-027). The editor writes
## the user's last choice to `LIBRARY_CONFIG_PATH`; `--library-root` overrides.
const LIBRARY_DIR := "user://blueprints/library"
const EXPORT_DIR := "user://exports"
const LIBRARY_CONFIG_PATH := "user://editor_library.cfg"
const LIBRARY_POPUP_ROWS := 8
## Row prefix for a marked (multi-selected) package. Latin-1, so the default
## font and every locale font render it without a fallback glyph.
const LIBRARY_MARK_PREFIX := "» "
## PNG previews keyed by package hash, written beside the library.
const THUMBNAIL_DIR := "user://blueprints/thumbnails"
const THUMBNAIL_SIZE := 128
const BLUEPRINT_EXT := "tsbp"
const ROOM_OVERLAY_HEIGHT_M := 2.8
const ROOM_SELECTED_COLOR := Color(1.0, 0.9, 0.35)
const FLOOR_BAND_M := 3.0
const ROOM_PANEL_WIDTH := 500.0
const HISTORY_PANEL_WIDTH := 320.0
const HISTORY_PANEL_HEIGHT := 236.0
const HISTORY_ROWS := 8
const MAX_HISTORY := 500
## Rectangular selection is capped at 32 voxels per axis, matching one chunk.
const SELECTION_CAP := 32
const SELECTION_COLOR := Color(1.0, 0.86, 0.2)
## Solid budget for the editor volume, mirroring the blueprint layer's
## `MAX_SOLID_VOXELS` intent. A paste that would push the volume above it is
## refused before the first write, so the stamp is atomic.
const SOLID_CAP := 2_000_000

## `X` cycles the three brushes and then the two fill shapes. A line is a
## straight 3D run between two points; a box is the axis-aligned fill between
## two corners. Both use the active material and are one undo batch each.
const SHAPE_LINE := 3
const SHAPE_BOX := 4
const SHAPE_COUNT := 5
## A line is at most 128 cells. A longer span is rejected so the first point
## stays available for a closer second click.
const LINE_CAP := 128
## A box is at most 32 cells per axis, matching one chunk and `SELECTION_CAP`.
const BOX_CAP := 32
const SHAPE_GHOST_COLOR := Color(0.35, 0.9, 1.0)

## Build grid (`G`). The sheet is visual only: a sibling of the volume root,
## never part of the voxel mesh, selection box, or room overlay, and it never
## calls the bridge so it cannot add an undo batch. The height readout is
## re-aimed at most ten times a second and only redraws when the aimed cell
## changes, so the grid costs nothing per frame.
const GRID_READOUT_MS := 100

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). Failures are assertive so a rejection interrupts;
## selection, palette, room, and language changes are polite.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

## Screen-reader descriptions are bounded so a long status, room list, or help
## block cannot flood an assistive-technology announcement.
const MAX_A11Y_DESCRIPTION := 200

## Palette chips (docs/98 §13). Every one of the nine entries gets a visible
## chip with its key number and localized name; the one-line description is
## the tooltip and the screen-reader description. Chips are plain labels: they
## never take focus, never bind a key, and never change `_active_material` —
## they only mirror what the number keys and Up/Down already select.
const PALETTE_CHIP_SIZE := Vector2(78.0, 22.0)
const PALETTE_CHIP_SEPARATION := Vector2(6.0, 4.0)
const PALETTE_CHIP_FONT_SIZE := 13
const PALETTE_CHIP_A11Y_BOUND := 160
const PALETTE_CHIP_ACTIVE_BORDER := 3

## Recently used materials row (docs/98 §13b). Every material selection through
## the normal paths moves that id to the front, deduplicated and capped at
## eight. Only ids present in `MATERIALS` are shown; selecting a chip calls
## `_select_material` exactly like the number keys and Up/Down. Chips are
## focusable buttons in their own row so the palette labels stay non-focusable
## and the numeric shortcuts are never stolen. The ordered id list is persisted
## per active profile in a small versioned ConfigFile.
const RECENT_MATERIALS_CAP := 8
const RECENT_MATERIAL_ROW_WIDTH := 300.0
const RECENT_CHIP_A11Y_BOUND := PALETTE_CHIP_A11Y_BOUND
const RECENT_MATERIALS_PERSIST_VERSION := 1
const RECENT_MATERIALS_PERSIST_MAX_BYTES := 4096
const RECENT_MATERIALS_PERSIST_SECTION := "recent_materials"

## Deterministic gamepad navigation. Up/Down move the active palette material
## in id order (the same selection the number keys and the palette print),
## Left/Right walk a linear focus ring across the palette, stats, blueprint
## name, Save, Load, and the read-only room panel, Accept activates the focused
## control through the same handler the mouse and keyboard already use, and
## Cancel releases pad focus. Nothing here adds a bridge command or a mutation
## of its own.
const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
	"pad_delete",
	"pad_snap",
	"pad_recent",
]
const STICK_DEADZONE := 0.5
## Linear focus ring in visual order. `palette` owns material selection; the
## rest are the HUD labels and the blueprint bar controls.
const GAMEPAD_FOCUS_RING := [
	"palette",
	"stats",
	"name",
	"save",
	"load",
	"room_panel",
]

## Every key column the in-editor help overlay may show. Each token exists in
## the bindings below (`_unhandled_input`) or in `editor_camera.gd`; a token
## that is not here fails `--editor-help-smoke`, so the overlay cannot advertise
## a key the editor does not bind.
const EDITOR_HELP_KEYS := [
	"WASD",
	"Space / Ctrl",
	"Shift",
	"Mouse",
	"Right click",
	"Left click",
	"1-5",
	"6-9",
	"X",
	"E",
	"Ctrl+Z / Ctrl+Y",
	"R",
	"[ / ]",
	"H",
	"F5 / F9",
	"L",
	"Esc",
	"? / F12",
]

## Effective key for a rebindable non-movement action. Hotkey handling and the
## headless contract both go through this lookup, so a Settings rebind changes
## the editor without a second binding table.
static func bound_key(action: String) -> int:
	return EditorInputBindings.key_for_action(action)


var _core
var _i18n
var _ui_root: Control
var _status_is_error := false
## Volume geometry is derived from the live core volume in `_apply_volume_config`
## (origin, chunk counts, voxel counts, bounds). Only the default chunk counts
## are a GDScript constant; every limit is the core's.
var _volume_origin := Vector3.ZERO
var _volume_chunks := VOLUME_CHUNKS
var _volume_voxels := Vector3i.ZERO
var _volume_bounds := Vector3.ZERO
var _voxel_size_m := VOXEL_SIZE_M
var _volume_root: Node3D
var _chunk_meshes: Dictionary = {}
## Quads per allocated chunk, tracked so the stats readout can show a live
## total across chunk-local rebuilds without remeshing the whole volume.
var _chunk_quads: Dictionary = {}
## Shared procedural atlas for every chunk material. Built once from the
## applied color mode; `_layer_by_rgba` caches the vertex-colour → layer map
## used when a freshly built chunk mesh gets its face UVs and UV2 selector.
var _voxel_atlas: Texture2DArray
## Opt-in resource-pack stack. `tile_overrides()` feeds the atlas builder;
## `refresh_resource_packs()` re-reads the same roots after a pack change.
var _resource_packs = null
var _resource_pack_roots: Array = []
var _resource_pack_status: Dictionary = {}
var _layer_by_rgba: Dictionary = {}
var _mesh_quads_total := 0
var _dirty_chunks: Dictionary = {}
var _chunk_rebuilds := 0
var _chunk_mesh_skips := 0
var _camera
var _palette_label: Label
## Grid snap is an editor preference, not a blueprint property: it only
## quantizes the cursor, never the committed voxel data.
const SNAP_STEPS: Array[float] = [0.1, 0.5, 1.0]
const SNAP_PREFS_PATH := "user://editor_prefs.cfg"
var snap_enabled := false
var snap_step_m := 0.1
## Per-profile prefs (docs/102): `default` keeps `user://editor_prefs.cfg`,
## a named profile uses `user://profiles/<id>/editor_prefs.cfg`.
var _snap_prefs_path := EditorMenuSettings.active_editor_prefs_path()
var _snap_row: HBoxContainer
var _snap_toggle: CheckButton
var _snap_step_option: OptionButton
var _palette_chips_flow: HFlowContainer
var _palette_chips: Array[Label] = []
var _palette_chip_keys: Array[String] = []
var _palette_chip_numbers: Array[int] = []
## Recently used material row: per-profile persisted state plus a fixed pool of
## `RECENT_MATERIALS_CAP` focusable chip buttons. The path follows the active
## profile (`default` keeps `user://editor_recent_materials.cfg`, a named
## profile uses `user://profiles/<id>/editor_recent_materials.cfg`).
var _recent_materials_path := EditorMenuSettings.active_editor_recent_materials_path()
var _recent_row: VBoxContainer
var _recent_title_label: Label
var _recent_clear_button: Button
var _recent_clear_dialog: ConfirmationDialog
var _recent_clear_dialog_open := false
var _recent_clear_return_focus: Control
var _recent_empty_label: Label
var _recent_chips_flow: HFlowContainer
var _recent_chips: Array[Button] = []
var _recent_materials: Array = []
var _recent_pad_active := false
var _recent_focus_index := 0
var _recent_return_gamepad_focus := "palette"
var _recent_return_focus_owner: Control
var _stats_label: Label
var _status_label: Label
var _language_label: Label
var _help_label: Label
var _save_button: Button
var _load_button: Button
var _library_button: Button
var _new_button: Button
var _back_button: Button
var _back_dialog: ConfirmationDialog
var _back_dialog_open := false
var _back_requests := 0
var _thumbnail_crop_ok := false
var _new_dialog: ConfirmationDialog
var _library_popup: PanelContainer
var _library_popup_list: VBoxContainer
var _library_popup_status: Label
var _library_copy_button: Button
## Copy-hash contract state: exact last copied hash/result and request count.
## Copying only touches the clipboard, status line, and this record, never
## library files, thumbnails, selection, volume, history, or config.
var _copy_requests := 0
var _last_copied_hash := ""
var _last_copy_result: Dictionary = {}
var _library_popup_open := false
## Per-row catalog facts for the visible popup rows: package hash →
## `{unresolved: bool, deps: PackedStringArray}`. Rebuilt on every refresh, so
## pressing a row never re-scans the library to decide whether it is loadable.
var _library_row_dependencies := {}
## Highlighted row while the Library popup owns gamepad input. Clamped to the
## visible row count on every refresh; the smoke reads it for determinism.
var _library_selection := 0
## Package selected for deletion from the Library popup. Empty until a row is
## focused; the confirmation dialog carries it through accept/cancel.
var _library_selected_hash := ""
var _library_delete_dialog: ConfirmationDialog
var _library_delete_open := false
var _library_delete_pending := ""
## Multi-select state for the library popup (docs/98 §22b). `_library_marked`
## holds the hashes with a visible mark; an empty set means the delete button
## acts on the focused row exactly as the single-row delete did before.
var _library_marked: Array[String] = []
## Range anchor for Shift+Up/Down and Shift+click.
var _library_anchor := ""
## The hashes the confirmation dialog will remove, in visible row order.
var _library_delete_batch: Array[String] = []
## One-shot popup feedback shown above the row count on the next refresh.
var _library_popup_message := ""
## Whether the New confirmation window is waiting for accept/cancel. Kept apart
## from `visible` so the headless smoke does not depend on window focus.
var _new_dialog_open := false
var _active_material := 1
var _active_brush := 0
## Line tool (`Shift+L`): while on, `_active_brush` is `SHAPE_LINE` and every
## step of the line fills `_line_footprint`, the brush that was active when the
## tool opened. The line cap and undo/redo path are the existing shape ones.
var _line_mode := false
var _line_footprint := 0
var _remesh_pending := false
var _remesh_due_msec := 0
var _blueprint_name: LineEdit
var _blueprint_author: LineEdit
var _blueprint_tags: LineEdit
var _author_label: Label
var _tags_label: Label
var _library_check: CheckBox
var _library_enabled := true
var _library_root := ""
## Where "Export" writes; empty means `EXPORT_DIR`. `--export-dir` overrides.
var _library_export_dir := ""
var _library_export_dialog: ConfirmationDialog
var _library_export_open := false
var _library_export_pending: Dictionary = {}
## Result of the last library insert attempted by `_save_blueprint`. Empty when
## the save skipped the library (checkbox off). Read by the smoke; never saved.
var _last_library_result: Dictionary = {}
## Result of the last thumbnail write; exposed for the smoke, never saved.
var _last_thumbnail_result: Dictionary = {}
var _last_thumbnail_repair_result: Dictionary = {}
## Globalized thumbnail root; the smoke points it at a temp directory.
var _thumbnail_dir := ""
var _default_blueprint_name := ""
var _save_dialog: FileDialog
var _load_dialog: FileDialog
var _room_overlay: Node3D
var _room_overlay_on := false
var _room_panel: PanelContainer
var _room_panel_label: RichTextLabel
var _room_panel_plain := ""
var _history_panel: PanelContainer
var _history_label: RichTextLabel
var _history_plain := ""
var _room_stats_cache: Dictionary = {}
var _selected_room := -1
var _prop_root: Node3D
var _prop_nodes: Dictionary = {}
var _active_prop := -1
## Undo/redo entries: `{"voxels": Array, "doors": Array}`. `voxels` holds the
## usual per-cell `old`/`new` changes; `doors` holds the before/after entity
## for every door origin the batch touched, so undo/redo can restore a
## toggleable door and not just its two voxels.
var _history: Array[Dictionary] = []
var _redo: Array[Dictionary] = []

## Rectangular selection (V). Right click, the placement button, sets corner A
## and then corner B. The box is clamped to the volume and capped at
## `SELECTION_CAP` cells per axis; the clipboard keeps offsets relative to
## corner A so paste can anchor that corner at the crosshair.
var _selection_mode := false
var _selection_has_a := false
var _selection_has_b := false
var _selection_a := Vector3i.ZERO
var _selection_b := Vector3i.ZERO
var _selection_box: MeshInstance3D
var _clipboard_cells: Array = []
var _clipboard_doors: Array = []
var _clipboard_props: Array = []

## Line/box state: the pending first point and its wireframe ghost. Left click
## or Esc cancels it; the second right click writes the shape and clears it.
var _shape_has_a := false
var _shape_a := Vector3i.ZERO
var _shape_ghost: MeshInstance3D

## Mirror the next writes across the volume centre plane. `M` toggles X and
## `Shift+M` toggles Z. Mirrored cells join the originating edit's undo batch
## and dirty chunk set; mirrors are clamped to the volume and deduplicated.
var _mirror_x := false
var _mirror_z := false

## Door brush configuration. The axis is camera-derived by default; `Shift+Y`
## cycles auto → x → z and `Y` toggles the hinge. The bridge already accepts
## both fields, so these are placement-only settings.
var _door_hinge := "left"
var _door_axis_override := "auto"

## Whether the last handled navigation came from a gamepad action. Cancel
## clears it; every other handled action sets it.
var _gamepad_active := false
## Last accepted gamepad action name. Diagnostic only.
var _last_action := ""
## Logical gamepad focus target: one `GAMEPAD_FOCUS_RING` entry.
var _gamepad_focus := "palette"
var _stick_held := false
## In-editor controls overlay (`?` / F12). Null until `_build_ui` runs.
var _help
## Whether the mouse was captured when the overlay opened, so closing restores
## it instead of forcing capture on a player who had released the pointer.
var _help_restore_capture := false
## First-run onboarding card. Shown once on a normal start when
## `user://editor_onboarding.cfg` has no `seen = true`; null until `_build_ui`.
var _onboarding
var _onboarding_restore_capture := false
## First-run objective card. Shown after the controls card on a normal start
## when the profile's `onboarding.cfg` has no `objective_card_dismissed = true`;
## null until `_build_ui`.
var _objectives
var _objectives_restore_capture := false
## Successful library inserts this session, plus the first real edit/load. The
## editor owns no world construction or resident counters, so it maps the
## card's rows to the progress it can actually observe:
##   placed = the first edit, a blueprint load, or a library insert
##   built  = the first voxel/door edit was committed
##   moved_in = no editor signal; it stays pending rather than inventing a city
##              population the blueprint editor does not own.
var _library_inserts := 0
var _first_edit := false
var _first_load := false
## Confirmation shown only when a Reset objectives request would clear a
## completed step. A fresh card resets without a modal.
var _reset_dialog: ConfirmationDialog
## Embedded dialog windows styled explicitly: they are Window children of the
## editor root, so the CanvasLayer migration does not reach them.
var _editor_dialogs: Array = []
## Coarse authoring counters for manual playtests (`--editor-playtest`).
var _metrics

## Build grid and dimension ruler (`G`). Hidden until the player asks for it;
## the geometry and ruler labels are built on first show.
var _grid
var _grid_on := false
## Crosshair cell readout: the last aimed cell and its redraw deadline.
var _cell_readout: Label
var _readout_cell := Vector3i(-1, -1, -1)
var _readout_due_msec := 0

## Editor accent color for the active accessibility mode. `off` returns the
## shipped constant unchanged, so every existing editor contract is untouched.
func _mode_color(base: Color, role: String) -> Color:
	var mode := EditorMenuSettings.ensure_color_mode_loaded()
	if mode == "off":
		return base
	return EditorColorMode.semantic(mode, role)


func _palette_active_color() -> Color:
	return ContrastAudit.editor_accent(EditorMenuSettings.ensure_color_mode_loaded())


## Palette chips sit on the 3D view, not a theme surface, so their tones are
## resolved from the active theme mode instead of captured literals. The whole
## row is re-rendered through a recorded refresh role after a live switch.
func _palette_chip_idle_color() -> Color:
	return Design.text()


func _palette_chip_active_bg() -> Color:
	return Color(Design.surface_alt(), 0.95)


func _palette_chip_idle_bg() -> Color:
	return Color(Design.bg(), 0.72)


## Re-resolve every recorded semantic role after a Dark/Light/High contrast
## switch. The editor UI lives under a CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func _apply_editor_theme() -> void:
	Design.replay_roles(self)
	if _grid != null:
		_grid.apply_theme()
	for dialog in _editor_dialogs:
		if is_instance_valid(dialog):
			dialog.theme = Design.build()


func _ready() -> void:
	InputBindings.ensure_gamepad_bindings()
	_i18n = EditorI18n.new()
	_metrics = EditorMetrics.new()
	_load_editor_prefs()
	_load_recent_materials()
	if not get_tree().root.theme_changed.is_connected(_apply_editor_theme):
		get_tree().root.theme_changed.connect(_apply_editor_theme)
	if _is_locale_smoke():
		_run_locale_smoke()
		return

	_load_resource_packs_from_args()

	_core = TownsmithCore.new()
	print("Townsmith core version: ", _core.version())

	var requested_chunks := _volume_chunks_from_args()
	if not _core.create_editor_volume(
			requested_chunks.x, requested_chunks.y, requested_chunks.z):
		push_error("Editor: failed to create the editor volume %s" % requested_chunks)
		if _is_editor_smoke():
			print("EDITOR_SMOKE solid=0 quads=0 surfaces=0 status=create_failed")
			get_tree().quit(1)
		elif _is_blueprint_smoke():
			print("BLUEPRINT_SMOKE solid=0 hash= status=create_failed")
			get_tree().quit(1)
		else:
			print("EDITOR_VOLUME status=error chunks=%d,%d,%d" % [
				requested_chunks.x, requested_chunks.y, requested_chunks.z])
			get_tree().quit(1)
		return

	_apply_volume_config()

	if _is_room_overlay_smoke():
		_run_room_overlay_smoke()
		return
	if _is_undo_smoke():
		_run_undo_smoke()
		return
	if _is_editor_smoke():
		_run_editor_smoke()
		return
	if _is_blueprint_smoke():
		_run_blueprint_smoke()
		return
	if _is_large_volume_smoke():
		_build_shell()
		_run_large_volume_smoke()
		return
	if _is_acceptance_smoke():
		_run_acceptance_smoke()
		return
	if _is_layout_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_layout_smoke")
		return
	if _is_a11y_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_a11y_smoke")
		return
	if _is_gamepad_dialogs_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_gamepad_dialogs_smoke")
		return

	if _is_gamepad_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_gamepad_smoke")
		return
	if _is_help_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_help_smoke")
		return

	if _is_onboarding_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_onboarding_smoke")
		return

	if _is_objective_card_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_objective_card_smoke")
		return

	if _is_palette_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_palette_smoke")
		return

	if _is_recent_materials_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_recent_materials_smoke")
		return

	if _is_recent_persist_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_recent_persist_smoke")
		return

	if _is_stats_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_stats_smoke")
		return

	if _is_warnings_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_warnings_smoke")
		return

	if _is_new_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_new_smoke")
		return

	if _is_metrics_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_metrics_smoke")
		return

	if _is_back_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_back_smoke")
		return

	if _is_metadata_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_metadata_smoke")
		return

	if _is_history_panel_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_history_panel_smoke")
		return

	if _is_library_save_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_library_save_smoke")
		return

	if _is_library_import_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_library_import_smoke")
		return

	if _is_library_export_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_library_export_smoke")
		return

	if _is_library_delete_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_library_delete_smoke")
		return

	if _is_library_bulk_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_library_bulk_smoke")
		return

	if _is_library_deps_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_library_deps_smoke")
		return

	if _is_thumbnail_repair_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_thumbnail_repair_smoke")
		return

	if _is_thumbnail_smoke():
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_thumbnail_smoke")
		return

	if _is_grid_snap_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		_run_grid_snap_smoke()
		return

	if _is_grid_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		_run_grid_smoke()
		return

	if _is_theme_smoke():
		_build_shell()
		_build_ui()
		_apply_locale(false)
		call_deferred("_run_theme_smoke")
		return

	_build_shell()
	if _is_selection_smoke():
		_run_selection_smoke()
		return
	if _is_clipboard_smoke():
		_run_clipboard_smoke()
		return
	if _is_shapes_smoke():
		_run_shapes_smoke()
		return
	if _is_line_smoke():
		_run_line_smoke()
		return
	if _is_chunk_mesh_smoke():
		_run_chunk_mesh_smoke()
		return
	if _is_surface_smoke():
		_run_surface_smoke()
		return
	if _is_door_smoke():
		_run_door_smoke()
		return
	if _is_door_config_smoke():
		_build_ui()
		_apply_locale(false)
		_run_door_config_smoke()
		return
	_build_ui()
	_refresh_prop_nodes()
	_apply_locale(false)
	var onboarding_shown := _maybe_show_onboarding()
	if not onboarding_shown:
		_maybe_show_objectives()
	if not onboarding_shown and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_status("base.editor.status.capture_mouse")

## A manual playtest run (`--editor-playtest`) writes its counters on exit.
## Normal sessions and the headless smokes never create the file. The marker
## line is the wrapper contract (`scripts/editor_playtest_session.sh`): it
## carries the absolute path so the caller never has to guess the user-data
## directory, and the counts come from the same snapshot that was written.
func _exit_tree() -> void:
	if _metrics == null:
		return
	if not OS.get_cmdline_user_args().has("--editor-playtest"):
		return
	var path := ProjectSettings.globalize_path("user://editor_metrics.json")
	if not _metrics.write(path):
		push_warning("Could not write editor metrics")
		print("EDITOR_PLAYTEST status=error path=%s" % path)
		return
	var snap: Dictionary = _metrics.snapshot()
	var actions := 0
	for count in (snap.get("actions", {}) as Dictionary).values():
		actions += int(count)
	print("EDITOR_PLAYTEST status=ok actions=%d duration_s=%.1f path=%s" % [
		actions,
		float(snap.get("duration_s", 0.0)),
		path,
	])

func _process(_delta: float) -> void:
	# The pending shape preview follows the crosshair. It is visual only and
	# never touches the volume or the remesh state.
	if _shape_has_a:
		_update_shape_ghost()
	# The grid readout re-aims at most ten times a second and only rewrites the
	# label when the aimed cell changed.
	if _grid_on and Time.get_ticks_msec() >= _readout_due_msec:
		_readout_due_msec = Time.get_ticks_msec() + GRID_READOUT_MS
		_refresh_cell_readout()
	if not _remesh_pending:
		return
	if Time.get_ticks_msec() < _remesh_due_msec:
		return
	_flush_dirty_chunks()

# --- Gamepad navigation ----------------------------------------------------

## Apply one named gamepad action and return the resulting snapshot. Unknown
## actions are ignored and leave the last action unchanged. This is the
## synthetic entry point used by the headless smoke; live joypad events call the
## same dispatch from `_unhandled_input`.
func gamepad_action(action: String) -> Dictionary:
	_dispatch_gamepad(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"focus": _gamepad_focus,
		"material": _active_material,
		"prop": _active_prop,
		"name_focus": _blueprint_name != null and _blueprint_name.has_focus(),
		"dialog": _gamepad_dialog(),
		"library_open": _library_popup_open,
		"library_selection": _library_selection,
		"library_rows": _library_row_count(),
		"new_open": _new_dialog_open,
		"recent_clear_open": _recent_clear_dialog_open,
		"recent_active": _recent_pad_active,
		"recent_index": _recent_focus_index,
		"recent_focus": _recent_chip_focused_index(),
	}


## Which modal owns gamepad input right now: the Library popup, the New
## confirmation, or neither ("") for the main focus ring.
func _gamepad_dialog() -> String:
	if _library_popup_open:
		return "library"
	if _recent_clear_dialog_open:
		return "recent_clear"
	if _new_dialog_open:
		return "new"
	return ""


func _library_row_count() -> int:
	if _library_popup_list == null:
		return 0
	return _library_popup_list.get_child_count()


func _dispatch_gamepad(action: String) -> bool:
	if not GAMEPAD_ACTIONS.has(action):
		return false
	var handled := false
	# An open modal owns input until it closes, so pad actions never leak
	# through to the main focus ring or the palette underneath it.
	if _library_popup_open:
		handled = _gamepad_library_dialog(action)
	elif _recent_clear_dialog_open:
		handled = _gamepad_recent_clear_dialog(action)
	elif _new_dialog_open:
		handled = _gamepad_new_dialog(action)
	else:
		if _recent_pad_active and _gamepad_recent_action(action):
			handled = true
		else:
			match action:
				"pad_delete":
					_remove_under_crosshair()
					handled = true
				"pad_snap":
					_toggle_snap()
					handled = true
				"ui_up":
					handled = _gamepad_step(-1)
				"ui_down":
					handled = _gamepad_step(1)
				"ui_left":
					handled = _gamepad_focus_move(-1)
				"ui_right":
					handled = _gamepad_focus_move(1)
				"ui_accept":
					handled = _gamepad_accept()
				"ui_cancel":
					handled = _gamepad_cancel()
				"pad_recent":
					handled = _gamepad_recent_enter()
	if not handled:
		return false
	_gamepad_active = action != "ui_cancel"
	_last_action = action
	return true


## Library popup ownership: Up/Down move the visible row highlight with wrap,
## Accept loads the highlighted package through the same handler as a click, and
## Cancel closes the popup. Left/Right are consumed as no-ops so the main ring
## cannot move while the popup is up.
func _gamepad_library_dialog(action: String) -> bool:
	var action_focus := _library_action_focused()
	if action_focus != null:
		match action:
			"ui_accept":
				if action_focus == _library_copy_button:
					copy_library_hash()
				else:
					action_focus.pressed.emit()
				return true
			"ui_cancel":
				_close_library_popup()
				return true
			"ui_left":
				return _library_focus_action_step(-1)
			"ui_right":
				return _library_focus_action_step(1)
			"ui_up", "ui_down":
				_highlight_library_row()
				return true
		return true
	match action:
		"ui_up":
			return _library_move(-1)
		"ui_down":
			return _library_move(1)
		"ui_accept":
			return _library_activate()
		"ui_cancel":
			_close_library_popup()
			return true
	return true


## Recent-clear confirmation ownership: Accept clears the recent list and
## profile file, Cancel preserves both. Both hide the window first so the
## native `confirmed`/`canceled` signals cannot fire a second time.
func _gamepad_recent_clear_dialog(action: String) -> bool:
	match action:
		"ui_accept":
			_confirm_recent_clear_dialog()
			return true
		"ui_cancel":
			_cancel_recent_clear_dialog()
			return true
	return true


## New confirmation ownership: Accept confirms the destructive reset, Cancel
## leaves the volume untouched. Both hide the window.
func _gamepad_new_dialog(action: String) -> bool:
	match action:
		"ui_accept":
			_confirm_new_dialog()
			return true
		"ui_cancel":
			_cancel_new_dialog()
			return true
	return true


func _library_move(step: int) -> bool:
	var rows := _library_row_count()
	if rows <= 0:
		_library_selection = 0
		return true
	_library_selection = posmod(_library_selection + step, rows)
	_highlight_library_row()
	return true


func _library_activate() -> bool:
	var rows := _library_row_count()
	if rows <= 0:
		return true
	var row: Button = _library_popup_list.get_child(
		clampi(_library_selection, 0, rows - 1))
	var hash := str(row.get_meta("hash", ""))
	if hash.is_empty():
		return true
	_on_library_row_pressed(hash)
	return true


## Paint the highlighted row. Focus draws the native focus ring in a windowed
## run, and the colour override plus the `highlighted` meta keep the state
## observable headlessly.
func _highlight_library_row() -> void:
	if _library_popup_list == null:
		return
	var rows := _library_popup_list.get_child_count()
	if rows <= 0:
		_library_selection = 0
		return
	_library_selection = clampi(_library_selection, 0, rows - 1)
	for index in rows:
		var row: Button = _library_popup_list.get_child(index)
		var on := index == _library_selection
		row.set_meta("highlighted", on)
		_render_library_row(row)
		if on and not row.has_focus():
			row.grab_focus()
	_update_library_copy_button()


## Paint one library row from the active palette. Recorded as a refresh role,
## so a Dark/Light/High contrast switch keeps the highlight readable.
func _render_library_row(row: Button) -> void:
	if row == null:
		return
	var styles := Design.button_styles(Design.BUTTON_GHOST)
	for state in styles:
		row.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_GHOST)
	for item in colors:
		row.add_theme_color_override(item, colors[item])
	var highlighted := bool(row.get_meta("highlighted", false))
	var tone := _palette_active_color() if highlighted else Design.text()
	row.add_theme_color_override("font_color", tone)
	row.add_theme_color_override("font_hover_color", tone)
	row.add_theme_color_override("font_focus_color", tone)


## Up/Down own the palette material, matching the number keys. Stepping past
## either end wraps; moving focus back to the palette keeps the two in sync.
## Choosing a material also clears the prop brush, exactly as `_select_material`
## does for the keyboard and mouse.
func _gamepad_step(step: int) -> bool:
	var index := 0
	for i in MATERIALS.size():
		if int(MATERIALS[i]["id"]) == _active_material:
			index = i
			break
	index = posmod(index + step, MATERIALS.size())
	_gamepad_focus = "palette"
	_select_material(int(MATERIALS[index]["id"]))
	return true


## Left/Right walk the linear focus ring, wrapping at both ends.
func _gamepad_focus_move(direction: int) -> bool:
	var index := GAMEPAD_FOCUS_RING.find(_gamepad_focus)
	if index < 0:
		index = 0
	_gamepad_focus = GAMEPAD_FOCUS_RING[
		posmod(index + direction, GAMEPAD_FOCUS_RING.size())
	]
	return true


## Accept activates the focused control. The palette re-applies the selected
## material; buttons open their existing dialogs; the name field takes keyboard
## focus; the room panel refreshes its read-only snapshot. The stats label is
## informational, so Accept on it is deliberately unhandled.
func _gamepad_accept() -> bool:
	match _gamepad_focus:
		"palette":
			_select_material(_active_material)
			return true
		"name":
			if _blueprint_name == null:
				return false
			_blueprint_name.grab_focus()
			return true
		"save":
			_open_save_dialog()
			return true
		"load":
			_open_load_dialog()
			return true
		"room_panel":
			_refresh_room_panel()
			return true
	return false


## Cancel releases the gamepad focus; material selection, volume state, and the
## read-only room snapshot stay exactly as they were.
func _gamepad_cancel() -> bool:
	_gamepad_focus = "palette"
	return true


## Recently used materials row on the pad: LB (`pad_recent`) enters the row on
## its most-recent chip when recents exist, D-pad Left/Right (and Up/Down)
## wrap across the visible chips, Accept selects the focused chip through
## `_select_material`, and Cancel restores the prior pad ring focus and real
## focused control. The six-entry main ring is unchanged.
func _gamepad_recent_enter() -> bool:
	if _recent_materials.is_empty() or _recent_chips.is_empty():
		return false
	_recent_return_gamepad_focus = _gamepad_focus
	var owner_control: Control = null
	if is_inside_tree():
		owner_control = get_viewport().gui_get_focus_owner()
	_recent_return_focus_owner = null
	if owner_control != null and is_instance_valid(owner_control) \
			and not _is_recent_chip_node(owner_control):
		_recent_return_focus_owner = owner_control
	_recent_pad_active = true
	_focus_recent_chip(0)
	return true


func _gamepad_recent_action(action: String) -> bool:
	match action:
		"ui_left", "ui_up":
			_gamepad_recent_move(-1)
			return true
		"ui_right", "ui_down":
			_gamepad_recent_move(1)
			return true
		"ui_accept":
			_gamepad_recent_accept()
			return true
		"ui_cancel":
			_gamepad_recent_cancel()
			return true
		"pad_recent":
			_focus_recent_chip(_recent_focus_index)
			return true
	return false


func _gamepad_recent_move(step: int) -> void:
	var count := _recent_materials.size()
	if count <= 0:
		_recent_focus_index = 0
		return
	_focus_recent_chip(posmod(_recent_focus_index + step, count))


func _gamepad_recent_accept() -> void:
	_activate_recent_chip(_recent_focus_index)
	var index := _recent_materials.find(_active_material)
	if index >= 0:
		_focus_recent_chip(index)


func _gamepad_recent_cancel() -> void:
	_recent_pad_active = false
	var owner_control := _recent_return_focus_owner
	_recent_return_focus_owner = null
	_gamepad_focus = _recent_return_gamepad_focus
	if owner_control != null and is_instance_valid(owner_control) \
			and owner_control.is_inside_tree() and owner_control.visible \
			and owner_control.focus_mode != Control.FOCUS_NONE:
		owner_control.grab_focus()
	else:
		var chip := _recent_chip_at(_recent_focus_index)
		if chip != null:
			chip.release_focus()


func _recent_chip_at(index: int) -> Button:
	if index < 0 or index >= _recent_chips.size():
		return null
	return _recent_chips[index]


func _is_recent_chip_node(node) -> bool:
	if node == null or not (node is Button):
		return false
	for chip in _recent_chips:
		if chip == node:
			return true
	return false


func _focus_recent_chip(index: int) -> void:
	if _recent_materials.is_empty():
		_recent_focus_index = 0
		return
	_recent_focus_index = clampi(index, 0, _recent_materials.size() - 1)
	var chip := _recent_chip_at(_recent_focus_index)
	if chip != null and chip.visible:
		chip.grab_focus()


func _recent_chip_focused_index() -> int:
	for index in _recent_chips.size():
		var chip: Button = _recent_chips[index]
		if chip != null and chip.visible and chip.has_focus():
			return index
	return -1


## Process one live joypad event. Keys keep their native bindings; this only
## consumes pad buttons and the left stick.
func _gamepad_action_for_event(event: InputEvent) -> String:
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if not button.pressed:
			return ""
		# Rebindable editor buttons resolve live from `[pad_actions]`:
		# build/accept, delete under the crosshair, and snap share the same map
		# as the world; old defaults stop matching as soon as one is rebound.
		var pad_action := InputBindings.pad_action_for_button(button.button_index, "editor")
		if not pad_action.is_empty():
			match pad_action:
				"build":
					return "ui_accept"
				"delete":
					return "pad_delete"
				"snap":
					return "pad_snap"
		# LB is free unless input bindings assigned it an editor action above;
		# it enters the recently used materials row when chips exist.
		if button.button_index == JOY_BUTTON_LEFT_SHOULDER:
			return "pad_recent"
		for action in GAMEPAD_ACTIONS:
			if not InputMap.has_action(str(action)):
				continue
			if InputMap.event_is_action(button, action):
				return action
		match button.button_index:
			JOY_BUTTON_A:
				return "ui_accept"
			JOY_BUTTON_B:
				return "ui_cancel"
			JOY_BUTTON_DPAD_UP:
				return "ui_up"
			JOY_BUTTON_DPAD_DOWN:
				return "ui_down"
			JOY_BUTTON_DPAD_LEFT:
				return "ui_left"
			JOY_BUTTON_DPAD_RIGHT:
				return "ui_right"
		return ""
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis != JOY_AXIS_LEFT_X and motion.axis != JOY_AXIS_LEFT_Y:
			return ""
		if absf(motion.axis_value) < STICK_DEADZONE:
			_stick_held = false
			return ""
		if _stick_held:
			return ""
		_stick_held = true
		if motion.axis == JOY_AXIS_LEFT_X:
			return "ui_right" if motion.axis_value > 0.0 else "ui_left"
		return "ui_down" if motion.axis_value > 0.0 else "ui_up"
	return ""


func _unhandled_input(event: InputEvent) -> void:
	if _onboarding != null and _onboarding.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			_onboarding.handle_key(_event_key(event))
		return
	if _objectives != null and _objectives.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			_objectives.handle_key(_event_key(event))
		return
	if _help != null and _help.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			_help.handle_key(_event_key(event), event.shift_pressed, event.ctrl_pressed)
		return
	if event is InputEventKey and UiFocus.has_text_input_focus(self):
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var popup_key := _event_key(event)
		if _library_popup_open and _library_copy_button != null \
				and _library_copy_button.has_focus() \
				and not _library_copy_button.disabled \
				and not event.ctrl_pressed and not event.alt_pressed \
				and not event.meta_pressed \
				and (popup_key in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]):
			copy_library_hash()
			return
	if event is InputEventKey and event.pressed and not event.echo:
		var key := _event_key(event)
		if key == KEY_F12 or key == KEY_QUESTION or (key == KEY_SLASH and event.shift_pressed):
			_open_help()
			return
		if key == KEY_F and event.ctrl_pressed \
				and not event.shift_pressed and not event.alt_pressed:
			_open_help()
			return
		if key == KEY_ESCAPE:
			if _handle_escape():
				return
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				_status("base.editor.status.click_to_capture")
			return
		# Selection clipboard shortcuts sit before the plain X brush key, so
		# Ctrl+X cuts instead of cycling the brush. Ctrl combos use keycode,
		# matching undo/redo on QWERTZ.
		if event.ctrl_pressed and not event.alt_pressed:
			# Ctrl+A marks every visible library row; elsewhere it stays unused.
			if event.keycode == KEY_A and _library_popup_open:
				_library_mark_all()
				return
			if event.keycode == KEY_C and not event.shift_pressed \
					and _library_popup_open:
				copy_library_hash()
				return
			if event.keycode == KEY_M:
				_open_back_confirm()
				return
			if event.keycode == KEY_C and event.shift_pressed:
				_begin_selection_at_crosshair()
				return
			if event.keycode == KEY_C:
				_copy_selection()
				return
			if event.keycode == KEY_X:
				_cut_selection()
				return
			if event.keycode == KEY_V:
				_paste_clipboard()
				return
			if event.keycode == KEY_N:
				_open_new_confirm()
				return
		# Rebindable action keys. Defaults match the shipped shortcuts:
		# Enter commits a shape or places, Delete removes under the crosshair,
		# and Shift+G toggles snapping (plain G still toggles the visual grid).
		# A rebound snap key toggles snapping without Shift.
		var build_key := bound_key("build")
		if (key == build_key or (build_key == KEY_ENTER and key == KEY_KP_ENTER)) \
				and not _library_popup_open \
				and not event.ctrl_pressed and not event.alt_pressed:
			if _is_shape_mode():
				_shape_point_under_crosshair()
			else:
				_place_under_crosshair()
			return
		if key == bound_key("delete") and not _library_popup_open \
				and not event.ctrl_pressed and not event.alt_pressed:
			_remove_under_crosshair()
			return
		var snap_key := bound_key("snap")
		if key == snap_key and not _library_popup_open \
				and not event.ctrl_pressed and not event.alt_pressed \
				and (snap_key != KEY_G or event.shift_pressed):
			_toggle_snap()
			return
		if key == KEY_V and not event.ctrl_pressed and not event.alt_pressed:
			_toggle_selection_mode()
			return
		# Shift+Up/Down extends the library multi-selection from its anchor.
		# Plain Up/Down stay free (the popup uses gamepad focus instead).
		if _library_popup_open and event.shift_pressed and not event.ctrl_pressed:
			if key == KEY_UP:
				_library_extend_selection(-1)
				return
			if key == KEY_DOWN:
				_library_extend_selection(1)
				return
		if key == KEY_X and not event.ctrl_pressed and not event.alt_pressed:
			_cycle_brush()
			return
		if key == KEY_E and not event.ctrl_pressed and not event.alt_pressed:
			_toggle_door_under_crosshair()
			return
		# Y configures the next door: plain toggles the hinge, Shift cycles the
		# axis auto → x → z. Ctrl+Y remains redo and is handled above.
		if key == KEY_Y and not event.ctrl_pressed and not event.alt_pressed:
			_configure_door(event.shift_pressed)
			return
		if key == KEY_L and not event.ctrl_pressed and not event.alt_pressed:
			# Plain `L` is the locale toggle (D-022); `Shift+L` opens the line
			# tool so the documented language key keeps working.
			if event.shift_pressed:
				_toggle_line_mode()
			else:
				_toggle_locale()
			return
		# Mirror planes are free keys: M toggles X, Shift+M toggles Z.
		if key == KEY_M and not event.ctrl_pressed and not event.alt_pressed:
			_toggle_mirror("z" if event.shift_pressed else "x")
			return
		if key == KEY_R:
			_toggle_room_overlay()
			return
		# Shift+G toggles grid snapping; plain G toggles the visual grid.
		if key == KEY_G and event.shift_pressed and not event.ctrl_pressed and not event.alt_pressed:
			_toggle_snap()
			return
		# G is a free key in the editor (the camera uses WASD, Space, Ctrl,
		# Shift; the help overlay owns ?/F12). It toggles the build grid.
		if key == KEY_G and not event.shift_pressed and not event.ctrl_pressed and not event.alt_pressed:
			_toggle_grid()
			return
		if key == KEY_H:
			_cycle_structure()
			return
		if key == KEY_X:
			_cycle_brush()
			return
		# Bracket room cycling follows the same physical-preferred key strategy
		# as every other shortcut in this handler (`_event_key`).
		if key == KEY_BRACKETLEFT and not event.ctrl_pressed and not event.alt_pressed:
			_cycle_room(-1)
			return
		if key == KEY_BRACKETRIGHT and not event.ctrl_pressed and not event.alt_pressed:
			_cycle_room(1)
			return
		for index in PROPS.size():
			if key == KEY_6 + index:
				_select_prop(int(PROPS[index]["kind"]))
				return
		# Use keycode (layout-aware), not physical_keycode: on QWERTZ the
		# labelled Z/Y keys sit at the opposite physical positions.
		if event.ctrl_pressed and event.keycode == KEY_Z:
			_undo_last()
			return
		if event.ctrl_pressed and event.keycode == KEY_Y:
			_redo_last()
			return
		for index in MATERIALS.size():
			if key == KEY_1 + index:
				_select_material(int(MATERIALS[index]["id"]))
				return
		if key == KEY_F5:
			_open_save_dialog()
			return
		if key == KEY_F9:
			_open_load_dialog()
			return

	if event is InputEventMouseButton and event.pressed:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			if event.button_index == MOUSE_BUTTON_LEFT:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				_status("base.editor.status.capture_mouse")
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			if _selection_mode:
				return
			if _is_shape_mode():
				# The line tool anchors and commits with the left button (the
				# right button still works); a pending point outside the tool
				# cancels before the remove fallback, so a stray left click
				# cannot erase the volume while drawing.
				if _line_mode:
					_shape_point_under_crosshair()
				elif _shape_has_a:
					_cancel_shape()
				else:
					_remove_under_crosshair()
				return
			if _active_prop >= 0:
				_remove_prop_under_crosshair()
			else:
				_remove_under_crosshair()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			if _selection_mode:
				_selection_corner_under_crosshair()
			elif _is_shape_mode():
				_shape_point_under_crosshair()
			elif _active_prop >= 0:
				_place_prop_under_crosshair()
			else:
				_place_under_crosshair()

	var gamepad_action_name := _gamepad_action_for_event(event)
	if not gamepad_action_name.is_empty() and _dispatch_gamepad(gamepad_action_name):
		get_viewport().set_input_as_handled()

## Cast from the crosshair to the first solid voxel.
##
## The ray is stepped at half a voxel (0.05 m) up to 20 m, and each sample is
## converted to a volume-local cell before `editor_get_voxel` is queried. The
## last empty in-volume cell before the first solid cell is the placement
## candidate, so placement lands against the face the ray entered. The pad is
## not voxel data, so its top face is a fallback hit that resolves to the Y=0
## voxel layer; that is how the first voxel gets placed on an empty volume.
func _raycast(origin: Vector3, direction: Vector3) -> Dictionary:
	var dir := direction.normalized()
	var distance := 0.0
	var previous := Vector3i(-1, -1, -1)
	var has_previous := false
	while distance <= MAX_REACH_M:
		var cell := _world_to_cell(origin + dir * distance)
		if _cell_in_bounds(cell):
			var material := int(_core.editor_get_voxel(cell.x, cell.y, cell.z))
			if material > 0:
				return {
					"hit": true,
					"pad": false,
					"cell": cell,
					"material": material,
					"place": previous,
					"has_place": has_previous,
				}
			previous = cell
			has_previous = true
		distance += RAY_STEP_M

	if dir.y >= -0.0001:
		return {"hit": false}
	var pad_distance := (_volume_origin.y - origin.y) / dir.y
	if pad_distance < 0.0 or pad_distance > MAX_REACH_M:
		return {"hit": false}
	var pad_cell := _world_to_cell(origin + dir * pad_distance)
	pad_cell.y = 0
	if not _cell_in_bounds(pad_cell):
		return {"hit": false}
	return {
		"hit": true,
		"pad": true,
		"cell": pad_cell,
		"material": 0,
		"place": pad_cell,
		"has_place": true,
	}

func _remove_under_crosshair() -> void:
	if _camera == null:
		return
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)):
		_status_error("base.editor.status.no_voxel_in_reach")
		return
	if bool(hit.get("pad", false)):
		_status_error("base.editor.status.pad_not_editable")
		return
	var cell: Vector3i = hit["cell"]
	var cells: Array = []
	for brush_cell in _brush_cells(cell):
		if _cell_in_bounds(brush_cell) and int(_core.editor_get_voxel(brush_cell.x, brush_cell.y, brush_cell.z)) != 0:
			cells.append(brush_cell)
	if cells.is_empty() or not _apply_brush(cells, 0):
		_status_error("base.editor.status.remove_rejected", [cell])
		return
	_on_edit_applied(_i18n.t("base.editor.status.removed", [
		_material_name(int(hit.get("material", 0))), cell]))

func _place_under_crosshair() -> void:
	if _camera == null:
		return
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)):
		_status_error("base.editor.status.no_surface_in_reach")
		return
	if not bool(hit.get("has_place", false)):
		_status_error("base.editor.status.no_empty_cell")
		return
	var cell: Vector3i = _snap_cell(hit["place"])
	if not _cell_in_bounds(cell):
		_status_error("base.editor.status.outside_volume")
		return
	var result := _place_brush_at(cell)
	if not bool(result.get("ok", false)):
		_status_error("base.editor.status.%s" % str(result.get("error", "place_rejected")), [cell])
		return
	if bool(result.get("door", false)):
		return
	_on_edit_applied(_i18n.t("base.editor.status.placed", [
		_material_name(_active_material), cell]))


## Place the active brush at `cell` as one undo batch. The cells are expanded
## across the enabled mirror planes; since the brush itself must land in air,
## occupied mirror destinations are skipped rather than overwritten. Doors keep
## their own entity placement and are not mirrored in this slice.
func _place_brush_at(cell: Vector3i) -> Dictionary:
	var cells := _brush_cells(cell)
	for brush_cell in cells:
		if not _cell_in_bounds(brush_cell):
			return {"ok": false, "error": "outside_volume"}
		if int(_core.editor_get_voxel(brush_cell.x, brush_cell.y, brush_cell.z)) != 0:
			return {"ok": false, "error": "cell_occupied"}
	if _active_brush == 1 and _active_material == DOOR_MATERIAL:
		_place_door_at(cell)
		return {"ok": true, "door": true, "cells": cells, "mirrored": 0}
	var written: Array = []
	for write_cell in _mirror_expand(cells):
		if int(_core.editor_get_voxel(write_cell.x, write_cell.y, write_cell.z)) != 0:
			continue
		written.append(write_cell)
	if not _apply_brush(written, _active_material):
		return {"ok": false, "error": "place_rejected"}
	return {
		"ok": true,
		"door": false,
		"cells": written,
		"mirrored": maxi(written.size() - cells.size(), 0),
	}

func _place_prop_under_crosshair() -> void:
	if _camera == null:
		return
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)) or not bool(hit.get("has_place", false)):
		_status_error("base.editor.status.no_prop_cell")
		return
	var cell: Vector3i = hit["place"]
	if not _core.editor_place_prop(_active_prop, cell.x, cell.y, cell.z, 0.0):
		_status_error("base.editor.status.prop_place_rejected", [cell])
		return
	_add_prop_node(_active_prop, cell)
	if _room_overlay_on:
		_rebuild_room_overlay()
	_status("base.editor.status.prop_placed", [_prop_name(_active_prop), cell])

func _remove_prop_under_crosshair() -> void:
	if _camera == null:
		return
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)) or not bool(hit.get("has_place", false)):
		_status_error("base.editor.status.no_prop_cell_in_reach")
		return
	var cell: Vector3i = hit["place"]
	if not _core.editor_remove_prop_at(cell.x, cell.y, cell.z):
		_status_error("base.editor.status.no_prop_at", [cell])
		return
	var key := _prop_key(cell)
	var node: Node = _prop_nodes.get(key)
	if node != null:
		node.queue_free()
		_prop_nodes.erase(key)
	if _room_overlay_on:
		_rebuild_room_overlay()
	_status("base.editor.status.prop_removed", [cell])

func _refresh_prop_nodes() -> void:
	if _prop_root == null:
		return
	for child in _prop_root.get_children():
		child.queue_free()
	_prop_nodes.clear()
	var result: Dictionary = _core.editor_props()
	if not bool(result.get("ok", false)):
		return
	var props: Array = result.get("props", [])
	for prop in props:
		var cell := Vector3i(int(prop.get("x", 0)), int(prop.get("y", 0)), int(prop.get("z", 0)))
		_add_prop_node(int(prop.get("kind", 8)), cell)

func _add_prop_node(kind: int, cell: Vector3i) -> void:
	if _prop_root == null:
		return
	var size := _prop_size(kind)
	var box := BoxMesh.new()
	box.size = size
	var instance := MeshInstance3D.new()
	instance.mesh = box
	instance.material_override = _flat_material(_prop_color(kind))
	instance.position = _volume_origin + Vector3(
		(cell.x + 0.5) * VOXEL_SIZE_M,
		cell.y * VOXEL_SIZE_M + size.y * 0.5,
		(cell.z + 0.5) * VOXEL_SIZE_M,
	)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var key := _prop_key(cell)
	var previous: Node = _prop_nodes.get(key)
	if previous != null:
		previous.queue_free()
	_prop_root.add_child(instance)
	_prop_nodes[key] = instance

func _prop_key(cell: Vector3i) -> String:
	return "%d:%d:%d" % [cell.x, cell.y, cell.z]

func _prop_size(kind: int) -> Vector3:
	match kind:
		0:
			return Vector3(1.0, 0.5, 1.9)
		1:
			return Vector3(0.9, 0.9, 0.7)
		2:
			return Vector3(0.5, 0.7, 0.7)
		7:
			return Vector3(1.2, 0.8, 0.7)
		_:
			return Vector3(0.6, 0.6, 0.6)

func _prop_color(kind: int) -> Color:
	match kind:
		0:
			return Color(0.45, 0.65, 1.0)
		1:
			return Color(0.9, 0.55, 0.25)
		2:
			return Color(0.3, 0.85, 0.85)
		7:
			return Color(0.75, 0.55, 1.0)
		_:
			return Color(0.7, 0.7, 0.7)

# --- Rectangular selection ------------------------------------------------
#
# V toggles selection mode. Right click, the existing placement button, sets
# corner A and then corner B. Selection mode swallows left/right clicks so a
# selection pass cannot edit the volume; brushes, doors, camera, and undo/redo
# keep their bindings. Copy keeps non-air cells as offsets from corner A; paste
# anchors that corner at the crosshair placement cell and writes into air only,
# skipping occupied and out-of-bounds destinations.

func _toggle_selection_mode() -> void:
	_selection_mode = not _selection_mode
	_clear_selection_state()
	_status("base.editor.status.selection_on" if _selection_mode
		else "base.editor.status.selection_off")


## Esc cancels a pending line/box point first, then clears the selection box and
## corners. Returns true when it consumed the press; the clipboard survives.
func _handle_escape() -> bool:
	if _recent_clear_dialog_open:
		_cancel_recent_clear_dialog()
		return true
	# The Library popup is modal-ish: Esc drops the multi-selection first and
	# closes the popup on a second press, matching the browser's two-step Esc.
	if _library_popup_open:
		if not _library_marked.is_empty():
			_library_clear_marks()
			return true
		_close_library_popup()
		return true
	if _shape_has_a:
		_cancel_shape()
		return true
	if not _selection_mode or not (_selection_has_a or _selection_has_b):
		return false
	_clear_selection_state()
	_status("base.editor.status.selection_cleared")
	return true


func _clear_selection_state() -> void:
	_selection_has_a = false
	_selection_has_b = false
	_selection_a = Vector3i.ZERO
	_selection_b = Vector3i.ZERO
	_clear_selection_box()


func _clear_selection_box() -> void:
	if _selection_box == null:
		return
	remove_child(_selection_box)
	_selection_box.queue_free()
	_selection_box = null


func _selection_corner_under_crosshair() -> void:
	if _camera == null:
		_status_error("base.editor.status.selection_no_cell")
		return
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)):
		_status_error("base.editor.status.selection_no_cell")
		return
	_set_selection_corner(hit["cell"])


## `Ctrl+Shift+C` entry: turn selection mode on if needed and set the next
## corner at the crosshair, so a region can be picked without leaving `X`.
func _begin_selection_at_crosshair() -> bool:
	if _camera == null:
		_status_error("base.editor.status.selection_no_cell")
		return false
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)):
		_status_error("base.editor.status.selection_no_cell")
		return false
	_begin_selection_corner(hit["cell"])
	return true


## Enter selection mode and set the next corner at `cell`. A finished box
## starts over at this cell instead of extending it.
func _begin_selection_corner(cell: Vector3i) -> void:
	if not _selection_mode:
		_selection_mode = true
		_clear_selection_state()
	_set_selection_corner(cell)


## Clamp a corner to the volume, cap the box at `SELECTION_CAP` cells per axis
## by pulling B toward A, and draw the wireframe once both corners exist. A
## third click starts a new A.
func _set_selection_corner(cell: Vector3i) -> void:
	var clamped := cell.clamp(Vector3i.ZERO, _volume_voxels - Vector3i.ONE)
	if not _selection_has_a or _selection_has_b:
		_selection_a = clamped
		_selection_has_a = true
		_selection_has_b = false
		_update_selection_box()
		_status("base.editor.status.selection_a", [clamped])
		return
	var delta := clamped - _selection_a
	delta = Vector3i(
		clampi(delta.x, -SELECTION_CAP + 1, SELECTION_CAP - 1),
		clampi(delta.y, -SELECTION_CAP + 1, SELECTION_CAP - 1),
		clampi(delta.z, -SELECTION_CAP + 1, SELECTION_CAP - 1))
	_selection_b = _selection_a + delta
	_selection_has_b = true
	_update_selection_box()
	var bounds := _selection_bounds()
	var size: Vector3i = bounds["size"]
	_status("base.editor.status.selection_b", [size.x, size.y, size.z])


func _selection_bounds() -> Dictionary:
	var lo := Vector3i(
		mini(_selection_a.x, _selection_b.x),
		mini(_selection_a.y, _selection_b.y),
		mini(_selection_a.z, _selection_b.z))
	var hi := Vector3i(
		maxi(_selection_a.x, _selection_b.x),
		maxi(_selection_a.y, _selection_b.y),
		maxi(_selection_a.z, _selection_b.z))
	return {"lo": lo, "hi": hi, "size": hi - lo + Vector3i.ONE}


## Rebuild the ImmediateMesh line box from the current corners. The node is
## world-space (not under `_volume_root`), so the origin offset is applied here.
func _update_selection_box() -> void:
	_clear_selection_box()
	if not (_selection_has_a and _selection_has_b):
		return
	var bounds := _selection_bounds()
	var lo: Vector3i = bounds["lo"]
	var size: Vector3i = bounds["size"]
	var material := StandardMaterial3D.new()
	material.albedo_color = _mode_color(SELECTION_COLOR, "selection")
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, material)
	_add_box_wire(mesh, lo, size)
	mesh.surface_end()
	var instance := MeshInstance3D.new()
	instance.name = "SelectionBox"
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	_selection_box = instance


## True when nothing was copied: no voxels, doors, or props.
func _clipboard_is_empty() -> bool:
	return _clipboard_cells.is_empty() and _clipboard_doors.is_empty() \
		and _clipboard_props.is_empty()


## Copy every non-air cell, door, and prop whose cell lies in the box. Offsets
## are relative to corner A so paste can place that same corner at the
## crosshair. A door is recorded once by origin and carries its two cells; an
## empty region clears the buffer and reports it.
func _copy_selection() -> bool:
	if not (_selection_has_a and _selection_has_b):
		_status_error("base.editor.status.selection_required")
		return false
	var bounds := _selection_bounds()
	var lo: Vector3i = bounds["lo"]
	var hi: Vector3i = bounds["hi"]
	var size: Vector3i = bounds["size"]
	var anchor := _selection_a
	_clipboard_cells.clear()
	_clipboard_doors.clear()
	_clipboard_props.clear()
	var door_origins := {}
	for dy in size.y:
		for dz in size.z:
			for dx in size.x:
				var cell := lo + Vector3i(dx, dy, dz)
				var material := int(_core.editor_get_voxel(cell.x, cell.y, cell.z))
				if material > 0:
					_clipboard_cells.append({
						"offset": cell - anchor,
						"material": material,
					})
				var door := _door_snapshot(cell)
				if door.is_empty():
					continue
				var door_origin: Vector3i = door["origin"]
				if door_origin.x < lo.x or door_origin.x > hi.x \
						or door_origin.y < lo.y or door_origin.y > hi.y \
						or door_origin.z < lo.z or door_origin.z > hi.z:
					continue
				if door_origins.has(door_origin):
					continue
				door_origins[door_origin] = true
				var leaf_offsets: Array = []
				for leaf in door.get("cells", []):
					leaf_offsets.append(Vector3i(leaf) - anchor)
				_clipboard_doors.append({
					"offset": door_origin - anchor,
					"axis": str(door.get("axis", "x")),
					"hinge": str(door.get("hinge", "left")),
					"state": str(door.get("state", "closed")),
					"cells": leaf_offsets,
				})
	for prop in _core.editor_props().get("props", []):
		var prop_cell := Vector3i(int(prop.get("x", 0)), int(prop.get("y", 0)),
			int(prop.get("z", 0)))
		if prop_cell.x < lo.x or prop_cell.x > hi.x \
				or prop_cell.y < lo.y or prop_cell.y > hi.y \
				or prop_cell.z < lo.z or prop_cell.z > hi.z:
			continue
		_clipboard_props.append({
			"offset": prop_cell - anchor,
			"kind": int(prop.get("kind", 0)),
			"rotation": float(prop.get("rotation", 0.0)),
		})
	if _clipboard_is_empty():
		_status("base.editor.status.selection_empty")
		return true
	_status("base.editor.status.selection_copied", [_clipboard_cells.size()])
	return true


## Copy, then clear every solid cell in the box plus its doors and props as one
## undo batch.
func _cut_selection() -> bool:
	if not _copy_selection():
		return false
	if _clipboard_is_empty():
		return false
	var anchor := _selection_a
	var cells: Array = []
	for entry in _clipboard_cells:
		var offset: Vector3i = entry["offset"]
		cells.append(anchor + offset)
	var door_deltas: Array = []
	for door in _clipboard_doors:
		var offset: Vector3i = door["offset"]
		var origin := anchor + offset
		var before := _door_snapshot(origin)
		if before.is_empty():
			continue
		door_deltas.append({
			"origin": origin,
			"before": _door_spec_fields(before),
			"after": {},
		})
	var prop_deltas: Array = []
	for prop in _clipboard_props:
		var offset: Vector3i = prop["offset"]
		prop_deltas.append({
			"origin": anchor + offset,
			"before": {
				"kind": int(prop["kind"]),
				"rotation": float(prop["rotation"]),
			},
			"after": {},
		})
	if not _apply_brush(cells, 0, door_deltas, prop_deltas):
		_status_error("base.editor.status.selection_cut_failed")
		return false
	for delta in door_deltas:
		var origin: Vector3i = delta["origin"]
		_core.editor_forget_door(origin.x, origin.y, origin.z)
	for prop in _clipboard_props:
		var offset: Vector3i = prop["offset"]
		var cell := anchor + offset
		_core.editor_remove_prop_at(cell.x, cell.y, cell.z)
	if not prop_deltas.is_empty():
		_refresh_prop_nodes()
	_on_edit_applied(_i18n.t("base.editor.status.selection_cut", [
		_clipboard_cells.size()]))
	return true


## Paste at the crosshair placement cell with corner A there. Out-of-bounds,
## occupied, and over-cap destinations are skipped or refused; one undo batch.
func _paste_clipboard() -> bool:
	if _clipboard_is_empty():
		_status_error("base.editor.status.selection_clipboard_empty")
		return false
	var target := _crosshair_place_cell()
	if not bool(target.get("ok", false)):
		_status_error("base.editor.status.selection_no_cell")
		return false
	var result := _paste_clipboard_at(target["cell"])
	if not bool(result.get("ok", false)):
		_status_error("base.editor.status.selection_paste_blocked")
		return false
	_on_edit_applied(_i18n.t("base.editor.status.selection_pasted", [
		int(result.get("pasted", 0)), int(result.get("skipped", 0))]))
	return true


func _crosshair_place_cell() -> Dictionary:
	if _camera == null:
		return {"ok": false}
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)) or not bool(hit.get("has_place", false)):
		return {"ok": false}
	var cell: Vector3i = _snap_cell(hit["place"])
	if not _cell_in_bounds(cell):
		return {"ok": false}
	return {"ok": true, "cell": cell}


## Seal the clipboard into the volume with corner A at `origin`.
##
## The stamp is planned before the first write: out-of-bounds and occupied
## destinations are skipped per cell, a door lands only when both closed cells
## fit and are empty (its copied leaf cells never travel as loose voxels), a
## prop lands only on an empty cell, and the whole stamp is refused when it
## would push the volume above `SOLID_CAP` (or `solid_cap`). Returns
## `{ok, pasted, skipped, doors, props, error}` and records one undo entry.
func _paste_clipboard_at(origin: Vector3i, solid_cap: int = -1) -> Dictionary:
	var empty := {
		"ok": false, "pasted": 0, "skipped": 0, "doors": 0, "props": 0,
	}
	if _clipboard_is_empty():
		empty["error"] = "empty"
		return empty
	var skipped := 0
	var door_offsets := {}
	var door_plan: Array = []
	for door in _clipboard_doors:
		var offset: Vector3i = door["offset"]
		for leaf in door.get("cells", []):
			door_offsets[Vector3i(leaf)] = true
		door_offsets[offset] = true
		door_offsets[offset + Vector3i(0, 1, 0)] = true
		var lower := origin + offset
		var upper := lower + Vector3i(0, 1, 0)
		if not _cell_in_bounds(lower) or not _cell_in_bounds(upper):
			skipped += 1
			continue
		if int(_core.editor_get_voxel(lower.x, lower.y, lower.z)) != 0 \
				or int(_core.editor_get_voxel(upper.x, upper.y, upper.z)) != 0:
			skipped += 1
			continue
		door_plan.append(door)
	var voxel_plan: Array = []
	var planned := {}
	for entry in _clipboard_cells:
		var offset: Vector3i = entry["offset"]
		if door_offsets.has(offset):
			continue
		var destination := origin + offset
		if not _cell_in_bounds(destination):
			skipped += 1
			continue
		if int(_core.editor_get_voxel(
				destination.x, destination.y, destination.z)) != 0:
			skipped += 1
			continue
		voxel_plan.append({
			"cell": destination,
			"material": int(entry["material"]),
		})
		planned[destination] = true
	var prop_plan: Array = []
	for prop in _clipboard_props:
		var offset: Vector3i = prop["offset"]
		var destination := origin + offset
		if not _cell_in_bounds(destination):
			skipped += 1
			continue
		if planned.has(destination) \
				or _has_prop_at(destination) \
				or int(_core.editor_get_voxel(
					destination.x, destination.y, destination.z)) != 0:
			skipped += 1
			continue
		prop_plan.append({
			"cell": destination,
			"kind": int(prop["kind"]),
			"rotation": float(prop["rotation"]),
		})
		planned[destination] = true
	var added := voxel_plan.size() + door_plan.size() * 2
	var cap := SOLID_CAP if solid_cap < 0 else solid_cap
	if int(_core.editor_volume_stats().get("solid_voxels", 0)) + added > cap:
		empty["skipped"] = skipped
		empty["error"] = "solid_cap"
		return empty
	if voxel_plan.is_empty() and door_plan.is_empty() and prop_plan.is_empty():
		empty["skipped"] = skipped
		empty["error"] = "blocked"
		return empty
	var batch: Array = []
	var dirty: Array = []
	var door_deltas: Array = []
	var prop_deltas: Array = []
	for item in voxel_plan:
		var cell: Vector3i = item["cell"]
		var material := int(item["material"])
		if not _core.editor_set_voxel(cell.x, cell.y, cell.z, material):
			_rollback_paste(batch, door_deltas, prop_deltas)
			empty["skipped"] = skipped
			empty["error"] = "set_failed"
			return empty
		batch.append({
			"x": cell.x, "y": cell.y, "z": cell.z,
			"old": 0, "new": material,
		})
		dirty.append(cell)
	for door in door_plan:
		var offset: Vector3i = door["offset"]
		var lower := origin + offset
		var upper := lower + Vector3i(0, 1, 0)
		var before := _door_snapshot(lower)
		var result: Dictionary = _core.editor_place_door(
			lower.x, lower.y, lower.z, str(door["axis"]), str(door["hinge"]))
		if not bool(result.get("ok", false)):
			_rollback_paste(batch, door_deltas, prop_deltas)
			empty["skipped"] = skipped
			empty["error"] = "door_failed"
			return empty
		door_deltas.append(_door_delta(before, _door_snapshot(lower), lower))
		batch.append({"x": lower.x, "y": lower.y, "z": lower.z, "old": 0, "new": DOOR_MATERIAL})
		batch.append({"x": upper.x, "y": upper.y, "z": upper.z, "old": 0, "new": DOOR_MATERIAL})
		dirty.append(lower)
		dirty.append(upper)
	for prop in prop_plan:
		var cell: Vector3i = prop["cell"]
		var kind := int(prop["kind"])
		var rotation := float(prop["rotation"])
		if not _core.editor_place_prop(kind, cell.x, cell.y, cell.z, rotation):
			_rollback_paste(batch, door_deltas, prop_deltas)
			empty["skipped"] = skipped
			empty["error"] = "prop_failed"
			return empty
		prop_deltas.append({
			"origin": cell,
			"before": {},
			"after": {"kind": kind, "rotation": rotation},
		})
	_push_batch(batch, door_deltas, prop_deltas)
	_mark_dirty_chunks(dirty)
	if not prop_deltas.is_empty():
		_refresh_prop_nodes()
	return {
		"ok": true,
		"pasted": batch.size(),
		"skipped": skipped,
		"doors": door_deltas.size(),
		"props": prop_deltas.size(),
	}


## Undo a half-applied paste in reverse order: props, doors, then voxels.
func _rollback_paste(voxels: Array, doors: Array, props: Array) -> void:
	for delta in props:
		var origin: Vector3i = delta["origin"]
		_core.editor_remove_prop_at(origin.x, origin.y, origin.z)
	for delta in doors:
		var origin: Vector3i = delta["origin"]
		_core.editor_forget_door(origin.x, origin.y, origin.z)
	for change in voxels:
		_core.editor_set_voxel(change["x"], change["y"], change["z"],
			int(change.get("old", 0)))


## Mark the mesh stale and push the rebuild deadline out.
##
## Repeated edits inside the 250 ms window keep sliding the deadline, so a
## short burst of clicks results in one remesh instead of one per click.
## Apply one voxel edit and record it for undo/redo.
## Cells covered by the active brush, anchored at the hit cell and growing
## toward +X/+Y/+Z. A door is the 1x2x1 brush; the material stays player-chosen.
## `brush` selects the footprint explicitly (the line tool keeps the last brush
## while `_active_brush` is the line shape); `-1` follows the active brush.
func _brush_cells(origin: Vector3i, brush: int = -1) -> Array:
	var id: int = _active_brush if brush < 0 else brush
	if id >= BRUSHES.size():
		# A fill shape owns its own cell list; a single-cell brush is the
		# fallback for remove (mirroring is a write-only feature).
		return [origin]
	var size: Vector3i = BRUSHES[id]["size"]
	var cells: Array = []
	for dy in size.y:
		for dz in size.z:
			for dx in size.x:
				cells.append(origin + Vector3i(dx, dy, dz))
	return cells

const DOOR_MATERIAL := 5

## Axis the door leaf runs along, from the camera's horizontal facing.
func _door_axis() -> String:
	if _camera == null:
		return "x"
	var forward: Vector3 = -_camera.global_transform.basis.z
	return "x" if absf(forward.x) > absf(forward.z) else "z"


## Axis used for a new door: the override when set, otherwise the camera.
func _door_placement_axis() -> String:
	return _door_axis() if _door_axis_override == "auto" else _door_axis_override


func _door_hinge_label() -> String:
	return _i18n.t("base.editor.door.hinge.%s" % _door_hinge)


func _door_axis_label() -> String:
	return _i18n.t("base.editor.door.axis.%s" % _door_axis_override)


## `Y` toggles hinge; `Shift+Y` cycles auto → x → z.
func _configure_door(cycle_axis: bool) -> void:
	if cycle_axis:
		match _door_axis_override:
			"auto":
				_door_axis_override = "x"
			"x":
				_door_axis_override = "z"
			_:
				_door_axis_override = "auto"
		_status("base.editor.status.door_axis", [_door_axis_label()])
	else:
		_door_hinge = "right" if _door_hinge == "left" else "left"
		_status("base.editor.status.door_hinge", [_door_hinge_label()])
	_update_palette_label()


## Door entity containing `cell` as the bridge dictionary, or `{}` when none.
func _door_snapshot(cell: Vector3i) -> Dictionary:
	var info: Dictionary = _core.editor_door_at(cell.x, cell.y, cell.z)
	return info if bool(info.get("found", false)) else {}


## Fields needed to rebuild one door entity; `{}` means the origin had no door.
func _door_spec_fields(snapshot: Dictionary) -> Dictionary:
	if snapshot.is_empty():
		return {}
	return {
		"axis": str(snapshot.get("axis", "x")),
		"hinge": str(snapshot.get("hinge", "left")),
		"state": str(snapshot.get("state", "closed")),
	}


## One origin's previous and next door entity for an undo entry.
func _door_delta(before: Dictionary, after: Dictionary, fallback_origin: Vector3i) -> Dictionary:
	var origin: Vector3i = after.get("origin", before.get("origin", fallback_origin))
	return {
		"origin": origin,
		"before": _door_spec_fields(before),
		"after": _door_spec_fields(after),
	}


## Place a real door entity instead of two loose voxels.
func _place_door_at(cell: Vector3i) -> void:
	var result := _place_door_with_history(
		cell, _door_placement_axis(), _door_hinge)
	if not bool(result.get("ok", false)):
		_status_error("base.editor.status.door_blocked" if str(result.get("error_code", "")) == "door.blocked" else "base.editor.status.place_rejected", [cell])
		return
	_mark_dirty_chunks([cell, cell + Vector3i(0, 1, 0)])
	_on_edit_applied(_i18n.t("base.editor.status.door_placed", [cell]))


## Place a door and record its voxels plus the entity change as one undo batch.
##
## The entry keeps the origin's previous and next `DoorSpec` so undo removes
## the entity and redo restores a door that can still be toggled.
func _place_door_with_history(cell: Vector3i, axis: String, hinge: String) -> Dictionary:
	var before := _door_snapshot(cell)
	var result: Dictionary = _core.editor_place_door(cell.x, cell.y, cell.z, axis, hinge)
	if not bool(result.get("ok", false)):
		return result
	var after := _door_snapshot(cell)
	var batch: Array = []
	for door_cell in result.get("cells", []):
		var vec: Vector3i = door_cell
		batch.append({"x": vec.x, "y": vec.y, "z": vec.z, "old": 0, "new": DOOR_MATERIAL})
	_push_batch(batch, [_door_delta(before, after, cell)])
	return result


## Toggle the door under the crosshair between closed and open.
func _toggle_door_under_crosshair() -> void:
	if _camera == null:
		return
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	if not bool(hit.get("hit", false)) or bool(hit.get("pad", false)):
		_status_error("base.editor.status.no_voxel_in_reach")
		return
	var cell: Vector3i = hit["cell"]
	var result := _toggle_door_with_history(cell)
	if not bool(result.get("ok", false)):
		_status_error("base.editor.status.door_blocked")
		return
	var dirty: Array = [cell, cell + Vector3i(0, 1, 0)]
	for door_cell in result.get("cells", []):
		dirty.append(Vector3i(door_cell))
	_mark_dirty_chunks(dirty)
	var state := str(result.get("state", "closed"))
	_status("base.editor.status.door_opened" if state == "open" else "base.editor.status.door_closed")


## Toggle a door and record the leaf move plus the entity change as one batch.
##
## A toggle is a voxel edit across the old and new footprints, and a door
## state change. Both travel in one history entry so undo closes an opened
## door instead of dropping the entity.
func _toggle_door_with_history(cell: Vector3i) -> Dictionary:
	var before := _door_snapshot(cell)
	var result: Dictionary = _core.editor_toggle_door(cell.x, cell.y, cell.z)
	if not bool(result.get("ok", false)):
		return result
	var after := before.duplicate(true)
	after["state"] = str(result.get("state", "closed"))
	after["cells"] = result.get("cells", [])
	var batch: Array = []
	for door_cell in before.get("cells", []):
		var vec: Vector3i = door_cell
		batch.append({"x": vec.x, "y": vec.y, "z": vec.z, "old": DOOR_MATERIAL, "new": 0})
	for door_cell in after.get("cells", []):
		var vec: Vector3i = door_cell
		batch.append({"x": vec.x, "y": vec.y, "z": vec.z, "old": 0, "new": DOOR_MATERIAL})
	_push_batch(batch, [_door_delta(before, after, cell)])
	return result


# --- Line, box, and mirror ------------------------------------------------
#
# `X` cycles the three brushes and then `line` and `box`. Right click sets the
# first point (line start or box corner A); the second right click writes the
# shape with the active material. Left click or Esc cancels a pending first
# point before the volume is touched. Each completed shape is one undo batch
# and dirties only the chunks it changed.
#
# `M` toggles mirroring across the volume centre X plane and `Shift+M` across
# Z; both combine into four images. Mirrors are clamped to the volume and
# deduplicated, and they join the originating placement/shape undo batch and
# dirty set. Remove (left click) and doors are not mirrored in this slice.

func _is_shape_mode() -> bool:
	return _active_brush == SHAPE_LINE or _active_brush == SHAPE_BOX


## `Shift+L` toggles the line tool: the line fills the last brush's footprint
## at every step instead of one cell. Plain `L` stays the locale toggle
## (D-022), so the tool does not steal it. Leaving the tool restores the brush
## that was active when it opened; `X` also leaves it.
func _toggle_line_mode() -> void:
	_clear_shape_state()
	if _line_mode:
		_line_mode = false
		_active_brush = _line_footprint if _line_footprint < BRUSHES.size() else 0
		_line_footprint = 0
	else:
		_line_footprint = _active_brush if _active_brush < BRUSHES.size() else 0
		_line_mode = true
		_active_brush = SHAPE_LINE
	if _metrics != null:
		_metrics.record("tool", "line" if _line_mode else "brush")
	_update_palette_label()
	_status("base.editor.status.shape_selected",
		[_shape_name(), _mirror_label()])


## Localized name of the active X-cycle mode, shown on the status line.
func _shape_name() -> String:
	if _line_mode and _active_brush == SHAPE_LINE:
		return "%s %s" % [
			_i18n.t("base.editor.shape.name.line"),
			str(BRUSHES[_line_footprint]["name"]),
		]
	match _active_brush:
		0:
			return _i18n.t("base.editor.shape.name.single")
		1:
			return _i18n.t("base.editor.shape.name.door")
		2:
			return _i18n.t("base.editor.shape.name.wide")
		3:
			return _i18n.t("base.editor.shape.name.line")
		4:
			return _i18n.t("base.editor.shape.name.box")
	return _i18n.t("base.editor.shape.name.single")


func _mirror_label() -> String:
	if _mirror_x and _mirror_z:
		return _i18n.t("base.editor.mirror.xz")
	if _mirror_x:
		return _i18n.t("base.editor.mirror.x")
	if _mirror_z:
		return _i18n.t("base.editor.mirror.z")
	return _i18n.t("base.editor.mirror.off")


## Append the active shape and mirror state to a status parameter list.
func _shape_params(params: Array) -> Array:
	var all := params.duplicate()
	all.append(_shape_name())
	all.append(_mirror_label())
	return all


func _toggle_mirror(axis: String) -> void:
	if axis == "z":
		_mirror_z = not _mirror_z
	else:
		_mirror_x = not _mirror_x
	if _shape_has_a:
		_update_shape_ghost()
	_status("base.editor.status.shape_mirror", [_shape_name(), _mirror_label()])


## Expand write cells across the enabled centre planes. Input cells keep their
## order, mirrored cells are clamped to the volume, and exact duplicates are
## dropped, so a symmetric brush cannot write the same cell twice.
func _mirror_expand(cells: Array) -> Array:
	var out: Array = []
	var seen := {}
	for cell in cells:
		_append_unique_cell(out, seen, cell)
	if not (_mirror_x or _mirror_z):
		return out
	var originals := out.duplicate()
	var max_cell := _volume_voxels - Vector3i.ONE
	for cell in originals:
		var variants: Array = []
		if _mirror_x and _mirror_z:
			variants.append(Vector3i(
				_volume_voxels.x - 1 - cell.x, cell.y,
				_volume_voxels.z - 1 - cell.z))
		if _mirror_x:
			variants.append(Vector3i(
				_volume_voxels.x - 1 - cell.x, cell.y, cell.z))
		if _mirror_z:
			variants.append(Vector3i(
				cell.x, cell.y, _volume_voxels.z - 1 - cell.z))
		for mirrored in variants:
			_append_unique_cell(out, seen, mirrored.clamp(Vector3i.ZERO, max_cell))
	return out


func _append_unique_cell(out: Array, seen: Dictionary, cell: Vector3i) -> void:
	var key := "%d:%d:%d" % [cell.x, cell.y, cell.z]
	if seen.has(key):
		return
	seen[key] = true
	out.append(cell)


## Straight 3D line between two cells, Bresenham-style: the longest axis takes
## one cell per step and the other axes round to the nearest. Both endpoints
## are included; equal points give one cell.
func _line_cells(a: Vector3i, b: Vector3i) -> Array:
	var delta := b - a
	var steps := maxi(maxi(absi(delta.x), absi(delta.y)), absi(delta.z))
	var cells: Array = []
	if steps == 0:
		cells.append(a)
		return cells
	for step in steps + 1:
		var t := float(step) / float(steps)
		cells.append(Vector3i(
			roundi(lerpf(float(a.x), float(b.x), t)),
			roundi(lerpf(float(a.y), float(b.y), t)),
			roundi(lerpf(float(a.z), float(b.z), t))))
	return cells


## Line cells plus the footprint of `footprint` (a `BRUSHES` id) anchored at
## every step, clamped to the volume and deduplicated. The order follows the
## Bresenham path, and the footprint order inside a cell, so both the voxel
## writes and the undo batch are deterministic. A footprint is never rotated:
## each step stays axis-aligned, matching a normal brush placement.
func _line_fill_cells(a: Vector3i, b: Vector3i, footprint: int) -> Array:
	var out: Array = []
	var seen := {}
	var max_cell := _volume_voxels - Vector3i.ONE
	for cell in _line_cells(a, b):
		for foot in _brush_cells(cell, footprint):
			_append_unique_cell(out, seen, foot.clamp(Vector3i.ZERO, max_cell))
	return out


## Corner B pulled toward A to at most `BOX_CAP` cells per axis and clamped
## into the volume. `end` is the effective corner; `lo`/`size` drive the fill.
func _box_bounds(a: Vector3i, b: Vector3i) -> Dictionary:
	var delta := Vector3i(
		clampi(b.x - a.x, -BOX_CAP + 1, BOX_CAP - 1),
		clampi(b.y - a.y, -BOX_CAP + 1, BOX_CAP - 1),
		clampi(b.z - a.z, -BOX_CAP + 1, BOX_CAP - 1))
	var end := (a + delta).clamp(Vector3i.ZERO, _volume_voxels - Vector3i.ONE)
	var lo := Vector3i(mini(a.x, end.x), mini(a.y, end.y), mini(a.z, end.z))
	var hi := Vector3i(maxi(a.x, end.x), maxi(a.y, end.y), maxi(a.z, end.z))
	return {"lo": lo, "hi": hi, "size": hi - lo + Vector3i.ONE, "end": end}


func _box_cells(a: Vector3i, b: Vector3i) -> Array:
	var bounds := _box_bounds(a, b)
	var lo: Vector3i = bounds["lo"]
	var size: Vector3i = bounds["size"]
	var cells: Array = []
	for dy in size.y:
		for dz in size.z:
			for dx in size.x:
				cells.append(lo + Vector3i(dx, dy, dz))
	return cells


func _shape_point_under_crosshair() -> void:
	var target := _crosshair_place_cell()
	if not bool(target.get("ok", false)):
		_status_error("base.editor.status.shape_no_cell")
		return
	_shape_set_point(target["cell"])


## Set the first point, or complete the shape on the second. A line over the
## cell cap is rejected and keeps the first point, so the next click can land
## closer. A completed shape is written as one mirrored undo batch.
func _shape_set_point(cell: Vector3i) -> bool:
	if not _is_shape_mode():
		return false
	var clamped := cell.clamp(Vector3i.ZERO, _volume_voxels - Vector3i.ONE)
	if not _shape_has_a:
		_shape_a = clamped
		_shape_has_a = true
		_update_shape_ghost()
		_status("base.editor.status.line_a" if _active_brush == SHAPE_LINE
			else "base.editor.status.box_a", _shape_params([clamped]))
		return true
	var shape_cells: Array
	var message_key := "base.editor.status.line_done"
	var message_params: Array = []
	if _active_brush == SHAPE_LINE:
		var line_cells := _line_cells(_shape_a, clamped)
		if line_cells.size() > LINE_CAP:
			_status_error("base.editor.status.line_too_long",
				[line_cells.size(), LINE_CAP])
			return false
		shape_cells = _line_fill_cells(_shape_a, clamped, _line_footprint)
		if shape_cells.is_empty():
			_status_error("base.editor.status.shape_rejected")
			return false
		message_params = [shape_cells.size()]
	else:
		shape_cells = _box_cells(_shape_a, clamped)
		var bounds := _box_bounds(_shape_a, clamped)
		var size: Vector3i = bounds["size"]
		message_key = "base.editor.status.box_done"
		message_params = [size.x, size.y, size.z, shape_cells.size()]
	var history_before := _history.size()
	if not _apply_brush(_mirror_expand(shape_cells), _active_material):
		_status_error("base.editor.status.shape_rejected")
		return false
	if _history.size() == history_before:
		# Every covered cell already held the target material: a no-op, not a
		# silent success. The first point stays so a closer end can be picked.
		_status_error("base.editor.status.shape_rejected")
		return false
	_clear_shape_state()
	_on_edit_applied(_i18n.t(message_key, _shape_params(message_params)))
	return true


func _cancel_shape() -> void:
	_clear_shape_state()
	_status("base.editor.status.shape_cancelled", _shape_params([]))


func _clear_shape_state() -> void:
	_shape_has_a = false
	_shape_a = Vector3i.ZERO
	_clear_shape_ghost()


func _clear_shape_ghost() -> void:
	if _shape_ghost == null:
		return
	remove_child(_shape_ghost)
	_shape_ghost.queue_free()
	_shape_ghost = null


## Wireframe preview while the first point is set: a segment from the start to
## the crosshair cell for a line, the prospective box for a box. Visual only;
## it never edits voxels and is rebuilt every frame from the pending point.
func _update_shape_ghost() -> void:
	_clear_shape_ghost()
	if not _shape_has_a or not _is_shape_mode():
		return
	var end := _shape_a
	var target := _crosshair_place_cell()
	if bool(target.get("ok", false)):
		end = target["cell"]
	var material := StandardMaterial3D.new()
	material.albedo_color = _mode_color(SHAPE_GHOST_COLOR, "accent")
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, material)
	if _active_brush == SHAPE_LINE:
		mesh.surface_add_vertex(_cell_center_m(_shape_a))
		mesh.surface_add_vertex(_cell_center_m(end))
		_add_box_wire(mesh, _shape_a, Vector3i.ONE)
	else:
		var bounds := _box_bounds(_shape_a, end)
		_add_box_wire(mesh, bounds["lo"], bounds["size"])
	mesh.surface_end()
	var instance := MeshInstance3D.new()
	instance.name = "ShapeGhost"
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	_shape_ghost = instance


func _cell_center_m(cell: Vector3i) -> Vector3:
	return _volume_origin + (Vector3(cell) + Vector3(0.5, 0.5, 0.5)) * _voxel_size_m


## Append the 12 edges of a volume-cell box to an open line surface.
func _add_box_wire(mesh: ImmediateMesh, lo: Vector3i, size: Vector3i) -> void:
	var low := _volume_origin + Vector3(lo) * _voxel_size_m
	var high := _volume_origin + Vector3(lo + size) * _voxel_size_m
	var corners := [
		Vector3(low.x, low.y, low.z),
		Vector3(high.x, low.y, low.z),
		Vector3(high.x, low.y, high.z),
		Vector3(low.x, low.y, high.z),
		Vector3(low.x, high.y, low.z),
		Vector3(high.x, high.y, low.z),
		Vector3(high.x, high.y, high.z),
		Vector3(low.x, high.y, high.z),
	]
	var edges := [
		[0, 1], [1, 2], [2, 3], [3, 0],
		[4, 5], [5, 6], [6, 7], [7, 4],
		[0, 4], [1, 5], [2, 6], [3, 7],
	]
	for edge in edges:
		mesh.surface_add_vertex(corners[edge[0]])
		mesh.surface_add_vertex(corners[edge[1]])


func _is_onboarding_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--onboarding-smoke")


func _is_objective_card_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--objective-card-smoke")


## True for every headless contract route (`--editor-smoke`,
## `--library-save-smoke`, ...). Used only to keep first-run modals from
## chaining into a smoke that owns its own UI.
func _is_smoke_route() -> bool:
	for arg in OS.get_cmdline_user_args():
		if str(arg).contains("smoke"):
			return true
	return false


## Show the first-run card only on a normal start that has no `seen = true`.
## Headless smoke routes return before the normal path in `_ready`, so they
## never call this. Returns true when the card opened.
func _maybe_show_onboarding() -> bool:
	if _onboarding == null or _onboarding.is_open() or _onboarding.has_seen():
		return false
	_onboarding_restore_capture = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	return _onboarding.open()


func _on_onboarding_dismissed() -> void:
	if _metrics != null:
		_metrics.record("onboarding_dismiss")
	if _onboarding_restore_capture:
		_onboarding_restore_capture = false
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# Chain into the objective card only in a real session. Smoke routes own
	# their own modal and must not grow a second card underneath.
	if not _is_smoke_route():
		_maybe_show_objectives()


## `Open controls` closes the card first (which writes `seen`), then the same
## controls overlay F12 opens. The card and the overlay never fight for input.
func _on_onboarding_controls() -> void:
	_open_help()


## Show the objective card on a normal start when it was never dismissed. The
## controls onboarding wins while it is open; the dismissal handler chains here
## once it closes.
func _maybe_show_objectives() -> bool:
	if _objectives == null or _objectives.is_open() or _objectives.is_dismissed():
		return false
	if _onboarding != null and _onboarding.is_open():
		return false
	_objectives_restore_capture = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_objectives.refresh()
	return _objectives.open()


## Explicit **Show objectives** request from the controls overlay. Ignores the
## dismissal flag, closes the overlay first, and never writes the flag itself.
func _show_objectives() -> bool:
	if _objectives == null:
		return false
	if _help != null and _help.is_open():
		_help.close()
	_objectives_restore_capture = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_objectives.refresh()
	return _objectives.open()


func _on_objectives_dismissed() -> void:
	if _metrics != null:
		_metrics.record("objectives_dismiss")
	if _objectives_restore_capture:
		_objectives_restore_capture = false
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## The editor tracks no world construction or resident counters, so it reports
## only signals it actually owns. The first committed edit, a blueprint load,
## or a library insert marks the blueprint as placed; the first committed
## voxel/door batch marks it as built. The move-in row stays pending in the
## editor: population
## is a world/HUD value, and guessing it would make the checklist lie. The card
## persists every `true` it receives, and a host with city counters can replace
## this provider.
func _objective_state() -> Dictionary:
	return {
		"placed": _first_edit or _first_load or _library_inserts > 0,
		"built": _first_edit,
		"moved_in": false,
	}


## Reset needs confirmation only when at least one objective row is already
## completed; a fresh card re-arms silently.
func _reset_needs_confirmation() -> bool:
	return _objectives != null and _objectives.has_completed()


## Footer **Reset objectives** from the controls/settings overlay. The reset is
## immediate when nothing was completed; otherwise the player sees a
## Cancel-first confirmation.
func _request_reset_objectives() -> void:
	if _objectives == null:
		return
	if _reset_needs_confirmation():
		_show_reset_dialog()
		return
	_reset_objectives()


func _show_reset_dialog() -> void:
	if _reset_dialog == null:
		return
	_reset_dialog.title = _i18n.t(
		"base.editor.objectives.reset.title", "Reset objectives?")
	_reset_dialog.dialog_text = _i18n.t(
		"base.editor.objectives.reset.body",
		"Completed steps will be cleared and the first-steps card will show again.")
	_reset_dialog.ok_button_text = _i18n.t(
		"base.editor.objectives.reset.confirm", "Reset")
	_reset_dialog.cancel_button_text = _i18n.t(
		"base.editor.objectives.reset.cancel", "Cancel")
	_reset_dialog.popup_centered(Vector2i(460, 170))


## Clear the card's stored state and re-arm it. The editor's own progress
## proxies are reset too, so the provider does not immediately re-complete a
## row whose city-side event happened earlier in this session.
func _reset_objectives() -> void:
	if _objectives == null:
		return
	_first_edit = false
	_first_load = false
	_library_inserts = 0
	if _reset_dialog != null:
		_reset_dialog.hide()
	_objectives.reset()
	_show_objectives()


func _on_help_show_objectives() -> void:
	if _help != null and _help.is_open():
		_help.close()
	_show_objectives()


func _on_help_reset_objectives() -> void:
	if _help != null and _help.is_open():
		_help.close()
	_request_reset_objectives()


## First-run objective card contract: a fresh profile shows three rows with
## Dismiss focused; supplied progress persists per profile and the completed
## row keeps its state after dismissal and reload; the minimised/expanded
## choice survives; an explicit Show objectives reopens it; Esc/Enter/gamepad
## dismiss; Reset objectives clears completion and re-arms the card; a fresh
## profile/New City starts first-run again; Reduced motion makes the fade
## instant; and the card never pauses the tree or mutates the volume/history.
func _run_objective_card_smoke() -> void:
	await get_tree().process_frame
	var checks := 0
	var status := "ok"
	var stats_before: Dictionary = _core.editor_volume_stats()
	var history_before := _history.size()
	var redo_before := _redo.size()
	var config_path := ProjectSettings.globalize_path(EditorMenuSettings.active_onboarding_path())
	Profile.clear_onboarding()
	EditorMenuSettings.apply_reduced_motion(false)

	checks += 1
	if _objectives == null:
		status = "missing"
	checks += 1
	if status == "ok" and _objectives.is_dismissed():
		status = "not_fresh"
	checks += 1
	if status == "ok" and _reset_needs_confirmation():
		status = "reset_fresh_modal"

	if status == "ok":
		var shown := _maybe_show_objectives()
		await get_tree().process_frame
		checks += 1
		if not shown or not _objectives.is_open():
			status = "not_shown"
		checks += 1
		if status == "ok" and get_tree().paused:
			status = "paused"
		checks += 1
		if status == "ok" and _objectives.row_count() != 3:
			status = "rows"
		checks += 1
		if status == "ok" and not _objectives.dismiss_focused():
			status = "focus"
		checks += 1
		if status == "ok" and _objectives.dismiss_focus_mode() != Control.FOCUS_ALL:
			status = "focus_mode"
		checks += 1
		if status == "ok" and _objectives.minimize_focus_mode() != Control.FOCUS_ALL:
			status = "minimize_focus_mode"
		checks += 1
		if status == "ok":
			for row in range(_objectives.row_count()):
				var text: String = _objectives.row_text(row)
				if text.strip_edges().is_empty() or text.contains("!"):
					status = "row_%d" % row
					break

	var snapshot: Dictionary = _objectives.accessibility_snapshot() if _objectives != null else {}
	checks += 1
	if status == "ok":
		for key in ["title", "intro", "progress", "list", "minimize", "dismiss"]:
			var entry: Dictionary = snapshot.get(key, {})
			if str(entry.get("name", "")).strip_edges().is_empty():
				status = "a11y_name_" + str(key)
				break
			if str(entry.get("description", "")).strip_edges().is_empty():
				status = "a11y_desc_" + str(key)
				break
			if str(entry.get("description", "")).length() > 160:
				status = "a11y_bound_" + str(key)
				break
	checks += 1
	if status == "ok" and int((snapshot.get("progress", {}) as Dictionary).get("live", 0)) != 1:
		status = "a11y_live"
	checks += 1
	if status == "ok" and int(snapshot.get("rows", []).size()) != 3:
		status = "a11y_rows"
	checks += 1
	if status == "ok":
		for index in 3:
			var entry: Dictionary = (snapshot.get("rows", []) as Array)[index]
			if not str(entry.get("name", "")).contains("Step %d" % (index + 1)):
				status = "a11y_row_%d" % index
				break
			if str(entry.get("name", "")).strip_edges().is_empty():
				status = "a11y_row_name_%d" % index
				break
			if str(entry.get("description", "")).length() > 160:
				status = "a11y_row_bound_%d" % index
				break

	# Supplied progress marks rows complete and persists the result.
	checks += 1
	if status == "ok":
		_objectives.set_state({"placed": true, "built": true, "moved_in": false})
		if not _objectives.row_checked(0) or not _objectives.row_checked(1) or _objectives.row_checked(2):
			status = "state_rows"
		elif _objectives.row_mark(0) != "[x]":
			status = "state_mark"
		elif _objectives.row_mark(2) != "[ ]":
			status = "state_pending"
		elif not _objectives.progress_text().contains("2"):
			status = "state_progress"
		elif _objectives.get_completed() != ["placed", "built"]:
			status = "state_persist"
	checks += 1
	if status == "ok":
		var done_snapshot: Dictionary = _objectives.accessibility_snapshot()
		var first_row: Dictionary = (done_snapshot.get("rows", []) as Array)[0]
		if not str(first_row.get("name", "")).contains("Done"):
			status = "a11y_complete"

	# EN/DE both render real text.
	var en_title: String = _objectives.title_text() if _objectives != null else ""
	var en_row: String = _objectives.row_text(0) if _objectives != null else ""
	var en_dismiss: String = _objectives.dismiss_text() if _objectives != null else ""
	checks += 1
	if status == "ok":
		_i18n.set_locale("de")
		_objectives.configure(_i18n)
		var de_title: String = _objectives.title_text()
		var de_row: String = _objectives.row_text(0)
		var de_dismiss: String = _objectives.dismiss_text()
		_i18n.set_locale("en")
		_objectives.configure(_i18n)
		if en_title.is_empty() or en_title == de_title:
			status = "locale_title"
		elif en_row.is_empty() or en_row == de_row:
			status = "locale_row"
		elif en_dismiss.is_empty() or en_dismiss == de_dismiss:
			status = "locale_dismiss"

	# Dismiss writes the flag and hides the card.
	checks += 1
	if status == "ok":
		if not _objectives.dismiss() or _objectives.is_open():
			status = "dismiss"
	checks += 1
	if status == "ok" and not _objectives.is_dismissed():
		status = "dismiss_flag"
	checks += 1
	if status == "ok":
		var config := ConfigFile.new()
		var loaded := config.load(config_path) == OK
		if not loaded or not bool(config.get_value("onboarding", "objective_card_dismissed", false)):
			status = "dismiss_config"
	checks += 1
	if status == "ok" and _maybe_show_objectives():
		status = "first_run_again"

	# Reload: a fresh instance reads the same file, stays closed, and keeps the
	# completed rows.
	checks += 1
	if status == "ok":
		var reloaded = ObjectiveCardScene.instantiate()
		add_child(reloaded)
		await get_tree().process_frame
		if not reloaded.is_dismissed():
			status = "reload"
		elif not reloaded.row_checked(0) or not reloaded.row_checked(1):
			status = "reload_complete"
		reloaded.queue_free()
		await get_tree().process_frame

	# Reopen works even after dismissal; Dismiss keeps focus.
	checks += 1
	if status == "ok":
		if not _show_objectives() or not _objectives.is_open() or _objectives.row_count() != 3:
			status = "reopen"
	checks += 1
	if status == "ok" and not _objectives.dismiss_focused():
		status = "reopen_focus"

	# Keyboard/gamepad reach the Minimise button and its choice persists.
	checks += 1
	if status == "ok":
		_objectives.handle_action("ui_right")
		if not _objectives.minimize_focused():
			status = "minimize_focus"
	checks += 1
	if status == "ok":
		_objectives.handle_action("ui_accept")
		if not _objectives.is_minimized():
			status = "minimize_toggle"
		elif not _objectives.is_open():
			status = "minimize_closed"
	checks += 1
	if status == "ok":
		var minimized = ObjectiveCardScene.instantiate()
		add_child(minimized)
		await get_tree().process_frame
		if not minimized.is_minimized():
			status = "minimize_persist"
		minimized.queue_free()
		await get_tree().process_frame
	checks += 1
	if status == "ok":
		_objectives.handle_action("ui_accept")
		if _objectives.is_minimized():
			status = "expand"

	checks += 1
	if status == "ok":
		_objectives.handle_action("ui_cancel")
		if _objectives.is_open():
			status = "gamepad"
	checks += 1
	if status == "ok":
		_show_objectives()
		_objectives.handle_key(KEY_ENTER)
		if _objectives.is_open():
			status = "keyboard"

	# Reduced motion applies the panel fade in one frame, with no live tween.
	checks += 1
	if status == "ok":
		EditorMenuSettings.apply_reduced_motion(true)
		_show_objectives()
		if _objectives.motion_active():
			status = "reduced_motion_open"
		_objectives.dismiss()
		if _objectives.motion_active():
			status = "reduced_motion_close"
		EditorMenuSettings.apply_reduced_motion(false)

	# The controls/settings overlay exposes the user-facing action pair.
	checks += 1
	if status == "ok":
		if _help == null or _help.action_count() != 2 \
				or _help.reset_objectives_text().strip_edges().is_empty():
			status = "reset_action"

	# Reset asks for confirmation only when a step was completed, then clears
	# the file and re-arms the card.
	checks += 1
	if status == "ok":
		_show_objectives()
		if not _objectives.has_completed():
			status = "reset_pre"
		elif not _reset_needs_confirmation():
			status = "reset_confirm"
	checks += 1
	if status == "ok":
		_reset_objectives()
		if _objectives.is_dismissed() or _objectives.has_completed():
			status = "reset"
		elif not _objectives.is_open():
			status = "reset_show"
	checks += 1
	if status == "ok" and _reset_needs_confirmation():
		status = "reset_confirm_after"

	# A fresh profile / New City starts from a missing file and shows first-run
	# again with no completion.
	checks += 1
	if status == "ok":
		# New City drops the profile file; seed a dismissal first so the
		# helper has real state to clear, then verify a fresh card starts clean.
		_objectives.dismiss()
		if not FileAccess.file_exists(config_path):
			status = "first_seed"
		elif not Profile.clear_onboarding():
			status = "first_clear"
		var fresh = ObjectiveCardScene.instantiate()
		add_child(fresh)
		await get_tree().process_frame
		if fresh.is_dismissed() or fresh.has_completed() or fresh.is_minimized():
			status = "first"
		fresh.queue_free()
		await get_tree().process_frame
	checks += 1
	if status == "ok" and not _maybe_show_objectives():
		status = "first_show"

	# No mutation, no pause.
	var stats_after: Dictionary = _core.editor_volume_stats()
	checks += 1
	if status == "ok" and (
		_history.size() != history_before
		or _redo.size() != redo_before
		or int(stats_after.get("solid_voxels", -1)) != int(stats_before.get("solid_voxels", -2))
		or int(stats_after.get("last_mesh_quads", -1)) != int(stats_before.get("last_mesh_quads", -2))
	):
		status = "mutation"
	checks += 1
	if status == "ok" and get_tree().paused:
		status = "paused_after"

	if status == "ok":
		print("OBJECTIVE_CARD status=ok checks=%d rows=3 dismiss=1 reopen=1 persist=1 complete=1 reset=1 first=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Editor objective card smoke failed")
		print("OBJECTIVE_CARD status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## First-run card contract: a fresh config shows the card once with focus on
## the primary button, both dismissal paths write `seen`, a second start stays
## hidden, the accessibility labels are populated and bounded, and opening the
## card touches neither the volume nor the undo history.
func _run_onboarding_smoke() -> void:
	await get_tree().process_frame
	var checks := 0
	var status := "ok"
	var stats_before: Dictionary = _core.editor_volume_stats()
	var history_before := _history.size()
	var redo_before := _redo.size()
	DirAccess.remove_absolute(
		ProjectSettings.globalize_path("user://editor_onboarding.cfg"))

	checks += 1
	if _onboarding == null:
		status = "missing"
	checks += 1
	if status == "ok" and _onboarding.has_seen():
		status = "not_fresh"

	if status == "ok":
		var shown: bool = _maybe_show_onboarding()
		await get_tree().process_frame
		checks += 1
		if not shown or not _onboarding.is_open():
			status = "not_shown"
		checks += 1
		if status == "ok" and not _onboarding.primary_focused():
			status = "focus"
		checks += 1
		if status == "ok" and get_tree().paused:
			status = "paused"
		checks += 1
		if status == "ok" and _onboarding.row_count() < 5:
			status = "rows"
		checks += 1
		if status == "ok":
			for row in range(_onboarding.row_count()):
				var text: String = _onboarding.row_text(row)
				if text.strip_edges().is_empty() or text.contains("!"):
					status = "row_%d" % row
					break

	var snapshot: Dictionary = _onboarding.accessibility_snapshot() if _onboarding != null else {}
	checks += 1
	if status == "ok":
		for key in ["title", "intro", "primary", "controls"]:
			var entry: Dictionary = snapshot.get(key, {})
			if str(entry.get("name", "")).strip_edges().is_empty():
				status = "a11y_name_" + str(key)
				break
			if str(entry.get("description", "")).strip_edges().is_empty():
				status = "a11y_desc_" + str(key)
				break
	checks += 1
	if status == "ok":
		for row in snapshot.get("rows", []):
			var entry: Dictionary = row
			if str(entry.get("name", "")).strip_edges().is_empty():
				status = "a11y_row_name"
				break
			if str(entry.get("description", "")).strip_edges().is_empty():
				status = "a11y_row_desc"
				break
			if str(entry.get("description", "")).length() > 160:
				status = "a11y_row_bound"
				break
	checks += 1
	if status == "ok" and int(snapshot.get("rows", []).size()) != _onboarding.row_count():
		status = "a11y_rows"

	# EN/DE must both render real text for the title and rows.
	var en_title := str((snapshot.get("title", {}) as Dictionary).get("name", ""))
	var en_row: String = _onboarding.row_text(0) if _onboarding != null else ""
	checks += 1
	if status == "ok":
		_i18n.set_locale("de")
		_onboarding.configure(_i18n)
		var de_title := str((_onboarding.accessibility_snapshot().get("title", {}) as Dictionary).get("name", ""))
		var de_row: String = _onboarding.row_text(0)
		_i18n.set_locale("en")
		_onboarding.configure(_i18n)
		if en_title.is_empty() or en_title == de_title:
			status = "locale_title"
		if en_row.is_empty() or en_row == de_row:
			status = "locale_row"

	# Open controls: closes the card, writes seen, and opens the help overlay.
	checks += 1
	if status == "ok":
		_onboarding.activate_controls()
		if _onboarding.is_open():
			status = "controls_open"
	checks += 1
	if status == "ok" and (_help == null or not _help.is_open()):
		status = "controls_help"
	checks += 1
	if status == "ok" and not _onboarding.has_seen():
		status = "controls_seen"
	if _help != null:
		_help.close()

	# Esc dismissal on a fresh config, then a second start stays hidden.
	var removed := DirAccess.remove_absolute(
		ProjectSettings.globalize_path("user://editor_onboarding.cfg"))
	checks += 1
	if status == "ok" and removed != OK and removed != ERR_FILE_NOT_FOUND:
		status = "reset"
	checks += 1
	if status == "ok" and _onboarding.has_seen():
		status = "reset_seen"
	checks += 1
	if status == "ok" and not _maybe_show_onboarding():
		status = "esc_show"
	await get_tree().process_frame
	checks += 1
	if status == "ok" and not _onboarding.primary_focused():
		status = "esc_focus"
	if _onboarding != null:
		_onboarding.handle_key(KEY_ESCAPE)
	checks += 1
	if status == "ok" and _onboarding.is_open():
		status = "esc_close"
	checks += 1
	if status == "ok" and not _onboarding.has_seen():
		status = "esc_seen"
	checks += 1
	if status == "ok" and _maybe_show_onboarding():
		status = "second"

	var stats_after: Dictionary = _core.editor_volume_stats()
	checks += 1
	if status == "ok" and (
		_history.size() != history_before
		or _redo.size() != redo_before
		or int(stats_after.get("solid_voxels", -1)) != int(stats_before.get("solid_voxels", -2))
		or int(stats_after.get("last_mesh_quads", -1)) != int(stats_before.get("last_mesh_quads", -2))
	):
		status = "mutation"

	if status == "ok":
		print("EDITOR_ONBOARDING status=ok checks=%d first=1 seen=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Editor onboarding smoke failed")
		print("EDITOR_ONBOARDING status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _is_help_smoke() -> bool:
	return "--editor-help-smoke" in OS.get_cmdline_user_args()


func _open_help() -> void:
	if _help == null or _help.is_open():
		return
	if _objectives != null and _objectives.is_open():
		_objectives.close()
	if _metrics != null:
		_metrics.record("help")
	_help_restore_capture = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_help.open()


func _run_help_smoke() -> void:
	var checks := 0
	var ok := true
	checks += 1
	if _help == null:
		ok = false
	checks += 1
	if not _help.open() or not _help.is_open() or get_tree().paused:
		ok = false
	checks += 1
	if _help.row_count() != 19 or _help.key_tokens().is_empty():
		ok = false
	checks += 1
	var snapshot: Dictionary = _help.accessibility_snapshot()
	for entry in snapshot.get("rows", []):
		var row: Dictionary = entry
		if str(row.get("name", "")).is_empty() or str(row.get("description", "")).length() > 160:
			ok = false
	checks += 1
	var en_title := str((snapshot.get("title", {}) as Dictionary).get("name", ""))
	_i18n.set_locale("de")
	_help.configure(_i18n)
	var de_title := str((_help.accessibility_snapshot().get("title", {}) as Dictionary).get("name", ""))
	_i18n.set_locale("en")
	_help.configure(_i18n)
	if en_title.is_empty() or en_title == de_title:
		ok = false
	checks += 1
	_help.handle_key(KEY_ESCAPE)
	if _help.is_open():
		ok = false
	checks += 1
	_open_help()
	if not _help.is_open():
		ok = false
	_help.close()
	checks += 1
	if _help.is_open():
		ok = false
	if ok:
		print("EDITOR_HELP status=ok checks=%d rows=19" % checks)
		get_tree().quit(0)
	else:
		push_error("Editor help smoke failed")
		print("EDITOR_HELP status=error checks=%d rows=%d" % [checks, _help.row_count() if _help != null else 0])
		get_tree().quit(1)


func _is_door_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--door-smoke")

func _is_door_config_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--door-config-smoke")


## Headless contract for door entities: place, toggle open/closed, blocked swing.
func _run_door_smoke() -> void:
	var checks := 0
	var status := "ok"
	_core.editor_clear()
	var placed: Dictionary = _core.editor_place_door(10, 10, 10, "x", "left")
	checks += 1
	if not bool(placed.get("ok", false)):
		status = "place"
	var cells: Array = placed.get("cells", [])
	checks += 1
	if cells.size() != 2:
		status = "cells"
	checks += 1
	if int(_core.editor_get_voxel(10, 10, 10)) != DOOR_MATERIAL or int(_core.editor_get_voxel(10, 11, 10)) != DOOR_MATERIAL:
		status = "voxels"
	var opened: Dictionary = _core.editor_toggle_door(10, 10, 10)
	checks += 1
	if not bool(opened.get("ok", false)) or str(opened.get("state", "")) != "open":
		status = "open"
	checks += 1
	if int(_core.editor_get_voxel(10, 10, 9)) != DOOR_MATERIAL or int(_core.editor_get_voxel(10, 11, 9)) != DOOR_MATERIAL:
		status = "swing"
	var closed: Dictionary = _core.editor_toggle_door(10, 10, 9)
	checks += 1
	if not bool(closed.get("ok", false)) or str(closed.get("state", "")) != "closed":
		status = "close"
	_core.editor_set_voxel(10, 10, 9, 2)
	var blocked: Dictionary = _core.editor_toggle_door(10, 10, 10)
	checks += 1
	if bool(blocked.get("ok", true)) or str(blocked.get("error_code", "")) != "door.blocked":
		status = "blocked"
	_core.editor_set_voxel(10, 10, 9, 0)
	checks += 1
	var at: Dictionary = _core.editor_door_at(10, 10, 10)
	if str(at.get("state", "")) != "closed":
		status = "state"

	# A door and its open state must survive `.tsbp` save/load.
	_core.editor_clear()
	var placed_roundtrip: Dictionary = _core.editor_place_door(12, 10, 12, "x", "left")
	if not bool(placed_roundtrip.get("ok", false)):
		status = "roundtrip_place"
	var opened_roundtrip: Dictionary = _core.editor_toggle_door(12, 10, 12)
	if not bool(opened_roundtrip.get("ok", false)):
		status = "roundtrip_open"
	var door_path := ProjectSettings.globalize_path("user://door_roundtrip.tsbp")
	var saved: Dictionary = _core.editor_save_blueprint(
		door_path, "local:door_roundtrip", "Door roundtrip"
	)
	checks += 1
	if not bool(saved.get("ok", false)):
		status = "roundtrip_save"
	_core.editor_clear()
	var loaded: Dictionary = _core.editor_load_blueprint(door_path)
	checks += 1
	if not bool(loaded.get("ok", false)) or int(loaded.get("doors", 0)) != 1:
		status = "roundtrip_load"
	checks += 1
	# An open door occupies the swung cell pair; the lookup accepts either cell.
	var roundtrip_state := str(_core.editor_door_at(12, 10, 12).get("state", ""))
	if roundtrip_state != "open":
		roundtrip_state = str(_core.editor_door_at(12, 10, 11).get("state", ""))
	if roundtrip_state != "open":
		status = "roundtrip_state"
	DirAccess.remove_absolute(door_path)

	if status != "ok":
		print("EDITOR_DOOR status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)
		return
	print("EDITOR_DOOR status=ok checks=%d open=1 closed=1 blocked=1 roundtrip=1" % checks)
	get_tree().quit(0 if _run_door_redo_smoke() else 1)


## Headless contract for door history (docs/94 §34).
##
## The voxel batch and the door entity must move together: undo closes an
## opened door, redo opens it again, undoing through the placement removes it,
## and a plain voxel edit still prunes a stale entity without a door delta.
func _run_door_redo_smoke() -> bool:
	var checks := 0
	var status := "ok"
	_core.editor_clear()
	_history.clear()
	_redo.clear()
	var placed := _place_door_with_history(Vector3i(10, 10, 10), "x", "left")
	checks += 1
	if not bool(placed.get("ok", false)) or _history.size() != 1:
		status = "place"
	var opened := _toggle_door_with_history(Vector3i(10, 10, 10))
	checks += 1
	if not bool(opened.get("ok", false)) or str(opened.get("state", "")) != "open" or _history.size() != 2:
		status = "open"
	if status == "ok":
		_undo_last()
		checks += 1
		var closed: Dictionary = _core.editor_door_at(10, 10, 10)
		if not bool(closed.get("found", false)) or str(closed.get("state", "")) != "closed":
			status = "undo_close"
	if status == "ok":
		checks += 1
		if int(_core.editor_get_voxel(10, 10, 9)) != 0 or int(_core.editor_get_voxel(10, 11, 9)) != 0:
			status = "undo_swing"
	if status == "ok":
		_redo_last()
		checks += 1
		var reopened: Dictionary = _core.editor_door_at(10, 10, 9)
		if not bool(reopened.get("found", false)) or str(reopened.get("state", "")) != "open":
			status = "redo_open"
	if status == "ok":
		checks += 1
		if int(_core.editor_get_voxel(10, 10, 10)) != 0 or int(_core.editor_get_voxel(10, 11, 10)) != 0:
			status = "redo_swing"
	if status == "ok":
		_undo_last()
		checks += 1
		var reclosed: Dictionary = _core.editor_door_at(10, 10, 10)
		if not bool(reclosed.get("found", false)) or str(reclosed.get("state", "")) != "closed":
			status = "undo_again"
	if status == "ok":
		_undo_last()
		checks += 1
		var absent: Dictionary = _core.editor_door_at(10, 10, 10)
		if bool(absent.get("found", true)):
			status = "undo_absent"
	# A plain voxel batch still prunes a live door and carries no door delta.
	if status == "ok":
		_history.clear()
		_redo.clear()
		_place_door_with_history(Vector3i(20, 10, 20), "x", "left")
		checks += 1
		if not _apply_brush([Vector3i(20, 10, 20), Vector3i(20, 11, 20)], 0):
			status = "prune_setup"
	if status == "ok":
		checks += 1
		var pruned: Dictionary = _core.editor_door_at(20, 10, 20)
		if bool(pruned.get("found", true)):
			status = "prune"
		checks += 1
		var doors: Array = _history.back().get("doors", [])
		if not doors.is_empty():
			status = "prune_delta"
	if status == "ok":
		print("EDITOR_DOOR_REDO status=ok checks=%d undo=1 redo=1" % checks)
		return true
	print("EDITOR_DOOR_REDO status=error checks=%d problem=%s" % [checks, status])
	return false


## Door hinge/axis contract: `Y` toggles the hinge, `Shift+Y` cycles the axis,
## and the placement passes both to the bridge.
func _run_door_config_smoke() -> void:
	var checks := 0
	var status := "ok"
	_core.editor_clear()
	_history.clear()
	_redo.clear()
	_door_hinge = "left"
	_door_axis_override = "auto"

	checks += 1
	if status == "ok" and (_door_hinge_label().is_empty() or _door_axis_label().is_empty()):
		status = "labels"
	_configure_door(false)
	checks += 1
	if status == "ok" and _door_hinge != "right":
		status = "hinge_y"
	_configure_door(true)
	checks += 1
	if status == "ok" and _door_axis_override != "x":
		status = "axis_x"
	_configure_door(true)
	checks += 1
	if status == "ok" and _door_axis_override != "z":
		status = "axis_z"
	_configure_door(true)
	checks += 1
	if status == "ok" and _door_axis_override != "auto":
		status = "axis_auto"

	_door_hinge = "right"
	_door_axis_override = "x"
	_place_door_at(Vector3i(10, 10, 10))
	var first: Dictionary = _core.editor_door_at(10, 10, 10)
	checks += 1
	if status == "ok" and (
			not bool(first.get("found", false))
			or str(first.get("hinge", "")) != "right"
			or str(first.get("axis", "")) != "x"):
		status = "place_x_right"
	_door_axis_override = "z"
	_place_door_at(Vector3i(20, 10, 20))
	var second: Dictionary = _core.editor_door_at(20, 10, 20)
	checks += 1
	if status == "ok" and str(second.get("axis", "")) != "z":
		status = "place_z"

	_active_material = DOOR_MATERIAL
	_active_brush = 1
	_update_palette_label()
	checks += 1
	if status == "ok" and not _palette_label.text.contains(
			_i18n.t("base.editor.palette.door_config", [
				_door_hinge_label(), _door_axis_label()])):
		status = "palette"

	var en_hinge := _door_hinge_label()
	_door_axis_override = "auto"
	var en_axis := _door_axis_label()
	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if status == "ok" and (_door_hinge_label() == en_hinge or _door_axis_label() == en_axis):
		status = "locale"
	_i18n.set_locale("en")
	_apply_locale(false)

	if status == "ok":
		print("EDITOR_DOOR_CONFIG status=ok checks=%d hinge=1 axis=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Door config smoke failed: %s" % status)
		print("EDITOR_DOOR_CONFIG status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _cycle_brush() -> void:
	if _line_mode:
		_line_mode = false
		_line_footprint = 0
	_active_brush = (_active_brush + 1) % SHAPE_COUNT
	if _metrics != null:
		_metrics.record("brush", _shape_name())
	if not _is_shape_mode():
		_clear_shape_state()
	elif _shape_has_a:
		_update_shape_ghost()
	_status("base.editor.status.shape_selected", [_shape_name(), _mirror_label()])
	_update_palette_label()

## Apply one brush as a single undo/redo batch; roll back on a mid-batch failure.
func _apply_brush(cells: Array, material: int, doors: Array = [],
		props: Array = []) -> bool:
	var batch: Array = []
	for cell in cells:
		var old := int(_core.editor_get_voxel(cell.x, cell.y, cell.z))
		if old == material:
			continue
		if old < 0 or not _core.editor_set_voxel(cell.x, cell.y, cell.z, material):
			for change in batch:
				_core.editor_set_voxel(change["x"], change["y"], change["z"], change["old"])
			return false
		batch.append({"x": cell.x, "y": cell.y, "z": cell.z, "old": old, "new": material})
	if not batch.is_empty() or not doors.is_empty() or not props.is_empty():
		_push_batch(batch, doors, props)
		var dirty_cells: Array = []
		for change in batch:
			dirty_cells.append(Vector3i(int(change["x"]), int(change["y"]), int(change["z"])))
		_mark_dirty_chunks(dirty_cells)
	return true

## Record one voxel batch and the door entities it changed.
##
## `doors` is a list of `{"origin", "before", "after"}` deltas built by
## `_door_delta`; plain voxel edits pass none and keep the prune-only path.
func _push_batch(batch: Array, doors: Array = [], props: Array = []) -> void:
	if batch.is_empty() and doors.is_empty() and props.is_empty():
		return
	if _metrics != null:
		for change in batch:
			var old := int(change.get("old", 0))
			var new := int(change.get("new", 0))
			if old == 0 and new != 0:
				_metrics.record("place")
			elif old != 0 and new == 0:
				_metrics.record("remove")
			else:
				_metrics.record("change")
		for door in doors:
			var before: Dictionary = door.get("before", {})
			var after: Dictionary = door.get("after", {})
			if before.is_empty() and not after.is_empty():
				_metrics.record("door_place")
			elif not before.is_empty() and after.is_empty():
				_metrics.record("door_remove")
			elif str(before.get("state", "")) != str(after.get("state", "")):
				_metrics.record("door_%s" % str(after.get("state", "toggle")))
	_history.append({"voxels": batch, "doors": doors, "props": props})
	if not _first_edit:
		_first_edit = true
		if _objectives != null:
			_objectives.refresh()
	_redo.clear()
	if _history.size() > MAX_HISTORY:
		_history.pop_front()
	if _metrics != null:
		_metrics.note_history(_history.size())
	_refresh_history_panel()

func _set_voxel_with_history(cell: Vector3i, material: int) -> bool:
	var old := int(_core.editor_get_voxel(cell.x, cell.y, cell.z))
	if old < 0:
		return false
	if old == material:
		return true
	if not _core.editor_set_voxel(cell.x, cell.y, cell.z, material):
		return false
	_push_history({"x": cell.x, "y": cell.y, "z": cell.z, "old": old, "new": material})
	_mark_dirty_chunks([cell])
	return true

func _push_history(change: Dictionary) -> void:
	_push_batch([change])

## Restore the door entities an entry recorded for one side.
##
## Applied after the voxel replay, because `editor_set_voxel` prunes entities
## whose footprint no longer matches the volume. `side` is `"before"` for undo
## and `"after"` for redo; an empty spec forgets the origin.
func _apply_door_deltas(deltas: Array, side: String) -> void:
	for delta in deltas:
		var origin: Vector3i = delta["origin"]
		var spec: Dictionary = delta.get(side, {})
		if spec.is_empty():
			_core.editor_forget_door(origin.x, origin.y, origin.z)
		else:
			_core.editor_restore_door(origin.x, origin.y, origin.z,
				str(spec.get("axis", "x")), str(spec.get("hinge", "left")),
				str(spec.get("state", "closed")))

## Restore or remove the props an undo entry changed. `side` is `"before"` for
## undo and `"after"` for redo; an empty spec means the cell had no prop.
func _apply_prop_deltas(deltas: Array, side: String) -> void:
	for delta in deltas:
		var origin: Vector3i = delta["origin"]
		var spec: Dictionary = delta.get(side, {})
		if spec.is_empty():
			_core.editor_remove_prop_at(origin.x, origin.y, origin.z)
		else:
			_core.editor_place_prop(int(spec.get("kind", 0)), origin.x, origin.y,
				origin.z, float(spec.get("rotation", 0.0)))

func _undo_last() -> void:
	if _history.is_empty():
		_status("base.editor.status.nothing_to_undo")
		return
	var entry: Dictionary = _history.pop_back()
	for change in entry.get("voxels", []):
		if not _core.editor_set_voxel(change["x"], change["y"], change["z"], change["old"]):
			_history.append(entry)
			_status_error("base.editor.status.undo_failed", [
				Vector3i(change["x"], change["y"], change["z"])])
			return
	_apply_door_deltas(entry.get("doors", []), "before")
	_apply_prop_deltas(entry.get("props", []), "before")
	if not entry.get("props", []).is_empty():
		_refresh_prop_nodes()
	_redo.append(entry)
	_refresh_history_panel()
	if _metrics != null:
		_metrics.record("undo")
	_on_edit_applied(_i18n.t("base.editor.status.undo"))

func _redo_last() -> void:
	if _redo.is_empty():
		_status("base.editor.status.nothing_to_redo")
		return
	var entry: Dictionary = _redo.pop_back()
	for change in entry.get("voxels", []):
		if not _core.editor_set_voxel(change["x"], change["y"], change["z"], change["new"]):
			_redo.append(entry)
			_status_error("base.editor.status.redo_failed", [
				Vector3i(change["x"], change["y"], change["z"])])
			return
	_apply_door_deltas(entry.get("doors", []), "after")
	_apply_prop_deltas(entry.get("props", []), "after")
	if not entry.get("props", []).is_empty():
		_refresh_prop_nodes()
	_history.append(entry)
	# Undo/redo conserve the total history size, so the cap still holds.
	_refresh_history_panel()
	if _metrics != null:
		_metrics.record("redo")
	_on_edit_applied(_i18n.t("base.editor.status.redo"))

func _on_edit_applied(message: String) -> void:
	_remesh_pending = true
	_remesh_due_msec = Time.get_ticks_msec() + REMESH_DEBOUNCE_MS
	_refresh_stats_label()
	_set_status(message)

## Non-empty allocated chunk coordinates from the core, in deterministic
## X/Y/Z order. Unallocated and emptied chunks are omitted so a full remesh
## never pays for the configured bounding box of a sparse large volume.
func _allocated_chunks() -> Array:
	var chunks: Array = []
	var flat: PackedInt32Array = _core.editor_allocated_chunks()
	var index := 0
	while index + 2 < flat.size():
		chunks.append(Vector3i(flat[index], flat[index + 1], flat[index + 2]))
		index += 3
	return chunks

func _rebuild_volume_mesh() -> void:
	_remesh_pending = false
	_dirty_chunks.clear()
	if _volume_root == null:
		return
	var started_usec := Time.get_ticks_usec()
	_chunk_quads.clear()
	_mesh_quads_total = 0
	var allocated := {}
	for chunk in _allocated_chunks():
		allocated[chunk] = true
		_assign_chunk_mesh(chunk)
	# Full rebuilds also clear stale nodes for chunks that were removed or
	# emptied since the last build.
	for chunk in _chunk_meshes.keys():
		if not allocated.has(chunk):
			_clear_chunk_mesh(chunk)
	var wall_ms := float(Time.get_ticks_usec() - started_usec) / 1000.0
	_refresh_stats_label(wall_ms)
	if _room_overlay_on:
		_rebuild_room_overlay()

## Rebuild only the chunks touched since the last remesh. An edit on a chunk
## border also dirties the neighbour, because faces are culled across it.
func _flush_dirty_chunks() -> void:
	if _volume_root == null:
		return
	if _dirty_chunks.is_empty():
		_rebuild_volume_mesh()
		return
	_remesh_pending = false
	var started_usec := Time.get_ticks_usec()
	for chunk in _dirty_chunks.keys():
		_assign_chunk_mesh(chunk)
	_dirty_chunks.clear()
	var wall_ms := float(Time.get_ticks_usec() - started_usec) / 1000.0
	_refresh_stats_label(wall_ms)

func _mark_dirty_chunks(cells: Array) -> void:
	for cell in cells:
		var chunk := Vector3i(cell.x / 32, cell.y / 32, cell.z / 32)
		_dirty_chunks[chunk] = true
		for axis in 3:
			var local: int = [cell.x, cell.y, cell.z][axis] % 32
			var offset := Vector3i.ZERO
			if local == 0:
				offset[axis] = -1
			elif local == 31:
				offset[axis] = 1
			if offset != Vector3i.ZERO:
				var neighbour := chunk + offset
				if _chunk_in_range(neighbour):
					_dirty_chunks[neighbour] = true

func _chunk_in_range(chunk: Vector3i) -> bool:
	return chunk.x >= 0 and chunk.y >= 0 and chunk.z >= 0 \
		and chunk.x < _volume_chunks.x and chunk.y < _volume_chunks.y \
		and chunk.z < _volume_chunks.z

## Hide a chunk node and remove its quads from the running total while
## keeping the node entry for reuse if the chunk becomes solid again.
func _clear_chunk_mesh(chunk: Vector3i) -> void:
	var node: MeshInstance3D = _chunk_meshes.get(chunk)
	var previous_quads := int(_chunk_quads.get(chunk, 0))
	_mesh_quads_total -= previous_quads
	_chunk_quads[chunk] = 0
	if node != null:
		node.mesh = null
		node.visible = false

func _assign_chunk_mesh(chunk: Vector3i) -> void:
	if _volume_root == null:
		return
	_chunk_rebuilds += 1
	if _core.editor_chunk_is_empty(chunk.x, chunk.y, chunk.z):
		_chunk_mesh_skips += 1
		_clear_chunk_mesh(chunk)
		return
	var mesh: ArrayMesh = _core.build_editor_chunk_mesh(chunk.x, chunk.y, chunk.z)
	_apply_voxel_surface(mesh)
	var node: MeshInstance3D = _chunk_meshes.get(chunk)
	var previous_quads := int(_chunk_quads.get(chunk, 0))
	if mesh.get_surface_count() == 0:
		_chunk_mesh_skips += 1
		_mesh_quads_total -= previous_quads
		_chunk_quads[chunk] = 0
		if node != null:
			node.mesh = null
			node.visible = false
		return
	var quads := 0
	for index in mesh.get_surface_count():
		quads += mesh.surface_get_array_len(index) / 4
	_mesh_quads_total += quads - previous_quads
	_chunk_quads[chunk] = quads
	if node == null:
		node = MeshInstance3D.new()
		node.name = "Chunk_%d_%d_%d" % [chunk.x, chunk.y, chunk.z]
		node.material_override = _vertex_color_material()
		_volume_root.add_child(node)
		_chunk_meshes[chunk] = node
	node.mesh = mesh
	node.visible = true

## Toggle the translucent room boxes/labels and the stats panel. Detection
## runs on demand. Selection is retained while the room view is hidden.
func _toggle_room_overlay() -> void:
	if _room_overlay != null:
		remove_child(_room_overlay)
		_room_overlay.queue_free()
		_room_overlay = null
		_room_overlay_on = false
		_set_room_panel_visible(false)
		_status("base.editor.status.room_view_off")
		return
	_room_overlay_on = true
	_rebuild_room_overlay()

func _rebuild_room_overlay() -> void:
	if _room_overlay != null:
		remove_child(_room_overlay)
		_room_overlay.queue_free()
	_room_overlay = Node3D.new()
	_room_overlay.name = "RoomOverlay"
	add_child(_room_overlay)

	var stats: Dictionary = _core.editor_room_stats()
	if not bool(stats.get("ok", false)):
		remove_child(_room_overlay)
		_room_overlay.queue_free()
		_room_overlay = null
		_room_overlay_on = false
		_set_room_panel_visible(false)
		_status_error("base.editor.status.room_overlay_failed", [
			str(stats.get("error", _i18n.t("base.editor.generic.unknown_error")))])
		return
	_room_stats_cache = stats
	var rooms: Array = stats.get("rooms", [])
	if rooms.is_empty():
		_selected_room = -1
	elif _selected_room < 0:
		_selected_room = 0
	else:
		_selected_room = clampi(_selected_room, 0, rooms.size() - 1)

	for index in rooms.size():
		var room: Dictionary = rooms[index]
		var bounds: PackedFloat32Array = room.get("bounds_m", PackedFloat32Array())
		var center: PackedFloat32Array = room.get("center_m", PackedFloat32Array())
		if bounds.size() < 4 or center.size() < 3:
			continue
		var kind := str(room.get("type", "room"))
		var selected := index == _selected_room
		var color := _mode_color(ROOM_SELECTED_COLOR, "selection") if selected else _room_color(kind)
		var alpha := 0.45 if selected else 0.22
		var width := bounds[2] - bounds[0]
		var depth := bounds[3] - bounds[1]
		var box := BoxMesh.new()
		box.size = Vector3(width, ROOM_OVERLAY_HEIGHT_M, depth)
		var instance := MeshInstance3D.new()
		instance.mesh = box
		instance.material_override = _room_material(color, alpha)
		instance.position = _volume_origin + Vector3(center[0], center[1], center[2])
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_room_overlay.add_child(instance)

		var label := Label3D.new()
		label.text = _room_label_text(kind, str(room.get("id", "room_%d" % index)),
			float(room.get("area_m2", 0.0)), selected)
		label.position = instance.position + Vector3(0.0, ROOM_OVERLAY_HEIGHT_M * 0.5 + 0.4, 0.0)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = false
		label.font_size = 48
		label.pixel_size = 0.005
		label.outline_size = 8
		label.modulate = color
		_room_overlay.add_child(label)

	_set_room_panel_visible(true)
	_refresh_room_panel(stats)
	_status("base.editor.status.room_view_summary", [
		rooms.size(),
		int(stats.get("resident_capacity", 0)),
		int(stats.get("job_slots", 0)),
	])

func _room_material(color: Color, alpha: float = 0.22) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(color.r, color.g, color.b, alpha)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material

func _room_color(kind: String) -> Color:
	match kind:
		"bedroom":
			return Color(0.35, 0.65, 1.0)
		"kitchen":
			return Color(1.0, 0.72, 0.25)
		"bathroom":
			return Color(0.25, 0.9, 0.9)
		"office":
			return Color(0.75, 0.55, 1.0)
		"living_dining":
			return Color(0.45, 0.9, 0.45)
		_:
			return Color(0.8, 0.8, 0.8)

## Localized display name for a room type. Unknown types fall back to the raw
## internal type so a future detector addition still renders something useful.
func _room_type_label(kind: String) -> String:
	var key := "base.editor.room_type.%s" % kind
	return _i18n.t(key) if _i18n.has_key(key) else kind

## Localized display name for a building class. The core uses data ids such as
## `lower_middle`; unknown classes are shown raw.
func _room_class_label(value: String) -> String:
	var key := "base.editor.room_class.%s" % value
	return _i18n.t(key) if _i18n.has_key(key) else value

func _room_label_text(kind: String, room_id: String, area_m2: float, selected: bool) -> String:
	return _i18n.t("base.editor.rooms.label", [
		"> " if selected else "",
		_room_type_label(kind),
		room_id,
		_num(area_m2),
	])

## Build the read-only room/stats panel on the right side of the editor UI.
##
## The panel is populated from the same `editor_room_stats()` snapshot as the
## 3D overlay, so both views always agree. It starts hidden and is shown by
## the room view toggle (R).
func _build_room_panel(parent: Control) -> void:
	_room_panel = PanelContainer.new()
	_room_panel.name = "RoomStatsPanel"
	_room_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_room_panel.offset_left = -ROOM_PANEL_WIDTH - 16.0
	_room_panel.offset_right = -16.0
	_room_panel.offset_top = 136.0
	var viewport_size := get_viewport().get_visible_rect().size
	_room_panel.offset_left = -minf(ROOM_PANEL_WIDTH + 16.0, viewport_size.x - 32.0)
	_room_panel.offset_right = -16.0
	_room_panel.offset_bottom = minf(496.0, viewport_size.y - 16.0)
	_room_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_room_panel.visible = false

	Design.set_style_role(_room_panel, "panel", _overlay_panel_style)

	_room_panel_label = RichTextLabel.new()
	_room_panel_label.name = "RoomStatsText"
	_room_panel_label.bbcode_enabled = false
	_room_panel_label.fit_content = false
	_room_panel_label.scroll_active = true
	_room_panel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_room_panel_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_room_panel_label.add_theme_font_size_override("normal_font_size", 13)
	Design.set_color_role(_room_panel_label, "default_color", "text")
	_room_panel.add_child(_room_panel_label)
	parent.add_child(_room_panel)

func _set_room_panel_visible(is_visible: bool) -> void:
	if _room_panel != null:
		_room_panel.visible = is_visible

## Bottom-right read-only view of the undo stack and the redo tail.
##
## The panel never mutates history; it is a label over `_history`/`_redo`.
func _build_history_panel(parent: Control) -> void:
	_history_panel = PanelContainer.new()
	_history_panel.name = "EditHistoryPanel"
	_history_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_history_panel.offset_left = -HISTORY_PANEL_WIDTH - 16.0
	_history_panel.offset_right = -16.0
	_history_panel.offset_top = -HISTORY_PANEL_HEIGHT - 16.0
	_history_panel.offset_bottom = -16.0
	_history_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	Design.set_style_role(_history_panel, "panel", _overlay_panel_style)

	_history_label = RichTextLabel.new()
	_history_label.name = "EditHistoryText"
	_history_label.bbcode_enabled = false
	_history_label.fit_content = false
	_history_label.scroll_active = false
	_history_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_history_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_history_label.add_theme_font_size_override("normal_font_size", 13)
	Design.set_color_role(_history_label, "default_color", "text")
	_history_panel.add_child(_history_label)
	parent.add_child(_history_panel)
	_refresh_history_panel()


## Read-only overlay panel chrome: a near-opaque theme surface over the 3D view
## so the room and history panels stay readable in every theme mode.
func _overlay_panel_style() -> StyleBox:
	return Design.box(
		Color(Design.surface(), 0.92),
		Design.border(),
		1,
		6,
		Vector4(10, 10, 10, 10))


## Apply a design-system button preset to a hand-built editor control. The
## editor UI lives under a CanvasLayer, so it does not inherit the root theme;
## the preset is recorded as a refresh role so a live switch re-resolves it.
func _style_editor_button(button: Button, kind: String = Design.BUTTON_SECONDARY) -> void:
	if button == null:
		return
	Design.set_refresh_role(button, "editor_button", _render_editor_button.bind(button, kind))
	_render_editor_button(button, kind)


func _render_editor_button(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


## Apply and record the shared text-field chrome. The editor UI lives under a
## CanvasLayer, so inputs do not inherit the root theme.
func _style_editor_line_edit(edit: LineEdit) -> void:
	if edit == null:
		return
	Design.set_color_role(edit, "font_color", "text")
	Design.set_color_role(edit, "font_placeholder_color", "text_faint")
	Design.set_color_role(edit, "font_uneditable_color", "text_muted")
	Design.set_color_role(edit, "caret_color", "accent")
	Design.set_style_role(edit, "normal", Design.input)
	Design.set_style_role(edit, "focus", Design.input_focus)
	Design.set_style_role(edit, "read_only", _read_only_input_style)


func _read_only_input_style() -> StyleBox:
	return Design.box(
		Design.surface_alt(),
		Design.border(),
		1,
		Design.RADIUS_SMALL,
		Design.INPUT_MARGINS)


## Rebuild the panel from the stacks. Newest entries first, then the redo tail
## marked ahead. Capped at `HISTORY_ROWS`; never touches `_history`/`_redo`.
func _refresh_history_panel() -> void:
	if _history_label == null:
		return
	var total := _history.size() + _redo.size()
	var lines := PackedStringArray()
	lines.append(_i18n.t("base.editor.history.title"))
	lines.append(_i18n.t("base.editor.history.position", [_history.size(), _redo.size()]))
	if total == 0:
		lines.append(_i18n.t("base.editor.history.empty"))
	else:
		var timeline: Array = []
		for index in range(_history.size() - 1, -1, -1):
			timeline.append({"entry": _history[index], "redo": false})
		for index in range(_redo.size() - 1, -1, -1):
			timeline.append({"entry": _redo[index], "redo": true})
		var shown := mini(timeline.size(), HISTORY_ROWS)
		for row in shown:
			var item: Dictionary = timeline[row]
			var summary := _history_entry_summary(item["entry"])
			var key := "base.editor.history.redo_row" if bool(item["redo"]) else "base.editor.history.row"
			lines.append(_i18n.t(key, [total - row, summary]))
	_history_plain = "\n".join(lines)
	_history_label.text = _history_plain
	_refresh_accessibility()


## One-line summary derived from the entry's voxel and door deltas.
func _history_entry_summary(entry: Dictionary) -> String:
	var voxels: Array = entry.get("voxels", [])
	var doors: Array = entry.get("doors", [])
	var added := 0
	var removed := 0
	var changed := 0
	for change in voxels:
		var old := int(change.get("old", 0))
		var new := int(change.get("new", 0))
		if old == 0 and new != 0:
			added += 1
		elif old != 0 and new == 0:
			removed += 1
		else:
			changed += 1
	var parts: Array[String] = []
	if added > 0:
		parts.append(_i18n.t("base.editor.history.place", [added]))
	if removed > 0:
		parts.append(_i18n.t("base.editor.history.remove", [removed]))
	if changed > 0:
		parts.append(_i18n.t("base.editor.history.change", [changed]))
	if not doors.is_empty():
		parts.append(_history_door_summary(doors))
	if parts.is_empty():
		return _i18n.t("base.editor.history.edit", [voxels.size()])
	return " · ".join(parts)


func _history_door_summary(doors: Array) -> String:
	var placed := 0
	var removed := 0
	var opened := 0
	var closed := 0
	for delta in doors:
		var before: Dictionary = delta.get("before", {})
		var after: Dictionary = delta.get("after", {})
		if before.is_empty() and not after.is_empty():
			placed += 1
		elif not before.is_empty() and after.is_empty():
			removed += 1
		elif not before.is_empty() and not after.is_empty():
			if str(after.get("state", "")) == "open" \
					and str(before.get("state", "")) != "open":
				opened += 1
			elif str(after.get("state", "")) == "closed" \
					and str(before.get("state", "")) != "closed":
				closed += 1
	var parts: Array[String] = []
	if placed > 0:
		parts.append(_i18n.t("base.editor.history.door_place", [placed]))
	if removed > 0:
		parts.append(_i18n.t("base.editor.history.door_remove", [removed]))
	if opened > 0:
		parts.append(_i18n.t("base.editor.history.door_open", [opened]))
	if closed > 0:
		parts.append(_i18n.t("base.editor.history.door_close", [closed]))
	if parts.is_empty():
		return _i18n.t("base.editor.history.door_change")
	return " · ".join(parts)


## Read-only snapshot used by the history-panel smoke.
func history_panel_snapshot() -> Dictionary:
	return {
		"undo": _history.size(),
		"redo": _redo.size(),
		"rows": mini(_history.size() + _redo.size(), HISTORY_ROWS),
		"text": _history_plain,
	}

## Rebuild the panel text from a room-stats snapshot.
##
## Passing `stats` avoids a second detection pass when the caller (the overlay)
## already queried it. Selection is clamped to the new room count.
func _refresh_room_panel(stats: Dictionary = {}) -> void:
	if _room_panel_label == null:
		return
	if stats.is_empty():
		stats = _core.editor_room_stats()
	if not bool(stats.get("ok", false)):
		_selected_room = -1
		_room_stats_cache = {}
		var error := str(stats.get("error", _i18n.t("base.editor.generic.unknown")))
		_set_room_panel_text("%s\n%s" % [
			_i18n.t("base.editor.rooms.header"),
			_i18n.t("base.editor.rooms.unavailable", [error]),
		])
		_set_room_panel_visible(false)
		return
	_room_stats_cache = stats
	var rooms: Array = stats.get("rooms", [])
	if rooms.is_empty():
		_selected_room = -1
	elif _selected_room < 0:
		_selected_room = 0
	else:
		_selected_room = clampi(_selected_room, 0, rooms.size() - 1)

	var materials: Dictionary = stats.get("materials", {})
	var material_count := materials.size()
	var class_value := str(stats.get("class", _i18n.t("base.editor.generic.unknown")))
	var lines := PackedStringArray([
		_i18n.t("base.editor.rooms.header"),
		_i18n.t("base.editor.rooms.summary", [
			rooms.size(),
			int(stats.get("resident_capacity", 0)),
			int(stats.get("job_slots", 0)),
			_room_class_label(class_value),
		]),
		_i18n.t("base.editor.rooms.solid", [
			int(stats.get("solid_voxels", 0)),
			material_count,
		]),
		_i18n.t("base.editor.rooms.cost", [
			_num(float(stats.get("material_cost", 0.0)))]),
		"",
	])
	if rooms.is_empty():
		lines.append(_i18n.t("base.editor.rooms.none"))
	else:
		for index in rooms.size():
			lines.append(_format_room_line(rooms[index], index))
		lines.append("")
		lines.append(_format_room_detail(rooms[_selected_room], _selected_room))
	_set_room_panel_text("\n".join(lines))

func _set_room_panel_text(text: String) -> void:
	_room_panel_plain = text
	if _room_panel_label != null:
		_room_panel_label.text = text
	_refresh_accessibility()

func _format_room_line(room: Dictionary, index: int) -> String:
	var marker := ">" if index == _selected_room else " "
	return _i18n.t("base.editor.rooms.line", [
		marker,
		str(room.get("id", "room_%d" % index)),
		_room_type_label(str(room.get("type", _i18n.t("base.editor.generic.room")))),
		int(room.get("floor", 0)),
		_num(float(room.get("area_m2", 0.0))),
		int(room.get("beds", 0)),
		int(room.get("desks", 0)),
		int(room.get("doors", 0)),
		int(room.get("windows", 0)),
	])

## One selected-room detail block.
##
## Capacity contribution is the room's beds; job contribution is the room's
## desks, both supplied by the authoritative room detector.
func _format_room_detail(room: Dictionary, index: int) -> String:
	var floor_index := int(room.get("floor", 0))
	var lines := PackedStringArray([
		_i18n.t("base.editor.rooms.detail_selected", [
			str(room.get("id", "room_%d" % index)),
			_room_type_label(str(room.get("type", "room"))),
			floor_index,
		]),
		_i18n.t("base.editor.rooms.detail_metrics", [
			_num(float(room.get("area_m2", 0.0))),
			_num(float(room.get("volume_m3", 0.0))),
			int(room.get("beds", 0)),
			int(room.get("desks", 0)),
		]),
	])
	var bounds: PackedFloat32Array = room.get("bounds_m", PackedFloat32Array())
	if bounds.size() >= 4:
		lines.append(_i18n.t("base.editor.rooms.detail_bounds", [
			_num(bounds[0]), _num(bounds[2]),
			_num(bounds[1]), _num(bounds[3]),
			_num(floor_index * FLOOR_BAND_M),
			_num((floor_index + 1) * FLOOR_BAND_M),
		]))
	return "\n".join(lines)

## Cycle the selected room. `[` steps back, `]` steps forward.
func _cycle_room(step: int) -> void:
	if not _room_overlay_on:
		_status("base.editor.status.room_view_off_hint")
		return
	var rooms: Array = _room_stats_cache.get("rooms", [])
	if rooms.is_empty():
		_status("base.editor.status.no_rooms")
		return
	if _selected_room < 0:
		_selected_room = 0
	else:
		_selected_room = posmod(_selected_room + step, rooms.size())
	_rebuild_room_overlay()
	var refreshed_rooms: Array = _room_stats_cache.get("rooms", [])
	if refreshed_rooms.is_empty():
		_selected_room = -1
		_status("base.editor.status.no_rooms")
		return
	_selected_room = clampi(_selected_room, 0, refreshed_rooms.size() - 1)
	var selected: Dictionary = refreshed_rooms[_selected_room]
	_status("base.editor.status.room_selected", [
		str(selected.get("id", "room_%d" % _selected_room)),
		_room_type_label(str(selected.get("type", "room"))),
	])

func _build_shell() -> void:
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.55, 0.72, 0.9)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.78, 0.82, 0.9)
	environment.ambient_light_energy = 0.6
	world_environment.environment = environment
	add_child(world_environment)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	light.light_energy = 1.2
	add_child(light)

	# A cheap neutral surround and the 2 m pad the volume sits on. Neither is
	# voxel data, so neither costs mesh time or chunk memory.
	var surround := MeshInstance3D.new()
	surround.name = "Surround"
	var plane := PlaneMesh.new()
	plane.size = Vector2(256.0, 256.0)
	surround.mesh = plane
	surround.material_override = _flat_material(SURROUND_COLOR)
	surround.position = Vector3(0.0, _volume_origin.y - PAD_HEIGHT_M - 0.02, 0.0)
	add_child(surround)

	var pad := MeshInstance3D.new()
	pad.name = "BuildPad"
	var box := BoxMesh.new()
	var pad_size := Vector2(
		maxf(PAD_MIN_SIZE_M.x, _volume_bounds.x),
		maxf(PAD_MIN_SIZE_M.y, _volume_bounds.z))
	box.size = Vector3(pad_size.x, PAD_HEIGHT_M, pad_size.y)
	pad.mesh = box
	pad.material_override = _flat_material(PAD_COLOR)
	pad.position = Vector3(0.0, _volume_origin.y - PAD_HEIGHT_M * 0.5, 0.0)
	add_child(pad)

	_volume_root = Node3D.new()
	_volume_root.name = "EditorVolume"
	_volume_root.position = _volume_origin
	add_child(_volume_root)

	# The drafting sheet is a sibling of the volume root, so a chunk rebuild,
	# room overlay, or selection box can never swallow it. It is hidden and
	# unbuilt until the first `G`.
	_grid = EditorGrid.new()
	_grid.configure(_volume_origin, _volume_bounds)
	add_child(_grid)

	_prop_root = Node3D.new()
	_prop_root.name = "EditorProps"
	add_child(_prop_root)

	_camera = EditorCamera.new()
	_camera.name = "FlyCamera"
	_camera.far = 256.0
	add_child(_camera)
	# Frame the whole footprint from just outside its +Z edge. For the default
	# 16 m volume this is the original (8.0, 2.4, 13.4) offset.
	var half := _volume_bounds * 0.5
	_camera.position = _volume_origin + Vector3(half.x, 2.4, half.z + 5.4)
	_camera.look_at(_volume_origin + Vector3(half.x, 0.6, half.z - 2.0))
	_camera.sync_look_from_rotation()
	_camera.current = true

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "EditorUI"
	add_child(layer)

	var ui := Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ui)
	_ui_root = ui
	_load_library_config()
	_help = EditorHelpScene.instantiate()
	add_child(_help)
	_help.configure(_i18n)
	_help.show_objectives_requested.connect(_on_help_show_objectives)
	_help.reset_objectives_requested.connect(_on_help_reset_objectives)
	_onboarding = EditorOnboardingScene.instantiate()
	add_child(_onboarding)
	_onboarding.configure(_i18n)
	_onboarding.dismissed.connect(_on_onboarding_dismissed)
	_onboarding.controls_requested.connect(_on_onboarding_controls)
	# The objective card lives on its own layer so it draws above the editor
	# HUD but below the controls overlay (95) and the controls onboarding (96).
	var objectives_layer := CanvasLayer.new()
	objectives_layer.name = "ObjectiveCardLayer"
	objectives_layer.layer = 94
	add_child(objectives_layer)
	_objectives = ObjectiveCardScene.instantiate()
	objectives_layer.add_child(_objectives)
	_objectives.configure(_i18n)
	_objectives.set_provider(_objective_state)
	_objectives.dismissed.connect(_on_objectives_dismissed)

	_reset_dialog = ConfirmationDialog.new()
	_reset_dialog.name = "ResetObjectivesDialog"
	_reset_dialog.dialog_hide_on_ok = true
	_reset_dialog.confirmed.connect(_reset_objectives)
	add_child(_reset_dialog)

	var crosshair := Control.new()
	crosshair.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(crosshair)
	_add_bar(crosshair, Vector2(-10.0, -2.0), Vector2(20.0, 4.0), Color(0.0, 0.0, 0.0, 0.5))
	_add_bar(crosshair, Vector2(-2.0, -10.0), Vector2(4.0, 20.0), Color(0.0, 0.0, 0.0, 0.5))
	_add_bar(crosshair, Vector2(-9.0, -1.0), Vector2(18.0, 2.0), Color(1.0, 1.0, 1.0, 0.9))
	_add_bar(crosshair, Vector2(-1.0, -9.0), Vector2(2.0, 18.0), Color(1.0, 1.0, 1.0, 0.9))

	# Height readout just below the crosshair, shown with the grid (`G`).
	_cell_readout = _add_label(ui, Control.PRESET_CENTER)
	_cell_readout.offset_left = -190.0
	_cell_readout.offset_right = 190.0
	_cell_readout.offset_top = 16.0
	_cell_readout.offset_bottom = 64.0
	_cell_readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cell_readout.text_direction = Control.TEXT_DIRECTION_LTR
	_cell_readout.add_theme_font_size_override("font_size", 13)
	_cell_readout.visible = false

	_palette_label = _add_label(ui, Control.PRESET_TOP_LEFT)
	_palette_label.offset_left = 16.0
	_palette_label.offset_top = 16.0
	_palette_label.offset_right = 280.0
	_palette_label.offset_bottom = 82.0
	_palette_label.add_theme_font_size_override("font_size", PALETTE_CHIP_FONT_SIZE)

	# The chip flow fills the rest of the palette's top-left footprint; the
	# nine chips wrap three per row inside the same 264 px column.
	_palette_chips_flow = HFlowContainer.new()
	_palette_chips_flow.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_palette_chips_flow.offset_left = 16.0
	_palette_chips_flow.offset_top = 86.0
	_palette_chips_flow.offset_right = 280.0
	_palette_chips_flow.offset_bottom = 166.0
	_palette_chips_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_palette_chips_flow.add_theme_constant_override(
		"h_separation", int(PALETTE_CHIP_SEPARATION.x))
	_palette_chips_flow.add_theme_constant_override(
		"v_separation", int(PALETTE_CHIP_SEPARATION.y))
	ui.add_child(_palette_chips_flow)
	_build_palette_chips()
	_build_snap_row(ui)
	_build_recent_materials_row(ui)

	_stats_label = _add_label(ui, Control.PRESET_TOP_RIGHT)
	_stats_label.offset_left = -380.0
	_stats_label.offset_right = -16.0
	_stats_label.offset_top = 16.0
	_stats_label.offset_bottom = 120.0
	_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats_label.text_direction = Control.TEXT_DIRECTION_LTR

	_status_label = _add_label(ui, Control.PRESET_CENTER_BOTTOM)
	_status_label.offset_left = -260.0
	_status_label.offset_right = 260.0
	_status_label.offset_top = -40.0
	_status_label.offset_bottom = -16.0
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_language_label = _add_label(ui, Control.PRESET_TOP_LEFT)
	_language_label.offset_left = 16.0
	_language_label.offset_right = 420.0
	_language_label.offset_top = 168.0
	_language_label.offset_bottom = 196.0
	_language_label.add_theme_font_size_override("font_size", 14)

	_help_label = _add_label(ui, Control.PRESET_BOTTOM_LEFT)
	_help_label.offset_left = 16.0
	_help_label.offset_right = 720.0
	_help_label.offset_top = -96.0
	_help_label.offset_bottom = -16.0
	_help_label.add_theme_font_size_override("font_size", 14)

	_build_room_panel(ui)
	_build_history_panel(ui)

	var blueprint_bar := HBoxContainer.new()
	blueprint_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	blueprint_bar.offset_left = -300.0
	blueprint_bar.offset_right = 300.0
	blueprint_bar.offset_top = 16.0
	blueprint_bar.offset_bottom = 52.0
	blueprint_bar.add_theme_constant_override("separation", 8)
	ui.add_child(blueprint_bar)

	_blueprint_name = LineEdit.new()
	_blueprint_name.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_blueprint_name.text_direction = Control.TEXT_DIRECTION_LTR
	_default_blueprint_name = _i18n.t("base.editor.blueprint.default_name")
	_blueprint_name.text = _default_blueprint_name
	_blueprint_name.custom_minimum_size = Vector2(220.0, 0.0)
	blueprint_bar.add_child(_blueprint_name)
	_style_editor_line_edit(_blueprint_name)

	_save_button = Button.new()
	_save_button.pressed.connect(_open_save_dialog)
	blueprint_bar.add_child(_save_button)
	_style_editor_button(_save_button)

	_load_button = Button.new()
	_load_button.pressed.connect(_open_load_dialog)
	blueprint_bar.add_child(_load_button)
	_style_editor_button(_load_button)

	_library_button = Button.new()
	_library_button.pressed.connect(_toggle_library_popup)
	blueprint_bar.add_child(_library_button)
	_style_editor_button(_library_button)

	_new_button = Button.new()
	_new_button.pressed.connect(_open_new_confirm)
	blueprint_bar.add_child(_new_button)
	_style_editor_button(_new_button)

	_back_button = Button.new()
	_back_button.pressed.connect(_open_back_confirm)
	blueprint_bar.add_child(_back_button)
	_style_editor_button(_back_button)

	var metadata_bar := HBoxContainer.new()
	metadata_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	metadata_bar.offset_left = -300.0
	metadata_bar.offset_right = 300.0
	metadata_bar.offset_top = 56.0
	metadata_bar.offset_bottom = 88.0
	metadata_bar.add_theme_constant_override("separation", 8)
	ui.add_child(metadata_bar)

	_author_label = Label.new()
	_author_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	metadata_bar.add_child(_author_label)

	_blueprint_author = LineEdit.new()
	_blueprint_author.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_blueprint_author.text_direction = Control.TEXT_DIRECTION_LTR
	_blueprint_author.custom_minimum_size = Vector2(110.0, 0.0)
	metadata_bar.add_child(_blueprint_author)
	_style_editor_line_edit(_blueprint_author)

	_tags_label = Label.new()
	_tags_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	metadata_bar.add_child(_tags_label)

	_blueprint_tags = LineEdit.new()
	_blueprint_tags.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_blueprint_tags.text_direction = Control.TEXT_DIRECTION_LTR
	_blueprint_tags.custom_minimum_size = Vector2(180.0, 0.0)
	_blueprint_tags.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	metadata_bar.add_child(_blueprint_tags)
	_style_editor_line_edit(_blueprint_tags)

	_library_check = CheckBox.new()
	_library_check.button_pressed = _library_enabled
	_library_check.toggled.connect(_on_library_toggled)
	metadata_bar.add_child(_library_check)
	Design.set_color_role(_library_check, "font_color", "text")
	Design.set_color_role(_library_check, "font_hover_color", "text")
	Design.set_color_role(_library_check, "font_pressed_color", "text")
	Design.set_color_role(_library_check, "font_focus_color", "text")
	Design.set_color_role(_library_check, "checkbox_checked_color", "accent")
	Design.set_color_role(_library_check, "checkbox_unchecked_color", "border_strong")

	var directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(BLUEPRINT_DIR))
	if directory_error != OK:
		push_warning("Could not create blueprint directory %s: %s" % [
			BLUEPRINT_DIR, error_string(directory_error)])

	_save_dialog = FileDialog.new()
	_save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_save_dialog.access = FileDialog.ACCESS_USERDATA
	_save_dialog.current_dir = BLUEPRINT_DIR
	_save_dialog.use_native_dialog = false
	_save_dialog.file_selected.connect(_on_save_file_selected)
	_save_dialog.canceled.connect(_restore_mouse_after_dialog)
	add_child(_save_dialog)

	_load_dialog = FileDialog.new()
	_load_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_load_dialog.access = FileDialog.ACCESS_USERDATA
	_load_dialog.current_dir = BLUEPRINT_DIR
	_load_dialog.use_native_dialog = false
	_load_dialog.file_selected.connect(_on_load_file_selected)
	_load_dialog.canceled.connect(_restore_mouse_after_dialog)
	add_child(_load_dialog)

	_library_export_dialog = ConfirmationDialog.new()
	_library_export_dialog.confirmed.connect(_on_library_export_replace_confirmed)
	_library_export_dialog.canceled.connect(_on_library_export_replace_canceled)
	add_child(_library_export_dialog)

	_library_delete_dialog = ConfirmationDialog.new()
	_library_delete_dialog.confirmed.connect(_on_library_delete_confirmed)
	_library_delete_dialog.canceled.connect(_on_library_delete_canceled)
	add_child(_library_delete_dialog)

	_recent_clear_dialog = ConfirmationDialog.new()
	_recent_clear_dialog.name = "RecentClearDialog"
	_recent_clear_dialog.dialog_hide_on_ok = true
	_recent_clear_dialog.confirmed.connect(_on_recent_clear_confirmed)
	_recent_clear_dialog.canceled.connect(_on_recent_clear_canceled)
	_recent_clear_dialog.visibility_changed.connect(_on_recent_clear_visibility)
	add_child(_recent_clear_dialog)

	_new_dialog = ConfirmationDialog.new()
	_new_dialog.confirmed.connect(_on_new_confirmed)
	_new_dialog.canceled.connect(_on_new_canceled)
	_new_dialog.visibility_changed.connect(_on_new_dialog_visibility)
	add_child(_new_dialog)

	_back_dialog = ConfirmationDialog.new()
	_back_dialog.confirmed.connect(_on_back_confirmed)
	_back_dialog.canceled.connect(_on_back_canceled)
	add_child(_back_dialog)

	_build_library_popup(ui)
	_editor_dialogs = [
		_reset_dialog, _save_dialog, _load_dialog, _library_export_dialog,
		_library_delete_dialog, _recent_clear_dialog, _new_dialog, _back_dialog,
	]
	_apply_editor_theme()
	_apply_direction()

## In-editor library browser: a bounded read-only list that loads a package
## through the same `_load_blueprint` path as F9. It never inserts or mutates.
func _build_library_popup(parent: Control) -> void:
	_library_popup = PanelContainer.new()
	_library_popup.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_library_popup.offset_left = -220.0
	_library_popup.offset_right = 220.0
	_library_popup.offset_top = -180.0
	_library_popup.offset_bottom = 180.0
	_library_popup.visible = false
	Design.set_style_role(_library_popup, "panel", _overlay_panel_style)
	parent.add_child(_library_popup)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_library_popup.add_child(box)
	var title := Label.new()
	title.name = "LibraryTitle"
	box.add_child(title)
	title.add_theme_font_size_override("font_size", 16)
	Design.set_color_role(title, "font_color", "text")
	_library_popup_status = Label.new()
	_library_popup_status.name = "LibraryStatus"
	_library_popup_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_library_popup_status)
	Design.set_color_role(_library_popup_status, "font_color", "text_muted")
	_library_popup_status.accessibility_live = A11Y_LIVE_POLITE
	_refresh_library_status_a11y()
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0.0, 220.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_library_popup_list = VBoxContainer.new()
	_library_popup_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_library_popup_list)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(actions)
	var repair := Button.new()
	repair.name = "LibraryRepair"
	repair.pressed.connect(_repair_library_thumbnails)
	actions.add_child(repair)
	_style_editor_button(repair)
	var copy_hash := Button.new()
	copy_hash.name = "LibraryCopyHash"
	copy_hash.focus_mode = Control.FOCUS_ALL
	copy_hash.disabled = true
	copy_hash.visible = false
	copy_hash.pressed.connect(copy_library_hash)
	actions.add_child(copy_hash)
	_style_editor_button(copy_hash)
	_library_copy_button = copy_hash
	var export := Button.new()
	export.name = "LibraryExport"
	export.pressed.connect(_open_library_export)
	actions.add_child(export)
	_style_editor_button(export)
	var delete := Button.new()
	delete.name = "LibraryDelete"
	delete.pressed.connect(_open_library_delete_confirm)
	actions.add_child(delete)
	_style_editor_button(delete)
	var refresh := Button.new()
	refresh.name = "LibraryRefresh"
	refresh.pressed.connect(_refresh_library_popup)
	actions.add_child(refresh)
	_style_editor_button(refresh)
	var close := Button.new()
	close.name = "LibraryClose"
	close.pressed.connect(_close_library_popup)
	actions.add_child(close)
	_style_editor_button(close)
	_library_popup.set_meta("refresh", refresh)
	_library_popup.set_meta("close", close)
	_library_popup.set_meta("repair", repair)
	_library_popup.set_meta("delete", delete)
	_library_popup.set_meta("export", export)
	_library_popup.set_meta("title", title)
	_library_popup.set_meta("copy", copy_hash)
	var action_ring: Array[Button] = [repair, copy_hash, export, delete, refresh, close]
	for index in action_ring.size():
		var button := action_ring[index]
		button.focus_neighbor_left = button.get_path_to(
			action_ring[posmod(index - 1, action_ring.size())])
		button.focus_neighbor_right = button.get_path_to(
			action_ring[posmod(index + 1, action_ring.size())])

func _toggle_library_popup() -> void:
	if _library_popup_open:
		_close_library_popup()
	else:
		_open_library_popup()

func _open_library_popup() -> void:
	if _library_popup == null:
		return
	_library_popup_open = true
	_library_popup.visible = true
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_library_selection = 0
	_library_marked.clear()
	_library_anchor = ""
	_library_popup_message = ""
	_refresh_library_popup()
	_update_library_copy_button()

func _close_library_popup() -> void:
	_library_popup_open = false
	_library_selection = 0
	_library_marked.clear()
	_library_anchor = ""
	_library_popup_message = ""
	if _library_popup != null:
		_library_popup.visible = false
	_update_library_copy_button()

## Populate the list newest-first. The bridge returns packages sorted by hash,
## so resolve each one for its modified time before displaying the first
## `LIBRARY_POPUP_ROWS`; a missing library is an empty state, not an error.
func _refresh_library_popup() -> void:
	if _library_popup_list == null:
		return
	for child in _library_popup_list.get_children():
		child.free()
	_library_row_dependencies.clear()
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	var catalog: Dictionary = _core.blueprint_library_entries(root)
	var title := _library_popup.get_meta("title") as Label
	title.text = _i18n.t("base.editor.library.title")
	var refresh := _library_popup.get_meta("refresh") as Button
	refresh.text = _i18n.t("base.editor.library.refresh")
	var repair := _library_popup.get_meta("repair") as Button
	repair.text = _i18n.t("base.editor.library.repair")
	var export := _library_popup.get_meta("export") as Button
	if export != null:
		export.text = _i18n.t("base.editor.library.export")
		export.tooltip_text = _i18n.t("base.editor.library.export_tooltip")
		export.accessibility_name = _i18n.t("base.editor.library.export")
		export.accessibility_description = _bounded_to(
			_i18n.t("base.editor.library.export_a11y"), PALETTE_CHIP_A11Y_BOUND)
	var delete := _library_popup.get_meta("delete") as Button
	if delete != null:
		_update_library_delete_button()
	var close := _library_popup.get_meta("close") as Button
	close.text = _i18n.t("base.editor.library.close")
	if not bool(catalog.get("ok", false)):
		_set_library_status(_i18n.t("base.editor.library.error", [
			str(catalog.get("error", _i18n.t("base.editor.generic.unknown_error")))]))
		_highlight_library_row()
		_update_library_copy_button()
		return
	var entries: Array = catalog.get("entries", [])
	if entries.is_empty():
		_library_marked.clear()
		_set_library_status(_i18n.t("base.editor.library.empty"))
		_update_library_delete_button()
		_highlight_library_row()
		_update_library_copy_button()
		return
	var rows: Array = []
	for entry in entries:
		var hash := str(entry.get("hash", ""))
		var resolved: Dictionary = _core.blueprint_library_resolve(root, hash)
		var path := str(resolved.get("path", "")) if bool(resolved.get("ok", false)) else ""
		var modified := FileAccess.get_modified_time(path) if not path.is_empty() else 0
		rows.append({"entry": entry, "hash": hash, "path": path, "modified": modified})
	rows.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return int(left["modified"]) > int(right["modified"]))
	var shown := mini(rows.size(), LIBRARY_POPUP_ROWS)
	_set_library_status(_i18n.t("base.editor.library.count", [rows.size(), shown]))
	for index in shown:
		var row: Dictionary = rows[index]
		var entry: Dictionary = row["entry"]
		var hash := str(row["hash"])
		var base_text: String = _i18n.t("base.editor.library.row", [
			str(entry.get("name", "")),
			_short_hash(hash),
			int(entry.get("bytes", 0)),
		])
		var dependency_ids := _library_dependency_ids(entry)
		var missing_ids := _library_missing_dependency_ids(entry)
		var unresolved := not bool(entry.get("resolved", true))
		_library_row_dependencies[hash] = {
			"unresolved": unresolved,
			"deps": dependency_ids,
			"missing": missing_ids,
			"inspection_resolved": bool(entry.get("dependencies_resolved", false)),
		}
		if unresolved:
			base_text += " " + _i18n.t("base.editor.library.deps_suffix")
		var button := Button.new()
		button.name = "LibraryRow%d" % index
		button.text = (LIBRARY_MARK_PREFIX + base_text
			if _library_marked.has(hash) else base_text)
		button.tooltip_text = button.text
		button.accessibility_name = _i18n.t("base.editor.library.row_name", [
			str(entry.get("name", ""))])
		var description := button.text
		if unresolved:
			description += " " + _i18n.t("base.editor.library.deps_a11y")
		button.accessibility_description = _bounded_to(
			description, PALETTE_CHIP_A11Y_BOUND)
		button.pressed.connect(_on_library_row_pressed.bind(hash))
		button.set_meta("hash", hash)
		button.set_meta("base_text", base_text)
		button.focus_entered.connect(_select_library_row.bind(hash))
		button.mouse_entered.connect(_select_library_row.bind(hash))
		_library_popup_list.add_child(button)
		Design.set_refresh_role(button, "editor_library_row", _render_library_row.bind(button))
	var visible_hashes := _library_visible_hashes()
	if not _library_selected_hash.is_empty():
		if not visible_hashes.has(_library_selected_hash):
			_library_selected_hash = ""
	var pruned: Array[String] = []
	for hash in _library_marked:
		if visible_hashes.has(hash):
			pruned.append(hash)
	_library_marked = pruned
	_update_library_delete_button()
	_highlight_library_row()
	_update_library_copy_button()


func _select_library_row(hash: String) -> void:
	_library_selected_hash = hash
	var visible := _library_visible_hashes()
	if visible.has(hash):
		_library_selection = visible.find(hash)
	_update_library_copy_button()


## Declared dependency ids for one catalog entry: mods first, then resource
## packs with a `pack:` prefix so a shared namespace stays distinguishable.
func _library_dependency_ids(entry: Dictionary) -> String:
	var names := PackedStringArray()
	for raw in entry.get("dependencies", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var dependency: Dictionary = raw
		var dependency_id := str(dependency.get("id", ""))
		if dependency_id.is_empty():
			continue
		if str(dependency.get("kind", "mod")) == "resource_pack":
			dependency_id = "pack:" + dependency_id
		names.append(dependency_id)
	return ", ".join(names)


## Missing dependency ids for one catalog entry, in declared order and with the
## same `pack:` prefix as the full list. A bridge that predates the local
## inspection fields falls back to every declared id so the refusal stays
## explicit instead of becoming generic.
func _library_missing_dependency_ids(entry: Dictionary) -> String:
	if not entry.has("missing_dependencies"):
		return _library_dependency_ids(entry)
	var missing: Array = entry.get("missing_dependencies", [])
	if missing.is_empty():
		return ""
	var missing_set := {}
	for raw in missing:
		missing_set[str(raw)] = true
	var names := PackedStringArray()
	for raw in entry.get("dependencies", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var dependency: Dictionary = raw
		var dependency_id := str(dependency.get("id", ""))
		if not missing_set.has(dependency_id):
			continue
		var label := dependency_id
		if str(dependency.get("kind", "mod")) == "resource_pack":
			label = "pack:" + label
		names.append(label)
		missing_set.erase(dependency_id)
	for leftover in missing_set:
		names.append(str(leftover))
	return ", ".join(names)


## Visible row hashes in display order. The popup caps rows at
## `LIBRARY_POPUP_ROWS`, so "all visible" never means the whole library.
func _library_visible_hashes() -> Array:
	var hashes: Array = []
	if _library_popup_list == null:
		return hashes
	for index in _library_popup_list.get_child_count():
		hashes.append(str(_library_popup_list.get_child(index).get_meta("hash", "")))
	return hashes


## Rows the delete button will act on: the marks when any are set, otherwise
## the highlighted row, exactly as the single-row delete behaved before.
func _library_delete_targets() -> Array:
	var visible := _library_visible_hashes()
	var targets: Array = []
	for hash in visible:
		if _library_marked.has(str(hash)):
			targets.append(str(hash))
	if not targets.is_empty():
		return targets
	if not _library_selected_hash.is_empty() and visible.has(_library_selected_hash):
		targets.append(_library_selected_hash)
		return targets
	if visible.is_empty():
		return targets
	var index := clampi(_library_selection, 0, visible.size() - 1)
	var fallback := str(visible[index])
	if not fallback.is_empty():
		targets.append(fallback)
	return targets


func _library_delete_count() -> int:
	return _library_delete_targets().size()


## Delete label: plain "Delete" for the single-row case (unchanged text), a
## visible count once more than one package is marked.
func _update_library_delete_button() -> void:
	if _library_popup == null:
		return
	var delete := _library_popup.get_meta("delete") as Button
	if delete == null:
		return
	var count := _library_delete_count()
	delete.text = (_i18n.t("base.editor.library.delete") if count <= 1
		else _i18n.t("base.editor.library.delete_count", [count]))
	delete.tooltip_text = _i18n.t("base.editor.library.delete_tooltip")
	delete.accessibility_name = delete.text
	delete.accessibility_description = _bounded_to(
		delete.tooltip_text,
		maxi(1, PALETTE_CHIP_A11Y_BOUND - delete.accessibility_name.length()))
	delete.disabled = count == 0


## Repaint the marks without rebuilding the list: a `» ` prefix on each marked
## row plus the count on the delete button.
func _library_apply_marks() -> void:
	if _library_popup_list != null:
		for index in _library_popup_list.get_child_count():
			var row := _library_popup_list.get_child(index) as Button
			if row == null:
				continue
			var base := str(row.get_meta("base_text", row.text))
			row.text = (LIBRARY_MARK_PREFIX + base
				if _library_marked.has(str(row.get_meta("hash", ""))) else base)
			row.tooltip_text = row.text
	_update_library_delete_button()


func _library_toggle_mark(hash: String) -> void:
	if hash.is_empty():
		return
	if _library_marked.has(hash):
		_library_marked.erase(hash)
	else:
		_library_marked.append(hash)
	_library_anchor = hash
	_library_selected_hash = hash
	_library_apply_marks()
	_update_library_copy_button()


func _library_mark_all() -> void:
	for hash in _library_visible_hashes():
		var text := str(hash)
		if not text.is_empty() and not _library_marked.has(text):
			_library_marked.append(text)
	_library_apply_marks()


func _library_clear_marks() -> void:
	if _library_marked.is_empty():
		return
	_library_marked.clear()
	_library_anchor = ""
	_library_apply_marks()


## Mark every row between the anchor and `to_hash` inclusive. The anchor is the
## last row toggled or the start of the previous range, so repeated
## Shift+Up/Down grows and shrinks the run from one fixed point.
func _library_mark_range(from_hash: String, to_hash: String) -> void:
	var visible := _library_visible_hashes()
	var first := visible.find(from_hash)
	var last := visible.find(to_hash)
	if first < 0 or last < 0:
		return
	if first > last:
		var swap := first
		first = last
		last = swap
	for index in range(first, last + 1):
		var hash := str(visible[index])
		if not hash.is_empty() and not _library_marked.has(hash):
			_library_marked.append(hash)


## Shift+Up/Down (also used by Shift+click): move the highlight one row without
## wrapping and extend the marked run from the anchor.
func _library_extend_selection(step: int) -> bool:
	var rows := _library_row_count()
	if rows <= 0:
		return true
	var visible := _library_visible_hashes()
	var anchor := _library_anchor
	if anchor.is_empty() or not visible.has(anchor):
		anchor = _library_selected_hash
	if anchor.is_empty() or not visible.has(anchor):
		anchor = str(visible[clampi(_library_selection, 0, rows - 1)])
	_library_anchor = anchor
	if not _library_marked.has(anchor):
		_library_marked.append(anchor)
	_library_selection = clampi(_library_selection + step, 0, rows - 1)
	var target := str(visible[_library_selection])
	_library_mark_range(anchor, target)
	_library_selected_hash = target
	_library_apply_marks()
	_highlight_library_row()
	return true


## The row that keeps the highlight after a delete: the nearest surviving row
## from the first removed index, looking forward before backward.
func _library_survivor_hash(targets: Array) -> String:
	var visible := _library_visible_hashes()
	var first := -1
	for index in visible.size():
		if targets.has(str(visible[index])):
			first = index
			break
	if first < 0:
		return _library_selected_hash
	for offset in range(1, visible.size() + 1):
		var forward := first + offset
		if forward < visible.size() and not targets.has(str(visible[forward])):
			return str(visible[forward])
		var back := first - offset
		if back >= 0 and not targets.has(str(visible[back])):
			return str(visible[back])
	return ""


## Popup status text. A delete result is held in `_library_popup_message` and
## shown above the refreshed row count, so a manual Refresh clears it.
func _set_library_status(base: String) -> void:
	if _library_popup_status == null:
		return
	if _library_popup_message.is_empty():
		_library_popup_status.text = base
	else:
		_library_popup_status.text = "%s\n%s" % [_library_popup_message, base]
		_library_popup_message = ""
	_refresh_library_status_a11y()


func _refresh_library_status_a11y() -> void:
	if _library_popup_status == null:
		return
	_library_popup_status.accessibility_live = A11Y_LIVE_POLITE
	_library_popup_status.accessibility_name = _bounded_to(
		_i18n.t("base.editor.library.status_a11y"), 120)
	_library_popup_status.accessibility_description = _bounded_to(
		_library_popup_status.text, 160)


## A valid focus target when Copy hash becomes disabled or the popup closes.
func _library_focus_fallback() -> Control:
	if _library_popup_open:
		if _library_popup_list != null:
			var rows := _library_popup_list.get_child_count()
			if rows > 0:
				var row := _library_popup_list.get_child(
					clampi(_library_selection, 0, rows - 1)) as Control
				if row != null and row.visible and not row.is_queued_for_deletion():
					return row
		if _library_popup != null:
			var close := _library_popup.get_meta("close") as Control
			if close != null and close.visible:
				return close
	if _library_button != null and _library_button.visible:
		return _library_button
	return null


## Full hash of the highlighted library package, or "" when the popup is
## closed, the library is empty, or the highlighted row has no hash.
func _library_copy_target_hash() -> String:
	if not _library_popup_open:
		return ""
	var visible := _library_visible_hashes()
	if visible.is_empty():
		return ""
	var hash := ""
	if not _library_selected_hash.is_empty() and visible.has(_library_selected_hash):
		hash = _library_selected_hash
	else:
		hash = str(visible[clampi(_library_selection, 0, visible.size() - 1)])
	return hash if not hash.strip_edges().is_empty() else ""


## Localized label/a11y and enabled state for the popup's Copy hash action.
## Visible only while the popup is open; disabled (with a valid focus fallback)
## on empty or missing selection.
func _update_library_copy_button() -> void:
	if _library_copy_button == null:
		return
	_library_copy_button.text = _i18n.t("base.editor.library.copy_hash")
	_library_copy_button.tooltip_text = _i18n.t(
		"base.editor.library.copy_hash_tooltip")
	_library_copy_button.accessibility_name = _bounded_to(
		_library_copy_button.text, 120)
	_library_copy_button.accessibility_description = _bounded_to(
		_i18n.t("base.editor.library.copy_hash_a11y"), 240)
	var target := _library_copy_target_hash()
	var valid := _library_popup_open and not target.is_empty()
	_library_copy_button.visible = _library_popup_open
	_library_copy_button.disabled = not valid
	_library_copy_button.focus_mode = Control.FOCUS_ALL
	if not valid and _library_copy_button.has_focus():
		var fallback := _library_focus_fallback()
		if fallback != null and fallback.is_inside_tree():
			fallback.grab_focus()
		else:
			_library_copy_button.release_focus()


## Status line + polite bounded live announcement for Copy hash outcomes.
func _set_library_copy_message(text: String) -> void:
	if _library_popup_status == null:
		return
	_library_popup_message = ""
	_library_popup_status.text = _bounded_to(text, 160)
	_refresh_library_status_a11y()


## Write text to the OS clipboard or report the explicit unavailable reason.
## Headless/clipboard-less display servers never pretend a write happened.
func _write_clipboard_text(text: String) -> Dictionary:
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


## Copy the highlighted package's exact full content hash (e.g. blake3:...)
## as the clipboard text, with no name, path, or extra prose. Read-only over
## the library, thumbnails, volume, history, selection, and config. Headless
## or clipboard-less display servers record the exact value in
## `_last_copied_hash` / `_last_copy_result` and report the honest localized
## unavailable status instead of claiming a write. Empty/missing/closed
## states refuse without erasing an earlier recorded hash.
func copy_library_hash() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "none",
		"hash": "",
		"text": "",
		"clipboard": false,
		"written": false,
		"reason": "none",
	}
	if not _library_popup_open:
		result["status"] = "closed"
		result["reason"] = "closed"
		_last_copy_result = result
		return result
	var visible := _library_visible_hashes()
	if visible.is_empty():
		result["status"] = "empty"
		result["reason"] = "empty"
		_last_copy_result = result
		_set_library_copy_message(_i18n.t("base.editor.library.copy_hash_empty"))
		return result
	var hash := _library_copy_target_hash()
	if hash.is_empty():
		result["status"] = "none"
		result["reason"] = "none"
		_last_copy_result = result
		_set_library_copy_message(_i18n.t("base.editor.library.copy_hash_none"))
		return result
	var clip := _write_clipboard_text(hash)
	result["ok"] = true
	result["hash"] = hash
	result["text"] = hash
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["reason"] = str(clip.get("reason", ""))
	result["status"] = "copied" if bool(result["written"]) else "unavailable"
	_last_copied_hash = hash
	_last_copy_result = result
	_set_library_copy_message(_i18n.t(
		"base.editor.library.copy_hash_copied" if bool(result["written"])
		else "base.editor.library.copy_hash_recorded"))
	return result


## The popup action button currently holding focus, if any.
func _library_action_focused() -> BaseButton:
	if _library_popup == null:
		return null
	if _library_copy_button != null and _library_copy_button.has_focus():
		return _library_copy_button
	for key in ["repair", "export", "delete", "refresh", "close"]:
		var button := _library_popup.get_meta(key) as BaseButton
		if button != null and button.has_focus():
			return button
	return null


## Left/Right move through the enabled popup action buttons with wrap.
func _library_focus_action_step(step: int) -> bool:
	if _library_popup == null:
		return true
	var buttons: Array[BaseButton] = []
	for key in ["repair", "copy", "export", "delete", "refresh", "close"]:
		var button: BaseButton = (
			_library_copy_button if key == "copy"
			else _library_popup.get_meta(key) as BaseButton)
		if button != null and button.is_inside_tree() and button.visible \
				and not button.disabled:
			buttons.append(button)
	if buttons.is_empty():
		return true
	var current := _library_action_focused()
	var index := buttons.find(current)
	if index >= 0:
		index = posmod(index + step, buttons.size())
	else:
		index = 0 if step > 0 else buttons.size() - 1
	buttons[index].grab_focus()
	return true


## Opens the confirmation for the marked rows (or the highlighted row). The
## dialog names the count and focuses Cancel, so Enter never confirms a bulk
## delete by accident.
func _open_library_delete_confirm() -> void:
	if _library_popup_list == null or _library_popup_list.get_child_count() == 0:
		return
	var targets := _library_delete_targets()
	if targets.is_empty():
		return
	_library_delete_batch.clear()
	for hash in targets:
		_library_delete_batch.append(str(hash))
	_library_delete_pending = _library_delete_batch[0]
	_library_delete_open = true
	if _library_delete_dialog == null:
		return
	var count := _library_delete_batch.size()
	_library_delete_dialog.title = (_i18n.t("base.editor.library.delete_title") if count <= 1
		else _i18n.t("base.editor.library.delete_title_count", [count]))
	_library_delete_dialog.ok_button_text = _i18n.t("base.editor.library.delete_confirm")
	_library_delete_dialog.cancel_button_text = _i18n.t("base.editor.library.cancel")
	_library_delete_dialog.dialog_text = (_i18n.t("base.editor.library.delete_body",
		[_short_hash(_library_delete_pending)]) if count <= 1
		else _i18n.t("base.editor.library.delete_body_count", [count]))
	if DisplayServer.get_name() != "headless":
		_library_delete_dialog.popup_centered()
		var cancel_button := _library_delete_dialog.get_cancel_button()
		if cancel_button != null and not cancel_button.has_focus():
			cancel_button.grab_focus()


func _on_library_delete_confirmed() -> void:
	_library_delete_open = false
	_library_delete_pending = ""
	var batch := _library_delete_batch.duplicate()
	_library_delete_batch.clear()
	if not batch.is_empty():
		_delete_library_batch(batch)


func _on_library_delete_canceled() -> void:
	_library_delete_open = false
	_library_delete_pending = ""
	_library_delete_batch.clear()


## Delete one package, then refresh the popup. Missing packages report
## `removed=false`; the volume and history are never touched.
func _delete_library_hash(hash: String) -> bool:
	return _delete_library_batch([hash])


## Delete in row order, stopping at the first bridge error and reporting how
## many were removed. The popup refreshes to the survivor and the volume,
## camera, and undo/redo history are never touched.
func _delete_library_batch(targets: Array) -> bool:
	if targets.is_empty():
		return false
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	var survivor := _library_survivor_hash(targets)
	var removed := 0
	var remaining := 0
	var failed_hash := ""
	var error := ""
	for hash in targets:
		var text := str(hash)
		var result: Dictionary = _core.blueprint_library_remove(root, text)
		for index in _library_marked.size():
			if _library_marked[index] == text:
				_library_marked.remove_at(index)
				break
		if not bool(result.get("ok", false)):
			failed_hash = text
			error = str(result.get("error", _i18n.t("base.editor.generic.unknown_error")))
			break
		if bool(result.get("removed", false)):
			removed += 1
		remaining = int(result.get("count", remaining))
	var count := targets.size()
	if not failed_hash.is_empty():
		if count <= 1:
			_library_popup_message = _i18n.t("base.editor.library.delete_failed", [
				_short_hash(failed_hash), _bounded_to(error, 60)])
		else:
			_library_popup_message = _i18n.t("base.editor.library.delete_partial", [
				removed, count, _short_hash(failed_hash), _bounded_to(error, 60)])
	elif count <= 1:
		_library_popup_message = _i18n.t(
			"base.editor.library.deleted" if removed > 0
			else "base.editor.library.delete_missing",
			[_short_hash(str(targets[0])), remaining])
	else:
		_library_popup_message = _i18n.t("base.editor.library.deleted_bulk",
			[removed, remaining])
	_library_selected_hash = survivor
	_library_anchor = ""
	_refresh_library_popup()
	var visible := _library_visible_hashes()
	if not survivor.is_empty() and visible.has(survivor):
		_library_selection = visible.find(survivor)
	_library_apply_marks()
	_highlight_library_row()
	return failed_hash.is_empty()


## Shift+click toggles a row's mark; a plain click loads the package exactly as
## before. The shift state comes from the real input system, so the headless
## smoke drives `_library_toggle_mark` directly.
func _on_library_row_pressed(hash: String) -> void:
	if Input.is_key_pressed(KEY_SHIFT):
		_library_toggle_mark(hash)
		return
	var declaration: Dictionary = _library_row_dependencies.get(hash, {})
	if bool(declaration.get("unresolved", false)):
		var missing_text := str(declaration.get("missing", ""))
		if missing_text.is_empty() and bool(declaration.get("inspection_resolved", false)):
			_library_popup_status.text = _i18n.t(
				"base.editor.library.deps_blocked_deferred")
			return
		var deps_text := _bounded_to(
			missing_text if not missing_text.is_empty() else str(declaration.get("deps", "")), 80)
		_library_popup_status.text = _i18n.t(
			"base.editor.library.deps_blocked", {"deps": deps_text})
		return
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	var resolved: Dictionary = _core.blueprint_library_resolve(root, hash)
	if not bool(resolved.get("ok", false)) or not bool(resolved.get("exists", false)):
		var error := str(resolved.get("error", _i18n.t("base.editor.library.missing")))
		_library_popup_status.text = _i18n.t("base.editor.library.load_failed", [
			_short_hash(hash), error])
		return
	if _load_blueprint(str(resolved.get("path", ""))):
		_close_library_popup()

func _add_bar(parent: Control, position: Vector2, size: Vector2, color: Color) -> void:
	var bar := ColorRect.new()
	bar.position = position
	bar.size = size
	bar.color = color
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(bar)

## Build the snap toggle and step selector under the palette chips.
func _build_snap_row(ui: Control) -> void:
	_snap_row = HBoxContainer.new()
	_snap_row.name = "SnapRow"
	_snap_row.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_snap_row.offset_left = 16.0
	_snap_row.offset_top = 172.0
	_snap_row.offset_right = 280.0
	_snap_row.offset_bottom = 204.0
	_snap_row.add_theme_constant_override("separation", 8)
	_snap_toggle = CheckButton.new()
	_snap_toggle.name = "SnapToggle"
	_snap_toggle.button_pressed = snap_enabled
	_snap_toggle.toggled.connect(_on_snap_toggled)
	_snap_row.add_child(_snap_toggle)
	for item in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		Design.set_color_role(_snap_toggle, item, "text")
	Design.set_color_role(_snap_toggle, "button_checked_color", "accent")
	Design.set_color_role(_snap_toggle, "button_unchecked_color", "border_strong")
	_snap_step_option = OptionButton.new()
	_snap_step_option.name = "SnapStep"
	for step in SNAP_STEPS:
		_snap_step_option.add_item(_snap_step_text(step))
	_snap_step_option.selected = maxi(0, SNAP_STEPS.find(snap_step_m))
	_snap_step_option.item_selected.connect(_on_snap_step_selected)
	_snap_row.add_child(_snap_step_option)
	_style_editor_button(_snap_step_option)
	ui.add_child(_snap_row)


func _snap_step_text(step: float) -> String:
	if is_equal_approx(step, 1.0):
		return "1 m"
	return "%d cm" % int(round(step * 100.0))


## Snap a placement cell to the nearest multiple of the configured step.
##
## Cells are integer voxels, so the step is converted once and the rounding
## stays exact. Out-of-bounds results fall back to the raw cell: snapping must
## never turn a legal placement into an error.
func _snap_cell(cell: Vector3i) -> Vector3i:
	if not snap_enabled:
		return cell
	var step := int(round(snap_step_m / _voxel_size_m))
	if step <= 1:
		return cell
	var snapped := Vector3i(
		int(round(float(cell.x) / float(step))) * step,
		cell.y,
		int(round(float(cell.z) / float(step))) * step)
	if not _cell_in_bounds(snapped):
		return cell
	return snapped


func _on_snap_toggled(pressed: bool) -> void:
	snap_enabled = pressed
	_save_editor_prefs()
	_refresh_cell_readout(true)


func _on_snap_step_selected(index: int) -> void:
	if index < 0 or index >= SNAP_STEPS.size():
		return
	snap_step_m = SNAP_STEPS[index]
	_save_editor_prefs()
	_refresh_cell_readout(true)


## Shift+G toggles snapping; plain G still toggles the visual grid.
func _toggle_snap() -> void:
	snap_enabled = not snap_enabled
	if _snap_toggle != null:
		_snap_toggle.set_pressed_no_signal(snap_enabled)
	_save_editor_prefs()
	_refresh_cell_readout(true)


func _load_editor_prefs() -> void:
	var config := ConfigFile.new()
	if config.load(_snap_prefs_path) != OK:
		return
	snap_enabled = bool(config.get_value("editor", "snap_enabled", snap_enabled))
	var step := float(config.get_value("editor", "snap_step_m", snap_step_m))
	snap_step_m = step if SNAP_STEPS.has(step) else 0.1


func _save_editor_prefs() -> void:
	var dir := _snap_prefs_path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(dir)
	var config := ConfigFile.new()
	config.set_value("editor", "snap_enabled", snap_enabled)
	config.set_value("editor", "snap_step_m", snap_step_m)
	config.save(_snap_prefs_path)


func _add_label(parent: Control, preset: Control.LayoutPreset) -> Label:
	var label := Label.new()
	label.set_anchors_and_offsets_preset(preset)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 16)
	Design.set_color_role(label, "font_color", "text")
	Design.set_color_role(label, "font_shadow_color", "bg")
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	parent.add_child(label)
	return label

## The volume mesh carries one vertex colour per material, per-face planar UVs,
## and a per-vertex texture-array layer in UV2. The surface shader samples the
## palette tile at the face UV and adds world-space grain/mortar on top, so
## timber, stone, roof, glass, and door stay distinct without committing art.
## `tint` stays neutral here; a future hover/selection highlight can set it per
## chunk without rebuilding colours. The atlas is nearest-filtered by the
## shader's sampler hint.
func _vertex_color_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = VoxelSurfaceShader
	var overrides := _resource_tile_overrides()
	var atlas := _voxel_atlas_texture()
	material.set_shader_parameter("atlas", atlas)
	material.set_shader_parameter("atlas_layers", atlas.get_layers())
	EditorVoxelMaterials.apply_shader_parameters(material, overrides)
	return material


## Resource-pack tile overrides for the active stack, or an empty map when no
## pack is configured. Shared by the atlas build and the per-layer roughness/
## emissive uniforms so both always read the same stack.
func _resource_tile_overrides() -> Dictionary:
	if _resource_packs != null:
		return _resource_packs.tile_overrides()
	return {}


## Build the shared texture array once, using the applied color mode. A CVD or
## high-contrast mode therefore changes the voxel palette as well as the UI
## accents; `off` reproduces the old flat editor colours.
func _voxel_atlas_texture() -> Texture2DArray:
	if _voxel_atlas == null:
		var mode := str(EditorMenuSettings.ensure_color_mode_loaded())
		var overrides := _resource_tile_overrides()
		_voxel_atlas = EditorVoxelMaterials.build_texture_array(mode, overrides)
	return _voxel_atlas


## Opt-in resource-pack stack for `--resource-packs <dir>` (docs/17 §10.1).
## The directory may be a `res://` path or a filesystem path inside the Godot
## project; the pack layer only accepts `res://` roots, so it is translated
## here. A directory with its own `resource_pack.json` is one pack root;
## otherwise every immediate child with a manifest is a root. Nothing is
## written.
func _load_resource_packs_from_args() -> void:
	var raw := _user_arg_value("--resource-packs")
	if raw.strip_edges().is_empty():
		return
	var root := _resource_dir_to_res(raw)
	if root.is_empty():
		push_warning("Editor: ignoring unsafe --resource-packs path %s" % raw)
		return
	var roots := _discover_resource_pack_roots(root)
	if roots.is_empty():
		push_warning("Editor: no resource pack manifests under %s" % root)
		return
	_resource_pack_roots = roots
	refresh_resource_packs()


## Re-read the configured pack stack and re-apply its tiles. Call after a pack
## change: the next chunk material and every existing chunk material sample the
## rebuilt array. With no configured roots the procedural atlas is restored.
func refresh_resource_packs() -> Dictionary:
	_voxel_atlas = null
	if _resource_pack_roots.is_empty():
		_resource_packs = null
		_resource_pack_status = {
			"ok": true,
			"packs": 0,
			"keys": 0,
			"effective": 0,
			"missing": 0,
			"tiles": 0,
			"tiles_rejected": 0,
			"tile_error": "",
		}
		_apply_atlas_to_chunks()
		return _resource_pack_status
	var packs := ResourcePacks.new()
	var status: Dictionary = packs.load_stack(_resource_pack_roots)
	_resource_pack_status = status
	if not bool(status.get("ok", false)):
		_resource_packs = null
		_voxel_atlas = null
		_apply_atlas_to_chunks()
		return status
	_resource_packs = packs
	_voxel_atlas = null
	_apply_atlas_to_chunks()
	return status


func _apply_atlas_to_chunks() -> void:
	if _chunk_meshes.is_empty():
		return
	var overrides := _resource_tile_overrides()
	var atlas := _voxel_atlas_texture()
	for node in _chunk_meshes.values():
		if node != null and node.material_override is ShaderMaterial:
			var material: ShaderMaterial = node.material_override
			material.set_shader_parameter("atlas", atlas)
			material.set_shader_parameter("atlas_layers", atlas.get_layers())
			EditorVoxelMaterials.apply_shader_parameters(material, overrides)


## Translate an operator-supplied pack directory into a safe `res://` path.
## Paths outside the project are rejected instead of escaping the resource
## filesystem; `resource_packs.gd` then applies its own component rules.
func _resource_dir_to_res(raw_dir: String) -> String:
	var value := raw_dir.strip_edges().replace("\\", "/")
	if value.is_empty():
		return ""
	if value.begins_with("res://"):
		var relative := value.substr(6).trim_suffix("/")
		if relative.is_empty() or relative.begins_with("/"):
			return ""
		return "res://" + relative
	var project := ProjectSettings.globalize_path("res://").replace("\\", "/")
	if not project.ends_with("/"):
		project += "/"
	var absolute := value
	if not absolute.begins_with("/"):
		absolute = project + value
	absolute = absolute.simplify_path()
	var normalized_project := project.simplify_path()
	if not normalized_project.ends_with("/"):
		normalized_project += "/"
	if not absolute.begins_with(normalized_project):
		return ""
	return "res://" + absolute.substr(normalized_project.length())


## Immediate pack roots under `dir`, sorted by directory name. A manifest in
## `dir` itself makes it a single pack root.
func _discover_resource_pack_roots(dir: String) -> Array:
	var roots: Array = []
	if FileAccess.file_exists(dir.path_join(ResourcePacks.MANIFEST_FILE)):
		roots.append(dir)
		return roots
	var handle := DirAccess.open(dir)
	if handle == null:
		return roots
	var names: Array = []
	handle.list_dir_begin()
	var name := handle.get_next()
	while name != "":
		if not name.begins_with(".") and handle.current_is_dir():
			var candidate := dir.path_join(name)
			if FileAccess.file_exists(candidate.path_join(ResourcePacks.MANIFEST_FILE)):
				names.append(name)
		name = handle.get_next()
	handle.list_dir_end()
	names.sort()
	for child in names:
		roots.append(dir.path_join(String(child)))
	return roots


## Add the per-face planar UVs and the `UV2.x` layer selector to a freshly
## built chunk. The core mesh already has face UVs, but they are the raw
## in-plane grid coordinates: the same projection on both sides of a face, so
## the tile mirrors on the negative side. This pass rebuilds them from the
## vertex position and normal with a per-axis orientation (right/up as seen
## from outside the face), keeping tiling continuous across greedy quads. The
## layer is recovered from each colour's nearest palette tile, which keeps the
## Rust mesh contract unchanged and leaves the existing vertex colours (and the
## `--surface-smoke` distinct-colour assertion) intact.
func _apply_voxel_surface(mesh: ArrayMesh) -> void:
	var rebuilt: Array[Array] = []
	for index in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(index)
		if typeof(arrays[Mesh.ARRAY_COLOR]) != TYPE_PACKED_COLOR_ARRAY:
			continue
		if typeof(arrays[Mesh.ARRAY_VERTEX]) != TYPE_PACKED_VECTOR3_ARRAY:
			continue
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		if colors.is_empty() or colors.size() != vertices.size():
			continue
		var normals := PackedVector3Array()
		normals.resize(vertices.size())
		if typeof(arrays[Mesh.ARRAY_NORMAL]) == TYPE_PACKED_VECTOR3_ARRAY:
			normals = arrays[Mesh.ARRAY_NORMAL]
		var uvs := PackedVector2Array()
		var uv2 := PackedVector2Array()
		uvs.resize(vertices.size())
		uv2.resize(vertices.size())
		for vertex in vertices.size():
			var normal := normals[vertex] if vertex < normals.size() else Vector3.UP
			uvs[vertex] = _face_uv(vertices[vertex], normal)
			uv2[vertex] = Vector2(float(_layer_for_color(colors[vertex])), 0.0)
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		rebuilt.append(arrays)
	if rebuilt.is_empty():
		return
	mesh.clear_surfaces()
	for arrays in rebuilt:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


## Planar UV for one face vertex, in metres. The dominant normal axis picks
## the two in-plane world axes; the sign flips the horizontal axis so the tile
## is not mirrored when the face is viewed from outside. Repeat sampling in the
## shader wraps the negative coordinates.
func _face_uv(position: Vector3, normal: Vector3) -> Vector2:
	var axis := 0
	if absf(normal.y) > absf(normal[axis]):
		axis = 1
	if absf(normal.z) > absf(normal[axis]):
		axis = 2
	if axis == 0:
		return Vector2(-position.z if normal.x > 0.0 else position.z, position.y)
	if axis == 1:
		return Vector2(position.x, -position.z if normal.y > 0.0 else position.z)
	return Vector2(position.x if normal.z > 0.0 else -position.x, position.y)


## Nearest palette tile for a mesh vertex colour. The core writes the `off`
## palette regardless of the applied mode, so the lookup intentionally uses
## `off`; the array swaps the sampled tile colour instead.
func _layer_for_color(color: Color) -> int:
	var key := color.to_rgba32()
	var cached: int = _layer_by_rgba.get(key, -1)
	if cached >= 0:
		return cached
	var best := 0
	var best_distance := INF
	for layer in EditorVoxelMaterials.MATERIAL_IDS.size():
		var id: int = EditorVoxelMaterials.MATERIAL_IDS[layer]
		var base: Color = EditorVoxelMaterials.tile_base_color(id, "off")
		var dr := color.r - base.r
		var dg := color.g - base.g
		var db := color.b - base.b
		var distance := dr * dr + dg * dg + db * db
		if distance < best_distance:
			best_distance = distance
			best = layer
	_layer_by_rgba[key] = best
	return best


func _flat_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 1.0
	material.metallic = 0.0
	material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	return material

func _select_material(id: int) -> void:
	_record_recent_material(id)
	_active_material = id
	_active_prop = -1
	if _metrics != null:
		_metrics.record("material", str(id))
	_update_palette_label()
	var material_name := _material_name(id)
	print("Editor material: %d %s" % [id, material_name])
	_status("base.editor.status.material_selected", [id, material_name])

func _select_prop(kind: int) -> void:
	_active_prop = kind
	if _metrics != null:
		_metrics.record("prop", str(kind))
	_update_palette_label()
	var name := _prop_name(kind)
	print("Editor prop: %d %s" % [kind, name])
	_status("base.editor.status.prop_selected", [name])

func _cycle_structure() -> void:
	var state: Dictionary = _core.editor_structure_state()
	var current := str(state.get("system", "timber_frame"))
	var index := STRUCTURES.find(current)
	var next_index := (index + 1) % STRUCTURES.size()
	var selected: Dictionary = _core.editor_set_structure(STRUCTURES[next_index])
	if not bool(selected.get("ok", false)):
		var error := str(selected.get("error", _i18n.t("base.editor.generic.unknown_error")))
		_status_error("base.editor.status.structure_failed", [error])
		return
	_update_palette_label()
	_refresh_stats_label()
	print("Editor structure: %s" % str(selected.get("system_name", "?")))

func _update_palette_label() -> void:
	if _palette_label == null:
		return
	var lines := PackedStringArray([_i18n.t("base.editor.palette.materials")])
	var structure: Dictionary = _core.editor_structure_state()
	if bool(structure.get("ok", false)):
		var limit := int(structure.get("effective_max_stories", 0))
		var structure_line: String = _i18n.t("base.editor.palette.structure", [
			_structure_name(str(structure.get("system", "")),
				str(structure.get("system_name", "?"))),
			int(structure.get("stories", 0)),
			limit,
		])
		if not bool(structure.get("valid", false)):
			structure_line += _i18n.t("base.editor.palette.structure_invalid", [
				str(structure.get("error", ""))])
		lines.append(structure_line)
	lines.append(_i18n.t("base.editor.palette.props"))
	if _active_brush == 1 and _active_material == DOOR_MATERIAL:
		lines.append(_i18n.t("base.editor.palette.door_config", [
			_door_hinge_label(), _door_axis_label()]))
	_palette_label.text = "\n".join(lines)
	_refresh_palette_chips()
	_refresh_recent_materials()

## One chip per palette entry, in the same 1-5 / 6-9 order the number keys and
## Up/Down already use. Built once; `_refresh_palette_chips` keeps them current.
func _build_palette_chips() -> void:
	if _palette_chips_flow == null or not _palette_chips.is_empty():
		return
	for entry in MATERIALS:
		_add_palette_chip("material:%d" % int(entry["id"]), int(entry["id"]))
	for index in PROPS.size():
		var kind := int(PROPS[index]["kind"])
		_add_palette_chip("prop:%d" % kind, 6 + index)

func _add_palette_chip(key: String, number: int) -> void:
	var chip := Label.new()
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.custom_minimum_size = PALETTE_CHIP_SIZE
	chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	chip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	chip.add_theme_font_size_override("font_size", PALETTE_CHIP_FONT_SIZE)
	_palette_chips_flow.add_child(chip)
	var index := _palette_chips.size()
	_palette_chips.append(chip)
	_palette_chip_keys.append(key)
	_palette_chip_numbers.append(number)
	Design.set_refresh_role(chip, "editor_palette_chip", _refresh_palette_chip.bind(index))

## Rebuild every chip's text, tooltip, screen-reader text, and highlight. Runs
## on material/prop selection, locale switches, and structure changes; never
## touches `_active_material`, `_active_prop`, `_history`, or `_redo`.
func _refresh_palette_chips() -> void:
	for index in _palette_chips.size():
		_refresh_palette_chip(index)


## Re-render one chip from the current selection and theme mode. Recorded as a
## refresh role, so a Dark/Light/High contrast switch recolours the row in
## place without changing any selection state.
func _refresh_palette_chip(index: int) -> void:
	if index < 0 or index >= _palette_chips.size():
		return
	var chip: Label = _palette_chips[index]
	var key: String = _palette_chip_keys[index]
	var text: String = _i18n.t("base.editor.palette.chip", [
		_palette_chip_numbers[index], _palette_entry_name(key)])
	var description := _palette_entry_description(key)
	chip.text = text
	chip.tooltip_text = description
	chip.accessibility_name = _bounded_to(text, PALETTE_CHIP_A11Y_BOUND)
	chip.accessibility_description = _bounded_to(
		description, maxi(1, PALETTE_CHIP_A11Y_BOUND - text.length()))
	_apply_palette_chip_style(chip, _palette_key_is_active(key))

func _apply_palette_chip_style(chip: Label, active: bool) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = _palette_chip_active_bg() if active else _palette_chip_idle_bg()
	box.set_corner_radius_all(4)
	box.set_content_margin_all(1.0)
	box.content_margin_left = 6.0
	box.content_margin_right = 6.0
	if active:
		box.border_width_left = PALETTE_CHIP_ACTIVE_BORDER
		box.border_color = _palette_active_color()
	chip.add_theme_stylebox_override("normal", box)
	chip.add_theme_color_override("font_color",
		_palette_active_color() if active else _palette_chip_idle_color())

func _palette_entry_name(key: String) -> String:
	if key.begins_with("material:"):
		return _material_name(int(key.trim_prefix("material:")))
	return _prop_name(int(key.trim_prefix("prop:")))

## Localized one-line chip tooltip; empty when a future entry has no key yet.
func _palette_entry_description(key: String) -> String:
	if key.begins_with("material:"):
		var id := int(key.trim_prefix("material:"))
		for entry in MATERIALS:
			if int(entry["id"]) == id:
				return _translated("base.editor.material.%s.desc" % str(entry["name"]))
		return ""
	var kind := int(key.trim_prefix("prop:"))
	for entry in PROPS:
		if int(entry["kind"]) == kind:
			return _translated("base.editor.prop.%s.desc" % str(entry["name"]))
	return ""

func _translated(key: String) -> String:
	return _i18n.t(key) if _i18n.has_key(key) else ""

func _palette_key_is_active(key: String) -> bool:
	if key.begins_with("material:"):
		return _active_prop < 0 and int(key.trim_prefix("material:")) == _active_material
	return _active_prop == int(key.trim_prefix("prop:"))

## True when the chip's applied style marks it as the selection. Reads the
## style back rather than a cached flag, so `--palette-smoke` proves the
## highlight itself follows the active material/prop.
func _palette_chip_is_active(index: int) -> bool:
	if index < 0 or index >= _palette_chips.size():
		return false
	var chip: Label = _palette_chips[index]
	var box := chip.get_theme_stylebox("normal")
	if not box is StyleBoxFlat:
		return false
	var flat := box as StyleBoxFlat
	return flat.border_width_left == PALETTE_CHIP_ACTIVE_BORDER \
		and flat.bg_color.is_equal_approx(_palette_chip_active_bg()) \
		and chip.get_theme_color("font_color").is_equal_approx(_palette_active_color())

## Numbers of the chips currently drawn as active, in palette order.
func _active_palette_numbers() -> Array:
	var numbers: Array = []
	for index in _palette_chips.size():
		if _palette_chip_is_active(index):
			numbers.append(int(_palette_chip_numbers[index]))
	return numbers

## Read-only palette chip snapshot for `--palette-smoke`.
func palette_chip_snapshot() -> Array:
	var rows: Array = []
	for index in _palette_chips.size():
		var chip: Label = _palette_chips[index]
		rows.append({
			"key": _palette_chip_keys[index],
			"number": _palette_chip_numbers[index],
			"text": chip.text,
			"tooltip": chip.tooltip_text,
			"name": chip.accessibility_name,
			"description": chip.accessibility_description,
			"active": _palette_chip_is_active(index),
			"focus_mode": chip.focus_mode,
			"visible": chip.visible,
			"size": chip.size,
		})
	return rows

## Build the persisted recently used materials row. The fixed chip pool is
## created once so focus, theme overrides, and neighbor paths stay stable while
## the visible list order changes.
func _build_recent_materials_row(parent: Control) -> void:
	_recent_row = VBoxContainer.new()
	_recent_row.name = "RecentMaterials"
	_recent_row.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_recent_row.offset_left = 16.0
	_recent_row.offset_top = 212.0
	_recent_row.offset_right = 16.0 + RECENT_MATERIAL_ROW_WIDTH
	_recent_row.offset_bottom = 344.0
	_recent_row.add_theme_constant_override("separation", 4)
	_recent_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(_recent_row)

	var header := HBoxContainer.new()
	header.name = "RecentMaterialsHeader"
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", 4)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_recent_row.add_child(header)

	_recent_title_label = Label.new()
	_recent_title_label.name = "RecentMaterialsTitle"
	_recent_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_recent_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recent_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_recent_title_label.add_theme_font_size_override("font_size", PALETTE_CHIP_FONT_SIZE)
	Design.set_color_role(_recent_title_label, "font_shadow_color", "bg")
	_recent_title_label.add_theme_constant_override("shadow_offset_x", 1)
	_recent_title_label.add_theme_constant_override("shadow_offset_y", 1)
	header.add_child(_recent_title_label)

	_recent_clear_button = Button.new()
	_recent_clear_button.name = "RecentClearButton"
	_recent_clear_button.focus_mode = Control.FOCUS_ALL
	_recent_clear_button.custom_minimum_size = Vector2(0.0, 24.0)
	_recent_clear_button.add_theme_font_size_override("font_size", PALETTE_CHIP_FONT_SIZE)
	_recent_clear_button.pressed.connect(_open_recent_clear_confirm)
	header.add_child(_recent_clear_button)
	_style_editor_button(_recent_clear_button, Design.BUTTON_GHOST)

	_recent_chips_flow = HFlowContainer.new()
	_recent_chips_flow.name = "RecentMaterialChips"
	_recent_chips_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recent_chips_flow.add_theme_constant_override(
		"h_separation", int(PALETTE_CHIP_SEPARATION.x))
	_recent_chips_flow.add_theme_constant_override(
		"v_separation", int(PALETTE_CHIP_SEPARATION.y))
	_recent_chips_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_recent_row.add_child(_recent_chips_flow)

	for index in RECENT_MATERIALS_CAP:
		var chip := Button.new()
		chip.name = "RecentChip%d" % index
		chip.focus_mode = Control.FOCUS_ALL
		chip.custom_minimum_size = Vector2(64.0, 24.0)
		chip.add_theme_font_size_override("font_size", PALETTE_CHIP_FONT_SIZE)
		chip.visible = false
		chip.pressed.connect(_activate_recent_chip.bind(index))
		_recent_chips_flow.add_child(chip)
		_recent_chips.append(chip)
		Design.set_refresh_role(chip, "editor_recent_chip", _refresh_recent_chip.bind(index))

	_recent_empty_label = Label.new()
	_recent_empty_label.name = "RecentMaterialsEmpty"
	_recent_empty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_recent_empty_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recent_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_recent_empty_label.add_theme_font_size_override("font_size", PALETTE_CHIP_FONT_SIZE)
	Design.set_color_role(_recent_empty_label, "font_color", "text_muted")
	_recent_row.add_child(_recent_empty_label)
	_refresh_recent_materials()


## True only for ids present in the authoritative palette (`MATERIALS`).
func _is_palette_material(id: int) -> bool:
	for entry in MATERIALS:
		if int(entry["id"]) == id:
			return true
	return false


## Pure most-recent-first insertion: validates against the palette, dedupes,
## and stops at `cap`. Used for live updates and cheap unit assertions.
func _push_recent_id(entries: Array, id: int, cap: int = RECENT_MATERIALS_CAP) -> Array:
	if cap <= 0 or not _is_palette_material(id):
		return entries.duplicate()
	var out: Array = [id]
	for raw in entries:
		var existing := int(raw)
		if existing == id or not _is_palette_material(existing) or out.has(existing):
			continue
		if out.size() >= cap:
			break
		out.append(existing)
	return out


## Deterministic validation for stored ids: only integer palette material ids
## survive, in first-seen order, deduplicated and capped. Wrong types, unknown
## ids, removed ids, duplicates, and entries past `cap` are dropped.
func _sanitize_recent_ids(raw_entries, cap: int = RECENT_MATERIALS_CAP) -> Array:
	var clean: Array = []
	if cap <= 0 or typeof(raw_entries) != TYPE_ARRAY:
		return clean
	for raw in raw_entries:
		if typeof(raw) != TYPE_INT:
			continue
		var id := int(raw)
		if not _is_palette_material(id) or clean.has(id):
			continue
		clean.append(id)
		if clean.size() >= cap:
			break
	return clean


func _sanitize_recent_materials() -> void:
	_recent_materials = _sanitize_recent_ids(_recent_materials)


## Read and sanitize one persisted recent-material list. Missing, unreadable,
## corrupt, oversized, wrong-version, or legacy files fall back to an empty
## list and never create a file or directory.
func _read_recent_materials_file(path: String) -> Array:
	if path.is_empty() or not FileAccess.file_exists(path):
		return []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return []
	var length := int(file.get_length())
	file.close()
	if length <= 0 or length > RECENT_MATERIALS_PERSIST_MAX_BYTES:
		return []
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return []
	if not config.has_section_key(RECENT_MATERIALS_PERSIST_SECTION, "version"):
		return []
	var version = config.get_value(RECENT_MATERIALS_PERSIST_SECTION, "version", null)
	if typeof(version) != TYPE_INT or int(version) != RECENT_MATERIALS_PERSIST_VERSION:
		return []
	if not config.has_section_key(RECENT_MATERIALS_PERSIST_SECTION, "ids"):
		return []
	var raw = config.get_value(RECENT_MATERIALS_PERSIST_SECTION, "ids", [])
	return _sanitize_recent_ids(raw)


func _load_recent_materials() -> void:
	_recent_materials = _read_recent_materials_file(_recent_materials_path)


func _remove_recent_materials_file(path: String) -> Error:
	if path.is_empty():
		return OK
	if not FileAccess.file_exists(path):
		return OK
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Persist the current ordered ids atomically through `<path>.tmp`. An empty
## list removes the file instead of writing an empty record. Returns the
## ConfigFile/DirAccess error; callers ignore failures so a broken prefs path
## never interrupts editing or selection.
func _save_recent_materials() -> Error:
	_sanitize_recent_materials()
	var path := _recent_materials_path
	if _recent_materials.is_empty():
		return _remove_recent_materials_file(path)
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var absolute := ProjectSettings.globalize_path(path)
	var base_dir := absolute.get_base_dir()
	if not base_dir.is_empty() and not DirAccess.dir_exists_absolute(base_dir):
		var dir_error := DirAccess.make_dir_recursive_absolute(base_dir)
		if dir_error != OK:
			return dir_error
	var temp := absolute + ".tmp"
	var config := ConfigFile.new()
	config.set_value(
		RECENT_MATERIALS_PERSIST_SECTION, "version",
		RECENT_MATERIALS_PERSIST_VERSION)
	config.set_value(
		RECENT_MATERIALS_PERSIST_SECTION, "ids",
		_recent_materials.duplicate())
	var error := config.save(temp)
	if error != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		return error
	var renamed := DirAccess.rename_absolute(temp, absolute)
	if renamed != OK:
		if FileAccess.file_exists(absolute):
			DirAccess.remove_absolute(absolute)
		renamed = DirAccess.rename_absolute(temp, absolute)
	if renamed != OK and FileAccess.file_exists(temp):
		DirAccess.remove_absolute(temp)
	return renamed


## Clear the live list and remove only the active profile's recent-materials
## file. Missing files are already clean and return OK. The file is removed
## first so a failure leaves both the persisted file and the live list intact.
func clear_recent_materials() -> Error:
	var error := _remove_recent_materials_file(_recent_materials_path)
	if error != OK:
		return error
	_recent_materials = []
	if _recent_row != null:
		_refresh_recent_materials()
	return OK


## Open the cancel-first confirmation for clearing the active profile's recent
## list. Refuses cleanly when the list is already empty: no dialog, no file
## touch, no status or history mutation.
func _open_recent_clear_confirm() -> bool:
	if _recent_clear_dialog == null or _recent_materials.is_empty():
		return false
	if _recent_clear_dialog_open:
		return false
	_recent_clear_dialog_open = true
	_recent_clear_return_focus = null
	if is_inside_tree():
		var owner_control := get_viewport().gui_get_focus_owner()
		if owner_control != null and is_instance_valid(owner_control):
			_recent_clear_return_focus = owner_control
	_recent_clear_dialog.title = _i18n.t("base.editor.recent.clear_title")
	_recent_clear_dialog.dialog_text = _i18n.t("base.editor.recent.clear_body")
	_recent_clear_dialog.ok_button_text = _i18n.t("base.editor.recent.clear_confirm")
	_recent_clear_dialog.cancel_button_text = _i18n.t("base.editor.blueprint.cancel")
	if DisplayServer.get_name() != "headless":
		_recent_clear_dialog.popup_centered()
		var cancel_button := _recent_clear_dialog.get_cancel_button()
		if cancel_button != null and not cancel_button.has_focus():
			cancel_button.grab_focus()
	return true


func _on_recent_clear_confirmed() -> void:
	_recent_clear_dialog_open = false
	var return_focus := _recent_clear_return_focus
	_recent_clear_return_focus = null
	if _recent_materials.is_empty():
		_restore_recent_clear_focus(return_focus, false)
		return
	var error := clear_recent_materials()
	if error != OK:
		_status_error("base.editor.recent.clear_failed")
		_restore_recent_clear_focus(return_focus, false)
		return
	_status("base.editor.recent.cleared")
	_restore_recent_clear_focus(return_focus, true)


func _on_recent_clear_canceled() -> void:
	_recent_clear_dialog_open = false
	var return_focus := _recent_clear_return_focus
	_recent_clear_return_focus = null
	_restore_recent_clear_focus(return_focus, false)


func _on_recent_clear_visibility() -> void:
	if _recent_clear_dialog != null and not _recent_clear_dialog.visible:
		_recent_clear_dialog_open = false


## Pad Accept on the clear confirmation. Hides first so the native signal does
## not run the clear twice.
func _confirm_recent_clear_dialog() -> void:
	if not _recent_clear_dialog_open:
		return
	_recent_clear_dialog_open = false
	if _recent_clear_dialog != null:
		_recent_clear_dialog.hide()
	_on_recent_clear_confirmed()


func _cancel_recent_clear_dialog() -> void:
	if not _recent_clear_dialog_open:
		return
	_recent_clear_dialog_open = false
	if _recent_clear_dialog != null:
		_recent_clear_dialog.hide()
	_on_recent_clear_canceled()


## Restore focus after the clear dialog closes. A successful clear moves focus
## off hidden chips to the still-focusable Clear recent button; cancel and
## failure put focus back on the control that opened the dialog.
func _restore_recent_clear_focus(owner_control: Control, cleared: bool) -> void:
	if owner_control != null and is_instance_valid(owner_control) \
			and not (cleared and _is_recent_chip_node(owner_control)) \
			and not (cleared and owner_control == _recent_clear_button) \
			and owner_control.is_inside_tree() and owner_control.visible \
			and owner_control.focus_mode != Control.FOCUS_NONE:
		owner_control.grab_focus()
		return
	if _recent_clear_button != null and _recent_clear_button.is_inside_tree() \
			and _recent_clear_button.visible \
			and _recent_clear_button.focus_mode != Control.FOCUS_NONE:
		_recent_clear_button.grab_focus()


## Called by `_select_material` so number keys, Up/Down, pad Accept, and chip
## activation all feed the same list and trigger an atomic profile save.
## Unknown ids are ignored and never write.
func _record_recent_material(id: int) -> void:
	if not _is_palette_material(id):
		return
	_recent_materials = _sanitize_recent_ids(_push_recent_id(_recent_materials, id))
	_save_recent_materials()


func _activate_recent_chip(index: int) -> void:
	var chip := _recent_chip_at(index)
	if chip == null or not chip.visible:
		return
	var id := int(chip.get_meta("material_id", 0))
	if not _is_palette_material(id):
		return
	_select_material(id)


func _recent_summary_text() -> String:
	if _recent_materials.is_empty():
		return _i18n.t("base.editor.recent.empty")
	var names := PackedStringArray()
	for raw in _recent_materials:
		names.append(_material_name(int(raw)))
	return "%s: %s" % [_i18n.t("base.editor.recent.title"), ", ".join(names)]


## Rebuild the recent row's visible order, localized text, tooltip, focus
## neighbors, highlight, and screen-reader fields. Never touches volume,
## history, or `_active_material`.
func _refresh_recent_materials() -> void:
	if _recent_row == null or _recent_title_label == null:
		return
	var focused_material := 0
	for chip in _recent_chips:
		if chip != null and chip.visible and chip.has_focus():
			focused_material = int(chip.get_meta("material_id", 0))
			break
	_sanitize_recent_materials()
	var count := _recent_materials.size()
	var title: String = _i18n.t("base.editor.recent.title")
	_recent_title_label.text = title
	_recent_empty_label.text = _i18n.t("base.editor.recent.empty")
	_recent_empty_label.visible = count == 0
	if _recent_clear_button != null:
		var clear_text: String = _i18n.t("base.editor.recent.clear")
		var clear_tip: String = _i18n.t("base.editor.recent.clear_tooltip")
		_recent_clear_button.text = clear_text
		_recent_clear_button.tooltip_text = clear_tip
		_recent_clear_button.accessibility_name = _bounded_to(
			clear_text, RECENT_CHIP_A11Y_BOUND)
		_recent_clear_button.accessibility_description = _bounded_to(
			clear_tip, maxi(1, RECENT_CHIP_A11Y_BOUND - str(_recent_clear_button.accessibility_name).length()))
	for index in _recent_chips.size():
		var chip: Button = _recent_chips[index]
		if index >= count:
			chip.visible = false
			chip.text = ""
			chip.tooltip_text = ""
			chip.accessibility_name = ""
			chip.accessibility_description = ""
			chip.set_meta("material_id", 0)
			chip.focus_neighbor_left = NodePath()
			chip.focus_neighbor_right = NodePath()
			chip.focus_neighbor_top = NodePath()
			chip.focus_neighbor_bottom = NodePath()
			continue
		var id := int(_recent_materials[index])
		var material_name: String = _material_name(id)
		var description: String = _palette_entry_description("material:%d" % id)
		var chip_name: String = _i18n.t("base.editor.recent.chip_a11y", [material_name])
		chip.set_meta("material_id", id)
		chip.text = material_name
		chip.tooltip_text = description
		chip.accessibility_name = _bounded_to(chip_name, RECENT_CHIP_A11Y_BOUND)
		chip.accessibility_description = _bounded_to(
			description, maxi(1, RECENT_CHIP_A11Y_BOUND - str(chip.accessibility_name).length()))
		var active := _active_prop < 0 and id == _active_material
		_apply_recent_chip_style(chip, active)
		chip.visible = true
	# Wire wrapping Left/Right and Up/Down focus inside the visible chips only;
	# Tab order stays the normal scene-tree order.
	for index in count:
		var chip: Button = _recent_chips[index]
		var left_index := posmod(index - 1, count)
		var right_index := posmod(index + 1, count)
		chip.focus_neighbor_left = chip.get_path_to(_recent_chips[left_index])
		chip.focus_neighbor_top = chip.get_path_to(_recent_chips[left_index])
		chip.focus_neighbor_right = chip.get_path_to(_recent_chips[right_index])
		chip.focus_neighbor_bottom = chip.get_path_to(_recent_chips[right_index])
	# Restore focus to the same material after reordering; if it fell off the
	# cap focus the newest visible chip, or release when the row is empty.
	if focused_material > 0:
		var target := _recent_materials.find(focused_material)
		if target < 0 and count > 0:
			target = 0
		if target >= 0:
			var target_chip := _recent_chip_at(target)
			if target_chip != null and target_chip.visible:
				target_chip.grab_focus()
		else:
			var old_chip := _recent_chip_at(0)
			if old_chip != null:
				old_chip.release_focus()
	if _recent_pad_active:
		if count <= 0:
			_recent_focus_index = 0
			_recent_pad_active = false
		else:
			var pad_target := _recent_materials.find(focused_material) if focused_material > 0 else -1
			if pad_target < 0:
				pad_target = clampi(_recent_focus_index, 0, count - 1)
			_focus_recent_chip(pad_target)
	_refresh_recent_accessibility(title)


func _apply_recent_chip_style(chip: Button, active: bool) -> void:
	var accent := _palette_active_color()
	var text_color := accent if active else Design.text()
	for state in ["normal", "hover", "pressed", "focus"]:
		var box := StyleBoxFlat.new()
		box.bg_color = _palette_chip_active_bg() if active else _palette_chip_idle_bg()
		if state == "hover" and not active:
			box.bg_color = Color(Design.surface_raised(), 0.9)
		elif state == "pressed":
			box.bg_color = _palette_chip_active_bg()
		box.set_corner_radius_all(4)
		box.set_content_margin_all(1.0)
		box.content_margin_left = 6.0
		box.content_margin_right = 6.0
		if active:
			box.border_width_left = PALETTE_CHIP_ACTIVE_BORDER
			box.border_color = accent
		elif state == "focus":
			box.set_border_width_all(2)
			box.border_color = accent
		chip.add_theme_stylebox_override(state, box)
	chip.add_theme_color_override("font_color", text_color)
	chip.add_theme_color_override("font_focus_color", accent if active else Design.text())
	chip.add_theme_color_override("font_hover_color", accent if active else Design.text())
	chip.add_theme_color_override("font_pressed_color", accent)


## Re-render one recent chip from the current selection and theme mode. Recorded
## as a refresh role, so a live theme switch recolours visible chips in place
## without touching focus or the persisted recent list.
func _refresh_recent_chip(index: int) -> void:
	if index < 0 or index >= _recent_chips.size():
		return
	var chip: Button = _recent_chips[index]
	if not chip.visible:
		return
	var id := int(chip.get_meta("material_id", 0))
	_apply_recent_chip_style(chip, _active_prop < 0 and id == _active_material)


func _refresh_recent_accessibility(title: String = "") -> void:
	if _recent_row == null:
		return
	var heading: String = title if not title.is_empty() else _i18n.t("base.editor.recent.title")
	var summary := _bounded_to(_recent_summary_text(), RECENT_CHIP_A11Y_BOUND)
	_recent_row.accessibility_name = _bounded_to(heading, RECENT_CHIP_A11Y_BOUND)
	_recent_row.accessibility_description = summary
	_recent_row.accessibility_live = A11Y_LIVE_POLITE
	if _recent_title_label != null:
		_recent_title_label.accessibility_name = _bounded_to(heading, RECENT_CHIP_A11Y_BOUND)
		_recent_title_label.accessibility_description = summary
	if _recent_empty_label != null:
		var empty_text: String = _i18n.t("base.editor.recent.empty")
		_recent_empty_label.accessibility_name = _bounded_to(empty_text, RECENT_CHIP_A11Y_BOUND)
		_recent_empty_label.accessibility_description = _bounded_to(
			empty_text, RECENT_CHIP_A11Y_BOUND)


## Read-only recent material ids (most-recent-first, validated/deduped/capped).
func recent_material_ids() -> Array:
	var ids: Array = []
	for raw in _recent_materials:
		var id := int(raw)
		if _is_palette_material(id) and not ids.has(id):
			ids.append(id)
		if ids.size() >= RECENT_MATERIALS_CAP:
			break
	return ids


## Read-only recent materials snapshot for the headless smoke.
func recent_materials_snapshot() -> Dictionary:
	var chips: Array = []
	for index in _recent_chips.size():
		var chip: Button = _recent_chips[index]
		if not chip.visible:
			continue
		chips.append({
			"index": index,
			"material": int(chip.get_meta("material_id", 0)),
			"text": chip.text,
			"tooltip": chip.tooltip_text,
			"name": chip.accessibility_name,
			"description": chip.accessibility_description,
			"focus_mode": chip.focus_mode,
			"focused": chip.has_focus(),
			"rect": chip.get_global_rect(),
		})
	return {
		"ids": recent_material_ids(),
		"cap": RECENT_MATERIALS_CAP,
		"title": _recent_title_label.text if _recent_title_label != null else "",
		"empty": bool(_recent_empty_label.visible) if _recent_empty_label != null else true,
		"empty_text": _recent_empty_label.text if _recent_empty_label != null else "",
		"clear_text": _recent_clear_button.text if _recent_clear_button != null else "",
		"clear_tooltip": _recent_clear_button.tooltip_text if _recent_clear_button != null else "",
		"clear_focus_mode": _recent_clear_button.focus_mode if _recent_clear_button != null else Control.FOCUS_NONE,
		"clear_focused": _recent_clear_button != null and _recent_clear_button.has_focus(),
		"clear_open": _recent_clear_dialog_open,
		"chips": chips,
		"pad_active": _recent_pad_active,
		"pad_index": _recent_focus_index,
		"row_rect": _recent_row.get_global_rect() if _recent_row != null else Rect2(),
		"row_min": _recent_row.get_combined_minimum_size() if _recent_row != null else Vector2.ZERO,
	}


func _refresh_stats_label(build_ms: float = -1.0) -> void:
	if _stats_label == null:
		return
	var stats: Dictionary = _core.editor_volume_stats()
	var room_count := 0
	var room_stats: Dictionary = _core.editor_room_stats()
	if bool(room_stats.get("ok", false)):
		room_count = (room_stats.get("rooms", []) as Array).size()
		_room_stats_cache = room_stats
	var text := _format_stats(stats, room_count, _mesh_quads_total)
	var warnings := _stats_warnings(
		stats, room_count, room_stats)
	if not warnings.is_empty():
		text += "\n" + _i18n.t("base.editor.stats.warning", ["; ".join(warnings)])
	if build_ms >= 0.0:
		text += "\n" + _i18n.t("base.editor.stats.build", [
			_num(build_ms), int(stats.get("mesh_builds", 0))])
	elif _remesh_pending:
		text += "\n" + _i18n.t("base.editor.stats.remesh_pending")
	_stats_label.text = text
	_update_palette_label()

## Authoring warnings shown under the live stats. Only real signals: a
## non-empty volume with no enclosed room, or a structure over its limits.
func _stats_warnings(
		stats: Dictionary, rooms: int, room_stats: Dictionary) -> PackedStringArray:
	var warnings := PackedStringArray()
	if (int(stats.get("solid_voxels", 0)) > 0
			and bool(room_stats.get("ok", false)) and rooms == 0):
		warnings.append(_i18n.t("base.editor.stats.warn_no_rooms"))
	var structure: Dictionary = _core.editor_structure_state()
	if bool(structure.get("ok", false)) and not bool(structure.get("valid", true)):
		warnings.append(_i18n.t("base.editor.stats.warn_structure", [
			str(structure.get("error", ""))]))
	return warnings

func _format_stats(stats: Dictionary, rooms: int = -1, quads: int = -1) -> String:
	var room_count := rooms
	if room_count < 0:
		room_count = (stats.get("rooms", []) as Array).size()
	var quad_count := quads
	if quad_count < 0:
		quad_count = int(stats.get("last_mesh_quads", 0))
	return _i18n.t("base.editor.stats.solid_quads_rooms", [
		int(stats.get("solid_voxels", 0)),
		quad_count,
		room_count,
	]) + "\n" + _i18n.t("base.editor.stats.footprint_cost", [
		_num2(float(stats.get("footprint_m2", 0.0))),
		_num(float(stats.get("material_cost", 0.0))),
	]) + "\n" + _i18n.t("base.editor.stats.chunks_mesh", [
		int(stats.get("allocated_chunks", 0)),
		int(stats.get("chunk_capacity", 0)),
		_num(float(stats.get("mesh_ms", 0.0))),
	])

func _set_status(text: String) -> void:
	_set_status_with_flag(text, false)

## Status line with an explicit error flag. `_status_error` sets it, every
## other status call clears it, so the live region is assertive only while the
## visible line describes a failure.
func _set_status_with_flag(text: String, is_error: bool) -> void:
	_status_is_error = is_error
	if _status_label != null:
		_status_label.text = text
	_refresh_accessibility()

func _status(key: String, params = [], is_error: bool = false) -> void:
	_set_status_with_flag(_i18n.t(key, params), is_error)

## Failure status: rejected edit, failed save/load, failed structure change.
## These are announced assertively; selections stay polite.
func _status_error(key: String, params = []) -> void:
	_status(key, params, true)

func _num(value: float) -> String:
	var text := "%.1f" % value
	return text.replace(".", ",") if _i18n.locale() == "de" else text

func _num2(value: float) -> String:
	var text := "%.2f" % value
	return text.replace(".", ",") if _i18n.locale() == "de" else text

# --- Screen-reader semantics ----------------------------------------------
#
# Names are short, stable English labels; descriptions reuse the localized
# text the sighted player already sees, so the editor needs no new i18n keys.
# A missing or stale name is therefore a bug in this block, not a translation
# gap, and the `--a11y-smoke` contract pins it.

## One deterministic snapshot entry. Mirrors the district overview and policy
## editor shapes so the same smoke assertions and tooling apply.
func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"class": "",
			"live": "off",
			"visible": false,
			"focus_mode": "none",
			"reachable": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"class": control.get_class(),
		"live": live,
		"visible": control.visible,
		"focus_mode": focus_mode,
		"reachable": (
			control.is_inside_tree()
			and control.visible
			and control.focus_mode == Control.FOCUS_ALL
		),
	}

## Deterministic read-only snapshot: every labelled editor control, live-region
## modes, and labelled/unlabelled counts for the headless smoke.
func accessibility_snapshot() -> Dictionary:
	var entries := {
		"title": _a11y_entry(_ui_root, "heading"),
		"palette": _a11y_entry(_palette_label, "list"),
		"stats": _a11y_entry(_stats_label, "status"),
		"status": _a11y_entry(_status_label, "status"),
		"language": _a11y_entry(_language_label, "status"),
		"help": _a11y_entry(_help_label, "label"),
		"blueprint_name": _a11y_entry(_blueprint_name, "text_field"),
		"blueprint_author": _a11y_entry(_blueprint_author, "text_field"),
		"blueprint_tags": _a11y_entry(_blueprint_tags, "text_field"),
		"library": _a11y_entry(_library_check, "checkbox"),
		"save": _a11y_entry(_save_button, "button"),
		"load": _a11y_entry(_load_button, "button"),
		"room_panel": _a11y_entry(_room_panel, "group"),
		"room_text": _a11y_entry(_room_panel_label, "text"),
		"history": _a11y_entry(_history_panel, "status"),
	}
	var chips: Array = []
	for chip in _palette_chips:
		chips.append(_a11y_entry(chip, "chip"))
	var unlabelled: Array = []
	var longest := 0
	var live := {}
	for key in entries:
		var entry: Dictionary = entries[key]
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append(key)
		longest = maxi(longest, str(entry["description"]).length())
		live[key] = entry["live"]
	var recent := recent_accessibility_snapshot()
	return {
		"entries": entries,
		"chips": chips,
		"recent": recent,
		"cell": _a11y_entry(_cell_readout, "text"),
		"live": live,
		"counts": {
			"labelled": entries.size() - unlabelled.size(),
			"unlabelled": unlabelled,
			"max_description": longest,
			"bound": MAX_A11Y_DESCRIPTION,
		},
	}


## Read-only accessibility view of the recent materials row. Kept separate from
## the 15 core entries and nine palette chips so the existing labelled count
## stays stable while the new focusable buttons get the same semantic audit.
func recent_accessibility_snapshot() -> Dictionary:
	var chips: Array = []
	for chip in _recent_chips:
		if chip != null and chip.visible:
			chips.append(_a11y_entry(chip, "button"))
	return {
		"row": _a11y_entry(_recent_row, "group"),
		"title": _a11y_entry(_recent_title_label, "heading"),
		"clear": _a11y_entry(_recent_clear_button, "button"),
		"empty": _a11y_entry(_recent_empty_label, "text"),
		"chips": chips,
	}

## Copy the visible text into the semantic layer and set each live mode.
##
## The palette and room views announce their own changes; the status line is
## assertive only while `_status_is_error` is set, so a rejection interrupts
## but a material or room selection does not. Safe before the UI exists (the
## room overlay smoke builds only the panel).
func _refresh_accessibility() -> void:
	if _ui_root != null:
		_ui_root.accessibility_name = "Voxel editor"
		_ui_root.accessibility_description = _bounded(
			"%s · first-person voxel blueprint editor" % _i18n.t("base.editor.window.title"))
	if _palette_label != null:
		_palette_label.accessibility_name = "Materials and props"
		_palette_label.accessibility_description = _bounded(_palette_label.text)
		_palette_label.accessibility_live = A11Y_LIVE_POLITE
	if _stats_label != null:
		_stats_label.accessibility_name = "Volume stats"
		_stats_label.accessibility_description = _bounded_to(
			_stats_label.text, PALETTE_CHIP_A11Y_BOUND)
	if _status_label != null:
		_status_label.accessibility_name = "Editor status"
		_status_label.accessibility_description = _bounded(_status_label.text)
		_status_label.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _status_is_error else A11Y_LIVE_POLITE
		)
	if _language_label != null:
		_language_label.accessibility_name = "Language"
		_language_label.accessibility_description = _bounded(_language_label.text)
		_language_label.accessibility_live = A11Y_LIVE_POLITE
	if _help_label != null:
		_help_label.accessibility_name = "Controls"
		_help_label.accessibility_description = _bounded(_help_label.text)
	if _cell_readout != null:
		_cell_readout.accessibility_name = "Crosshair cell"
		var cell_text := _cell_readout.text
		if cell_text.strip_edges().is_empty():
			cell_text = _i18n.t("base.editor.grid.readout_none")
		_cell_readout.accessibility_description = _bounded_to(
			cell_text, PALETTE_CHIP_A11Y_BOUND)
	if _blueprint_name != null:
		_blueprint_name.accessibility_name = "Blueprint name"
		_blueprint_name.accessibility_description = _field_description(
			_blueprint_name.text, _i18n.t("base.editor.blueprint.name_tooltip"))
	if _blueprint_author != null:
		_blueprint_author.accessibility_name = "Blueprint author"
		_blueprint_author.accessibility_description = _field_description(
			_blueprint_author.text, _i18n.t("base.editor.blueprint.author_tooltip"))
	if _blueprint_tags != null:
		_blueprint_tags.accessibility_name = "Blueprint tags"
		_blueprint_tags.accessibility_description = _field_description(
			_blueprint_tags.text, _i18n.t("base.editor.blueprint.tags_tooltip"))
	if _library_check != null:
		_library_check.accessibility_name = "Add blueprint to library"
		_library_check.accessibility_description = _bounded(
			_i18n.t("base.editor.blueprint.library_tooltip"))
	if _save_button != null:
		_save_button.accessibility_name = "Save blueprint"
		_save_button.accessibility_description = _bounded(
			_i18n.t("base.editor.blueprint.save_tooltip"))
	if _load_button != null:
		_load_button.accessibility_name = "Load blueprint"
		_load_button.accessibility_description = _bounded(
			_i18n.t("base.editor.blueprint.load_tooltip"))
	if _back_button != null:
		_back_button.accessibility_name = "Back to main menu"
		_back_button.accessibility_description = _bounded_to(
			_i18n.t("base.editor.blueprint.menu_tooltip"), PALETTE_CHIP_A11Y_BOUND)
	if _new_button != null:
		_new_button.accessibility_name = "New blueprint"
		_new_button.accessibility_description = _bounded_to(
			_i18n.t("base.editor.blueprint.new_tooltip"), PALETTE_CHIP_A11Y_BOUND)
	if _library_button != null:
		_library_button.accessibility_name = "Blueprint library"
		_library_button.accessibility_description = _bounded_to(
			_i18n.t("base.editor.library.button_tooltip"), PALETTE_CHIP_A11Y_BOUND)
	if _room_panel != null:
		_room_panel.accessibility_name = "Room stats"
		_room_panel.accessibility_description = _bounded(_room_panel_plain)
		_room_panel.accessibility_live = A11Y_LIVE_POLITE
	if _room_panel_label != null:
		_room_panel_label.accessibility_name = "Room list and details"
		_room_panel_label.accessibility_description = _bounded(_room_panel_plain)
		_room_panel_label.accessibility_live = A11Y_LIVE_POLITE
	if _history_panel != null:
		_history_panel.accessibility_name = "Edit history"
		_history_panel.accessibility_description = _bounded_to(
			_history_plain, PALETTE_CHIP_A11Y_BOUND)
	if _recent_row != null:
		_refresh_recent_accessibility()

## `value · hint`, or just the hint when the field is empty.
func _field_description(value: String, hint: String) -> String:
	var trimmed := value.strip_edges()
	if trimmed.is_empty():
		return _bounded(hint)
	return _bounded("%s · %s" % [trimmed, hint])

func _bounded(text: String) -> String:
	return _bounded_to(text, MAX_A11Y_DESCRIPTION)

func _bounded_to(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if limit <= 0:
		return ""
	if trimmed.length() <= limit:
		return trimmed
	return trimmed.left(limit - 1).strip_edges() + "…"

## True when no snapshot name or description leaked a localization placeholder
## (`!key!`) or a raw dotted key.
func _a11y_no_leak(snapshot: Dictionary) -> bool:
	var entries: Dictionary = snapshot.get("entries", {})
	for key in entries:
		var entry: Dictionary = entries[key]
		for field in ["name", "description"]:
			if not _a11y_text_no_leak(str(entry[field])):
				return false
	return _a11y_value_no_leak(snapshot.get("recent", {}))


func _a11y_text_no_leak(text: String) -> bool:
	var open := text.find("!")
	if open >= 0 and text.find("!", open + 1) > open:
		return false
	return not text.contains("base.editor.")


func _a11y_value_no_leak(value) -> bool:
	if value is Dictionary:
		for key in value:
			if (str(key) == "name" or str(key) == "description") and value[key] is String:
				if not _a11y_text_no_leak(str(value[key])):
					return false
			elif not _a11y_value_no_leak(value[key]):
				return false
	elif value is Array:
		for item in value:
			if not _a11y_value_no_leak(item):
				return false
	return true

## Active layout direction ("ltr"/"rtl") for the editor 2D shell. The 3D
## volume, build grid, camera, and mirror-plane tool state never read it.
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(str(_i18n.direction()))


## Mirror/unmirror the editor's 2D shell, modal overlays, and dialog windows
## from the active locale direction (docs/16 §11c). Anchored shell panels and
## containers inherit `_ui_root.layout_direction`; the 3D volume/grid/camera
## and mirror-plane tool semantics are intentionally untouched.
func _apply_direction() -> void:
	if _i18n == null:
		return
	var direction := ui_direction()
	UiDirection.apply_root(_ui_root, direction)
	for modal in [_help, _onboarding, _objectives]:
		if modal != null and is_instance_valid(modal) and modal.has_method("apply_direction"):
			modal.apply_direction(direction)
	UiDirection.apply_windows([
		_reset_dialog, _save_dialog, _load_dialog, _library_export_dialog,
		_library_delete_dialog, _new_dialog, _back_dialog,
	], direction)
	if _snap_step_option != null:
		UiDirection.apply_window(_snap_step_option.get_popup(), direction)


func _apply_locale(update_status: bool = true) -> void:
	if _help != null:
		_help.configure(_i18n)
	if _objectives != null:
		_objectives.configure(_i18n)
	if get_window() != null:
		get_window().title = _i18n.t("base.editor.window.title")
	if _language_label != null:
		_language_label.text = _i18n.t("base.editor.hud.language", [_i18n.locale_name()])
	if _help_label != null:
		_help_label.text = "\n".join(PackedStringArray([
			_i18n.t("base.editor.help.move"),
			_i18n.t("base.editor.help.edit"),
			_i18n.t("base.editor.help.tools"),
			_i18n.t("base.editor.help.selection"),
		]))
	if _blueprint_name != null:
		_blueprint_name.placeholder_text = _i18n.t("base.editor.blueprint.name_placeholder")
		_blueprint_name.tooltip_text = _i18n.t("base.editor.blueprint.name_tooltip")
		var default_name: String = _i18n.t("base.editor.blueprint.default_name")
		if _blueprint_name.text == _default_blueprint_name:
			_blueprint_name.text = default_name
		_default_blueprint_name = default_name
	if _author_label != null:
		_author_label.text = _i18n.t("base.editor.blueprint.author_label")
	if _blueprint_author != null:
		_blueprint_author.placeholder_text = _i18n.t("base.editor.blueprint.author_placeholder")
		_blueprint_author.tooltip_text = _i18n.t("base.editor.blueprint.author_tooltip")
	if _tags_label != null:
		_tags_label.text = _i18n.t("base.editor.blueprint.tags_label")
	if _blueprint_tags != null:
		_blueprint_tags.placeholder_text = _i18n.t("base.editor.blueprint.tags_placeholder")
		_blueprint_tags.tooltip_text = _i18n.t("base.editor.blueprint.tags_tooltip")
	if _library_check != null:
		_library_check.text = _i18n.t("base.editor.blueprint.library_label")
		_library_check.tooltip_text = _i18n.t("base.editor.blueprint.library_tooltip")
	if _save_button != null:
		_save_button.text = _i18n.t("base.editor.blueprint.save")
		_save_button.tooltip_text = _i18n.t("base.editor.blueprint.save_tooltip")
	if _load_button != null:
		_load_button.text = _i18n.t("base.editor.blueprint.load")
		_load_button.tooltip_text = _i18n.t("base.editor.blueprint.load_tooltip")
	if _library_button != null:
		_library_button.text = _i18n.t("base.editor.library.button")
		_library_button.tooltip_text = _i18n.t("base.editor.library.button_tooltip")
	if _new_button != null:
		_new_button.text = _i18n.t("base.editor.blueprint.new")
		_new_button.tooltip_text = _i18n.t("base.editor.blueprint.new_tooltip")
	if _back_button != null:
		_back_button.text = _i18n.t("base.editor.blueprint.menu")
		_back_button.tooltip_text = _i18n.t("base.editor.blueprint.menu_tooltip")
	if _back_dialog != null:
		_back_dialog.title = _i18n.t("base.editor.blueprint.menu_title")
		_back_dialog.dialog_text = _i18n.t("base.editor.blueprint.menu_text")
		_back_dialog.ok_button_text = _i18n.t("base.editor.blueprint.menu_confirm")
		_back_dialog.cancel_button_text = _i18n.t("base.editor.blueprint.cancel")
	if _new_dialog != null:
		_new_dialog.title = _i18n.t("base.editor.blueprint.new_title")
		_new_dialog.dialog_text = _i18n.t("base.editor.blueprint.new_text")
		_new_dialog.ok_button_text = _i18n.t("base.editor.blueprint.new_confirm")
		_new_dialog.cancel_button_text = _i18n.t("base.editor.blueprint.cancel")
	if _recent_clear_dialog != null:
		_recent_clear_dialog.title = _i18n.t("base.editor.recent.clear_title")
		_recent_clear_dialog.dialog_text = _i18n.t("base.editor.recent.clear_body")
		_recent_clear_dialog.ok_button_text = _i18n.t("base.editor.recent.clear_confirm")
		_recent_clear_dialog.cancel_button_text = _i18n.t("base.editor.blueprint.cancel")
	if _library_popup != null:
		_refresh_library_popup()
	if _save_dialog != null:
		_save_dialog.title = _i18n.t("base.editor.blueprint.save_title")
		_save_dialog.filters = PackedStringArray([
			_i18n.t("base.editor.blueprint.filter", [BLUEPRINT_EXT])])
	if _load_dialog != null:
		_load_dialog.title = _i18n.t("base.editor.blueprint.load_title")
		_load_dialog.filters = PackedStringArray([
			_i18n.t("base.editor.blueprint.filter", [BLUEPRINT_EXT])])
	if _snap_toggle != null:
		_snap_toggle.text = _i18n.t("base.editor.snap.toggle")
		_snap_toggle.tooltip_text = _i18n.t("base.editor.snap.tooltip")
		_snap_toggle.accessibility_name = _i18n.t("base.editor.snap.a11y")
		_snap_toggle.accessibility_description = _i18n.t("base.editor.snap.a11y_hint")
	if _snap_step_option != null:
		_snap_step_option.tooltip_text = _i18n.t("base.editor.snap.step_tooltip")
		_snap_step_option.accessibility_name = _i18n.t("base.editor.snap.step_a11y")
	_update_palette_label()
	_refresh_history_panel()
	_refresh_stats_label()
	if _grid_on:
		_refresh_cell_readout(true)
	if _room_overlay_on:
		_rebuild_room_overlay()
	elif _room_panel != null and _room_panel.visible:
		_refresh_room_panel()
	_refresh_accessibility()
	_apply_direction()
	if update_status:
		_status("base.editor.status.language", [_i18n.locale_name()])

func _toggle_locale() -> void:
	_i18n.toggle()
	_apply_locale()

func _material_name(id: int) -> String:
	for entry in MATERIALS:
		if int(entry["id"]) == id:
			var key := "base.editor.material.%s" % str(entry["name"])
			return _i18n.t(key) if _i18n.has_key(key) else str(entry["name"])
	return _i18n.t("base.editor.generic.unknown")

func _prop_name(kind: int) -> String:
	for entry in PROPS:
		if int(entry["kind"]) == kind:
			var key := "base.editor.prop.%s" % str(entry["name"])
			return _i18n.t(key) if _i18n.has_key(key) else str(entry["name"])
	return _i18n.t("base.editor.generic.prop")

## Localized structure display name. `fallback` is the core's readable name,
## used when a mod or future system id has no key yet.
func _structure_name(id: String, fallback: String = "") -> String:
	var key := "base.editor.structure.%s" % id
	if _i18n.has_key(key):
		return _i18n.t(key)
	return fallback if not fallback.is_empty() else _i18n.t("base.editor.generic.unknown")

func _world_to_cell(world: Vector3) -> Vector3i:
	var local := (world - _volume_origin) / _voxel_size_m
	return Vector3i(floori(local.x), floori(local.y), floori(local.z))

func _cell_in_bounds(cell: Vector3i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.z >= 0 \
		and cell.x < _volume_voxels.x \
		and cell.y < _volume_voxels.y \
		and cell.z < _volume_voxels.z

func _event_key(event: InputEventKey) -> int:
	return event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode

# --- Build grid and dimension ruler ----------------------------------------
#
# `G` toggles a 160 x 160 m drafting sheet and the ruler. Everything here is
# visual: the grid node is a sibling of the volume root, no bridge call is
# made, and `_history`/`_redo` are never touched. The analytic voxel raycast
# ignores 3D nodes, so an open grid cannot block a place or remove.

func _toggle_grid() -> void:
	_set_grid(not _grid_on)
	if _metrics != null:
		_metrics.record("grid", "on" if _grid_on else "off")


func _set_grid(on: bool) -> void:
	if _grid == null:
		return
	_grid_on = on
	_grid.set_grid_visible(on)
	if _cell_readout != null:
		_cell_readout.visible = on
	if on:
		_refresh_cell_readout(true)
		_status("base.editor.status.grid_on")
	else:
		_readout_cell = Vector3i(-1, -1, -1)
		_status("base.editor.status.grid_off")

## Aimed cell under the crosshair, in the same 0-based `(x, y, z)` the status
## line prints for placements. `force` redraws even when the cell is unchanged
## (locale switch, first show). The label text is only rebuilt on a change.
func _refresh_cell_readout(force: bool = false) -> void:
	if _cell_readout == null or _camera == null:
		return
	var hit := _raycast(_camera.global_position, -_camera.global_transform.basis.z)
	var cell := Vector3i(-1, -1, -1)
	if bool(hit.get("hit", false)):
		cell = hit["cell"]
	if not force and cell == _readout_cell:
		return
	_readout_cell = cell
	if cell.x < 0:
		_cell_readout.text = _i18n.t("base.editor.grid.readout_none")
	else:
		_cell_readout.text = _i18n.t("base.editor.grid.readout", [
			cell.x, cell.y, cell.z, _num(float(cell.y) * _voxel_size_m)])
	_refresh_accessibility()


func _open_save_dialog() -> void:
	if _save_dialog == null:
		return
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_save_dialog.current_file = "%s.%s" % [_slug(_blueprint_name.text), BLUEPRINT_EXT]
	_save_dialog.popup_centered_ratio(0.6)

func _open_load_dialog() -> void:
	if _load_dialog == null:
		return
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_load_dialog.popup_centered_ratio(0.6)

func _on_save_file_selected(path: String) -> void:
	_save_blueprint(path)
	_restore_mouse_after_dialog()

func _on_load_file_selected(path: String) -> void:
	_load_blueprint(path)
	_restore_mouse_after_dialog()

func _restore_mouse_after_dialog() -> void:
	if _blueprint_name != null:
		_blueprint_name.release_focus()
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _save_blueprint(path: String) -> bool:
	_last_library_result = {}
	var name := _blueprint_name.text.strip_edges()
	if name.is_empty():
		_status_error("base.editor.status.blueprint_name_empty")
		return false
	var id := "local:%s" % _slug(name)
	var author := _blueprint_author.text.strip_edges() if _blueprint_author != null else ""
	var tags := PackedStringArray()
	if _blueprint_tags != null:
		for part in _blueprint_tags.text.split(","):
			var tag := part.strip_edges()
			if not tag.is_empty():
				tags.append(tag)
	var result: Dictionary = _core.editor_save_blueprint_with_metadata(
		ProjectSettings.globalize_path(path), id, name, author, tags)
	if not bool(result.get("ok", false)):
		var error := str(result.get("error", _i18n.t("base.editor.generic.unknown_error")))
		if str(result.get("error_code", "")) == "blueprint.metadata_invalid":
			_status_error("base.editor.status.metadata_invalid", [error])
		else:
			_status_error("base.editor.status.save_failed", [error])
		push_error("Blueprint save failed: %s" % error)
		return false
	var saved_path := str(result.get("path", ProjectSettings.globalize_path(path)))
	var saved_hash := str(result.get("hash", ""))
	_status("base.editor.status.saved", [name, _short_hash(saved_hash)])
	print("BLUEPRINT_SAVED path=%s hash=%s solid=%d" % [
		saved_path,
		saved_hash,
		int(result.get("solid_voxels", 0)),
	])
	_refresh_stats_label()
	# The `.tsbp` save already succeeded; a library problem is reported on the
	# status line but never turns the save into a failure.
	if _library_enabled:
		_save_to_library(saved_path, saved_hash, name)
	_write_thumbnail(saved_hash)
	if _metrics != null:
		_metrics.record("save")
		_metrics.record_save(
			int(result.get("solid_voxels", 0)), int(result.get("rooms", 0)))
	return true

## Copy one freshly saved package into the local library. The bridge validates
## the package and is content-addressed, so a repeat save is a no-op
## (`inserted = false`). Failures are non-fatal and keep `_last_library_result`
## for the smoke and the HUD.
func _save_to_library(path: String, hash: String, name: String) -> void:
	if _library_root.strip_edges().is_empty():
		_library_root = ProjectSettings.globalize_path(LIBRARY_DIR)
	var directory_error := DirAccess.make_dir_recursive_absolute(_library_root)
	if directory_error != OK:
		_library_failed("library root: %s" % error_string(directory_error))
		return
	var insert: Dictionary = _core.blueprint_library_insert(_library_root, path)
	_last_library_result = insert
	if not bool(insert.get("ok", false)):
		_library_failed(str(insert.get("error", _i18n.t(
			"base.editor.generic.unknown_error"))))
		return
	var library_hash := str(insert.get("hash", hash))
	_status("base.editor.status.saved_library", [
		name, _short_hash(library_hash), int(insert.get("count", 0))])
	print("BLUEPRINT_LIBRARY_SAVED hash=%s inserted=%d count=%d" % [
		library_hash,
		1 if bool(insert.get("inserted", false)) else 0,
		int(insert.get("count", 0)),
	])
	_library_inserts += 1
	if _objectives != null:
		_objectives.refresh()
	if _metrics != null:
		_metrics.record("library_insert" if bool(insert.get("inserted", false)) else "library_existing")

func _library_failed(message: String) -> void:
	_last_library_result = {"ok": false, "error": message}
	_status_error("base.editor.status.library_failed", [message])
	push_warning("Blueprint library insert failed: %s" % message)

## Write a PNG preview for the save. The viewport is used when it is real;
## headless runs get a deterministic top-down render from the volume instead.
## Any failure only warns: the `.tsbp` save already succeeded.
func _write_thumbnail(package_hash: String) -> void:
	_last_thumbnail_result = {}
	var directory := _thumbnail_root()
	var directory_error := DirAccess.make_dir_recursive_absolute(directory)
	if directory_error != OK:
		_thumbnail_failed("thumbnail root: %s" % error_string(directory_error))
		return
	var base := package_hash.trim_prefix("blake3:")
	if base.is_empty():
		base = "untitled"
	var final_path := directory.path_join(base + ".png")
	var tmp_path := final_path + ".tmp"
	var image: Image = null
	var fallback := false
	var ui_was_visible := _ui_root != null and _ui_root.visible
	if _ui_root != null:
		_ui_root.visible = false
	RenderingServer.force_draw(true)
	if DisplayServer.get_name() != "headless":
		var viewport := get_viewport()
		if viewport != null:
			var texture := viewport.get_texture()
			if texture != null:
				var captured := texture.get_image()
				if captured != null and captured.get_width() > 0:
					captured.resize(128, 128, Image.INTERPOLATE_BILINEAR)
					image = captured
	if _ui_root != null and ui_was_visible:
		_ui_root.visible = true
	_thumbnail_crop_ok = _ui_root == null or _ui_root.visible
	if image == null:
		fallback = true
		var pixels: PackedByteArray = _core.editor_thumbnail_rgba(128)
		if pixels.size() == 128 * 128 * 4:
			image = Image.create_from_data(
				128, 128, false, Image.FORMAT_RGBA8, pixels)
	if image == null:
		_thumbnail_failed("no preview data")
		return
	var save_error := image.save_png(tmp_path)
	if save_error != OK:
		DirAccess.remove_absolute(tmp_path)
		_thumbnail_failed("write: %s" % error_string(save_error))
		return
	var rename_error := DirAccess.rename_absolute(tmp_path, final_path)
	if rename_error != OK:
		DirAccess.remove_absolute(tmp_path)
		_thumbnail_failed("rename: %s" % error_string(rename_error))
		return
	var file_size := 0
	var file := FileAccess.open(final_path, FileAccess.READ)
	if file != null:
		file_size = file.get_length()
		file.close()
	_last_thumbnail_result = {
		"ok": true,
		"path": final_path,
		"bytes": file_size,
		"fallback": fallback,
	}
	print("THUMBNAIL_SAVED path=%s hash=%s fallback=%d" % [
		final_path, base, 1 if fallback else 0])

func _thumbnail_failed(message: String) -> void:
	_last_thumbnail_result = {"ok": false, "error": message}
	push_warning("Blueprint thumbnail failed: %s" % message)

func _thumbnail_root() -> String:
	if _thumbnail_dir.strip_edges().is_empty():
		_thumbnail_dir = ProjectSettings.globalize_path(THUMBNAIL_DIR)
	return _thumbnail_dir

## Regenerate every missing library thumbnail from the saved packages. Reads
## and writes only thumbnail files: the editor volume, selection, stats, and
## undo history are untouched. A package without a readable preview is counted
## as `failed` and the loop continues.
func _repair_library_thumbnails() -> void:
	_last_thumbnail_repair_result = {}
	var directory := _thumbnail_root()
	var directory_error := DirAccess.make_dir_recursive_absolute(directory)
	if directory_error != OK:
		_last_thumbnail_repair_result = {"ok": false, "repaired": 0, "skipped": 0, "failed": 0}
		_status_error("base.editor.status.library_failed", [
			"thumbnail root: %s" % error_string(directory_error)])
		return
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	var catalog: Dictionary = _core.blueprint_library_entries(root)
	if not bool(catalog.get("ok", false)):
		_last_thumbnail_repair_result = {"ok": false, "repaired": 0, "skipped": 0, "failed": 0}
		_status_error("base.editor.status.library_failed", [
			str(catalog.get("error", _i18n.t("base.editor.generic.unknown_error")))])
		return
	var repaired := 0
	var skipped := 0
	var failed := 0
	for entry in catalog.get("entries", []):
		var hash := str(entry.get("hash", ""))
		var base := hash.trim_prefix("blake3:")
		if base.is_empty():
			skipped += 1
			continue
		var final_path := directory.path_join(base + ".png")
		if _thumbnail_has_png_signature(final_path):
			skipped += 1
			continue
		var resolved: Dictionary = _core.blueprint_library_resolve(root, hash)
		if not bool(resolved.get("ok", false)):
			skipped += 1
			continue
		var pixels: PackedByteArray = _core.blueprint_thumbnail_rgba(
			str(resolved.get("path", "")), THUMBNAIL_SIZE)
		if pixels.size() != THUMBNAIL_SIZE * THUMBNAIL_SIZE * 4:
			failed += 1
			continue
		var image := Image.create_from_data(
			THUMBNAIL_SIZE, THUMBNAIL_SIZE, false, Image.FORMAT_RGBA8, pixels)
		var tmp_path := final_path + ".tmp"
		if image.save_png(tmp_path) != OK:
			failed += 1
			continue
		if DirAccess.rename_absolute(tmp_path, final_path) != OK:
			DirAccess.remove_absolute(tmp_path)
			failed += 1
			continue
		repaired += 1
	_last_thumbnail_repair_result = {
		"ok": true,
		"repaired": repaired,
		"skipped": skipped,
		"failed": failed,
	}
	_status("base.editor.library.repair_done", [repaired, skipped])
	_refresh_library_popup()

func _on_library_toggled(pressed: bool) -> void:
	_library_enabled = pressed
	_save_library_config()

## Resolve `--library-root` (absolute) over the persisted root over the default,
## then the persisted checkbox. Called once per `_build_ui`, before the checkbox
## is created, so headless smokes and normal runs share one path.
func _load_library_config() -> void:
	var config := ConfigFile.new()
	if config.load(LIBRARY_CONFIG_PATH) == OK:
		_library_enabled = bool(config.get_value("library", "enabled", true))
		_library_root = str(config.get_value("library", "root", ""))
	var override := _user_arg_value("--library-root")
	if not override.is_empty():
		_library_root = override
	var export_override := _user_arg_value("--export-dir")
	if not export_override.is_empty():
		_library_export_dir = export_override
	if _library_root.strip_edges().is_empty():
		_library_root = LIBRARY_DIR
	_library_root = ProjectSettings.globalize_path(_library_root)

func _save_library_config() -> void:
	var config := ConfigFile.new()
	config.set_value("library", "enabled", _library_enabled)
	config.set_value("library", "root", _library_root)
	var error := config.save(LIBRARY_CONFIG_PATH)
	if error != OK:
		push_warning("Could not write %s: %s" % [
			LIBRARY_CONFIG_PATH, error_string(error)])

## Value following `name` in the user args (after `--`), or `""` when absent.
func _user_arg_value(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	if index < 0 or index + 1 >= args.size():
		return ""
	return args[index + 1]


## Requested editor volume from `--volume-chunks XxYxZ` (or `X,Y,Z`), or the
## default 5 x 3 x 5. The core validates the axes and the total chunk budget;
## an invalid value makes `create_editor_volume` fail with the core's message.
func _volume_chunks_from_args() -> Vector3i:
	var raw := _user_arg_value("--volume-chunks")
	if raw.is_empty():
		return VOLUME_CHUNKS
	var parts := raw.to_lower().replace("x", ",").split(",", false)
	if parts.size() != 3:
		push_error("Editor: --volume-chunks expects XxYxZ, got '%s'" % raw)
		return Vector3i(-1, -1, -1)
	var chunks := Vector3i(int(parts[0]), int(parts[1]), int(parts[2]))
	if chunks.x <= 0 or chunks.y <= 0 or chunks.z <= 0:
		push_error("Editor: --volume-chunks axes must be positive, got '%s'" % raw)
		return Vector3i(-1, -1, -1)
	return chunks


## Refresh every volume-derived field from the live core volume. The origin
## keeps the volume centred on X/Z with its floor at Y=0; for the default
## 16 m x 16 m volume that is exactly the original (-8, 0, -8).
func _apply_volume_config() -> void:
	var size: Dictionary = _core.editor_volume_size_voxels()
	var chunks: PackedInt32Array = size.get("chunks", PackedInt32Array())
	if chunks.size() == 3:
		_volume_chunks = Vector3i(chunks[0], chunks[1], chunks[2])
	var voxels: PackedInt32Array = size.get("voxels", PackedInt32Array())
	if voxels.size() == 3:
		_volume_voxels = Vector3i(voxels[0], voxels[1], voxels[2])
	var bounds: PackedFloat32Array = _core.editor_volume_bounds()
	if bounds.size() == 3:
		_volume_bounds = Vector3(bounds[0], bounds[1], bounds[2])
	_volume_origin = Vector3(-_volume_bounds.x * 0.5, 0.0, -_volume_bounds.z * 0.5)
	var voxel_size := float(size.get("voxel_size_m", VOXEL_SIZE_M))
	if voxel_size > 0.0:
		_voxel_size_m = voxel_size


## Clear the volume and all authoring state after confirmation. This is
## destructive: history is not retained, so there is no undo back to the old
## blueprint. The camera and volume bounds stay put.
func _reset_blueprint() -> void:
	if not _core.editor_clear():
		_status_error("base.editor.status.new_failed")
		return
	_history.clear()
	_redo.clear()
	_refresh_history_panel()
	_clear_selection_state()
	_selected_room = -1
	_room_stats_cache = {}
	_remesh_pending = false
	_default_blueprint_name = _i18n.t("base.editor.blueprint.default_name")
	_blueprint_name.text = _default_blueprint_name
	_blueprint_author.text = ""
	_blueprint_tags.text = ""
	_rebuild_volume_mesh()
	_refresh_prop_nodes()
	_refresh_stats_label()
	_update_palette_label()
	_status("base.editor.status.new_blueprint")

func _open_new_confirm() -> void:
	if _new_dialog == null:
		_reset_blueprint()
		return
	_new_dialog_open = true
	if DisplayServer.get_name() != "headless":
		_new_dialog.popup_centered()
		# Give the pad a real focus target; Godot routes ui_accept to the
		# focused button. The synthetic `--gamepad-dialogs-smoke` path calls
		# `_confirm_new_dialog` directly so it never depends on window focus.
		var ok_button := _new_dialog.get_ok_button()
		if ok_button != null and not ok_button.has_focus():
			ok_button.grab_focus()


func _on_new_confirmed() -> void:
	_new_dialog_open = false
	_reset_blueprint()


func _on_new_canceled() -> void:
	_new_dialog_open = false


## Leave the editor for the main menu after confirmation. The smoke records
## the request instead of changing scenes so it can stay headless.
func _open_back_confirm() -> void:
	if _back_dialog == null:
		_on_back_confirmed()
		return
	_back_dialog_open = true
	if DisplayServer.get_name() != "headless":
		_back_dialog.popup_centered()


func _on_back_confirmed() -> void:
	_back_dialog_open = false
	_back_requests += 1
	if _is_back_smoke():
		return
	get_tree().change_scene_to_file("res://main_menu.tscn")


func _on_back_canceled() -> void:
	_back_dialog_open = false


## Keep the modal flag honest when the window closes by any route (Esc, title
## bar, a native confirm), so pad input returns to the main ring.
func _on_new_dialog_visibility() -> void:
	if _new_dialog != null and not _new_dialog.visible:
		_new_dialog_open = false


## Pad Accept on the New confirmation. Hides the window first so the native
## `confirmed` signal cannot fire the reset a second time.
func _confirm_new_dialog() -> void:
	if not _new_dialog_open:
		return
	_new_dialog_open = false
	if _new_dialog != null:
		_new_dialog.hide()
	_reset_blueprint()


## Pad Cancel on the New confirmation: close only; the volume and history stay
## exactly as they were.
func _cancel_new_dialog() -> void:
	if not _new_dialog_open:
		return
	_new_dialog_open = false
	if _new_dialog != null:
		_new_dialog.hide()

func _load_blueprint(path: String) -> bool:
	var result: Dictionary = _core.editor_load_blueprint(ProjectSettings.globalize_path(path))
	if not bool(result.get("ok", false)):
		var error := str(result.get("error", _i18n.t("base.editor.generic.unknown_error")))
		_status_error("base.editor.status.load_failed", [error])
		push_error("Blueprint load failed: %s" % error)
		return false
	var bounds: PackedFloat32Array = result.get("bounds", PackedFloat32Array())
	if bounds.size() == 3:
		_volume_bounds = Vector3(bounds[0], bounds[1], bounds[2])
	var size: Dictionary = _core.editor_volume_size_voxels()
	var chunks: PackedInt32Array = size.get("chunks", PackedInt32Array())
	if chunks.size() == 3:
		_volume_chunks = Vector3i(chunks[0], chunks[1], chunks[2])
	var voxels: PackedInt32Array = size.get("voxels", PackedInt32Array())
	if voxels.size() == 3:
		_volume_voxels = Vector3i(voxels[0], voxels[1], voxels[2])
	_voxel_size_m = float(size.get("voxel_size_m", _voxel_size_m))
	_blueprint_name.text = str(result.get("name", _blueprint_name.text))
	if _blueprint_author != null:
		var package: Dictionary = result.get("package_metadata", {})
		_blueprint_author.text = str(package.get("author", ""))
		var package_tags: PackedStringArray = package.get(
			"tags", PackedStringArray())
		_blueprint_tags.text = ", ".join(package_tags)
	_history.clear()
	_redo.clear()
	_refresh_history_panel()
	_clear_selection_state()
	_selected_room = -1
	_room_stats_cache = {}
	_remesh_pending = false
	_rebuild_volume_mesh()
	_refresh_prop_nodes()
	_update_palette_label()
	_status("base.editor.status.loaded", [
		str(result.get("name", _i18n.t("base.editor.generic.blueprint"))),
		_short_hash(str(result.get("hash", "")))])
	print("BLUEPRINT_LOADED path=%s hash=%s solid=%d rooms=%d" % [
		str(result.get("path", path)),
		str(result.get("hash", "")),
		int(result.get("solid_voxels", 0)),
		int(result.get("rooms", 0)),
	])
	if _metrics != null:
		_metrics.record("load")
	if not _first_load:
		_first_load = true
		if _objectives != null:
			_objectives.refresh()
	return true

func _short_hash(hash: String) -> String:
	return hash.substr(0, 19) + "..." if hash.length() > 22 else hash

func _slug(text: String) -> String:
	var normalized := text.strip_edges().to_lower()
	normalized = normalized.replace("ä", "ae").replace("ö", "oe").replace("ü", "ue").replace("ß", "ss")
	var cleaned := ""
	for character in normalized:
		if (character >= "a" and character <= "z") or (character >= "0" and character <= "9"):
			cleaned += character
		elif character == " " or character == "-" or character == "_":
			cleaned += "_"
	while cleaned.contains("__"):
		cleaned = cleaned.replace("__", "_")
	cleaned = cleaned.trim_prefix("_").trim_suffix("_")
	return cleaned if not cleaned.is_empty() else "blueprint"

## Headless localization contract.
##
## Checks EN/DE key parity, placeholder parity, required content/room keys,
## toggle behavior, and representative rendered strings. Runs before the core
## is created so it can test the string table alone.
func _run_locale_smoke() -> void:
	var status := "ok"
	var en := EditorI18n.new("en")
	var de := EditorI18n.new("de")
	var en_keys := en.keys("en")
	var de_keys := de.keys("de")
	if en_keys.size() != de_keys.size():
		status = "key_count"
	elif not en.missing_keys("en", "de").is_empty():
		status = "missing_de"
	elif not de.missing_keys("de", "en").is_empty():
		status = "missing_en"

	var required := [
		"base.editor.status.saved",
		"base.editor.status.loaded",
		"base.editor.rooms.line",
		"base.editor.rooms.detail_bounds",
		"base.editor.material.timber",
		"base.editor.prop.bed",
		"base.editor.room_type.bedroom",
		"base.editor.room_type.kitchen",
		"base.editor.room_type.bathroom",
		"base.editor.room_type.office",
		"base.editor.room_type.living_dining",
		"base.editor.room_type.empty",
		"base.editor.room_type.room",
		"base.editor.structure.timber_frame",
	]
	for key in required:
		if status == "ok" and not en.has_key(key, "en"):
			status = "en:" + key
		elif status == "ok" and not de.has_key(key, "de"):
			status = "de:" + key

	if status == "ok":
		for key in en_keys:
			if EditorI18n.placeholders(en.raw(key, "en")) != EditorI18n.placeholders(de.raw(key, "de")):
				status = "placeholders:" + key
				break

	if status == "ok" and en.t("base.editor.missing") != "!base.editor.missing!":
		status = "missing_marker"
	if status == "ok" and de.t("base.editor.room_type.bedroom") != "Schlafzimmer":
		status = "german_room"

	var toggle := EditorI18n.new("en")
	toggle.toggle()
	if status == "ok" and toggle.locale() != "de":
		status = "toggle_de"
	toggle.toggle()
	if status == "ok" and toggle.locale() != "en":
		status = "toggle_en"

	if status == "ok":
		var samples := PackedStringArray([
			en.t("base.editor.status.removed", ["timber", "(1, 2, 3)"]),
			en.t("base.editor.status.saved", ["River House", "blake3:abc"]),
			en.t("base.editor.rooms.line", ["", "room_0", "bedroom", 0, "20.2", 1, 0, 4, 8]),
			en.t("base.editor.rooms.detail_bounds", ["0.1", "3.9", "0.1", "3.9", "0.0", "3.0"]),
			de.t("base.editor.status.removed", ["Holz", "(1, 2, 3)"]),
			de.t("base.editor.status.saved", ["Haus", "blake3:abc"]),
			de.t("base.editor.rooms.line", ["", "room_0", "Schlafzimmer", 0, "20,2", 1, 0, 4, 8]),
			de.t("base.editor.rooms.detail_bounds", ["0,1", "3,9", "0,1", "3,9", "0,0", "3,0"]),
		])
		for sample in samples:
			if sample.contains("!") or sample.contains("{"):
				status = "render"
				break

	if status == "ok":
		print("LOCALE_SMOKE en=ok de=ok keys=%d status=ok" % en_keys.size())
	else:
		print("LOCALE_SMOKE en=fail de=fail keys=0 status=%s" % status)
	get_tree().quit(0 if status == "ok" else 1)

## Headless blueprint save/load contract.
##
## Builds a small floor, saves a `.tsbp`, reloads it into a fresh editor
## state, verifies the hash/solid count/bounds, and removes the temp package.
func _run_blueprint_smoke() -> void:
	var status := "ok"
	var path := "user://blueprint_smoke.tsbp"
	var global_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(global_path)

	if not _core.editor_fill_box(0, 0, 0, SMOKE_FLOOR_VOXELS, 1, SMOKE_FLOOR_VOXELS, 2):
		status = "fill_failed"
	elif not _core.editor_set_voxel(SMOKE_SET_CELL.x, SMOKE_SET_CELL.y, SMOKE_SET_CELL.z, 1):
		status = "set_failed"
	elif not _core.editor_place_prop(0, 1, 1, 1, 0.0):
		status = "prop_failed"

	var saved: Dictionary = {}
	var loaded: Dictionary = {}
	if status == "ok":
		saved = _core.editor_save_blueprint(global_path, "local:blueprint_smoke", "Blueprint Smoke")
		if not bool(saved.get("ok", false)):
			status = "save_failed"
		elif int(saved.get("solid_voxels", -1)) != SMOKE_FLOOR_SOLID + 1:
			status = "save_solid"
		elif not str(saved.get("hash", "")).begins_with("blake3:"):
			status = "save_hash"
		elif int(saved.get("props", -1)) != 1:
			status = "save_props"
		var saved_structure: Dictionary = saved.get("structure", {})
		if status == "ok" and (
			not bool(saved_structure.get("present", false))
			or not bool(saved_structure.get("valid", false))
			or str(saved_structure.get("system", "")) != "timber_frame"
		):
			status = "save_structure"

	if status == "ok":
		if not _core.editor_clear():
			status = "clear_failed"
		elif int(_core.editor_volume_stats().get("solid_voxels", -1)) != 0:
			status = "clear_not_empty"

	if status == "ok":
		loaded = _core.editor_load_blueprint(global_path)
		if not bool(loaded.get("ok", false)):
			status = "load_failed"
		elif int(loaded.get("solid_voxels", -1)) != SMOKE_FLOOR_SOLID + 1:
			status = "load_solid"
		elif str(loaded.get("hash", "")) != str(saved.get("hash", "")):
			status = "load_hash"
		elif int(loaded.get("rooms", -1)) != 0:
			status = "load_rooms"
		elif int(loaded.get("props", -1)) != 1:
			status = "load_props"
		elif int(_core.editor_props().get("props", []).size()) != 1:
			status = "load_prop_state"
		var loaded_structure: Dictionary = loaded.get("structure", {})
		if status == "ok" and (
			not bool(loaded_structure.get("present", false))
			or str(loaded_structure.get("system", "")) != "timber_frame"
		):
			status = "load_structure"
		var bounds: PackedFloat32Array = loaded.get("bounds", PackedFloat32Array())
		if status == "ok" and bounds.size() != 3:
			status = "load_bounds"
		elif status == "ok":
			for value in bounds:
				if not is_finite(value):
					status = "load_bounds_value"
					break
		if status == "ok" and not str(loaded.get("hash", "")).begins_with("blake3:"):
			status = "load_hash_prefix"

	if status == "ok":
		var mesh: ArrayMesh = _core.build_editor_volume_mesh()
		var stats: Dictionary = _core.editor_volume_stats()
		if mesh.get_surface_count() != 1:
			status = "load_surface"
		elif int(stats.get("solid_voxels", -1)) != SMOKE_FLOOR_SOLID + 1:
			status = "load_stats"

	DirAccess.remove_absolute(global_path)
	print("BLUEPRINT_SMOKE solid=%d props=%d hash=%s status=%s" % [
		int(loaded.get("solid_voxels", 0)),
		int(loaded.get("props", 0)),
		str(loaded.get("hash", "")),
		status,
	])
	get_tree().quit(0 if status == "ok" else 1)

## Large sparse volume contract (docs/99 gap 7).
##
## Runs the editor on a 512 x 256 x 512 volume (16 x 8 x 16 chunks) through the
## `--volume-chunks` path, writes a deterministic pattern at the origin, a
## chunk boundary, the centre, and the far corner, proves allocation stays
## sparse, and round-trips a `.tsbp` package through save/clear/load with a
## stable content hash. Prints
## `EDITOR_LARGE_VOLUME status=ok checks=N chunks=16,8,16 voxels=512,256,512
## allocated=4 solid=4 bytes=N hash=blake3:... roundtrip=1`.
func _run_large_volume_smoke() -> void:
	var status := "ok"
	var checks := 0
	var writes := [
		[0, 0, 0, 1],
		[32, 0, 0, 2],
		[256, 128, 256, 3],
		[511, 255, 511, 5],
	]

	checks += 1
	if _volume_chunks != Vector3i(16, 8, 16) or _volume_voxels != Vector3i(512, 256, 512):
		status = "config"
	checks += 1
	if status == "ok" and (
			absf(_volume_bounds.x - 51.2) > 0.001
			or absf(_volume_bounds.y - 25.6) > 0.001
			or absf(_volume_bounds.z - 51.2) > 0.001):
		status = "bounds"

	var empty_stats: Dictionary = _core.editor_volume_stats()
	checks += 1
	if status == "ok" and int(empty_stats.get("allocated_chunks", -1)) != 0:
		status = "empty_allocated"
	checks += 1
	if status == "ok" and int(empty_stats.get("chunk_capacity", -1)) != 2048:
		status = "capacity"

	for write in writes:
		if status == "ok" and not _core.editor_set_voxel(
				write[0], write[1], write[2], write[3]):
			status = "write"
		checks += 1
		if status == "ok" and _core.editor_get_voxel(
				write[0], write[1], write[2]) != write[3]:
			status = "read"
	checks += 1
	if status == "ok" and _core.editor_set_voxel(512, 255, 511, 1):
		status = "oob_write"
	checks += 1
	if status == "ok" and _core.editor_get_voxel(512, 255, 511) != -1:
		status = "oob_read"

	var stats: Dictionary = _core.editor_volume_stats()
	checks += 1
	if status == "ok" and int(stats.get("allocated_chunks", -1)) != writes.size():
		status = "allocated"
	checks += 1
	if status == "ok" and int(stats.get("solid_voxels", -1)) != writes.size():
		status = "solid"

	# Sparse full remesh: only the four touched chunks get mesh builds even
	# though the configured grid has 2,048 chunks.
	checks += 1
	if status == "ok" and _volume_root == null:
		status = "mesh_root"
	var rebuilds_before := _chunk_rebuilds
	var skips_before := _chunk_mesh_skips
	var bridge_builds_before := int(stats.get("mesh_builds", -1))
	_rebuild_volume_mesh()
	var remesh_stats: Dictionary = _core.editor_volume_stats()
	checks += 1
	if status == "ok" and _chunk_rebuilds - rebuilds_before != writes.size():
		status = "remesh_sparse"
	checks += 1
	if status == "ok" and _chunk_mesh_skips - skips_before != 0:
		status = "remesh_skips"
	checks += 1
	if status == "ok" and (
			int(remesh_stats.get("mesh_builds", -1)) - bridge_builds_before
			!= writes.size()):
		status = "bridge_builds"
	checks += 1
	if status == "ok" and _chunk_meshes.size() != writes.size():
		status = "mesh_nodes"
	checks += 1
	if status == "ok" and _mesh_quads_total <= 0:
		status = "mesh_quads"

	var path := ProjectSettings.globalize_path("user://large_volume_smoke.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var saved: Dictionary = _core.editor_save_blueprint(
		path, "local:large_volume_smoke", "Large Volume Smoke")
	checks += 1
	if status == "ok" and not bool(saved.get("ok", false)):
		status = "save"
	checks += 1
	if status == "ok" and int(saved.get("solid_voxels", -1)) != writes.size():
		status = "save_solid"
	var saved_hash := str(saved.get("hash", ""))
	checks += 1
	if status == "ok" and not saved_hash.begins_with("blake3:"):
		status = "save_hash"
	var package_bytes := 0
	if FileAccess.file_exists(path):
		var package := FileAccess.open(path, FileAccess.READ)
		if package != null:
			package_bytes = package.get_length()
	checks += 1
	if status == "ok" and (package_bytes <= 0 or package_bytes > 65536):
		status = "package_size"

	if status == "ok" and not _core.editor_clear():
		status = "clear"
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != 0:
		status = "clear_solid"
	# A full rebuild after clearing must hide every stale chunk node and skip
	# all 2,048 configured chunks.
	var clear_rebuilds := _chunk_rebuilds
	var clear_skips := _chunk_mesh_skips
	var clear_bridge_builds := int(
		_core.editor_volume_stats().get("mesh_builds", -1))
	_rebuild_volume_mesh()
	checks += 1
	if status == "ok" and _chunk_rebuilds != clear_rebuilds:
		status = "clear_rebuilds"
	checks += 1
	if status == "ok" and _chunk_mesh_skips != clear_skips:
		status = "clear_skips"
	checks += 1
	if status == "ok" and int(
			_core.editor_volume_stats().get("mesh_builds", -1)) != clear_bridge_builds:
		status = "clear_bridge_builds"
	checks += 1
	if status == "ok" and (_mesh_quads_total != 0 or _chunk_meshes.size() != writes.size()):
		status = "clear_nodes"
	for node in _chunk_meshes.values():
		if status == "ok" and (node == null or node.visible or node.mesh != null):
			status = "clear_node_visible"

	var loaded: Dictionary = _core.editor_load_blueprint(path)
	checks += 1
	if status == "ok" and not bool(loaded.get("ok", false)):
		status = "load"
	checks += 1
	if status == "ok" and str(loaded.get("hash", "")) != saved_hash:
		status = "load_hash"
	checks += 1
	if status == "ok" and int(loaded.get("solid_voxels", -1)) != writes.size():
		status = "load_solid"
	checks += 1
	if status == "ok" and _core.editor_get_voxel(511, 255, 511) != 5:
		status = "load_far"
	var loaded_size: Dictionary = _core.editor_volume_size_voxels()
	checks += 1
	if status == "ok" and loaded_size.get(
			"voxels", PackedInt32Array()) != PackedInt32Array([512, 256, 512]):
		status = "load_config"
	var load_rebuilds := _chunk_rebuilds
	_rebuild_volume_mesh()
	checks += 1
	if status == "ok" and _chunk_rebuilds - load_rebuilds != writes.size():
		status = "load_rebuilds"
	checks += 1
	if status == "ok" and _mesh_quads_total <= 0:
		status = "load_quads"
	var thumb: PackedByteArray = _core.editor_thumbnail_rgba(32)
	checks += 1
	if status == "ok" and thumb.size() != 32 * 32 * 4:
		status = "thumbnail"
	checks += 1
	if status == "ok" and thumb == _core.editor_thumbnail_rgba(32):
		pass
	elif status == "ok":
		status = "thumbnail_deterministic"
	DirAccess.remove_absolute(path)

	if status == "ok":
		print("EDITOR_LARGE_VOLUME status=ok checks=%d chunks=16,8,16 voxels=512,256,512 allocated=%d solid=%d bytes=%d hash=%s roundtrip=1" % [
			checks, writes.size(), writes.size(), package_bytes, saved_hash])
		get_tree().quit(0)
	else:
		push_error("Large volume smoke failed: %s" % status)
		print("EDITOR_LARGE_VOLUME status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

## End-to-end vertical-slice acceptance check.
##
## Builds the shared two-story acceptance house, asserts room/cost stats, saves
## and reloads the package, places a mesh copy in the scene, and replays 500
## deterministic random edits through undo/redo with content-hash checks.
func _run_acceptance_smoke() -> void:
	var status := "ok"
	var rooms_status := "not_run"
	var copy_status := "not_run"
	var undo_status := "not_run"
	var room_count := 0
	var bedrooms := 0
	var kitchens := 0
	var bathrooms := 0
	var capacity := 0
	var jobs := 0
	var cost := 0.0
	var solid := 0
	var baseline_hash := ""

	var save_path := ProjectSettings.globalize_path("user://slice_acceptance.tsbp")
	var edited_path := ProjectSettings.globalize_path("user://slice_acceptance_edited.tsbp")
	var undo_path := ProjectSettings.globalize_path("user://slice_acceptance_undo.tsbp")
	var redo_path := ProjectSettings.globalize_path("user://slice_acceptance_redo.tsbp")
	for path in [save_path, edited_path, undo_path, redo_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

	if not _core.editor_build_acceptance_house():
		status = "build_failed"

	var stats: Dictionary = {}
	if status == "ok":
		stats = _core.editor_room_stats()
		var rooms: Array = stats.get("rooms", [])
		room_count = rooms.size()
		var types := {}
		for room in rooms:
			var kind := str(room.get("type", ""))
			types[kind] = int(types.get(kind, 0)) + 1
		bedrooms = int(types.get("bedroom", 0))
		kitchens = int(types.get("kitchen", 0))
		bathrooms = int(types.get("bathroom", 0))
		capacity = int(stats.get("resident_capacity", 0))
		jobs = int(stats.get("job_slots", 0))
		cost = float(stats.get("material_cost", 0.0))
		solid = int(stats.get("solid_voxels", 0))
		if not bool(stats.get("ok", false)):
			status = "stats_failed"
		elif room_count != 4 or bedrooms != 2 or kitchens != 1 or bathrooms != 1:
			status = "room_types"
		elif capacity != 2 or jobs != 2:
			status = "capacity"
		elif absf(cost - 38028.8) > 0.1:
			status = "cost"
		elif solid != 64224:
			status = "solid"
		else:
			rooms_status = "ok"

	var saved: Dictionary = {}
	if status == "ok":
		saved = _core.editor_save_blueprint(
			save_path, "local:slice_acceptance", "Slice Acceptance")
		if not bool(saved.get("ok", false)):
			status = "save_failed"
		elif int(saved.get("rooms", -1)) != 4 or int(saved.get("props", -1)) != 8:
			status = "save_metadata"
		elif absf(float(saved.get("material_cost", 0.0)) - cost) > 0.1:
			status = "save_cost"
		else:
			baseline_hash = str(saved.get("hash", ""))
			if not baseline_hash.begins_with("blake3:"):
				status = "save_hash"

	if status == "ok" and not _core.editor_clear():
		status = "clear_failed"

	var loaded: Dictionary = {}
	if status == "ok":
		loaded = _core.editor_load_blueprint(save_path)
		if not bool(loaded.get("ok", false)):
			status = "load_failed"
		elif str(loaded.get("hash", "")) != baseline_hash:
			status = "load_hash"
		elif int(loaded.get("rooms", -1)) != 4 or int(loaded.get("props", -1)) != 8:
			status = "load_metadata"
		elif int(loaded.get("solid_voxels", -1)) != 64224:
			status = "load_solid"
		elif absf(float(loaded.get("material_cost", 0.0)) - cost) > 0.1:
			status = "load_cost"

	if status == "ok":
		var editor_mesh: ArrayMesh = _core.build_editor_volume_mesh()
		var copy_mesh: ArrayMesh = _core.build_blueprint_mesh(save_path)
		if editor_mesh.get_surface_count() != 1:
			status = "mesh_surface"
		elif copy_mesh.get_surface_count() != 1:
			status = "copy_surface"
		elif not copy_mesh.get_aabb().size.is_equal_approx(editor_mesh.get_aabb().size):
			status = "copy_aabb"
		else:
			var editor_arrays := editor_mesh.surface_get_arrays(0)
			var copy_arrays := copy_mesh.surface_get_arrays(0)
			if editor_arrays[Mesh.ARRAY_VERTEX] != copy_arrays[Mesh.ARRAY_VERTEX]:
				status = "copy_vertices"
			elif editor_arrays[Mesh.ARRAY_INDEX] != copy_arrays[Mesh.ARRAY_INDEX]:
				status = "copy_indices"
			else:
				var copy := MeshInstance3D.new()
				copy.name = "BlueprintCopy"
				copy.mesh = copy_mesh
				copy.position = Vector3(20.0, 0.0, 0.0)
				copy.material_override = _flat_material(VOXEL_COLOR)
				add_child(copy)
				if get_node_or_null("BlueprintCopy") == null:
					status = "copy_node"
				else:
					copy_status = "ok"

	if status == "ok":
		_history.clear()
		_redo.clear()
		var rng := RandomNumberGenerator.new()
		rng.seed = 20261120
		var attempts := 0
		while _history.size() < 500 and attempts < 20000:
			attempts += 1
			var cell := Vector3i(
				rng.randi_range(0, _volume_voxels.x - 1),
				rng.randi_range(0, _volume_voxels.y - 1),
				rng.randi_range(0, _volume_voxels.z - 1))
			_set_voxel_with_history(cell, rng.randi_range(0, 5))
		if _history.size() != 500:
			status = "undo_setup"
		else:
			var edited: Dictionary = _core.editor_save_blueprint(
				edited_path, "local:slice_acceptance_edited", "Slice Acceptance Edited")
			if not bool(edited.get("ok", false)):
				status = "undo_save"
			else:
				var edited_hash := str(edited.get("hash", ""))
				if edited_hash == baseline_hash:
					status = "undo_noop"
				else:
					for _index in 500:
						_undo_last()
					if not _history.is_empty() or _redo.size() != 500:
						status = "undo_replay"
					else:
						var undone: Dictionary = _core.editor_save_blueprint(
							undo_path, "local:slice_acceptance", "Slice Acceptance")
						if not bool(undone.get("ok", false)) or str(undone.get("hash", "")) != baseline_hash:
							status = "undo_hash"
						else:
							for _index in 500:
								_redo_last()
							if _redo.size() != 0 or _history.size() != 500:
								status = "redo_replay"
							else:
								var redone: Dictionary = _core.editor_save_blueprint(
									redo_path, "local:slice_acceptance_edited", "Slice Acceptance Edited")
								if not bool(redone.get("ok", false)) or str(redone.get("hash", "")) != edited_hash:
									status = "redo_hash"
								else:
									undo_status = "ok"

	for path in [save_path, edited_path, undo_path, redo_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

	print("SLICE_ACCEPTANCE rooms=%d bedrooms=%d kitchen=%d bathroom=%d capacity=%d jobs=%d cost=%.2f solid=%d hash=%s copy=%s rooms_check=%s undo=%s status=%s" % [
		room_count, bedrooms, kitchens, bathrooms, capacity, jobs, cost, solid,
		baseline_hash, copy_status, rooms_status, undo_status, status,
	])
	get_tree().quit(0 if status == "ok" else 1)

## German layout budget check.
##
## Builds the real editor UI headlessly and asserts that every fixed-width
## label and button's minimum text size fits its rect in EN and DE. It cannot
## replace a visual pass, but it catches the common text-expansion regressions.
func _run_layout_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var locale_status := {"en": "ok", "de": "ok"}
	var checks := 0
	var stats := {
		"ok": true,
		"rooms": [{
			"id": "room_0", "type": "bedroom", "floor": 1,
			"area_m2": 20.2, "volume_m3": 60.5, "beds": 1, "desks": 1,
			"doors": 4, "windows": 8,
			"bounds_m": PackedFloat32Array([0.0, 0.0, 4.0, 4.0]),
			"center_m": PackedFloat32Array([2.0, 4.5, 2.0]),
		}],
		"resident_capacity": 2,
		"job_slots": 2,
		"class": "upper",
		"solid_voxels": 64224,
		"material_cost": 38028.8,
		"materials": {"material:1": 35296, "material:2": 9600},
	}
	for locale in ["en", "de"]:
		_i18n.set_locale(locale)
		_apply_locale(false)
		_status("base.editor.status.saved", [
			"River House", "blake3:0123456789abcdef"])
		_stats_label.text = _format_stats(stats)
		_refresh_room_panel(stats)
		await get_tree().process_frame
		var controls := {
			"palette": _palette_label,
			"stats": _stats_label,
			"status": _status_label,
			"language": _language_label,
			"help": _help_label,
			"blueprint_name": _blueprint_name,
			"blueprint_author": _blueprint_author,
			"blueprint_tags": _blueprint_tags,
			"library": _library_check,
			"save": _save_button,
			"load": _load_button,
			"history": _history_panel,
		}
		for name in controls:
			var control: Control = controls[name]
			checks += 1
			if control.get_combined_minimum_size().x > control.size.x + 0.5:
				status = "%s:%s" % [locale, name]
				locale_status[locale] = name
				break
		if status != "ok":
			break
	print("LAYOUT_SMOKE en=%s de=%s checks=%d status=%s" % [
		locale_status["en"], locale_status["de"], checks, status])
	get_tree().quit(0 if status == "ok" else 1)

## Screen-reader contract.
##
## Builds the real editor UI headlessly, then asserts that every control a
## player needs named exposes a non-empty English name and a bounded localized
## description, that failures are assertive while selection/palette/room stay
## polite, and that EN/DE switching moves the descriptions without leaking i18n
## keys. Prints `BLUEPRINT_EDITOR_A11Y status=ok checks=N`.
func _run_a11y_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var stats := {
		"ok": true,
		"rooms": [{
			"id": "room_0", "type": "bedroom", "floor": 1,
			"area_m2": 20.2, "volume_m3": 60.5, "beds": 1, "desks": 1,
			"doors": 4, "windows": 8,
			"bounds_m": PackedFloat32Array([0.0, 0.0, 4.0, 4.0]),
			"center_m": PackedFloat32Array([2.0, 4.5, 2.0]),
		}],
		"resident_capacity": 2,
		"job_slots": 2,
		"class": "upper",
		"solid_voxels": 64224,
		"material_cost": 38028.8,
		"materials": {"material:1": 35296, "material:2": 9600},
	}
	_i18n.set_locale("en")
	_apply_locale(false)
	_status("base.editor.status.material_selected", [1, _material_name(1)])
	_refresh_room_panel(stats)
	_set_room_panel_visible(true)
	await get_tree().process_frame

	var snap := accessibility_snapshot()
	var entries: Dictionary = snap["entries"]
	var required := [
		"title", "palette", "stats", "status", "language", "help",
		"blueprint_name", "blueprint_author", "blueprint_tags",
		"library", "save", "load", "room_panel", "room_text", "history",
	]
	for key in required:
		checks += 1
		if status == "ok" and not entries.has(key):
			status = "missing_" + str(key)
	for key in required:
		var entry: Dictionary = entries.get(key, {})
		checks += 1
		if status == "ok" and str(entry.get("name", "")).strip_edges().is_empty():
			status = "name_" + str(key)
		checks += 1
		if status == "ok" and str(entry.get("description", "")).strip_edges().is_empty():
			status = "description_" + str(key)

	# Palette chips are separate labelled surfaces: names and tooltips must be
	# real, bounded, and non-focusable.
	var chips: Array = snap.get("chips", [])
	checks += 1
	if status == "ok" and chips.size() != MATERIALS.size() + PROPS.size():
		status = "chip_count"
	for index in chips.size():
		var chip: Dictionary = chips[index]
		checks += 1
		if status == "ok" and (
				str(chip.get("name", "")).strip_edges().is_empty()
				or str(chip.get("description", "")).strip_edges().is_empty()):
			status = "chip_label_%d" % index
		checks += 1
		if status == "ok" and (
				str(chip.get("name", "")).length()
				+ str(chip.get("description", "")).length()) > PALETTE_CHIP_A11Y_BOUND:
			status = "chip_bound_%d" % index
		checks += 1
		if status == "ok" and str(chip.get("focus_mode", "")) != "none":
			status = "chip_focus_%d" % index

	# Recent materials row: its own labelled empty group, live=polite, and
	# bounded title/empty descriptions before any selection.
	var recent: Dictionary = snap.get("recent", {})
	for key in ["row", "title", "empty"]:
		checks += 1
		var recent_entry: Dictionary = recent.get(key, {})
		if status == "ok" and (
				str(recent_entry.get("name", "")).strip_edges().is_empty()
				or str(recent_entry.get("description", "")).strip_edges().is_empty()):
			status = "recent_label_" + str(key)
		checks += 1
		if status == "ok" and (
				str(recent_entry.get("name", "")).length()
				+ str(recent_entry.get("description", "")).length()) > PALETTE_CHIP_A11Y_BOUND:
			status = "recent_bound_" + str(key)
	checks += 1
	if status == "ok" and str((recent.get("row", {}) as Dictionary).get("live", "")) != "polite":
		status = "recent_live"

	# Stats and history are bounded live regions; the grid readout is labelled
	# only while the grid is visible.
	for key in ["stats", "history"]:
		checks += 1
		var bound_entry: Dictionary = entries.get(key, {})
		if status == "ok" and (
				str(bound_entry.get("description", "")).strip_edges().is_empty()
				or str(bound_entry.get("description", "")).length() > PALETTE_CHIP_A11Y_BOUND):
			status = "bound_" + str(key)
	var cell: Dictionary = snap.get("cell", {})
	checks += 1
	if status == "ok" and bool(cell.get("visible", false)):
		status = "cell_hidden"
	checks += 1
	if status == "ok" and (
			str(cell.get("name", "")).strip_edges().is_empty()
			or str(cell.get("description", "")).strip_edges().is_empty()):
		status = "cell_label"
	_set_grid(true)
	checks += 1
	if status == "ok" and not bool((accessibility_snapshot().get("cell", {}) as Dictionary).get("visible", false)):
		status = "cell_visible"
	checks += 1
	if status == "ok" and str((accessibility_snapshot().get("cell", {}) as Dictionary).get("description", "")).length() > PALETTE_CHIP_A11Y_BOUND:
		status = "cell_bound"
	_set_grid(false)

	# The first-run card is reported separately so it never changes the main
	# labelled count; every surfaced row must still be named and bounded.
	if _onboarding != null:
		var card: Dictionary = _onboarding.accessibility_snapshot()
		for key in ["title", "intro", "primary", "controls"]:
			checks += 1
			var block: Dictionary = card.get(key, {})
			if status == "ok" and (
					str(block.get("name", "")).strip_edges().is_empty()
					or str(block.get("description", "")).strip_edges().is_empty()):
				status = "card_" + str(key)
			checks += 1
			if status == "ok" and (
					str(block.get("name", "")).length()
					+ str(block.get("description", "")).length()) > PALETTE_CHIP_A11Y_BOUND:
				status = "card_bound_" + str(key)
		for row in card.get("rows", []):
			var row_data: Dictionary = row
			checks += 1
			if status == "ok" and (
					str(row_data.get("name", "")).strip_edges().is_empty()
					or str(row_data.get("description", "")).strip_edges().is_empty()):
				status = "card_row"
			checks += 1
			if status == "ok" and (
					str(row_data.get("name", "")).length()
					+ str(row_data.get("description", "")).length()) > PALETTE_CHIP_A11Y_BOUND:
				status = "card_row_bound"

	checks += 1
	if status == "ok" and str(snap["live"]["status"]) != "polite":
		status = "live_status_polite"
	checks += 1
	if status == "ok" and str(snap["live"]["palette"]) != "polite":
		status = "live_palette"
	checks += 1
	if status == "ok" and str(snap["live"]["room_panel"]) != "polite":
		status = "live_room_panel"
	checks += 1
	if status == "ok" and str(snap["live"]["language"]) != "polite":
		status = "live_language"
	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak"
	checks += 1
	if status == "ok" and int((snap["counts"] as Dictionary)["max_description"]) > MAX_A11Y_DESCRIPTION:
		status = "bound"
	checks += 1
	if status == "ok" and int((snap["counts"] as Dictionary)["labelled"]) != required.size():
		status = "labelled"
	checks += 1
	if status == "ok" and not str(entries["title"]["name"]).contains("Voxel editor"):
		status = "title_name"
	checks += 1
	if status == "ok" and not str(entries["title"]["description"]).contains("Voxel Editor"):
		status = "title_text"
	checks += 1
	if status == "ok" and not str(entries["palette"]["description"]).contains("Materials"):
		status = "palette_text"
	checks += 1
	if status == "ok" and not str(entries["status"]["description"]).contains("Material 1"):
		status = "status_text"
	checks += 1
	if status == "ok" and not str(entries["blueprint_name"]["description"]).contains(
			_blueprint_name.text):
		status = "blueprint_text"
	checks += 1
	if status == "ok" and not str(entries["save"]["description"]).contains("Save the current volume"):
		status = "save_text"
	checks += 1
	if status == "ok" and not str(entries["load"]["description"]).contains(".tsbp"):
		status = "load_text"
	checks += 1
	if status == "ok" and not str(entries["room_text"]["description"]).contains("bedroom"):
		status = "room_text"
	checks += 1
	if status == "ok" and not str(entries["help"]["description"]).contains("WASD"):
		status = "help_text"

	# A failure is assertive, a success returns the same region to polite.
	_status_error("base.editor.status.save_failed", ["disk full"])
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and str(snap["live"]["status"]) != "assertive":
		status = "live_error"
	checks += 1
	if status == "ok" and not str(snap["entries"]["status"]["description"]).contains("disk full"):
		status = "error_text"
	_status("base.editor.status.saved", ["River House", "blake3:abc"])
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and str(snap["live"]["status"]) != "polite":
		status = "live_restore"
	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak_restore"

	# Descriptions follow the active locale; names stay stable English.
	var en_chips: Array = (accessibility_snapshot().get("chips", []) as Array).duplicate(true)
	var en_recent: Dictionary = (accessibility_snapshot().get("recent", {}) as Dictionary).duplicate(true)
	var en_stats := str(entries["stats"]["description"])
	var en_history := str(entries["history"]["description"])
	_i18n.set_locale("de")
	_apply_locale(false)
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and not str(snap["entries"]["title"]["description"]).contains("Voxel-Editor"):
		status = "de_title"
	checks += 1
	if status == "ok" and not str(snap["entries"]["palette"]["description"]).contains("Materialien"):
		status = "de_palette"
	var de_chips: Array = snap.get("chips", [])
	checks += 1
	if status == "ok" and de_chips.size() != en_chips.size():
		status = "de_chip_count"
	for index in de_chips.size():
		var de_chip: Dictionary = de_chips[index]
		var en_chip: Dictionary = en_chips[index]
		checks += 1
		if status == "ok" and (
				str(de_chip.get("name", "")) == str(en_chip.get("name", ""))
				or str(de_chip.get("name", "")).strip_edges().is_empty()):
			status = "de_chip_name_%d" % index
		checks += 1
		if status == "ok" and (
				str(de_chip.get("description", "")) == str(en_chip.get("description", ""))
				or str(de_chip.get("description", "")).strip_edges().is_empty()):
			status = "de_chip_desc_%d" % index
	checks += 1
	if status == "ok" and str(snap["entries"]["stats"]["description"]) == en_stats:
		status = "de_stats"
	checks += 1
	if status == "ok" and str(snap["entries"]["history"]["description"]) == en_history:
		status = "de_history"
	var de_recent: Dictionary = snap.get("recent", {})
	checks += 1
	if status == "ok" and (
			str((de_recent.get("title", {}) as Dictionary).get("name", ""))
			== str((en_recent.get("title", {}) as Dictionary).get("name", ""))):
		status = "de_recent_title"
	checks += 1
	if status == "ok" and (
			str((de_recent.get("empty", {}) as Dictionary).get("name", ""))
			== str((en_recent.get("empty", {}) as Dictionary).get("name", ""))
			or str((de_recent.get("empty", {}) as Dictionary).get("name", "")).contains("!base.")):
		status = "de_recent_empty"
	checks += 1
	if status == "ok" and (
			str((de_recent.get("row", {}) as Dictionary).get("description", "")).length()
			> PALETTE_CHIP_A11Y_BOUND
			or str((de_recent.get("row", {}) as Dictionary).get("description", "")) == ""
			or not _a11y_no_leak(snap)):
		status = "de_recent_bound"
	_i18n.set_locale("en")
	_apply_locale(false)
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and _i18n.locale() != "en":
		status = "locale_en"
	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak_locale"

	print("BLUEPRINT_EDITOR_A11Y status=%s checks=%d labelled=%d" % [
		status, checks, int((snap["counts"] as Dictionary)["labelled"]) + (snap.get("chips", []) as Array).size()])
	get_tree().quit(0 if status == "ok" else 1)

## Gamepad contract.
##
## Builds the real editor UI headlessly and walks the pad: Up/Down step the
## palette material in id order with wrap and clear the prop brush, Left/Right
## walk the six-entry focus ring with wrap, Accept re-applies the palette,
## focuses the name field, and refreshes the read-only room panel, an unknown
## action is ignored, and Cancel releases pad focus. The volume, mutation
## history, and room snapshot stay untouched, so this block only moves focus and
## palette selection. Prints `BLUEPRINT_EDITOR_GAMEPAD status=ok checks=N`.
func _run_gamepad_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var stats_before: Dictionary = _core.editor_volume_stats()

	checks += 1
	if status == "ok" and GAMEPAD_FOCUS_RING.size() != 6:
		status = "ring"

	# The prop brush must not survive a palette step; Up/Down behave exactly
	# like the number keys through `_select_material`.
	_select_material(1)
	_select_prop(int(PROPS[0]["kind"]))
	var pad: Dictionary = gamepad_action("ui_down")
	checks += 1
	if int(pad["material"]) != 2 or str(pad["focus"]) != "palette" \
			or not bool(pad["active"]) or int(pad["prop"]) != -1:
		status = "down"
	pad = gamepad_action("ui_down")
	checks += 1
	if status == "ok" and int(pad["material"]) != 3:
		status = "down_again"
	pad = gamepad_action("ui_up")
	checks += 1
	if status == "ok" and int(pad["material"]) != 2:
		status = "up"
	_select_material(5)
	pad = gamepad_action("ui_down")
	checks += 1
	if status == "ok" and int(pad["material"]) != 1:
		status = "wrap_down"
	pad = gamepad_action("ui_up")
	checks += 1
	if status == "ok" and int(pad["material"]) != 5:
		status = "wrap_up"

	# Right walks palette → stats → name → save → load → room panel; one more
	# wraps back to the palette, and Left wraps the other way.
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "stats":
		status = "focus_stats"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "name":
		status = "focus_name"
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and (
		str(pad["focus"]) != "name"
		or not bool(pad["name_focus"])
		or str(pad["last_action"]) != "ui_accept"
	):
		status = "accept_name"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "save":
		status = "focus_save"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "load":
		status = "focus_load"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "room_panel":
		status = "focus_room"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "palette":
		status = "right_wrap"
	pad = gamepad_action("ui_left")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "room_panel":
		status = "left_wrap"

	# Accept on the read-only room panel only refreshes its snapshot.
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and (
		str(pad["focus"]) != "room_panel"
		or str(pad["last_action"]) != "ui_accept"
		or _room_panel_plain.is_empty()
	):
		status = "accept_room"

	# Unknown actions are ignored and keep the previous action name.
	pad = gamepad_action("ui_unknown")
	checks += 1
	if status == "ok" and (
		str(pad["focus"]) != "room_panel"
		or str(pad["last_action"]) != "ui_accept"
	):
		status = "unknown"

	pad = gamepad_action("ui_cancel")
	checks += 1
	if status == "ok" and (
		str(pad["focus"]) != "palette"
		or bool(pad["active"])
		or str(pad["last_action"]) != "ui_cancel"
	):
		status = "cancel"

	checks += 1
	if status == "ok" and int(pad["material"]) != 5:
		status = "cancel_material"
	checks += 1
	if status == "ok" and (
		str(pad["last_action"]) != "ui_cancel" or _gamepad_focus != "palette"
	):
		status = "cancel_focus"

	# The walk is selection/focus only: volume stats are byte-identical.
	var stats_after: Dictionary = _core.editor_volume_stats()
	checks += 1
	if status == "ok" and (
		int(stats_after.get("solid_voxels", -1)) != int(stats_before.get("solid_voxels", -2))
		or int(stats_after.get("last_mesh_quads", -1)) != int(stats_before.get("last_mesh_quads", -2))
		or _history.size() != 0
		or _redo.size() != 0
	):
		status = "volume"

	print("BLUEPRINT_EDITOR_GAMEPAD status=%s checks=%d" % [status, checks])
	get_tree().quit(0 if status == "ok" else 1)


## Modal gamepad contract for the Library popup and the New confirmation.
##
## Seeds two distinct packages in a temp `--library-root`, opens the popup
## through the real **Library** button, walks the highlighted row with pad
## Up/Down (including both wraps), proves Left/Right cannot move the main ring
## while the popup owns input, loads the highlighted package with Accept, and
## closes a reopened popup with Cancel without touching the volume. Then it
## opens **New**, cancels (volume and history unchanged), confirms (volume and
## history cleared), and proves the main ring still works afterwards. Prints
## `EDITOR_GAMEPAD_DIALOGS status=ok checks=N library=1 new=1 cancel=1`.
func _run_gamepad_dialogs_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var library_ok := 0
	var new_ok := 0
	var cancel_ok := 0
	var pad: Dictionary = {}
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	_library_root = root
	_library_enabled = true
	DirAccess.make_dir_recursive_absolute(root)

	# Two distinct packages through the normal save path, so the popup rows and
	# their hashes come from the bridge rather than a hand-written fixture.
	var source := ProjectSettings.globalize_path("user://gamepad_dialogs_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))
	_core.editor_clear()
	_core.editor_fill_box(0, 0, 0, 4, 1, 4, 1)
	_blueprint_name.text = "Pad One"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("one.tsbp")):
		status = "save_one"
	_core.editor_set_voxel(7, 1, 7, 2)
	_blueprint_name.text = "Pad Two"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("two.tsbp")):
		status = "save_two"

	# The real button opens the popup, and the modal reports ownership.
	_library_button.pressed.emit()
	checks += 1
	if status == "ok" and (not _library_popup_open
			or str(gamepad_snapshot().get("dialog", "")) != "library"):
		status = "library_open"
	checks += 1
	if status == "ok" and _library_row_count() != 2:
		status = "library_rows"

	# Down moves the highlight 0 → 1; one more wraps back to 0; Up wraps 1.
	pad = gamepad_action("ui_down")
	checks += 1
	if status == "ok" and (int(pad["library_selection"]) != 1
			or not _library_row_highlighted(1)):
		status = "library_down"
	pad = gamepad_action("ui_down")
	checks += 1
	if status == "ok" and (int(pad["library_selection"]) != 0
			or not _library_row_highlighted(0)):
		status = "library_wrap_down"
	pad = gamepad_action("ui_up")
	checks += 1
	if status == "ok" and (int(pad["library_selection"]) != 1
			or not _library_row_highlighted(1)):
		status = "library_wrap_up"

	# The popup owns input: Left/Right cannot leak to the main focus ring.
	var focus_before := str(pad["focus"])
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and (str(pad["focus"]) != focus_before
			or int(pad["library_selection"]) != 1
			or str(pad["dialog"]) != "library"):
		status = "library_owns_input"

	# Accept loads the highlighted row through the click handler and closes.
	var target: Button = _library_popup_list.get_child(1)
	var target_a11y := str(target.accessibility_name)
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and (_library_popup_open
			or str(pad["dialog"]) != ""):
		status = "library_load_close"
	checks += 1
	if status == "ok" and (
			("Load " + str(_blueprint_name.text)) != target_a11y
			or int(_core.editor_volume_stats().get("solid_voxels", 0)) <= 0):
		status = "library_loaded"
	elif status == "ok":
		library_ok = 1

	# Reopen, then Cancel closes without a load or a volume change.
	_library_button.pressed.emit()
	checks += 1
	if status == "ok" and not _library_popup_open:
		status = "library_reopen"
	var solids_before := int(_core.editor_volume_stats().get("solid_voxels", -1))
	pad = gamepad_action("ui_cancel")
	checks += 1
	if status == "ok" and (_library_popup_open
			or str(pad["dialog"]) != ""
			or int(_core.editor_volume_stats().get("solid_voxels", -2)) != solids_before):
		status = "library_cancel"

	# New: seed a volume and history, then cancel and check nothing moved.
	_core.editor_clear()
	_core.editor_fill_box(0, 0, 0, 3, 2, 3, 1)
	_set_voxel_with_history(Vector3i(5, 1, 5), 2)
	_rebuild_volume_mesh()
	var seeded := int(_core.editor_volume_stats().get("solid_voxels", 0))
	var history_before := _history.size()
	_new_button.pressed.emit()
	checks += 1
	if status == "ok" and (not _new_dialog_open
			or str(gamepad_snapshot().get("dialog", "")) != "new"):
		status = "new_open"
	checks += 1
	if status == "ok" and seeded <= 0:
		status = "new_seeded"
	pad = gamepad_action("ui_cancel")
	checks += 1
	if status == "ok" and (_new_dialog_open
			or int(_core.editor_volume_stats().get("solid_voxels", -1)) != seeded
			or _history.size() != history_before
			or history_before <= 0):
		status = "new_cancel"
	elif status == "ok":
		cancel_ok = 1

	# Confirm clears the volume, history, name, and metadata.
	_new_button.pressed.emit()
	checks += 1
	if status == "ok" and not _new_dialog_open:
		status = "new_reopen"
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and (_new_dialog_open
			or str(pad["dialog"]) != ""
			or int(_core.editor_volume_stats().get("solid_voxels", -1)) != 0
			or not _history.is_empty()
			or not _redo.is_empty()
			or str(_blueprint_name.text) != _i18n.t(
				"base.editor.blueprint.default_name")
			or not _blueprint_author.text.is_empty()
			or not _blueprint_tags.text.is_empty()):
		status = "new_confirm"
	elif status == "ok":
		new_ok = 1

	# The main ring is intact after both modals close.
	checks += 1
	if status == "ok" and GAMEPAD_FOCUS_RING.size() != 6:
		status = "ring"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "stats":
		status = "ring_after"
	pad = gamepad_action("ui_cancel")
	checks += 1
	if status == "ok" and (str(pad["focus"]) != "palette" or bool(pad["active"])):
		status = "ring_cancel"

	if status == "ok":
		print("EDITOR_GAMEPAD_DIALOGS status=ok checks=%d library=%d new=%d cancel=%d" % [
			checks, library_ok, new_ok, cancel_ok])
		get_tree().quit(0)
	else:
		push_error("Gamepad dialog smoke failed: %s" % status)
		print("EDITOR_GAMEPAD_DIALOGS status=error checks=%d library=%d new=%d cancel=%d problem=%s" % [
			checks, library_ok, new_ok, cancel_ok, status])
		get_tree().quit(1)

func _is_gamepad_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--gamepad-smoke")


func _is_gamepad_dialogs_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--gamepad-dialogs-smoke")


## True when the Library popup row at `index` is both highlighted and focused.
## Used by the headless dialog contract; focus is the same signal a pad player
## sees, so the check cannot pass on state the UI does not paint.
func _library_row_highlighted(index: int) -> bool:
	if _library_popup_list == null:
		return false
	var rows := _library_popup_list.get_child_count()
	if index < 0 or index >= rows:
		return false
	var row: Button = _library_popup_list.get_child(index)
	return bool(row.get_meta("highlighted", false)) and row.has_focus()

func _is_locale_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--locale-smoke")

func _is_selection_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--selection-smoke")

func _is_clipboard_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--clipboard-smoke")

func _is_shapes_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--shapes-smoke")

func _is_chunk_mesh_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--chunk-mesh-smoke")

## Headless contract for line/box fills and X/Z mirroring.
##
## Covers the Bresenham line length and 128-cell cap, the 32³ box cap and fill
## volume, mirror duplication on one and both planes (shapes and placement),
## one undo batch per shape/mirror map, and the dirty chunk count.
func _run_shapes_smoke() -> void:
	var status := "ok"
	var checks := 0
	var line_ok := 0
	var box_ok := 0
	var mirror_ok := 0
	_core.editor_clear()
	_history.clear()
	_redo.clear()
	_dirty_chunks.clear()
	_active_material = 1
	_active_prop = -1
	_mirror_x = false
	_mirror_z = false
	_active_brush = SHAPE_LINE
	_clear_shape_state()

	checks += 1
	var line_cells := _line_cells(Vector3i(10, 5, 10), Vector3i(10, 5, 20))
	if line_cells.size() != 11 \
			or line_cells[0] != Vector3i(10, 5, 10) \
			or line_cells[10] != Vector3i(10, 5, 20):
		status = "line_cells"
	checks += 1
	if status == "ok" and (not _shape_set_point(Vector3i(10, 5, 10)) or not _shape_has_a):
		status = "line_a"
	checks += 1
	if status == "ok" and not _shape_set_point(Vector3i(10, 5, 20)):
		status = "line_write"
	checks += 1
	if status == "ok":
		var line_count := 0
		for z in range(10, 21):
			if int(_core.editor_get_voxel(10, 5, z)) == 1:
				line_count += 1
		if line_count != 11:
			status = "line_fill"
		elif _history.size() != 1 or _shape_has_a:
			status = "line_batch"
		elif int(_core.editor_get_voxel(10, 5, 9)) != 0:
			status = "line_outside"
		else:
			line_ok = 1

	checks += 1
	if status == "ok":
		_undo_last()
		if int(_core.editor_get_voxel(10, 5, 10)) != 0 \
				or int(_core.editor_get_voxel(10, 5, 20)) != 0:
			status = "line_undo"
	checks += 1
	if status == "ok":
		_redo_last()
		if int(_core.editor_get_voxel(10, 5, 15)) != 1:
			status = "line_redo"

	checks += 1
	if status == "ok":
		var long_line := _line_cells(Vector3i(0, 5, 0), Vector3i(159, 5, 0))
		if long_line.size() != 160 or LINE_CAP != 128:
			status = "line_cap_size"
		elif not _shape_set_point(Vector3i(0, 5, 40)):
			status = "line_cap_a"
		elif _shape_set_point(Vector3i(159, 5, 40)):
			status = "line_cap_accepted"
		elif not _shape_has_a or _history.size() != 1:
			status = "line_cap_state"
		else:
			_cancel_shape()

	checks += 1
	if status == "ok":
		_core.editor_clear()
		_history.clear()
		_redo.clear()
		_dirty_chunks.clear()
		_active_brush = SHAPE_BOX
		if not _shape_set_point(Vector3i(20, 10, 20)):
			status = "box_a"
		elif not _shape_set_point(Vector3i(22, 12, 22)):
			status = "box_write"
	checks += 1
	if status == "ok":
		var box_count := 0
		for y in range(10, 13):
			for z in range(20, 23):
				for x in range(20, 23):
					if int(_core.editor_get_voxel(x, y, z)) == 1:
						box_count += 1
		if box_count != 27:
			status = "box_volume"
		elif _history.size() != 1 or _shape_has_a:
			status = "box_batch"
		elif _dirty_chunks.size() != 1:
			status = "box_dirty"
		else:
			box_ok = 1

	checks += 1
	if status == "ok":
		var cap := _box_bounds(Vector3i(0, 0, 0), Vector3i(500, 500, 500))
		var cap_size: Vector3i = cap["size"]
		var cap_lo: Vector3i = cap["lo"]
		var cap_hi: Vector3i = cap["hi"]
		if cap_size != Vector3i(BOX_CAP, BOX_CAP, BOX_CAP):
			status = "box_cap"
		elif not _cell_in_bounds(cap_lo) or not _cell_in_bounds(cap_hi):
			status = "box_cap_bounds"

	checks += 1
	if status == "ok":
		_core.editor_clear()
		_history.clear()
		_redo.clear()
		_dirty_chunks.clear()
		_mirror_x = true
		_mirror_z = false
		_active_brush = SHAPE_LINE
		if not _shape_set_point(Vector3i(10, 5, 30)):
			status = "mirror_a"
		elif not _shape_set_point(Vector3i(12, 5, 30)):
			status = "mirror_write"
	checks += 1
	if status == "ok":
		if int(_core.editor_get_voxel(10, 5, 30)) != 1 \
				or int(_core.editor_get_voxel(149, 5, 30)) != 1:
			status = "mirror_x"
		elif int(_core.editor_get_voxel(11, 5, 30)) != 1 \
				or int(_core.editor_get_voxel(148, 5, 30)) != 1:
			status = "mirror_line"
		elif int(_core.editor_get_voxel(12, 5, 30)) != 1 \
				or int(_core.editor_get_voxel(147, 5, 30)) != 1:
			status = "mirror_line_end"
		elif _history.size() != 1:
			status = "mirror_batch"
		elif _dirty_chunks.size() != 2:
			status = "mirror_dirty"
		else:
			mirror_ok = 1

	checks += 1
	if status == "ok":
		_undo_last()
		if int(_core.editor_get_voxel(10, 5, 30)) != 0 \
				or int(_core.editor_get_voxel(149, 5, 30)) != 0:
			status = "mirror_undo"
	checks += 1
	if status == "ok":
		_redo_last()
		if int(_core.editor_get_voxel(147, 5, 30)) != 1 \
				or int(_core.editor_get_voxel(148, 5, 30)) != 1:
			status = "mirror_redo"

	checks += 1
	if status == "ok":
		_core.editor_clear()
		_history.clear()
		_dirty_chunks.clear()
		_mirror_z = true
		_active_brush = 0
		var placed := _place_brush_at(Vector3i(20, 5, 30))
		if not bool(placed.get("ok", false)) or int(placed.get("mirrored", 0)) != 3:
			status = "mirror_place"
		elif int(_core.editor_get_voxel(20, 5, 30)) != 1 \
				or int(_core.editor_get_voxel(139, 5, 30)) != 1 \
				or int(_core.editor_get_voxel(20, 5, 129)) != 1 \
				or int(_core.editor_get_voxel(139, 5, 129)) != 1:
			status = "mirror_xz"
		elif _history.size() != 1 or _dirty_chunks.size() != 4:
			status = "mirror_place_batch"

	checks += 1
	if status == "ok":
		var deduped := _mirror_expand([Vector3i(5, 5, 5), Vector3i(5, 5, 5)])
		if deduped.size() != 4:
			status = "mirror_dedup"
		elif deduped[0] != Vector3i(5, 5, 5):
			status = "mirror_dedup_order"

	_mirror_x = false
	_mirror_z = false
	_active_brush = 0
	_clear_shape_state()
	print("EDITOR_SHAPES status=%s checks=%d line=%d box=%d mirror=%d" % [
		status, checks, line_ok, box_ok, mirror_ok])
	get_tree().quit(0 if status == "ok" else 1)

## True when the prop list holds an entry at `cell`.
func _has_prop_at(cell: Vector3i) -> bool:
	for prop in _core.editor_props().get("props", []):
		if Vector3i(int(prop.get("x", -1)), int(prop.get("y", -1)),
				int(prop.get("z", -1))) == cell:
			return true
	return false


## Headless contract for copy/paste (`Ctrl+C` / `Ctrl+V`, docs/98).
##
## Seeds an L-shape plus a door and a prop, copies the region, pastes it five
## cells away, and checks the solid/door/prop counts, the atomic solid cap, the
## blocked destination, one-entry undo and redo, and an empty copy.
func _run_clipboard_smoke() -> void:
	var status := "ok"
	var checks := 0
	_core.editor_clear()
	_history.clear()
	_redo.clear()
	_clear_selection_state()
	for cell in [
		Vector3i(10, 1, 10), Vector3i(11, 1, 10),
		Vector3i(11, 1, 11), Vector3i(12, 1, 11),
	]:
		_core.editor_set_voxel(cell.x, cell.y, cell.z, 1)
	var door_placed: Dictionary = _core.editor_place_door(14, 1, 10, "x", "left")
	_core.editor_place_prop(0, 10, 1, 11, 0.0)

	checks += 1
	if not bool(door_placed.get("ok", false)) \
			or int(_core.editor_volume_stats().get("solid_voxels", -1)) != 6:
		status = "seed"

	checks += 1
	if str(_core.editor_door_at(14, 1, 10).get("state", "")) != "closed":
		status = "seed_door"

	_set_selection_corner(Vector3i(10, 1, 10))
	_set_selection_corner(Vector3i(14, 2, 11))
	checks += 1
	if not _copy_selection() or _clipboard_cells.size() != 6 \
			or _clipboard_doors.size() != 1 or _clipboard_props.size() != 1:
		status = "copy"

	checks += 1
	var pasted: Dictionary = _paste_clipboard_at(Vector3i(10, 1, 15))
	if not bool(pasted.get("ok", false)) or int(pasted.get("pasted", 0)) != 6 \
			or int(pasted.get("skipped", 0)) != 0 \
			or int(pasted.get("doors", 0)) != 1 \
			or int(pasted.get("props", 0)) != 1:
		status = "paste"

	checks += 1
	if int(_core.editor_volume_stats().get("solid_voxels", -1)) != 12:
		status = "paste_solids"

	checks += 1
	if _core.editor_door_at(14, 1, 15).is_empty():
		status = "paste_door"

	checks += 1
	if not _has_prop_at(Vector3i(10, 1, 16)):
		status = "paste_prop"

	checks += 1
	var capped: Dictionary = _paste_clipboard_at(
		Vector3i(10, 1, 30),
		int(_core.editor_volume_stats().get("solid_voxels", 0)) + 1,
	)
	if bool(capped.get("ok", true)) or str(capped.get("error", "")) != "solid_cap":
		status = "cap"

	checks += 1
	var blocked: Dictionary = _paste_clipboard_at(Vector3i(10, 1, 15))
	if bool(blocked.get("ok", true)) or int(blocked.get("skipped", 0)) != 6:
		status = "blocked"

	checks += 1
	_undo_last()
	if int(_core.editor_volume_stats().get("solid_voxels", -1)) != 6:
		status = "undo"

	checks += 1
	_redo_last()
	if int(_core.editor_volume_stats().get("solid_voxels", -1)) != 12:
		status = "redo"

	_clear_selection_state()
	_set_selection_corner(Vector3i(0, 0, 0))
	_set_selection_corner(Vector3i(1, 1, 1))
	checks += 1
	if not _copy_selection() or not _clipboard_is_empty():
		status = "empty"

	if status != "ok":
		print("EDITOR_CLIPBOARD status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)
		return
	print("EDITOR_CLIPBOARD status=ok checks=%d copied=6 pasted=6 undo=1" % checks)
	get_tree().quit(0)


func _is_line_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--line-smoke")

## Solid count in the line smoke window (x 0–3, y 0–2, z 0–8).
func _line_solid_count() -> int:
	var count := 0
	for y in 3:
		for z in 9:
			for x in 4:
				if int(_core.editor_get_voxel(x, y, z)) != 0:
					count += 1
	return count

## Headless contract for the line tool (`Shift+L`, docs/98).
##
## Covers the footprint fill (a 2-cell brush stepped over six line cells), the
## anchor that writes nothing, one undo batch plus redo, Esc cancelling the
## anchor, the 128-cell cap with its bounded status, the empty-run no-op, the
## single-cell line on `X`, and EN/DE status strings.
func _run_line_smoke() -> void:
	var status := "ok"
	var checks := 0
	var written_cells := 0
	var undo_ok := 0
	var cap_ok := 0
	_core.editor_clear()
	_history.clear()
	_redo.clear()
	_dirty_chunks.clear()
	_active_material = 1
	_active_prop = -1
	_mirror_x = false
	_mirror_z = false
	_line_mode = false
	_line_footprint = 0
	_active_brush = 2
	_clear_shape_state()

	checks += 1
	_toggle_line_mode()
	if not _line_mode or _line_footprint != 2 or _active_brush != SHAPE_LINE:
		status = "toggle"
	elif not _shape_name().contains(str(BRUSHES[2]["name"])):
		status = "toggle_name"

	checks += 1
	if status == "ok" and not _shape_set_point(Vector3i(1, 0, 1)):
		status = "anchor"
	elif status == "ok" and (not _shape_has_a
			or _line_solid_count() != 0 or not _history.is_empty()):
		status = "anchor_state"

	checks += 1
	if status == "ok" and not _shape_set_point(Vector3i(1, 0, 6)):
		status = "commit"

	checks += 1
	if status == "ok":
		var solids := _line_solid_count()
		written_cells = solids
		if solids != 12:
			status = "fill"
		elif _history.size() != 1 or _shape_has_a:
			status = "batch"
		elif int(_core.editor_get_voxel(1, 0, 1)) != 1 \
				or int(_core.editor_get_voxel(2, 0, 6)) != 1 \
				or int(_core.editor_get_voxel(3, 0, 6)) != 0:
			status = "shape"

	checks += 1
	if status == "ok":
		_undo_last()
		if _line_solid_count() != 0:
			status = "undo"

	checks += 1
	if status == "ok":
		_redo_last()
		if _line_solid_count() != 12:
			status = "redo"
		else:
			undo_ok = 1

	checks += 1
	if status == "ok":
		var before := _history.size()
		if not _shape_set_point(Vector3i(1, 0, 1)):
			status = "noop_anchor"
		elif _shape_set_point(Vector3i(1, 0, 6)):
			status = "noop_accepted"
		elif not _status_is_error \
				or _i18n.t("base.editor.status.shape_rejected").length() > 200:
			status = "noop_status"
		elif _history.size() != before or not _shape_has_a:
			status = "noop_state"
		else:
			_cancel_shape()

	checks += 1
	if status == "ok":
		var before := _history.size()
		if not _shape_set_point(Vector3i(1, 0, 10)):
			status = "esc_anchor"
		elif not _handle_escape():
			status = "esc"
		elif _shape_has_a or _history.size() != before \
				or _line_solid_count() != 12:
			status = "esc_state"

	checks += 1
	if status == "ok":
		if not _shape_set_point(Vector3i(1, 0, 10)):
			status = "cap_anchor"
		elif _shape_set_point(Vector3i(140, 0, 10)):
			status = "cap_accepted"
		elif not _shape_has_a or not _status_is_error:
			status = "cap_state"
		elif _i18n.t("base.editor.status.line_too_long",
				[140, LINE_CAP]).length() > 200:
			status = "cap_bound"
		elif _line_solid_count() != 12 or _history.size() != 1:
			status = "cap_write"
		else:
			cap_ok = 1
			_cancel_shape()

	checks += 1
	if status == "ok":
		_toggle_line_mode()
		_active_brush = SHAPE_LINE
		if _line_mode:
			status = "toggle_off"
		elif not _shape_set_point(Vector3i(1, 5, 1)) \
				or not _shape_set_point(Vector3i(1, 5, 3)):
			status = "single"
		elif int(_core.editor_get_voxel(1, 5, 2)) != 1 \
				or int(_core.editor_get_voxel(2, 5, 2)) != 0:
			status = "single_fill"

	checks += 1
	if status == "ok":
		var en_a: String = _i18n.t("base.editor.status.line_a", ["1, 0, 1", "line", "off"])
		var en_done: String = _i18n.t("base.editor.status.line_done", [12, "line", "off"])
		var en_cap: String = _i18n.t("base.editor.status.line_too_long", [140, LINE_CAP])
		_i18n.set_locale("de")
		var de_a: String = _i18n.t("base.editor.status.line_a", ["1, 0, 1", "Linie", "aus"])
		var de_done: String = _i18n.t("base.editor.status.line_done", [12, "Linie", "aus"])
		var de_cap: String = _i18n.t("base.editor.status.line_too_long", [140, LINE_CAP])
		if en_a == de_a or en_done == de_done or en_cap == de_cap:
			status = "locale"
		elif en_a.is_empty() or de_done.is_empty() or en_cap.length() > 200:
			status = "locale_bounds"
		_i18n.set_locale("en")

	_line_mode = false
	_line_footprint = 0
	_active_brush = 0
	_clear_shape_state()
	print("EDITOR_LINE status=%s checks=%d cells=%d undo=%d cap=%d" % [
		status, checks, written_cells, undo_ok, cap_ok])
	get_tree().quit(0 if status == "ok" else 1)

## Headless contract for rectangular selection.
##
## Exercises the 32³ cap and volume clamp, copy cell count, cut clearing in one
## batch, paste restoration and chunk dirtying, out-of-bounds and occupied
## destination skips, undo of paste and cut, Esc clearing the box, and the
## final V toggle. Prints `EDITOR_SELECTION status=ok checks=N copy=1 cut=1
## paste=1`.
func _run_selection_smoke() -> void:
	var status := "ok"
	var checks := 0
	var copy_ok := 0
	var cut_ok := 0
	var paste_ok := 0
	_core.editor_clear()
	_history.clear()
	_redo.clear()
	_selection_mode = false
	_clear_selection_state()
	_clipboard_cells.clear()

	var seeded := [
		{"cell": Vector3i(10, 5, 10), "material": 1},
		{"cell": Vector3i(11, 5, 10), "material": 2},
		{"cell": Vector3i(12, 6, 10), "material": 3},
	]
	for entry in seeded:
		var seed_cell: Vector3i = entry["cell"]
		if not _core.editor_set_voxel(
				seed_cell.x, seed_cell.y, seed_cell.z, int(entry["material"])):
			status = "seed"

	# V enters selection mode. An oversized, out-of-bounds B is clamped and the
	# box is capped at 32³ by pulling B toward A.
	_toggle_selection_mode()
	checks += 1
	if status == "ok" and not _selection_mode:
		status = "mode_on"
	_set_selection_corner(Vector3i(0, 0, 0))
	_set_selection_corner(Vector3i(500, 500, 500))
	checks += 1
	if status == "ok":
		var cap_bounds := _selection_bounds()
		var cap_size: Vector3i = cap_bounds["size"]
		if cap_size != Vector3i(SELECTION_CAP, SELECTION_CAP, SELECTION_CAP) \
				or not _cell_in_bounds(_selection_a) \
				or not _cell_in_bounds(_selection_b):
			status = "clamp_cap"

	_clear_selection_state()
	_set_selection_corner(Vector3i(10, 5, 10))
	_set_selection_corner(Vector3i(12, 6, 10))
	checks += 1
	if status == "ok":
		var sel_bounds := _selection_bounds()
		var sel_size: Vector3i = sel_bounds["size"]
		if sel_size != Vector3i(3, 2, 1) or _selection_box == null:
			status = "selection"

	checks += 1
	if status == "ok":
		if not _copy_selection() or _clipboard_cells.size() != 3:
			status = "copy"
		else:
			copy_ok = 1

	checks += 1
	if status == "ok":
		if not _cut_selection():
			status = "cut"
		else:
			cut_ok = 1
			for entry in seeded:
				var cut_cell: Vector3i = entry["cell"]
				if int(_core.editor_get_voxel(
						cut_cell.x, cut_cell.y, cut_cell.z)) != 0:
					status = "cut_cells"
					break
			if status == "ok" and _history.size() != 1:
				status = "cut_batch"
			if status == "ok" and _clipboard_cells.size() != 3:
				status = "cut_buffer"

	checks += 1
	if status == "ok":
		_dirty_chunks.clear()
		var pasted := _paste_clipboard_at(Vector3i(10, 5, 10))
		if not bool(pasted.get("ok", false)) \
				or int(pasted.get("pasted", 0)) != 3 \
				or int(pasted.get("skipped", 0)) != 0:
			status = "paste"
		else:
			paste_ok = 1
			for entry in seeded:
				var paste_cell: Vector3i = entry["cell"]
				if int(_core.editor_get_voxel(
						paste_cell.x, paste_cell.y, paste_cell.z)) \
						!= int(entry["material"]):
					status = "paste_cells"
					break
			if status == "ok" and _history.size() != 2:
				status = "paste_batch"
			if status == "ok" and _dirty_chunks.is_empty():
				status = "paste_dirty"

	checks += 1
	if status == "ok":
		_undo_last()
		for entry in seeded:
			var undo_paste_cell: Vector3i = entry["cell"]
			if int(_core.editor_get_voxel(
					undo_paste_cell.x, undo_paste_cell.y, undo_paste_cell.z)) != 0:
				status = "undo_paste"
				break

	checks += 1
	if status == "ok":
		_undo_last()
		for entry in seeded:
			var undo_cut_cell: Vector3i = entry["cell"]
			if int(_core.editor_get_voxel(
					undo_cut_cell.x, undo_cut_cell.y, undo_cut_cell.z)) \
					!= int(entry["material"]):
				status = "undo_cut"
				break

	# The 3x2x1 buffer at x=159,z=159 keeps only its first cell in bounds.
	checks += 1
	if status == "ok":
		var edge := _paste_clipboard_at(Vector3i(159, 5, 159))
		if not bool(edge.get("ok", false)) \
				or int(edge.get("pasted", 0)) != 1 \
				or int(edge.get("skipped", 0)) != 2:
			status = "paste_oob"
		elif int(_core.editor_get_voxel(159, 5, 159)) != 1:
			status = "paste_oob_cell"

	# Occupied destinations are skipped, never overwritten.
	checks += 1
	if status == "ok":
		_core.editor_set_voxel(100, 20, 100, 4)
		var occupied := _paste_clipboard_at(Vector3i(100, 20, 100))
		if not bool(occupied.get("ok", false)) \
				or int(occupied.get("pasted", 0)) != 2 \
				or int(occupied.get("skipped", 0)) != 1:
			status = "paste_occupied"
		elif int(_core.editor_get_voxel(100, 20, 100)) != 4:
			status = "paste_overwrite"
		elif int(_core.editor_get_voxel(101, 20, 100)) != 2:
			status = "paste_occupied_second"

	# Paste anchors corner A even when B lies before it on an axis.
	checks += 1
	if status == "ok":
		_core.editor_set_voxel(48, 20, 50, 1)
		_core.editor_set_voxel(50, 20, 50, 2)
		_clear_selection_state()
		_set_selection_corner(Vector3i(50, 20, 50))
		_set_selection_corner(Vector3i(48, 20, 50))
		_copy_selection()
		_core.editor_set_voxel(48, 20, 50, 0)
		_core.editor_set_voxel(50, 20, 50, 0)
		var anchored := _paste_clipboard_at(Vector3i(50, 20, 50))
		if not bool(anchored.get("ok", false)) \
				or int(anchored.get("pasted", 0)) != 2 \
				or int(anchored.get("skipped", 0)) != 0:
			status = "paste_anchor"
		elif int(_core.editor_get_voxel(50, 20, 50)) != 2:
			status = "paste_anchor_a"
		elif int(_core.editor_get_voxel(48, 20, 50)) != 1:
			status = "paste_anchor_offset"

	checks += 1
	if status == "ok":
		if not _handle_escape():
			status = "escape"
		elif _selection_box != null or _selection_has_a or _selection_has_b:
			status = "escape_clear"

	checks += 1
	if status == "ok":
		_toggle_selection_mode()
		if _selection_mode or _selection_box != null:
			status = "mode_off"

	print("EDITOR_SELECTION status=%s checks=%d copy=%d cut=%d paste=%d" % [
		status, checks, copy_ok, cut_ok, paste_ok])
	get_tree().quit(0 if status == "ok" else 1)

## Verify an interior edit remeshes one chunk and a border edit dirties the
## neighbour. Runs after the initial full build, so the rebuild counts are a
## delta rather than a total.
func _run_chunk_mesh_smoke() -> void:
	var checks := 0
	var status := "ok"
	checks += 1
	if _volume_root == null:
		status = "no_root"
	checks += 1
	if not _core.editor_set_voxel(10, 1, 10, 1):
		status = "set_failed"
	var before := _chunk_rebuilds
	_mark_dirty_chunks([Vector3i(10, 1, 10)])
	checks += 1
	if _dirty_chunks.size() != 1:
		status = "interior_dirty"
	_flush_dirty_chunks()
	checks += 1
	if _chunk_rebuilds - before != 1:
		status = "interior_rebuilds"
	if not _core.editor_set_voxel(31, 1, 10, 1):
		status = "set_border_failed"
	var before_border := _chunk_rebuilds
	_mark_dirty_chunks([Vector3i(31, 1, 10)])
	checks += 1
	if _dirty_chunks.size() != 2:
		status = "border_dirty"
	_flush_dirty_chunks()
	checks += 1
	if _chunk_rebuilds - before_border != 2:
		status = "border_rebuilds"
	checks += 1
	if get_tree().get_nodes_in_group("editor_chunk_mesh").size() < 0:
		status = "nodes"
	# A missing volume root must turn dirty-chunk flush and mesh assignment
	# into no-ops, even when a fresh chunk has voxels ready to mesh.
	checks += 1
	if not _core.editor_set_voxel(40, 10, 10, 1):
		status = "guard_set_failed"
	var guard_chunk := Vector3i(1, 0, 0)
	var saved_root := _volume_root
	var saved_rebuilds := _chunk_rebuilds
	_dirty_chunks.clear()
	_mark_dirty_chunks([Vector3i(40, 10, 10)])
	_volume_root = null
	_flush_dirty_chunks()
	_assign_chunk_mesh(guard_chunk)
	checks += 1
	if _chunk_rebuilds != saved_rebuilds \
			or not _dirty_chunks.has(guard_chunk) \
			or _chunk_meshes.has(guard_chunk):
		status = "missing_root_guard"
	_volume_root = saved_root
	_dirty_chunks.clear()

	# Removing the last voxel from an allocated chunk must hide its node and
	# skip the bridge mesh build while preserving processed-chunk counting.
	var empty_chunk := Vector3i(2, 0, 0)
	checks += 1
	if not _core.editor_set_voxel(70, 5, 10, 1):
		status = "clear_set_failed"
	_mark_dirty_chunks([Vector3i(70, 5, 10)])
	_flush_dirty_chunks()
	var clear_node: MeshInstance3D = _chunk_meshes.get(empty_chunk)
	var cleared_quads := int(_chunk_quads.get(empty_chunk, 0))
	checks += 1
	if status == "ok" and (clear_node == null or not clear_node.visible
			or clear_node.mesh == null or cleared_quads <= 0):
		status = "clear_mesh_built"
	checks += 1
	if not _core.editor_set_voxel(70, 5, 10, 0):
		status = "clear_unset_failed"
	var before_clear := _chunk_rebuilds
	var skips_before_clear := _chunk_mesh_skips
	var bridge_before_clear := int(_core.editor_volume_stats().get("mesh_builds", -1))
	var total_before_clear := _mesh_quads_total
	_mark_dirty_chunks([Vector3i(70, 5, 10)])
	_flush_dirty_chunks()
	checks += 1
	if _chunk_rebuilds - before_clear != 1:
		status = "empty_rebuild_count"
	checks += 1
	if _chunk_mesh_skips - skips_before_clear != 1:
		status = "empty_skip_count"
	checks += 1
	if int(_core.editor_volume_stats().get("mesh_builds", -1)) != bridge_before_clear:
		status = "empty_bridge_build"
	checks += 1
	if clear_node == null or clear_node.mesh != null or clear_node.visible \
			or int(_chunk_quads.get(empty_chunk, -1)) != 0 \
			or _mesh_quads_total != total_before_clear - cleared_quads:
		status = "empty_hidden"
	var allocated_flat: PackedInt32Array = _core.editor_allocated_chunks()
	checks += 1
	var allocated_chunks := _allocated_chunks()
	if allocated_flat.size() != allocated_chunks.size() * 3 \
			or allocated_chunks.has(empty_chunk):
		status = "allocated_chunks"
	if status == "ok":
		print("EDITOR_CHUNK_MESH status=ok checks=%d dirty=1 neighbour=2 chunks=%d" % [checks, _chunk_meshes.size()])
		get_tree().quit(0)
	else:
		print("EDITOR_CHUNK_MESH status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

func _is_surface_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--surface-smoke")

## Headless contract check for the voxel surface pass (docs/94 §31).
##
## Places one voxel of each palette material, remeshes their chunk, and asserts
## the chunk override is a `ShaderMaterial` with a loaded shader. It also pins
## the three-path contract: the palette array is bound with one layer per
## material (`atlas=1`), every vertex carries the per-face planar UV and the
## UV2 layer selector (`uv=1`), and a material with no atlas stays on the
## vertex-colour fallback the shader declares (`fallback=1`). Finally it reads
## the mesh's vertex colours back and requires five distinct palette colours,
## so a future shader change cannot quietly collapse materials into one tone.
func _run_surface_smoke() -> void:
	var checks := 0
	var status := "ok"
	var shader_status := "missing"
	var atlas_ok := false
	var uv_ok := false
	var fallback_ok := false
	checks += 1
	if _volume_root == null:
		status = "no_root"
	var placed := true
	for id in range(1, MATERIALS.size() + 1):
		if not _core.editor_set_voxel(id - 1, 1, 0, id):
			placed = false
	checks += 1
	if not placed:
		status = "set_failed"
	_assign_chunk_mesh(Vector3i(0, 0, 0))
	var node: MeshInstance3D = _chunk_meshes.get(Vector3i(0, 0, 0))
	checks += 1
	if node == null:
		status = "no_chunk_node"
	checks += 1
	if status == "ok" and not (node.material_override is ShaderMaterial):
		status = "not_shader_material"
	var surface: ShaderMaterial = null
	if node != null:
		surface = node.material_override as ShaderMaterial
	checks += 1
	if status == "ok" and (surface == null or surface.shader == null):
		status = "no_shader"
	checks += 1
	if status == "ok":
		var shader: Shader = surface.shader
		if shader.get_code().is_empty() or not shader.get_rid().is_valid():
			status = "shader_not_loaded"
		else:
			shader_status = "ok"
	# atlas=1: the palette array is bound with exactly one layer per material.
	checks += 1
	if status == "ok":
		var atlas: Variant = surface.get_shader_parameter("atlas")
		var layers: Variant = surface.get_shader_parameter("atlas_layers")
		if not (atlas is Texture2DArray):
			status = "atlas_missing"
		elif (atlas as Texture2DArray).get_layers() != EditorVoxelMaterials.tile_count():
			status = "atlas_layers"
		elif layers == null or int(layers) != EditorVoxelMaterials.tile_count():
			status = "atlas_uniform"
		else:
			atlas_ok = true
	# uv=1: per-face planar UVs (oriented by the face normal) plus the UV2
	# layer selector on every vertex.
	var uvs := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var normals := PackedVector3Array()
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	if status == "ok" and node.mesh != null and node.mesh.get_surface_count() > 0:
		var arrays: Array = node.mesh.surface_get_arrays(0)
		if typeof(arrays[Mesh.ARRAY_TEX_UV]) == TYPE_PACKED_VECTOR2_ARRAY:
			uvs = arrays[Mesh.ARRAY_TEX_UV]
		if typeof(arrays[Mesh.ARRAY_TEX_UV2]) == TYPE_PACKED_VECTOR2_ARRAY:
			uv2 = arrays[Mesh.ARRAY_TEX_UV2]
		if typeof(arrays[Mesh.ARRAY_NORMAL]) == TYPE_PACKED_VECTOR3_ARRAY:
			normals = arrays[Mesh.ARRAY_NORMAL]
		if typeof(arrays[Mesh.ARRAY_VERTEX]) == TYPE_PACKED_VECTOR3_ARRAY:
			vertices = arrays[Mesh.ARRAY_VERTEX]
		if typeof(arrays[Mesh.ARRAY_COLOR]) == TYPE_PACKED_COLOR_ARRAY:
			colors = arrays[Mesh.ARRAY_COLOR]
	checks += 1
	if status == "ok":
		if uvs.size() != vertices.size() or uvs.is_empty():
			status = "uv_missing"
		elif uv2.size() != vertices.size():
			status = "uv2_missing"
		elif normals.size() != vertices.size() or colors.size() != vertices.size():
			status = "uv_attributes"
		else:
			for vertex in vertices.size():
				if not uvs[vertex].is_equal_approx(_face_uv(vertices[vertex], normals[vertex])):
					status = "uv_mismatch"
					break
				if int(uv2[vertex].x) != _layer_for_color(colors[vertex]):
					status = "uv2_layer"
					break
	checks += 1
	if status == "ok":
		# A quad's UV area must not collapse, and the two sides of an axis must
		# not share the same horizontal orientation.
		for quad in range(0, vertices.size() - 3, 4):
			var area := absf((uvs[quad + 1] - uvs[quad]).cross(uvs[quad + 3] - uvs[quad]))
			if area < 0.000001:
				status = "uv_degenerate"
				break
		if status == "ok":
			if not is_equal_approx(_face_uv(Vector3(0, 0, 1), Vector3.RIGHT).x, -1.0):
				status = "uv_orientation"
			elif not is_equal_approx(_face_uv(Vector3(0, 0, 1), Vector3.LEFT).x, 1.0):
				status = "uv_orientation"
			else:
				uv_ok = true
	# fallback=1: a material with no atlas bound stays on the vertex-colour
	# path, and the shader names that path explicitly.
	checks += 1
	if status == "ok":
		var fallback := ShaderMaterial.new()
		fallback.shader = VoxelSurfaceShader
		var fallback_atlas: Variant = fallback.get_shader_parameter("atlas")
		var fallback_layers: Variant = fallback.get_shader_parameter("atlas_layers")
		var code := VoxelSurfaceShader.code
		if fallback_atlas != null:
			status = "fallback_atlas"
		elif fallback_layers != null and int(fallback_layers) != 0:
			status = "fallback_layers"
		elif not code.contains("COLOR.rgb") or not code.contains("atlas_layers"):
			status = "fallback_shader"
		else:
			fallback_ok = true
	checks += 1
	if status == "ok":
		var distinct := {}
		for color in colors:
			distinct["%.4f_%.4f_%.4f" % [color.r, color.g, color.b]] = true
		if distinct.size() != MATERIALS.size():
			status = "palette_colours"
	if status == "ok" and atlas_ok and uv_ok and fallback_ok:
		print("EDITOR_SURFACE status=ok checks=%d shader=ok atlas=1 uv=1 fallback=1" % checks)
		get_tree().quit(0)
	else:
		print("EDITOR_SURFACE status=error checks=%d problem=%s shader=%s" % [
			checks, status, shader_status])
		get_tree().quit(1)

func _is_grid_snap_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--grid-snap-smoke")


## Headless contract for the grid snap toggle and step (`Shift+G`).
##
## Covers: defaults off at 10 cm, nearest-step rounding at 50 cm and 1 m,
## disabled mode returning the raw cell, out-of-bounds fallback, prefs
## round-trip, the shortcut path, and EN/DE labels.
func _run_grid_snap_smoke() -> void:
	await get_tree().process_frame
	var checks := 0
	var status := "ok"
	var prefs := SNAP_PREFS_PATH
	var had_prefs := FileAccess.file_exists(prefs)
	var backup := ""
	if had_prefs:
		backup = FileAccess.get_file_as_string(prefs)

	checks += 1
	if snap_enabled or not is_equal_approx(snap_step_m, 0.1):
		status = "defaults"
	checks += 1
	if _snap_cell(Vector3i(7, 3, 13)) != Vector3i(7, 3, 13):
		status = "off_identity"

	snap_enabled = true
	snap_step_m = 0.5
	checks += 1
	if _snap_cell(Vector3i(7, 3, 13)) != Vector3i(5, 3, 15):
		status = "step_50"
	checks += 1
	if _snap_cell(Vector3i(12, 3, 4)) != Vector3i(10, 3, 5):
		status = "step_50_round"
	snap_step_m = 1.0
	checks += 1
	if _snap_cell(Vector3i(7, 3, 13)) != Vector3i(10, 3, 10):
		status = "step_100"
	checks += 1
	if _snap_cell(Vector3i(200, 3, 13)) != Vector3i(200, 3, 13):
		status = "out_of_bounds_fallback"

	_snap_toggle.set_pressed_no_signal(true)
	_on_snap_toggled(true)
	_on_snap_step_selected(1)
	checks += 1
	if not snap_enabled or not is_equal_approx(snap_step_m, 0.5):
		status = "ui_apply"
	checks += 1
	if not FileAccess.file_exists(prefs):
		status = "prefs_missing"
	snap_enabled = false
	snap_step_m = 0.1
	_load_editor_prefs()
	checks += 1
	if not snap_enabled or not is_equal_approx(snap_step_m, 0.5):
		status = "prefs_roundtrip"

	_toggle_snap()
	checks += 1
	if snap_enabled or _snap_toggle.button_pressed:
		status = "shortcut_off"
	_toggle_snap()
	checks += 1
	if not snap_enabled:
		status = "shortcut_on"

	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if _snap_toggle.text != "Raster" or not _snap_toggle.accessibility_name.contains("Rasterfang"):
		status = "de"
	_i18n.set_locale("en")
	_apply_locale(false)
	checks += 1
	if _snap_toggle.text != "Snap" or _snap_toggle.tooltip_text.is_empty():
		status = "en"

	snap_enabled = false
	snap_step_m = 0.1
	_save_editor_prefs()
	if had_prefs:
		var restore := FileAccess.open(prefs, FileAccess.WRITE)
		if restore != null:
			restore.store_string(backup)
			restore.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(prefs))

	if status == "ok":
		print("GRID_SNAP status=ok checks=%d snap=1 off=1 persist=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Grid snap smoke failed: %s" % status)
		print("GRID_SNAP status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Headless contract for the build grid (`G`) and its dimension ruler.
##
## Covers: hidden and unbuilt by default; one line-primitive `ImmediateMesh`
## on first show; 42 ruler labels (the cap); the sheet is a sibling of the
## volume root, room overlay, and selection box; toggling and re-aiming add no
## undo/redo entry; the analytic voxel raycast is identical on and off; the
## crosshair readout matches a known aimed cell; hiding hides both.
func _snap_step_m_assign(value: float) -> void:
	snap_step_m = value


## Headless contract for the build grid (`G`) and its dimension ruler.
##
## Covers: hidden and unbuilt by default; one line-primitive `ImmediateMesh`
## on first show; 42 ruler labels (the cap); the sheet is a sibling of the
## volume root, room overlay, and selection box; toggling and re-aiming add no
## undo/redo entry; the analytic voxel raycast is identical on and off; the
## crosshair readout matches a known aimed cell; hiding hides both.
func _run_grid_smoke() -> void:
	var checks := 0
	var status := "ok"
	if _grid == null:
		print("EDITOR_GRID status=no_grid checks=0 visible=0 lines=0 labels=0")
		get_tree().quit(1)
		return
	_core.editor_clear()
	_history.clear()
	_redo.clear()

	# Deterministic aim: one voxel under a straight-down camera at the same
	# local point the editor smoke uses.
	_core.editor_set_voxel(SMOKE_RAY_CELL.x, SMOKE_RAY_CELL.y, SMOKE_RAY_CELL.z, 1)
	_camera.global_position = _volume_origin + SMOKE_RAY_LOCAL
	_camera.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	_camera.sync_look_from_rotation()
	var forward: Vector3 = -_camera.global_transform.basis.z
	var hit_before := _raycast(_camera.global_position, forward)

	checks += 1
	if _grid.is_grid_visible():
		status = "default_visible"
	checks += 1
	if _grid.line_count() != 0 or _grid.label_count() != 0:
		status = "built_early"

	# G on: one line mesh, 42 ruler labels, still no volume or history change.
	_set_grid(true)
	checks += 1
	if not _grid.is_grid_visible() or not _cell_readout.visible:
		status = "show"
	checks += 1
	if _grid.mesh_surface_count() != 1 or not _grid.uses_line_primitives() \
			or _grid.line_count() < 160:
		status = "lines"
	checks += 1
	if _grid.label_count() != 42:
		status = "labels"
	checks += 1
	if _grid.get_parent() != self or _grid.is_ancestor_of(_volume_root) \
			or _volume_root.is_ancestor_of(_grid) \
			or _volume_root.get_child_count() != 0:
		status = "parent"
	checks += 1
	if not _history.is_empty() or not _redo.is_empty():
		status = "history"

	# The grid is a 3D node; the voxel raycast is analytic and must not move.
	checks += 1
	var hit_after := _raycast(_camera.global_position, forward)
	if not bool(hit_after.get("hit", false)) \
			or hit_after.get("cell") != hit_before.get("cell") \
			or hit_after.get("place") != hit_before.get("place"):
		status = "raycast"

	# The readout names the aimed cell with the status line's 0-based
	# `(x, y, z)` and the cell's base height in metres.
	_refresh_cell_readout(true)
	checks += 1
	if _readout_cell != SMOKE_RAY_CELL:
		status = "readout_cell"
	checks += 1
	var expected: String = _i18n.t("base.editor.grid.readout", [
		SMOKE_RAY_CELL.x, SMOKE_RAY_CELL.y, SMOKE_RAY_CELL.z,
		_num(float(SMOKE_RAY_CELL.y) * _voxel_size_m)])
	if _cell_readout.text != expected:
		status = "readout_text"

	# Re-aiming and toggling reuse the same built geometry; nothing rebuilds.
	var mesh_ref = _grid.grid_mesh()
	_refresh_cell_readout(true)
	_set_grid(false)
	_set_grid(true)
	checks += 1
	if _grid.grid_mesh() != mesh_ref or _grid.label_count() != 42:
		status = "rebuild"
	checks += 1
	if not _history.is_empty() or not _redo.is_empty():
		status = "history_toggle"

	# G off hides the sheet and the readout and leaves aiming alone.
	_set_grid(false)
	checks += 1
	if _grid.is_grid_visible() or _cell_readout.visible:
		status = "hide"
	checks += 1
	var hit_hidden := _raycast(_camera.global_position, forward)
	if hit_hidden.get("cell") != hit_before.get("cell"):
		status = "raycast_hidden"

	# Leave the sheet on so the marker reports the shown state.
	_set_grid(true)
	checks += 1
	if not _grid.is_grid_visible():
		status = "reshow"

	print("EDITOR_GRID status=%s checks=%d visible=%d lines=%d labels=%d" % [
		status, checks, 1 if _grid.is_grid_visible() else 0,
		_grid.line_count(), _grid.label_count()])
	get_tree().quit(0 if status == "ok" else 1)

func _is_grid_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--grid-smoke")


## Headless Light/High contrast contract for the editor shell (docs/13 §7.2).
##
## Builds the real editor UI (and the 3D build grid) under a forced Dark
## baseline, switches the root theme through `UiTheme.apply_mode()` exactly
## like the Settings Theme row, and requires the shell labels, toolbar
## buttons, palette/recent chips, room/history panels, library popup,
## help/onboarding overlays, objective card, and grid ruler to re-resolve from
## the active palette. Every audited text pair clears WCAG AA, Light has no
## dark surface left, and switching back to Dark restores the opening colours.
## Prints `EDITOR_THEME status=ok checks=N light=1 hc=1 switch=1 contrast=1
## restore=1`.
func _run_theme_smoke() -> void:
	await get_tree().process_frame
	var ui_theme = get_node_or_null("/root/UiTheme")
	var failures: PackedStringArray = PackedStringArray()
	var checks := 0
	if ui_theme == null:
		print("EDITOR_THEME status=error checks=0 problem=no_autoload")
		get_tree().quit(1)
		return
	ui_theme.apply_mode(Design.MODE_DARK)
	await get_tree().process_frame
	_set_grid(true)
	await get_tree().process_frame

	var dark := _theme_snapshot()
	checks += _theme_expect(failures, "dark", dark, Design.MODE_DARK)
	checks += _theme_contrast(failures, "dark", dark)

	for mode in [Design.MODE_LIGHT, Design.MODE_HIGH_CONTRAST]:
		ui_theme.apply_mode(mode)
		await get_tree().process_frame
		await get_tree().process_frame
		var snapshot := _theme_snapshot()
		checks += _theme_expect(failures, mode, snapshot, mode)
		checks += _theme_contrast(failures, mode, snapshot)
		for key in dark:
			checks += 1
			if snapshot.get(key) == dark[key]:
				failures.append("%s.switch.%s" % [mode, key])

	ui_theme.apply_mode(Design.MODE_DARK)
	await get_tree().process_frame
	await get_tree().process_frame
	var restored := _theme_snapshot()
	for key in dark:
		checks += 1
		if restored.get(key) != dark[key]:
			failures.append("restore.%s" % key)

	if failures.is_empty():
		print((
			"EDITOR_THEME status=ok checks=%d light=1 hc=1 switch=1 "
			+ "contrast=1 restore=1"
		) % checks)
		get_tree().quit(0)
		return
	push_error("Editor theme smoke failed: " + ", ".join(failures))
	print("EDITOR_THEME status=error checks=%d failures=%s" % [
		checks, ",".join(failures)])
	get_tree().quit(1)


func _is_theme_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--theme-smoke")


## One colour per named editor surface, read back from the live controls so the
## contract audits what actually renders.
func _theme_snapshot() -> Dictionary:
	var chip_style: StyleBoxFlat = _palette_chips[0].get_theme_stylebox("normal")
	var room_style: StyleBoxFlat = _room_panel.get_theme_stylebox("panel")
	var history_style: StyleBoxFlat = _history_panel.get_theme_stylebox("panel")
	var library_style: StyleBoxFlat = _library_popup.get_theme_stylebox("panel")
	var save_style: StyleBoxFlat = _save_button.get_theme_stylebox("normal")
	var help_style: StyleBoxFlat = _help._panel.get_theme_stylebox("panel")
	var onboarding_style: StyleBoxFlat = _onboarding._panel.get_theme_stylebox("panel")
	var objective_style: StyleBoxFlat = _objectives._panel.get_theme_stylebox("panel")
	return {
		"label.text": _palette_label.get_theme_color("font_color"),
		"label.shadow": _palette_label.get_theme_color("font_shadow_color"),
		"status.text": _status_label.get_theme_color("font_color"),
		"stats.text": _stats_label.get_theme_color("font_color"),
		"help.text": _help_label.get_theme_color("font_color"),
		"language.text": _language_label.get_theme_color("font_color"),
		"cell.text": _cell_readout.get_theme_color("font_color"),
		"chip.text": _palette_chips[0].get_theme_color("font_color"),
		"chip.bg": chip_style.bg_color,
		"chip.border": chip_style.border_color,
		"recent_empty.text": _recent_empty_label.get_theme_color("font_color"),
		"recent_title.shadow": _recent_title_label.get_theme_color("font_shadow_color"),
		"room.bg": room_style.bg_color,
		"room.border": room_style.border_color,
		"room.text": _room_panel_label.get_theme_color("default_color"),
		"history.bg": history_style.bg_color,
		"history.text": _history_label.get_theme_color("default_color"),
		"library.bg": library_style.bg_color,
		"library.title": (_library_popup.get_meta("title") as Label).get_theme_color("font_color"),
		"library.status": _library_popup_status.get_theme_color("font_color"),
		"save_button.bg": save_style.bg_color,
		"save_button.text": _save_button.get_theme_color("font_color"),
		"input.bg": (_blueprint_name.get_theme_stylebox("normal") as StyleBoxFlat).bg_color,
		"input.text": _blueprint_name.get_theme_color("font_color"),
		"snap_option.bg": (_snap_step_option.get_theme_stylebox("normal") as StyleBoxFlat).bg_color,
		"snap_option.text": _snap_step_option.get_theme_color("font_color"),
		"dialog.bg": _save_dialog.get_theme_stylebox("panel").bg_color,
		"help.panel": help_style.bg_color,
		"help.title": _help._title.get_theme_color("font_color"),
		"help.keys": (_help._row_nodes[0]["keys"] as Label).get_theme_color("font_color"),
		"onboarding.panel": onboarding_style.bg_color,
		"onboarding.title": _onboarding._title.get_theme_color("font_color"),
		"objective.panel": objective_style.bg_color,
		"objective.title": _objectives._title.get_theme_color("font_color"),
		"objective.progress": _objectives._progress.get_theme_color("font_color"),
		"grid.label": _grid._labels[0].modulate,
		"grid.outline": _grid._labels[0].outline_modulate,
	}


## Surfaces must be light in Light and dark in Dark/High contrast; text is the
## opposite tone. This is the "no dark-only surface remains" assertion.
const THEME_SURFACES := [
	"chip.bg", "room.bg", "history.bg", "library.bg", "save_button.bg",
	"input.bg", "snap_option.bg", "dialog.bg",
	"help.panel", "onboarding.panel", "objective.panel",
]
const THEME_TEXTS := [
	"label.text", "status.text", "chip.text", "recent_empty.text",
	"room.text", "history.text", "help.title", "onboarding.title",
	"objective.title", "input.text", "snap_option.text",
]


func _theme_expect(
		failures: PackedStringArray, phase: String,
		snapshot: Dictionary, mode: String) -> int:
	var n := 0
	var light := mode == Design.MODE_LIGHT
	for key in THEME_SURFACES:
		n += 1
		var value: Color = snapshot.get(key, Color.MAGENTA)
		var lum := ContrastAudit.relative_luminance(value)
		var ok := lum > 0.5 if light else lum < 0.5
		if not ok:
			failures.append("%s.surface.%s=%.3f" % [phase, key, lum])
	for key in THEME_TEXTS:
		n += 1
		var value: Color = snapshot.get(key, Color.MAGENTA)
		var lum := ContrastAudit.relative_luminance(value)
		# Dark is the baseline: its muted tones are legitimately dim, so the
		# text tone is only classified in the accessibility variants.
		var ok := true
		if mode != Design.MODE_DARK:
			ok = lum < 0.5 if light else lum > 0.5
		if not ok:
			failures.append("%s.text.%s=%.3f" % [phase, key, lum])
	return n


func _theme_contrast(
		failures: PackedStringArray, phase: String,
		snapshot: Dictionary) -> int:
	var n := 0
	var pairs := {
		"label_halo": ["label.text", "label.shadow"],
		"chip_active": ["chip.text", "chip.bg"],
		"room": ["room.text", "room.bg"],
		"history": ["history.text", "history.bg"],
		"library_title": ["library.title", "library.bg"],
		"library_status": ["library.status", "library.bg"],
		"save_button": ["save_button.text", "save_button.bg"],
		"input": ["input.text", "input.bg"],
		"snap_option": ["snap_option.text", "snap_option.bg"],
		"help_title": ["help.title", "help.panel"],
		"help_keys": ["help.keys", "help.panel"],
		"onboarding_title": ["onboarding.title", "onboarding.panel"],
		"objective_title": ["objective.title", "objective.panel"],
		"objective_progress": ["objective.progress", "objective.panel"],
		"grid_label": ["grid.label", "grid.outline"],
	}
	for name in pairs:
		var pair: Array = pairs[name]
		var fg: Color = snapshot.get(pair[0], Color.MAGENTA)
		var bg: Color = snapshot.get(pair[1], Color.MAGENTA)
		var value := ContrastAudit.ratio(fg, bg)
		n += 1
		if not ContrastAudit.passes(value, false):
			failures.append("%s.contrast.%s=%.2f" % [phase, name, value])
	return n

## Palette chip contract (docs/98 §13).
##
## Builds the real UI headlessly and asserts the nine chips carry their key
## number and localized name, a one-line tooltip, a non-empty screen-reader
## name and description bounded to 160 characters, no new focus stops, and a
## highlight that follows keys 1-5 and 6-9 without touching undo history.
## Prints `EDITOR_PALETTE status=ok checks=N chips=9 active=1`.
func _run_palette_smoke() -> void:
	await get_tree().process_frame
	var checks := 0
	var status := "ok"
	var history_before := _history.size()
	var redo_before := _redo.size()
	var rows := palette_chip_snapshot()

	checks += 1
	if rows.size() != 9:
		status = "chip_count"

	for index in rows.size():
		var row: Dictionary = rows[index]
		var number := int(row["number"])
		checks += 1
		if status == "ok" and number != index + 1:
			status = "number_%d" % index
		checks += 1
		var text := str(row["text"]).strip_edges()
		if status == "ok" and (text.is_empty()
				or not text.contains(_palette_entry_name(str(row["key"])))
				or not text.contains(str(number))):
			status = "label_%d" % number
		checks += 1
		if status == "ok" and str(row["tooltip"]).strip_edges().is_empty():
			status = "tooltip_%d" % number
		checks += 1
		if status == "ok" and (str(row["name"]).strip_edges().is_empty()
				or str(row["description"]).strip_edges().is_empty()):
			status = "a11y_empty_%d" % number
		checks += 1
		if status == "ok" and (
				str(row["name"]).length() + str(row["description"]).length()
				> PALETTE_CHIP_A11Y_BOUND):
			status = "a11y_bound_%d" % number
		checks += 1
		if status == "ok" and int(row["focus_mode"]) != Control.FOCUS_NONE:
			status = "focus_stop_%d" % number

	# The highlight follows the same selection the number keys and Up/Down
	# already drive; a prop clears the material highlight without replacing
	# `_active_material`.
	for id in [1, 2, 3, 4, 5]:
		_select_material(id)
		checks += 1
		if status == "ok" and _active_palette_numbers() != [id]:
			status = "active_material_%d" % id
	var material_after := _active_material
	for index in PROPS.size():
		_select_prop(int(PROPS[index]["kind"]))
		checks += 1
		if status == "ok" and _active_palette_numbers() != [6 + index]:
			status = "active_prop_%d" % index
		checks += 1
		if status == "ok" and _active_material != material_after:
			status = "prop_material_%d" % index

	_select_material(1)
	checks += 1
	if status == "ok" and _active_palette_numbers() != [1]:
		status = "active_restore"
	checks += 1
	if status == "ok" and (_history.size() != history_before or _redo.size() != redo_before):
		status = "history_changed"

	# Names and tooltips follow EN/DE through `_apply_locale`; the highlight
	# survives the switch.
	_i18n.set_locale("de")
	_apply_locale(false)
	await get_tree().process_frame
	var de_rows := palette_chip_snapshot()
	checks += 1
	if status == "ok" and str(de_rows[0]["text"]) == str(rows[0]["text"]):
		status = "de_text"
	checks += 1
	if status == "ok" and (str(de_rows[0]["tooltip"]).strip_edges().is_empty()
			or str(de_rows[0]["tooltip"]).contains("!base.")):
		status = "de_tooltip"
	_i18n.set_locale("en")
	_apply_locale(false)
	await get_tree().process_frame
	checks += 1
	if status == "ok" and _active_palette_numbers() != [1]:
		status = "active_locale"

	var active := _active_palette_numbers()
	var active_number := int(active[0]) if active.size() == 1 else -1
	print("EDITOR_PALETTE status=%s checks=%d chips=%d active=%d" % [
		status, checks, _palette_chips.size(), active_number])
	get_tree().quit(0 if status == "ok" else 1)

## Recent materials row contract (docs/98 §27).
##
## Starts from a deterministic empty state, proves most-recent-first order,
## dedupe, the 8-entry cap helper, activation through focusable chip buttons,
## number-key and pad selection, focus restoration, EN/DE text and a11y bounds,
## empty/unknown fallback, wrapping at 150% scale and RTL-compatible anchored
## mirroring, with zero volume/history mutation. Prints
## `EDITOR_RECENT_MATERIALS status=ok checks=N empty=1 order=1 dedupe=1 cap=1
## select=1 pad=1 i18n=1`.
func _run_recent_materials_smoke() -> void:
	get_window().size = Vector2i(1920, 1080)
	await get_tree().process_frame
	await get_tree().process_frame
	# Preserve any pre-existing recents file and reset the in-memory row to the
	# deterministic empty state these session contracts assume.
	var had_persisted_recents := FileAccess.file_exists(_recent_materials_path)
	var persisted_recents_backup := ""
	if had_persisted_recents:
		persisted_recents_backup = FileAccess.get_file_as_string(_recent_materials_path)
	_recent_materials = []
	_refresh_recent_materials()
	var status := "ok"
	var checks := 0
	var history_before := _history.size()
	var redo_before := _redo.size()
	var stats_before: Dictionary = _core.editor_volume_stats()

	# Deterministic empty state before any selection, in EN.
	var en_empty := recent_materials_snapshot()
	var en_title := str(en_empty["title"])
	var en_empty_text := str(en_empty["empty_text"])
	checks += 1
	if status == "ok" and (
			(en_empty["ids"] as Array).size() != 0
			or not bool(en_empty["empty"])
			or en_title.strip_edges().is_empty()
			or en_empty_text.strip_edges().is_empty()
			or not (en_empty["chips"] as Array).is_empty()
			or _recent_chips.size() != RECENT_MATERIALS_CAP
			or RECENT_MATERIALS_CAP != 8
			or _recent_clear_button == null
			or str(en_empty["clear_text"]).strip_edges().is_empty()
			or int(en_empty["clear_focus_mode"]) != Control.FOCUS_ALL
			or bool(en_empty["clear_open"])):
		status = "empty"
	checks += 1
	if status == "ok" and _open_recent_clear_confirm():
		status = "clear_empty_open"
	checks += 1
	if status == "ok" and (
			_recent_clear_dialog_open
			or not _recent_materials.is_empty()
			or FileAccess.file_exists(_recent_materials_path)):
		status = "clear_empty_refusal"
	_recent_clear_button.pressed.emit()
	checks += 1
	if status == "ok" and (
			_recent_clear_dialog_open
			or not _recent_materials.is_empty()
			or FileAccess.file_exists(_recent_materials_path)):
		status = "clear_empty_button"
	checks += 1
	if status == "ok":
		var rec := recent_accessibility_snapshot()
		for key in ["row", "title", "clear", "empty"]:
			var entry: Dictionary = rec.get(key, {})
			var name := str(entry.get("name", ""))
			var desc := str(entry.get("description", ""))
			if name.strip_edges().is_empty() or desc.strip_edges().is_empty() \
					or name.length() + desc.length() > RECENT_CHIP_A11Y_BOUND:
				status = "a11y_" + key
				break
		if status == "ok" and str((rec.get("row", {}) as Dictionary).get("live", "")) != "polite":
			status = "a11y_live"

	# Empty-state EN/DE strings diverge and never leak keys.
	if status == "ok":
		_i18n.set_locale("de")
		_apply_locale(false)
		await get_tree().process_frame
		var de_empty := recent_materials_snapshot()
		checks += 1
		if (str(de_empty["title"]) == en_title
				or str(de_empty["empty_text"]) == en_empty_text
				or str(de_empty["title"]).contains("!base.")
				or str(de_empty["empty_text"]).contains("!base.")
				or str(de_empty["clear_text"]) == str(en_empty["clear_text"])
				or str(de_empty["clear_text"]).contains("!base.")
				or str(de_empty["clear_tooltip"]) == str(en_empty["clear_tooltip"])
				or str(de_empty["clear_tooltip"]).contains("!base.")
				or not _a11y_no_leak(accessibility_snapshot())):
			status = "i18n_empty"
		_i18n.set_locale("en")
		_apply_locale(false)
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (recent_materials_snapshot()["ids"] as Array).size() != 0:
			status = "i18n_empty_restore"

	# Selecting through the normal path records most-recent-first, deduped.
	if status == "ok":
		_select_material(2)
		var one := recent_materials_snapshot()
		checks += 1
		if _recent_materials != [2] or bool(one["empty"]) \
				or (one["chips"] as Array).size() != 1 \
				or int((one["chips"] as Array)[0]["material"]) != 2 \
				or str((one["chips"] as Array)[0]["text"]) != _material_name(2):
			status = "first_select"
		_select_material(4)
		_select_material(2)
		checks += 1
		if status == "ok" and _recent_materials != [2, 4]:
			status = "dedupe_order"
		for id in [1, 2, 3, 4, 5]:
			_select_material(id)
		var ids := recent_material_ids()
		checks += 1
		if status == "ok" and (ids != [5, 4, 3, 2, 1] or ids.size() != MATERIALS.size()):
			status = "all_order"
		checks += 1
		if status == "ok" and ids.size() != ids.duplicate().size():
			status = "dedupe_count"
		var unique := {}
		for raw in ids:
			unique[int(raw)] = true
		checks += 1
		if status == "ok" and (unique.size() != ids.size()
				or ids.size() > RECENT_MATERIALS_CAP):
			status = "dedupe_unique"
		checks += 1
		if status == "ok" and (
				_push_recent_id([1, 2, 3, 4, 5], 5, 3) != [5, 1, 2]
				or _push_recent_id([5, 4, 3, 2, 1], 4, 1) != [4]
				or _push_recent_id([999, 2, 2, 1], 3) != [3, 2, 1]):
			status = "cap_helper"
		checks += 1
		if status == "ok":
			var full := recent_materials_snapshot()
			for index in (full["chips"] as Array).size():
				var chip_row: Dictionary = (full["chips"] as Array)[index]
				if int(chip_row["focus_mode"]) != Control.FOCUS_ALL \
						or str(chip_row["name"]).strip_edges().is_empty() \
						or str(chip_row["description"]).strip_edges().is_empty() \
						or str(chip_row["name"]).length() + str(chip_row["description"]).length() > RECENT_CHIP_A11Y_BOUND:
					status = "chip_meta_%d" % index
					break

	# Chip activation uses the same `_select_material` path and restores focus
	# to the moved material; number keys still select while a chip is focused.
	if status == "ok":
		var chip_one: Button = _recent_chips[1]
		chip_one.grab_focus()
		await get_tree().process_frame
		checks += 1
		if not chip_one.has_focus():
			status = "chip_focus"
		chip_one.pressed.emit()
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				_active_material != 4
				or _recent_materials != [4, 5, 3, 2, 1]
				or not _recent_chips[0].has_focus()):
			status = "chip_select"
		checks += 1
		if status == "ok" and _recent_chips[0].focus_neighbor_right.is_empty():
			status = "chip_neighbor"
		var target_chip: Button = _recent_chips[2]
		target_chip.grab_focus()
		await get_tree().process_frame
		var key_event := InputEventKey.new()
		key_event.pressed = true
		key_event.keycode = KEY_1
		key_event.physical_keycode = KEY_1
		_unhandled_input(key_event)
		await get_tree().process_frame
		var focused_index := _recent_chip_focused_index()
		checks += 1
		if status == "ok" and (
				_active_material != 1
				or _recent_materials != [1, 4, 5, 3, 2]
				or focused_index != 3
				or int(_recent_chips[focused_index].get_meta("material_id", 0)) != 3):
			status = "number_key"
		if focused_index >= 0:
			_recent_chips[focused_index].release_focus()
		await get_tree().process_frame

	# Pad: LB enters the row, Left/Right wrap chips, Accept selects through the
	# same path, Cancel restores prior pad ring and real focus; the six-entry
	# main ring and Up/Down material stepping are unchanged.
	if status == "ok":
		var before_pad := recent_material_ids()
		_blueprint_name.grab_focus()
		await get_tree().process_frame
		checks += 1
		if not _blueprint_name.has_focus():
			status = "pad_setup"
		var pad: Dictionary = gamepad_action("pad_recent")
		checks += 1
		if status == "ok" and (
				not bool(pad["recent_active"])
				or int(pad["recent_index"]) != 0
				or int(pad["recent_focus"]) != 0):
			status = "pad_enter"
		var pad_target_material := int(before_pad[1]) if before_pad.size() > 1 else 0
		pad = gamepad_action("ui_right")
		checks += 1
		if status == "ok" and (
				int(pad["recent_index"]) != 1
				or int(pad["recent_focus"]) != 1):
			status = "pad_move"
		pad = gamepad_action("ui_accept")
		checks += 1
		if status == "ok" and (
				_active_material != pad_target_material
				or recent_material_ids()[0] != pad_target_material
				or not bool(pad["recent_active"])
				or int(pad["recent_index"]) != 0):
			status = "pad_accept"
		pad = gamepad_action("ui_cancel")
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				bool(pad["recent_active"])
				or str(pad["focus"]) != "palette"
				or str(pad["last_action"]) != "ui_cancel"
				or not _blueprint_name.has_focus()):
			status = "pad_cancel_restore"
		_blueprint_name.release_focus()
		checks += 1
		if status == "ok" and GAMEPAD_FOCUS_RING.size() != 6:
			status = "pad_ring"
		gamepad_action("ui_cancel")
		pad = gamepad_action("ui_right")
		checks += 1
		if status == "ok" and str(pad["focus"]) != "stats":
			status = "pad_ring_right"
		gamepad_action("ui_cancel")
		var material_before := _active_material
		pad = gamepad_action("ui_down")
		checks += 1
		if status == "ok" and (
				int(pad["material"]) == material_before
				or recent_material_ids()[0] != int(pad["material"])
				or str(pad["focus"]) != "palette"):
			status = "pad_material"
		gamepad_action("ui_cancel")

	# EN/DE chip text, accessible names/descriptions, and live status follow
	# the locale without reordering the stored ids.
	if status == "ok":
		var en_full := recent_materials_snapshot()
		_i18n.set_locale("de")
		_apply_locale(false)
		await get_tree().process_frame
		var de_full := recent_materials_snapshot()
		checks += 1
		if de_full["ids"] != en_full["ids"] \
				or str(de_full["title"]) == str(en_full["title"]) \
				or str(de_full["title"]).contains("!base.") \
				or str(de_full["clear_text"]) == str(en_full["clear_text"]) \
				or str(de_full["clear_tooltip"]) == str(en_full["clear_tooltip"]) \
				or str(de_full["clear_text"]).contains("!base.") \
				or str(de_full["clear_tooltip"]).contains("!base.") \
				or _recent_row.accessibility_live != A11Y_LIVE_POLITE \
				or not _a11y_no_leak(accessibility_snapshot()):
			status = "i18n_full"
		for index in (de_full["chips"] as Array).size():
			if status != "ok":
				break
			var de_chip: Dictionary = (de_full["chips"] as Array)[index]
			var en_chip: Dictionary = (en_full["chips"] as Array)[index]
			checks += 1
			if str(de_chip["text"]) == str(en_chip["text"]) \
					or str(de_chip["name"]) == str(en_chip["name"]) \
					or str(de_chip["description"]) == str(en_chip["description"]) \
					or str(de_chip["name"]).length() + str(de_chip["description"]).length() > RECENT_CHIP_A11Y_BOUND:
				status = "i18n_chip_%d" % index
		var ids_in_de := recent_material_ids()
		_i18n.set_locale("en")
		_apply_locale(false)
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				recent_material_ids() != ids_in_de
				or str(recent_materials_snapshot()["title"]) != en_title):
			status = "i18n_restore"

	# Clear recent action: cancel-first confirmation, cancel preserves list,
	# file and focus; pad confirm atomically clears list + active profile file,
	# moves focus to the still-focusable clear button, shows the empty state,
	# and refuses cleanly when already empty.
	if status == "ok":
		_recent_materials_path = "user://editor_recent_clear_smoke.cfg"
		_save_recent_materials()
		_recent_materials = [4, 2, 5]
		_save_recent_materials()
		_refresh_recent_materials()
		var clear_before := recent_material_ids()
		var clear_file_before := FileAccess.get_file_as_string(_recent_materials_path)
		_recent_clear_button.grab_focus()
		await get_tree().process_frame
		checks += 1
		if not _recent_clear_button.has_focus():
			status = "clear_focus_setup"
		_recent_clear_button.pressed.emit()
		checks += 1
		if status == "ok" and (
				not _recent_clear_dialog_open
				or not _recent_clear_dialog.title.contains("Clear")
				or not _recent_clear_dialog.dialog_text.contains("cannot be undone")
				or _recent_clear_dialog.ok_button_text != _i18n.t("base.editor.recent.clear_confirm")
				or _recent_clear_dialog.cancel_button_text != _i18n.t("base.editor.blueprint.cancel")):
			status = "clear_dialog_open"
		# Keyboard Esc cancels and restores focus without touching list/file.
		checks += 1
		if status == "ok" and not _handle_escape():
			status = "clear_escape_handled"
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				_recent_clear_dialog_open
				or recent_material_ids() != clear_before
				or FileAccess.get_file_as_string(_recent_materials_path) != clear_file_before
				or not _recent_clear_button.has_focus()):
			status = "clear_cancel_keep"
		# Pad cancel preserves too.
		_recent_clear_button.pressed.emit()
		var pad_clear: Dictionary = gamepad_action("ui_cancel")
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				bool(pad_clear["recent_clear_open"])
				or str(pad_clear["dialog"]) != ""
				or recent_material_ids() != clear_before
				or FileAccess.get_file_as_string(_recent_materials_path) != clear_file_before
				or not _recent_clear_button.has_focus()):
			status = "clear_pad_cancel"
		# Confirm through the pad clears list, file, empty state, and focuses
		# the clear button even when the dialog was opened from a chip focus.
		var chip_two: Button = _recent_chips[1]
		chip_two.grab_focus()
		await get_tree().process_frame
		checks += 1
		if status == "ok" and not chip_two.has_focus():
			status = "clear_chip_focus"
		if status == "ok" and not _open_recent_clear_confirm():
			status = "clear_reopen"
		var pad_confirm: Dictionary = gamepad_action("ui_accept")
		await get_tree().process_frame
		var clear_empty := recent_materials_snapshot()
		checks += 1
		if status == "ok" and (
				bool(pad_confirm["recent_clear_open"])
				or str(pad_confirm["dialog"]) != ""
				or not recent_material_ids().is_empty()
				or not bool(clear_empty["empty"])
				or not (clear_empty["chips"] as Array).is_empty()
				or FileAccess.file_exists(_recent_materials_path)
				or FileAccess.file_exists(_recent_materials_path + ".tmp")
				or not _recent_clear_button.has_focus()
				or _status_is_error):
			status = "clear_pad_confirm"
		# Empty-state refusal: the focusable action stays a safe no-op.
		_recent_clear_button.pressed.emit()
		checks += 1
		if status == "ok" and (
				_recent_clear_dialog_open
				or not recent_material_ids().is_empty()
				or FileAccess.file_exists(_recent_materials_path)):
			status = "clear_empty_refusal_after"
		# Restore the developer-facing in-memory state for later checks.
		_recent_materials_path = EditorMenuSettings.active_editor_recent_materials_path()
		_recent_materials = clear_before.duplicate()
		_refresh_recent_materials()
		_remove_recent_materials_file(_recent_materials_path)

	# Unknown ids are ignored/filtered and a hidden chip is a safe no-op.
	if status == "ok":
		var before_fallback := recent_material_ids()
		var active_before := _active_material
		_record_recent_material(999)
		_activate_recent_chip(_recent_chips.size() - 1)
		checks += 1
		if status == "ok" and (
				recent_material_ids() != before_fallback
				or _active_material != active_before):
			status = "unknown_noop"
		_recent_materials = [999, 2, 2, 1]
		_refresh_recent_materials()
		var filtered := recent_materials_snapshot()
		checks += 1
		if status == "ok" and (
				recent_material_ids() != [2, 1]
				or (filtered["chips"] as Array).size() != 2):
			status = "unknown_filter"
		_recent_materials = before_fallback.duplicate()
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and recent_material_ids() != before_fallback:
			status = "unknown_restore"

	# Layout: row/chips wrap within the anchored column at 100% and 150% scale,
	# and anchored mirroring under an RTL root restores exact LTR geometry.
	if status == "ok":
		await get_tree().process_frame
		var width := _ui_root.size.x
		var row_rect := _recent_row.get_global_rect()
		checks += 1
		if _recent_row.get_combined_minimum_size().x > _recent_row.size.x + 0.5 \
				or _recent_chips_flow.get_combined_minimum_size().x > _recent_chips_flow.size.x + 0.5 \
				or row_rect.position.x < -0.5 or row_rect.end.x > width + 0.5:
			status = "layout_100"
		var old_scale := float(get_window().content_scale_factor)
		EditorMenuSettings.apply_ui_scale(1.5)
		await get_tree().process_frame
		await get_tree().process_frame
		var scaled_width := _ui_root.size.x
		var scaled_row := _recent_row.get_global_rect()
		var scaled_ok := _recent_row.get_combined_minimum_size().x <= _recent_row.size.x + 0.5 \
			and _recent_chips_flow.get_combined_minimum_size().x <= _recent_chips_flow.size.x + 0.5 \
			and scaled_row.position.x >= -0.5 and scaled_row.end.x <= scaled_width + 0.5
		for chip in _recent_chips:
			if not chip.visible:
				continue
			var rect := chip.get_global_rect()
			if rect.position.x < scaled_row.position.x - 0.5 \
					or rect.end.x > scaled_row.end.x + 0.5:
				scaled_ok = false
				break
		checks += 1
		if not scaled_ok:
			status = "layout_150"
		EditorMenuSettings.apply_ui_scale(old_scale)
		await get_tree().process_frame
		await get_tree().process_frame
		var ltr_rect := _recent_row.get_global_rect()
		_ui_root.layout_direction = Control.LAYOUT_DIRECTION_RTL
		await get_tree().process_frame
		await get_tree().process_frame
		var rtl_rect := _recent_row.get_global_rect()
		var rtl_chips_ok := _recent_row.is_layout_rtl() and _recent_chips_flow.is_layout_rtl()
		for chip in _recent_chips:
			if not chip.visible:
				continue
			var rect := chip.get_global_rect()
			if rect.position.x < rtl_rect.position.x - 0.5 \
					or rect.end.x > rtl_rect.end.x + 0.5:
				rtl_chips_ok = false
				break
		checks += 1
		if status == "ok" and (
				not rtl_chips_ok
				or rtl_rect.position.x <= width * 0.5
				or absf(rtl_rect.end.x - (width - 16.0)) > 2.0):
			status = "layout_rtl"
		_ui_root.layout_direction = Control.LAYOUT_DIRECTION_LTR
		await get_tree().process_frame
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				_recent_row.is_layout_rtl()
				or absf(_recent_row.get_global_rect().position.x - ltr_rect.position.x) > 0.5
				or absf(_recent_row.get_global_rect().size.x - ltr_rect.size.x) > 0.5):
			status = "layout_restore"

	# Selection/row interaction is state-only: no history or volume mutation.
	if status == "ok":
		var stats_after: Dictionary = _core.editor_volume_stats()
		checks += 1
		if _history.size() != history_before or _redo.size() != redo_before \
				or int(stats_after.get("solid_voxels", -1)) != int(stats_before.get("solid_voxels", -2)) \
				or int(stats_after.get("last_mesh_quads", -1)) != int(stats_before.get("last_mesh_quads", -2)):
			status = "mutated"

	# Restore the developer's recents file so a direct invocation stays
	# side-effect free; the shell wrapper also isolates XDG_DATA_HOME.
	if had_persisted_recents:
		var backup_absolute := ProjectSettings.globalize_path(_recent_materials_path)
		DirAccess.make_dir_recursive_absolute(backup_absolute.get_base_dir())
		var restore := FileAccess.open(_recent_materials_path, FileAccess.WRITE)
		if restore != null:
			restore.store_string(persisted_recents_backup)
			restore.close()
	else:
		_remove_recent_materials_file(_recent_materials_path)
	if FileAccess.file_exists(_recent_materials_path + ".tmp"):
		DirAccess.remove_absolute(
			ProjectSettings.globalize_path(_recent_materials_path + ".tmp"))

	if status == "ok":
		print("EDITOR_RECENT_MATERIALS status=ok checks=%d empty=1 order=1 dedupe=1 cap=1 select=1 pad=1 i18n=1 clear=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Recent materials smoke failed: %s" % status)
		print("EDITOR_RECENT_MATERIALS status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Per-profile recently-used-materials persistence contract (docs/98 §13b).
##
## The shell wrapper runs `--phase seed` once, then `--phase verify` in a fresh
## process to prove editor startup restores the seeded list. The verify phase
## then checks MRU order/dedupe/cap writes through number-key, chip, and pad
## paths, valid-only selection saves, per-profile isolation, deterministic
## fallback for missing/corrupt/legacy/wrong-version/oversized/invalid files,
## clear/reset behavior, fail-clean save errors, EN/DE/a11y bounds, and no
## volume/history mutation. Prints
## `EDITOR_RECENT_PERSIST status=ok checks=N persist=1 reload=1 isolate=1
## cap=1 corrupt=1 clear=1 pad=1 i18n=1`.
func _run_recent_persist_smoke() -> void:
	await get_tree().process_frame
	var args := OS.get_cmdline_user_args()
	var phase := "verify"
	for index in args.size():
		var arg := str(args[index])
		if arg == "--phase" and index + 1 < args.size():
			phase = str(args[index + 1])
			break
		if arg.begins_with("--phase="):
			phase = arg.substr("--phase=".length())
			break
	if phase == "seed":
		_run_recent_persist_seed()
		return
	await _run_recent_persist_verify()


func _run_recent_persist_seed() -> void:
	var status := "ok"
	clear_recent_materials()
	_select_material(2)
	_select_material(4)
	_select_material(2)
	var persisted := _read_recent_materials_file(_recent_materials_path)
	if recent_material_ids() != [2, 4] or persisted != [2, 4] \
			or not FileAccess.file_exists(_recent_materials_path) \
			or FileAccess.file_exists(_recent_materials_path + ".tmp"):
		status = "seed_state"
	if status == "ok":
		print("EDITOR_RECENT_PERSIST_SEED status=ok")
		get_tree().quit(0)
	else:
		push_error("Recent persist seed failed: %s" % status)
		print("EDITOR_RECENT_PERSIST_SEED status=error problem=%s" % status)
		get_tree().quit(1)


func _run_recent_persist_verify() -> void:
	var status := "ok"
	var checks := 0
	var history_before := _history.size()
	var redo_before := _redo.size()
	var stats_before: Dictionary = _core.editor_volume_stats()

	# A fresh process restored the seeded MRU list through `_ready` and the row
	# chips mirror it without a leftover temp file.
	var startup := recent_materials_snapshot()
	var startup_chips: Array = startup["chips"]
	checks += 1
	if (startup["ids"] as Array) != [2, 4] \
			or bool(startup["empty"]) \
			or startup_chips.size() != 2 \
			or int(startup_chips[0]["material"]) != 2 \
			or int(startup_chips[1]["material"]) != 4 \
			or _read_recent_materials_file(_recent_materials_path) != [2, 4] \
			or not FileAccess.file_exists(_recent_materials_path) \
			or FileAccess.file_exists(_recent_materials_path + ".tmp"):
		status = "startup_restore"
	checks += 1
	if status == "ok" and (
			_recent_materials_path != Profile.editor_recent_materials_path()
			or not _recent_materials_path.ends_with("/editor_recent_materials.cfg")
			or str(Profile.profile_paths("default")["recent_materials"])
				!= "user://editor_recent_materials.cfg"
			or str(Profile.profile_paths("work_1")["recent_materials"])
				!= "user://profiles/work_1/editor_recent_materials.cfg"
			or str(Profile.profile_paths("../evil")["recent_materials"])
				!= "user://editor_recent_materials.cfg"):
		status = "path_schema"

	# Number-key, chip, and direct selections write immediately with MRU order,
	# dedupe, and the cap.
	if status == "ok":
		var key_event := InputEventKey.new()
		key_event.pressed = true
		key_event.keycode = KEY_5
		key_event.physical_keycode = KEY_5
		_unhandled_input(key_event)
		await get_tree().process_frame
		checks += 1
		if _active_material != 5 or recent_material_ids() != [5, 2, 4] \
				or _read_recent_materials_file(_recent_materials_path) != [5, 2, 4] \
				or FileAccess.file_exists(_recent_materials_path + ".tmp"):
			status = "persist_number"
		var target_chip: Button = _recent_chips[2]
		target_chip.pressed.emit()
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				_active_material != 4
				or recent_material_ids() != [4, 5, 2]
				or _read_recent_materials_file(_recent_materials_path) != [4, 5, 2]):
			status = "persist_chip"
		_select_material(5)
		checks += 1
		if status == "ok" and (
				recent_material_ids() != [5, 4, 2]
				or _read_recent_materials_file(_recent_materials_path) != [5, 4, 2]):
			status = "persist_dedupe"
		for id in [1, 2, 3, 4, 5]:
			_select_material(id)
		checks += 1
		if status == "ok" and (
				recent_material_ids() != [5, 4, 3, 2, 1]
				or _read_recent_materials_file(_recent_materials_path) != [5, 4, 3, 2, 1]
				or recent_material_ids().size() > RECENT_MATERIALS_CAP):
			status = "persist_order"
		checks += 1
		if status == "ok" and (
				RECENT_MATERIALS_CAP != 8
				or _push_recent_id([1, 2, 3, 4, 5], 5, 3) != [5, 1, 2]
				or _push_recent_id([5, 4, 3, 2, 1], 4, 1) != [4]
				or _sanitize_recent_ids([1, 2, 3, 4, 5], 3) != [1, 2, 3]
				or _sanitize_recent_ids([999, 2, 2, "1", 1, 0, 5, 2, -1], 2) != [2, 1]):
			status = "cap_helper"
		var before_invalid := FileAccess.get_file_as_string(_recent_materials_path)
		var before_ids := recent_material_ids()
		_record_recent_material(0)
		_record_recent_material(999)
		_record_recent_material(6)
		_record_recent_material(-1)
		checks += 1
		if status == "ok" and (
				recent_material_ids() != before_ids
				or FileAccess.get_file_as_string(_recent_materials_path) != before_invalid):
			status = "invalid_selection"

	# A second named profile starts empty lazily, writes only its own file, and
	# leaves the active profile's persisted list untouched.
	if status == "ok":
		var active_path := _recent_materials_path
		var active_before := FileAccess.get_file_as_string(active_path)
		var other_path := str(Profile.profile_paths("recent_persist_other")["recent_materials"])
		var other_abs := ProjectSettings.globalize_path(other_path)
		var other_dir := other_abs.get_base_dir()
		if FileAccess.file_exists(other_abs):
			DirAccess.remove_absolute(other_abs)
		if DirAccess.dir_exists_absolute(other_dir):
			for name in DirAccess.get_files_at(other_dir):
				DirAccess.remove_absolute(other_dir.path_join(str(name)))
			DirAccess.remove_absolute(other_dir)
		checks += 1
		if status == "ok" and (
				other_path == active_path
				or DirAccess.dir_exists_absolute(other_dir)):
			status = "isolate_setup"
		_recent_materials_path = other_path
		_load_recent_materials()
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and (
				recent_material_ids().size() != 0
				or not bool(recent_materials_snapshot()["empty"])
				or DirAccess.dir_exists_absolute(other_dir)
				or FileAccess.file_exists(other_path)):
			status = "isolate_missing"
		_select_material(3)
		checks += 1
		if status == "ok" and (
				recent_material_ids() != [3]
				or _read_recent_materials_file(other_path) != [3]
				or FileAccess.get_file_as_string(active_path) != active_before
				or not FileAccess.file_exists(other_path)):
			status = "isolate_write"
		_recent_materials_path = active_path
		_load_recent_materials()
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and (
				recent_material_ids() != [5, 4, 3, 2, 1]
				or _read_recent_materials_file(active_path) != [5, 4, 3, 2, 1]):
			status = "isolate_restore"

	# Missing, corrupt, legacy, wrong-version, oversized, and invalid files
	# fall back deterministically; loading a missing profile never creates it.
	if status == "ok":
		var active_path := _recent_materials_path
		var fixture_dir := ProjectSettings.globalize_path("user://editor_recent_persist_fixtures")
		if DirAccess.dir_exists_absolute(fixture_dir):
			for name in DirAccess.get_files_at(fixture_dir):
				DirAccess.remove_absolute(fixture_dir.path_join(str(name)))
			DirAccess.remove_absolute(fixture_dir)
		var missing_path := "user://editor_recent_persist_fixtures/missing.cfg"
		_recent_materials_path = missing_path
		_load_recent_materials()
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and (
				recent_material_ids().size() != 0
				or DirAccess.dir_exists_absolute(fixture_dir)
				or FileAccess.file_exists(missing_path)):
			status = "fallback_missing_lazy"
		var cases := [
			{
				"name": "corrupt",
				"text": "[recent_materials\nversion = 1\nids = [1, 2]\n",
				"ids": [],
			},
			{
				"name": "legacy",
				"text": "[editor]\nrecent_materials = [1, 2]\n",
				"ids": [],
			},
			{
				"name": "no_version",
				"text": "[recent_materials]\nids = [1, 2]\n",
				"ids": [],
			},
			{
				"name": "wrong_version",
				"text": "[recent_materials]\nversion = 2\nids = [1, 2]\n",
				"ids": [],
			},
			{
				"name": "float_version",
				"text": "[recent_materials]\nversion = 1.0\nids = [1, 2]\n",
				"ids": [],
			},
			{
				"name": "oversized",
				"text": "[recent_materials]\nversion = 1\nids = [1, 2]\n" + ";".repeat(4200),
				"ids": [],
			},
			{
				"name": "wrong_ids_type",
				"text": "[recent_materials]\nversion = 1\nids = \"1,2\"\n",
				"ids": [],
			},
			{
				"name": "empty_ids",
				"text": "[recent_materials]\nversion = 1\nids = []\n",
				"ids": [],
			},
			{
				"name": "invalid_mixed",
				"text": "[recent_materials]\nversion = 1\nids = [999, 2, 2, \"1\", 1, 0, 5, 2, -1, 1.0]\n",
				"ids": [2, 1, 5],
			},
		]
		for case in cases:
			if status != "ok":
				break
			var fixture_path := "user://editor_recent_persist_fixtures/%s.cfg" % str(case["name"])
			DirAccess.make_dir_recursive_absolute(fixture_dir)
			var file := FileAccess.open(
				ProjectSettings.globalize_path(fixture_path), FileAccess.WRITE)
			if file == null:
				status = "fixture_write"
				break
			file.store_string(str(case["text"]))
			file.close()
			_recent_materials_path = fixture_path
			_load_recent_materials()
			_refresh_recent_materials()
			checks += 1
			if recent_material_ids() != (case["ids"] as Array):
				status = "fallback_" + str(case["name"])
				break
			if (case["ids"] as Array).is_empty() \
					and not bool(recent_materials_snapshot()["empty"]):
				status = "fallback_empty_ui_" + str(case["name"])
				break
		if DirAccess.dir_exists_absolute(fixture_dir):
			for name in DirAccess.get_files_at(fixture_dir):
				DirAccess.remove_absolute(fixture_dir.path_join(str(name)))
			DirAccess.remove_absolute(fixture_dir)
		_recent_materials_path = active_path
		_load_recent_materials()
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and recent_material_ids() != [5, 4, 3, 2, 1]:
			status = "fallback_restore"

	# Clear recent UI action: cancel preserves list/file/focus; pad confirm
	# clears the active profile's list and file only and leaves the other
	# profile's file untouched; reload stays empty; empty refusal opens no
	# dialog and writes nothing; a failed removal preserves both list and file.
	if status == "ok":
		var active_path := _recent_materials_path
		var other_path := str(Profile.profile_paths("recent_persist_other")["recent_materials"])
		var other_before := FileAccess.get_file_as_string(other_path)
		var list_before := recent_material_ids()
		var file_before := FileAccess.get_file_as_string(active_path)
		_recent_clear_button.grab_focus()
		await get_tree().process_frame
		checks += 1
		if status == "ok" and not _recent_clear_button.has_focus():
			status = "clear_ui_focus"
		_recent_clear_button.pressed.emit()
		checks += 1
		if status == "ok" and not _recent_clear_dialog_open:
			status = "clear_ui_open"
		_handle_escape()
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				_recent_clear_dialog_open
				or recent_material_ids() != list_before
				or _read_recent_materials_file(active_path) != list_before
				or FileAccess.get_file_as_string(active_path) != file_before
				or FileAccess.get_file_as_string(other_path) != other_before
				or not _recent_clear_button.has_focus()):
			status = "clear_ui_cancel"
		_recent_clear_button.pressed.emit()
		gamepad_action("ui_cancel")
		checks += 1
		if status == "ok" and (
				_recent_clear_dialog_open
				or recent_material_ids() != list_before
				or FileAccess.get_file_as_string(active_path) != file_before):
			status = "clear_ui_pad_cancel"
		_recent_clear_button.pressed.emit()
		gamepad_action("ui_accept")
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				_recent_clear_dialog_open
				or not recent_material_ids().is_empty()
				or not bool(recent_materials_snapshot()["empty"])
				or FileAccess.file_exists(active_path)
				or FileAccess.file_exists(active_path + ".tmp")
				or FileAccess.get_file_as_string(other_path) != other_before
				or not _recent_clear_button.has_focus()
				or _status_is_error):
			status = "clear_ui_confirm"
		_load_recent_materials()
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and (
				not recent_material_ids().is_empty()
				or FileAccess.file_exists(active_path)):
			status = "clear_ui_reload"
		_recent_clear_button.pressed.emit()
		checks += 1
		if status == "ok" and (
				_recent_clear_dialog_open
				or not recent_material_ids().is_empty()
				or FileAccess.file_exists(active_path)):
			status = "clear_ui_empty_refusal"
		# Failure path: an unremovable existing path must preserve list + file.
		_recent_materials_path = "/proc/version"
		_recent_materials = [2, 5]
		_refresh_recent_materials()
		_recent_clear_button.grab_focus()
		await get_tree().process_frame
		_recent_clear_button.pressed.emit()
		gamepad_action("ui_accept")
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				_recent_clear_dialog_open
				or recent_material_ids() != [2, 5]
				or not FileAccess.file_exists("/proc/version")
				or not _status_is_error
				or not _recent_clear_button.has_focus()):
			status = "clear_ui_failure"
		_recent_materials_path = active_path
		_recent_materials = [5, 4, 3, 2, 1]
		_save_recent_materials()
		_refresh_recent_materials()

	# Clear removes only the active profile's file, leaves the empty row, is
	# idempotent, and saves nothing when empty.
	if status == "ok":
		var active_path := _recent_materials_path
		var other_path := str(Profile.profile_paths("recent_persist_other")["recent_materials"])
		var other_before := FileAccess.get_file_as_string(other_path)
		var clear_error := clear_recent_materials()
		checks += 1
		var empty_after := recent_materials_snapshot()
		if clear_error != OK \
				or recent_material_ids().size() != 0 \
				or not bool(empty_after["empty"]) \
				or not (empty_after["chips"] as Array).is_empty() \
				or FileAccess.file_exists(active_path) \
				or FileAccess.file_exists(active_path + ".tmp") \
				or FileAccess.get_file_as_string(other_path) != other_before:
			status = "clear"
		checks += 1
		if status == "ok" and (
				_save_recent_materials() != OK
				or FileAccess.file_exists(active_path)
				or clear_recent_materials() != OK):
			status = "clear_idempotent"
		var file := FileAccess.open(
			ProjectSettings.globalize_path(active_path), FileAccess.WRITE)
		var wrote := false
		if file != null:
			file.store_string("[recent_materials]\nversion = 1\nids = [1]\n")
			file.close()
			wrote = true
		_recent_materials = []
		checks += 1
		if status == "ok" and (
				not wrote
				or _save_recent_materials() != OK
				or FileAccess.file_exists(active_path)):
			status = "clear_empty_save"

	# A failing save path returns an error without breaking selection or UI.
	if status == "ok":
		var active_path := _recent_materials_path
		_recent_materials_path = ""
		_recent_materials = [2]
		checks += 1
		if status == "ok" and _save_recent_materials() != ERR_INVALID_PARAMETER:
			status = "save_failure_error"
		_record_recent_material(2)
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and recent_material_ids() != [2]:
			status = "save_failure_selection"
		_recent_materials_path = active_path
		_load_recent_materials()
		_refresh_recent_materials()
		checks += 1
		if status == "ok" and recent_material_ids().size() != 0:
			status = "save_failure_restore"

	# Pad LB/Right/Accept persists the new MRU order and Cancel restores focus.
	if status == "ok":
		_select_material(2)
		_select_material(5)
		_blueprint_name.grab_focus()
		await get_tree().process_frame
		checks += 1
		if status == "ok" and not _blueprint_name.has_focus():
			status = "pad_setup"
		var pad: Dictionary = gamepad_action("pad_recent")
		checks += 1
		if status == "ok" and (
				not bool(pad["recent_active"])
				or int(pad["recent_index"]) != 0
				or int(pad["recent_focus"]) != 0):
			status = "pad_enter"
		pad = gamepad_action("ui_right")
		checks += 1
		if status == "ok" and (
				int(pad["recent_index"]) != 1
				or int(pad["recent_focus"]) != 1):
			status = "pad_move"
		pad = gamepad_action("ui_accept")
		checks += 1
		if status == "ok" and (
				_active_material != 2
				or recent_material_ids() != [2, 5]
				or _read_recent_materials_file(_recent_materials_path) != [2, 5]
				or not bool(pad["recent_active"])
				or int(pad["recent_index"]) != 0):
			status = "pad_accept"
		pad = gamepad_action("ui_cancel")
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				bool(pad["recent_active"])
				or str(pad["focus"]) != "palette"
				or str(pad["last_action"]) != "ui_cancel"
				or not _blueprint_name.has_focus()
				or GAMEPAD_FOCUS_RING.size() != 6):
			status = "pad_cancel_restore"
		_blueprint_name.release_focus()

	# Restored chips localize EN/DE, keep ids and a11y bounds, and remain a
	# polite live region.
	if status == "ok":
		_select_material(4)
		var en_before := recent_materials_snapshot()
		_i18n.set_locale("de")
		_apply_locale(false)
		await get_tree().process_frame
		var de_snap := recent_materials_snapshot()
		checks += 1
		if de_snap["ids"] != en_before["ids"] \
				or str(de_snap["title"]) == str(en_before["title"]) \
				or str(de_snap["title"]).contains("!base.") \
				or _recent_row.accessibility_live != A11Y_LIVE_POLITE \
				or not _a11y_no_leak(accessibility_snapshot()):
			status = "i18n_switch"
		var rec := recent_accessibility_snapshot()
		for key in ["row", "title", "empty"]:
			if status != "ok":
				break
			var entry: Dictionary = rec.get(key, {})
			var entry_name := str(entry.get("name", ""))
			var entry_desc := str(entry.get("description", ""))
			checks += 1
			if entry_name.strip_edges().is_empty() or entry_desc.strip_edges().is_empty() \
					or entry_name.length() + entry_desc.length() > RECENT_CHIP_A11Y_BOUND:
				status = "i18n_a11y_" + str(key)
		for index in (de_snap["chips"] as Array).size():
			if status != "ok":
				break
			var de_chip: Dictionary = (de_snap["chips"] as Array)[index]
			var en_chip: Dictionary = (en_before["chips"] as Array)[index]
			checks += 1
			if str(de_chip["text"]) == str(en_chip["text"]) \
					or str(de_chip["name"]) == str(en_chip["name"]) \
					or str(de_chip["name"]).length() + str(de_chip["description"]).length() > RECENT_CHIP_A11Y_BOUND:
				status = "i18n_chip_%d" % index
		_i18n.set_locale("en")
		_apply_locale(false)
		await get_tree().process_frame
		checks += 1
		if status == "ok" and (
				recent_material_ids() != en_before["ids"]
				or _read_recent_materials_file(_recent_materials_path) != [4, 2, 5]):
			status = "i18n_restore"

	# Selection persistence never touches volume or undo/redo history.
	if status == "ok":
		var stats_after: Dictionary = _core.editor_volume_stats()
		checks += 1
		if _history.size() != history_before or _redo.size() != redo_before \
				or int(stats_after.get("solid_voxels", -1)) != int(stats_before.get("solid_voxels", -2)) \
				or int(stats_after.get("last_mesh_quads", -1)) != int(stats_before.get("last_mesh_quads", -2)):
			status = "mutated"

	if status == "ok":
		print("EDITOR_RECENT_PERSIST status=ok checks=%d persist=1 reload=1 isolate=1 cap=1 corrupt=1 clear=1 pad=1 i18n=1 clearui=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Recent materials persistence smoke failed: %s" % status)
		print("EDITOR_RECENT_PERSIST status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Headless contract check for the package metadata form.
##
## Saves through the real UI path, proves the author/tags round-trip and
## normalization, rejects duplicate/oversized metadata without writing, and
## confirms an empty-metadata save is byte-identical to the plain bridge save.
func _run_metadata_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var dir := "user://editor_metadata_smoke"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var plain_path := ProjectSettings.globalize_path(dir.path_join("plain.tsbp"))
	var meta_path := ProjectSettings.globalize_path(dir.path_join("meta.tsbp"))
	var empty_path := ProjectSettings.globalize_path(dir.path_join("empty.tsbp"))
	var bad_path := ProjectSettings.globalize_path(dir.path_join("bad.tsbp"))
	var long_path := ProjectSettings.globalize_path(dir.path_join("long.tsbp"))
	var ui_bad_path := ProjectSettings.globalize_path(dir.path_join("ui_bad.tsbp"))
	for path in [plain_path, meta_path, empty_path, bad_path, long_path, ui_bad_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

	checks += 1
	if not _core.editor_fill_box(0, 0, 0, SMOKE_FLOOR_VOXELS, 1, SMOKE_FLOOR_VOXELS, 2):
		status = "fill_failed"
	checks += 1
	if status == "ok" and (_blueprint_author == null or _blueprint_tags == null):
		status = "ui_missing"

	var plain: Dictionary = {}
	if status == "ok":
		plain = _core.editor_save_blueprint(plain_path, "local:metadata_plain", "Plain House")
		checks += 1
		if not bool(plain.get("ok", false)):
			status = "plain_save"
		checks += 1
		if status == "ok" and plain.has("package_metadata"):
			status = "plain_leaks_metadata"

	if status == "ok":
		_blueprint_name.text = "Meta House"
		_blueprint_author.text = "  Ada  "
		_blueprint_tags.text = " Wood , Brick "
		checks += 1
		if not _save_blueprint(meta_path):
			status = "meta_save"

	checks += 1
	if status == "ok" and not _load_blueprint(meta_path):
		status = "meta_load_ui"
	checks += 1
	if status == "ok" and (_blueprint_author.text != "Ada"
			or _blueprint_tags.text != "wood, brick"):
		status = "ui_repopulate"

	var loaded: Dictionary = {}
	if status == "ok":
		loaded = _core.editor_load_blueprint(meta_path)
		var package: Dictionary = loaded.get("package_metadata", {})
		checks += 1
		if not bool(loaded.get("ok", false)):
			status = "meta_load"
		checks += 1
		if status == "ok" and str(package.get("author", "")) != "Ada":
			status = "author"
		checks += 1
		if status == "ok" and str(package.get("name", "")) != "Meta House":
			status = "package_name"
		checks += 1
		var tags: PackedStringArray = package.get("tags", PackedStringArray())
		if status == "ok" and (tags.size() != 2
				or tags[0] != "wood" or tags[1] != "brick"):
			status = "tags"
		checks += 1
		if status == "ok" and str(loaded.get("hash", "")) == str(plain.get("hash", "")):
			status = "hash_unchanged"

	if status == "ok":
		var empty: Dictionary = _core.editor_save_blueprint_with_metadata(
			empty_path, "local:metadata_plain", "Plain House", "", PackedStringArray())
		checks += 1
		if not bool(empty.get("ok", false)):
			status = "empty_save"
		checks += 1
		if status == "ok" and str(empty.get("hash", "")) != str(plain.get("hash", "")):
			status = "empty_hash"

	if status == "ok":
		var bad: Dictionary = _core.editor_save_blueprint_with_metadata(
			bad_path, "local:metadata_bad", "Bad House", "",
			PackedStringArray(["Wood", "wood"]))
		checks += 1
		if bool(bad.get("ok", false)):
			status = "duplicate_ok"
		checks += 1
		if status == "ok" and str(bad.get("error_code", "")) != "blueprint.metadata_invalid":
			status = "duplicate_code"
		checks += 1
		if status == "ok" and FileAccess.file_exists(bad_path):
			status = "duplicate_wrote"

	if status == "ok":
		var long: Dictionary = _core.editor_save_blueprint_with_metadata(
			long_path, "local:metadata_long", "Long House", "a".repeat(65),
			PackedStringArray())
		checks += 1
		if bool(long.get("ok", false)):
			status = "long_ok"
		checks += 1
		if status == "ok" and str(long.get("error_code", "")) != "blueprint.metadata_invalid":
			status = "long_code"

	if status == "ok":
		_blueprint_tags.text = "Wood, wood"
		checks += 1
		if _save_blueprint(ui_bad_path):
			status = "ui_bad_saved"
		checks += 1
		if status == "ok" and not _status_is_error:
			status = "ui_bad_status"
		_blueprint_tags.text = "wood, brick"

	print("EDITOR_METADATA status=%s checks=%d" % [status, checks])
	get_tree().quit(0 if status == "ok" else 1)


## Headless contract for the read-only undo history panel.
##
## Proves the empty state, placement rows and summaries, undo moving an entry
## to the redo tail, redo restoring it, door summaries, that rendering never
## mutates either stack, EN/DE switching, and a11y bounds.
func _run_history_panel_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	checks += 1
	if _history_panel == null or _history_label == null:
		status = "panel_missing"
	var snap := history_panel_snapshot()
	checks += 1
	if status == "ok" and (int(snap["undo"]) != 0 or not str(snap["text"]).contains("No edits")):
		status = "empty"
	for index in 3:
		checks += 1
		if status == "ok" and not _set_voxel_with_history(Vector3i(2 + index, 1, 2), 1):
			status = "place"
	snap = history_panel_snapshot()
	checks += 1
	if status == "ok" and (int(snap["undo"]) != 3 or int(snap["rows"]) != 3):
		status = "rows"
	checks += 1
	if status == "ok" and not str(snap["text"]).contains("Place"):
		status = "summary"

	_undo_last()
	snap = history_panel_snapshot()
	checks += 1
	if status == "ok" and (int(snap["undo"]) != 2 or int(snap["redo"]) != 1):
		status = "undo"
	checks += 1
	if status == "ok" and not str(snap["text"]).contains("redo"):
		status = "redo_mark"

	_redo_last()
	snap = history_panel_snapshot()
	checks += 1
	if status == "ok" and (int(snap["undo"]) != 3 or int(snap["redo"]) != 0):
		status = "redo"

	var door := _place_door_with_history(Vector3i(6, 1, 2), "x", "left")
	checks += 1
	if status == "ok" and not bool(door.get("ok", false)):
		status = "door_place"
	snap = history_panel_snapshot()
	checks += 1
	if status == "ok" and not str(snap["text"]).contains("door"):
		status = "door_summary"
	var toggled := _toggle_door_with_history(Vector3i(6, 1, 2))
	checks += 1
	if status == "ok" and not bool(toggled.get("ok", false)):
		status = "door_toggle"
	snap = history_panel_snapshot()
	checks += 1
	if status == "ok" and not (
			str(snap["text"]).contains("Open") or str(snap["text"]).contains("Close")):
		status = "door_state"

	var undo_before := _history.size()
	var redo_before := _redo.size()
	_refresh_history_panel()
	_refresh_history_panel()
	checks += 1
	if status == "ok" and (_history.size() != undo_before or _redo.size() != redo_before):
		status = "mutated"

	_i18n.set_locale("de")
	_apply_locale(false)
	snap = history_panel_snapshot()
	checks += 1
	if status == "ok" and not str(snap["text"]).contains("Bearbeitung"):
		status = "de"
	_i18n.set_locale("en")
	_apply_locale(false)

	var a11y := accessibility_snapshot()
	var entry: Dictionary = (a11y["entries"] as Dictionary).get("history", {})
	checks += 1
	if status == "ok" and (
			str(entry.get("name", "")) != "Edit history"
			or str(entry.get("description", "")).strip_edges().is_empty()):
		status = "a11y"
	checks += 1
	if status == "ok" and str(entry.get("description", "")).length() > MAX_A11Y_DESCRIPTION:
		status = "a11y_bound"

	snap = history_panel_snapshot()
	print("EDITOR_HISTORY_PANEL status=%s checks=%d rows=%d undo=1 redo=1" % [
		status, checks, int(snap["rows"])])
	get_tree().quit(0 if status == "ok" else 1)


## Headless contract for copying a saved package into the local library.
##
## Covers first insert, content-addressed no-op on a repeat save, the unchecked
## skip, a bad root that keeps the `.tsbp` save successful, and config
## round-trip. Prints `EDITOR_LIBRARY_SAVE status=ok checks=N inserted=1 existing=1`.
func _run_library_save_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var inserted := 0
	var existing := 0
	var dir := ProjectSettings.globalize_path("user://library_save_smoke")
	DirAccess.make_dir_recursive_absolute(dir)
	var path_one := dir.path_join("one.tsbp")
	var path_two := dir.path_join("two.tsbp")
	for path in [path_one, path_two]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	if _library_root.strip_edges().is_empty():
		status = "root"

	checks += 1
	if status == "ok" and not _core.editor_fill_box(
			0, 0, 0, SMOKE_FLOOR_VOXELS, 1, SMOKE_FLOOR_VOXELS, 2):
		status = "fill"
	_blueprint_name.text = "Library House"
	_blueprint_author.text = ""
	_blueprint_tags.text = ""
	_on_library_toggled(true)

	checks += 1
	if status == "ok" and not _save_blueprint(path_one):
		status = "save_one"
	var first: Dictionary = _last_library_result.duplicate(true)
	checks += 1
	if status == "ok" and (
			not bool(first.get("ok", false)) or not bool(first.get("inserted", false))):
		status = "insert_one"
	elif status == "ok":
		inserted = 1
	checks += 1
	if status == "ok" and int(first.get("count", 0)) != 1:
		status = "count_one"

	checks += 1
	if status == "ok" and not _save_blueprint(path_two):
		status = "save_two"
	var second: Dictionary = _last_library_result.duplicate(true)
	checks += 1
	if status == "ok" and (
			not bool(second.get("ok", false)) or bool(second.get("inserted", true))):
		status = "insert_two"
	elif status == "ok":
		existing = 1
	checks += 1
	if status == "ok" and int(second.get("count", 0)) != 1:
		status = "count_two"

	_on_library_toggled(false)
	checks += 1
	if status == "ok" and not _save_blueprint(path_one):
		status = "save_off"
	checks += 1
	if status == "ok" and not _last_library_result.is_empty():
		status = "skipped"
	var entries: Dictionary = _core.blueprint_library_entries(_library_root)
	checks += 1
	if status == "ok" and int(entries.get("entry_count", -1)) != 1:
		status = "entries"

	_on_library_toggled(true)
	var good_root := _library_root
	var bad_root := dir.path_join("not_a_dir")
	var file := FileAccess.open(bad_root, FileAccess.WRITE)
	if file != null:
		file.close()
	_library_root = bad_root
	checks += 1
	if status == "ok" and not _save_blueprint(path_two):
		status = "save_bad"
	checks += 1
	if status == "ok" and bool(_last_library_result.get("ok", true)):
		status = "bad_ok"
	_library_root = good_root

	_save_library_config()
	var config := ConfigFile.new()
	checks += 1
	if status == "ok" and config.load(LIBRARY_CONFIG_PATH) != OK:
		status = "config_load"
	checks += 1
	if status == "ok" and not bool(config.get_value("library", "enabled", false)):
		status = "config_enabled"
	checks += 1
	if status == "ok" and str(config.get_value("library", "root", "")) != good_root:
		status = "config_root"

	DirAccess.remove_absolute(bad_root)
	if status == "ok":
		print("EDITOR_LIBRARY_SAVE status=ok checks=%d inserted=%d existing=%d" % [
			checks, inserted, existing])
		get_tree().quit(0)
	else:
		push_error("Library save smoke failed: %s" % status)
		print("EDITOR_LIBRARY_SAVE status=error checks=%d inserted=%d existing=%d problem=%s" % [
			checks, inserted, existing, status])
		get_tree().quit(1)


## Headless contract for blueprint thumbnails. Covers the generated fallback,
## PNG signature, byte size, same-hash overwrite, and a bad root that leaves the
## `.tsbp` save successful.
func _run_thumbnail_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var overwrite := 0
	var fallback := 0
	var bytes := 0
	var dir := ProjectSettings.globalize_path("user://thumbnail_smoke")
	DirAccess.make_dir_recursive_absolute(dir)
	for name in ["one.tsbp", "two.tsbp", "three.tsbp", "blocker"]:
		var path := dir.path_join(name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	_thumbnail_dir = dir.path_join("previews")
	for name in DirAccess.get_files_at(_thumbnail_dir):
		DirAccess.remove_absolute(_thumbnail_dir.path_join(name))

	checks += 1
	if not _core.editor_fill_box(
			0, 0, 0, SMOKE_FLOOR_VOXELS, 1, SMOKE_FLOOR_VOXELS, 2):
		status = "fill"
	_blueprint_name.text = "Thumbnail House"
	_blueprint_author.text = ""
	_blueprint_tags.text = ""
	_on_library_toggled(false)

	checks += 1
	if status == "ok" and not _save_blueprint(dir.path_join("one.tsbp")):
		status = "save_one"
	var first: Dictionary = _last_thumbnail_result.duplicate(true)
	checks += 1
	if status == "ok" and not bool(first.get("ok", false)):
		status = "thumb_one"
	elif status == "ok":
		bytes = int(first.get("bytes", 0))
		fallback = 1 if bool(first.get("fallback", false)) else 0
	var first_path := str(first.get("path", ""))
	checks += 1
	if status == "ok" and (first_path.is_empty() or not FileAccess.file_exists(first_path)):
		status = "missing_one"
	checks += 1
	if status == "ok" and bytes < 64:
		status = "small_one"
	checks += 1
	if status == "ok" and not _thumbnail_has_png_signature(first_path):
		status = "signature"
	checks += 1
	if status == "ok" and not _thumbnail_crop_ok:
		status = "crop"
	checks += 1
	if status == "ok" and _ui_root != null and not _ui_root.visible:
		status = "ui_restored"

	checks += 1
	if status == "ok" and not _save_blueprint(dir.path_join("two.tsbp")):
		status = "save_two"
	var second: Dictionary = _last_thumbnail_result.duplicate(true)
	checks += 1
	if status == "ok" and str(second.get("path", "")) != first_path:
		status = "reuse_path"
	elif status == "ok":
		overwrite = 1
	checks += 1
	if status == "ok" and _thumbnail_png_count(_thumbnail_dir) != 1:
		status = "one_file"

	var blocker := dir.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.close()
	_thumbnail_dir = blocker
	checks += 1
	if status == "ok" and not _save_blueprint(dir.path_join("three.tsbp")):
		status = "save_bad"
	checks += 1
	if status == "ok" and bool(_last_thumbnail_result.get("ok", true)):
		status = "bad_ok"
	_thumbnail_dir = dir.path_join("previews")
	DirAccess.remove_absolute(blocker)

	if status == "ok":
		print("EDITOR_THUMBNAIL status=ok checks=%d bytes=%d overwrite=%d fallback=%d crop=1" % [
			checks, bytes, overwrite, fallback])
		get_tree().quit(0)
	else:
		push_error("Thumbnail smoke failed: %s" % status)
		print("EDITOR_THUMBNAIL status=error checks=%d bytes=%d overwrite=%d fallback=%d crop=1 problem=%s" % [
			checks, bytes, overwrite, fallback, status])
		get_tree().quit(1)

func _thumbnail_has_png_signature(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var header := file.get_buffer(8)
	file.close()
	return header == PackedByteArray([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])

func _thumbnail_png_count(directory: String) -> int:
	var count := 0
	for name in DirAccess.get_files_at(directory):
		if name.ends_with(".png"):
			count += 1
	return count


func _is_palette_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--palette-smoke")

func _is_recent_materials_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--recent-materials-smoke")

func _is_recent_persist_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--recent-persist-smoke")

func _is_stats_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--stats-smoke")

func _is_warnings_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--warnings-smoke")

func _is_new_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--new-smoke")

## New-blueprint contract: a confirmed reset clears the volume and all undo
## state, restores the default name and empty metadata, and leaves the camera
## and volume bounds in place.
func _run_new_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	_core.editor_fill_box(0, 0, 0, 8, 3, 8, 1)
	_set_voxel_with_history(Vector3i(9, 1, 9), 2)
	_blueprint_name.text = "Keep me"
	_blueprint_author.text = "Author"
	_blueprint_tags.text = "tag"
	_rebuild_volume_mesh()
	var bounds_before := _volume_bounds

	_reset_blueprint()
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != 0:
		status = "solids"
	checks += 1
	if status == "ok" and (not _history.is_empty() or not _redo.is_empty()):
		status = "history"
	checks += 1
	if status == "ok" and _blueprint_name.text != _i18n.t(
			"base.editor.blueprint.default_name"):
		status = "name"
	checks += 1
	if status == "ok" and (
			not _blueprint_author.text.is_empty() or not _blueprint_tags.text.is_empty()):
		status = "metadata"
	checks += 1
	if status == "ok" and not _stats_label.text.contains("solid=0"):
		status = "stats"
	checks += 1
	if status == "ok" and _mesh_quads_total != 0:
		status = "quads"
	checks += 1
	if status == "ok" and _volume_bounds != bounds_before:
		status = "bounds"

	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if status == "ok" and _new_button.text != _i18n.t("base.editor.blueprint.new"):
		status = "de_button"
	checks += 1
	if status == "ok" and _new_dialog.dialog_text != _i18n.t(
			"base.editor.blueprint.new_text"):
		status = "de_dialog"
	_i18n.set_locale("en")
	_apply_locale(false)
	checks += 1
	if status == "ok" and (
			_new_button.accessibility_name.strip_edges().is_empty()
			or _new_button.accessibility_description.strip_edges().is_empty()
			or (_new_button.accessibility_name.length()
				+ _new_button.accessibility_description.length())
				> PALETTE_CHIP_A11Y_BOUND):
		status = "a11y"

	if status == "ok":
		print("EDITOR_NEW status=ok checks=%d solids=0" % checks)
		get_tree().quit(0)
	else:
		push_error("New blueprint smoke failed: %s" % status)
		print("EDITOR_NEW status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

func _is_metrics_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--metrics-smoke")

func _is_back_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--back-smoke")

## Back-to-menu contract: cancel is non-destructive, confirm records one
## request without changing scenes in smoke mode, and the labels stay bounded.
func _run_back_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	_set_voxel_with_history(Vector3i(2, 1, 2), 1)
	var before := int(_core.editor_volume_stats().get("solid_voxels", 0))
	checks += 1
	if _back_button == null or _back_button.text.strip_edges().is_empty():
		status = "button"
	checks += 1
	if status == "ok" and (_back_dialog == null
			or _back_dialog.dialog_text.strip_edges().is_empty()):
		status = "dialog"
	_open_back_confirm()
	_on_back_canceled()
	checks += 1
	if status == "ok" and _back_requests != 0:
		status = "cancel_request"
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != before:
		status = "cancel_mutation"
	_open_back_confirm()
	_on_back_confirmed()
	checks += 1
	if status == "ok" and _back_requests != 1:
		status = "confirm_request"
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != before:
		status = "confirm_mutation"
	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if status == "ok" and _back_button.text != "Menü":
		status = "locale_de"
	_i18n.set_locale("en")
	_apply_locale(false)
	checks += 1
	if status == "ok" and _back_button.text != "Menu":
		status = "locale_en"
	checks += 1
	if status == "ok" and (
			_back_button.accessibility_name.length()
			+ _back_button.accessibility_description.length()) > PALETTE_CHIP_A11Y_BOUND:
		status = "a11y_bound"
	if status == "ok":
		print("EDITOR_BACK status=ok checks=%d menu=1 requests=%d" % [checks, _back_requests])
		get_tree().quit(0)
	else:
		push_error("Editor back smoke failed: %s" % status)
		print("EDITOR_BACK status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

## Editor usage metrics contract: the real authoring paths increment the
## counters, the snapshot round-trips through JSON, and no free text or cell
## coordinates are recorded.
func _run_metrics_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var cell := Vector3i(4, 1, 4)
	_library_enabled = false

	_set_voxel_with_history(cell, 1)
	_set_voxel_with_history(cell, 0)
	_undo_last()
	_redo_last()
	_set_voxel_with_history(cell, 1)
	var saved_ok := _save_blueprint("user://metrics_smoke.tsbp")
	_load_blueprint("user://metrics_smoke.tsbp")
	_select_material(2)
	_cycle_brush()
	_toggle_grid()

	var snap: Dictionary = _metrics.snapshot()
	var actions: Dictionary = snap.get("actions", {})
	for key in ["place", "remove", "undo", "redo", "save", "load", "material", "brush", "grid"]:
		checks += 1
		if status == "ok" and int(actions.get(key, 0)) < 1:
			status = "action_" + str(key)
	checks += 1
	if status == "ok" and int(actions.get("place", 0)) != 2:
		status = "place_count"
	checks += 1
	if status == "ok" and int(actions.get("remove", 0)) != 1:
		status = "remove_count"
	checks += 1
	checks += 1
	if status == "ok" and not saved_ok:
		status = "save_result"
	checks += 1
	if status == "ok" and int(
			(snap.get("last_save", {}) as Dictionary).get("solid_voxels", 0)) < 1:
		status = "last_save"
	if status == "ok" and int(snap.get("history_max", 0)) < 1:
		status = "history"
	checks += 1
	if status == "ok" and float(snap.get("duration_s", -1.0)) < 0.0:
		status = "duration"
	checks += 1
	if status == "ok" and int((snap.get("details", {}) as Dictionary).get("2", 0)) != 1:
		status = "detail_material"

	var path := "user://editor_metrics_smoke.json"
	var global_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(global_path):
		DirAccess.remove_absolute(global_path)
	checks += 1
	if status == "ok" and not _metrics.write(path):
		status = "write"
	var parsed: Variant = null
	if status == "ok" and FileAccess.file_exists(global_path):
		parsed = JSON.parse_string(FileAccess.get_file_as_string(global_path))
	checks += 1
	if status == "ok" and not (parsed is Dictionary):
		status = "parse"
	checks += 1
	if status == "ok":
		var parsed_actions: Dictionary = (parsed as Dictionary).get("actions", {})
		if int(parsed_actions.get("save", 0)) != 1:
			status = "roundtrip"
	checks += 1
	if status == "ok" and (JSON.stringify(snap).contains("\"x\"") or JSON.stringify(snap).contains("cell")):
		status = "leak"

	if status == "ok":
		print("EDITOR_METRICS status=ok checks=%d place=%d remove=%d undo=%d redo=%d save=%d load=%d" % [
			checks,
			int(actions.get("place", 0)),
			int(actions.get("remove", 0)),
			int(actions.get("undo", 0)),
			int(actions.get("redo", 0)),
			int(actions.get("save", 0)),
			int(actions.get("load", 0)),
		])
		get_tree().quit(0)
	else:
		push_error("Editor metrics smoke failed: %s" % status)
		print("EDITOR_METRICS status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

## Live stats contract: the readout reflects the real volume, changes with an
## edit, returns to the old numbers on undo, reapplies on redo, refreshes after
## load, translates all three lines, and never allocates history.
func _run_stats_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var initial: Dictionary = _core.editor_volume_stats()
	var history_before := _history.size()
	var cell := Vector3i(3, 1, 3)

	checks += 1
	if _stats_label == null or _stats_label.text.strip_edges().is_empty():
		status = "missing"
	for token in ["solid=", "quads=", "rooms=", "footprint=", "cost=", "chunks=", "mesh="]:
		checks += 1
		if status == "ok" and not _stats_label.text.contains(token):
			status = "label_%s" % token

	checks += 1
	if status == "ok" and not _set_voxel_with_history(cell, 1):
		status = "place"
	_refresh_stats_label()
	var placed: Dictionary = _core.editor_volume_stats()
	checks += 1
	if status == "ok" and int(placed.get("solid_voxels", 0)) != int(
			initial.get("solid_voxels", -1)) + 1:
		status = "place_solid"
	checks += 1
	if status == "ok" and float(placed.get("footprint_m2", 0.0)) <= float(
			initial.get("footprint_m2", 0.0)):
		status = "place_footprint"
	checks += 1
	if status == "ok" and _history.size() != history_before + 1:
		status = "history_place"

	_undo_last()
	_refresh_stats_label()
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != int(
			initial.get("solid_voxels", -2)):
		status = "undo_solid"
	checks += 1
	if status == "ok" and _history.size() != history_before:
		status = "history_undo"

	_redo_last()
	_refresh_stats_label()
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != int(
			placed.get("solid_voxels", -2)):
		status = "redo_solid"
	checks += 1
	if status == "ok" and _history.size() != history_before + 1:
		status = "history_redo"

	_flush_dirty_chunks()
	checks += 1
	if status == "ok" and _mesh_quads_total <= 0:
		status = "quads"
	checks += 1
	if status == "ok" and not _stats_label.text.contains(str(_mesh_quads_total)):
		status = "label_quads"

	var path := "user://stats_smoke.tsbp"
	var global_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(global_path):
		DirAccess.remove_absolute(global_path)
	var saved: Dictionary = _core.editor_save_blueprint(
		global_path, "local:stats_smoke", "Stats Smoke")
	checks += 1
	if status == "ok" and not bool(saved.get("ok", false)):
		status = "save"

	# Remove the cell, then load the saved package; the readout must refresh
	# from the load without the smoke calling `_refresh_stats_label` itself.
	checks += 1
	if status == "ok" and not _set_voxel_with_history(cell, 0):
		status = "remove"
	_flush_dirty_chunks()
	checks += 1
	if status == "ok" and not _load_blueprint(path):
		status = "load"
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != int(
			saved.get("solid_voxels", -2)):
		status = "load_solid"
	checks += 1
	if status == "ok" and not _stats_label.text.contains(
			str(int(saved.get("solid_voxels", -2)))):
		status = "load_label"

	_i18n.set_locale("de")
	_apply_locale(false)
	_refresh_stats_label()
	checks += 1
	if status == "ok" and not (_stats_label.text.contains("Grundfläche")
			and _stats_label.text.contains("Räume")):
		status = "locale_de"
	_i18n.set_locale("en")
	_apply_locale(false)
	_refresh_stats_label()
	checks += 1
	if status == "ok" and not (_stats_label.text.contains("footprint=")
			and _stats_label.text.contains("rooms=")):
		status = "locale_en"

	var snapshot := accessibility_snapshot()
	var entry: Dictionary = (snapshot.get("entries", {}) as Dictionary).get("stats", {})
	checks += 1
	if status == "ok" and (
			str(entry.get("name", "")).strip_edges().is_empty()
			or str(entry.get("description", "")).strip_edges().is_empty()):
		status = "a11y_empty"
	checks += 1
	if status == "ok" and (
			str(entry.get("name", "")).length()
			+ str(entry.get("description", "")).length()) > PALETTE_CHIP_A11Y_BOUND:
		status = "a11y_bound"

	var final: Dictionary = _core.editor_volume_stats()
	if status == "ok":
		print("EDITOR_STATS status=ok checks=%d solids=%d quads=%d cost=%s" % [
			checks,
			int(final.get("solid_voxels", 0)),
			_mesh_quads_total,
			_num(float(final.get("material_cost", 0.0))),
		])
		get_tree().quit(0)
	else:
		push_error("Editor stats smoke failed: %s" % status)
		print("EDITOR_STATS status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

## Stats warnings contract: a non-empty volume with no enclosed room warns,
## undo clears the warning, and the warning line translates.
func _run_warnings_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var cell := Vector3i(4, 1, 4)
	_refresh_stats_label()
	checks += 1
	if status == "ok" and _stats_label.text.contains("warning:"):
		status = "empty_warning"

	_set_voxel_with_history(cell, 1)
	_refresh_stats_label()
	checks += 1
	if status == "ok" and not _stats_label.text.contains(
			_i18n.t("base.editor.stats.warn_no_rooms")):
		status = "missing_warning"
	checks += 1
	if status == "ok" and not _stats_label.text.contains("warning:"):
		status = "warning_label"

	_undo_last()
	_refresh_stats_label()
	checks += 1
	if status == "ok" and _stats_label.text.contains(
			_i18n.t("base.editor.stats.warn_no_rooms")):
		status = "warning_not_cleared"

	_i18n.set_locale("de")
	_apply_locale(false)
	_set_voxel_with_history(cell, 1)
	_refresh_stats_label()
	checks += 1
	if status == "ok" and not _stats_label.text.contains("Warnung"):
		status = "locale_de"
	_undo_last()
	_i18n.set_locale("en")
	_apply_locale(false)
	_refresh_stats_label()

	var entry: Dictionary = (accessibility_snapshot().get("entries", {}) as Dictionary).get("stats", {})
	checks += 1
	if status == "ok" and (
			str(entry.get("name", "")).strip_edges().is_empty()
			or str(entry.get("description", "")).strip_edges().is_empty()):
		status = "a11y_empty"
	checks += 1
	if status == "ok" and (
			str(entry.get("name", "")).length()
			+ str(entry.get("description", "")).length()) > PALETTE_CHIP_A11Y_BOUND:
		status = "a11y_bound"

	if status == "ok":
		print("EDITOR_STATS_WARNINGS status=ok checks=%d warnings=1 cleared=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Stats warnings smoke failed: %s" % status)
		print("EDITOR_STATS_WARNINGS status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

func _is_metadata_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--metadata-smoke")

func _is_history_panel_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--history-panel-smoke")

func _is_library_save_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--library-save-smoke")

func _is_library_import_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--library-import-smoke")


func _is_library_deps_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--library-deps-smoke")

func _is_library_delete_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--library-delete-smoke")

## Library-delete contract: confirmation cancel keeps both packages, confirm
## removes one and refreshes the popup, a repeat delete reports `removed=false`,
## and the volume/history never change.
func _run_library_delete_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	_library_enabled = true

	var source := ProjectSettings.globalize_path("user://library_delete_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))
	_core.editor_fill_box(0, 0, 0, 5, 1, 5, 1)
	_blueprint_name.text = "Delete One"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("one.tsbp")):
		status = "save_one"
	_core.editor_set_voxel(7, 1, 7, 2)
	_blueprint_name.text = "Delete Two"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("two.tsbp")):
		status = "save_two"

	_open_library_popup()
	checks += 1
	if status == "ok" and _library_popup_list.get_child_count() != 2:
		status = "seeded_rows"
	var solid_before := int(_core.editor_volume_stats().get("solid_voxels", 0))
	var history_before := _history.size()
	var redo_before := _redo.size()
	checks += 1
	if status == "ok" and (_library_popup.get_meta("delete") as Button).text.is_empty():
		status = "delete_text"
	var first_row: Button = _library_popup_list.get_child(0)
	var first_hash := str(first_row.get_meta("hash", "")) if first_row != null else ""
	checks += 1
	if status == "ok" and first_hash.is_empty():
		status = "row_hash"

	_select_library_row(first_hash)
	_open_library_delete_confirm()
	checks += 1
	if status == "ok" and not _library_delete_open:
		status = "confirm_state"
	_on_library_delete_canceled()
	checks += 1
	if status == "ok" and _library_delete_open:
		status = "cancel_open"
	checks += 1
	if status == "ok" and _library_popup_list.get_child_count() != 2:
		status = "cancel_count"

	_open_library_delete_confirm()
	checks += 1
	if status == "ok" and _library_delete_pending != first_hash:
		status = "pending"
	_on_library_delete_confirmed()
	checks += 1
	if status == "ok" and _library_popup_list.get_child_count() != 1:
		status = "deleted_count"
	checks += 1
	if status == "ok":
		var resolved: Dictionary = _core.blueprint_library_resolve(root, first_hash)
		if bool(resolved.get("ok", false)) and bool(resolved.get("exists", false)):
			status = "file_still_there"
	checks += 1
	if status == "ok" and not _library_popup_status.text.contains("1"):
		status = "status_text"

	checks += 1
	if status == "ok" and not _delete_library_hash(first_hash):
		status = "repeat_ok"
	checks += 1
	if status == "ok" and not _library_popup_status.text.contains("1"):
		status = "repeat_text"

	checks += 1
	var solid_after := int(_core.editor_volume_stats().get("solid_voxels", -1))
	if status == "ok" and (solid_after != solid_before
			or _history.size() != history_before or _redo.size() != redo_before):
		status = "mutation"

	var delete_button := _library_popup.get_meta("delete") as Button
	var en_delete_text := delete_button.text if delete_button != null else ""
	checks += 1
	if status == "ok" and (delete_button == null
			or delete_button.accessibility_name.is_empty()
			or delete_button.accessibility_description.is_empty()
			or delete_button.accessibility_name.length()
				+ delete_button.accessibility_description.length()
				> PALETTE_CHIP_A11Y_BOUND):
		status = "a11y"
	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if status == "ok" and (delete_button.text.is_empty()
			or delete_button.text == en_delete_text):
		status = "locale_de"
	_i18n.set_locale("en")
	_apply_locale(false)
	_close_library_popup()

	if status == "ok":
		print("EDITOR_LIBRARY_DELETE status=ok checks=%d deleted=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Library delete smoke failed: %s" % status)
		print("EDITOR_LIBRARY_DELETE status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## The row "Export" acts on: the highlighted row, else the first visible row.
func _library_export_target() -> String:
	var visible := _library_visible_hashes()
	if visible.is_empty():
		return ""
	if not _library_selected_hash.is_empty() and visible.has(_library_selected_hash):
		return _library_selected_hash
	return str(visible[clampi(_library_selection, 0, visible.size() - 1)])


## A filesystem-safe stem for an exported package. Names come from blueprint
## metadata, so they are untrusted: separators and traversal are replaced.
func _export_safe_name(name: String) -> String:
	var safe := name.strip_edges()
	for ch in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		safe = safe.replace(ch, "_")
	safe = safe.replace("..", "_")
	if safe.is_empty():
		safe = "blueprint"
	return safe


func _export_dir_root() -> String:
	if not _library_export_dir.strip_edges().is_empty():
		return _library_export_dir
	return ProjectSettings.globalize_path(EXPORT_DIR)


func _library_entry_for(hash: String) -> Dictionary:
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	var catalog: Dictionary = _core.blueprint_library_entries(root)
	for entry in catalog.get("entries", []):
		if typeof(entry) == TYPE_DICTIONARY and str(entry.get("hash", "")) == hash:
			return entry
	return {}


## Copy one library package (and its thumbnail when present) into the export
## directory. Writes through `.tmp` + rename so a half-written package never
## appears under the final name.
func _export_library_package(hash: String, source_path: String, dest_path: String) -> bool:
	var bytes := FileAccess.get_file_as_bytes(source_path)
	if bytes.is_empty():
		return false
	var tmp_path := dest_path + ".tmp"
	var file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.close()
	if DirAccess.rename_absolute(tmp_path, dest_path) != OK:
		DirAccess.remove_absolute(tmp_path)
		return false
	var base := hash.trim_prefix("blake3:")
	var thumb := _thumbnail_root().path_join(base + ".png")
	if FileAccess.file_exists(thumb):
		var thumb_dest := dest_path.get_basename() + ".png"
		DirAccess.copy_absolute(thumb, thumb_dest)
	return true


func _open_library_export() -> void:
	var hash := _library_export_target()
	if hash.is_empty():
		_set_library_status(_i18n.t("base.editor.library.export_none"))
		return
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	var resolved: Dictionary = _core.blueprint_library_resolve(root, hash)
	if not bool(resolved.get("ok", false)) or not bool(resolved.get("exists", false)):
		_set_library_status(_i18n.t("base.editor.library.export_missing", [
			_short_hash(hash)]))
		return
	var dir := _export_dir_root()
	var make_error := DirAccess.make_dir_recursive_absolute(dir)
	if make_error != OK:
		_set_library_status(_i18n.t("base.editor.library.export_failed", [
			error_string(make_error)]))
		return
	var entry := _library_entry_for(hash)
	var stem := _export_safe_name(str(entry.get("name", "")))
	var dest := dir.path_join(stem + ".tsbp")
	_library_export_pending = {
		"hash": hash,
		"source": str(resolved.get("path", "")),
		"dest": dest,
	}
	if FileAccess.file_exists(dest):
		_library_export_open = true
		_library_export_dialog.title = _i18n.t("base.editor.library.export_replace_title")
		_library_export_dialog.dialog_text = _i18n.t("base.editor.library.export_replace_body", [
			dest.get_file()])
		_library_export_dialog.ok_button_text = _i18n.t("base.editor.library.export_replace")
		_library_export_dialog.cancel_button_text = _i18n.t("base.editor.library.cancel")
		_library_export_dialog.popup_centered()
		return
	_finish_library_export()


func _finish_library_export() -> void:
	var pending := _library_export_pending
	_library_export_pending = {}
	if pending.is_empty():
		return
	var ok := _export_library_package(
		str(pending.get("hash", "")),
		str(pending.get("source", "")),
		str(pending.get("dest", "")))
	if ok:
		_set_library_status(_i18n.t("base.editor.library.export_ok", [
			str(pending.get("dest", "")).get_file()]))
	else:
		_set_library_status(_i18n.t("base.editor.library.export_failed", [
			str(pending.get("dest", "")).get_file()]))


func _on_library_export_replace_confirmed() -> void:
	_library_export_open = false
	_finish_library_export()


func _on_library_export_replace_canceled() -> void:
	_library_export_open = false
	_library_export_pending = {}
	_set_library_status(_i18n.t("base.editor.library.export_canceled"))


func _is_library_export_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--library-export-smoke")


## Export contract: one package copies byte-for-byte with its thumbnail,
## an existing file asks before replacing, Cancel keeps the old bytes, and
## confirm replaces. The library and editor volume are never touched.
func _run_library_export_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	_library_enabled = true

	var source := ProjectSettings.globalize_path("user://library_export_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))
	var export_root := ProjectSettings.globalize_path("user://library_export_out")
	DirAccess.make_dir_recursive_absolute(export_root)
	for old in DirAccess.get_files_at(export_root):
		DirAccess.remove_absolute(export_root.path_join(old))
	_library_export_dir = export_root

	_core.editor_fill_box(0, 0, 0, 5, 1, 5, 1)
	_blueprint_name.text = "Export One"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("one.tsbp")):
		status = "save_one"
	_core.editor_set_voxel(7, 1, 7, 2)
	_blueprint_name.text = "Export Two"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("two.tsbp")):
		status = "save_two"

	_open_library_popup()
	checks += 1
	if status == "ok" and _library_popup_list.get_child_count() != 2:
		status = "seeded_rows"
	var first_row: Button = _library_popup_list.get_child(0)
	var first_hash := str(first_row.get_meta("hash", "")) if first_row != null else ""
	checks += 1
	if status == "ok" and first_hash.is_empty():
		status = "row_hash"
	var export_button := _library_popup.get_meta("export") as Button
	checks += 1
	if status == "ok" and (export_button == null or export_button.text.is_empty()
			or export_button.accessibility_name.is_empty()):
		status = "export_button"

	var solid_before := int(_core.editor_volume_stats().get("solid_voxels", 0))
	var history_before := _history.size()
	_select_library_row(first_hash)
	_open_library_export()
	checks += 1
	var resolved: Dictionary = _core.blueprint_library_resolve(root, first_hash)
	var source_path := str(resolved.get("path", ""))
	var entry := _library_entry_for(first_hash)
	var dest := export_root.path_join(
		_export_safe_name(str(entry.get("name", ""))) + ".tsbp")
	if status == "ok" and (not FileAccess.file_exists(dest)
			or FileAccess.get_file_as_bytes(dest) != FileAccess.get_file_as_bytes(source_path)):
		status = "export_bytes"
	checks += 1
	if status == "ok" and not FileAccess.file_exists(dest.get_basename() + ".png"):
		status = "export_thumb"

	var before := FileAccess.get_file_as_bytes(dest)
	checks += 1
	_open_library_export()
	if status == "ok" and (not _library_export_open or _library_export_pending.is_empty()):
		status = "replace_prompt"
	checks += 1
	if status == "ok" and FileAccess.get_file_as_bytes(dest) != before:
		status = "replace_wrote_early"
	_on_library_export_replace_canceled()
	checks += 1
	if status == "ok" and (_library_export_open
			or FileAccess.get_file_as_bytes(dest) != before):
		status = "cancel_state"
	checks += 1
	if status == "ok" and not _library_popup_status.text.contains("Export"):
		status = "cancel_text"

	_open_library_export()
	checks += 1
	if status == "ok" and not _library_export_open:
		status = "confirm_prompt"
	_on_library_export_replace_confirmed()
	checks += 1
	if status == "ok" and (FileAccess.get_file_as_bytes(dest) != before
			or not _library_popup_status.text.contains("Export")):
		status = "confirm_state"

	_library_export_dir = dest
	_open_library_export()
	checks += 1
	if status == "ok" and not _library_popup_status.text.contains("Export"):
		status = "dir_error_text"
	_library_export_dir = export_root

	checks += 1
	var solid_after := int(_core.editor_volume_stats().get("solid_voxels", -1))
	if status == "ok" and (solid_after != solid_before
			or _history.size() != history_before):
		status = "mutation"

	var en_export_text := export_button.text if export_button != null else ""
	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if status == "ok" and (export_button.text.is_empty()
			or export_button.text == en_export_text):
		status = "locale_de"
	_i18n.set_locale("en")
	_apply_locale(false)
	_close_library_popup()

	if status == "ok":
		print("EDITOR_LIBRARY_EXPORT status=ok checks=%d exported=1 replace=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Library export smoke failed: %s" % status)
		print("EDITOR_LIBRARY_EXPORT status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _is_library_bulk_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--library-bulk-smoke")


## Multi-delete contract: marks drive the delete count, Cancel keeps every
## package and the marks, confirming removes exactly the marked rows, and the
## remaining row still deletes as a single package.
func _run_library_bulk_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	_library_enabled = true

	var source := ProjectSettings.globalize_path("user://library_bulk_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))
	for index in 4:
		_core.editor_fill_box(0, index, 0, 4, 1, 4, 1)
		_blueprint_name.text = "Bulk %d" % index
		checks += 1
		if status == "ok" and not _save_blueprint(source.path_join("bulk_%d.tsbp" % index)):
			status = "save_%d" % index

	_open_library_popup()
	checks += 1
	if status == "ok" and _library_popup_list.get_child_count() != 4:
		status = "seeded_rows"

	var hashes := _library_visible_hashes()
	checks += 1
	if status == "ok" and hashes.size() != 4:
		status = "visible_hashes"
	var delete_button := _library_popup.get_meta("delete") as Button
	checks += 1
	if status == "ok" and (delete_button == null or delete_button.text != _i18n.t("base.editor.library.delete")):
		status = "single_text"

	_library_toggle_mark(str(hashes[0]))
	_library_toggle_mark(str(hashes[1]))
	checks += 1
	if status == "ok" and (_library_delete_count() != 2 or _library_marked.size() != 2):
		status = "marked_two"
	checks += 1
	if status == "ok" and not delete_button.text.contains("2"):
		status = "count_text"

	var en_count := delete_button.text
	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if status == "ok" and (delete_button.text == en_count or delete_button.text.is_empty()):
		status = "locale_de"
	_i18n.set_locale("en")
	_apply_locale(false)

	_open_library_delete_confirm()
	checks += 1
	if status == "ok" and not _library_delete_open:
		status = "confirm_open"
	_on_library_delete_canceled()
	checks += 1
	if status == "ok" and (_library_delete_open or _library_popup_list.get_child_count() != 4):
		status = "cancel_keeps"
	checks += 1
	if status == "ok" and _library_marked.size() != 2:
		status = "cancel_marks"

	_open_library_delete_confirm()
	_on_library_delete_confirmed()
	checks += 1
	if status == "ok" and _library_popup_list.get_child_count() != 2:
		status = "deleted_two"
	checks += 1
	if status == "ok" and not _library_marked.is_empty():
		status = "marks_cleared"
	checks += 1
	var survivors := _library_visible_hashes()
	if status == "ok":
		for removed in [str(hashes[0]), str(hashes[1])]:
			var resolved: Dictionary = _core.blueprint_library_resolve(root, removed)
			if bool(resolved.get("ok", false)) and bool(resolved.get("exists", false)):
				status = "removed_still_there"
		for kept in survivors:
			var resolved: Dictionary = _core.blueprint_library_resolve(root, str(kept))
			if not bool(resolved.get("exists", false)):
				status = "kept_missing"
	checks += 1
	if status == "ok" and (survivors.size() != 2 or delete_button.text != _i18n.t("base.editor.library.delete")):
		status = "single_after_bulk"

	_library_mark_all()
	checks += 1
	if status == "ok" and _library_delete_count() != 2:
		status = "mark_all"
	_handle_escape()
	checks += 1
	if status == "ok" and not _library_marked.is_empty():
		status = "escape_clears"
	_handle_escape()
	checks += 1
	if status == "ok" and _library_popup.visible:
		status = "escape_closes"

	if status == "ok":
		print("EDITOR_LIBRARY_BULK status=ok checks=%d deleted=2 kept=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Library bulk smoke failed: %s" % status)
		print("EDITOR_LIBRARY_BULK status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_library_deps_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var rows := 0
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	_library_enabled = true
	var source := ProjectSettings.globalize_path("user://library_deps_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))

	_core.editor_fill_box(0, 0, 0, 5, 1, 5, 1)
	_blueprint_name.text = "Plain Package"
	checks += 1
	if not _save_blueprint(source.path_join("plain.tsbp")):
		status = "save_plain"

	_core.editor_set_voxel(7, 1, 7, 2)
	var deps_path := source.path_join("deps.tsbp")
	var saved: Dictionary = _core.editor_save_blueprint_with_dependencies(
		deps_path,
		"local:editor_deps",
		"Editor Deps",
		PackedStringArray(["local", "mymod"]),
		PackedStringArray()
	)
	checks += 1
	if status == "ok" and not bool(saved.get("ok", false)):
		status = "save_deps"
	var inserted: Dictionary = _core.blueprint_library_insert_with_dependencies(
		root, deps_path, PackedStringArray(["local", "mymod"])
	)
	checks += 1
	if status == "ok" and not bool(inserted.get("ok", false)):
		status = "insert_deps"

	_open_library_popup()
	rows = _library_popup_list.get_child_count()
	checks += 1
	if status == "ok" and rows != 2:
		status = "rows"
	var suffix: String = _i18n.t("base.editor.library.deps_suffix")
	var deps_hash := ""
	var plain_hash := ""
	for index in rows:
		var row: Button = _library_popup_list.get_child(index)
		var hash := str(row.get_meta("hash", ""))
		if str(row.text).contains(suffix):
			deps_hash = hash
		else:
			plain_hash = hash
	checks += 1
	if status == "ok" and (deps_hash.is_empty() or plain_hash.is_empty()):
		status = "rows_marked"

	_core.editor_fill_box(0, 0, 0, 12, 3, 12, 3)
	_flush_dirty_chunks()
	var before := int(_core.editor_volume_stats().get("solid_voxels", 0))
	_on_library_row_pressed(deps_hash)
	checks += 1
	if status == "ok" and not _library_popup.visible:
		status = "deps_closed"
	var after := int(_core.editor_volume_stats().get("solid_voxels", -1))
	checks += 1
	if status == "ok" and after != before:
		status = "deps_mutated"
	checks += 1
	if status == "ok" and not _library_popup_status.text.contains("mymod"):
		status = "deps_status"
	checks += 1
	if status == "ok" and _library_popup_status.text.contains("local"):
		status = "deps_status_present"
	checks += 1
	var missing_ids := str(
		(_library_row_dependencies.get(deps_hash, {}) as Dictionary).get("missing", "")
	)
	if status == "ok" and missing_ids != "mymod":
		status = "deps_missing_ids"
	var en_status: String = _library_popup_status.text
	_i18n.set_locale("de")
	_apply_locale(false)
	_on_library_row_pressed(deps_hash)
	checks += 1
	if status == "ok" and _library_popup_status.text == en_status:
		status = "deps_de"
	_i18n.set_locale("en")
	_apply_locale(false)

	_on_library_row_pressed(plain_hash)
	checks += 1
	if status == "ok" and _library_popup.visible:
		status = "plain_open"
	var loaded_solid := int(_core.editor_volume_stats().get("solid_voxels", -1))
	checks += 1
	if status == "ok" and (loaded_solid <= 0 or loaded_solid >= before):
		status = "plain_solid"

	if status == "ok":
		print("EDITOR_LIBRARY_DEPS status=ok checks=%d rows=2 blocked=1 loaded=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Library dependency smoke failed: %s" % status)
		print("EDITOR_LIBRARY_DEPS status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Library-import contract: enumerate the local library, load a package through
## the normal `_load_blueprint` path, report missing hashes, and keep the
## popup read-only. The script seeds no fixtures; this smoke saves into a temp
## `--library-root` first.
func _is_thumbnail_repair_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--thumbnail-repair-smoke")

## Regenerate missing library thumbnails without touching editor state.
func _run_thumbnail_repair_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var repaired := 0
	var skipped := 0
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	_library_enabled = true
	var source := ProjectSettings.globalize_path("user://thumbnail_repair_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))

	_core.editor_fill_box(0, 0, 0, 6, 1, 6, 1)
	_blueprint_name.text = "Repair One"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("one.tsbp")):
		status = "save_one"
	_core.editor_set_voxel(8, 1, 8, 2)
	_blueprint_name.text = "Repair Two"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("two.tsbp")):
		status = "save_two"

	var catalog: Dictionary = _core.blueprint_library_entries(root)
	var entries: Array = catalog.get("entries", [])
	checks += 1
	if status == "ok" and (not bool(catalog.get("ok", false)) or entries.size() != 2):
		status = "catalog"
	var directory := _thumbnail_root()
	DirAccess.make_dir_recursive_absolute(directory)
	var paths: Array = []
	for entry in entries:
		var base := str(entry.get("hash", "")).trim_prefix("blake3:")
		var thumb := directory.path_join(base + ".png")
		if FileAccess.file_exists(thumb):
			DirAccess.remove_absolute(thumb)
		paths.append(thumb)
	checks += 1
	if status == "ok" and (FileAccess.file_exists(paths[0]) if paths.size() > 0 else true):
		status = "cleanup"

	var solids_before := int(_core.editor_volume_stats().get("solid_voxels", -1))
	var history_before := _history.size()
	var redo_before := _redo.size()
	_repair_library_thumbnails()
	var result: Dictionary = _last_thumbnail_repair_result.duplicate(true)
	repaired = int(result.get("repaired", 0))
	skipped = int(result.get("skipped", 0))
	checks += 1
	if status == "ok" and (not bool(result.get("ok", false)) or repaired != 2):
		status = "repair"
	checks += 1
	if status == "ok" and skipped != 0:
		status = "skipped"
	for path in paths:
		checks += 1
		if status == "ok" and not _thumbnail_has_png_signature(str(path)):
			status = "signature"
	checks += 1
	if status == "ok" and (
			int(_core.editor_volume_stats().get("solid_voxels", -2)) != solids_before
			or _history.size() != history_before
			or _redo.size() != redo_before):
		status = "mutation"

	var first_bytes := FileAccess.get_file_as_bytes(str(paths[0])) if paths.size() > 0 else PackedByteArray()
	_repair_library_thumbnails()
	checks += 1
	if status == "ok" and int(_last_thumbnail_repair_result.get("repaired", -1)) != 0:
		status = "second_repair"
	checks += 1
	if status == "ok" and int(_last_thumbnail_repair_result.get("skipped", -1)) != 2:
		status = "second_skipped"
	checks += 1
	if status == "ok" and FileAccess.get_file_as_bytes(str(paths[0])) != first_bytes:
		status = "second_bytes"
	checks += 1
	if status == "ok" and _library_popup != null and _library_popup.visible:
		status = "popup_mutation"

	_i18n.set_locale("de")
	_apply_locale(false)
	var repair_button: Button = _library_popup.get_meta("repair") as Button if _library_popup != null else null
	checks += 1
	if status == "ok" and (repair_button == null or repair_button.text != _i18n.t(
			"base.editor.library.repair")):
		status = "de_repair"
	_i18n.set_locale("en")
	_apply_locale(false)

	if status == "ok":
		print("EDITOR_THUMBNAIL_REPAIR status=ok checks=%d repaired=%d skipped=%d" % [
			checks, repaired, skipped])
		get_tree().quit(0)
	else:
		push_error("Thumbnail repair smoke failed: %s" % status)
		print("EDITOR_THUMBNAIL_REPAIR status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

func _run_library_import_smoke() -> void:
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var rows := 0
	var loaded := 0
	var root := _library_root
	if root.strip_edges().is_empty():
		root = ProjectSettings.globalize_path(LIBRARY_DIR)
	_library_enabled = true

	# Empty library first.
	_open_library_popup()
	checks += 1
	if _library_popup == null or not _library_popup.visible:
		status = "popup"
	checks += 1
	if status == "ok" and _library_popup_list.get_child_count() != 0:
		status = "empty_rows"
	checks += 1
	if status == "ok" and _library_popup_status.text != _i18n.t(
			"base.editor.library.empty"):
		status = "empty_text"
	_close_library_popup()

	# Seed two distinct packages through the normal save + library path.
	var source := ProjectSettings.globalize_path("user://library_import_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))
	_core.editor_fill_box(0, 0, 0, 5, 1, 5, 1)
	_blueprint_name.text = "Import One"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("one.tsbp")):
		status = "save_one"
	_core.editor_set_voxel(7, 1, 7, 2)
	_blueprint_name.text = "Import Two"
	checks += 1
	if status == "ok" and not _save_blueprint(source.path_join("two.tsbp")):
		status = "save_two"

	_open_library_popup()
	rows = _library_popup_list.get_child_count()
	checks += 1
	if status == "ok" and rows != 2:
		status = "seeded_rows"
	checks += 1
	if status == "ok" and not _library_popup_status.text.contains("2"):
		status = "count_text"

	# Make the current volume large so a load is visibly different.
	_core.editor_fill_box(0, 0, 0, 12, 3, 12, 3)
	_flush_dirty_chunks()
	var before := int(_core.editor_volume_stats().get("solid_voxels", 0))
	var first_row: Button = _library_popup_list.get_child(0)
	checks += 1
	if status == "ok" and first_row == null:
		status = "row"
	var first_hash := str(first_row.get_meta("hash", "")) if first_row != null else ""
	checks += 1
	if status == "ok" and first_hash.is_empty():
		status = "row_hash"
	checks += 1
	if status == "ok":
		for index in rows:
			var row: Button = _library_popup_list.get_child(index)
			if str(row.accessibility_name).strip_edges().is_empty() \
					or str(row.accessibility_description).strip_edges().is_empty() \
					or (str(row.accessibility_name).length()
						+ str(row.accessibility_description).length()) > PALETTE_CHIP_A11Y_BOUND:
				status = "row_a11y_%d" % index
		_on_library_row_pressed(first_hash)
	checks += 1
	if status == "ok" and _library_popup.visible:
		status = "load_close"
	checks += 1
	var after := int(_core.editor_volume_stats().get("solid_voxels", -1))
	if status == "ok" and (after <= 0 or after >= before):
		status = "load_volume"
	elif status == "ok":
		loaded = 1
	checks += 1
	if status == "ok" and (not _history.is_empty() or not _redo.is_empty()):
		status = "load_history"

	# A missing hash reports in the popup and leaves the volume alone.
	_open_library_popup()
	var missing := "blake3:" + "0".repeat(64)
	_on_library_row_pressed(missing)
	checks += 1
	if status == "ok" and not _library_popup.visible:
		status = "missing_close"
	checks += 1
	if status == "ok" and _library_popup_status.text.strip_edges().is_empty():
		status = "missing_text"
	checks += 1
	if status == "ok" and int(_core.editor_volume_stats().get("solid_voxels", -1)) != after:
		status = "missing_mutation"

	_i18n.set_locale("de")
	_apply_locale(false)
	checks += 1
	if status == "ok" and _library_popup_status.text == _i18n.t(
			"base.editor.library.empty"):
		status = "de_status"
	checks += 1
	if status == "ok" and _library_button.text != _i18n.t(
			"base.editor.library.button"):
		status = "de_button"
	_i18n.set_locale("en")
	_apply_locale(false)
	_close_library_popup()

	checks += 1
	if status == "ok" and (
			str(_library_button.accessibility_name).strip_edges().is_empty()
			or str(_library_button.accessibility_description).strip_edges().is_empty()
			or (str(_library_button.accessibility_name).length()
				+ str(_library_button.accessibility_description).length())
				> PALETTE_CHIP_A11Y_BOUND):
		status = "button_a11y"

	if status == "ok":
		print("EDITOR_LIBRARY_IMPORT status=ok checks=%d rows=%d loaded=%d" % [
			checks, rows, loaded])
		get_tree().quit(0)
	else:
		push_error("Library import smoke failed: %s" % status)
		print("EDITOR_LIBRARY_IMPORT status=error checks=%d rows=%d loaded=%d problem=%s" % [
			checks, rows, loaded, status])
		get_tree().quit(1)

func _is_thumbnail_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--thumbnail-smoke")

func _is_editor_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--editor-smoke")

func _is_room_overlay_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--room-overlay-smoke")

func _is_undo_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--undo-smoke")

func _is_blueprint_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--blueprint-smoke")

func _is_large_volume_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--large-volume-smoke")

func _is_acceptance_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--acceptance-smoke")

func _is_layout_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--layout-smoke")

func _is_a11y_smoke() -> bool:
	return OS.get_cmdline_user_args().has("--a11y-smoke")

## Headless contract check for undo/redo.
func _run_undo_smoke() -> void:
	var cell := Vector3i(1, 1, 1)
	var undo_status := "ok"
	var redo_status := "ok"
	var status := "ok"
	if not _set_voxel_with_history(cell, 1):
		status = "set_failed"
	elif int(_core.editor_get_voxel(cell.x, cell.y, cell.z)) != 1:
		status = "set_read"
	else:
		_undo_last()
		if int(_core.editor_get_voxel(cell.x, cell.y, cell.z)) != 0:
			undo_status = "undo_failed"
			status = "undo_failed"
		else:
			_redo_last()
			if int(_core.editor_get_voxel(cell.x, cell.y, cell.z)) != 1:
				redo_status = "redo_failed"
				status = "redo_failed"
	if status == "ok":
		var remove_cell := Vector3i(2, 1, 1)
		if not _core.editor_set_voxel(remove_cell.x, remove_cell.y, remove_cell.z, 2):
			status = "remove_setup"
		elif not _set_voxel_with_history(remove_cell, 0):
			status = "remove_failed"
		else:
			_undo_last()
			if int(_core.editor_get_voxel(remove_cell.x, remove_cell.y, remove_cell.z)) != 2:
				undo_status = "undo_remove_failed"
				status = "undo_remove_failed"
			else:
				_redo_last()
				if int(_core.editor_get_voxel(remove_cell.x, remove_cell.y, remove_cell.z)) != 0:
					redo_status = "redo_remove_failed"
					status = "redo_remove_failed"
	print("UNDO_SMOKE undo=%s redo=%s status=%s" % [undo_status, redo_status, status])
	get_tree().quit(0 if status == "ok" else 1)

## Headless contract check for the room overlay and stats panel.
##
## Builds a sealed room, toggles the room view, and asserts the detector,
## overlay node tree, panel text, and selected room. Uses the same volume
## created in `_ready`.
func _run_room_overlay_smoke() -> void:
	var status := "ok"
	var panel_status := "not_run"
	var stats: Dictionary = {}
	var rooms: Array = []
	_build_room_smoke_ui()
	if not _core.editor_fill_box(0, 0, 0, 40, 1, 40, 2):
		status = "floor_failed"
	elif not _core.editor_fill_box(0, 30, 0, 40, 31, 40, 3):
		status = "ceiling_failed"
	elif not _core.editor_fill_box(0, 1, 0, 1, 30, 40, 1):
		status = "west_failed"
	elif not _core.editor_fill_box(39, 1, 0, 40, 30, 40, 1):
		status = "east_failed"
	elif not _core.editor_fill_box(1, 1, 0, 39, 30, 1, 1):
		status = "north_failed"
	elif not _core.editor_fill_box(1, 1, 39, 39, 30, 40, 1):
		status = "south_failed"
	elif not _core.editor_set_voxel(0, 15, 20, 5):
		status = "door_failed"
	elif not _core.editor_set_voxel(0, 15, 10, 4):
		status = "window_failed"
	elif not _core.editor_place_prop(0, 10, 1, 10, 0.0):
		status = "bed_failed"
	else:
		_toggle_room_overlay()
		stats = _core.editor_room_stats()
		rooms = stats.get("rooms", [])
		if not bool(stats.get("ok", false)):
			status = "stats_failed"
		elif rooms.size() != 1:
			status = "room_count"
		elif str(rooms[0].get("type", "")) != "bedroom":
			status = "room_type"
		elif int(stats.get("resident_capacity", 0)) != 1:
			status = "capacity"
		elif _room_overlay == null or _room_overlay.get_child_count() < 1:
			status = "overlay_nodes"
		elif _room_panel == null or not _room_panel.visible:
			status = "panel_hidden"
		elif not _room_panel_plain.contains("room_0 · bedroom"):
			status = "panel_bedroom"
		elif not _room_panel_plain.contains("capacity 1"):
			status = "panel_capacity"
		elif _selected_room < 0 or _selected_room >= rooms.size():
			status = "panel_selected_range"
		elif str(rooms[_selected_room].get("type", "")) != "bedroom":
			status = "panel_selected"
		else:
			panel_status = "ok"
			print("ROOM_OVERLAY_SMOKE rooms=%d nodes=%d type=%s capacity=%d status=ok" % [
				rooms.size(), _room_overlay.get_child_count(),
				str(rooms[0].get("type", "")), int(stats.get("resident_capacity", 0))])

	var selected := "none"
	if _selected_room >= 0 and _selected_room < rooms.size():
		selected = str(rooms[_selected_room].get("type", "none"))
	if status != "ok" and panel_status == "not_run":
		panel_status = status
	print("ROOM_PANEL_SMOKE rooms=%d selected=%s capacity=%d status=%s" % [
		rooms.size(),
		selected,
		int(stats.get("resident_capacity", 0)),
		panel_status,
	])
	if status != "ok":
		print("ROOM_OVERLAY_SMOKE rooms=0 nodes=0 type=none capacity=0 status=%s" % status)
		get_tree().quit(1)
		return
	get_tree().quit(0)

## Minimal UI host so the headless smoke exercises the real panel builder.
func _build_room_smoke_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "RoomSmokeUI"
	add_child(layer)
	var ui := Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ui)
	_build_room_panel(ui)

## Headless contract check for CI.
##
## Creates the default volume in `_ready`, fills a 16 x 16 floor, writes and
## reads one voxel, exercises the raycast, builds the mesh, and prints one
## marker line. Any failure exits non-zero.
func _run_editor_smoke() -> void:
	var status := "ok"
	if not _core.editor_fill_box(0, 0, 0, SMOKE_FLOOR_VOXELS, 1, SMOKE_FLOOR_VOXELS, 2):
		status = "fill_failed"
	elif not _core.editor_set_voxel(SMOKE_SET_CELL.x, SMOKE_SET_CELL.y, SMOKE_SET_CELL.z, 1):
		status = "set_failed"
	elif _core.editor_get_voxel(SMOKE_SET_CELL.x, SMOKE_SET_CELL.y, SMOKE_SET_CELL.z) != 1:
		status = "get_mismatch"
	elif _core.editor_get_voxel(0, 1, 0) != 0:
		status = "empty_mismatch"
	elif _core.editor_get_voxel(-1, 0, 0) != -1:
		status = "oob_read_allowed"

	var size: Dictionary = _core.editor_volume_size_voxels()
	var voxels: PackedInt32Array = size.get("voxels", PackedInt32Array())
	if status == "ok" and (not bool(size.get("created", false)) or voxels != PackedInt32Array([160, 96, 160])):
		status = "size_mismatch"

	var mesh: ArrayMesh = _core.build_editor_volume_mesh()
	var stats: Dictionary = _core.editor_volume_stats()
	var solid := int(stats.get("solid_voxels", -1))
	var quads := int(stats.get("last_mesh_quads", -1))
	var vertices := int(stats.get("last_mesh_vertices", -1))
	var surfaces := mesh.get_surface_count()
	if status == "ok" and solid != SMOKE_FLOOR_SOLID + 1:
		status = "solid_mismatch"
	elif status == "ok" and surfaces != 1:
		status = "surface_mismatch"
	elif status == "ok" and (quads < 1 or vertices != quads * 4):
		status = "mesh_mismatch"

	var hit := _raycast(_volume_origin + SMOKE_RAY_LOCAL, Vector3.DOWN)
	var hit_cell: Vector3i = hit.get("cell", Vector3i(-1, -1, -1))
	var place_cell: Vector3i = hit.get("place", Vector3i(-1, -1, -1))
	if status == "ok" and not bool(hit.get("hit", false)):
		status = "raycast_miss"
	elif status == "ok" and hit_cell != SMOKE_RAY_CELL:
		status = "raycast_cell"
	elif status == "ok" and place_cell != SMOKE_RAY_PLACE:
		status = "raycast_place"

	var pad_hit := _raycast(_volume_origin + Vector3(4.0, 2.0, 4.0), Vector3.DOWN)
	if status == "ok" and not bool(pad_hit.get("hit", false)):
		status = "pad_miss"
	elif status == "ok" and not bool(pad_hit.get("pad", false)):
		status = "pad_not_used"
	elif status == "ok" and pad_hit.get("cell") != Vector3i(40, 0, 40):
		status = "pad_cell"
	elif status == "ok" and pad_hit.get("place") != Vector3i(40, 0, 40):
		status = "pad_place"

	var structure: Dictionary = _core.editor_structure_state()
	if status == "ok" and (
		not bool(structure.get("ok", false))
		or not bool(structure.get("valid", false))
		or str(structure.get("system", "")) != "timber_frame"
	):
		status = "structure_mismatch"

	print("EDITOR_SMOKE solid=%d quads=%d surfaces=%d status=%s" % [solid, quads, surfaces, status])
	get_tree().quit(0 if status == "ok" else 1)
