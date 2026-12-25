extends Control

## Headless contract for the focusable minimap Zoom + / Zoom - / Reset controls
## and keyboard zoom/reset support (docs/57 §5.14, docs/102 minimap controls).
##
## A fixture panel is driven with fixed source dictionaries, then the real
## world scene is booted in an isolated user dir. It covers:
##   * compact focusable buttons outside the map square joining the panel and
##     Layer button in one local focus ring (Tab/Shift+Tab/Up/Down wrap,
##     Left/Right/Enter/Space/A activate, focus stays at refusals);
##   * Zoom + / Zoom - / Reset buttons, keyboard +/=/-/0/Home, wheel and pad
##     LT/RT stepping through the clamped zoom_by/reset_view methods;
##   * MIN/MAX/default refusal, dimmed button state, localized tooltips, a11y
##     names/descriptions and polite bounded live announcements for change,
##     reset and refusal;
##   * panel-focused arrow pan, Home/0 reset, Enter recentre and L layer cycle
##     still work; Layer button/pad cycling and pad A/X/D-pad stay coherent;
##   * RTL mirroring of the control row via layout_direction and exact LTR
##     restore, plus EN/DE/pseudo a11y bounds and 150% layout integrity;
##   * hidden/photo-mode refusal and restore, read-only fixture digest, and
##     real-world checksum/save preservation including world key routing so
##     world `=`/`-`/`0` hotkeys never fire behind the focused minimap.
##
## Prints once:
##   MINIMAP_ZOOM status=ok checks=<n> in=1 out=1 reset=1 clamp=1 layer=1 pan=1 focus=1 pad=1 rtl=1 photo=1 readonly=1 i18n=1
##   MINIMAP_ZOOM_SMOKE status=ok

const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const Minimap = preload("res://minimap.gd")

const SEED := 2026
const A11Y_NAME_MAX := 120
const A11Y_DESC_MAX := 240
const NEW_KEYS := [
	"base.ui.minimap.controls_a11y",
	"base.ui.minimap.zoom_in_button",
	"base.ui.minimap.zoom_out_button",
	"base.ui.minimap.reset_button",
	"base.ui.minimap.zoom_in_a11y",
	"base.ui.minimap.zoom_out_a11y",
	"base.ui.minimap.reset_a11y",
	"base.ui.minimap.zoom_in_desc",
	"base.ui.minimap.zoom_out_desc",
	"base.ui.minimap.reset_desc",
	"base.ui.minimap.zoom_state_max",
	"base.ui.minimap.zoom_state_min",
	"base.ui.minimap.zoom_state_default",
	"base.ui.minimap.zoom_announce",
	"base.ui.minimap.reset_announce",
	"base.ui.minimap.zoom_refuse_max",
	"base.ui.minimap.zoom_refuse_min",
	"base.ui.minimap.zoom_refuse_default",
	"base.ui.minimap.hint",
	"base.ui.minimap.hint_base",
	"base.ui.minimap.hint_events",
]

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _camera_x := 180.0
var _camera_z := 130.0
var _camera_yaw := 0.0
var _road_calls := 0
var _placement_calls := 0
var _recentre_calls := 0
var _last_recentre := Vector2.ZERO
var _completed := false


func _ready() -> void:
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _pseudo_len(text: String) -> int:
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


func _near(a: float, b: float) -> bool:
	return absf(a - b) <= 0.001


