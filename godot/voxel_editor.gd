extends Control

## Standalone developer panel for the D-038 placed-blueprint voxel edit log.
##
## This scene is outside the world scene and the in-game dashboard. It owns one
## `TownsmithCore` instance and drives only the bridge call
## `edit_placement_voxels(placement_id, edits_json)`. No server connection,
## simulation, save, or rendering code is involved: the bridge keeps a
## process-local `PlacedBlueprintEdit` per placement and never writes it to a
## save. See docs/79 §"In-engine voxel editor panel".
##
## Run:
##   godot --path godot res://voxel_editor.tscn
##   godot --headless --path godot res://voxel_editor.tscn -- --smoke
##
## Headless smoke: rejects a missing placement with the documented
## `blueprint.edit_unknown` code, places a deterministic fixture blueprint
## through the bridge placement API, applies one 1-voxel add batch (revision
## 1), applies a second two-cell add batch (revision 2), undoes it, asserts the
## undo reports `undone=1` and leaves the Undo button disabled. It then audits
## the screen-reader contract (all controls labelled, bounded descriptions,
## live regions, and disabled states) and prints exactly one marker each:
##   VOXEL_EDITOR_A11Y status=ok checks=<n>
##   VOXEL_EDITOR_SMOKE status=ok revision=2 code=ok undone=1
##
## The UI converts metre inputs on the 10 cm voxel grid to local cell indices
## and sends one bounded cube batch per press (size 1–8 → at most 512 edits,
## under the 1,024 batch cap). Error codes are shown verbatim; the form keeps
## out-of-range values so the bridge, not the widget, is authoritative.
##
## Undo is add-only in v1. The panel records each accepted add batch (bounded
## history) and sends the inverse as a `material: 0` removal batch at the
## current bridge revision. The bridge has no read API, so the material a cell
## held before the add cannot be recovered: a removal batch is never recorded
## for undo, and the button disables after a removal, when no add is recorded,
## or when the current revision is not the recorded batch's next revision.

const WorldI18n = preload("res://world_i18n.gd")

const BRIDGE_CLASS := "TownsmithCore"
const SEED := 2026
const DEFAULT_PLACEMENT_ID := "1"
const DEFAULT_MATERIAL := 1
const VOXEL_SIZE_M := 0.1
const MIN_SIZE := 1
const MAX_SIZE := 8
const MAX_CELL_COORD := 65535
## Bounded add-batch history per placement. Older entries fall off the front.
const HISTORY_LIMIT := 8

const OK_COLOR := Color(0.36, 0.86, 0.55)
const ERROR_COLOR := Color(0.96, 0.42, 0.38)
const MUTED_COLOR := Color(0.66, 0.71, 0.78)
const TEXT_COLOR := Color(0.88, 0.91, 0.95)

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). The revision/bounds readouts and the bridge log are
## polite so a batch update is announced; the status line is assertive.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

## Screen-reader descriptions are bounded so a long bridge message, bounds
## readout, or log line cannot flood an assistive-technology announcement.
const MAX_A11Y_DESCRIPTION := 160

var smoke_mode := false

var _core = null
var _revisions := {}
## placement id -> Array of {cells, revision_before, revision_after, kind}.
var _history := {}
## placement id -> "add" or "remove" for the last accepted batch this session.
var _last_kind := {}

var _placement_edit: LineEdit
var _refresh_button: Button
var _bridge_label: Label
var _revision_label: Label
var _bounds_label: Label
var _history_label: Label
var _material_spin: SpinBox
var _x_spin: SpinBox
var _y_spin: SpinBox
var _z_spin: SpinBox
var _size_spin: SpinBox
var _remove_toggle: CheckBox
var _apply_button: Button
var _undo_button: Button
var _log_label: RichTextLabel
var _status_label: Label


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	smoke_mode = args.has("--smoke")
	_build_ui()
	_core = _make_core()
	_sync_bridge_state()
	if smoke_mode:
		_run_smoke()
	else:
		_on_refresh_pressed()


# --- Bridge ---------------------------------------------------------------

func _make_core():
	if not ClassDB.class_exists(BRIDGE_CLASS):
		return null
	return ClassDB.instantiate(BRIDGE_CLASS)


func _sync_bridge_state() -> void:
	var available := _core != null
	_apply_button.disabled = not available
	_undo_button.disabled = not available
	_refresh_button.disabled = not available
	if available:
		_bridge_label.text = "Bridge ready."
		_bridge_label.add_theme_color_override("font_color", OK_COLOR)
	else:
		_bridge_label.text = "Bridge unavailable: TownsmithCore is not registered."
		_bridge_label.add_theme_color_override("font_color", ERROR_COLOR)
	_update_undo_button()


