extends CanvasLayer

## Opt-in developer performance HUD (F3).
##
## A compact, non-interactive readout in the top-left corner: FPS and frame
## time over the last second, process memory, draw calls, active agents,
## visible chunks, and the simulated day/tick. It is **off by default** and
## only appears when the player enabled it (remembered per profile) or the
## process was started with `--perf-hud`.
##
## Contract:
## - `F3` toggles it. The toggle is persisted in the active profile's
##   `perf_hud.cfg` (`user://perf_hud.cfg` for `default`,
##   `user://profiles/<id>/perf_hud.cfg` otherwise). `--perf-hud` forces it on
##   for one run and never writes the preference.
## - Labels are built once. `_process` only does arithmetic in the steady
##   state; the visible text is rewritten at most four times per second and
##   only when a value actually changed.
## - The overlay never takes pointer input or focus. Its root and every child
##   use `MOUSE_FILTER_IGNORE` / `FOCUS_NONE`.
## - Screen readers do not see it while it is off. Turning it on announces a
##   single polite status line; the updating values are never a live region, so
##   they are not re-announced every tick.
## - Off is invisible: no CanvasItem is drawn, so benchmark screenshots and
##   render checksums are unchanged. `--perf-hud` is the explicit opt-in for a
##   captured run.

const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")

## Label refresh cadence. Four updates per second keeps the readout live
## without turning the overlay itself into measurable frame cost.
const TICK_SECONDS := 0.25
## Frame statistics window. FPS, average, and max all describe this span.
const WINDOW_SECONDS := 1.0
## Fixed ring capacity for the 1 s window: the maximum frame count tracked.
## Writing into a pre-sized PackedFloat32Array keeps the per-frame path free of
## allocations; eviction is by elapsed time, not by slot count.
const RING_FRAMES := 512
## Process memory is refreshed at most once per second; it is the only sample
## that reads a file.
const MEMORY_SECONDS := 1.0
## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants).
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const CONFIG_SECTION := "developer"
const CONFIG_KEY := "perf_hud"
const CONFIG_FILE := "perf_hud.cfg"

var _i18n
var _source: Object
var _shown := false
var _forced := false
var _config_path_override := ""

var _root: Control
var _panel: PanelContainer
var _title: Label
var _hint: Label
## Row id -> {"name": Label, "value": Label}. Built once in `_build_ui`.
var _rows: Dictionary = {}
var _last_text: Dictionary = {}
var label_writes := 0
var update_count := 0

# Frame window state (allocation-free per frame).
var _ring := PackedFloat32Array()
var _ring_head := 0
var _ring_count := 0
var _ring_seconds := 0.0
var _ring_ms_sum := 0.0
var _fps := -1.0
var _frame_avg_ms := -1.0
var _frame_max_ms := -1.0

var _clock := 0.0
var _tick_accum := 0.0
var _last_memory_clock := -1.0
var _memory_mb := -1.0
var _draw_calls := -1
var _agents := -1
var _chunks := -1
var _day := -1
var _tick := -1

## Off-screen, zero-alpha proxy. Its text changes only when the overlay is
## shown, so the polite live region announces once and never per update.
var _a11y_status: Label
var a11y_announce_count := 0


func _ready() -> void:
	layer = 84
	_i18n = WorldI18n.new()
	_ring.resize(RING_FRAMES)
	_build_ui()
	_apply_static_text()
	visible = false
	_root.visible = false
	set_process(false)


