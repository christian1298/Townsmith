extends Node

## Headless HUD theme contract (docs/13 §7.1/§7.2, docs/102 §4.2).
##
## Boots the real `world_placement.tscn` at 1920x1080 with an isolated data
## directory and checks that the CanvasLayer HUD follows the active theme mode:
## - in Dark, every HUD surface resolves to the dark tokens;
## - after a live switch to Light and then High contrast (the same
##   `UiTheme.apply_mode()` the Settings row previews), the next HUD refresh
##   recolours the stats panel, chips, buttons, toast/status lines, time
##   cluster, F1 dashboard, and minimap frame without a restart, and every
##   surface differs from its dark value;
## - the layout rects (HUD column, dashboard, time cluster, minimap, build
##   strip, chips) are identical in every mode, and the #1269 column bound plus
##   the #1272 chip/time clearance still hold;
## - the HUD/minimap contrast rows clear WCAG AA in every theme mode;
## - switching back to Dark restores the exact opening colours;
## - no bridge store, checksum, or save file changes.
##
## Run with:
##   godot --headless --path godot res://hud_light_smoke.tscn
##
## `scripts/smoke_hud_light.sh` runs it twice under isolated XDG directories
## and asserts:
##   HUD_LIGHT status=ok checks=<n> hud=1 chips=1 time=1 minimap=1 toast=1 \
##     switch=1 hc=1 layout=1 contrast=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const Design = preload("res://ui_theme.gd")
const ContrastAudit = preload("res://contrast_audit.gd")

const VIEWPORT := Vector2i(1920, 1080)

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _world
var _dark_colors: Dictionary = {}
var _dark_rects: Dictionary = {}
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


func _frame() -> void:
	await get_tree().process_frame


func _frames(count: int = 2) -> void:
	for index in count:
		await get_tree().process_frame


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _overlaps(a: Rect2, b: Rect2) -> bool:
	return a.position.x < b.end.x - 0.5 and a.end.x > b.position.x + 0.5 \
		and a.position.y < b.end.y - 0.5 and a.end.y > b.position.y + 0.5


func _capture_checksums() -> Dictionary:
	return {
		"placement": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
	}


## The HUD surfaces this contract owns: name -> [node, theme item, stylebox?].
func _surfaces() -> Dictionary:
	return {
		"hud_panel": [_world.hud_panel, "panel", true],
		"hud_text": [_world.hud, "font_color", false],
		"hud_status": [_world.status_label, "font_color", false],
		"hud_save_status": [_world._save_status_label, "font_color", false],
		"hud_modal": [_world.modal_label, "font_color", false],
		"hud_bulldoze": [_world.bulldoze_label, "font_color", false],
		"hud_road_width": [_world.road_width_label, "font_color", false],
		"stat_scroll_grabber": [
			_world.hud_stats_scroll.theme.get_stylebox("grabber", "VScrollBar"), "", true
		],
		"stamp_chip": [_world.stamp_chip, "panel", true],
		"stamp_chip_label": [_world.stamp_chip_label, "font_color", false],
		"stalled_chip": [_world.stalled_chip, "panel", true],
		"move_chip": [_world.move_chip, "panel", true],
		"terraform_chip": [_world.terraform_chip, "panel", true],
		"pedestrian_chip": [_world.pedestrian_chip, "panel", true],
		"bus_chip": [_world.bus_chip, "panel", true],
		"bus_markers_chip": [_world.bus_markers_chip, "panel", true],
		"stalled_action": [_world.stalled_action_button, "font_color", false],
		"bulldoze_button": [_world.bulldoze_button, "normal", true],
		"catalog_button": [_world.catalog_button, "font_color", false],
		"build_pad": [_world._build_pad, "font_color", false],
		"toast_text": [_world.campaign_toast, "font_color", false],
		"toast_panel": [_world.campaign_toast, "normal", true],
		"time_panel": [_world.time_controls, "panel", true],
		"time_clock": [_world.time_controls._clock_label, "font_color", false],
		"time_paused": [_world.time_controls._paused_banner, "font_color", false],
		"time_pause_button": [_world.time_controls._pause_button, "font_color", false],
		"minimap_title": [_world.minimap._title, "font_color", false],
		"minimap_hint": [_world.minimap._hint_label, "font_color", false],
		"minimap_layer": [_world.minimap._layer_button, "normal", true],
		"dashboard_panel": [_world.dashboard_panel, "panel", true],
		"dashboard_title": [_world.dashboard_title, "font_color", false],
		"dashboard_index_title": [_world.dashboard_index._title, "font_color", false],
		"dashboard_index_row": [_world.dashboard_index._rows[0], "font_color", false],
		"dashboard_scroll_grabber": [
			_world.dashboard_scroll.theme.get_stylebox("grabber", "VScrollBar"), "", true
		],
	}