func _placement_id() -> String:
	return _placement_edit.text.strip_edges()


func _on_refresh_pressed() -> void:
	if _core == null:
		_append_log("bridge unavailable: TownsmithCore is not registered")
		return
	var pid := _placement_id()
	if not pid.is_valid_int():
		_append_log("placement id %s is not a decimal u64" % pid)
		_set_status("Invalid placement id.", true)
		return
	var state: Dictionary = _core.world_placements()
	if not bool(state.get("ok", false)):
		_append_log("world_placements -> %s" % str(state.get("error_code", "error")))
		return
	var found := {}
	for placement in state.get("placements", []):
		if str(placement.get("id", "")) == pid:
			found = placement
			break
	if found.is_empty():
		_bounds_label.text = "Placement #%s not placed in this session." % pid
		_append_log("placement #%s: not found (world_placements count=%d)" % [
			pid,
			int(state.get("count", 0)),
		])
	else:
		var bounds = found.get("bounds", PackedFloat32Array())
		_bounds_label.text = "Placement bounds: %s" % _format_floats(bounds)
		_append_log("placement #%s bounds=%s hash=%s" % [
			pid,
			_format_floats(bounds),
			str(found.get("blueprint_hash", "")),
		])
	_show_revision(pid)


func _show_revision(pid: String) -> void:
	if _revisions.has(pid):
		_revision_label.text = "Revision: %d (last accepted batch this session)" % int(_revisions[pid])
	else:
		_revision_label.text = "Revision: — (no batch accepted this session)"
	_update_undo_button()
	_refresh_a11y()


func _on_apply_pressed() -> void:
	if _core == null:
		_append_log("bridge unavailable: TownsmithCore is not registered")
		_set_status("Bridge unavailable.", true)
		return
	var pid := _placement_id()
	if not pid.is_valid_int():
		_append_log("placement id %s is not a decimal u64" % pid)
		_set_status("Invalid placement id.", true)
		return
	var size := int(round(_size_spin.value))
	if size < MIN_SIZE or size > MAX_SIZE:
		_append_log("size %d is outside %d–%d" % [size, MIN_SIZE, MAX_SIZE])
		_set_status("Size must be 1–8.", true)
		return

	var edits := _build_edits(pid, size)
	if edits.is_empty():
		return

	# The bridge returns JSON as a String; a missing method or failed call is
	# still surfaced instead of aborting the panel.
	var result := _apply_batch(pid, edits)
	if result.is_empty():
		_set_status("Invalid bridge response.", true)
		return

	var code := "ok"
	if bool(result.get("ok", false)):
		var revision := int(result.get("revision", 0))
		var applied := int(result.get("edit_count", 0))
		_show_revision(pid)
		_append_log("apply %d edits -> code=ok revision=%d applied=%d" % [
			edits.size(),
			revision,
			applied,
		])
		if result.has("bounds"):
			_bounds_label.text = "Response bounds: %s" % _format_floats(result.get("bounds"))
		_set_status("Applied: code=ok revision=%d applied=%d" % [revision, applied], false)
	else:
		code = str(result.get("error_code", "unknown"))
		_append_log("apply %d edits -> code=%s message=%s" % [
			edits.size(),
			code,
			str(result.get("error", "")),
		])
		_set_status("Rejected: code=%s" % code, true)
	_update_undo_button()
	# The code is always shown verbatim; the form stays usable so a corrected
	# batch can follow without restarting the scene.
	_status_label.text += " · code=" + code
	_refresh_a11y()


func _on_undo_pressed() -> void:
	if _core == null:
		_append_log("bridge unavailable: TownsmithCore is not registered")
		_set_status("Bridge unavailable.", true)
		return
	var pid := _placement_id()
	if not pid.is_valid_int():
		_append_log("placement id %s is not a decimal u64" % pid)
		_set_status("Invalid placement id.", true)
		return
	if not _can_undo(pid):
		_append_log("undo -> unavailable (no recorded add at the current revision)")
		_set_status("Undo unavailable: no recorded add at the current revision.", true)
		_update_undo_button()
		return

	var result := _undo_last_add(pid)
	if result.is_empty():
		_set_status("Invalid bridge response.", true)
		return

	var code := "ok"
	if bool(result.get("ok", false)):
		var revision := int(result.get("revision", 0))
		var entry_revision := int(result.get("entry_revision", 0))
		var undone := int(result.get("undone", 0))
		_show_revision(pid)
		_append_log("undo add revision=%d -> code=ok revision=%d undone=%d" % [
			entry_revision,
			revision,
			undone,
		])
		_set_status("Undid add at revision=%d: undone=%d · revision=%d" % [
			entry_revision,
			undone,
			revision,
		], false)
	else:
		code = str(result.get("error_code", "unknown"))
		_append_log("undo -> code=%s message=%s" % [
			code,
			str(result.get("error", "")),
		])
		_set_status("Rejected: code=%s" % code, true)
	_update_undo_button()
	_status_label.text += " · code=" + code
	_refresh_a11y()


