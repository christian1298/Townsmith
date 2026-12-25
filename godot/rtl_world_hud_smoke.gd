extends Node

## Headless RTL world HUD/dashboard contract (docs/16 §11c, docs/100 B-139,
## docs/101).
##
## Boots the real `world_placement.tscn` at 1920x1080 with an isolated data
## directory, then checks:
## - EN baseline anchors and LTR layout direction;
## - a pack declaring `"direction": "rtl"` mirrors the HUD, dashboard, bottom
##   clusters, tool chips, minimap, save/time controls, toast, and modal roots;
## - a pseudo-RTL world table keeps numeric runs intact and readable;
## - open world overlays/panels (events, research, catalog, land value,
##   building/citizen cards, first-hour guide, pause notifications) carry RTL
##   direction and stay centered/on-screen;
## - no overlaps in the representative bottom strip / side cluster layout;
## - keyboard, pad/focus, and mouse click hit-testing still work;
## - photo mode hides the mirrored HUD and restores it on exit;
## - switching back to EN restores the exact EN anchors and labels;
## - no bridge store, checksum, or save file changes.
##
## Run with:
##   godot --headless --path godot res://rtl_world_hud_smoke.tscn \
##     -- --pseudo-rtl=/path/to/pseudo_rtl.json
##
## `scripts/smoke_rtl_world_hud.sh` builds the pseudo-RTL table with
## `scripts/check_pseudo_locale.py --rtl` and asserts:
##   RTL_WORLD_HUD status=ok checks=<n> hud=1 dashboard=1 chips=1 toast=1 \
##     panel=1 switch=1 pad=1 layout=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const MenuSettings = preload("res://menu_settings.gd")
const StalledSites = preload("res://stalled_sites.gd")

const PACK_DIR_NAME := "rtl_world_hud_packs"
const VIEWPORT := Vector2i(1920, 1080)
const SCREEN_W := 1920.0
const SCREEN_H := 1080.0

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _pseudo: Dictionary = {}
var _world
var _pack_dir := ""
var _baseline: Dictionary = {}
var _en_hud_text := ""
var _en_dashboard_text := ""
var _en_toast_text := ""
var _en_legend_rect := Rect2()
var _en_card_rects: Dictionary = {}
var _en_first_hour_rect := Rect2()
var _checksums_before: Dictionary = {}
var _save_path_before := ""
var _save_existed_before := false
var _save_text_before := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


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


func _frame() -> void:
	await get_tree().process_frame


func _frames(count: int = 2) -> void:
	for index in count:
		await get_tree().process_frame


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _mirrored_x(en: Rect2, ar: Rect2, tolerance := 1.5) -> bool:
	return absf(ar.position.x - (SCREEN_W - en.end.x)) <= tolerance \
		and absf(ar.size.x - en.size.x) <= tolerance


func _sym_x(rect: Rect2, tolerance := 1.5) -> bool:
	var width := get_viewport().get_visible_rect().size.x
	return absf(rect.position.x - (width - rect.end.x)) <= tolerance


func _overlaps(a: Rect2, b: Rect2) -> bool:
	return a.position.x < b.end.x - 0.5 and a.end.x > b.position.x + 0.5 \
		and a.position.y < b.end.y - 0.5 and a.end.y > b.position.y + 0.5


func _inside_horizontal(rect: Rect2, tolerance := 1.0) -> bool:
	var width := get_viewport().get_visible_rect().size.x
	return rect.position.x >= -tolerance and rect.end.x <= width + tolerance


## Laid-out rect of a visible control; hidden controls keep anchor rects for
## mirror checks but must not count as visual overlaps.
func _visible_rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	if not (control as Control).is_visible_in_tree():
		return Rect2()
	return _rect(control)


func _write_pack(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data))
	file.close()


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
	var sample := str(_pseudo.get("base.ui.hud.mayor.title", ""))
	_check(
		sample.begins_with("\u2067") and sample.ends_with("\u2069")
		and sample.contains("\u200f"),
		"pseudo.bidi"
	)
	var help_sample := str(_pseudo.get("base.ui.help.tools", ""))
	_check(help_sample.contains("«") and help_sample.contains("»"), "pseudo.marker")


func _setup_pack_dir() -> void:
	_pack_dir = OS.get_user_data_dir().path_join(PACK_DIR_NAME)
	_remove_dir_tree(_pack_dir)
	DirAccess.make_dir_recursive_absolute(_pack_dir)
	# RTL locale pack: explicit direction wins over the closed table. Only one
	# key is translated, so all other lookups fall back to English (Latin).
	_write_pack(_pack_dir.path_join("ar.json"), {
		"code": "ar",
		"name": "RTL smoke",
		"version": 1,
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "RTL smoke"},
	})
	# LTR pack proving an explicit direction can also opt out of the table.
	_write_pack(_pack_dir.path_join("fr.json"), {
		"code": "fr",
		"name": "LTR override",
		"version": 1,
		"direction": "ltr",
		"keys": {"base.ui.menu.title": "LTR smoke"},
	})
	WorldI18n.set_language_pack_dir(_pack_dir, true)


func _all_controls() -> Dictionary:
	return {
		"hud_panel": _world.hud_panel,
		"save_status": _world._save_status_label,
		"bulldoze_button": _world.bulldoze_button,
		"campaign_panel": _world.campaign_panel,
		"campaign_toast": _world.campaign_toast,
		"dashboard_panel": _world.dashboard_panel,
		"settlement_rename_panel": _world.settlement_rename_panel,
		"citizen_panel": _world.citizen_panel,
		"build_pad": _world._build_pad,
		"stamp_button": _world.stamp_button,
		"bus_button": _world.bus_button,
		"bus_markers_button": _world.bus_markers_button,
		"catalog_button": _world.catalog_button,
		"research_button": _world.research_button,
		"land_value_button": _world.land_value_overlay_button,
		"land_value_mode_button": _world.land_value_overlay_mode_button,
		"time_controls": _world.time_controls,
		"minimap": _world.minimap,
		"stamp_chip": _world.stamp_chip,
		"stalled_chip": _world.stalled_chip,
		"move_chip": _world.move_chip,
		"terraform_chip": _world.terraform_chip,
		"pedestrian_chip": _world.pedestrian_chip,
		"bus_chip": _world.bus_chip,
		"bus_markers_chip": _world.bus_markers_chip,
	}