## Resolve one surface entry to a Color (stylebox bg/border or theme colour).
func _surface_color(entry: Array) -> Color:
	var node = entry[0]
	var item := str(entry[1])
	var is_style := bool(entry[2])
	if node == null or not is_instance_valid(node):
		return Color.MAGENTA
	if is_style:
		var style: StyleBox = node if node is StyleBox else node.get_theme_stylebox(item)
		if style is StyleBoxFlat:
			return (style as StyleBoxFlat).bg_color
		return Color.MAGENTA
	return node.get_theme_color(item)


## Snapshot every surface colour.
func _capture_colors(out: Dictionary) -> void:
	var surfaces := _surfaces()
	for key in surfaces:
		out[key] = _surface_color(surfaces[key])


func _run() -> void:
	var ui_theme = get_node_or_null("/root/UiTheme")
	_check(ui_theme != null, "autoload.ui_theme")
	ui_theme.apply_mode(Design.MODE_DARK)
	_world = WorldScene.instantiate()
	add_child(_world)
	await _frames(3)
	# Compact icon-first HUD contract: matching icons, hover tooltips, no text labels.
	var compact_buttons: Array = [
		_world.bulldoze_button, _world.catalog_button, _world.research_button,
		_world.land_value_overlay_button, _world.locate_button, _world.heatmap_button,
		_world.bus_button, _world.bus_markers_button, _world.bus_edit_button,
		_world.stamp_button, _world._build_pad, _world.hud_details_button,
		_world.time_controls._pause_button, _world.time_controls._rate_buttons.get(1),
		_world.time_controls._rate_buttons.get(2), _world.time_controls._rate_buttons.get(4),
		_world.time_controls._vote_button,
	]
	for button in compact_buttons:
		var bname: String = str(button.name) if button != null else "null"
		_check(button != null and button.icon != null, "icon.%s" % bname)
		_check(button != null and not str(button.tooltip_text).strip_edges().is_empty(), "tooltip.%s" % bname)
		_check(button != null and str(button.text) == "", "icon_only.%s" % bname)
		var opaque_pixels := 0
		if button != null and button.icon != null:
			var icon_image: Image = button.icon.get_image()
			if icon_image != null and not icon_image.is_empty():
				for iy in range(0, icon_image.get_height(), 4):
					for ix in range(0, icon_image.get_width(), 4):
						if icon_image.get_pixel(ix, iy).a > 0.0:
							opaque_pixels += 1
		_check(opaque_pixels > 0, "icon_pixels.%s" % bname)
	var icon_host = get_node_or_null("/root/UiTheme")
	_check(icon_host != null and icon_host._icon_cache.size() >= compact_buttons.size(), "icon_cache.autoload")
	var compact_bottom: float = _world.hud_panel.offset_bottom
	_check(not _world.hud_stats_scroll.visible, "details.hidden")
	_world._toggle_hud_details()
	await _frames(3)
	_check(_world.hud_stats_scroll.visible, "details.opened")
	_check(_world.hud_panel.offset_bottom > compact_bottom, "details.grown")
	_world._toggle_hud_details()
	await _frames(3)
	_check(not _world.hud_stats_scroll.visible, "details.closed")
	_check(_world.hud_panel.offset_bottom <= compact_bottom + 0.5, "details.restored")
	# Right action rail is one vertical column (shared right-edge x), not a
	# diagonal staircase, and the left tool row shares one baseline.
	var right_rail: Array = [
		_world.bulldoze_button, _world.catalog_button, _world.research_button,
		_world.land_value_overlay_button, _world.locate_button, _world.heatmap_button,
	]
	var rail_x := -1.0
	for button in right_rail:
		var rect := _rect(button)
		if rail_x < 0.0:
			rail_x = rect.position.x
		_check(absf(rect.position.x - rail_x) <= 0.5, "rail_aligned.%s" % str(button.name))
	_check(absf(_rect(_world.land_value_overlay_mode_button).position.x - _rect(_world.land_value_overlay_button).position.x + 46.0) <= 1.0, "rail_mode_left.land_value")
	_check(absf(_rect(_world.heatmap_metric_button).position.x - _rect(_world.heatmap_button).position.x + 46.0) <= 1.0, "rail_metric_left.heatmap")
	var left_row: Array = [_world.bus_button, _world.bus_markers_button, _world.bus_edit_button, _world.stamp_button, _world._build_pad]
	var left_y := _rect(left_row[0]).position.y
	for button in left_row:
		_check(absf(_rect(button).position.y - left_y) <= 0.5, "left_row_aligned.%s" % str(button.name))
	await _frames(3)
	_world.set_process(false)
	_world.i18n.set_locale("en")
	# A visible notification and a modal line exercise the toast/status tones.
	_world._show_campaign_toast("HUD light probe", 60.0, "info", "system")
	_world._set_modal("HUD light probe", false)
	_world._update_hud()
	await _frames(2)

	_checksums_before = _capture_checksums()
	_save_path_before = str(_world.save_path)
	_save_existed_before = FileAccess.file_exists(_save_path_before)
	if _save_existed_before:
		_save_text_before = FileAccess.get_file_as_string(_save_path_before)

	# Keep the representative HUD state: dashboard + minimap open so both
	# bounded columns (#1269) and the time cluster (#1272) are laid out.
	_check(_world._toggle_dashboard(), "dark.dashboard_open")
	_world.minimap.set_open(true)
	await _frames(3)
	_world._update_hud()
	await _frames(2)

	# --- Dark baseline -----------------------------------------------------
	_check(Design.mode() == Design.MODE_DARK, "dark.mode")
	_capture_colors(_dark_colors)
	var dark_expected := {
		"hud_panel": Design.SURFACE,
		"hud_text": Design.TEXT,
		"hud_status": Design.TEXT_MUTED,
		"hud_modal": Design.SUCCESS,
		"hud_bulldoze": Design.DANGER,
		"hud_road_width": Design.TEXT,
		"stamp_chip": Design.SURFACE.lerp(Design.INFO, 0.12),
		"stalled_chip": Design.SURFACE.lerp(Design.ACCENT, 0.12),
		"move_chip": Design.SURFACE.lerp(Design.SUCCESS, 0.12),
		"stalled_action": Design.ACCENT,
		"catalog_button": Design.ACCENT,
		"toast_text": Design.TEXT,
		"toast_panel": Color(Design.SURFACE_RAISED, 0.94),
		"time_panel": Design.SURFACE,
		"time_clock": Design.TEXT,
		"time_paused": Design.ACCENT,
		"minimap_title": Design.TEXT,
		"minimap_hint": Design.TEXT_MUTED,
		"minimap_layer": Design.SURFACE_ALT,
		"stat_scroll_grabber": Design.BORDER_STRONG,
		"dashboard_panel": Design.SURFACE,
		"dashboard_title": Design.TEXT,
		"dashboard_index_title": Design.TEXT,
		"dashboard_index_row": Design.TEXT,
		"dashboard_scroll_grabber": Design.BORDER_STRONG,
	}
	for key in dark_expected:
		_check(_dark_colors[key] == dark_expected[key], "dark.%s=%s" % [
			key, _dark_colors[key].to_html(true)
		])
	_dark_rects = _layout_rects()
	_check_layout("dark")

	# --- Live switch to Light: next HUD refresh recolours everything -------
	var applied := str(ui_theme.apply_mode(Design.MODE_LIGHT))
	_check(applied == Design.MODE_LIGHT, "switch.mode=%s" % applied)
	_check(Design.mode() == Design.MODE_LIGHT, "switch.static_mode")
	_world._update_hud()
	await _frames(2)
	var light_colors: Dictionary = {}
	_capture_colors(light_colors)
	var light_expected := {
		"hud_panel": Design.LIGHT_SURFACE,
		"hud_text": Design.LIGHT_TEXT,
		"hud_status": Design.LIGHT_TEXT_MUTED,
		"hud_modal": Design.LIGHT_SUCCESS,
		"hud_bulldoze": Design.LIGHT_DANGER,
		"hud_road_width": Design.LIGHT_TEXT,
		"stamp_chip": Design.LIGHT_SURFACE.lerp(Design.LIGHT_INFO, 0.12),
		"stalled_chip": Design.LIGHT_SURFACE.lerp(Design.LIGHT_ACCENT, 0.12),
		"move_chip": Design.LIGHT_SURFACE.lerp(Design.LIGHT_SUCCESS, 0.12),
		"stalled_action": Design.LIGHT_ACCENT,
		"catalog_button": Design.LIGHT_ACCENT,
		"toast_text": Design.LIGHT_TEXT,
		"toast_panel": Color(Design.LIGHT_SURFACE_RAISED, 0.94),
		"time_panel": Design.LIGHT_SURFACE,
		"time_clock": Design.LIGHT_TEXT,
		"time_paused": Design.LIGHT_ACCENT,
		"minimap_title": Design.LIGHT_TEXT,
		"minimap_hint": Design.LIGHT_TEXT_MUTED,
		"minimap_layer": Design.LIGHT_SURFACE_ALT,
		"stat_scroll_grabber": Design.LIGHT_BORDER_STRONG,
		"dashboard_panel": Design.LIGHT_SURFACE,
		"dashboard_title": Design.LIGHT_TEXT,
		"dashboard_index_title": Design.LIGHT_TEXT,
		"dashboard_index_row": Design.LIGHT_TEXT,
		"dashboard_scroll_grabber": Design.LIGHT_BORDER_STRONG,
	}
	for key in light_expected:
		_check(light_colors[key] == light_expected[key], "light.%s=%s" % [
			key, light_colors[key].to_html(true)
		])
		# A surface that did not move was not re-resolved.
		_check(light_colors[key] != _dark_colors[key], "switch.%s_changed" % key)

	# Layout, bounds, and chip/time clearance are identical in both modes.
	var light_rects := _layout_rects()
	for key in _dark_rects:
		var a: Rect2 = _dark_rects[key]
		var b: Rect2 = light_rects[key]
		_check(absf(a.position.x - b.position.x) <= 0.5 \
			and absf(a.position.y - b.position.y) <= 0.5 \
			and absf(a.size.x - b.size.x) <= 0.5 \
			and absf(a.size.y - b.size.y) <= 0.5, "layout.same_%s" % key)
	_check_layout("light")

	# HUD/minimap audit rows clear AA in both theme modes.
	for theme_mode in Design.MODES:
		var worst := INF
		var fails := 0
		for row in ContrastAudit.audit_rows("off", theme_mode):
			var name := str(row["name"])
			if not name.begins_with("hud.") and not name.begins_with("minimap."):
				continue
			var value := ContrastAudit.ratio(row["fg"], row["bg"])
			worst = minf(worst, value)
			if not ContrastAudit.passes(value, bool(row["large"])):
				fails += 1
		_check(fails == 0, "contrast.%s.fails=%d" % [theme_mode, fails])
		_check(worst >= ContrastAudit.NORMAL_MIN, "contrast.%s.min=%.2f" % [theme_mode, worst])

	# --- Live switch to High contrast: same replay contract ----------------
	var applied_hc := str(ui_theme.apply_mode(Design.MODE_HIGH_CONTRAST))
	_check(applied_hc == Design.MODE_HIGH_CONTRAST, "hc.mode=%s" % applied_hc)
	_check(Design.mode() == Design.MODE_HIGH_CONTRAST, "hc.static_mode")
	_world._update_hud()
	await _frames(2)
	var hc_colors: Dictionary = {}
	_capture_colors(hc_colors)
	var hc_expected := {
		"hud_panel": Design.HC_SURFACE,
		"hud_text": Design.HC_TEXT,
		"hud_status": Design.HC_TEXT_MUTED,
		"hud_modal": Design.HC_SUCCESS,
		"hud_bulldoze": Design.HC_DANGER,
		"hud_road_width": Design.HC_TEXT,
		"stamp_chip": Design.HC_SURFACE.lerp(Design.HC_INFO, 0.12),
		"stalled_chip": Design.HC_SURFACE.lerp(Design.HC_ACCENT, 0.12),
		"move_chip": Design.HC_SURFACE.lerp(Design.HC_SUCCESS, 0.12),
		"stalled_action": Design.HC_ACCENT,
		"catalog_button": Design.HC_ACCENT,
		"toast_text": Design.HC_TEXT,
		"toast_panel": Color(Design.HC_SURFACE_RAISED, 0.94),
		"time_panel": Design.HC_SURFACE,
		"time_clock": Design.HC_TEXT,
		"time_paused": Design.HC_ACCENT,
		"minimap_title": Design.HC_TEXT,
		"minimap_hint": Design.HC_TEXT_MUTED,
		"minimap_layer": Design.HC_SURFACE_ALT,
		"stat_scroll_grabber": Design.HC_BORDER_STRONG,
		"dashboard_panel": Design.HC_SURFACE,
		"dashboard_title": Design.HC_TEXT,
		"dashboard_index_title": Design.HC_TEXT,
		"dashboard_index_row": Design.HC_TEXT,
		"dashboard_scroll_grabber": Design.HC_BORDER_STRONG,
	}
	for key in hc_expected:
		_check(hc_colors[key] == hc_expected[key], "hc.%s=%s" % [
			key, hc_colors[key].to_html(true)
		])
		# A surface that did not move was not re-resolved.
		_check(hc_colors[key] != _dark_colors[key], "hc.switch.%s_changed" % key)
	var hc_rects := _layout_rects()
	for key in _dark_rects:
		var a: Rect2 = _dark_rects[key]
		var b: Rect2 = hc_rects[key]
		_check(absf(a.position.x - b.position.x) <= 0.5 \
			and absf(a.position.y - b.position.y) <= 0.5 \
			and absf(a.size.x - b.size.x) <= 0.5 \
			and absf(a.size.y - b.size.y) <= 0.5, "hc.layout.same_%s" % key)
	_check_layout("high_contrast")

	# --- Switch back to Dark restores the opening colours ------------------
	ui_theme.apply_mode(Design.MODE_DARK)
	_world._update_hud()
	await _frames(2)
	var restored: Dictionary = {}
	_capture_colors(restored)
	for key in _dark_colors:
		_check(restored[key] == _dark_colors[key], "restore.%s" % key)

	# --- Read-only: stores, checksums, save bytes untouched ----------------
	var checksums_after := _capture_checksums()
	for key in _checksums_before:
		_check(str(checksums_after.get(key, "")) == str(_checksums_before[key]),
			"readonly.%s" % key)
	var save_exists_after := FileAccess.file_exists(_save_path_before)
	_check(save_exists_after == _save_existed_before, "readonly.save_presence")
	if _save_existed_before and save_exists_after:
		_check(FileAccess.get_file_as_string(_save_path_before) == _save_text_before,
			"readonly.save_bytes")

	_report()