## Call the bridge and return the parsed result, or `{}` on a missing method or
## malformed response. Nothing is recorded or retried here.
func _send_edits(pid: String, edits: Array) -> Dictionary:
	if _core == null:
		_append_log("bridge unavailable: TownsmithCore is not registered")
		return {}
	if not _core.has_method("edit_placement_voxels"):
		_append_log("bridge has no edit_placement_voxels")
		return {}
	var result_text: String = _core.edit_placement_voxels(pid, JSON.stringify(edits))
	var result = JSON.parse_string(result_text)
	if typeof(result) != TYPE_DICTIONARY:
		_append_log("edit_placement_voxels -> invalid response")
		return {}
	return result


## Send one batch and, when it is accepted, update the tracked revision and the
## add history. A removal batch clears undo eligibility (the previous material
## is not recoverable) but a rejected batch changes nothing.
func _apply_batch(pid: String, edits: Array) -> Dictionary:
	var previous_revision := int(_revisions.get(pid, 0))
	var result := _send_edits(pid, edits)
	if result.is_empty():
		return result
	if bool(result.get("ok", false)):
		var revision := int(result.get("revision", previous_revision))
		_revisions[pid] = revision
		var material := int(edits[0].get("material", 0))
		if material == 0:
			_last_kind[pid] = "remove"
		else:
			_last_kind[pid] = "add"
			_push_history(pid, _cells_from_edits(edits), previous_revision, revision)
		_update_undo_button()
	return result


## Send the inverse of the newest add batch as a `material: 0` removal at the
## current bridge revision. On acceptance, pop that entry and return the bridge
## result plus `entry_revision` and `undone` (batches undone, always 1 here).
func _undo_last_add(pid: String) -> Dictionary:
	var entries: Array = _history.get(pid, [])
	if entries.is_empty():
		return {}
	var entry: Dictionary = entries[entries.size() - 1]
	var edits: Array = []
	for cell in entry.get("cells", []):
		edits.append({"pos": cell, "material": 0})
	var result := _send_edits(pid, edits)
	if result.is_empty():
		return result
	if bool(result.get("ok", false)):
		entries.pop_back()
		_revisions[pid] = int(result.get("revision", 0))
		_last_kind[pid] = "remove"
		result["entry_revision"] = int(entry.get("revision_after", 0))
		result["undone"] = 1
		_update_undo_button()
	return result


## Undo is valid only for a recorded add batch that is still the last accepted
## batch. `current == revision_before + 1` rejects any later or external batch,
## and `_last_kind` rejects a removal (including our own undo removal).
func _can_undo(pid: String) -> bool:
	if _core == null or not pid.is_valid_int():
		return false
	if str(_last_kind.get(pid, "")) != "add":
		return false
	var entries: Array = _history.get(pid, [])
	if entries.is_empty():
		return false
	var entry: Dictionary = entries[entries.size() - 1]
	var current := int(_revisions.get(pid, -1))
	return current == int(entry.get("revision_before", -2)) + 1


func _push_history(pid: String, cells: Array, revision_before: int, revision_after: int) -> void:
	if not _history.has(pid):
		_history[pid] = []
	var entries: Array = _history[pid]
	entries.append({
		"cells": cells,
		"revision_before": revision_before,
		"revision_after": revision_after,
		"kind": "add",
	})
	while entries.size() > HISTORY_LIMIT:
		entries.pop_front()


func _cells_from_edits(edits: Array) -> Array:
	var cells: Array = []
	for edit in edits:
		cells.append(Array(edit.get("pos", [])))
	return cells


func _update_undo_button() -> void:
	if _undo_button == null:
		return
	var pid := _placement_id()
	_undo_button.disabled = not _can_undo(pid)
	if _history_label == null:
		return
	var entries: Array = _history.get(pid, []) if pid.is_valid_int() else []
	if _core == null:
		_history_label.text = "Undo history: bridge unavailable"
	elif not pid.is_valid_int():
		_history_label.text = "Undo history: enter a placement id"
	elif entries.is_empty():
		_history_label.text = "Undo history: no recorded add batches (limit %d)" % HISTORY_LIMIT
	else:
		var suffix := ""
		if not _can_undo(pid):
			if str(_last_kind.get(pid, "")) == "remove":
				suffix = " · last accepted batch was a removal"
			else:
				suffix = " · not at the current revision"
		_history_label.text = "Undo history: %d add batch(es) for #%s (limit %d)%s" % [
			entries.size(),
			pid,
			HISTORY_LIMIT,
			suffix,
		]
	_refresh_a11y()