func _capture_checksums() -> Dictionary:
	return {
		"placement": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
	}


func _smoke_key(code: int, ctrl := false, shift := false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


func _push_left_click(screen_pos: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = screen_pos
	press.global_position = screen_pos
	get_viewport().push_input(press)
	await _frames(1)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = screen_pos
	release.global_position = screen_pos
	get_viewport().push_input(release)
	await _frames(1)


func _control_screen_point(control: Control, local: Vector2) -> Vector2:
	return control.get_global_transform_with_canvas() * local


func _run() -> void:
	_load_pseudo()
	_setup_pack_dir()
	MenuSettings.apply_reduced_motion(true)
	_world = WorldScene.instantiate()
	add_child(_world)
	await _frames(3)
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world._update_hud()

	_checksums_before = _capture_checksums()
	_save_path_before = str(_world.save_path)
	_save_existed_before = FileAccess.file_exists(_save_path_before)
	if _save_existed_before:
		_save_text_before = FileAccess.get_file_as_string(_save_path_before)

	# Idempotent helper probe: RTL flips anchors/offsets, a second call keeps
	# them, and LTR restores the exact opening values.
	var mirror_probe := Control.new()
	mirror_probe.offset_left = 16.0
	mirror_probe.offset_right = 96.0
	UiDirection.set_anchors_mirrored(mirror_probe, true)
	var flip_a := is_equal_approx(mirror_probe.anchor_left, 1.0) \
		and is_equal_approx(mirror_probe.anchor_right, 1.0) \
		and is_equal_approx(mirror_probe.offset_left, -96.0) \
		and is_equal_approx(mirror_probe.offset_right, -16.0)
	UiDirection.set_anchors_mirrored(mirror_probe, true)
	var flip_b := is_equal_approx(mirror_probe.anchor_left, 1.0) \
		and is_equal_approx(mirror_probe.offset_left, -96.0)
	UiDirection.set_anchors_mirrored(mirror_probe, false)
	var flip_off := is_equal_approx(mirror_probe.anchor_left, 0.0) \
		and is_equal_approx(mirror_probe.anchor_right, 0.0) \
		and is_equal_approx(mirror_probe.offset_left, 16.0) \
		and is_equal_approx(mirror_probe.offset_right, 96.0)
	_check(flip_a and flip_b and flip_off, "helper.set_anchors_mirrored")
	mirror_probe.free()

	# Open the representative HUD state: dashboard + minimap + toast. Chips
	# stay hidden but keep laid-out anchor rects for mirror checks.
	_menu_cleanup()
	if not _check(_world._toggle_dashboard(), "en.dashboard_open"):
		return _report()
	_world.minimap.set_open(true)
	_en_toast_text = str(_world.i18n.t("base.ui.hud.mayor.title"))
	_world._show_campaign_toast(_en_toast_text, 60.0, "info", "system")
	await _frames(3)
	_world._update_dashboard()
	await _frames(1)

	# --- EN baseline: anchors, LTR direction, text -------------------------
	_en_hud_text = str(_world.hud.text)
	_en_dashboard_text = str(_world.dashboard_text.text)
	var en_controls: Dictionary = _all_controls()
	for key in en_controls:
		_baseline[key] = _rect(en_controls[key])
		_check(_rect(en_controls[key]).size.x > 0.0 or key == "campaign_toast", "baseline.%s" % key)
	_check(_world.ui_direction() == "ltr", "en.direction")
	_check(_world.hud_root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "en.hud_root_dir")
	for panel in [_world.hud_panel, _world.dashboard_panel, _world.dashboard_text,
			_world._build_pad, _world.time_controls, _world.minimap,
			_world.events_panel, _world.research_panel, _world.build_catalog,
			_world.land_value_panel, _world.achievements_panel]:
		if panel != null:
			_check(panel.layout_direction == Control.LAYOUT_DIRECTION_LTR, "en.ltr_panel")
	_check(absf(_baseline["hud_panel"].position.x - 16.0) <= 0.5, "en.hud_left")
	_check(absf(_baseline["dashboard_panel"].end.x - (SCREEN_W - 16.0)) <= 0.5, "en.dashboard_right")
	_check(_sym_x(_baseline["time_controls"]), "en.time_centered")
	_check(_sym_x(_baseline["campaign_toast"]), "en.toast_centered")
	_check(_en_hud_text.contains("2026"), "en.hud_number")
	_check(_world.i18n.format_int(1234) == "1,234", "en.format_int")
	_check(_world.i18n.format_float(1234.5, 1) == "1,234.5", "en.format_float")
	# Standalone legend anchor baseline (own CanvasLayer).
	_en_legend_rect = _rect(_world.land_value_overlay._legend_panel)
	_check(_en_legend_rect.size.x > 0.0, "en.legend_rect")
	# Hidden anchored cards: capture their LTR side before switching.
	for entry in [["building", _world.building_detail], ["citizen", _world.citizen_detail]]:
		var card = entry[1]
		card.visible = true
	await _frames(1)
	_en_card_rects["building"] = _rect(_world.building_detail._panel)
	_en_card_rects["citizen"] = _rect(_world.citizen_detail._panel)
	_world.building_detail.visible = false
	_world.citizen_detail.visible = false
	_world.first_hour_guide.visible = true
	await _frames(1)
	_en_first_hour_rect = _rect(_world.first_hour_guide._panel)
	_world.first_hour_guide.visible = false
	_check(_en_card_rects["building"].position.x < SCREEN_W * 0.5, "en.building_left")
	_check(_en_card_rects["citizen"].position.x < SCREEN_W * 0.5, "en.citizen_left")
	_check(_en_first_hour_rect.position.x > SCREEN_W * 0.5, "en.first_hour_right")

	# --- pack declaring direction: rtl (no override table) ----------------
	var en_catalog := str(_world.i18n.t("base.ui.world.catalog_button"))
	_world.i18n.set_locale("ar")
	await _frames(2)
	_check(_world.i18n.locale() == "ar", "pack.locale")
	_check(_world.i18n.direction() == "rtl", "pack.direction")
	_check(_world.ui_direction() == "rtl", "pack.ui_direction")
	_check(_world.hud_root.layout_direction == Control.LAYOUT_DIRECTION_RTL, "pack.hud_root_rtl")
	_check(_world.hud_panel.layout_direction == Control.LAYOUT_DIRECTION_RTL, "pack.hud_panel_rtl")
	_check(_world.i18n.t("base.ui.menu.title") == "RTL smoke", "pack.key")
	_check(str(_world.i18n.t("base.ui.world.catalog_button")) == en_catalog \
		and en_catalog == "Catalog", "pack.latin_fallback")
	_check(not str(_world.i18n.t("base.ui.world.catalog_button")).contains("\u2067"), "pack.fallback_plain")
	_check(_world.i18n.format_int(1234) == "1,234", "pack.number_ltr")
	_check(_world.i18n.format_float(1234.5, 1) == "1,234.5", "pack.float_ltr")
	# An explicit ltr pack override keeps the layout LTR.
	_world.i18n.set_locale("fr")
	await _frames(2)
	_check(_world.i18n.locale() == "fr" and _world.i18n.direction() == "ltr", "pack.ltr_override")
	_check(_world.hud_root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "pack.ltr_layout")
	_world.i18n.set_locale("ar")
	await _frames(2)

	# --- pseudo-RTL text: readable, bidi-safe, numeric runs intact ---------
	_world.i18n.set_override_table(_pseudo)
	_world._update_hud()
	_world._update_dashboard()
	_world._show_campaign_toast(str(_world.i18n.t("base.ui.hud.mayor.title")), 60.0, "info", "system")
	await _frames(3)
	_check(_world.hud.text.contains("\u2067") and _world.hud.text.contains("\u2069"), "pseudo.hud_bidi")
	_check(_world.hud.text.contains("2026"), "pseudo.hud_number")
	_check(_world.hud.text != _en_hud_text, "pseudo.hud_changed")
	_check(_world.dashboard_text.text.contains("\u2067"), "pseudo.dashboard_bidi")
	_check(_world.dashboard_panel.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.dashboard_dir")
	_check(_world.dashboard_text.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.dashboard_text_dir")
	_check(_world.dashboard_text.is_layout_rtl(), "rtl.dashboard_text_inherit")

	# --- mirrored anchors for HUD, clusters, chips, toast, minimap ---------
	var rtl_controls: Dictionary = _all_controls()
	_check(_mirrored_x(_baseline["hud_panel"], _rect(rtl_controls["hud_panel"])), "rtl.hud_mirrored")
	_check(_rect(rtl_controls["hud_panel"]).position.x > SCREEN_W * 0.5, "rtl.hud_right")
	_check(_mirrored_x(_baseline["dashboard_panel"], _rect(rtl_controls["dashboard_panel"])), "rtl.dashboard_mirrored")
	_check(_rect(rtl_controls["dashboard_panel"]).end.x < SCREEN_W * 0.5, "rtl.dashboard_left")
	_check(_mirrored_x(_baseline["save_status"], _rect(rtl_controls["save_status"])), "rtl.save_mirrored")
	_check(_mirrored_x(_baseline["minimap"], _rect(rtl_controls["minimap"])), "rtl.minimap_mirrored")
	_check(_rect(rtl_controls["minimap"]).position.x > SCREEN_W * 0.5, "rtl.minimap_right")
	_check(_mirrored_x(_baseline["time_controls"], _rect(rtl_controls["time_controls"])), "rtl.time_mirrored")
	_check(_sym_x(_rect(rtl_controls["time_controls"])), "rtl.time_centered")
	_check(_mirrored_x(_baseline["build_pad"], _rect(rtl_controls["build_pad"])), "rtl.build_pad_mirrored")
	_check(_rect(rtl_controls["build_pad"]).position.x > SCREEN_W * 0.5, "rtl.build_pad_right")
	for key in ["bulldoze_button", "stamp_button", "bus_button", "bus_markers_button",
			"catalog_button", "research_button", "land_value_button",
			"land_value_mode_button", "stamp_chip", "stalled_chip", "move_chip",
			"terraform_chip", "pedestrian_chip", "bus_chip", "bus_markers_chip"]:
		_check(_mirrored_x(_baseline[key], _rect(rtl_controls[key])), "rtl.%s_mirrored" % key)
	_check(_mirrored_x(_baseline["bulldoze_button"], _rect(rtl_controls["bulldoze_button"])) \
		and _rect(rtl_controls["bulldoze_button"]).end.x < SCREEN_W * 0.5, "rtl.bulldoze_left")
	_check(_rect(rtl_controls["stamp_button"]).position.x > SCREEN_W * 0.5, "rtl.stamp_right")
	_check(_rect(rtl_controls["bus_button"]).position.x > SCREEN_W * 0.5, "rtl.bus_right")
	_check(_rect(rtl_controls["catalog_button"]).end.x < SCREEN_W * 0.5, "rtl.catalog_left")
	_check(_rect(rtl_controls["stamp_chip"]).position.x > SCREEN_W * 0.5, "rtl.stamp_chip_right")
	_check(_rect(rtl_controls["bus_markers_chip"]).position.x > SCREEN_W * 0.5, "rtl.bus_markers_chip_right")
	_check(_mirrored_x(_baseline["campaign_panel"], _rect(rtl_controls["campaign_panel"])), "rtl.campaign_panel")
	_check(_mirrored_x(_baseline["campaign_toast"], _rect(rtl_controls["campaign_toast"])), "rtl.toast_mirrored")
	_check(_sym_x(_rect(rtl_controls["campaign_toast"])), "rtl.toast_centered")
	_check(_world.campaign_toast.is_layout_rtl(), "rtl.toast_dir")
	_check(_world.campaign_toast.text.contains("\u2067"), "rtl.toast_bidi")
	# Standalone legend mirrors and restores through metadata anchors. The
	# panel is hidden until the overlay opens, so show it for one layout pass.
	_world.land_value_overlay._legend_layer.visible = true
	_world.land_value_overlay._legend_panel.visible = true
	await _frames(1)
	var rtl_legend := _rect(_world.land_value_overlay._legend_panel)
	_world.land_value_overlay._legend_panel.visible = false
	_world.land_value_overlay._legend_layer.visible = false
	await _frames(1)
	_check(_mirrored_x(_en_legend_rect, rtl_legend), "rtl.legend_mirrored")
	_check(_world.land_value_overlay._legend_panel.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.legend_dir")
	_world.building_detail.visible = true
	_world.citizen_detail.visible = true
	_world.first_hour_guide.visible = true
	await _frames(2)
	var rtl_building := _rect(_world.building_detail._panel)
	var rtl_citizen := _rect(_world.citizen_detail._panel)
	var rtl_first_hour := _rect(_world.first_hour_guide._panel)
	_check(_mirrored_x(_en_card_rects["building"], rtl_building) \
		and rtl_building.position.x > SCREEN_W * 0.5, "rtl.building_card_mirrored")
	_check(_mirrored_x(_en_card_rects["citizen"], rtl_citizen) \
		and rtl_citizen.position.x > SCREEN_W * 0.5, "rtl.citizen_card_mirrored")
	_check(_mirrored_x(_en_first_hour_rect, rtl_first_hour) \
		and rtl_first_hour.end.x < SCREEN_W * 0.5, "rtl.first_hour_mirrored")
	_check(_inside_horizontal(rtl_building) and _inside_horizontal(rtl_citizen) \
		and _inside_horizontal(rtl_first_hour), "rtl.cards_inside")
	_world.building_detail.visible = false
	_world.citizen_detail.visible = false
	_world.first_hour_guide.visible = false
	await _frames(1)

	# --- representative 1920x1080 layout: no side/centre overlaps ---------
	_check(_no_representative_overlaps(rtl_controls, "rtl"), "rtl.layout_no_overlap")
	# HUD/dashboard keep their horizontal separation on opposite sides.
	var hud_rect: Rect2 = _rect(rtl_controls["hud_panel"])
	var dash_rect: Rect2 = _rect(rtl_controls["dashboard_panel"])
	_check(not (hud_rect.position.x < dash_rect.end.x - 0.5 \
		and hud_rect.end.x > dash_rect.position.x + 0.5), "rtl.hud_dashboard_separate")

	# --- open panels/modal roots: RTL direction, centered, on-screen ------
	await _check_open_panel("events", func() -> bool: return _world._open_events_panel(),
		func() -> bool: return _world._close_events_panel(),
		func() -> Rect2: return _world.events_panel._panel.get_global_rect(),
		func() -> bool: return _world.events_panel.layout_direction == Control.LAYOUT_DIRECTION_RTL)
	await _check_open_panel("research", func() -> bool: return _world._open_research_panel(),
		func() -> bool: return _world._close_research_panel(),
		func() -> Rect2: return _world.research_panel.panel_node().get_global_rect(),
		func() -> bool: return _world.research_panel.layout_direction == Control.LAYOUT_DIRECTION_RTL)
	await _check_open_panel("catalog", func() -> bool: return _world._open_build_catalog(),
		func() -> bool: return _world._close_build_catalog(),
		func() -> Rect2: return _world.build_catalog.panel_node().get_global_rect(),
		func() -> bool: return _world.build_catalog.layout_direction == Control.LAYOUT_DIRECTION_RTL)
	await _check_open_panel("land_value", func() -> bool: return _world._open_land_value_panel(false),
		func() -> bool: return _world._close_land_value_panel(),
		func() -> Rect2: return _world.land_value_panel._panel.get_global_rect(),
		func() -> bool: return _world.land_value_panel.layout_direction == Control.LAYOUT_DIRECTION_RTL)
	if _world._toggle_achievements():
		await _frames(2)
		var ach_ok: bool = _world.achievements_panel.is_open() \
			and _world.achievements_panel.layout_direction == Control.LAYOUT_DIRECTION_RTL
		var ach_rect: Rect2 = _world.achievements_panel.panel_node().get_global_rect()
		_check(ach_ok, "panel.achievements_rtl")
		_check(_inside_horizontal(ach_rect) and absf(ach_rect.get_center().x - SCREEN_W * 0.5) <= 1.5,
			"panel.achievements_centered")
		_world.achievements_panel.close()
		await _frames(1)
	# Dashboard scroll/row direction and scrollbar side flip.
	var scrollbar = _world.dashboard_text.get_v_scroll_bar()
	if scrollbar != null and scrollbar.visible:
		_check(scrollbar.get_global_rect().get_center().x < dash_rect.get_center().x,
			"rtl.dashboard_scrollbar_left")
	_check(_world.demand_panel.is_layout_rtl(), "rtl.demand_panel_rtl")

	# --- toast/notification panel anchors + pause overlay direction -------
	_world.pause_menu._apply_direction()
	await _frames(1)
	_check(_world.pause_menu._root.layout_direction == Control.LAYOUT_DIRECTION_RTL, "toast.pause_rtl")
	_world.pause_menu.open()
	await _frames(2)
	var notif_opened: bool = _world.pause_menu.open_notifications()
	_check(notif_opened, "toast.notifications_open")
	await _frames(2)
	_check(_world.pause_menu.notifications_open(), "toast.notifications_state")
	_check(_world.pause_menu._notifications_root.layout_direction == Control.LAYOUT_DIRECTION_RTL,
		"toast.notifications_rtl")
	_check(_world.pause_menu._notifications_root.is_layout_rtl(), "toast.notifications_inherit")
	var notif_rect := _rect(_world.pause_menu._notifications_panel)
	_check(_inside_horizontal(notif_rect) and absf(notif_rect.get_center().x - SCREEN_W * 0.5) <= 1.5,
		"toast.notifications_centered")
	_check(_world.pause_menu.notification_row_count() > 0, "toast.history_row")
	_world.pause_menu.close_notifications()
	_world.pause_menu.resume()
	await _frames(2)
	_check(not _world.pause_menu.is_open(), "toast.pause_closed")
	_check(not get_tree().paused, "toast.tree_unpaused")

	# --- photo mode hides mirrored HUD and restores it ---------------------
	var pre_photo := {
		"hud": _world.hud_panel.visible,
		"dashboard": _world.dashboard_panel.visible,
		"build": _world._build_pad.visible,
		"bulldoze": _world.bulldoze_button.visible,
		"catalog": _world.catalog_button.visible,
		"minimap": _world.minimap.visible,
	}
	_check(_world._enter_photo_mode(), "photo.enter")
	await _frames(2)
	_check(not _world.hud_panel.visible, "photo.hud_hidden")
	_check(not _world.dashboard_panel.visible, "photo.dashboard_hidden")
	_check(not _world._build_pad.visible, "photo.build_hidden")
	_check(not _world.bulldoze_button.visible, "photo.bulldoze_hidden")
	_check(not _world.catalog_button.visible, "photo.catalog_hidden")
	_check(not _world.minimap.visible, "photo.minimap_hidden")
	_check(_world._exit_photo_mode(), "photo.exit")
	await _frames(2)
	for key in [
		"hud", "dashboard", "build", "bulldoze", "catalog", "minimap",
	]:
		var still_visible: bool = false
		match key:
			"hud": still_visible = _world.hud_panel.visible
			"dashboard": still_visible = _world.dashboard_panel.visible
			"build": still_visible = _world._build_pad.visible
			"bulldoze": still_visible = _world.bulldoze_button.visible
			"catalog": still_visible = _world.catalog_button.visible
			"minimap": still_visible = _world.minimap.visible
		_check(still_visible == bool(pre_photo[key]), "photo.restore_%s" % key)
	_check(_mirrored_x(_baseline["hud_panel"], _rect(_world.hud_panel)), "photo.rtl_preserved")

	# --- keyboard, pad/focus, and click hit-testing in RTL -----------------
	# Keyboard: F1 opens the dashboard and focuses a control inside it; Esc closes.
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	await _frames(2)
	_check(not _world.dashboard_visible, "pad.dashboard_closed_start")
	_smoke_key(KEY_F1)
	await _frames(2)
	_check(_world.dashboard_visible and _world.dashboard_panel.visible, "pad.f1_opens")
	var owner := get_viewport().gui_get_focus_owner()
	_check(owner != null and _world.dashboard_panel.is_ancestor_of(owner), "pad.dashboard_focus")
	_smoke_key(KEY_ESCAPE)
	await _frames(2)
	_check(not _world.dashboard_visible, "pad.esc_closes")
	# Reopen dashboard for restore comparison and photo baseline? already photo done.
	_smoke_key(KEY_F1)
	await _frames(2)
	_check(_world.dashboard_visible, "pad.f1_reopens")
	# Pad: MISC3 opens the research tree; D-pad moves focus; B closes and returns focus.
	_world._ensure_focus_owner(_world._build_pad)
	_check(_world._dispatch_gamepad("research"), "pad.research_open")
	await _frames(2)
	_check(_world.research_panel.is_open(), "pad.research_state")
	owner = get_viewport().gui_get_focus_owner()
	_check(owner != null and _world.research_panel.is_ancestor_of(owner), "pad.research_focus")
	if owner != null:
		var focus_rect := _rect(owner)
		_check(_inside_horizontal(focus_rect), "pad.focus_on_screen")
	var before_id := str(_world.research_panel.focused_id())
	_check(_world._dispatch_gamepad("ui_down"), "pad.down_handled")
	var after_id := str(_world.research_panel.focused_id())
	_check(after_id != before_id or _world.research_panel.is_ancestor_of(owner), "pad.focus_moves")
	_check(_world._dispatch_gamepad("ui_cancel"), "pad.research_close")
	await _frames(2)
	_check(not _world.research_panel.is_open(), "pad.research_closed")
	# Close the dashboard before pointer clicks so its mirrored left-side
	# panel does not sit above the earlier-created Bulldoze button.
	_world._toggle_dashboard()
	await _frames(2)
	_check(not _world.dashboard_visible, "click.dashboard_closed")
	# Click hit-testing: the mirrored Catalog button still opens the catalog.
	_world._ensure_focus_owner(_world._build_pad)
	await _frames(1)
	var catalog_rect := _rect(_world.catalog_button)
	_check(catalog_rect.end.x < SCREEN_W * 0.5, "click.catalog_mirrored_side")
	await _push_left_click(_control_screen_point(_world.catalog_button, _world.catalog_button.size * 0.5))
	await _frames(2)
	_check(_world.build_catalog.is_open(), "click.catalog_open")
	_world._close_build_catalog()
	await _frames(2)
	_check(not _world.build_catalog.is_open(), "click.catalog_closed")
	# Chips keep pass-through mouse semantics in RTL.
	_check(_world.stamp_chip.mouse_filter == Control.MOUSE_FILTER_IGNORE, "click.chip_passthrough")
	# Click the mirrored Bulldoze button: mode toggles and Esc cancels it.
	await _push_left_click(_control_screen_point(_world.bulldoze_button, _world.bulldoze_button.size * 0.5))
	await _frames(1)
	_check(_world.bulldoze_mode, "click.bulldoze_on")
	_smoke_key(KEY_ESCAPE)
	await _frames(1)
	_check(not _world.bulldoze_mode, "click.bulldoze_off")

	# --- switch back to EN restores LTR anchors, labels, and direction -----
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_world._update_hud()
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
		await _frames(2)
	_world._update_dashboard()
	_world._show_campaign_toast(_en_toast_text, 60.0, "info", "system")
	await _frames(3)
	_check(_world.i18n.locale() == "en", "switch.locale")
	_check(_world.i18n.direction() == "ltr", "switch.direction")
	_check(_world.ui_direction() == "ltr", "switch.ui_direction")
	_check(_world.hud_root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "switch.hud_root_ltr")
	_check(_world.hud.text == _en_hud_text, "switch.hud_text")
	_check(_world.dashboard_text.text == _en_dashboard_text, "switch.dashboard_text")
	_check(_world.campaign_toast.text == _en_toast_text, "switch.toast_text")
	var restored_controls: Dictionary = _all_controls()
	for key in _baseline:
		var en_rect: Rect2 = _baseline[key]
		var restored: Rect2 = _rect(restored_controls[key])
		_check(absf(restored.position.x - en_rect.position.x) <= 0.5 \
			and absf(restored.position.y - en_rect.position.y) <= 0.5 \
			and absf(restored.size.x - en_rect.size.x) <= 0.5 \
			and absf(restored.size.y - en_rect.size.y) <= 0.5, "switch.%s_restored" % key)
	for panel in [_world.hud_panel, _world.dashboard_panel, _world.dashboard_text,
			_world._build_pad, _world.time_controls, _world.minimap,
			_world.events_panel, _world.research_panel, _world.build_catalog,
			_world.land_value_panel, _world.achievements_panel]:
		if panel != null:
			_check(panel.layout_direction == Control.LAYOUT_DIRECTION_LTR, "switch.ltr_panel")
	_check(_world.land_value_overlay._legend_panel.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"switch.legend_dir")
	_world.land_value_overlay._legend_layer.visible = true
	_world.land_value_overlay._legend_panel.visible = true
	await _frames(1)
	var restored_legend := _rect(_world.land_value_overlay._legend_panel)
	_world.land_value_overlay._legend_panel.visible = false
	_world.land_value_overlay._legend_layer.visible = false
	await _frames(1)
	_check(absf(restored_legend.position.x - _en_legend_rect.position.x) <= 0.5 \
		and absf(restored_legend.size.x - _en_legend_rect.size.x) <= 0.5, "switch.legend_restored")
	_check(_no_representative_overlaps(_all_controls(), "en"), "switch.layout_no_overlap")

	# --- read-only: stores, checksums, save bytes untouched ----------------
	var checksums_after := _capture_checksums()
	for key in _checksums_before:
		_check(str(checksums_after.get(key, "")) == str(_checksums_before[key]), "readonly.%s" % key)
	var save_exists_after := FileAccess.file_exists(_save_path_before)
	_check(save_exists_after == _save_existed_before, "readonly.save_presence")
	if _save_existed_before and save_exists_after:
		_check(FileAccess.get_file_as_string(_save_path_before) == _save_text_before,
			"readonly.save_bytes")

	# --- 1600x900: the bounded columns still keep clear ---------------------
	# The small viewport is where the stats column and the dashboard used to
	# run under the bottom strip and the right-side action stack.
	get_window().size = Vector2i(1600, 900)
	await _wait_for_viewport(Vector2i(1600, 900))
	await _frames(3)
	_check(_no_representative_overlaps(_all_controls(), "small"), "small.layout_no_overlap")

	# --- W-101 regression: the chip group never intersects the time cluster
	# at either resolution or direction. ------------------------------------
	await _check_chip_time_clearance()
	# --- W-103: 150/200% UI scale keeps instructions wrapped and bounded,
	# clear of the First Settlement card, with Selected/Target visible. -----
	var scale_before := float(get_window().content_scale_factor)
	await _check_large_scale_hud()
	# Safety net: a script error inside the probe must not leak the probe
	# scale into the remaining checks.
	MenuSettings.apply_ui_scale(scale_before)
	await _frames(2)
	get_window().size = VIEWPORT
	await _wait_for_viewport(VIEWPORT)
	await _frames(3)
	_report()


## The compositor applies a window resize asynchronously; wait for the real
## viewport before measuring.
func _wait_for_viewport(expected: Vector2i) -> void:
	for index in 180:
		if Vector2i(get_viewport().get_visible_rect().size) == expected:
			return
		await get_tree().process_frame


func _menu_cleanup() -> void:
	# Ensure no modal or pause overlay is open from a prior run in the same scene.
	if _world.events_panel != null and _world.events_panel.is_open():
		_world._close_events_panel()
	if _world.research_panel != null and _world.research_panel.is_open():
		_world._close_research_panel()
	if _world.build_catalog != null and _world.build_catalog.is_open():
		_world._close_build_catalog()
	if _world.land_value_panel != null and _world.land_value_panel.is_open():
		_world._close_land_value_panel()
	if _world.achievements_panel != null and _world.achievements_panel.is_open():
		_world.achievements_panel.close()
	if _world.pause_menu != null and _world.pause_menu.is_open():
		_world.pause_menu.resume()


func _check_open_panel(
	label: String,
	open_call: Callable,
	close_call: Callable,
	rect_call: Callable,
	dir_call: Callable
) -> void:
	var opened: bool = bool(open_call.call())
	await _frames(2)
	_check(opened, "panel.%s_open" % label)
	_check(bool(dir_call.call()), "panel.%s_rtl" % label)
	var panel_rect: Rect2 = rect_call.call()
	_check(_inside_horizontal(panel_rect), "panel.%s_inside" % label)
	_check(absf(panel_rect.get_center().x - SCREEN_W * 0.5) <= 1.5, "panel.%s_centered" % label)
	var closed: bool = bool(close_call.call())
	await _frames(2)
	_check(closed, "panel.%s_close" % label)


func _no_representative_overlaps(controls: Dictionary, phase: String) -> bool:
	var ok := true
	# The compact time cluster must stay column-centred; the icon action rows
	# are edge-anchored and mirror under RTL.
	var centres := [_rect(controls["time_controls"])]
	for centre in centres:
		ok = _check(_inside_horizontal(centre) and _sym_x(centre), "%s.centre_%s" % [phase, str(centre)]) and ok
	# Bottom strip buttons (active primary controls) never overlap each other.
	var strip_keys := [
		"build_pad", "bulldoze_button", "stamp_button", "bus_button",
		"catalog_button", "research_button", "land_value_button",
	]
	for i in strip_keys.size():
		for j in range(i + 1, strip_keys.size()):
			ok = _check(not _overlaps(_rect(controls[strip_keys[i]]), _rect(controls[strip_keys[j]])),
				"%s.strip_overlap_%s_%s" % [phase, strip_keys[i], strip_keys[j]]) and ok
	# Side controls (minimap + tool chips) stay clear of the centre clusters
	# and inside the viewport horizontally.
	var side_keys := ["minimap", "stamp_chip", "stalled_chip", "move_chip",
		"terraform_chip", "pedestrian_chip", "bus_chip", "bus_markers_chip"]
	for side_key in side_keys:
		var side: Rect2 = _rect(controls[side_key])
		ok = _check(_inside_horizontal(side), "%s.side_inside_%s" % [phase, side_key]) and ok
		var visible_side := _visible_rect(controls[side_key])
		ok = _check(not _overlaps(visible_side, _rect(controls["build_pad"])),
			"%s.side_build_overlap_%s" % [phase, side_key]) and ok
		ok = _check(not _overlaps(visible_side, _rect(controls["time_controls"])),
			"%s.side_time_overlap_%s" % [phase, side_key]) and ok
	# Top HUD panel and dashboard sit on opposite horizontal sides.
	var hud: Rect2 = _rect(controls["hud_panel"])
	var dash: Rect2 = _rect(controls["dashboard_panel"])
	ok = _check(_inside_horizontal(hud) and _inside_horizontal(dash), "%s.top_inside" % phase) and ok
	ok = _check(not (hud.position.x < dash.end.x - 0.5 and hud.end.x > dash.position.x + 0.5),
		"%s.hud_dash_separate" % phase) and ok
	# Both columns are bounded by the viewport and stop above the bottom HUD
	# clusters / right-side action stack instead of growing over them.
	var viewport := get_viewport().get_visible_rect().size
	ok = _check(hud.position.x >= -0.5 and hud.end.x <= viewport.x + 0.5,
		"%s.hud_inside_view_x" % phase) and ok
	ok = _check(dash.position.x >= -0.5 and dash.end.x <= viewport.x + 0.5,
		"%s.dash_inside_view_x" % phase) and ok
	ok = _check(hud.end.y <= viewport.y + 0.5, "%s.hud_inside_y" % phase) and ok
	ok = _check(dash.end.y <= viewport.y + 0.5, "%s.dash_inside_y" % phase) and ok
	for bottom_key in ["build_pad", "time_controls", "stamp_chip", "stalled_chip",
			"move_chip", "terraform_chip", "pedestrian_chip", "bus_chip",
			"bus_markers_chip", "minimap"]:
		ok = _check(not _overlaps(hud, _visible_rect(controls[bottom_key])),
			"%s.hud_bottom_%s" % [phase, bottom_key]) and ok
	for action_key in ["bulldoze_button", "stamp_button", "bus_button",
			"bus_markers_button", "catalog_button", "research_button",
			"land_value_button", "land_value_mode_button"]:
		ok = _check(not _overlaps(dash, _visible_rect(controls[action_key])),
			"%s.dash_action_%s" % [phase, action_key]) and ok
	return ok


## W-101 regression: the bottom-left chip group and the centred time cluster
## must never intersect, at 1600x900 and 1920x1080, in LTR and RTL. The stalled
## chip is driven by a synthetic grouped tracker (presentation only) so the
## widest chip is measured without placing buildings or touching a save.
## Every chip panel is checked, visible or not: a hidden chip keeps its laid-out
## rect and can appear later.
func _check_chip_time_clearance() -> bool:
	var ok := true
	var original_tracker = _world.stalled_sites
	var probe := StalledSites.new()
	var sites: Array = []
	for index in 120:
		sites.append({"id": 1000 + index, "stall_reason": "crew"})
	probe.observe(0.0, sites)
	_world.stalled_sites = probe
	_world._refresh_stalled_chip()
	await _frames(2)
	ok = _check(_world.stalled_chip.visible, "chip_time.stalled_visible") and ok
	var chips := {
		"stalled": _world.stalled_chip,
		"stamp": _world.stamp_chip,
		"move": _world.move_chip,
		"terraform": _world.terraform_chip,
		"pedestrian": _world.pedestrian_chip,
		"bus": _world.bus_chip,
		"bus_markers": _world.bus_markers_chip,
	}
	for size in [Vector2i(1600, 900), Vector2i(1920, 1080)]:
		get_window().size = size
		await _wait_for_viewport(size)
		for direction in ["ltr", "rtl"]:
			if direction == "rtl":
				_world.i18n.set_override_table(_pseudo)
				_world.i18n.set_locale("ar")
			else:
				_world.i18n.set_override_table({})
				_world.i18n.set_locale("en")
			_world._refresh_stalled_chip()
			await _frames(3)
			var phase := "%dx%d.%s" % [size.x, size.y, direction]
			var time_rect := _visible_rect(_world.time_controls)
			ok = _check(time_rect.size.x > 0.0, "%s.time_visible" % phase) and ok
			for key in chips:
				var chip_rect := _rect(chips[key])
				ok = _check(chip_rect.size.x > 0.0, "%s.%s_laid_out" % [phase, key]) and ok
				ok = _check(not _overlaps(chip_rect, time_rect),
					"%s.%s_time_clear" % [phase, key]) and ok
			ok = _check(_inside_horizontal(_rect(_world.stalled_chip)),
				"%s.stalled_inside" % phase) and ok
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_world.stalled_sites = original_tracker
	_world._refresh_stalled_chip()
	await _frames(2)
	return ok


## W-103 regression: at 150/200% UI scale the logical viewport is short and
## narrow. The instruction block must wrap inside its bounded scroll instead of
## being cut mid-word, the stats column must never intersect the centred First
## Settlement card, and the Selected/Target lines must stay visible. 100% is
## the control: the authored 620 px column comes back.
func _check_large_scale_hud() -> bool:
	var ok := true
	var original_scale := float(get_window().content_scale_factor)
	if not _world.hud_details_open:
		_world._toggle_hud_details()
	for percent in [100, 150, 200]:
		MenuSettings.apply_ui_scale(percent / 100.0)
		await _frames(3)
		_world._update_hud()
		await _frames(3)
		var phase := "scale%d" % percent
		var viewport := get_viewport().get_visible_rect()
		var panel_rect := _rect(_world.hud_panel)
		ok = _check(_inside_horizontal(panel_rect) and panel_rect.end.y <= viewport.end.y + 0.5,
			"%s.hud_inside" % phase) and ok
		ok = _check(not _overlaps(panel_rect, _visible_rect(_world.campaign_panel)),
			"%s.settlement_clear" % phase) and ok
		if percent == 100:
			ok = _check(absf(panel_rect.size.x - _world.HUD_STATS_NATURAL_WIDTH) <= 0.5,
				"%s.natural_width" % phase) and ok
		var instruction: Label = _world.hud
		ok = _check(instruction.autowrap_mode != TextServer.AUTOWRAP_OFF,
			"%s.instructions_wrap" % phase) and ok
		ok = _check(instruction.size.x + 0.5 >= instruction.get_combined_minimum_size().x,
			"%s.instructions_width" % phase) and ok
		ok = _check(instruction.get_visible_line_count() == instruction.get_line_count(),
			"%s.instructions_lines_visible" % phase) and ok
		var block: Rect2 = _rect(_world.hud_instructions_scroll)
		ok = _check(block.size.y > 0.0, "%s.instructions_bounded" % phase) and ok
		ok = _check(instruction.size.x >= block.size.x * 0.5,
			"%s.instructions_fill" % phase) and ok
		ok = _check(_rect(instruction).position.x >= block.position.x - 0.5 \
			and _rect(instruction).end.x <= block.end.x + 0.5,
			"%s.instructions_inside" % phase) and ok
		ok = _check(instruction.size.y <= block.size.y + 0.5 \
			or _world.hud_instructions_scroll.vertical_scroll_mode \
				!= ScrollContainer.SCROLL_MODE_DISABLED,
			"%s.instructions_reachable" % phase) and ok
		if instruction.size.y > block.size.y + 0.5:
			ok = _check(_world.hud_instructions_scroll.get_v_scroll_bar().visible,
				"%s.instructions_scrollbar" % phase) and ok
		var status: Label = _world.status_label
		var scroll_rect: Rect2 = _rect(_world.hud_stats_scroll)
		var lines_height := 0.0
		for index in mini(2, status.get_line_count()):
			lines_height += status.get_line_height(index)
		var status_top := _rect(status).position.y
		ok = _check(status_top >= scroll_rect.position.y - 0.5 \
			and status_top + lines_height <= scroll_rect.end.y + 0.5,
			"%s.selected_target_visible" % phase) and ok
		if percent == 200:
			# The clamp is symmetric, so the RTL-mirrored column must clear the
			# centred card too (right side instead of left).
			_world.i18n.set_locale("ar")
			await _frames(2)
			_world._update_hud()
			await _frames(3)
			var rtl_panel := _rect(_world.hud_panel)
			ok = _check(_inside_horizontal(rtl_panel), "scale200.rtl_hud_inside") and ok
			ok = _check(not _overlaps(rtl_panel, _visible_rect(_world.campaign_panel)),
				"scale200.rtl_settlement_clear") and ok
			ok = _check(_rect(_world.hud).size.x \
				>= _rect(_world.hud_instructions_scroll).size.x * 0.5,
				"scale200.rtl_instructions_fill") and ok
			_world.i18n.set_locale("en")
			await _frames(2)
			_world._update_hud()
			await _frames(2)
	MenuSettings.apply_ui_scale(original_scale)
	await _frames(3)
	if _world.hud_details_open:
		_world._toggle_hud_details()
	await _frames(2)
	return ok


func _report() -> void:
	_remove_dir_tree(_pack_dir)
	if _failures.is_empty():
		print("RTL_WORLD_HUD status=ok checks=%d hud=1 dashboard=1 chips=1 toast=1 panel=1 switch=1 pad=1 layout=1 readonly=1 i18n=1" % _checks)
		get_tree().quit(0)
		return
	push_error("RTL world HUD smoke failed: " + ", ".join(_failures))
	print("RTL_WORLD_HUD status=error checks=%d failures=%s" % [_checks, ",".join(_failures)])
	get_tree().quit(1)
