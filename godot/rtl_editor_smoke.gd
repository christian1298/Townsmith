extends SceneTree

## Headless RTL blueprint editor shell contract (docs/16 §11c, docs/98).
##
## Boots the real `editor.tscn` at 1920x1080 under an isolated XDG_DATA_HOME,
## then checks:
## - EN/DE key/placeholder parity and the editor direction resolver;
## - LTR baseline anchors and labels;
## - a direction-only RTL pass mirrors the 2D shell (palette, chips, snap,
##   language, stats, status, help, room/history panels, top-bar buttons,
##   library popup) and modal overlays/dialogs while the 3D volume, build
##   grid, camera, and mirror-plane tool semantics stay untouched;
## - a pseudo-RTL table renders bidi-safe text, keeps numeric/coordinate
##   readouts and LineEdit input LTR, and stays within the layout at 100% and
##   150% UI scale;
## - keyboard/pad focus acceptance still works;
## - switching back to EN restores exact LTR rects and labels, and DE stays
##   LTR;
## - no volume/history/camera/grid mutation.
##
## Run with:
##   godot --headless --path godot --script res://rtl_editor_smoke.gd \
##     -- "--pseudo-rtl=/path/to/pseudo_rtl.json" --rtl-editor-smoke
##
## `scripts/smoke_rtl_editor.sh` builds the pseudo-RTL table with
## `scripts/check_pseudo_locale.py --rtl` and asserts:
##   RTL_EDITOR status=ok checks=<n> root=1 mirror=1 modals=1 state=1 pad=1 \
##     layout=1 switch=1 readonly=1 i18n=1