func _build_edits(pid: String, size: int) -> Array:
	var start_x := _cells(_x_spin.value)
	var start_y := _cells(_y_spin.value)
	var start_z := _cells(_z_spin.value)
	if start_x < 0 or start_y < 0 or start_z < 0:
		_append_log("position is negative on the 10 cm grid")
		_set_status("Position must be on the 0.1 m grid at or above 0.", true)
		return []
	if start_x + size > MAX_CELL_COORD or start_y + size > MAX_CELL_COORD or start_z + size > MAX_CELL_COORD:
		_append_log("position plus size exceeds the u16 cell range")
		_set_status("Position plus size exceeds the cell range.", true)
		return []

	var material := 0
	if not _remove_toggle.button_pressed:
		material = int(round(_material_spin.value))
	var edits: Array = []
	for dx in size:
		for dy in size:
			for dz in size:
				edits.append({
					"pos": [start_x + dx, start_y + dy, start_z + dz],
					"material": material,
				})
	_append_log("placement #%s %s pos=[%d,%d,%d] size=%d material=%d" % [
		pid,
		"remove" if material == 0 else "add",
		start_x,
		start_y,
		start_z,
		size,
		material,
	])
	return edits


func _cells(metres: float) -> int:
	return int(round(metres / VOXEL_SIZE_M))


# --- Smoke ----------------------------------------------------------------

func _run_smoke() -> void:
	var status := "ok"
	var revision := 0
	var undone := 0
	var code := "ok"
	if _core == null:
		status = "no_core"

	# A missing placement proves the documented rejection code and that the
	# smoke is exercising the bridge call, not a local shortcut.
	if status == "ok":
		var missing = JSON.parse_string(_core.edit_placement_voxels("999999", "[]"))
		if typeof(missing) != TYPE_DICTIONARY:
			status = "missing_invalid_response"
		elif bool(missing.get("ok", true)):
			status = "missing_accepted"
		elif str(missing.get("error_code", "")) != "blueprint.edit_unknown":
			status = "missing_code"
		else:
			code = str(missing.get("error_code", ""))

	# Build and place a deterministic fixture package through the same bridge
	# placement API used by the world scenes.
	if status == "ok":
		var fixture_dir := OS.get_user_data_dir().path_join("voxel_editor_smoke")
		DirAccess.make_dir_recursive_absolute(fixture_dir)
		var fixture_path := fixture_dir.path_join("fixture_house.tsbp")
		if not _core.create_editor_volume(0, 0, 0):
			status = "editor_volume"
		elif not _core.editor_build_acceptance_house():
			status = "fixture_build"
		else:
			var saved: Dictionary = _core.editor_save_blueprint(
				fixture_path, "local:voxel_editor_fixture", "Voxel Editor Fixture"
			)
			if not bool(saved.get("ok", false)):
				status = "fixture_save:" + str(saved.get("error", "error"))
			else:
				var placed: Dictionary = _core.world_place_blueprint(
					SEED, fixture_path, 169.0, 125.0, 0
				)
				if not bool(placed.get("ok", false)):
					status = "fixture_place:" + str(placed.get("error_code", "error"))
				else:
					var placement: Dictionary = placed.get("placement", {})
					var pid := str(placement.get("id", 0))
					_placement_edit.text = pid

					# One add batch. The bridge derives the expected revision
					# from its own log, so the first accepted batch is 0 → 1.
					var edits := [{"pos": [1, 1, 1], "material": 1}]
					var applied := _apply_batch(pid, edits)
					if applied.is_empty():
						status = "edit_invalid_response"
					elif not bool(applied.get("ok", false)):
						status = "edit_rejected:" + str(applied.get("error_code", "error"))
					elif int(applied.get("revision", -1)) != 1:
						status = "revision_not_advanced"
					elif int(applied.get("edit_count", -1)) != 1:
						status = "edit_count"

					# A second two-cell add batch must be recorded for undo. Its
					# revision is 2; the Undo button must be enabled before the
					# removal batch is sent.
					var second_edits := [
						{"pos": [2, 2, 2], "material": 3},
						{"pos": [3, 2, 2], "material": 3},
					]
					var second := {}
					if status == "ok":
						second = _apply_batch(pid, second_edits)
						if second.is_empty():
							status = "undo_add_invalid_response"
						elif not bool(second.get("ok", false)):
							status = "undo_add_rejected:" + str(second.get("error_code", "error"))
						elif int(second.get("revision", -1)) != 2:
							status = "undo_add_revision"
						elif int(second.get("edit_count", -1)) != 3:
							status = "undo_add_edit_count"
						elif not _can_undo(pid):
							status = "undo_not_enabled"
						elif _undo_button.disabled:
							status = "undo_button_disabled"

					# Undo sends the inverse two-cell removal batch at the current
					# revision. The bridge accepts it as a new batch (revision 3),
					# reports one undone batch, and no longer enables undo.
					if status == "ok":
						var undone_result := _undo_last_add(pid)
						if undone_result.is_empty():
							status = "undo_invalid_response"
						elif not bool(undone_result.get("ok", false)):
							status = "undo_rejected:" + str(undone_result.get("error_code", "error"))
						elif int(undone_result.get("revision", -1)) != 3:
							status = "undo_revision"
						elif int(undone_result.get("edit_count", -1)) != 5:
							status = "undo_edit_count"
						elif int(undone_result.get("undone", 0)) != 1:
							status = "undo_count"
						elif int(undone_result.get("entry_revision", -1)) != 2:
							status = "undo_entry_revision"
						elif _can_undo(pid):
							status = "undo_still_enabled"
						elif not _undo_button.disabled:
							status = "undo_button_enabled"
						else:
							# The marker reports the undone add batch's revision
							# (2); the removal itself advanced the log to 3.
							revision = int(undone_result.get("entry_revision", 0))
							undone = int(undone_result.get("undone", 0))
							code = "ok"

	# The screen-reader audit runs after every state check, so a bridge failure
	# still reports the state reason and a passing walk still has a live panel
	# to inspect.
	var a11y_status := "skipped"
	if status == "ok":
		a11y_status = str(_run_a11y_checks().get("status", "fail"))
	else:
		print("VOXEL_EDITOR_A11Y status=fail checks=0 reason=state_" + status)

	var ok := status == "ok" and a11y_status == "ok"
	var reason := status
	if status == "ok" and a11y_status != "ok":
		reason = "a11y_" + a11y_status
	print("VOXEL_EDITOR_SMOKE status=%s revision=%d code=%s undone=%d%s" % [
		"ok" if ok else "fail",
		revision,
		code if ok else (code if code != "ok" else "smoke"),
		undone,
		"" if ok else " reason=" + reason,
	])
	if not ok:
		push_error("Voxel editor smoke failed: " + reason)
	get_tree().quit(0 if ok else 1)