## Attach the world/owner that supplies values and decide the initial state.
## `force_on` mirrors `--perf-hud`; `config_path_override` is for isolated
## smokes. The world passes itself as `source`; a source without
## `perf_hud_values()` is valid and all world-specific rows show `—`.
func configure(source: Object = null, force_on := false, config_path_override := "") -> void:
	_source = source
	_config_path_override = config_path_override
	_forced = force_on or OS.get_cmdline_user_args().has("--perf-hud")
	_apply_static_text()
	_set_shown(_forced or load_shown(_config_path_override), false)


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	_root = Control.new()
	_root.name = "PerfHudRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.focus_mode = Control.FOCUS_NONE
	add_child(_root)

	_panel = PanelContainer.new()
	_panel.name = "PerfHudPanel"
	_panel.position = Vector2(16.0, 16.0)
	_panel.custom_minimum_size = Vector2(236.0, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.09, 0.9)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	_panel.add_theme_stylebox_override("panel", style)
	_root.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 4)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.focus_mode = Control.FOCUS_NONE
	_panel.add_child(column)

	var heading := HBoxContainer.new()
	heading.name = "Heading"
	heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(heading)

	_title = Label.new()
	_title.name = "Title"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", Color(0.98, 0.82, 0.38))
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	heading.add_child(_title)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.64, 0.7, 0.78))
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	heading.add_child(_hint)

	var grid := GridContainer.new()
	grid.name = "Rows"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 2)
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(grid)

	for id in ["fps", "frame", "memory", "draw_calls", "agents", "chunks", "clock"]:
		var name_label := Label.new()
		name_label.name = "Name_" + str(id)
		name_label.add_theme_font_size_override("font_size", 13)
		name_label.add_theme_color_override("font_color", Color(0.7, 0.76, 0.84))
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		name_label.focus_mode = Control.FOCUS_NONE
		grid.add_child(name_label)

		var value_label := Label.new()
		value_label.name = "Value_" + str(id)
		value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value_label.add_theme_font_size_override("font_size", 13)
		value_label.add_theme_color_override("font_color", Color(0.93, 0.96, 1.0))
		value_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		value_label.focus_mode = Control.FOCUS_NONE
		grid.add_child(value_label)
		_rows[str(id)] = {"name": name_label, "value": value_label}
		_last_text[str(id)] = ""

	_a11y_status = Label.new()
	_a11y_status.name = "PerfHudStatus"
	_a11y_status.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y_status.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y_status.focus_mode = Control.FOCUS_NONE
	_a11y_status.accessibility_live = A11Y_LIVE_OFF
	_root.add_child(_a11y_status)


func _apply_static_text() -> void:
	if _root == null:
		return
	if _i18n == null:
		_i18n = WorldI18n.new()
	var title := _t("base.ui.perf_hud.title", "Performance")
	_title.text = title
	_hint.text = _t("base.ui.perf_hud.hint", "F3")
	_root.accessibility_name = _t("base.ui.perf_hud.a11y.name", "Performance HUD")
	_root.accessibility_description = _t(
		"base.ui.perf_hud.a11y.description",
		"Developer overlay. Press F3 to hide it. Values update four times per second."
	)
	_title.accessibility_name = title
	var names := {
		"fps": _t("base.ui.perf_hud.fps", "FPS"),
		"frame": _t("base.ui.perf_hud.frame", "Frame"),
		"memory": _t("base.ui.perf_hud.memory", "Memory"),
		"draw_calls": _t("base.ui.perf_hud.draw_calls", "Draw calls"),
		"agents": _t("base.ui.perf_hud.agents", "Agents"),
		"chunks": _t("base.ui.perf_hud.chunks", "Chunks"),
		"clock": _t("base.ui.perf_hud.clock", "Day / tick"),
	}
	for id in names:
		var row: Dictionary = _rows.get(str(id), {})
		var name_label: Label = row.get("name")
		if name_label != null:
			name_label.text = str(names[id])
			name_label.accessibility_name = str(names[id])
	for id in _rows:
		var row: Dictionary = _rows[id]
		var value_label: Label = row["value"]
		value_label.text = "—"
		_last_text[id] = "—"
		value_label.accessibility_name = str(names.get(id, id))


func _t(key: String, fallback: String) -> String:
	if _i18n == null:
		return fallback
	return str(_i18n.t(key, fallback))


# --- visibility and persistence -------------------------------------------

func is_shown() -> bool:
	return _shown


func toggle(persist := true) -> bool:
	_set_shown(not _shown, persist)
	return _shown


func show_hud(persist := true) -> void:
	_set_shown(true, persist)


func hide_hud(persist := true) -> void:
	_set_shown(false, persist)


## F3 path shared by the world scene and the smoke. Shift+F3 stays the follow
## shortcut in the world, so a shifted press is not consumed here.
func handle_key(event: InputEvent) -> bool:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return false
	var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
	if code != KEY_F3 or event.shift_pressed:
		return false
	toggle()
	return true


func _set_shown(value: bool, persist: bool) -> void:
	_shown = value
	visible = value
	if _root != null:
		_root.visible = value
	set_process(value)
	if value:
		_reset_window()
		_tick_accum = 0.0
		_clock = 0.0
		_announce()
		# Show the first sample immediately; the next refresh waits a full
		# throttle window, so a show plus a fast frame cannot double-refresh.
		_refresh()
	else:
		_tick_accum = 0.0
		_clock = 0.0
		if _a11y_status != null:
			_a11y_status.accessibility_live = A11Y_LIVE_OFF
			_a11y_status.text = ""
	if persist and not _forced:
		save_shown(value, _config_path_override)