func _key_event(code: int, shift := false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	event.shift_pressed = shift
	return event


func _pad_button(button_index: int) -> InputEventJoypadButton:
	var button := InputEventJoypadButton.new()
	button.button_index = button_index
	button.pressed = true
	return button


func _pad_motion(axis: int, value: float) -> InputEventJoypadMotion:
	var motion := InputEventJoypadMotion.new()
	motion.axis = axis
	motion.axis_value = value
	return motion


func _placement(
	id: int, center: Vector3, width: float, depth: float, residents: int, jobs: int
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([center.x, center.y, center.z]),
		"footprint": PackedFloat32Array([width, depth]),
		"rotation_deg": 0.0,
		"resident_capacity": residents,
		"job_slots": jobs,
	}


func _build_fixtures() -> void:
	_roads = {
		"open": true,
		"count": 2,
		"roads": [
			{
				"id": 1,
				"start": PackedInt32Array([150, 125]),
				"end": PackedInt32Array([220, 125]),
				"width_m": 8,
			},
			{
				"id": 2,
				"start": PackedInt32Array([180, 100]),
				"end": PackedInt32Array([180, 150]),
				"width_m": 8,
			},
		],
	}
	_placements = {
		"open": true,
		"count": 2,
		"placements": [
			_placement(1, Vector3(170.0, 40.0, 130.0), 6.0, 5.0, 6, 0),
			_placement(2, Vector3(190.0, 40.0, 130.0), 8.0, 6.0, 0, 12),
		],
	}


func _roads_state() -> Dictionary:
	_road_calls += 1
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_placement_calls += 1
	return _placements


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(point: Vector2) -> void:
	_recentre_calls += 1
	_last_recentre = point


func _digest() -> String:
	return JSON.stringify([_roads, _placements, _camera_x, _camera_z, _camera_yaw])


func _rect_of(control: Control) -> Rect2:
	return Rect2(control.position, control.size)


func _overlaps(a: Rect2, b: Rect2) -> bool:
	return a.intersects(b)


func _control_row_ok(panel, expected_order: Array, label: String) -> bool:
	var map: Rect2 = panel.map_area()
	var bounds := Rect2(Vector2.ZERO, panel.size)
	var buttons: Array = panel.control_buttons()
	var ok := true
	if buttons.size() != 8:
		return false
	ok = _check(buttons[0] == panel.layer_button()
		and buttons[1] == panel.zoom_in_button()
		and buttons[2] == panel.zoom_out_button()
		and buttons[3] == panel.reset_button()
		and buttons[4] == panel.copy_button()
		and buttons[5] == panel.export_button()
		and buttons[6] == panel.legend_copy_button()
		and buttons[7] == panel.legend_export_button(),
		label + ".order") and ok
	var mirrored := str(expected_order[0]) == "mirror"
	for index in buttons.size():
		var button: Button = buttons[index]
		var rect := _rect_of(button)
		ok = _check(button.focus_mode == Control.FOCUS_ALL,
			"%s.focus_%d" % [label, index]) and ok
		ok = _check(button.mouse_filter == Control.MOUSE_FILTER_STOP,
			"%s.mouse_%d" % [label, index]) and ok
		ok = _check(rect.size.x > 0.0 and rect.size.y > 0.0
			and bounds.encloses(rect), "%s.bounds_%d" % [label, index]) and ok
		ok = _check(not _overlaps(rect, map), "%s.clear_map_%d" % [label, index]) and ok
		for other in range(index + 1, buttons.size()):
			ok = _check(not _overlaps(rect, _rect_of(buttons[other])),
				"%s.overlap_%d_%d" % [label, index, other]) and ok
	# Header row (Layer, Zoom +, Zoom -, Reset) and action row (Copy, Export)
	# both obey LTR/RTL ordering.
	var header_y: float = _rect_of(buttons[0]).position.y
	for index in [1, 2, 3]:
		ok = _check(_near(_rect_of(buttons[index]).position.y, header_y),
			"%s.header_y_%d" % [label, index]) and ok
	var action_y: float = _rect_of(buttons[4]).position.y
	ok = _check(_near(_rect_of(buttons[5]).position.y, action_y),
		"%s.action_y" % label) and ok
	var key_action_y: float = _rect_of(buttons[6]).position.y
	ok = _check(_near(_rect_of(buttons[7]).position.y, key_action_y)
		and key_action_y > action_y, "%s.key_action_y" % label) and ok
	for pair in [[0, 1], [1, 2], [2, 3], [4, 5], [6, 7]]:
		var left_rect := _rect_of(buttons[pair[0]])
		var right_rect := _rect_of(buttons[pair[1]])
		if mirrored:
			ok = _check(right_rect.position.x < left_rect.position.x,
				"%s.mirror_%d_%d" % [label, pair[0], pair[1]]) and ok
		else:
			ok = _check(right_rect.position.x > left_rect.position.x,
				"%s.ltr_%d_%d" % [label, pair[0], pair[1]]) and ok
	return ok


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_window().size = Vector2i(1920, 1080)
	await get_tree().process_frame
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_fixtures()

	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var panel = Minimap.new()
	panel.name = "Minimap"
	panel.size = Vector2(200.0, 200.0)
	add_child(panel)
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target")
	)
	await get_tree().process_frame
	var digest_before := _digest()
	panel.set_open(true)
	await get_tree().process_frame

	# --- Layout/control structure -----------------------------------------
	var focus_ok := true
	focus_ok = _check(panel.focus_mode == Control.FOCUS_ALL, "layout.panel_focus") and focus_ok
	focus_ok = _control_row_ok(panel, ["ltr", "ltr", "ltr", "ltr"], "layout") and focus_ok
	focus_ok = _check(panel.zoom_in_button().text == "+"
		and panel.zoom_out_button().text == "−"
		and panel.reset_button().text == "↺",
		"layout.symbol_labels") and focus_ok
	focus_ok = _check(panel.zoom_in_button().tooltip_text != ""
		and panel.zoom_out_button().tooltip_text != ""
		and panel.reset_button().tooltip_text != "",
		"layout.tooltips") and focus_ok
	focus_ok = _check(panel.zoom_in_button().accessibility_name != ""
		and panel.zoom_out_button().accessibility_name != ""
		and panel.reset_button().accessibility_name != "",
		"layout.a11y_names") and focus_ok
	focus_ok = _check(panel.zoom_in_button().accessibility_description != ""
		and panel.zoom_out_button().accessibility_description != ""
		and panel.reset_button().accessibility_description != "",
		"layout.a11y_descriptions") and focus_ok
	focus_ok = _check(panel.can_zoom_in() and panel.can_zoom_out()
		and not panel.can_reset_view(), "layout.initial_availability") and focus_ok
	focus_ok = _check(not bool(panel.zoom_in_button().get_meta("unavailable", true))
		and not bool(panel.zoom_out_button().get_meta("unavailable", true))
		and bool(panel.reset_button().get_meta("unavailable", false)),
		"layout.initial_button_state") and focus_ok
	focus_ok = _check(panel.hint_text().contains("+/-/0"), "layout.hint_shortcuts") and focus_ok

	# --- Reset at default: polite refusal, focus stays --------------------
	var reset_ok := true
	var before_live := panel.live_region_text()
	focus_ok = _check(panel.focus_control("reset"), "focus.reset_grab") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "reset", "focus.reset_id") and focus_ok
	reset_ok = _check(not panel.reset_action(), "reset.default_refusal") and reset_ok
	reset_ok = _check(panel.is_default_view()
		and is_equal_approx(panel.zoom(), 1.0)
		and panel.pan_offset().is_zero_approx(), "reset.default_unchanged") and reset_ok
	reset_ok = _check(panel.focused_control_id() == "reset"
		and panel.reset_button().has_focus(), "reset.refusal_keeps_focus") and reset_ok
	reset_ok = _check(panel.live_region_text() != before_live
		and panel.live_region_text() == i18n.t("base.ui.minimap.zoom_refuse_default")
		and panel.live_region().accessibility_live == Minimap.A11Y_LIVE_POLITE,
		"reset.default_live") and reset_ok

	# --- Zoom in / out via actions and keyboard ---------------------------
	var in_ok := true
	var out_ok := true
	var step := Minimap.ZOOM_STEP
	in_ok = _check(panel.zoom_in_action(), "in.action") and in_ok
	in_ok = _check(is_equal_approx(panel.zoom(), step), "in.action_factor") and in_ok
	in_ok = _check(panel.live_region_text() == i18n.t(
		"base.ui.minimap.zoom_announce",
		{"zoom": i18n.format_float(panel.zoom(), 1)}
	), "in.action_live") and in_ok
	in_ok = _check(panel.can_reset_view()
		and not bool(panel.reset_button().get_meta("unavailable", true)),
		"in.reset_becomes_available") and in_ok
	out_ok = _check(panel.zoom_out_action(), "out.action") and out_ok
	out_ok = _check(panel.is_default_view(), "out.action_returns_default") and out_ok
	out_ok = _check(panel.zoom_out_action(), "out.below_one") and out_ok
	out_ok = _check(is_equal_approx(panel.zoom(), 1.0 / step), "out.factor") and out_ok
	out_ok = _check(panel.can_reset_view(), "out.reset_available") and out_ok
	reset_ok = _check(panel.reset_action(), "reset.action") and reset_ok
	reset_ok = _check(panel.is_default_view(), "reset.default_after_action") and reset_ok
	reset_ok = _check(panel.live_region_text() == i18n.t(
		"base.ui.minimap.reset_announce",
		{"zoom": i18n.format_float(panel.zoom(), 1)}
	), "reset.action_live") and reset_ok

	# Keyboard +/=, -, 0/Home on the focused panel.
	focus_ok = _check(panel.focus_control("panel"), "focus.panel_for_keys") and focus_ok
	in_ok = _check(panel.handle_focused_key(_key_event(KEY_EQUAL)), "in.key_equal") and in_ok
	in_ok = _check(is_equal_approx(panel.zoom(), step), "in.key_equal_factor") and in_ok
	panel.reset_action()
	in_ok = _check(panel.handle_focused_key(_key_event(KEY_PLUS)), "in.key_plus") and in_ok
	in_ok = _check(is_equal_approx(panel.zoom(), step), "in.key_plus_factor") and in_ok
	panel.reset_action()
	in_ok = _check(panel.handle_focused_key(_key_event(KEY_KP_ADD)), "in.key_kp_add") and in_ok
	in_ok = _check(is_equal_approx(panel.zoom(), step), "in.key_kp_add_factor") and in_ok
	reset_ok = _check(panel.handle_focused_key(_key_event(KEY_0)), "reset.key_zero") and reset_ok
	reset_ok = _check(panel.is_default_view(), "reset.key_zero_factor") and reset_ok
	out_ok = _check(panel.handle_focused_key(_key_event(KEY_MINUS)), "out.key_minus") and out_ok
	out_ok = _check(is_equal_approx(panel.zoom(), 1.0 / step), "out.key_minus_factor") and out_ok
	reset_ok = _check(panel.handle_focused_key(_key_event(KEY_HOME)), "reset.key_home") and reset_ok
	out_ok = _check(panel.handle_focused_key(_key_event(KEY_KP_SUBTRACT)),
		"out.key_kp_subtract") and out_ok
	out_ok = _check(is_equal_approx(panel.zoom(), 1.0 / step),
		"out.key_kp_subtract_factor") and out_ok
	reset_ok = _check(panel.handle_focused_key(_key_event(KEY_KP_0)), "reset.key_kp_zero") and reset_ok
	reset_ok = _check(panel.is_default_view(), "reset.key_kp_zero_factor") and reset_ok
	# Direct handle_key retains the same keyboard contract.
	in_ok = _check(panel.handle_key(KEY_EQUAL), "in.handle_key") and in_ok
	in_ok = _check(is_equal_approx(panel.zoom(), step), "in.handle_key_factor") and in_ok
	reset_ok = _check(panel.handle_key(KEY_HOME), "reset.handle_key") and reset_ok

	# --- Button activation via focus keys --------------------------------
	focus_ok = _check(panel.focus_control("zoom_in"), "focus.zoom_in_grab") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER)), "focus.zoom_in_enter") and focus_ok
	focus_ok = _check(is_equal_approx(panel.zoom(), step), "focus.zoom_in_enter_factor") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "zoom_in", "focus.zoom_in_stays") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_SPACE)), "focus.zoom_in_space") and focus_ok
	focus_ok = _check(is_equal_approx(panel.zoom(), step * step), "focus.zoom_in_space_factor") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_A)), "focus.zoom_in_a") and focus_ok
	focus_ok = _check(is_equal_approx(panel.zoom(), step * step * step),
		"focus.zoom_in_a_factor") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_RIGHT)), "focus.zoom_in_right") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_LEFT)), "focus.zoom_in_left") and focus_ok
	focus_ok = _check(panel.zoom() > step * step * step, "focus.zoom_in_arrows") and focus_ok
	panel.reset_action()
	focus_ok = _check(panel.focus_control("zoom_out"), "focus.zoom_out_grab") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER)), "focus.zoom_out_enter") and focus_ok
	focus_ok = _check(is_equal_approx(panel.zoom(), 1.0 / step), "focus.zoom_out_factor") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_SPACE)), "focus.zoom_out_space") and focus_ok
	focus_ok = _check(panel.zoom() < 1.0 / step, "focus.zoom_out_space_factor") and focus_ok
	panel.reset_action()
	focus_ok = _check(panel.focus_control("reset"), "focus.reset_button_grab") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER)), "focus.reset_enter_refused") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "reset" and panel.is_default_view(),
		"focus.reset_refused_stays") and focus_ok
	panel.zoom_in_action()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_A)), "focus.reset_a") and focus_ok
	focus_ok = _check(panel.is_default_view(), "focus.reset_a_factor") and focus_ok
	panel.zoom_out_action()
	panel.reset_action()
	focus_ok = _check(panel.focus_control("layer"), "focus.layer_grab") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER)), "focus.layer_enter") and focus_ok
	focus_ok = _check(panel.layer() == "services", "focus.layer_enter_cycles") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_SPACE)), "focus.layer_space") and focus_ok
	focus_ok = _check(panel.layer() == "traffic", "focus.layer_space_cycles") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_A)), "focus.layer_a") and focus_ok
	focus_ok = _check(panel.layer() == "zones", "focus.layer_a_cycles") and focus_ok
	panel.set_layer("base")

	# `_gui_input`/button signal hooks route focused keys through the same path.
	panel.reset_action()
	focus_ok = _check(panel.focus_control("panel"), "focus.gui_panel") and focus_ok
	panel._gui_input(_key_event(KEY_EQUAL))
	focus_ok = _check(is_equal_approx(panel.zoom(), step), "focus.gui_panel_key") and focus_ok
	panel.reset_action()
	focus_ok = _check(panel.focus_control("zoom_in"), "focus.gui_button") and focus_ok
	panel.zoom_in_button().gui_input.emit(_key_event(KEY_ENTER))
	focus_ok = _check(is_equal_approx(panel.zoom(), step), "focus.gui_button_key") and focus_ok
	panel.reset_action()

	# --- Clamps and state ------------------------------------------------
	var clamp_ok := true
	panel.set_zoom(Minimap.MAX_ZOOM)
	clamp_ok = _check(is_equal_approx(panel.zoom(), Minimap.MAX_ZOOM), "clamp.preset_max") and clamp_ok
	clamp_ok = _check(not panel.can_zoom_in() and panel.can_zoom_out()
		and bool(panel.zoom_in_button().get_meta("unavailable", false)),
		"clamp.max_state") and clamp_ok
	clamp_ok = _check(panel.zoom_in_button().tooltip_text.contains(
		i18n.t("base.ui.minimap.zoom_state_max")), "clamp.max_tooltip") and clamp_ok
	clamp_ok = _check(panel.zoom_in_button().accessibility_description.contains(
		i18n.t("base.ui.minimap.zoom_state_max")), "clamp.max_a11y") and clamp_ok
	clamp_ok = _check(panel.zoom_in_button().modulate.a < 0.99, "clamp.max_dimmed") and clamp_ok
	panel.focus_control("zoom_in")
	var max_live := panel.live_region_text()
	clamp_ok = _check(not panel.zoom_in_action(), "clamp.max_refuse") and clamp_ok
	clamp_ok = _check(is_equal_approx(panel.zoom(), Minimap.MAX_ZOOM), "clamp.max_value") and clamp_ok
	clamp_ok = _check(panel.live_region_text() == i18n.t("base.ui.minimap.zoom_refuse_max")
		and panel.live_region_text() != max_live, "clamp.max_live") and clamp_ok
	clamp_ok = _check(panel.focused_control_id() == "zoom_in", "clamp.max_focus_kept") and clamp_ok
	clamp_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER)), "clamp.max_key") and clamp_ok
	clamp_ok = _check(is_equal_approx(panel.zoom(), Minimap.MAX_ZOOM), "clamp.max_key_value") and clamp_ok
	clamp_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "clamp.max_down") and clamp_ok
	clamp_ok = _check(panel.focused_control_id() == "zoom_out", "clamp.max_down_focus") and clamp_ok
	clamp_ok = _check(panel.handle_focused_key(_key_event(KEY_UP)), "clamp.max_up") and clamp_ok
	clamp_ok = _check(panel.focused_control_id() == "zoom_in", "clamp.max_up_focus") and clamp_ok
	panel.set_zoom(Minimap.MIN_ZOOM)
	clamp_ok = _check(is_equal_approx(panel.zoom(), Minimap.MIN_ZOOM), "clamp.preset_min") and clamp_ok
	clamp_ok = _check(not panel.can_zoom_out() and panel.can_zoom_in()
		and bool(panel.zoom_out_button().get_meta("unavailable", false)),
		"clamp.min_state") and clamp_ok
	clamp_ok = _check(panel.zoom_out_button().tooltip_text.contains(
		i18n.t("base.ui.minimap.zoom_state_min")), "clamp.min_tooltip") and clamp_ok
	panel.focus_control("zoom_out")
	clamp_ok = _check(not panel.zoom_out_action(), "clamp.min_refuse") and clamp_ok
	clamp_ok = _check(is_equal_approx(panel.zoom(), Minimap.MIN_ZOOM), "clamp.min_value") and clamp_ok
	clamp_ok = _check(panel.live_region_text() == i18n.t("base.ui.minimap.zoom_refuse_min"),
		"clamp.min_live") and clamp_ok
	clamp_ok = _check(panel.focused_control_id() == "zoom_out", "clamp.min_focus_kept") and clamp_ok
	# Repeated actions stop at both bounds.
	panel.reset_view()
	var steps := 0
	while panel.zoom_in_action() and steps < 64:
		steps += 1
	clamp_ok = _check(is_equal_approx(panel.zoom(), Minimap.MAX_ZOOM) and steps > 0,
		"clamp.repeat_max") and clamp_ok
	clamp_ok = _check(not panel.zoom_in_action(), "clamp.repeat_max_refuse") and clamp_ok
	var out_steps := 0
	while panel.zoom_out_action() and out_steps < 64:
		out_steps += 1
	clamp_ok = _check(is_equal_approx(panel.zoom(), Minimap.MIN_ZOOM),
		"clamp.repeat_min") and clamp_ok
	clamp_ok = _check(not panel.zoom_out_action(), "clamp.repeat_min_refuse") and clamp_ok
	reset_ok = _check(panel.reset_view(), "clamp.reset_direct") and reset_ok

	# --- Focus ring navigation/wrap --------------------------------------
	focus_ok = _check(panel.focus_control("panel"), "focus.ring_start") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_panel") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "layer", "focus.tab_layer") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_layer") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "zoom_in", "focus.tab_in") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_in") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "zoom_out", "focus.tab_out") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_out") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "reset", "focus.tab_reset") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_reset") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "copy", "focus.tab_copy") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_copy") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "export", "focus.tab_export") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_export") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "legend_copy", "focus.tab_legend_copy") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_legend_copy") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "legend_export", "focus.tab_legend_export") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_legend_export") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "panel", "focus.tab_wrap_panel") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB, true)), "focus.shift_tab_wrap") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "legend_export", "focus.shift_tab_legend_export") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB, true)), "focus.shift_tab_legend_export") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "legend_copy", "focus.shift_tab_legend_copy") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB, true)), "focus.shift_tab_legend_copy") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "export", "focus.shift_tab_export") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB, true)), "focus.shift_tab_export") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "copy", "focus.shift_tab_copy") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB, true)), "focus.shift_tab_copy") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "reset", "focus.shift_tab_reset") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_UP)), "focus.up_reset") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "zoom_out", "focus.up_out") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "focus.down_reset") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "reset", "focus.down_wrap") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "focus.down_wrap_copy") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "copy", "focus.down_copy") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "focus.down_export") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "export", "focus.down_export_focus") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "focus.down_legend_copy") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "legend_copy", "focus.down_legend_copy_focus") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "focus.down_legend_export") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "legend_export", "focus.down_legend_export_focus") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "focus.down_wrap_panel") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "panel", "focus.down_panel") and focus_ok
	focus_ok = _check(panel.owns_focus(), "focus.owns") and focus_ok
	panel.release_focus()
	focus_ok = _check(panel.focused_control_id() == "" and not panel.owns_focus(),
		"focus.released") and focus_ok
	focus_ok = _check(not panel.handle_focused_key(_key_event(KEY_TAB)), "focus.unfocused_key") and focus_ok

	# --- Panel pan/Home/Enter/L still work -------------------------------
	var pan_ok := true
	panel.focus_control("panel")
	panel.set_zoom(2.0)
	var pan_before: Vector2 = panel.pan_offset()
	pan_ok = _check(panel.handle_focused_key(_key_event(KEY_RIGHT)), "pan.right") and pan_ok
	pan_ok = _check(panel.pan_offset().x > pan_before.x, "pan.moves") and pan_ok
	pan_ok = _check(panel.can_reset_view(), "pan.reset_available") and pan_ok
	var pan_after: Vector2 = panel.pan_offset()
	pan_ok = _check(panel.handle_focused_key(_key_event(KEY_LEFT)), "pan.left") and pan_ok
	pan_ok = _check(panel.pan_offset().x < pan_after.x, "pan.left_moves") and pan_ok
	panel.pan_by_pixels(Vector2(40.0, -25.0))
	pan_ok = _check(panel.handle_focused_key(_key_event(KEY_UP)), "pan.up") and pan_ok
	pan_ok = _check(panel.handle_focused_key(_key_event(KEY_DOWN)), "pan.down") and pan_ok
	pan_ok = _check(panel.handle_focused_key(_key_event(KEY_HOME)), "pan.home_reset") and pan_ok
	pan_ok = _check(panel.is_default_view(), "pan.home_default") and pan_ok
	panel.set_zoom(2.0)
	panel.pan_by_pixels(Vector2(30.0, 20.0))
	pan_ok = _check(panel.handle_focused_key(_key_event(KEY_0)), "pan.zero_reset") and pan_ok
	pan_ok = _check(panel.is_default_view(), "pan.zero_default") and pan_ok
	_recentre_calls = 0
	pan_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER)), "pan.enter") and pan_ok
	pan_ok = _check(_recentre_calls == 1
		and _last_recentre.is_equal_approx(panel.fit_rect().get_center()),
		"pan.enter_recentre") and pan_ok
	panel.set_layer("base")
	var layer_ok := true
	layer_ok = _check(panel.handle_focused_key(_key_event(KEY_L)), "layer.panel_l") and layer_ok
	layer_ok = _check(panel.layer() == "services", "layer.panel_l_next") and layer_ok
	panel.set_layer("base")
	layer_ok = _check(panel.focus_control("layer"), "layer.focus") and layer_ok
	layer_ok = _check(panel.handle_focused_key(_key_event(KEY_L)), "layer.button_l") and layer_ok
	layer_ok = _check(panel.layer() == "services", "layer.button_l_next") and layer_ok
	panel.set_layer("base")
	panel.layer_button().pressed.emit()
	layer_ok = _check(panel.layer() == "services", "layer.button_pressed") and layer_ok
	panel.set_layer("base")

	# --- Pad -------------------------------------------------------------
	var pad_ok := true
	panel.focus_control("panel")
	panel.reset_view()
	pad_ok = _check(panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)),
		"pad.trigger_right") and pad_ok
	pad_ok = _check(is_equal_approx(panel.zoom(), step), "pad.trigger_factor") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)),
		"pad.trigger_held") and pad_ok
	pad_ok = _check(is_equal_approx(panel.zoom(), step), "pad.trigger_edge") and pad_ok
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0))
	pad_ok = _check(panel.zoom() > step, "pad.trigger_repeat") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_LEFT, 1.0)),
		"pad.trigger_left") and pad_ok
	pad_ok = _check(is_equal_approx(panel.zoom(), step), "pad.trigger_left_factor") and pad_ok
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_LEFT, 0.0))
	pad_ok = _check(not panel.handle_pad(_pad_motion(JOY_AXIS_LEFT_X, 1.0)),
		"pad.other_axis") and pad_ok
	panel.reset_view()
	panel.focus_control("zoom_in")
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.a_zoom_in") and pad_ok
	pad_ok = _check(is_equal_approx(panel.zoom(), step), "pad.a_zoom_in_factor") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "zoom_in", "pad.a_focus_kept") and pad_ok
	panel.focus_control("zoom_out")
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.a_zoom_out") and pad_ok
	pad_ok = _check(panel.is_default_view(), "pad.a_zoom_out_factor") and pad_ok
	panel.focus_control("reset")
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.a_reset_refused") and pad_ok
	pad_ok = _check(panel.is_default_view()
		and panel.focused_control_id() == "reset", "pad.a_reset_stays") and pad_ok
	panel.zoom_in_action()
	panel.handle_pad(_pad_button(JOY_BUTTON_A))
	pad_ok = _check(panel.is_default_view(), "pad.a_reset") and pad_ok
	panel.set_layer("base")
	panel.focus_control("panel")
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_X)), "pad.x_panel") and pad_ok
	pad_ok = _check(panel.layer() == "services", "pad.x_panel_cycles") and pad_ok
	panel.set_layer("base")
	panel.focus_control("layer")
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_X)), "pad.x_button") and pad_ok
	pad_ok = _check(panel.layer() == "services", "pad.x_button_cycles") and pad_ok
	panel.set_layer("base")
	panel.focus_control("zoom_in")
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_DOWN)),
		"pad.dpad_down") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "zoom_out", "pad.dpad_down_focus") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_UP)),
		"pad.dpad_up") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "zoom_in", "pad.dpad_up_focus") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_RIGHT)),
		"pad.dpad_right_activate") and pad_ok
	pad_ok = _check(is_equal_approx(panel.zoom(), step), "pad.dpad_right_factor") and pad_ok
	panel.reset_view()
	panel.focus_control("panel")
	_recentre_calls = 0
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.panel_a") and pad_ok
	pad_ok = _check(_recentre_calls == 1, "pad.panel_a_recentre") and pad_ok
	panel.release_focus()
	pad_ok = _check(not panel.handle_pad(_pad_button(JOY_BUTTON_X)),
		"pad.unfocused_x") and pad_ok
	panel.reset_view()

	# --- RTL mirroring and 150% layout -----------------------------------
	var rtl_ok := true
	var ltr_rects: Array = []
	for button in panel.control_buttons():
		ltr_rects.append(_rect_of(button))
	rtl_ok = _control_row_ok(panel, ["ltr", "ltr", "ltr", "ltr"], "layout_ltr") and rtl_ok
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	rtl_ok = _check(panel.is_layout_rtl(), "rtl.direction") and rtl_ok
	rtl_ok = _control_row_ok(
		panel, ["mirror", "mirror", "mirror", "mirror"], "rtl"
	) and rtl_ok
	var inner_left := Minimap.PADDING
	var inner_w: float = panel.size.x - Minimap.PADDING * 2.0
	var buttons_rtl: Array = panel.control_buttons()
	for index in buttons_rtl.size():
		var button: Button = buttons_rtl[index]
		var ltr_rect: Rect2 = ltr_rects[index]
		var expected_x: float = inner_left + inner_w - (ltr_rect.position.x - inner_left) - ltr_rect.size.x
		rtl_ok = _check(_near(button.position.x, expected_x),
			"rtl.mirror_x_%d" % index) and rtl_ok
		rtl_ok = _check(buttons_rtl[3].position.x < buttons_rtl[2].position.x
			and buttons_rtl[2].position.x < buttons_rtl[1].position.x
			and buttons_rtl[1].position.x < buttons_rtl[0].position.x
			and buttons_rtl[5].position.x < buttons_rtl[4].position.x,
			"rtl.row_order") and rtl_ok
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	rtl_ok = _check(not panel.is_layout_rtl(), "rtl.restored") and rtl_ok
	for index in buttons_rtl.size():
		if _rect_of(buttons_rtl[index]) != ltr_rects[index]:
			print("DBG restore ", index, " now=", _rect_of(buttons_rtl[index]), " ltr=", ltr_rects[index])
		rtl_ok = _check(_rect_of(buttons_rtl[index]) == ltr_rects[index],
			"rtl.restore_%d" % index) and rtl_ok
	# 150% UI scale keeps the control row inside the panel and viewport.
	var scale_ok := true
	var window := get_window()
	var original_size := window.size
	var original_scale := float(get_tree().root.content_scale_factor)
	window.size = Vector2i(1280, 720)
	get_tree().root.content_scale_factor = 1.5
	await get_tree().process_frame
	await get_tree().process_frame
	rtl_ok = _control_row_ok(panel, ["ltr", "ltr", "ltr", "ltr"], "scale150") and rtl_ok
	for button in panel.control_buttons():
		var b: Button = button
		rtl_ok = _check(b.get_combined_minimum_size().x <= b.size.x + 0.5
			and b.get_combined_minimum_size().y <= b.size.y + 0.5,
			"scale150.fit:" + b.name) and rtl_ok
	rtl_ok = _check(panel.get_combined_minimum_size().x <= panel.size.x + 0.5
		and panel.get_combined_minimum_size().y <= panel.size.y + 0.5,
		"scale150.panel_fit") and rtl_ok
	get_tree().root.content_scale_factor = original_scale
	window.size = original_size
	await get_tree().process_frame
	await get_tree().process_frame
	rtl_ok = rtl_ok and scale_ok

	# --- EN/DE / pseudo and hidden refusal --------------------------------
	var i18n_ok := true
	panel.set_layer("districts")
	var en_values := {}
	for key in NEW_KEYS:
		en_values[key] = str(i18n.t(key))
		i18n_ok = _check(not str(en_values[key]).is_empty()
			and not str(en_values[key]).contains("!base.ui.")
			and _pseudo_len(str(en_values[key])) <= 120,
			"i18n.en:" + str(key)) and i18n_ok
	var en_button_names: Array = [
		panel.zoom_in_button().accessibility_name,
		panel.zoom_out_button().accessibility_name,
		panel.reset_button().accessibility_name,
	]
	var en_button_descs: Array = [
		panel.zoom_in_button().accessibility_description,
		panel.zoom_out_button().accessibility_description,
		panel.reset_button().accessibility_description,
	]
	var en_tooltips: Array = [
		panel.zoom_in_button().tooltip_text,
		panel.zoom_out_button().tooltip_text,
		panel.reset_button().tooltip_text,
	]
	var en_hint: String = panel.hint_text()
	var en_layer_name: String = panel.layer_button().text
	i18n_ok = _check(_pseudo_len(panel.accessibility_name) <= A11Y_NAME_MAX
		and _pseudo_len(panel.accessibility_description) <= A11Y_DESC_MAX,
		"i18n.panel_a11y_en") and i18n_ok
	for index in 3:
		i18n_ok = _check(_pseudo_len(str(en_button_names[index])) <= A11Y_NAME_MAX
			and _pseudo_len(str(en_button_descs[index])) <= A11Y_DESC_MAX
			and _pseudo_len(str(en_tooltips[index])) <= A11Y_DESC_MAX,
			"i18n.button_a11y_en_%d" % index) and i18n_ok
	# 150% EN layout with the longest layer label.
	window.size = Vector2i(1280, 720)
	get_tree().root.content_scale_factor = 1.5
	await get_tree().process_frame
	await get_tree().process_frame
	for button in panel.control_buttons():
		var eb: Button = button
		i18n_ok = _check(eb.get_combined_minimum_size().x <= eb.size.x + 0.5,
			"i18n.en_fit:" + eb.name) and i18n_ok
	get_tree().root.content_scale_factor = original_scale
	window.size = original_size
	await get_tree().process_frame
	await get_tree().process_frame
	# DE snapshot and checks.
	i18n.set_locale("de")
	panel._apply_text()
	var de_values := {}
	for key in NEW_KEYS:
		de_values[key] = str(i18n.t(key))
		i18n_ok = _check(not str(de_values[key]).is_empty()
			and not str(de_values[key]).contains("!base.ui.")
			and _pseudo_len(str(de_values[key])) <= 120,
			"i18n.de:" + str(key)) and i18n_ok
	i18n_ok = _check(panel.zoom_in_button().accessibility_name != en_button_names[0]
		and panel.zoom_out_button().accessibility_name != en_button_names[1]
		and panel.reset_button().accessibility_name != en_button_names[2]
		and panel.zoom_in_button().tooltip_text != en_tooltips[0]
		and panel.zoom_out_button().tooltip_text != en_tooltips[1]
		and panel.reset_button().tooltip_text != en_tooltips[2]
		and panel.layer_button().text != en_layer_name,
		"i18n.button_locales") and i18n_ok
	i18n_ok = _check(panel.hint_text() != en_hint
		and panel.hint_text().contains("+/-/0")
		and not panel.hint_text().contains("!base.ui."),
		"i18n.de_hint") and i18n_ok
	i18n_ok = _check(_pseudo_len(panel.zoom_in_button().accessibility_name) <= A11Y_NAME_MAX
		and _pseudo_len(panel.zoom_in_button().accessibility_description) <= A11Y_DESC_MAX
		and _pseudo_len(panel.reset_button().tooltip_text) <= A11Y_DESC_MAX,
		"i18n.button_a11y_de") and i18n_ok
	# 150% DE layout with the longest layer label.
	window.size = Vector2i(1280, 720)
	get_tree().root.content_scale_factor = 1.5
	await get_tree().process_frame
	await get_tree().process_frame
	for button in panel.control_buttons():
		var db: Button = button
		i18n_ok = _check(db.get_combined_minimum_size().x <= db.size.x + 0.5,
			"i18n.de_fit:" + db.name) and i18n_ok
	get_tree().root.content_scale_factor = original_scale
	window.size = original_size
	await get_tree().process_frame
	await get_tree().process_frame
	# Live refusal in DE differs and never leaks keys.
	panel.set_zoom(Minimap.MAX_ZOOM)
	panel.zoom_in_action()
	var de_refusal: String = panel.live_region_text()
	i18n_ok = _check(de_refusal == str(de_values["base.ui.minimap.zoom_refuse_max"])
		and de_refusal != str(en_values["base.ui.minimap.zoom_refuse_max"])
		and not de_refusal.contains("!base.ui.")
		and _pseudo_len(de_refusal) <= 120, "i18n.de_refusal_live") and i18n_ok
	i18n.set_locale("en")
	panel._apply_text()
	panel.set_layer("base")
	panel.reset_view()
	i18n_ok = _check(panel.hint_text() == str(en_values["base.ui.minimap.hint_base"])
		and panel.zoom_in_button().accessibility_name == str(en_button_names[0])
		and panel.layer_button().text == str(i18n.t(
			"base.ui.minimap.layer_button",
			{"name": i18n.t("base.ui.minimap.layer.base")}
		)),
		"i18n.en_restore") and i18n_ok

	var hidden_ok := true
	panel.set_zoom(step * step)
	var hidden_zoom: float = panel.zoom()
	var hidden_layer: String = panel.layer()
	panel.focus_control("zoom_in")
	panel.set_open(false)
	hidden_ok = _check(not panel.visible and not panel.is_open(), "hidden.closed") and hidden_ok
	hidden_ok = _check(not panel.zoom_in_action() and not panel.zoom_out_action()
		and not panel.reset_action(), "hidden.actions_refused") and hidden_ok
	hidden_ok = _check(not panel.handle_key(KEY_EQUAL)
		and not panel.handle_wheel(MOUSE_BUTTON_WHEEL_UP)
		and not panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0))
		and not panel.recentre_at(panel.map_area().get_center()),
		"hidden.input_refused") and hidden_ok
	hidden_ok = _check(not panel.handle_focused_key(_key_event(KEY_TAB)),
		"hidden.focus_key_refused") and hidden_ok
	hidden_ok = _check(is_equal_approx(panel.zoom(), hidden_zoom)
		and panel.layer() == hidden_layer, "hidden.state_kept") and hidden_ok
	panel.set_open(true)
	await get_tree().process_frame
	hidden_ok = _check(panel.visible and panel.is_open()
		and is_equal_approx(panel.zoom(), hidden_zoom)
		and panel.layer() == hidden_layer, "hidden.restored") and hidden_ok
	hidden_ok = _check(panel.reset_action() and panel.is_default_view(),
		"hidden.controls_restored") and hidden_ok
	panel.release_focus()

	# Fixture is read-only across every zoom/reset interaction.
	var readonly_ok := _check(_digest() == digest_before, "readonly.fixture_digest")
	var reads_before := _road_calls + _placement_calls
	panel.zoom_in_action()
	panel.reset_action()
	panel.handle_key(KEY_MINUS)
	panel.handle_key(KEY_HOME)
	readonly_ok = _check(_digest() == digest_before
		and _road_calls + _placement_calls == reads_before,
		"readonly.fixture_no_reads") and readonly_ok
	panel.release_focus()

	# --- Real world: routing, photo, checksums/save ----------------------
	var photo_ok := true
	panel.visible = false
	panel.set_open(false)
	var world = load("res://world_placement.tscn").instantiate()
	add_child(world)
	await get_tree().process_frame
	await get_tree().process_frame
	var world_setup := _check(world != null and world.minimap != null
		and world.mayor_camera != null and world.core != null, "world.setup")
	if world_setup:
		world.set_process(false)
		world.i18n.set_locale("en")
		var w_minimap = world.minimap
		w_minimap.set_open(true)
		await get_tree().process_frame
		w_minimap.refresh()
		var baseline := _world_checksums(world)
		var save_path: String = world.save_path
		var save_existed := FileAccess.file_exists(save_path)
		var save_text := FileAccess.get_file_as_string(save_path) if save_existed else ""
		var before_placements := int(world.core.world_placement_count())

		# Focused minimap routes + = - 0 before world hotkeys.
		w_minimap.reset_view()
		w_minimap.focus_control("panel")
		var zoom0: float = w_minimap.zoom()
		var key_equal := _key_event(KEY_EQUAL)
		world._unhandled_input(key_equal)
		in_ok = _check(w_minimap.zoom() > zoom0, "world.key_equal_zoom") and in_ok
		var key_zero := _key_event(KEY_0)
		world._unhandled_input(key_zero)
		reset_ok = _check(w_minimap.is_default_view(), "world.key_zero_reset") and reset_ok
		# Road width hotkey must not fire behind the focused minimap.
		var were_road_mode: bool = world.road_mode
		if not were_road_mode:
			world._toggle_road_mode()
		await get_tree().process_frame
		var width_before: int = int(world.road_width_m)
		w_minimap.focus_control("panel")
		var zoom_road0: float = w_minimap.zoom()
		world._unhandled_input(_key_event(KEY_EQUAL))
		in_ok = _check(w_minimap.zoom() > zoom_road0
			and int(world.road_width_m) == width_before,
			"world.in_key_blocked") and in_ok
		var zoom_road1: float = w_minimap.zoom()
		world._unhandled_input(_key_event(KEY_MINUS))
		out_ok = _check(w_minimap.zoom() < zoom_road1
			and int(world.road_width_m) == width_before,
			"world.out_key_blocked") and out_ok
		w_minimap.reset_view()
		if not were_road_mode:
			world._toggle_road_mode()
			await get_tree().process_frame
		# Unfocused minimap ignores focused keys; world hotkeys stay untouched.
		w_minimap.release_focus()
		var zoom_unfocused: float = w_minimap.zoom()
		world._unhandled_input(_key_event(KEY_EQUAL))
		out_ok = _check(is_equal_approx(w_minimap.zoom(), zoom_unfocused),
			"world.unfocused_minimap") and out_ok
		# Enter on the focused panel recentres the camera, not builds.
		w_minimap.focus_control("panel")
		var fit_center: Vector2 = w_minimap.fit_rect().get_center()
		world._unhandled_input(_key_event(KEY_ENTER))
		var target: Vector3 = world.mayor_camera.target
		pan_ok = _check(_near(target.x, fit_center.x) and _near(target.z, fit_center.y),
			"world.enter_recentre") and pan_ok
		readonly_ok = _check(int(world.core.world_placement_count()) == before_placements,
			"world.enter_no_place") and readonly_ok
		# World pad routing: A on focused zoom button zooms, X cycles layer.
		w_minimap.reset_view()
		w_minimap.focus_control("zoom_in")
		var pad_a := _pad_button(JOY_BUTTON_A)
		world._input(pad_a)
		pad_ok = _check(is_equal_approx(w_minimap.zoom(), step),
			"world.pad_a_focused_zoom") and pad_ok
		w_minimap.set_layer("base")
		w_minimap.focus_control("panel")
		var pad_x := _pad_button(JOY_BUTTON_X)
		world._input(pad_x)
		layer_ok = _check(w_minimap.layer() == "services", "world.pad_x_layer") and layer_ok
		w_minimap.set_layer("base")
		w_minimap.reset_view()

		# Photo mode hides/refuses and restores the exact session view.
		w_minimap.set_zoom(step * step)
		w_minimap.set_layer("traffic")
		var photo_zoom: float = w_minimap.zoom()
		photo_ok = _check(world._enter_photo_mode() and world.photo_mode.is_active(),
			"world.photo_enter") and photo_ok
		photo_ok = _check(not w_minimap.visible, "world.photo_hidden") and photo_ok
		photo_ok = _check(not w_minimap.zoom_in_action()
			and not w_minimap.reset_action()
			and not w_minimap.handle_key(KEY_EQUAL)
			and not w_minimap.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0))
			and is_equal_approx(w_minimap.zoom(), photo_zoom)
			and w_minimap.layer() == "traffic",
			"world.photo_refused") and photo_ok
		photo_ok = _check(world._exit_photo_mode() and not world.photo_mode.is_active(),
			"world.photo_exit") and photo_ok
		photo_ok = _check(w_minimap.visible
			and is_equal_approx(w_minimap.zoom(), photo_zoom)
			and w_minimap.layer() == "traffic", "world.photo_restored") and photo_ok
		photo_ok = _check(w_minimap.reset_action() and w_minimap.is_default_view()
			and w_minimap.set_layer("base"), "world.photo_controls_back") and photo_ok
		w_minimap.release_focus()

		# World 150% layout sanity.
		var world_window := get_window()
		var world_size := world_window.size
		var world_scale := float(get_tree().root.content_scale_factor)
		world_window.size = Vector2i(1280, 720)
		get_tree().root.content_scale_factor = 1.5
		await get_tree().process_frame
		await get_tree().process_frame
		w_minimap.set_open(true)
		await get_tree().process_frame
		rtl_ok = _check(w_minimap.visible and w_minimap.size.x > 0.0
			and w_minimap.get_combined_minimum_size().x <= w_minimap.size.x + 0.5
			and w_minimap.get_global_rect().size.x <= get_viewport_rect().size.x + 1.0,
			"world.scale150_panel") and rtl_ok
		for button in w_minimap.control_buttons():
			var b: Button = button
			rtl_ok = _check(b.get_combined_minimum_size().x <= b.size.x + 0.5
				and Rect2(Vector2.ZERO, w_minimap.size).encloses(_rect_of(b)),
				"world.scale150_button:" + b.name) and rtl_ok
		get_tree().root.content_scale_factor = world_scale
		world_window.size = world_size
		await get_tree().process_frame
		await get_tree().process_frame

		readonly_ok = _check(_world_checksums(world) == baseline
			and not w_minimap.hint_text().contains("!base.ui.")
			and (save_path == "" or FileAccess.file_exists(save_path) == save_existed)
			and (save_path == "" or not save_existed
				or FileAccess.get_file_as_string(save_path) == save_text),
			"world.readonly") and readonly_ok
		w_minimap.set_open(false)
		world.queue_free()
		await get_tree().process_frame
	else:
		_failures.append("world.setup")

	panel.visible = false
	panel.queue_free()
	await get_tree().process_frame

	photo_ok = photo_ok and hidden_ok
	var ok: bool = in_ok and out_ok and reset_ok and clamp_ok and layer_ok \
		and pan_ok and focus_ok and pad_ok and rtl_ok \
		and photo_ok and readonly_ok and i18n_ok
	if not ok:
		_failures.append("aggregate")
	_completed = true
	if _failures.is_empty() and _completed:
		print(
			"MINIMAP_ZOOM status=ok checks=%d in=1 out=1 reset=1 clamp=1 layer=1 pan=1 focus=1 pad=1 rtl=1 photo=1 readonly=1 i18n=1"
			% _checks
		)
		print("MINIMAP_ZOOM_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("MINIMAP_ZOOM_FAIL %s" % failure)
	print(
		"MINIMAP_ZOOM status=error checks=%d problem=%s"
		% [_checks, _failures[0] if not _failures.is_empty() else "unknown"]
	)
	get_tree().quit(1)


func _world_checksums(world) -> Dictionary:
	var core = world.core
	return {
		"placements": str(core.world_placement_checksum()),
		"roads": str(core.road_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
		"zones": str(core.zone_state(SEED).get("checksum", "")),
		"economy": str(core.economy_checksum()),
		"settlements": str(core.settlement_checksum()),
	}