# --- UI -------------------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	background.color = Color(0.055, 0.065, 0.08)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_bottom", 20)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	var title := Label.new()
	title.text = "Placed blueprint voxel editor"
	title.add_theme_font_size_override("font_size", 30)
	root.add_child(title)

	var subtitle := Label.new()
	subtitle.text = (
		"Developer panel over the bridge edit log (docs/79, D-038). "
		+ "Batches apply to one placement in this process only; nothing is saved, "
		+ "replicated, or rendered. Coordinates are local 10 cm cells."
	)
	subtitle.add_theme_color_override("font_color", MUTED_COLOR)
	subtitle.add_theme_font_size_override("font_size", 14)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(subtitle)

	root.add_child(_build_toolbar())

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	columns.add_child(_build_form_panel())
	columns.add_child(_build_log_panel())

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)

	var hint := Label.new()
	hint.text = "Bridge codes are shown verbatim; a rejection mutates nothing."
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 13)
	footer.add_child(hint)

	_status_label = Label.new()
	_status_label.text = "Ready."
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_status_label)


func _build_toolbar() -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style())

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	panel.add_child(row)

	var label := Label.new()
	label.text = "Placement id"
	row.add_child(label)

	_placement_edit = LineEdit.new()
	_placement_edit.text = DEFAULT_PLACEMENT_ID
	_placement_edit.custom_minimum_size = Vector2(120.0, 0.0)
	_placement_edit.text_changed.connect(func(_text: String) -> void: _show_revision(_placement_id()))
	row.add_child(_placement_edit)

	_refresh_button = Button.new()
	_refresh_button.text = "Refresh placement"
	_refresh_button.pressed.connect(_on_refresh_pressed)
	row.add_child(_refresh_button)

	_bridge_label = Label.new()
	_bridge_label.add_theme_font_size_override("font_size", 13)
	_bridge_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bridge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_bridge_label)
	return panel


