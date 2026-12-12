extends SceneTree

## Headless RTL groundwork contract (docs/16 §11c, docs/101).
##
## Covers:
## - `LanguagePacks.direction()`: `ar`/`he`/`fa`/`ur` and regions are rtl,
##   `en`/`de` and unknown codes are ltr;
## - a pack `direction` field wins over the closed table, in both directions,
##   and an invalid value is skipped;
## - the pseudo-RTL table carries bidi controls and reversed word order;
## - the covered root containers report RTL layout direction and the two
##   hand-positioned surfaces mirror to the opposite edge;
## - the covered rows do not clip at 100% or 150% UI scale.
##
## Run it with:
##   godot --headless --path godot --script res://rtl_layout_smoke.gd \
##     -- --pseudo-rtl=/path/to/pseudo_rtl.json
##
## `scripts/smoke_rtl_layout.sh` builds the JSON with
## `scripts/check_pseudo_locale.py --rtl` and asserts the marker:
##   RTL_LAYOUT status=ok checks=N dir=1 mirror=1 fallback=1 pseudo=1

const LanguagePacks = preload("res://language_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiDirection = preload("res://ui_direction.gd")

const SMOKE_PACK_DIR := "rtl_layout_smoke_packs"
const VIEWPORT := Vector2i(1280, 720)
const ROW_KEYS := [
	["LanguageRow", "base.ui.menu.settings.language"],
	["VolumeRow", "base.ui.menu.settings.volume"],
	["UiScaleRow", "base.ui.menu.settings.ui_scale"],
	["SensitivityRow", "base.ui.menu.settings.sensitivity"],
]

var _status := "ok"
var _checks := 0
var _pseudo: Dictionary = {}
var _ui_root: Control
var _containers: Array = []
var _rows: Array = []
var _labels: Array = []
var _hand_panel: PanelContainer
var _hand_status: Label
var _panel_before := Rect2()
var _status_before := Rect2()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var pseudo_path := _arg_value(OS.get_cmdline_user_args(), "--pseudo-rtl=")
	_check_direction_resolver()
	_check_pack_loader()
	_load_pseudo(pseudo_path)
	root.size = VIEWPORT
	_build_ui()

	# Let the tree resolve the full-rect layout before measuring.
	await process_frame
	await process_frame

	MenuSettings.apply_ui_scale(1.0)
	await process_frame
	# LTR reference positions for the two hand-positioned surfaces.
	_panel_before = _hand_panel.get_global_rect()
	_status_before = _hand_status.get_global_rect()
	_apply_rtl()
	await process_frame
	await process_frame
	_check_direction()
	await _check_mirror(1.0)
	_check_rows("scale_100")

	MenuSettings.apply_ui_scale(1.5)
	await process_frame
	await process_frame
	await _check_mirror(1.5)
	_check_rows("scale_150")

	MenuSettings.apply_ui_scale(1.0)
	_cleanup()
	await process_frame

	if _status == "ok":
		print("RTL_LAYOUT status=ok checks=%d dir=1 mirror=1 fallback=1 pseudo=1" % _checks)
		quit(0)
	else:
		push_error("RTL layout smoke failed: %s" % _status)
		print("RTL_LAYOUT status=error checks=%d problem=%s" % [_checks, _status])
		quit(1)


func _check(condition: bool, problem: String) -> void:
	_checks += 1
	if not condition and _status == "ok":
		_status = problem


func _arg_value(args: PackedStringArray, prefix: String) -> String:
	for arg in args:
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func _check_direction_resolver() -> void:
	for code in ["ar", "ar_SA", "he", "he_IL", "fa", "fa_IR", "ur", "ur_PK"]:
		_check(LanguagePacks.direction(code) == "rtl", "dir_rtl_" + code)
	_check(LanguagePacks.direction("en") == "ltr", "dir_en")
	_check(LanguagePacks.direction("de") == "ltr", "dir_de")
	_check(LanguagePacks.direction("de_DE") == "ltr", "dir_de_de")
	_check(LanguagePacks.direction("zz") == "ltr", "dir_unknown")
	_check(LanguagePacks.direction("") == "ltr", "dir_empty")


func _check_pack_loader() -> void:
	var dir := OS.get_user_data_dir().path_join(SMOKE_PACK_DIR)
	_remove_dir_tree(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	_write_pack(dir.path_join("he.json"), {
		"code": "he",
		"direction": "ltr",
		"keys": {"base.ui.menu.title": "עברית"},
	})
	_write_pack(dir.path_join("fr.json"), {
		"code": "fr",
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "Français"},
	})
	_write_pack(dir.path_join("bad.json"), {
		"code": "zz",
		"direction": "sideways",
		"keys": {"base.ui.menu.title": "Broken"},
	})

	var loaded := LanguagePacks.load_all(dir)
	var packs: Array = loaded.get("packs", [])
	var skipped: Array = loaded.get("skipped", [])
	_check(packs.size() == 2, "pack_count")
	_check(skipped.size() == 1, "pack_skip")
	_check(LanguagePacks.direction("he", packs) == "ltr", "pack_override_rtl_to_ltr")
	_check(LanguagePacks.direction("fr", packs) == "rtl", "pack_override_ltr_to_rtl")
	_check(LanguagePacks.direction("ar", packs) == "rtl", "pack_keeps_table")
	_check(LanguagePacks.direction("zz", packs) == "ltr", "pack_invalid_falls_back")

	WorldI18n.set_language_pack_dir(dir)
	_check(WorldI18n.pack_count() == 2, "runtime_pack_count")
	_check(WorldI18n.direction_for("he") == "ltr", "runtime_pack_override")
	_check(WorldI18n.direction_for("fr") == "rtl", "runtime_pack_rtl")
	WorldI18n.set_language_pack_dir("")


func _write_pack(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data))
	file.close()


