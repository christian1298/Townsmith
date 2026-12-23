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
## - Two pages. **Basic** is the compact readout above. **Detail**
##   (`Ctrl+F3` while the overlay is on) adds read-only renderer,
##   frame-breakdown, world, city, and memory rows. The page is view
##   state only and is never written to the profile, so a fresh run
##   always opens on Basic.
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

const UiDirection = preload("res://ui_direction.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")
## The overlay lives under a CanvasLayer, so the UiTheme autoload's root theme
## does not reach it; every surface below opts in through the shared tokens.
const Design = preload("res://ui_theme.gd")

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
## Overlay pages. Basic keeps the original compact readout; Detail adds
## renderer, frame, world, city, and memory rows. The page is view state.
const PAGE_BASIC := 0
const PAGE_DETAIL := 1
const PAGE_COUNT := 2
## FPS bands for the readout tone, matching the benchmark rating scale
## (docs/15): 60 FPS is the target and 30 FPS the playable floor.
const FPS_GOOD := 60.0
const FPS_WARNING := 30.0

## Detail page layout: [section key, section fallback, rows], where each
## row is [row id, label key, label fallback]. Built once in `_build_ui`,
## so a page switch only toggles visibility and never rebuilds a control.
const DETAIL_SECTIONS := [
	[
		"base.ui.perf_hud.section.renderer", "Renderer",
		[
			["render.draw_calls", "base.ui.perf_hud.draw_calls", "Draw calls"],
			["render.primitives", "base.ui.perf_hud.primitives", "Primitives"],
			["render.objects", "base.ui.perf_hud.objects", "Objects"],
		],
	],
	[
		"base.ui.perf_hud.section.frame", "Frame time",
		[
			["frame.fps", "base.ui.perf_hud.fps", "FPS"],
			["frame.process", "base.ui.perf_hud.process", "Process"],
			["frame.physics", "base.ui.perf_hud.physics", "Physics"],
		],
	],
	[
		"base.ui.perf_hud.section.world", "World",
		[
			["world.loaded", "base.ui.perf_hud.chunks_loaded", "Chunks loaded"],
			["world.queued", "base.ui.perf_hud.chunks_queued", "Chunks queued"],
		],
	],
	[
		"base.ui.perf_hud.section.city", "City",
		[
			["city.placements", "base.ui.perf_hud.placements", "Placements"],
			["city.citizens", "base.ui.perf_hud.citizens", "Citizens"],
			["city.sites", "base.ui.perf_hud.construction_sites", "Construction sites"],
		],
	],
	[
		"base.ui.perf_hud.section.memory", "Memory",
		[
			["memory.static", "base.ui.perf_hud.memory_static", "Static"],
			["memory.video", "base.ui.perf_hud.memory_video", "Video"],
		],
	],
]

## Source keys copied from an optional `perf_hud_detail_values()`.
## A missing key stays `-1`, which renders as `—`.
const DETAIL_SOURCE_KEYS := ["chunks_loaded", "chunks_queued", "placements", "citizens", "sites"]

var _i18n
var _source: Object
var _shown := false
var _forced := false
var _config_path_override := ""

var _root: Control
var _panel: PanelContainer
var _title: Label
var _hint: Label
var _page_label: Label
var _basic_grid: GridContainer
var _detail_box: VBoxContainer
var _section_headers: Array[Label] = []
var _page := PAGE_BASIC
## Detail page samples. `-1` / `-1.0` means unknown and renders as `—`.
var _detail: Dictionary = {}
## Row id -> {"name": Label, "value": Label}. Built once in `_build_ui`.
var _rows: Dictionary = {}
var _last_text: Dictionary = {}
## Row id -> last applied severity tone, so an unchanged sample does not
## rewrite a theme override every refresh.
var _last_tone: Dictionary = {}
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
	_reset_detail()
	_build_ui()
	_apply_static_text()
	_apply_direction()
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
	_apply_direction()
	_set_shown(_forced or load_shown(_config_path_override), false)


## Mirror/unmirror the full-rect overlay root so the top-left panel moves to
## the top-right in RTL locales (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _root != null and is_instance_valid(_root):
		UiDirection.apply_root(_root, direction)