func _build_form_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _panel_style())

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = "Edit batch"
	heading.add_theme_font_size_override("font_size", 18)
	box.add_child(heading)

	_revision_label = Label.new()
	_revision_label.text = "Revision: — (no batch accepted this session)"
	_revision_label.add_theme_color_override("font_color", TEXT_COLOR)
	_revision_label.add_theme_font_size_override("font_size", 13)
	box.add_child(_revision_label)

	_bounds_label = Label.new()
	_bounds_label.text = "Placement bounds: —"
	_bounds_label.add_theme_color_override("font_color", MUTED_COLOR)
	_bounds_label.add_theme_font_size_override("font_size", 12)
	_bounds_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_bounds_label)

	_history_label = Label.new()
	_history_label.text = "Undo history: no recorded add batches (limit %d)" % HISTORY_LIMIT
	_history_label.add_theme_color_override("font_color", MUTED_COLOR)
	_history_label.add_theme_font_size_override("font_size", 12)
	_history_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_history_label)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)

	_material_spin = _add_spin(grid, "Material / voxel id", 0.0, 65535.0, 1.0, DEFAULT_MATERIAL)
	_x_spin = _add_spin(grid, "X (m)", 0.0, 6553.5, VOXEL_SIZE_M, 0.0)
	_y_spin = _add_spin(grid, "Y (m)", 0.0, 6553.5, VOXEL_SIZE_M, 0.0)
	_z_spin = _add_spin(grid, "Z (m)", 0.0, 6553.5, VOXEL_SIZE_M, 0.0)
	_size_spin = _add_spin(grid, "Size (voxels)", float(MIN_SIZE), float(MAX_SIZE), 1.0, 1.0)

	var remove_label := Label.new()
	remove_label.text = "Remove mode"
	grid.add_child(remove_label)
	_remove_toggle = CheckBox.new()
	_remove_toggle.text = "Write material 0 (remove)"
	_remove_toggle.toggled.connect(_on_remove_toggled)
	grid.add_child(_remove_toggle)

	var hint := Label.new()
	hint.text = (
		"One press writes a size³ cube at the metre position on the 0.1 m grid "
		+ "(max 512 edits). Material 65535 is reserved and rejected. "
		+ "Remove mode sends material 0. Undo removes the last recorded add's "
		+ "cells only; the material a cell held before the add is not restored."
	)
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 12)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)

	_apply_button = Button.new()
	_apply_button.text = "Apply add"
	_apply_button.pressed.connect(_on_apply_pressed)
	actions.add_child(_apply_button)

	_undo_button = Button.new()
	_undo_button.text = "Undo last add"
	_undo_button.disabled = true
	_undo_button.tooltip_text = (
		"Send material 0 for the last accepted add batch's cells. "
		+ "Add-only: the previous material is not recoverable."
	)
	_undo_button.pressed.connect(_on_undo_pressed)
	actions.add_child(_undo_button)
	return panel


func _build_log_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(520.0, 0.0)
	panel.add_theme_stylebox_override("panel", _panel_style())

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = "Bridge responses"
	heading.add_theme_font_size_override("font_size", 18)
	box.add_child(heading)

	var hint := Label.new()
	hint.text = "`edit_placement_voxels` result: code, applied count, revision, checksum."
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 12)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	_log_label = RichTextLabel.new()
	_log_label.bbcode_enabled = false
	_log_label.scroll_active = true
	_log_label.scroll_following = true
	_log_label.selection_enabled = true
	_log_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_label.custom_minimum_size = Vector2(0.0, 260.0)
	box.add_child(_log_label)
	return panel


func _add_spin(
	grid: GridContainer,
	label_text: String,
	min_value: float,
	max_value: float,
	step: float,
	value: float
) -> SpinBox:
	var label := Label.new()
	label.text = label_text
	grid.add_child(label)
	var spin := SpinBox.new()
	spin.min_value = min_value
	spin.max_value = max_value
	spin.step = step
	spin.value = value
	# Out-of-range entry stays possible so the bridge is the authority and its
	# stable code is what the log shows.
	spin.allow_lesser = true
	spin.allow_greater = true
	spin.custom_minimum_size = Vector2(150.0, 0.0)
	grid.add_child(spin)
	return spin


func _on_remove_toggled(enabled: bool) -> void:
	_apply_button.text = "Apply remove" if enabled else "Apply add"
	_material_spin.editable = not enabled
	_refresh_a11y()


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.105, 0.125)
	style.border_color = Color(0.20, 0.24, 0.30)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 14.0
	style.content_margin_top = 12.0
	style.content_margin_right = 14.0
	style.content_margin_bottom = 12.0
	return style


func _append_log(line: String) -> void:
	_log_label.append_text(line + "\n")
	_refresh_a11y()