func _announce() -> void:
	if _a11y_status == null:
		return
	_a11y_status.accessibility_live = A11Y_LIVE_POLITE
	_a11y_status.text = _t(
		"base.ui.perf_hud.a11y.announce",
		"Performance HUD shown."
	)
	a11y_announce_count += 1


# --- sampling --------------------------------------------------------------

func _process(delta: float) -> void:
	tick(delta)


## Deterministic entry point for the smoke; `_process` calls it with the frame
## delta. Visible-only, and every label refresh goes through the throttle.
func tick(delta: float) -> void:
	if not _shown:
		return
	if delta > 0.0:
		_sample_frame(delta)
	_clock += delta
	_tick_accum += delta
	if _tick_accum + 0.000001 < TICK_SECONDS:
		return
	_tick_accum = fmod(_tick_accum, TICK_SECONDS)
	_refresh()


func _sample_frame(delta: float) -> void:
	var ms := delta * 1000.0
	if _ring_count == RING_FRAMES:
		var old := _ring[_ring_head]
		_ring_ms_sum -= old
		_ring[_ring_head] = ms
		_ring_head = (_ring_head + 1) % RING_FRAMES
	else:
		_ring[(_ring_head + _ring_count) % RING_FRAMES] = ms
		_ring_count += 1
	_ring_ms_sum += ms
	_ring_seconds += delta

	# Time-based eviction keeps the window at WINDOW_SECONDS even when the
	# frame rate is low enough that the ring is not full.
	while _ring_count > 0:
		var oldest_s := _ring[_ring_head] / 1000.0
		if _ring_seconds - oldest_s < WINDOW_SECONDS:
			break
		_ring_seconds -= oldest_s
		_ring_ms_sum -= _ring[_ring_head]
		_ring_head = (_ring_head + 1) % RING_FRAMES
		_ring_count -= 1


func _reset_window() -> void:
	_ring_head = 0
	_ring_count = 0
	_ring_seconds = 0.0
	_ring_ms_sum = 0.0
	_fps = -1.0
	_frame_avg_ms = -1.0
	_frame_max_ms = -1.0
	_last_memory_clock = -1.0


func _refresh() -> void:
	update_count += 1
	if _ring_count > 0 and _ring_seconds > 0.0:
		_fps = float(_ring_count) / _ring_seconds
		_frame_avg_ms = _ring_ms_sum / float(_ring_count)
		_frame_max_ms = _window_max_ms()
	if _last_memory_clock < 0.0 or _clock - _last_memory_clock >= MEMORY_SECONDS:
		_last_memory_clock = _clock
		_memory_mb = process_memory_mb()
	_draw_calls = RenderingServer.get_rendering_info(
		RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME
	)
	var values := _source_values()
	_agents = int(values.get("agents", -1))
	_chunks = int(values.get("chunks", -1))
	_day = int(values.get("day", -1))
	_tick = int(values.get("tick", -1))
	_write_rows()


func _source_values() -> Dictionary:
	if _source == null or not is_instance_valid(_source):
		return {}
	if _source.has_method("perf_hud_values"):
		var values = _source.call("perf_hud_values")
		if values is Dictionary:
			return values
	return {}


func _window_max_ms() -> float:
	var peak := 0.0
	for index in _ring_count:
		peak = maxf(peak, _ring[(_ring_head + index) % RING_FRAMES])
	return peak


func _write_rows() -> void:
	_set_value("fps", _number(_fps, 1))
	if _frame_avg_ms < 0.0 or _frame_max_ms < 0.0:
		_set_value("frame", "—")
	else:
		_set_value("frame", str(_i18n.t("base.ui.perf_hud.frame_value", {
			"avg": _number(_frame_avg_ms, 1),
			"max": _number(_frame_max_ms, 1),
		})))
	if _memory_mb < 0.0:
		_set_value("memory", "—")
	else:
		_set_value("memory", str(_i18n.t("base.ui.perf_hud.memory_value", {
			"mb": _number(_memory_mb, 1),
		})))
	_set_value("draw_calls", _integer(_draw_calls))
	_set_value("agents", _integer(_agents))
	_set_value("chunks", _integer(_chunks))
	if _day < 0 or _tick < 0:
		_set_value("clock", "—")
	else:
		_set_value("clock", str(_i18n.t("base.ui.perf_hud.clock_value", {
			"day": _i18n.format_int(_day),
			"tick": _i18n.format_int(_tick),
		})))