func _apply_direction() -> void:
	var direction := "ltr"
	if _source != null and _source.has_method("ui_direction"):
		direction = str(_source.ui_direction())
	elif _i18n != null and _i18n.has_method("direction"):
		direction = str(_i18n.direction())
	apply_direction(direction)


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
	Design.apply_panel(_panel)
	_root.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_XS)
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
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_title.add_theme_color_override("font_color", Design.TEXT)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	heading.add_child(_title)

	_page_label = Label.new()
	_page_label.name = "Page"
	_page_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_page_label.add_theme_color_override("font_color", Design.ACCENT)
	_page_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page_label.focus_mode = Control.FOCUS_NONE
	heading.add_child(_page_label)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_hint.add_theme_color_override("font_color", Design.TEXT_MUTED)
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	heading.add_child(_hint)

	_basic_grid = GridContainer.new()
	_basic_grid.name = "Rows"
	_basic_grid.columns = 2
	_basic_grid.add_theme_constant_override("h_separation", Design.SPACE_M)
	_basic_grid.add_theme_constant_override("v_separation", Design.SPACE_XS)
	_basic_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_basic_grid.focus_mode = Control.FOCUS_NONE
	column.add_child(_basic_grid)
	for id in ["fps", "frame", "memory", "draw_calls", "agents", "chunks", "clock"]:
		_add_row(_basic_grid, str(id), str(id))

	_detail_box = VBoxContainer.new()
	_detail_box.name = "Detail"
	_detail_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_detail_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail_box.focus_mode = Control.FOCUS_NONE
	column.add_child(_detail_box)
	_build_detail_rows()
	_detail_box.visible = false

	_a11y_status = Label.new()
	_a11y_status.name = "PerfHudStatus"
	_a11y_status.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y_status.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y_status.focus_mode = Control.FOCUS_NONE
	_a11y_status.accessibility_live = A11Y_LIVE_OFF
	_root.add_child(_a11y_status)


## One read-only name/value row. Every label ignores the mouse and focus,
## so both pages stay non-interactive.
func _add_row(grid: GridContainer, id: String, text: String) -> void:
	var node_id := id.replace(".", "_")
	var name_label := Label.new()
	name_label.name = "Name_" + node_id
	name_label.text = text
	name_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	name_label.add_theme_color_override("font_color", Design.TEXT_MUTED)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.focus_mode = Control.FOCUS_NONE
	grid.add_child(name_label)

	var value_label := Label.new()
	value_label.name = "Value_" + node_id
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	value_label.add_theme_color_override("font_color", Design.TEXT)
	value_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value_label.focus_mode = Control.FOCUS_NONE
	grid.add_child(value_label)

	_rows[id] = {"name": name_label, "value": value_label}
	_last_text[id] = "—"


## Section headers and rows for the detail page. Built once, then shown
## and hidden by `_apply_page`.
func _build_detail_rows() -> void:
	_section_headers.clear()
	for section in DETAIL_SECTIONS:
		var slug := str(section[0]).get_slice(".", -1)
		var header := Label.new()
		header.name = "Section_" + slug
		Design.section_label(header, str(section[1]))
		header.mouse_filter = Control.MOUSE_FILTER_IGNORE
		header.focus_mode = Control.FOCUS_NONE
		_detail_box.add_child(header)
		_section_headers.append(header)

		var grid := GridContainer.new()
		grid.name = "Rows_" + slug
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", Design.SPACE_M)
		grid.add_theme_constant_override("v_separation", Design.SPACE_XS)
		grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
		grid.focus_mode = Control.FOCUS_NONE
		_detail_box.add_child(grid)
		for row_def in section[2]:
			_add_row(grid, str(row_def[0]), str(row_def[2]))