func _set_status(text: String, is_error: bool) -> void:
	_status_label.text = text
	_status_label.add_theme_color_override(
		"font_color", ERROR_COLOR if is_error else OK_COLOR
	)
	_refresh_a11y()


func _format_floats(value) -> String:
	if value is PackedFloat32Array:
		if value.is_empty():
			return "—"
		var i18n = WorldI18n.new()
		return "%s, %s, %s m" % [
			i18n.format_float(value[0], 1),
			i18n.format_float(value[1], 1),
			i18n.format_float(value[2], 1),
		]
	if value is Array:
		if value.is_empty():
			return "—"
		return "%s, %s, %s" % [str(value[0]), str(value[1]), str(value[2])]
	return str(value)


# --- Screen-reader semantics ----------------------------------------------

## One deterministic snapshot entry. Mirrors the other developer panels so the
## same smoke assertions and tooling apply.
func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"class": "",
			"live": "off",
			"visible": false,
			"disabled": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var disabled := false
	if control is BaseButton:
		disabled = (control as BaseButton).disabled
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"class": control.get_class(),
		"live": live,
		"visible": control.visible,
		"disabled": disabled,
	}


## Deterministic read-only snapshot: every labelled control, live-region modes,
## and labelled/unlabelled counts for the smoke.
func accessibility_snapshot() -> Dictionary:
	var entries := {
		"placement": _a11y_entry(_placement_edit, "text_field"),
		"refresh": _a11y_entry(_refresh_button, "button"),
		"material": _a11y_entry(_material_spin, "number_field"),
		"x": _a11y_entry(_x_spin, "number_field"),
		"y": _a11y_entry(_y_spin, "number_field"),
		"z": _a11y_entry(_z_spin, "number_field"),
		"size": _a11y_entry(_size_spin, "number_field"),
		"remove": _a11y_entry(_remove_toggle, "check_box"),
		"apply": _a11y_entry(_apply_button, "button"),
		"undo": _a11y_entry(_undo_button, "button"),
		"revision": _a11y_entry(_revision_label, "status"),
		"bounds": _a11y_entry(_bounds_label, "status"),
		"log": _a11y_entry(_log_label, "log"),
		"status": _a11y_entry(_status_label, "status"),
	}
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
	return {
		"entries": entries,
		"live": live,
		"counts": {
			"labelled": entries.size() - unlabelled.size(),
			"unlabelled": unlabelled,
			"max_description": longest,
			"bound": MAX_A11Y_DESCRIPTION,
		},
	}


## Copies the current visible text into each semantic description after every
## update, so a readout never drifts from what the panel shows. The scene's
## labels are English developer text, matching the rest of this panel.
func _refresh_a11y() -> void:
	if _placement_edit == null:
		return
	_placement_edit.accessibility_name = "Placement id"
	_placement_edit.accessibility_description = _field_description(
		_placement_edit.text, "Decimal placement id to edit."
	)
	_refresh_button.accessibility_name = "Refresh placement"
	_refresh_button.accessibility_description = _bounded(
		"Re-reads the placement bounds and hash. No voxels are changed."
	)
	_material_spin.accessibility_name = "Material voxel id"
	_material_spin.accessibility_description = _field_description(
		_spin_text(_material_spin), "Voxel material 0 to 65535. 65535 is reserved."
	)
	_x_spin.accessibility_name = "X position (m)"
	_x_spin.accessibility_description = _field_description(
		_spin_text(_x_spin), "Metre X on the 0.1 m grid, as a local cell."
	)
	_y_spin.accessibility_name = "Y position (m)"
	_y_spin.accessibility_description = _field_description(
		_spin_text(_y_spin), "Metre Y on the 0.1 m grid, as a local cell."
	)
	_z_spin.accessibility_name = "Z position (m)"
	_z_spin.accessibility_description = _field_description(
		_spin_text(_z_spin), "Metre Z on the 0.1 m grid, as a local cell."
	)
	_size_spin.accessibility_name = "Cube size (voxels)"
	_size_spin.accessibility_description = _field_description(
		_spin_text(_size_spin), "Cube edge 1 to 8. One press writes at most 512 edits."
	)
	_remove_toggle.accessibility_name = "Remove mode"
	_remove_toggle.accessibility_description = _bounded(
		"Sends material 0 to clear the cube. State: %s." % (
			"on" if _remove_toggle.button_pressed else "off"
		)
	)
	_apply_button.accessibility_name = "Apply batch"
	_apply_button.accessibility_description = _bounded(
		"Applies the cube as one bounded batch. Codes are shown verbatim."
	)
	_undo_button.accessibility_name = "Undo last add"
	_undo_button.accessibility_description = _bounded(
		"Removes the last recorded add's cells. The previous material is not restored."
	)
	_revision_label.accessibility_name = "Revision"
	_revision_label.accessibility_description = _field_description(
		_revision_label.text, "Accepted batch revision this session."
	)
	_revision_label.accessibility_live = A11Y_LIVE_POLITE
	_bounds_label.accessibility_name = "Placement bounds"
	_bounds_label.accessibility_description = _field_description(
		_bounds_label.text, "Bounds reported by the bridge placement record."
	)
	_bounds_label.accessibility_live = A11Y_LIVE_POLITE
	_log_label.accessibility_name = "Bridge log"
	_log_label.accessibility_description = _field_description(
		_last_log_line(), "Bridge responses, newest last."
	)
	_log_label.accessibility_live = A11Y_LIVE_POLITE
	_status_label.accessibility_name = "Editor status"
	_status_label.accessibility_description = _field_description(
		_status_label.text, "Latest apply or undo result."
	)
	_status_label.accessibility_live = A11Y_LIVE_ASSERTIVE