## Rect of every HUD cluster whose bounds the #1269/#1272 fixes pin.
func _layout_rects() -> Dictionary:
	return {
		"hud_panel": _rect(_world.hud_panel),
		"dashboard_panel": _rect(_world.dashboard_panel),
		"time_controls": _rect(_world.time_controls),
		"minimap": _rect(_world.minimap),
		"build_pad": _rect(_world._build_pad),
		"stamp_chip": _rect(_world.stamp_chip),
		"stalled_chip": _rect(_world.stalled_chip),
		"move_chip": _rect(_world.move_chip),
		"terraform_chip": _rect(_world.terraform_chip),
		"pedestrian_chip": _rect(_world.pedestrian_chip),
		"bus_chip": _rect(_world.bus_chip),
		"bus_markers_chip": _rect(_world.bus_markers_chip),
	}


## #1269: the HUD column and dashboard stay inside the viewport, clear of the
## bottom clusters and right-side actions. #1272: the wide chip lane stays
## above the centred time cluster.
func _check_layout(phase: String) -> void:
	var viewport: Vector2 = get_viewport().get_visible_rect().size
	var rects := _layout_rects()
	var hud: Rect2 = rects["hud_panel"]
	var dash: Rect2 = rects["dashboard_panel"]
	_check(hud.position.x >= -0.5 and hud.end.x <= viewport.x + 0.5, "%s.hud_inside_x" % phase)
	_check(hud.end.y <= viewport.y + 0.5, "%s.hud_inside_y" % phase)
	_check(dash.position.x >= -0.5 and dash.end.x <= viewport.x + 0.5, "%s.dash_inside_x" % phase)
	_check(dash.end.y <= viewport.y + 0.5, "%s.dash_inside_y" % phase)
	_check(not (hud.position.x < dash.end.x - 0.5 and hud.end.x > dash.position.x + 0.5),
		"%s.hud_dash_separate" % phase)
	_check(_world.hud_panel.offset_bottom <= viewport.y - _world._hud_stats_bottom_reserve() + 0.5,
		"%s.hud_stats_reserve" % phase)
	_check(_world.hud_panel.offset_bottom - _world.hud_panel.offset_top < viewport.y - 96.0,
		"%s.hud_compact_height" % phase)
	var time_rect: Rect2 = rects["time_controls"]
	_check(absf(time_rect.get_center().x - viewport.x * 0.5) <= 1.5, "%s.time_centered" % phase)
	for key in ["stamp_chip", "stalled_chip", "move_chip", "terraform_chip",
			"pedestrian_chip", "bus_chip", "bus_markers_chip"]:
		var chip: Rect2 = rects[key]
		_check(chip.size.x > 0.0, "%s.%s_laid_out" % [phase, key])
		_check(not _overlaps(chip, time_rect), "%s.%s_time_clear" % [phase, key])
	for bottom in ["build_pad", "minimap"]:
		_check(not _overlaps(hud, rects[bottom]), "%s.hud_clear_%s" % [phase, bottom])


func _report() -> void:
	if _failures.is_empty():
		print("HUD_LIGHT status=ok checks=%d hud=1 chips=1 time=1 minimap=1 toast=1 switch=1 hc=1 layout=1 contrast=1 readonly=1" % _checks)
		get_tree().quit(0)
		return
	push_error("HUD light smoke failed: " + ", ".join(_failures))
	print("HUD_LIGHT status=error checks=%d failures=%s" % [_checks, ",".join(_failures)])
	get_tree().quit(1)