const EditorScene = preload("res://editor.tscn")
const EditorI18n = preload("res://editor_i18n.gd")
const LanguagePacks = preload("res://language_packs.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiDirection = preload("res://ui_direction.gd")

const VIEWPORT := Vector2i(1920, 1080)
const SHELL_CONTROLS := [
	"palette", "chips", "snap", "language", "stats", "status", "help",
	"room", "history", "blueprint_name", "save", "load", "library", "new",
	"back", "library_popup", "cell",
]
const MIRRORED_CONTROLS := [
	"palette", "chips", "snap", "language", "stats", "status", "help",
	"room", "history", "blueprint_name", "save", "load", "library", "new",
	"back",
]
const CENTERED_CONTROLS := ["library_popup", "cell"]
const LAYOUT_CONTROLS := [
	"palette", "language", "stats", "status", "help", "blueprint_name",
	"save", "load", "room", "history",
]
const DIALOGS := [
	"_reset_dialog", "_save_dialog", "_load_dialog", "_library_export_dialog",
	"_library_delete_dialog", "_new_dialog", "_back_dialog",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _pseudo: Dictionary = {}
var _editor
var _baseline: Dictionary = {}
var _baseline_extra: Dictionary = {}
var _baseline_text: Dictionary = {}
var _baseline_state: Dictionary = {}
var _baseline_a11y: Dictionary = {}
var _en_grid_parent = null


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _arg_value(args: PackedStringArray, prefix: String) -> String:
	for arg in args:
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func _frames(count: int = 2) -> void:
	for index in count:
		await process_frame


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _mirrored_x(en: Rect2, rtl: Rect2, width: float, tolerance := 1.5) -> bool:
	return absf(rtl.position.x - (width - en.end.x)) <= tolerance \
		and absf(rtl.size.x - en.size.x) <= tolerance


func _sym_x(rect: Rect2, width: float, tolerance := 1.5) -> bool:
	return absf(rect.position.x - (width - rect.end.x)) <= tolerance


func _inside_horizontal(rect: Rect2, width: float, tolerance := 1.0) -> bool:
	return rect.position.x >= -tolerance and rect.end.x <= width + tolerance


func _no_leak(text: String) -> bool:
	return not text.contains("!base.") and not text.contains("{0}") \
		and not text.contains("{1}")


func _load_pseudo() -> void:
	var path := _arg_value(OS.get_cmdline_user_args(), "--pseudo-rtl=")
	_check(not path.is_empty(), "pseudo.path")
	if path.is_empty() or not FileAccess.file_exists(path):
		_check(false, "pseudo.file")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(parsed is Dictionary, "pseudo.parse")
	if not (parsed is Dictionary):
		return
	_pseudo = parsed
	_check(not _pseudo.is_empty(), "pseudo.nonempty")
	var sample := str(_pseudo.get("base.editor.window.title", ""))
	_check(
		sample.begins_with("\u2067") and sample.ends_with("\u2069")
		and sample.contains("\u200f") and sample.contains("«")
		and sample.contains("»"),
		"pseudo.bidi"
	)
	var help_sample := str(_pseudo.get("base.editor.help.move", ""))
	_check(help_sample.contains("«") and help_sample.contains("»"), "pseudo.marker")


func _controls(editor) -> Dictionary:
	return {
		"palette": editor._palette_label,
		"chips": editor._palette_chips_flow,
		"snap": editor._snap_row,
		"language": editor._language_label,
		"stats": editor._stats_label,
		"status": editor._status_label,
		"help": editor._help_label,
		"room": editor._room_panel,
		"history": editor._history_panel,
		"blueprint_name": editor._blueprint_name,
		"save": editor._save_button,
		"load": editor._load_button,
		"library": editor._library_button,
		"new": editor._new_button,
		"back": editor._back_button,
		"library_popup": editor._library_popup,
		"cell": editor._cell_readout,
	}


func _extra_controls(editor) -> Dictionary:
	return {
		"blueprint_bar": editor._blueprint_name.get_parent(),
		"metadata_bar": editor._author_label.get_parent(),
		"author": editor._blueprint_author,
		"tags": editor._blueprint_tags,
		"library_check": editor._library_check,
		"lib_repair": editor._library_popup.get_meta("repair"),
		"lib_close": editor._library_popup.get_meta("close"),
	}


func _capture_texts(editor) -> Dictionary:
	return {
		"palette": str(editor._palette_label.text),
		"language": str(editor._language_label.text),
		"stats": str(editor._stats_label.text),
		"status": str(editor._status_label.text),
		"help": str(editor._help_label.text),
		"save": str(editor._save_button.text),
		"load": str(editor._load_button.text),
		"library": str(editor._library_button.text),
		"new": str(editor._new_button.text),
		"back": str(editor._back_button.text),
		"name_placeholder": str(editor._blueprint_name.placeholder_text),
		"help_label": str(editor._help_label.text),
	}


func _capture_state(editor) -> Dictionary:
	var stats: Dictionary = editor._core.editor_volume_stats()
	var mirror_cells: Array = editor._mirror_expand([Vector3i(1, 2, 3)])
	return {
		"grid_on": editor._grid_on,
		"grid_visible": editor._grid.is_grid_visible(),
		"grid_parent": editor._grid.get_parent(),
		"volume_children": editor._volume_root.get_child_count(),
		"volume_transform": editor._volume_root.transform,
		"camera_transform": editor._camera.global_transform,
		"line_mode": editor._line_mode,
		"active_brush": editor._active_brush,
		"active_material": editor._active_material,
		"active_prop": editor._active_prop,
		"mirror_x": editor._mirror_x,
		"mirror_z": editor._mirror_z,
		"mirror_cells": mirror_cells,
		"history": editor._history.size(),
		"redo": editor._redo.size(),
		"solid": int(stats.get("solid_voxels", -1)),
		"quads": int(stats.get("last_mesh_quads", -1)),
	}


func _check_state_preserved(editor, phase: String) -> void:
	var state := _capture_state(editor)
	for key in _baseline_state:
		_check(state[key] == _baseline_state[key], "%s.state_%s" % [phase, key])
	_check(state["grid_parent"] == _en_grid_parent, phase + ".grid_parent")
	_check(state["volume_children"] == 0, phase + ".volume_children")
	_check(state["mirror_cells"] == [
		Vector3i(1, 2, 3), Vector3i(158, 2, 156),
		Vector3i(158, 2, 3), Vector3i(1, 2, 156),
	], phase + ".mirror_semantics")


func _check_direction(editor, phase: String, direction: String) -> void:
	var expected := Control.LAYOUT_DIRECTION_RTL \
		if direction == "rtl" else Control.LAYOUT_DIRECTION_LTR
	_check(editor.ui_direction() == direction, phase + ".ui_direction")
	_check(editor._ui_root.layout_direction == expected, phase + ".root_dir")
	var controls := _controls(editor)
	for key in SHELL_CONTROLS:
		var control = controls[key]
		if control is Control:
			if key == "blueprint_name":
				_check(not control.is_layout_rtl(), "%s.%s_input_ltr" % [phase, key])
			else:
				_check(control.is_layout_rtl() == (direction == "rtl"),
					"%s.%s_inherit" % [phase, key])
		else:
			_check(false, "%s.%s_missing" % [phase, key])


func _check_mirrored(editor, phase: String) -> void:
	var width: float = editor._ui_root.size.x
	var controls := _controls(editor)
	for key in MIRRORED_CONTROLS:
		var now := _rect(controls[key])
		_check(now.size.x > 0.0, "%s.%s_rect" % [phase, key])
		_check(_mirrored_x(_baseline[key], now, width), "%s.%s_mirrored" % [phase, key])
		_check(_inside_horizontal(now, width), "%s.%s_inside" % [phase, key])
	for key in CENTERED_CONTROLS:
		var now := _rect(controls[key])
		_check(_sym_x(now, width), "%s.%s_centered" % [phase, key])
		_check(_inside_horizontal(now, width), "%s.%s_inside" % [phase, key])
	var extras := _extra_controls(editor)
	for key in _baseline_extra:
		var now := _rect(extras[key])
		_check(_inside_horizontal(now, width), "%s.%s_inside" % [phase, key])
		if key in ["blueprint_bar", "metadata_bar"]:
			_check(_sym_x(now, width), "%s.%s_centered" % [phase, key])
		else:
			_check(_mirrored_x(_baseline_extra[key], now, width),
				"%s.%s_mirrored" % [phase, key])
	_check(_rect(extras["lib_repair"]).position.x > _rect(extras["lib_close"]).position.x,
		phase + ".library_actions_reversed")
	# Side-specific spot checks.
	_check(_rect(controls["palette"]).position.x > width * 0.5, phase + ".palette_right")
	_check(_rect(controls["chips"]).position.x > width * 0.5, phase + ".chips_right")
	_check(_rect(controls["snap"]).position.x > width * 0.5, phase + ".snap_right")
	_check(_rect(controls["language"]).position.x > width * 0.5, phase + ".language_right")
	_check(_rect(controls["stats"]).end.x < width * 0.5, phase + ".stats_left")
	_check(_rect(controls["room"]).end.x < width * 0.5, phase + ".room_left")
	_check(_rect(controls["history"]).end.x < width * 0.5, phase + ".history_left")
	_check(_rect(controls["help"]).position.x > width * 0.5, phase + ".help_right")
	_check(_sym_x(_rect(controls["status"]), width), phase + ".status_centered")


func _check_modals(editor, phase: String) -> void:
	_check(editor._help._root.layout_direction == Control.LAYOUT_DIRECTION_RTL, phase + ".help_root")
	_check(editor._onboarding._root.layout_direction == Control.LAYOUT_DIRECTION_RTL, phase + ".onboarding_root")
	_check(editor._objectives.layout_direction == Control.LAYOUT_DIRECTION_RTL, phase + ".objectives_root")
	for dialog_name in DIALOGS:
		var dialog = editor.get(dialog_name)
		_check(dialog != null, "%s.%s_missing" % [phase, dialog_name])
		if dialog == null:
			continue
		_check(dialog.get_layout_direction() == Window.LAYOUT_DIRECTION_RTL,
			"%s.%s_dir" % [phase, dialog_name])
		var child_controls: Array = dialog.get_children(true)
		var checked_child := false
		for child in child_controls:
			if child is Control:
				_check(child.is_layout_rtl(), "%s.%s_child_rtl" % [phase, dialog_name])
				checked_child = true
				break
		_check(checked_child, "%s.%s_children" % [phase, dialog_name])
	if editor._snap_step_option != null:
		var popup: Window = editor._snap_step_option.get_popup()
		_check(popup.get_layout_direction() == Window.LAYOUT_DIRECTION_RTL,
			phase + ".snap_popup_dir")


func _check_modal_focus_and_centering(editor, phase: String) -> void:
	var width: float = editor._ui_root.size.x
	# Help overlay: centered panel, mirrored footer buttons, keyboard/pad ring.
	editor._open_help()
	await _frames(1)
	_check(editor._help.is_open(), phase + ".help_open")
	_check(editor._help._filter_edit.has_focus(), phase + ".help_focus")
	_check(editor._help._filter_edit.text == "", phase + ".help_filter_empty")
	_check(editor._help.handle_action("ui_right"), phase + ".help_right")
	_check(editor._help.focus_owner_path().ends_with("ShowObjectives"),
		phase + ".help_focus_show")
	_check(editor._help.handle_action("ui_right"), phase + ".help_right2")
	_check(editor._help.focus_owner_path().ends_with("ResetObjectives"),
		phase + ".help_focus_reset")
	var help_rect := _rect(editor._help._panel)
	_check(_inside_horizontal(help_rect, width), phase + ".help_inside")
	_check(absf(help_rect.get_center().x - width * 0.5) <= 1.5, phase + ".help_centered")
	_check(_rect(editor._help._show_objectives).position.x
		> _rect(editor._help._reset_objectives).position.x,
		phase + ".help_buttons_mirrored")
	_check(editor._help.handle_key(KEY_ESCAPE), phase + ".help_esc")
	_check(not editor._help.is_open(), phase + ".help_closed")

	# Onboarding card: primary focus, centered panel, mirrored button row.
	_check(editor._onboarding.open(), phase + ".onboarding_open")
	await _frames(1)
	_check(editor._onboarding._root.layout_direction == Control.LAYOUT_DIRECTION_RTL,
		phase + ".onboarding_open_rtl")
	_check(editor._onboarding.primary_focused(), phase + ".onboarding_focus")
	var onboarding_rect := _rect(editor._onboarding._panel)
	_check(_inside_horizontal(onboarding_rect, width), phase + ".onboarding_inside")
	_check(absf(onboarding_rect.get_center().x - width * 0.5) <= 1.5,
		phase + ".onboarding_centered")
	_check(_rect(editor._onboarding._controls).position.x
		> _rect(editor._onboarding._primary).position.x,
		phase + ".onboarding_buttons_mirrored")
	_check(editor._onboarding.handle_key(KEY_ESCAPE), phase + ".onboarding_esc")
	_check(not editor._onboarding.is_open(), phase + ".onboarding_closed")

	# Objectives card: centered, mirrored buttons, focus/cancel acceptance.
	_check(editor._show_objectives(), phase + ".objectives_open")
	await _frames(1)
	_check(editor._objectives.layout_direction == Control.LAYOUT_DIRECTION_RTL,
		phase + ".objectives_open_rtl")
	_check(editor._objectives.dismiss_focused(), phase + ".objectives_focus")
	var objectives_rect := _rect(editor._objectives._panel)
	_check(_inside_horizontal(objectives_rect, width), phase + ".objectives_inside")
	_check(absf(objectives_rect.get_center().x - width * 0.5) <= 1.5,
		phase + ".objectives_centered")
	_check(_rect(editor._objectives._minimize).position.x
		> _rect(editor._objectives._dismiss).position.x,
		phase + ".objectives_buttons_mirrored")
	_check(editor._objectives.handle_action("ui_cancel"), phase + ".objectives_cancel")
	_check(not editor._objectives.is_open(), phase + ".objectives_closed")


func _check_main_pad(editor, phase: String) -> void:
	var pad: Dictionary = editor.gamepad_action("ui_cancel")
	_check(str(pad["focus"]) == "palette", phase + ".pad_reset")
	pad = editor.gamepad_action("ui_right")
	_check(str(pad["focus"]) == "stats", phase + ".pad_stats")
	pad = editor.gamepad_action("ui_right")
	_check(str(pad["focus"]) == "name", phase + ".pad_name")
	pad = editor.gamepad_action("ui_accept")
	_check(bool(pad["name_focus"]) and editor._blueprint_name.has_focus(),
		phase + ".pad_accept_name")
	pad = editor.gamepad_action("ui_cancel")
	_check(str(pad["focus"]) == "palette" and not bool(pad["active"]),
		phase + ".pad_cancel")
	editor._blueprint_name.release_focus()


func _check_readouts(editor, phase: String) -> void:
	_check(editor._cell_readout.text_direction == Control.TEXT_DIRECTION_LTR,
		phase + ".cell_text_ltr")
	_check(editor._stats_label.text_direction == Control.TEXT_DIRECTION_LTR,
		phase + ".stats_text_ltr")
	for name in ["_blueprint_name", "_blueprint_author", "_blueprint_tags"]:
		var field: LineEdit = editor.get(name)
		_check(field.layout_direction == Control.LAYOUT_DIRECTION_LTR,
			"%s.%s_layout_ltr" % [phase, name])
		_check(field.text_direction == Control.TEXT_DIRECTION_LTR,
			"%s.%s_text_ltr" % [phase, name])
	var stats_text := str(editor._stats_label.text)
	_check(stats_text.contains("0") and not stats_text.contains("{"), phase + ".stats_numeric")
	_check(not editor._status_label.text.contains("!base."), phase + ".status_no_leak")
	_check(not editor._palette_label.text.contains("!base."), phase + ".palette_no_leak")
	_check(not editor._help_label.text.contains("!base."), phase + ".help_no_leak")


func _check_pseudo_text(editor, phase: String) -> void:
	var window_title := str(editor._i18n.t("base.editor.window.title"))
	_check(window_title.contains("\u2067") and window_title.contains("\u2069"),
		phase + ".title_bidi")
	_check(str(editor._language_label.text).contains("\u2067"),
		phase + ".language_bidi")
	_check(str(editor._palette_label.text).contains("\u2067"),
		phase + ".palette_bidi")
	_check(str(editor._help_label.text).contains("\u2067"),
		phase + ".help_bidi")
	_check(str(editor._stats_label.text).contains("\u2067"),
		phase + ".stats_bidi")
	_check(str(editor._save_button.text).contains("\u2067"),
		phase + ".save_bidi")
	_check(str(editor._history_label.text).contains("\u2067"),
		phase + ".history_bidi")
	_check(str(editor._room_panel_label.text).contains("\u2067"),
		phase + ".room_bidi")
	_check(str(editor._blueprint_name.placeholder_text).contains("\u2067"),
		phase + ".placeholder_bidi")
	_check(str(editor._language_label.text) != str(_baseline_text["language"]),
		phase + ".language_changed")
	_check(_no_leak(str(editor._language_label.text)), phase + ".language_no_leak")
	_check(_no_leak(str(editor._help_label.text)), phase + ".help_no_leak")
	_check(_no_leak(str(editor._palette_label.text)), phase + ".palette_no_leak")
	# Numeric/token runs survive the pseudo table.
	editor._status("base.editor.status.saved", ["River House", "blake3:0123456789abcdef"])
	_check(str(editor._status_label.text).contains("River House"),
		phase + ".status_param")
	_check(str(editor._status_label.text).contains("blake3:0123456789abcdef"),
		phase + ".status_hash")
	_check(str(editor._status_label.text).contains("\u2067"),
		phase + ".status_bidi")
	_check(str(editor._stats_label.text).contains("0"), phase + ".stats_digit")
	# Palette chip text keeps its key number token.
	var chips: Array = editor.palette_chip_snapshot()
	_check(chips.size() == 9, phase + ".chip_count")
	if not chips.is_empty():
		var chip_text := str(chips[0].get("text", ""))
		_check(chip_text.contains("1") and chip_text.contains("\u2067"),
			phase + ".chip_bidi_number")


func _snapshot_a11y(editor) -> Dictionary:
	var snap: Dictionary = editor.accessibility_snapshot()
	return snap.get("entries", {})


func _check_a11y(editor, phase: String, compare_baseline: bool) -> void:
	var entries := _snapshot_a11y(editor)
	var required := [
		"title", "palette", "stats", "status", "language", "help",
		"blueprint_name", "blueprint_author", "blueprint_tags",
		"library", "save", "load", "room_panel", "room_text", "history",
	]
	for key in required:
		var entry: Dictionary = entries.get(key, {})
		_check(not str(entry.get("name", "")).strip_edges().is_empty(),
			"%s.a11y_name_%s" % [phase, key])
		_check(not str(entry.get("description", "")).strip_edges().is_empty(),
			"%s.a11y_desc_%s" % [phase, key])
		_check(str(entry.get("description", "")).length() <= 200,
			"%s.a11y_bound_%s" % [phase, key])
		if compare_baseline:
			var base: Dictionary = _baseline_a11y.get(key, {})
			_check(str(entry.get("name", "")) == str(base.get("name", ""))
				and str(entry.get("description", "")) == str(base.get("description", "")),
				"%s.a11y_same_%s" % [phase, key])
	_check(editor._a11y_no_leak(editor.accessibility_snapshot()), phase + ".a11y_no_leak")


func _check_layout(editor, phase: String, width: float, expect_rtl_side := false) -> void:
	var controls := _controls(editor)
	for key in LAYOUT_CONTROLS:
		var control: Control = controls[key]
		_check(control != null, "%s.%s_missing" % [phase, key])
		if control == null:
			continue
		_check(control.get_combined_minimum_size().x <= control.size.x + 0.5,
			"%s.%s_width" % [phase, key])
		_check(_inside_horizontal(control.get_global_rect(), width),
			"%s.%s_inside" % [phase, key])
	if expect_rtl_side:
		_check(_rect(controls["palette"]).position.x > width * 0.5,
			phase + ".palette_right")
		_check(_rect(controls["stats"]).end.x < width * 0.5,
			phase + ".stats_left")
		_check(_rect(controls["room"]).end.x < width * 0.5,
			phase + ".room_left")
		_check(_rect(controls["history"]).end.x < width * 0.5,
			phase + ".history_left")
		_check(_rect(controls["help"]).end.x > width * 0.5,
			phase + ".help_right")


func _check_i18n_parity() -> void:
	var en := EditorI18n.new("en")
	var de := EditorI18n.new("de")
	var en_keys := en.keys("en")
	var de_keys := de.keys("de")
	_check(en_keys.size() == de_keys.size(), "i18n.key_count")
	_check(en.missing_keys("en", "de").is_empty(), "i18n.missing_de")
	_check(de.missing_keys("de", "en").is_empty(), "i18n.missing_en")
	var placeholders_ok := true
	for key in en_keys:
		if EditorI18n.placeholders(en.raw(key, "en")) != EditorI18n.placeholders(de.raw(key, "de")):
			placeholders_ok = false
			break
	_check(placeholders_ok, "i18n.placeholders")
	_check(en.direction() == "ltr" and de.direction() == "ltr", "i18n.en_de_ltr")
	_check(EditorI18n.direction_for("ar") == "rtl"
		and EditorI18n.direction_for("he_IL") == "rtl"
		and EditorI18n.direction_for("en") == "ltr", "i18n.direction_for")
	_check(LanguagePacks.direction("ar") == "rtl"
		and LanguagePacks.direction("he_IL") == "rtl", "i18n.rtl_table")
	en.set_direction_override("rtl")
	_check(en.direction() == "rtl", "i18n.override_rtl")
	en.set_direction_override("")
	_check(en.direction() == "ltr", "i18n.override_clear")
	var missing_ok := true
	for key in en_keys:
		if not _pseudo.has(key):
			missing_ok = false
			break
	_check(missing_ok, "i18n.pseudo_keys")
	_check(_pseudo.size() == en_keys.size(), "i18n.pseudo_count")


func _run() -> void:
	_load_pseudo()
	_check_i18n_parity()
	root.size = VIEWPORT
	MenuSettings.apply_ui_scale(1.0)
	await _frames(1)

	_editor = EditorScene.instantiate()
	root.add_child(_editor)
	await _frames(2)
	# Normal boot may open the first-run card; close it without chaining.
	if _editor._onboarding != null and _editor._onboarding.is_open():
		_editor._onboarding.close()
	if _editor._objectives != null and _editor._objectives.is_open():
		_editor._objectives.close()
	await _frames(2)

	# Deterministic non-default tool/grid state that RTL must not touch.
	_editor._i18n.set_locale("en")
	_editor._i18n.set_direction_override("")
	_editor._i18n.set_override_table({})
	_editor._apply_locale(false)
	_editor._set_grid(true)
	_editor._select_material(2)
	_editor._toggle_line_mode()
	_editor._toggle_mirror("x")
	_editor._toggle_mirror("z")
	_editor._status("base.editor.status.saved", ["River House", "blake3:0123456789abcdef"])
	_editor._room_panel.visible = true
	_editor._refresh_room_panel()
	_editor._library_popup.visible = true
	await _frames(2)

	# --- EN baseline: LTR layout, rects, labels, and tool state -----------
	_check(_editor.ui_direction() == "ltr", "en.ui_direction")
	_check(_editor._ui_root.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"en.root_dir")
	var en_controls := _controls(_editor)
	for key in SHELL_CONTROLS:
		_check(en_controls[key] != null, "en.%s_missing" % key)
		_check(not en_controls[key].is_layout_rtl(), "en.%s_dir" % key)
		_baseline[key] = _rect(en_controls[key])
		_check(_baseline[key].size.x > 0.0, "en.%s_rect" % key)
	_baseline_text = _capture_texts(_editor)
	_baseline_state = _capture_state(_editor)
	var extras := _extra_controls(_editor)
	for key in extras:
		_baseline_extra[key] = _rect(extras[key])
	_baseline_a11y = _snapshot_a11y(_editor)
	_check(_rect(extras["lib_repair"]).position.x
		< _rect(extras["lib_close"]).position.x, "en.library_actions_order")
	_check_a11y(_editor, "en", false)
	_en_grid_parent = _editor._grid.get_parent()
	_check(_en_grid_parent == _editor, "en.grid_parent")
	_check(not _editor._grid.is_ancestor_of(_editor._volume_root)
		and not _editor._volume_root.is_ancestor_of(_editor._grid),
		"en.grid_separate")
	_check(_rect(en_controls["palette"]).position.x < 32.0, "en.palette_left")
	_check(_rect(en_controls["stats"]).end.x > _editor._ui_root.size.x - 32.0,
		"en.stats_right")
	_check(_rect(en_controls["history"]).end.x > _editor._ui_root.size.x - 32.0,
		"en.history_right")
	_check(_rect(en_controls["room"]).end.x > _editor._ui_root.size.x - 32.0,
		"en.room_right")
	_check(_rect(en_controls["help"]).position.x < 32.0, "en.help_left")
	_check(_rect(_editor._library_popup).size.x > 0.0, "en.library_popup_rect")
	_check(_editor._snap_toggle.text == "Snap", "en.snap_text")
	_check_state_preserved(_editor, "en")
	_check_layout(_editor, "en_100", _editor._ui_root.size.x)
	_check_readouts(_editor, "en")

	# --- direction-only RTL: exact anchor mirroring and state preservation --
	_editor._i18n.set_direction_override("rtl")
	_editor._apply_locale(false)
	await _frames(2)
	_check_direction(_editor, "rtl", "rtl")
	_check_mirrored(_editor, "rtl")
	_check(_baseline_text["palette"] == str(_editor._palette_label.text),
		"rtl.palette_text_unchanged")
	_check(_baseline_text["language"] == str(_editor._language_label.text),
		"rtl.language_text_unchanged")
	_check(_baseline_text["help"] == str(_editor._help_label.text),
		"rtl.help_text_unchanged")
	_check_state_preserved(_editor, "rtl")
	_check_a11y(_editor, "rtl", true)
	_check_modals(_editor, "rtl")
	await _check_modal_focus_and_centering(_editor, "rtl")
	_check_main_pad(_editor, "rtl")
	_check_state_preserved(_editor, "rtl_after_pad")

	# --- pseudo-RTL text: bidi-safe, numeric/input LTR, 100%/150% layout ---
	_editor._i18n.set_override_table(_pseudo)
	_editor._apply_locale(false)
	await _frames(2)
	_check_direction(_editor, "pseudo", "rtl")
	_check_pseudo_text(_editor, "pseudo")
	_check_readouts(_editor, "pseudo")
	_check_a11y(_editor, "pseudo", false)
	_check_layout(_editor, "pseudo_100", _editor._ui_root.size.x, true)
	MenuSettings.apply_ui_scale(1.5)
	await _frames(3)
	_check(_editor._ui_root.layout_direction == Control.LAYOUT_DIRECTION_RTL,
		"scale150.root_dir")
	_check_layout(_editor, "pseudo_150", _editor._ui_root.size.x, true)
	_check_state_preserved(_editor, "scale150")
	MenuSettings.apply_ui_scale(1.0)
	await _frames(3)

	# --- switch back to EN: exact LTR restore; DE stays LTR ---------------
	_editor._i18n.set_override_table({})
	_editor._i18n.set_direction_override("")
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	_editor._status("base.editor.status.saved", ["River House", "blake3:0123456789abcdef"])
	await _frames(2)
	_check(_editor.ui_direction() == "ltr", "switch.ui_direction")
	_check(_editor._ui_root.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"switch.root_dir")
	var restored := _controls(_editor)
	for key in SHELL_CONTROLS:
		var restored_rect := _rect(restored[key])
		var en_rect: Rect2 = _baseline[key]
		_check(absf(restored_rect.position.x - en_rect.position.x) <= 0.5
			and absf(restored_rect.position.y - en_rect.position.y) <= 0.5
			and absf(restored_rect.size.x - en_rect.size.x) <= 0.5
			and absf(restored_rect.size.y - en_rect.size.y) <= 0.5,
			"switch.%s_restored" % key)
		_check(not restored[key].is_layout_rtl(), "switch.%s_dir" % key)
	var restored_texts := _capture_texts(_editor)
	for key in _baseline_text:
		_check(str(restored_texts[key]) == str(_baseline_text[key]),
			"switch.text_%s" % key)
	_check_modals_ltr(_editor)
	_check_state_preserved(_editor, "switch")
	_check_layout(_editor, "en_restored_100", _editor._ui_root.size.x)

	_editor._i18n.set_locale("de")
	_editor._apply_locale(false)
	await _frames(2)
	_check(_editor.ui_direction() == "ltr", "de.ui_direction")
	_check(_editor._ui_root.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"de.root_dir")
	_check(str(_editor._language_label.text) != str(_baseline_text["language"]),
		"de.language_changed")
	_check(_editor._snap_toggle.text == "Raster", "de.snap_text")
	_check(_no_leak(str(_editor._help_label.text)), "de.help_no_leak")
	_check_layout(_editor, "de_100", _editor._ui_root.size.x)
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	await _frames(2)
	_check_state_preserved(_editor, "final")

	# --- read-only: state restored and no accidental modal left open -------
	_check(not _editor._help.is_open(), "final.help_closed")
	_check(not _editor._onboarding.is_open(), "final.onboarding_closed")
	_check(not _editor._objectives.is_open(), "final.objectives_closed")
	_check(_en_grid_parent == _editor._grid.get_parent(), "final.grid_parent")

	_editor.queue_free()
	await _frames(1)
	MenuSettings.apply_ui_scale(1.0)
	_report()


func _check_modals_ltr(editor) -> void:
	_check(editor._help._root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "switch.help_ltr")
	_check(editor._onboarding._root.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"switch.onboarding_ltr")
	_check(editor._objectives.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"switch.objectives_ltr")
	for dialog_name in DIALOGS:
		var dialog = editor.get(dialog_name)
		_check(dialog != null and dialog.get_layout_direction() == Window.LAYOUT_DIRECTION_LTR,
			"switch.%s_ltr" % dialog_name)
	if editor._snap_step_option != null:
		_check(editor._snap_step_option.get_popup().get_layout_direction()
			== Window.LAYOUT_DIRECTION_LTR, "switch.snap_popup_ltr")


func _report() -> void:
	if _failures.is_empty():
		print("RTL_EDITOR status=ok checks=%d root=1 mirror=1 modals=1 state=1 pad=1 layout=1 switch=1 readonly=1 i18n=1" % _checks)
		quit(0)
	else:
		var sample := ", ".join(_failures)
		push_error("RTL editor smoke failed: %s" % sample)
		print("RTL_EDITOR status=error checks=%d failures=%d problem=%s" % [
			_checks, _failures.size(), sample])
		quit(1)