func _spin_text(spin: SpinBox) -> String:
	var line := spin.get_line_edit()
	if line == null:
		return str(spin.value)
	return line.text


func _last_log_line() -> String:
	if _log_label == null:
		return ""
	var text := _log_label.get_parsed_text().strip_edges()
	if text.is_empty():
		return ""
	var lines := text.split("\n", false)
	return lines[lines.size() - 1].strip_edges()


func _field_description(value: String, hint: String) -> String:
	var trimmed := value.strip_edges()
	if trimmed.is_empty():
		return _bounded(hint)
	return _bounded("%s · %s" % [trimmed, hint])


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_A11Y_DESCRIPTION:
		return trimmed
	return trimmed.left(MAX_A11Y_DESCRIPTION - 1).strip_edges() + "…"


## True when no snapshot name or description leaked a localization placeholder
## (`!key!` fallback) or a raw dotted key.
func _a11y_no_leak(snapshot: Dictionary) -> bool:
	var entries: Dictionary = snapshot["entries"]
	for key in entries:
		var entry: Dictionary = entries[key]
		for field in ["name", "description"]:
			var text := str(entry[field])
			var open := text.find("!")
			if open >= 0 and text.find("!", open + 1) > open:
				return false
			if text.contains("base.ui.") or text.contains("base.advisor."):
				return false
	return true


## Screen-reader contract: every control is labelled, descriptions are bounded
## and key-free, Apply/Undo report their disabled state, the revision readout
## and bridge log are polite live regions, and the status line is assertive.
## Returns the status and assertion count; prints `VOXEL_EDITOR_A11Y` once.
func _run_a11y_checks() -> Dictionary:
	var checks := 0
	var status := "ok"
	# Show the tracked revision before snapshotting so the readout check covers
	# the post-batch state; this only changes widget text, never bridge state.
	_show_revision(_placement_id())
	var snap := accessibility_snapshot()
	var entries: Dictionary = snap["entries"]

	checks += 1
	if not (snap["counts"] as Dictionary)["unlabelled"].is_empty():
		status = "unlabelled"

	var required := [
		"placement",
		"refresh",
		"material",
		"x",
		"y",
		"z",
		"size",
		"remove",
		"apply",
		"undo",
		"revision",
		"bounds",
		"log",
		"status",
	]
	for key in required:
		checks += 1
		if status == "ok" and not entries.has(key):
			status = "missing_" + str(key)

	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak"
	checks += 1
	if status == "ok" and int((snap["counts"] as Dictionary)["max_description"]) > MAX_A11Y_DESCRIPTION:
		status = "bound"
	checks += 1
	if status == "ok" and str(snap["live"]["status"]) != "assertive":
		status = "live_status"
	checks += 1
	if status == "ok" and str(snap["live"]["log"]) != "polite":
		status = "live_log"
	checks += 1
	if status == "ok" and str(snap["live"]["revision"]) != "polite":
		status = "live_revision"
	checks += 1
	if status == "ok" and bool(entries["apply"]["disabled"]):
		status = "apply_disabled"
	checks += 1
	if status == "ok" and not bool(entries["undo"]["disabled"]):
		status = "undo_enabled"
	checks += 1
	if status == "ok" and not str(entries["revision"]["description"]).contains("Revision: 3"):
		status = "revision_text"
	checks += 1
	if status == "ok" and str(entries["status"]["description"]).strip_edges().is_empty():
		status = "status_text"

	print("VOXEL_EDITOR_A11Y status=%s checks=%d%s" % [
		"ok" if status == "ok" else "fail",
		checks,
		"" if status == "ok" else " reason=" + status,
	])
	return {"status": status, "checks": checks}