func _load_pseudo(path: String) -> void:
	_check(not path.is_empty(), "pseudo_path")
	if path.is_empty() or not FileAccess.file_exists(path):
		_check(false, "pseudo_file")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(parsed is Dictionary, "pseudo_table")
	if not (parsed is Dictionary):
		return
	_pseudo = parsed
	var sample := str(_pseudo.get("base.ui.menu.title", ""))
	_check(not sample.is_empty(), "pseudo_sample")
	_check(sample.begins_with("\u2067") and sample.ends_with("\u2069"), "pseudo_bidi")
	_check(sample.contains("\u200f"), "pseudo_rlm")
	_check(sample.contains("«") and sample.contains("»"), "pseudo_marker")
	# The subtitle has several words, so its translated marker proves the
	# generator reversed the words rather than only accenting them.
	var subtitle := str(_pseudo.get("base.ui.menu.subtitle", ""))
	_check(
		subtitle.contains("shéll pré-pródúctíón · búíldér cítý Vóxél"),
		"pseudo_reversed"
	)


func _text(key: String) -> String:
	return str(_pseudo.get(key, key))


func _build_ui() -> void:
	_ui_root = Control.new()
	_ui_root.name = "RtlRoot"
	root.add_child(_ui_root)
	_ui_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	background.color = Color(0.06, 0.08, 0.11)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui_root.add_child(background)

	var margin := MarginContainer.new()
	margin.name = "RtlMargin"
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 24)
	_ui_root.add_child(margin)

	var column := VBoxContainer.new()
	column.name = "RtlColumn"
	column.add_theme_constant_override("separation", 12)
	margin.add_child(column)

	var title := Label.new()
	title.name = "Title"
	title.text = _text("base.ui.menu.title")
	title.add_theme_font_size_override("font_size", 32)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(title)
	_labels.append(title)

	var subtitle := Label.new()
	subtitle.name = "Subtitle"
	subtitle.text = _text("base.ui.menu.subtitle")
	subtitle.add_theme_font_size_override("font_size", 15)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(subtitle)
	_labels.append(subtitle)

	for entry in ROW_KEYS:
		var row_name: String = entry[0]
		var key: String = entry[1]
		var row := HBoxContainer.new()
		row.name = row_name
		row.custom_minimum_size = Vector2(0, 34)
		column.add_child(row)
		var label := Label.new()
		label.name = "Label"
		label.text = _text(key)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(label)
		_labels.append(label)
		var option := OptionButton.new()
		option.name = "Value"
		option.custom_minimum_size = Vector2(140, 0)
		option.add_item(_text(key))
		row.add_child(option)
		_rows.append(row)

	_containers = [_ui_root, margin, column]

	# Representative hand-positioned surfaces: a top-left panel and a
	# bottom-right status line. The RTL root flips both anchors.
	_hand_panel = PanelContainer.new()
	_hand_panel.name = "HandPanel"
	_hand_panel.anchor_left = 0.0
	_hand_panel.anchor_right = 0.0
	_hand_panel.anchor_top = 0.0
	_hand_panel.anchor_bottom = 0.0
	_hand_panel.offset_left = 16.0
	_hand_panel.offset_right = 236.0
	_hand_panel.offset_top = 16.0
	_hand_panel.offset_bottom = 72.0
	_ui_root.add_child(_hand_panel)
	var panel_label := Label.new()
	panel_label.text = _text("base.ui.menu.title")
	_hand_panel.add_child(panel_label)

	_hand_status = Label.new()
	_hand_status.name = "HandStatus"
	_hand_status.anchor_left = 1.0
	_hand_status.anchor_right = 1.0
	_hand_status.anchor_top = 1.0
	_hand_status.anchor_bottom = 1.0
	_hand_status.offset_left = -236.0
	_hand_status.offset_right = -16.0
	_hand_status.offset_top = -44.0
	_hand_status.offset_bottom = -16.0
	_hand_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hand_status.text = _text("base.ui.menu.title")
	_ui_root.add_child(_hand_status)