func _apply_static_text() -> void:
	if _root == null:
		return
	if _i18n == null:
		_i18n = WorldI18n.new()
	var title := _t("base.ui.perf_hud.title", "Performance")
	_title.text = title
	_root.accessibility_name = _t("base.ui.perf_hud.a11y.name", "Performance HUD")
	_root.accessibility_description = _t(
		"base.ui.perf_hud.a11y.description",
		"Developer overlay. Press F3 to hide it and Ctrl+F3 to switch pages. Values update four times per second."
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
	for section in DETAIL_SECTIONS:
		for row_def in section[2]:
			var id := str(row_def[0])
			var row: Dictionary = _rows.get(id, {})
			var name_label: Label = row.get("name")
			if name_label != null:
				var label_text := _t(str(row_def[1]), str(row_def[2]))
				name_label.text = label_text
				name_label.accessibility_name = label_text
	for index in _section_headers.size():
		var header: Label = _section_headers[index]
		var header_text := _t(str(DETAIL_SECTIONS[index][0]), str(DETAIL_SECTIONS[index][1]))
		header.text = header_text
		header.accessibility_name = header_text
	for id in _rows:
		var row: Dictionary = _rows[id]
		var value_label: Label = row["value"]
		value_label.text = "—"
		_last_text[id] = "—"
		value_label.accessibility_name = str(_rows[id]["name"].text)
	_apply_page()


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


## Current page token (`basic` / `detail`); read-only for the smoke.
func page_token() -> String:
	return "detail" if _page == PAGE_DETAIL else "basic"


## Advance Basic -> Detail -> Basic. The immediate refresh keeps the
## newly visible page current, and resetting the accumulator means the
## next scheduled refresh still waits a full throttle window. The page is
## not persisted and never touches the profile file.
func cycle_page() -> int:
	_page = (_page + 1) % PAGE_COUNT
	_apply_page()
	if _shown:
		_tick_accum = 0.0
		_refresh()
	return _page


func _page_name() -> String:
	if _page == PAGE_DETAIL:
		return _t("base.ui.perf_hud.page.detail", "Detail")
	return _t("base.ui.perf_hud.page.basic", "Basic")


## Show exactly one page and relabel the heading. Called on every build,
## locale change, and cycle; it allocates nothing in steady state.
func _apply_page() -> void:
	if _root == null or _i18n == null:
		return
	if _basic_grid != null:
		_basic_grid.visible = _page == PAGE_BASIC
	if _detail_box != null:
		_detail_box.visible = _page == PAGE_DETAIL
	if _page_label != null:
		_page_label.text = str(_i18n.t("base.ui.perf_hud.page_indicator", {
			"page": _page_name(),
			"index": _i18n.format_int(_page + 1),
			"count": _i18n.format_int(PAGE_COUNT),
		}))
		_page_label.accessibility_name = _page_label.text
	if _hint != null:
		if _page == PAGE_DETAIL:
			_hint.text = _t("base.ui.perf_hud.hint_detail", "F3 · Ctrl+F3")
		else:
			_hint.text = _t("base.ui.perf_hud.hint", "F3")


## F3 path shared by the world scene and the smoke. Shift+F3 stays the follow
## shortcut in the world, so a shifted press is not consumed here. Ctrl+F3
## pages the detail view, but only while the overlay is already visible.
func handle_key(event: InputEvent) -> bool:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return false
	var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
	if code != KEY_F3:
		return false
	if event.shift_pressed:
		return false
	if event.ctrl_pressed:
		if not _shown:
			return false
		cycle_page()
		return true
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
	_reset_detail()


func _reset_detail() -> void:
	_detail = {
		"draw_calls": -1,
		"primitives": -1,
		"objects": -1,
		"process_ms": -1.0,
		"physics_ms": -1.0,
		"memory_static_mb": -1.0,
		"memory_video_mb": -1.0,
		"chunks_loaded": -1,
		"chunks_queued": -1,
		"placements": -1,
		"citizens": -1,
		"sites": -1,
	}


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
	# The bridge reads behind the detail rows are not free, so they are
	# sampled only while that page is visible.
	if _page == PAGE_DETAIL:
		_sample_detail()
		_write_detail_rows()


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
	_set_value("fps", _number(_fps, 1), fps_tone(_fps))
	if _frame_avg_ms < 0.0 or _frame_max_ms < 0.0:
		_set_value("frame", "—")
	else:
		_set_value("frame", str(_i18n.t("base.ui.perf_hud.frame_value", {
			"avg": _number(_frame_avg_ms, 1),
			"max": _number(_frame_max_ms, 1),
		})), frame_tone(_frame_avg_ms))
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


func _set_value(id: String, value: String, tone: Color = Color.TRANSPARENT) -> void:
	var row: Dictionary = _rows.get(id, {})
	if row.is_empty():
		return
	var label: Label = row.get("value")
	if label != null:
		# The tone is a visual encoding of the current sample, so it is
		# refreshed even when the formatted text is unchanged (the text write
		# below stays throttled by `_last_text`); an unchanged tone is a no-op.
		var color := tone if tone.a > 0.0 else Design.TEXT
		if _last_tone.get(id) != color:
			_last_tone[id] = color
			label.add_theme_color_override("font_color", color)
	if str(_last_text.get(id, "")) == value:
		return
	_last_text[id] = value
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


## Severity tone for a live FPS sample, on the design-system palette. Unknown
## samples stay neutral; the bands are the benchmark rating scale (docs/15).
static func fps_tone(fps: float) -> Color:
	if fps < 0.0 or not is_finite(fps):
		return Design.TEXT
	if fps < FPS_WARNING:
		return Design.DANGER
	if fps < FPS_GOOD:
		return Design.ACCENT
	return Design.SUCCESS


## Severity tone for a frame-time sample in milliseconds: the same 60/30 FPS
## bands expressed as 16.7 / 33.3 ms. Unknown samples stay neutral.
static func frame_tone(ms: float) -> Color:
	if ms < 0.0 or not is_finite(ms):
		return Design.TEXT
	if ms > 1000.0 / FPS_WARNING:
		return Design.DANGER
	if ms > 1000.0 / FPS_GOOD:
		return Design.ACCENT
	return Design.SUCCESS


## Sample the detail page. With no drawing device (headless or a dummy
## driver) the renderer monitors read zero, which is indistinguishable from
## an empty frame, so they stay unknown and render as `—`.
func _sample_detail() -> void:
	var headless := DisplayServer.get_name() == "headless"
	if headless:
		_detail["draw_calls"] = -1
		_detail["primitives"] = -1
		_detail["objects"] = -1
		_detail["memory_video_mb"] = -1.0
	else:
		_detail["draw_calls"] = int(Performance.get_monitor(
			Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		_detail["primitives"] = int(Performance.get_monitor(
			Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		_detail["objects"] = int(Performance.get_monitor(
			Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
		_detail["memory_video_mb"] = _bytes_to_mb(Performance.get_monitor(
			Performance.RENDER_VIDEO_MEM_USED))
	var process_seconds: float = Performance.get_monitor(Performance.TIME_PROCESS)
	_detail["process_ms"] = process_seconds * 1000.0 if process_seconds > 0.0 else -1.0
	var physics_seconds: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
	_detail["physics_ms"] = physics_seconds * 1000.0 if physics_seconds > 0.0 else -1.0
	_detail["memory_static_mb"] = _bytes_to_mb(
		Performance.get_monitor(Performance.MEMORY_STATIC))
	var values := _source_detail_values()
	for key in DETAIL_SOURCE_KEYS:
		_detail[key] = int(values.get(key, -1))


func _source_detail_values() -> Dictionary:
	if _source == null or not is_instance_valid(_source):
		return {}
	if _source.has_method("perf_hud_detail_values"):
		var values = _source.call("perf_hud_detail_values")
		if values is Dictionary:
			return values
	return {}


func _write_detail_rows() -> void:
	_set_value("render.draw_calls", _integer(int(_detail["draw_calls"])))
	_set_value("render.primitives", _integer(int(_detail["primitives"])))
	_set_value("render.objects", _integer(int(_detail["objects"])))
	_set_value("frame.fps", _number(_fps, 1), fps_tone(_fps))
	_set_value(
		"frame.process",
		_milliseconds(float(_detail["process_ms"])),
		frame_tone(float(_detail["process_ms"]))
	)
	_set_value(
		"frame.physics",
		_milliseconds(float(_detail["physics_ms"])),
		frame_tone(float(_detail["physics_ms"]))
	)
	_set_value("world.loaded", _integer(int(_detail["chunks_loaded"])))
	_set_value("world.queued", _integer(int(_detail["chunks_queued"])))
	_set_value("city.placements", _integer(int(_detail["placements"])))
	_set_value("city.citizens", _integer(int(_detail["citizens"])))
	_set_value("city.sites", _integer(int(_detail["sites"])))
	_set_value("memory.static", _megabytes(float(_detail["memory_static_mb"])))
	_set_value("memory.video", _megabytes(float(_detail["memory_video_mb"])))


func _milliseconds(value: float) -> String:
	if value < 0.0 or not is_finite(value):
		return "—"
	return str(_i18n.t("base.ui.perf_hud.ms_value", {"ms": _number(value, 2)}))


func _megabytes(value: float) -> String:
	if value < 0.0 or not is_finite(value):
		return "—"
	return str(_i18n.t("base.ui.perf_hud.memory_value", {"mb": _number(value, 1)}))


## Bytes -> MiB; zero, negative, and non-finite samples are unknown.
static func _bytes_to_mb(value: float) -> float:
	if value <= 0.0 or not is_finite(value):
		return -1.0
	return value / (1024.0 * 1024.0)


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
		"page": _page,
		"page_token": page_token(),
		"renderer_available": DisplayServer.get_name() != "headless",
		"detail": _detail.duplicate(),
	}


## Text currently shown in a row, or `""` for an unknown id. The smoke
## uses it to pin the locale-formatted values and the `—` fallbacks.
func row_text(id: String) -> String:
	var row: Dictionary = _rows.get(id, {})
	if row.is_empty():
		return ""
	var label: Label = row.get("value")
	return "" if label == null else label.text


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
