extends Node

## Headless contract for the Mayor bus line tool (Shift+L, docs/100 B-54).
##
## Boots the real `world_placement.tscn` and builds a small fixture city: one
## road, a completed Cottage (home), and a completed Workshop (jobs), then
## drives the real keyboard and pad handlers to draw, commit, inspect, and
## remove a bus line. It requires arming/cancelling, two snapped stops with a
## ghost preview and 5000 quote, a commit that charges 5000 and draws a
## colored ribbon plus named stop markers, riders > 0 after a day, a 50%
## (2500) refund on confirmed removal, a pad path, and distinct EN/DE strings.
##
## Run with `--headless`; prints exactly:
##
##   BUS_UI status=ok checks=<n> arm=1 stops=1 commit=1 charge=1 riders=1 remove=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const Design = preload("res://ui_theme.gd")

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.i18n.set_locale("en")
	if not _check(_world.bus_overlay != null, "overlay.node"):
		_report(false, false, false, false, false, false, false, false)
		return
	if not _check(_world.bus_chip != null and _world.bus_button != null, "ui.nodes"):
		_report(false, false, false, false, false, false, false, false)
		return

	# --- fixture city: road, a completed home, and a completed workplace ---
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		_report(false, false, false, false, false, false, false, false)
		return
	_world._refresh_starter_order()
	var home_index: int = _world.starter_ids.find("base:cottage")
	if not _check(home_index >= 0, "fixture.cottage_id"):
		_report(false, false, false, false, false, false, false, false)
		return
	_world._select_starter(home_index, false)
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "fixture.cottage"):
		_report(false, false, false, false, false, false, false, false)
		return
	var workshop_index: int = _world.starter_ids.find("base:workshop")
	_check(workshop_index >= 0, "fixture.workshop_id")
	if workshop_index >= 0:
		_world._select_starter(workshop_index, false)
	var placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			placed = true
			break
	if not _check(placed, "fixture.workshop"):
		_report(false, false, false, false, false, false, false, false)
		return
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	_check(int(_world.core.city_summary().get("population", 0)) >= 1, "fixture.population")

	# --- arm and cancel through the real Shift+L / Esc handlers -------------
	_world._smoke_press_key(KEY_L, true)
	var arm_ok: bool = (
		_world.bus_mode
		and _world.bus_chip.visible
		and Design.button_label(_world.bus_button) == _world.i18n.t("base.ui.bus.active")
		and _world.modal_label.text.contains("Bus tool")
		and _world.bus_overlay.ghost_stop_count() == 0
	)
	_check(arm_ok, "arm")
	_world._smoke_press_key(KEY_ESCAPE)
	_check(
		not _world.bus_mode
		and (_world.pause_menu == null or not _world.pause_menu.is_open())
		and not _world.bus_chip.visible,
		"cancel"
	)
	_world._smoke_press_key(KEY_L, true)
	_check(_world.bus_mode, "rearm")

	# --- two stops painted on the road with a ghost and 5000 quote ----------
	var first_cell: Vector2i = _world._bus_snap_to_road(Vector2i(180, 125))
	var second_cell: Vector2i = _world._bus_snap_to_road(Vector2i(200, 125))
	_check(first_cell == Vector2i(180, 125) and second_cell == Vector2i(200, 125), "stops.road_snap")
	_check(_world._bus_add_stop(first_cell), "stops.first_add")
	_check(_world.bus_pending_stops.size() == 1, "stops.first_pending")
	_check(_world.bus_overlay.ghost_stop_count() == 1, "ghost.stop_one")
	_check(_world._bus_add_stop(second_cell), "stops.second_add")
	var stops_ok: bool = (
		_world.bus_pending_stops.size() == 2
		and _world.bus_overlay.ghost_stop_count() == 2
		and _world.bus_overlay.ghost_ribbon_count() == 1
		and _world.bus_chip_label.text.contains("5,000")
		and _world.bus_chip_label.text.contains("2 stops")
	)
	_check(stops_ok, "stops.ghost_and_quote")

	# --- Enter commits: charge 5000, lines/markers/ribbons drawn -------------
	var balance_before := float(_world.core.economy_state().get("balance", 0.0))
	_world._smoke_press_key(KEY_ENTER)
	var balance_after := float(_world.core.economy_state().get("balance", 0.0))
	var commit_state: Dictionary = _world.core.transit_state()
	var commit_ok: bool = (
		bool(_world._bus_last_commit.get("ok", false))
		and int(commit_state.get("lines", 0)) == 1
		and int(commit_state.get("stops", 0)) == 2
		and _world.bus_pending_stops.is_empty()
		and _world.bus_overlay.line_count() == 1
		and _world.bus_overlay.ribbon_count() >= 1
		and _world.bus_overlay.marker_count() == 2
		and _world.bus_overlay.marker_names().has("Line 1 · Stop 1")
		and _world.bus_overlay.colors().has(_world.bus_overlay.line_color(1))
		and _world.bus_overlay.ghost_stop_count() == 0
	)
	_check(commit_ok, "commit.geometry")
	var charge_ok: bool = absf((balance_before - balance_after) - 5000.0) <= 0.01
	_check(charge_ok, "commit.charge_5000")
	_check(
		_world.bus_chip_label.text.contains("riders/day")
		and _world.bus_chip_label.text.contains("coverage")
		and _world.bus_chip_label.text.contains("5,000"),
		"chip.stats"
	)

	# --- riders arrive after a simulated day --------------------------------
	_world._advance_construction(86400.0)
	_world._refresh_bus_overlay(true)
	var day_state: Dictionary = _world.core.transit_state()
	var riders_ok: bool = int(day_state.get("riders", 0)) > 0
	_check(riders_ok, "riders.after_day")
	_check(float(day_state.get("coverage_share", 0.0)) > 0.0, "coverage.after_day")
	var chip_riders_text: String = _world.i18n.format_int(int(day_state.get("riders", 0)))
	_check(_world.bus_chip_label.text.contains(chip_riders_text), "chip.live_riders")

	# --- aim at the stop and remove with confirmation (50% refund 2500) ----
	_world._bus_hover_valid = false
	_world.target_x = float(first_cell.x)
	_world.target_z = float(first_cell.y)
	var balance_before_remove := float(_world.core.economy_state().get("balance", 0.0))
	_world._smoke_press_key(KEY_L, true)
	var remove_armed: bool = (
		_world.bus_remove_armed_id == 1
		and _world.modal_label.text.contains("2,500")
		and _world.bus_overlay.remove_state().get("active", false)
	)
	_check(remove_armed, "remove.confirm_prompt")
	_world._smoke_press_key(KEY_BACKSPACE)
	var balance_after_remove := float(_world.core.economy_state().get("balance", 0.0))
	var refund_ok: bool = absf((balance_after_remove - balance_before_remove) - 2500.0) <= 0.01
	_check(refund_ok, "remove.refund_2500")
	_check(
		_world.bus_remove_armed_id == -1
		and _world.core.transit_state().get("lines", 0) == 0
		and _world.bus_overlay.line_count() == 0
		and _world.bus_overlay.marker_count() == 0
		and _world.bus_overlay.ribbon_count() == 0,
		"remove.clears_line"
	)
	# --- pad path: A adds two stops, A commits, B exits ---------------------
	_world._bus_hover_valid = false
	var pre_pad_balance := float(_world.core.economy_state().get("balance", 0.0))

	# --- pad path: A adds two stops, A commits, B exits ---------------------
	_world.target_x = float(first_cell.x)
	_world.target_z = float(first_cell.y)
	var pad_first: bool = _world._dispatch_gamepad("ui_accept")
	var pad_one: bool = pad_first and _world.bus_pending_stops.size() == 1
	_world.target_x = float(second_cell.x)
	_world.target_z = float(second_cell.y)
	var pad_second: bool = _world._dispatch_gamepad("ui_accept")
	var pad_two: bool = pad_second and _world.bus_pending_stops.size() == 2
	var pad_third: bool = _world._dispatch_gamepad("ui_accept")
	var pad_commit: bool = (
		pad_third
		and _world.bus_pending_stops.is_empty()
		and bool(_world._bus_last_commit.get("ok", false))
		and _world.core.transit_state().get("lines", 0) == 1
	)
	var balance_after_pad := float(_world.core.economy_state().get("balance", 0.0))
	var pad_charge: bool = absf((pre_pad_balance - balance_after_pad) - 5000.0) <= 0.01
	# B exits the armed tool after the commit.
	var pad_exit: bool = _world._dispatch_gamepad("ui_cancel")
	var pad_ok: bool = (
		pad_one
		and pad_two
		and pad_commit
		and pad_charge
		and pad_exit
		and not _world.bus_mode
		and _world.core.transit_state().get("lines", 0) == 1
	)
	_check(pad_ok, "pad.path")

	# --- a11y, photo-mode lists, and EN/DE -----------------------------------
	var a11y_ok: bool = (
		not str(_world.bus_chip_label.accessibility_name).is_empty()
		and str(_world.bus_chip_label.accessibility_name).length() <= 240
		and not str(_world.bus_button.accessibility_name).is_empty()
		and not str(_world.bus_button.accessibility_description).is_empty()
		and _world._photo_hud_items().has(_world.bus_chip)
		and _world._photo_hud_items().has(_world.bus_button)
		and _world._photo_world_items().has(_world.bus_overlay)
	)
	_check(a11y_ok, "a11y.photo_lists")
	var en_chip: String = _world.bus_chip_label.text
	var en_button: String = Design.button_label(_world.bus_button)
	var en_tool: String = _world.i18n.t("base.ui.bus.tool_hint")
	_world.i18n.set_locale("de")
	_world._refresh_bus_chip()
	var de_chip: String = _world.bus_chip_label.text
	var de_button: String = Design.button_label(_world.bus_button)
	var de_tool: String = _world.i18n.t("base.ui.bus.tool_hint")
	_world.i18n.set_locale("en")
	_world._refresh_bus_chip()
	var i18n_ok: bool = (
		not en_chip.is_empty()
		and not de_chip.is_empty()
		and en_chip != de_chip
		and en_button != de_button
		and not de_chip.contains("!base.ui.")
		and not de_button.contains("!base.ui.")
		and not de_tool.contains("!base.ui.")
		and en_tool != de_tool
		and _world.CONTROLS_HELP_KEYS.has("Shift+L")
		and _world.controls_help != null
		and _world.controls_help.key_tokens().has("Shift+L")
	)
	_check(i18n_ok, "i18n.de")

	_report(
		arm_ok, stops_ok, commit_ok, charge_ok, riders_ok,
		refund_ok and _world.bus_remove_armed_id == -1, pad_ok, i18n_ok
	)


func _report(
	arm: bool,
	stops: bool,
	commit: bool,
	charge: bool,
	riders: bool,
	remove_ok: bool,
	pad: bool,
	i18n_ok: bool
) -> void:
	var flags := {
		"arm": 1 if arm else 0,
		"stops": 1 if stops else 0,
		"commit": 1 if commit else 0,
		"charge": 1 if charge else 0,
		"riders": 1 if riders else 0,
		"remove": 1 if remove_ok else 0,
		"pad": 1 if pad else 0,
		"i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty():
		print(
			"BUS_UI status=ok checks=%d arm=%d stops=%d commit=%d charge=%d riders=%d remove=%d pad=%d i18n=%d"
			% [
				_checks,
				flags["arm"],
				flags["stops"],
				flags["commit"],
				flags["charge"],
				flags["riders"],
				flags["remove"],
				flags["pad"],
				flags["i18n"],
			]
		)
		print("BUS_UI_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Bus UI smoke failed: " + ", ".join(_failures))
	print("BUS_UI status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("BUS_UI_SMOKE status=error")
	get_tree().quit(1)