func _apply_rtl() -> void:
	UiDirection.apply_roots(_containers, "rtl")
	# `UiDirection.mirror_anchors` is the fallback for a control that stays
	# outside an RTL root. Unit-check it on a detached probe so the engine's
	# automatic anchor mirroring cannot mask a regression.
	var probe := Control.new()
	probe.anchor_left = 0.0
	probe.anchor_right = 0.0
	probe.offset_left = 16.0
	probe.offset_right = 96.0
	UiDirection.mirror_anchors(probe)
	_check(
		is_equal_approx(probe.anchor_left, 1.0)
		and is_equal_approx(probe.anchor_right, 1.0)
		and is_equal_approx(probe.offset_left, -96.0)
		and is_equal_approx(probe.offset_right, -16.0),
		"mirror_helper"
	)
	probe.free()


func _check_direction() -> void:
	for container in _containers:
		var control: Control = container
		_check(
			control.layout_direction == Control.LAYOUT_DIRECTION_RTL,
			"layout_direction_" + str(control.name)
		)
	_check(LanguagePacks.direction("de") == "ltr", "fallback_de")
	_check(LanguagePacks.direction("zz") == "ltr", "fallback_unknown")


func _check_mirror(scale: float) -> void:
	await process_frame
	var panel_rect := _hand_panel.get_global_rect()
	var status_rect := _hand_status.get_global_rect()
	var width := _ui_root.size.x
	# Anchored children follow the root's RTL layout direction: the top-left
	# panel lands on the right, the bottom-right status lands on the left.
	_check(
		panel_rect.position.x > width * 0.5
		and panel_rect.end.x <= width + 0.5,
		"mirror_panel_rect_%.1f" % scale
	)
	_check(
		status_rect.end.x < width * 0.5 and status_rect.position.x >= -0.5,
		"mirror_status_rect_%.1f" % scale
	)
	if scale <= 1.0:
		_check(panel_rect.position.x > _panel_before.position.x, "mirror_panel_moved")
		_check(status_rect.end.x < _status_before.end.x, "mirror_status_moved")


func _check_rows(phase: String) -> void:
	var width := _ui_root.size.x
	for label in _labels:
		var label_control: Control = label
		_check(
			label_control.get_combined_minimum_size().x <= label_control.size.x + 0.5,
			phase + "_label_width_" + str(label_control.name)
		)
	for row in _rows:
		var row_control: Control = row
		_check(
			row_control.get_combined_minimum_size().x <= row_control.size.x + 0.5,
			phase + "_row_width_" + str(row_control.name)
		)
		var rect := row_control.get_global_rect()
		_check(
			rect.position.x >= -0.5 and rect.end.x <= width + 0.5,
			phase + "_row_outside_" + str(row_control.name)
		)
		for child in row_control.get_children():
			if not (child is Control):
				continue
			var child_control: Control = child
			var child_rect := child_control.get_global_rect()
			_check(
				child_rect.position.x >= -0.5 and child_rect.end.x <= width + 0.5,
				phase + "_child_outside_" + str(row_control.name) + "_" + str(child_control.name)
			)


func _cleanup() -> void:
	if _ui_root != null and is_instance_valid(_ui_root):
		_ui_root.queue_free()
	_remove_dir_tree(OS.get_user_data_dir().path_join(SMOKE_PACK_DIR))


func _remove_dir_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var child := path.path_join(name)
		if dir.current_is_dir():
			_remove_dir_tree(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