func _set_value(id: String, value: String) -> void:
	var row: Dictionary = _rows.get(id, {})
	if row.is_empty():
		return
	if str(_last_text.get(id, "")) == value:
		return
	_last_text[id] = value
	var label: Label = row.get("value")
	if label != null:
		label.text = value
		label.accessibility_name = "%s: %s" % [
			str(_rows[id]["name"].text),
			value,
		]
		label_writes += 1


func _number(value: float, decimals: int) -> String:
	if value < 0.0 or not is_finite(value):
		return "—"
	return str(_i18n.format_float(value, decimals))


func _integer(value: int) -> String:
	if value < 0:
		return "—"
	return str(_i18n.format_int(value))


## RSS in MiB from `/proc/self/status`; `-1` when the file is unavailable
## (non-Linux), in which case the row shows `—` instead of a wrong number.
static func process_memory_mb() -> float:
	var file := FileAccess.open("/proc/self/status", FileAccess.READ)
	if file == null:
		return -1.0
	while not file.eof_reached():
		var line := file.get_line()
		if not line.begins_with("VmRSS:"):
			continue
		file.close()
		var parts := line.strip_edges().replace("\t", " ").split(" ", false)
		if parts.size() < 2 or not parts[1].is_valid_float():
			return -1.0
		return float(parts[1]) / 1024.0
	file.close()
	return -1.0


# --- read-only introspection (smoke) --------------------------------------

func read_values() -> Dictionary:
	return {
		"shown": _shown,
		"update_count": update_count,
		"label_writes": label_writes,
		"clock": _clock,
		"fps": _fps,
		"frame_avg_ms": _frame_avg_ms,
		"frame_max_ms": _frame_max_ms,
		"memory_mb": _memory_mb,
		"draw_calls": _draw_calls,
		"agents": _agents,
		"chunks": _chunks,
		"day": _day,
		"tick": _tick,
		"forced": _forced,
	}


## Stable description of the accessibility surface: hidden while off, one
## polite announcement on enable, values outside any live region.
func accessibility_snapshot() -> Dictionary:
	return {
		"shown": _shown,
		"root_visible": _root != null and _root.visible,
		"root_name": "" if _root == null else _root.accessibility_name,
		"root_description": "" if _root == null else _root.accessibility_description,
		"live": "off" if _a11y_status == null else _live_token(_a11y_status.accessibility_live),
		"status_text": "" if _a11y_status == null else _a11y_status.text,
		"announcements": a11y_announce_count,
		"mouse_filter": -1 if _root == null else _root.mouse_filter,
		"focus_mode": -1 if _root == null else _root.focus_mode,
	}


static func _live_token(value: int) -> String:
	return "polite" if value == A11Y_LIVE_POLITE else "off"


# --- per-profile persistence ----------------------------------------------

## `default` keeps its config beside the legacy settings file; a named profile
## is isolated under `user://profiles/<id>/`. The id is sanitized by
## `profile.gd`, so an invalid id cannot escape the profile root.
static func config_path(profile_id := "") -> String:
	var id := Profile.sanitize(
		profile_id if str(profile_id) != "" else Profile.active_profile()
	)
	if id == Profile.DEFAULT_PROFILE:
		return "user://" + CONFIG_FILE
	return Profile.PROFILE_ROOT.path_join(id).path_join(CONFIG_FILE)


static func load_shown(path := "") -> bool:
	var target := config_path() if str(path) == "" else str(path)
	if not FileAccess.file_exists(target):
		return false
	var config := ConfigFile.new()
	if config.load(target) != OK:
		return false
	return bool(config.get_value(CONFIG_SECTION, CONFIG_KEY, false))


## Write only the toggle value, preserving any other keys a future debug file
## may hold. A named profile's directory is created lazily here.
static func save_shown(shown: bool, path := "") -> void:
	var target := config_path() if str(path) == "" else str(path)
	if target.is_empty():
		return
	var absolute := ProjectSettings.globalize_path(target)
	DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	var config := ConfigFile.new()
	config.load(target)
	config.set_value(CONFIG_SECTION, CONFIG_KEY, shown)
	config.save(target)
