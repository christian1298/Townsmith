extends Control

const BusLines = preload("res://bus_lines.gd")

## Read-only corner minimap (M in Mayor mode), with a session-only zoom/pan view
## and six data layers: Base, Services, Traffic, Zones, Districts, and Transit.
##
## A small top-down view of the city. Base shows road segments, placement
## footprints coloured by kind, and the Mayor camera's target plus a view cone.
## Services overlays operational utility/civic coverage radii and tinted homes
## from `services_state()` / `utilities_state()` / `world_placements()`. Traffic
## colours road edges by the live `traffic_congestion` load/capacity metric with
## a peak hint. Zones paints `zone_state()` cells (residential, commercial,
## industrial, park). Districts draws named district policy circles with
## colour-coded fills and distinguishable outlines plus tinted settlement
## boundary rings from the read-only `district_policies_state()` and
## `settlements()` reads. Transit draws committed bus line ribbons and stop
## markers from the read-only `transit_lines()` payload (colour-coded by line id
## through `bus_lines.gd`'s deterministic palette). Every mode is a pure
## projection of bridge dictionaries, so no new bridge method exists and nothing
## mutates the world, simulation, save, or a checksum.
##
## Layer cycling is local to the panel: the focusable on-panel **Layer** button,
## `L` while the panel has focus, or pad `X` while it has focus. Nothing here is
## a global chord; Esc/B/M/zoom/pan/recentre keep their existing behavior. The
## selection is session-only (not saved) and survives hiding/showing the panel.
##
## Redraw is static: the node samples its sources at most once per
## `REFRESH_SECONDS` (0.5 s), and `_draw` only walks the cached lists. There is
## no per-frame bridge read and no animation, so Reduced motion needs no branch.
##
## The view is a window on that snapshot. `refresh()` fits the city once into
## `fit_rect()`; the wheel (over the panel) and the pad's LT/RT then zoom
## between `MIN_ZOOM` and `MAX_ZOOM`, and the middle button or the arrow keys
## (while the panel has focus) pan. `Home` returns to the fitted view. A left
## click inside the map square, or `Enter`/pad A while the panel has focus,
## recentres the Mayor camera through the injected `recentre_source` callback:
## the panel only maps the point (inverted through `world_to_panel`, clamped to
## `fit_rect()`) and the world owns the camera write. A handled map click is
## consumed; clicks outside the square still pass through to the world. Zoom,
## pan, and recentre are session state only: they are never written to a
## profile, a save, or the bridge, and they are applied in one step, so there
## is still no animation to gate on Reduced motion. A single world-to-panel
## transform (`world_to_panel`) serves every layer, so zoom and pan cannot
## desynchronise roads, footprints, the marker, or its cone.
##
## Data sources are `Callable`s rather than a bridge object, so the headless
## smoke can feed fixed dictionaries without a world, a save, or a server.

const REFRESH_SECONDS := 0.5
## Bounded read budgets. A 250k-placement save must not stall the panel.
const MAX_ROADS := 512
const MAX_PLACEMENTS := 4096
## Layer draw/classification budgets. Counts report the real payload totals;
## geometry past a cap is omitted and noted in the state (`truncated`) and the
## compact legend (`+N more`) instead of silently disappearing.
const MAX_SERVICE_SITES := 256
const MAX_TRAFFIC_EDGES := 512
const MAX_ZONE_CELLS := 4096
const MAX_DISTRICT_POLICIES := 64
const MAX_SETTLEMENTS := 64
const DISTRICT_SEGMENTS := 28
const MAX_TRANSIT_LINES := 64
const MAX_TRANSIT_STOPS := 512
const MAX_TRANSIT_SEGMENTS := 512
## A11y copy stays inside the shared 120-character pseudo-locale bound.
const A11Y_MAX := 120
## `Control.accessibility_live` polite value (Godot 4.7 exposes the property but
## no named enum constants).
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"
## Layers in cycle order (session-only).
const LAYER_BASE := "base"
const LAYER_SERVICES := "services"
const LAYER_TRAFFIC := "traffic"
const LAYER_ZONES := "zones"
const LAYER_DISTRICTS := "districts"
const LAYER_TRANSIT := "transit"
const LAYER_ORDER: Array[String] = [
	LAYER_BASE, LAYER_SERVICES, LAYER_TRAFFIC, LAYER_ZONES, LAYER_DISTRICTS,
	LAYER_TRANSIT,
]
## The smallest square the view ever shows, in metres. A fresh city still gets
## a readable map area instead of a degenerate zero-size rect.
const MIN_SPAN_M := 400.0
## Session-only view limits. 0.5x shows twice the fitted city, 4x a quarter.
const MIN_ZOOM := 0.5
const MAX_ZOOM := 4.0
const ZOOM_STEP := 1.25
## One pad trigger press is one zoom step; the axis must fall below this before
## it can fire again, so holding LT/RT does not run away.
const TRIGGER_DEADZONE := 0.5
## Arrow-key pan step in panel pixels (converted through the live scale).
const PAN_STEP_PX := 24.0
const PADDING := 8.0
const TITLE_H := 18.0
const LAYER_H := 18.0
const FOOTER_H := 16.0
const HINT_H := 14.0
const ZOOM_LABEL_W := 76.0
const MARKER_RADIUS := 4.0
const CAMERA_CONE_PX := 30.0
const CAMERA_CONE_DEG := 34.0

const PANEL_BG := Color(0.06, 0.08, 0.11, 0.86)
const MAP_BG := Color(0.10, 0.13, 0.17, 0.92)
const BORDER := Color(0.55, 0.62, 0.70, 0.85)
const FOCUS_COLOR := Color(0.98, 0.82, 0.36)
const TEXT_COLOR := Color(0.86, 0.90, 0.94)
const ROAD_COLOR := Color(0.78, 0.78, 0.72)
const HOME_COLOR := Color(0.45, 0.82, 0.50)
const WORK_COLOR := Color(0.45, 0.65, 0.95)
const CIVIC_COLOR := Color(0.95, 0.78, 0.35)
const CAMERA_COLOR := Color(0.98, 0.32, 0.26)
const CONE_COLOR := Color(0.98, 0.32, 0.26, 0.22)
const ROAD_CONTEXT_COLOR := Color(0.55, 0.60, 0.66, 0.55)
const SITE_COLORS := {
	"water": Color(0.24, 0.60, 1.0, 1.0),
	"power": Color(1.0, 0.84, 0.28, 1.0),
	"school": Color(0.42, 0.90, 0.52, 1.0),
	"clinic": Color(0.95, 0.55, 0.85, 1.0),
	"fire": Color(1.0, 0.40, 0.30, 1.0),
	"police": Color(0.55, 0.60, 1.0, 1.0),
}
const HOME_STATE_COLORS := {
	"served": Color(0.36, 0.88, 0.48, 0.95),
	"unserved": Color(0.95, 0.28, 0.28, 0.95),
	"no_coverage": Color(0.78, 0.78, 0.78, 0.70),
}
const ZONE_COLORS := {
	"residential": Color(0.35, 0.86, 0.45, 0.72),
	"commercial": Color(0.35, 0.62, 1.0, 0.72),
	"industrial": Color(1.0, 0.72, 0.30, 0.72),
	"park": Color(0.20, 0.85, 0.72, 0.72),
}
const ZONE_ORDER: Array[String] = [
	"residential", "commercial", "industrial", "park",
]
## Policy circles cycle through distinct fill/outline pairs; settlements use
## their own palette so both boundary families read apart at a glance.
const DISTRICT_FILLS: Array[Color] = [
	Color(0.38, 0.62, 1.0, 0.30),
	Color(1.0, 0.64, 0.30, 0.30),
	Color(0.72, 0.52, 1.0, 0.30),
	Color(0.96, 0.46, 0.66, 0.30),
	Color(0.32, 0.86, 0.78, 0.30),
	Color(0.92, 0.86, 0.36, 0.30),
]
const DISTRICT_OUTLINES: Array[Color] = [
	Color(0.64, 0.82, 1.0, 0.96),
	Color(1.0, 0.80, 0.56, 0.96),
	Color(0.84, 0.72, 1.0, 0.96),
	Color(1.0, 0.70, 0.82, 0.96),
	Color(0.62, 1.0, 0.92, 0.96),
	Color(1.0, 0.96, 0.62, 0.96),
]
const SETTLEMENT_FILL := Color(0.80, 0.90, 0.82, 0.14)
const SETTLEMENT_OUTLINE := Color(0.80, 0.94, 0.86, 0.95)
const DISTRICT_OUTLINE_WIDTH := 2.0
const SETTLEMENT_OUTLINE_WIDTH := 1.25
## Blue -> teal -> yellow (monotonic lightness), with a distinct overload tone.
const TRAFFIC_STOPS: Array[Color] = [
	Color(0.24, 0.45, 0.88),
	Color(0.16, 0.72, 0.74),
	Color(0.98, 0.88, 0.25),
]
const TRAFFIC_OVER_COLOR := Color(0.95, 0.32, 0.24)
const HOME_MARKER_PX := 3.0
const TRANSIT_CASING_COLOR := Color(0.04, 0.06, 0.09, 0.88)
const TRANSIT_STOP_HALO_COLOR := Color(0.04, 0.06, 0.09, 0.95)
const TRANSIT_STOP_OUTLINE_COLOR := Color(0.96, 0.98, 1.0, 0.95)
const TRANSIT_RIBBON_CASING_PX := 5.0
const TRANSIT_RIBBON_WIDTH_PX := 3.0
const TRANSIT_STOP_RADIUS_PX := 3.0
const TRANSIT_STOP_HALO_PX := 1.15

const KIND_HOME := "home"
const KIND_WORK := "work"
const KIND_CIVIC := "civic"

var _i18n
var _roads_source := Callable()
var _placements_source := Callable()
var _camera_source := Callable()
var _recentre_source := Callable()
var _services_source := Callable()
var _utilities_source := Callable()
var _traffic_source := Callable()
var _zones_source := Callable()
var _districts_source := Callable()
var _transit_source := Callable()
var _title: Label
var _layer_button: Button
var _live_label: Label
var _zoom_label: Label
var _counts_label: Label
var _hint_label: Label
var _open := false
var _refresh_accum := 0.0
# Cached draw data, rebuilt only by `refresh()`.
var _roads: Array = []
var _placements: Array = []
var _camera := {}
var _fit := Rect2()
var _view := Rect2()
var _kind_counts := {KIND_HOME: 0, KIND_WORK: 0, KIND_CIVIC: 0}
# Session-only layer selection; never written to a profile, save, or bridge.
var _layer := LAYER_BASE
var _layer_state: Dictionary = {}
# CPU-side mirrors of the active layer's draw data (also read by the smoke).
var _service_sites: Array = []
var _service_homes: Array = []
var _traffic_edges: Array = []
var _zone_cells: Array = []
var _district_policies: Array = []
var _settlement_regions: Array = []
var _transit_lines: Array = []
var _transit_stops: Array = []
var _transit_segments: Array = []
# Session-only view state: `_zoom` scales the fitted square, `_pan` offsets its
# centre in metres. Neither is saved anywhere; `_apply_view()` clamps `_pan`.
var _zoom := 1.0
var _pan := Vector2.ZERO
var _panning := false
var _left_trigger_held := false
var _right_trigger_held := false


func _ready() -> void:
	_ensure_ui()
	_apply_text()
	set_process(true)


func _ensure_ui() -> void:
	if _title != null:
		return
	# PASS: the panel reads the wheel and the middle button, consumes a handled
	# map click, and still lets an outside or closed click fall through.
	mouse_filter = Control.MOUSE_FILTER_PASS
	# ALL puts the open panel in the Tab focus ring so keyboard players can
	# pan/recentre without a mouse; the arrow keys pan only while it owns focus,
	# and Tab still leaves, so there is no trap.
	focus_mode = Control.FOCUS_ALL
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	_title = Label.new()
	_title.name = "MinimapTitle"
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	_title.add_theme_font_size_override("font_size", 13)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.anchor_right = 1.0
	_title.offset_left = PADDING
	_title.offset_top = 3.0
	_title.offset_right = -ZOOM_LABEL_W - PADDING
	_title.offset_bottom = TITLE_H
	add_child(_title)
	_zoom_label = Label.new()
	_zoom_label.name = "MinimapZoom"
	_zoom_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_zoom_label.focus_mode = Control.FOCUS_NONE
	_zoom_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_zoom_label.add_theme_font_size_override("font_size", 11)
	_zoom_label.add_theme_color_override("font_color", TEXT_COLOR)
	_zoom_label.anchor_left = 1.0
	_zoom_label.anchor_right = 1.0
	_zoom_label.offset_left = -ZOOM_LABEL_W - PADDING
	_zoom_label.offset_top = 4.0
	_zoom_label.offset_right = -PADDING
	_zoom_label.offset_bottom = TITLE_H
	add_child(_zoom_label)
	_counts_label = Label.new()
	_counts_label.name = "MinimapCounts"
	_counts_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_counts_label.focus_mode = Control.FOCUS_NONE
	_counts_label.add_theme_font_size_override("font_size", 11)
	_counts_label.add_theme_color_override("font_color", TEXT_COLOR)
	_counts_label.anchor_top = 1.0
	_counts_label.anchor_bottom = 1.0
	_counts_label.offset_left = PADDING
	_counts_label.offset_top = -FOOTER_H - 2.0
	_counts_label.offset_right = -PADDING
	_counts_label.offset_bottom = -3.0
	add_child(_counts_label)
	_hint_label = Label.new()
	_hint_label.name = "MinimapHint"
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_label.focus_mode = Control.FOCUS_NONE
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.add_theme_font_size_override("font_size", 10)
	_hint_label.add_theme_color_override("font_color", Color(0.68, 0.75, 0.82))
	_hint_label.anchor_top = 1.0
	_hint_label.anchor_bottom = 1.0
	_hint_label.offset_left = PADDING
	_hint_label.offset_right = -PADDING
	_hint_label.offset_top = -FOOTER_H - HINT_H - 2.0
	_hint_label.offset_bottom = -FOOTER_H - 2.0
	add_child(_hint_label)
	# Focusable on-panel layer control. It sits below the title and outside the
	# map square, so it never intercepts a recentre click and keeps its own
	# focus stop in the Tab/D-pad ring (Tab still leaves the panel).
	_layer_button = Button.new()
	_layer_button.name = "MinimapLayer"
	_layer_button.focus_mode = Control.FOCUS_ALL
	_layer_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_layer_button.anchor_right = 1.0
	_layer_button.offset_left = PADDING
	_layer_button.offset_right = -PADDING
	_layer_button.offset_top = TITLE_H + 1.0
	_layer_button.offset_bottom = TITLE_H + LAYER_H + 1.0
	_layer_button.add_theme_font_size_override("font_size", 11)
	_layer_button.add_theme_color_override("font_color", TEXT_COLOR)
	_layer_button.add_theme_color_override("font_focus_color", FOCUS_COLOR)
	_layer_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	_layer_button.add_theme_color_override("font_pressed_color", FOCUS_COLOR)
	_layer_button.add_theme_stylebox_override("normal", _layer_style(Color(0.12, 0.16, 0.21, 0.92), Color(0.35, 0.42, 0.50, 0.8)))
	_layer_button.add_theme_stylebox_override("hover", _layer_style(Color(0.15, 0.20, 0.26, 0.95), Color(0.55, 0.65, 0.75, 0.9)))
	_layer_button.add_theme_stylebox_override("pressed", _layer_style(Color(0.10, 0.13, 0.17, 0.95), FOCUS_COLOR))
	_layer_button.add_theme_stylebox_override("focus", _layer_style(Color(0.0, 0.0, 0.0, 0.0), FOCUS_COLOR))
	_layer_button.pressed.connect(_on_layer_button_pressed)
	_layer_button.gui_input.connect(_on_layer_button_gui_input)
	add_child(_layer_button)
	# Zero-alpha polite live region for layer changes (screen-reader feedback
	# without adding visible chrome or animation).
	_live_label = Label.new()
	_live_label.name = "MinimapLayerLive"
	_live_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live_label.custom_minimum_size = Vector2(1.0, 1.0)
	_live_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live_label.focus_mode = Control.FOCUS_NONE
	_live_label.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live_label)
	_refresh_zoom_text()
	_refresh_layer_button()


func _layer_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.content_margin_left = 6.0
	style.content_margin_right = 6.0
	style.content_margin_top = 1.0
	style.content_margin_bottom = 1.0
	return style


func configure(
	i18n,
	roads_source: Callable,
	placements_source: Callable,
	camera_source: Callable,
	recentre_source: Callable = Callable(),
	services_source: Callable = Callable(),
	utilities_source: Callable = Callable(),
	traffic_source: Callable = Callable(),
	zones_source: Callable = Callable(),
	districts_source: Callable = Callable(),
	transit_source: Callable = Callable()
) -> void:
	_i18n = i18n
	_roads_source = roads_source
	_placements_source = placements_source
	_camera_source = camera_source
	_recentre_source = recentre_source
	_services_source = services_source
	_utilities_source = utilities_source
	_traffic_source = traffic_source
	_zones_source = zones_source
	_districts_source = districts_source
	_transit_source = transit_source
	_ensure_ui()
	_apply_text()
	queue_redraw()


## Active minimap layer (`base`, `services`, `traffic`, `zones`, `districts`,
## or `transit`).
func layer() -> String:
	return _layer


func layer_button() -> Button:
	return _layer_button


func live_region() -> Label:
	return _live_label


func live_region_text() -> String:
	return _live_label.text if _live_label != null else ""


## Compact localized legend for the active layer (base counts or layer state).
func layer_legend_text() -> String:
	if not _layer_state.is_empty():
		return str(_layer_state.get("legend", ""))
	if _counts_label != null:
		return _counts_label.text
	return ""


## Duplicate of the active layer's parsed state (counts, reasons, truncation).
func layer_state() -> Dictionary:
	return _layer_state.duplicate(true)


## Session-only, open-panel-only layer change. Returns true when accepted.
func set_layer(layer_name: String) -> bool:
	if not _open or not LAYER_ORDER.has(layer_name):
		return false
	if _layer == layer_name:
		refresh()
		return true
	_layer = layer_name
	refresh()
	_announce_layer()
	return true


## Cycle Base -> Services -> Traffic -> Zones -> Districts -> Transit -> Base
## while open. Returns the new layer id, or "" while closed (the selection is
## retained).
func cycle_layer() -> String:
	if not _open:
		return ""
	var index := LAYER_ORDER.find(_layer)
	_layer = LAYER_ORDER[(index + 1) % LAYER_ORDER.size()]
	refresh()
	_announce_layer()
	return _layer


func is_open() -> bool:
	return _open


func set_open(value: bool) -> bool:
	_open = value
	visible = value
	if value:
		refresh()
	else:
		_refresh_accum = 0.0
		# A held trigger must not count as a fresh press after reopening.
		_left_trigger_held = false
		_right_trigger_held = false
		_panning = false
	return _open


func toggle() -> bool:
	return set_open(not _open)


func title_text() -> String:
	return _tr("base.ui.minimap.title")


func hint_text() -> String:
	return _tr("base.ui.minimap.hint")


func marker_counts() -> Dictionary:
	if _camera.is_empty():
		return {"roads": _roads.size(), "placements": _placements.size(), "camera": 0}
	return {"roads": _roads.size(), "placements": _placements.size(), "camera": 1}


func kind_counts() -> Dictionary:
	return _kind_counts.duplicate()


## World-space XZ bounds currently visible (the fitted snapshot plus zoom/pan).
func view_rect() -> Rect2:
	return _view


## World-space XZ bounds the snapshot was fitted to: the pannable city bounds.
func fit_rect() -> Rect2:
	return _fit


## Session-only zoom factor. 1.0 is the fitted city, 4.0 a quarter of it.
func zoom() -> float:
	return _zoom


## Session-only pan offset from the fitted centre, in metres (clamped).
func pan_offset() -> Vector2:
	return _pan


## Panel-space rect the map itself is drawn into.
func map_area() -> Rect2:
	return _map_rect()


## Clipped, panel-space oriented footprint polygon for a cached placement.
## Empty for an out-of-range index or a fully clipped-away footprint.
func footprint_polygon(index: int) -> PackedVector2Array:
	if index < 0 or index >= _placements.size():
		return PackedVector2Array()
	return _placement_panel_polygon(_placements[index])


## Panel-space point for a world-space XZ point. Roads, footprints, the camera
## marker, and its cone all go through this one transform.
func world_to_panel(point: Vector2) -> Vector2:
	return _to_panel(point)


## Inverse of `world_to_panel`: map a panel point to world XZ and clamp it to
## the fitted snapshot bounds so a click can never teleport the camera outside
## the valid city/camera region.
func panel_to_world(point: Vector2) -> Vector2:
	var map := _map_rect()
	if _view.size.x <= 0.0 or map.size.x <= 0.0 or map.size.y <= 0.0:
		return _fit.get_center()
	var t := Vector2(
		(point.x - map.position.x) / map.size.x,
		(point.y - map.position.y) / map.size.y
	)
	var world := _view.position + Vector2(t.x * _view.size.x, t.y * _view.size.y)
	return Vector2(
		clampf(world.x, _fit.position.x, _fit.end.x),
		clampf(world.y, _fit.position.y, _fit.end.y)
	)


## Recentre the Mayor camera from a panel-space click/activation. Returns true
## only for an open panel point inside the map square; outside/closed points
## return false and stay unhandled so they pass through as before.
func recentre_at(panel_point: Vector2) -> bool:
	if not _open:
		return false
	var map := _map_rect()
	if not map.has_point(panel_point):
		return false
	var world := panel_to_world(panel_point)
	if _recentre_source.is_valid():
		_recentre_source.call(world)
	# Only a handled map click refreshes the marker; no bridge write exists.
	refresh()
	return true


## Panel-space camera dot for the current snapshot.
func camera_marker() -> Vector2:
	if _camera.is_empty():
		return Vector2.ZERO
	return _to_panel(Vector2(float(_camera.get("x", 0.0)), float(_camera.get("z", 0.0))))


## Panel-space view-cone triangle for the current snapshot.
func camera_cone() -> PackedVector2Array:
	if _camera.is_empty():
		return PackedVector2Array()
	var apex := camera_marker()
	var yaw := deg_to_rad(float(_camera.get("yaw_deg", 0.0)))
	var forward := Vector2(-sin(yaw), -cos(yaw)) * CAMERA_CONE_PX
	return PackedVector2Array([
		apex,
		apex + forward.rotated(deg_to_rad(CAMERA_CONE_DEG)),
		apex + forward.rotated(deg_to_rad(-CAMERA_CONE_DEG)),
	])


## Clamped zoom. Returns the applied factor.
func set_zoom(value: float) -> float:
	_zoom = clampf(value, MIN_ZOOM, MAX_ZOOM)
	_apply_view()
	_refresh_zoom_text()
	queue_redraw()
	return _zoom


## Wheel/trigger step: one positive step is `ZOOM_STEP` in, one negative out.
func zoom_by(steps: float) -> float:
	return set_zoom(_zoom * pow(ZOOM_STEP, steps))


## Pan by panel pixels (middle-drag and arrow keys). Returns the clamped offset.
func pan_by_pixels(delta: Vector2) -> Vector2:
	var map := _map_rect()
	if map.size.x <= 0.0 or map.size.y <= 0.0 or _view.size.x <= 0.0:
		return _pan
	_pan += Vector2(
		delta.x * _view.size.x / map.size.x,
		delta.y * _view.size.y / map.size.y
	)
	_apply_view()
	queue_redraw()
	return _pan


## Back to the fitted snapshot. Session-only; a closed panel rejects it.
func reset_view() -> bool:
	if not _open:
		return false
	_zoom = 1.0
	_pan = Vector2.ZERO
	_apply_view()
	_refresh_zoom_text()
	queue_redraw()
	return true


func is_default_view() -> bool:
	return is_equal_approx(_zoom, 1.0) and _pan.is_zero_approx()


## Wheel over the panel. Returns true when the panel consumed the event.
func handle_wheel(button: int) -> bool:
	if not _open:
		return false
	match button:
		MOUSE_BUTTON_WHEEL_UP:
			zoom_by(1.0)
			return true
		MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(-1.0)
			return true
	return false


## Home and the arrow keys, while the panel has focus.
func handle_key(keycode: int) -> bool:
	if not _open:
		return false
	match keycode:
		KEY_HOME:
			reset_view()
		KEY_LEFT:
			pan_by_pixels(Vector2(-PAN_STEP_PX, 0.0))
		KEY_RIGHT:
			pan_by_pixels(Vector2(PAN_STEP_PX, 0.0))
		KEY_UP:
			pan_by_pixels(Vector2(0.0, -PAN_STEP_PX))
		KEY_DOWN:
			pan_by_pixels(Vector2(0.0, PAN_STEP_PX))
		KEY_ENTER, KEY_KP_ENTER:
			recentre_at(_map_rect().get_center())
		KEY_L:
			# Local to the focused panel; plain L stays the world loan shortcut
			# when the minimap does not own focus.
			cycle_layer()
		_:
			return false
	return true


## Pad LT/RT zoom, routed by the world after its own modal gates. One step per
## press: holding the trigger does not keep stepping.
func handle_pad(event: InputEvent) -> bool:
	if not _open:
		return false
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if button.pressed and button.button_index == JOY_BUTTON_A:
			if _layer_button != null and _layer_button.has_focus():
				_layer_button.pressed.emit()
				return true
			if has_focus():
				return recentre_at(_map_rect().get_center())
		if button.pressed and button.button_index == JOY_BUTTON_X 				and (has_focus() or (_layer_button != null and _layer_button.has_focus())):
			# Local focused-panel cycle only; world actions keep X when the
			# panel is not focused.
			cycle_layer()
			return true
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis == JOY_AXIS_TRIGGER_RIGHT:
			return _pad_trigger(true, motion.axis_value)
		if motion.axis == JOY_AXIS_TRIGGER_LEFT:
			return _pad_trigger(false, motion.axis_value)
	return false


func _pad_trigger(right: bool, value: float) -> bool:
	var held := value >= TRIGGER_DEADZONE
	if right:
		if held and not _right_trigger_held:
			zoom_by(1.0)
		_right_trigger_held = held
	else:
		if held and not _left_trigger_held:
			zoom_by(-1.0)
		_left_trigger_held = held
	return true


func _on_layer_button_pressed() -> void:
	if _open:
		cycle_layer()


func _on_layer_button_gui_input(event: InputEvent) -> void:
	if not _open or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
	if code == KEY_L:
		cycle_layer()
		_layer_button.accept_event()


func _gui_input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = button.pressed
			if button.pressed:
				grab_focus()
			accept_event()
			return
		if button.pressed and handle_wheel(button.button_index):
			accept_event()
			return
		if button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			# Consume only a click on the open map square: it recentres the
			# camera, never places a building. Outside clicks still fall through.
			if recentre_at(button.position):
				accept_event()
		return
	if event is InputEventMouseMotion and _panning:
		var motion := event as InputEventMouseMotion
		pan_by_pixels(-motion.relative)
		accept_event()
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if not has_focus():
			return
		var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
		if handle_key(code):
			accept_event()


func _process(delta: float) -> void:
	if not _open:
		return
	_refresh_accum += delta
	if _refresh_accum < REFRESH_SECONDS:
		return
	_refresh_accum = 0.0
	refresh()


## Sample the base sources once and the active layer's sources once, then
## rebuild the cached draw lists. Read-only: the source dictionaries are read,
## never written, and no bridge mutator exists.
func refresh() -> Dictionary:
	_ensure_ui()
	_roads = []
	_placements = []
	_kind_counts = {KIND_HOME: 0, KIND_WORK: 0, KIND_CIVIC: 0}
	var min_point := Vector2(INF, INF)
	var max_point := Vector2(-INF, -INF)

	var roads_state: Dictionary = _call_source(_roads_source)
	var road_rows: Array = roads_state.get("roads", [])
	for i in mini(road_rows.size(), MAX_ROADS):
		var road = road_rows[i]
		if typeof(road) != TYPE_DICTIONARY:
			continue
		var start: PackedInt32Array = road.get("start", PackedInt32Array())
		var end: PackedInt32Array = road.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var a := Vector2(float(start[0]), float(start[1]))
		var b := Vector2(float(end[0]), float(end[1]))
		_roads.append({
			"a": a,
			"b": b,
			"w": maxf(2.0, float(road.get("width_m", 8))),
		})
		min_point = min_point.min(a).min(b)
		max_point = max_point.max(a).max(b)

	var placement_state: Dictionary = _call_source(_placements_source)
	var placement_rows: Array = placement_state.get("placements", [])
	for i in mini(placement_rows.size(), MAX_PLACEMENTS):
		var placement = placement_rows[i]
		if typeof(placement) != TYPE_DICTIONARY:
			continue
		var center = placement.get("center", PackedFloat32Array())
		if not _is_vec3(center):
			continue
		var point := Vector2(float(center[0]), float(center[2]))
		var extent := _placement_size(placement)
		var rotation := _placement_rotation_deg(placement)
		var kind := _placement_kind(placement)
		_kind_counts[kind] = int(_kind_counts.get(kind, 0)) + 1
		_placements.append({
			"center": point,
			"size": extent,
			"rotation": rotation,
			"kind": kind,
		})
		for corner in _world_corners(point, extent, rotation):
			min_point = min_point.min(corner)
			max_point = max_point.max(corner)

	_camera = _call_source(_camera_source)
	if not _camera.is_empty():
		var camera_point := Vector2(
			float(_camera.get("x", 0.0)), float(_camera.get("z", 0.0))
		)
		min_point = min_point.min(camera_point)
		max_point = max_point.max(camera_point)

	if not is_finite(min_point.x) or not is_finite(max_point.x):
		min_point = Vector2.ZERO
		max_point = Vector2.ZERO
	var span := max_point - min_point
	var side := maxf(maxf(span.x, span.y) * 1.1, MIN_SPAN_M)
	var center := (min_point + max_point) * 0.5
	_fit = Rect2(center - Vector2(side, side) * 0.5, Vector2(side, side))
	_apply_view()

	var roads_total := int(roads_state.get("count", road_rows.size()))
	var placements_total := int(placement_state.get("count", placement_rows.size()))
	var base_truncated := maxi(0, roads_total - _roads.size()) \
		+ maxi(0, placements_total - _placements.size())
	_refresh_layer(base_truncated)

	_refresh_text()
	_refresh_layer_button()
	queue_redraw()
	return marker_counts()


func _refresh_layer(base_truncated: int) -> void:
	_service_sites = []
	_service_homes = []
	_traffic_edges = []
	_zone_cells = []
	_district_policies = []
	_settlement_regions = []
	_transit_lines = []
	_transit_stops = []
	_transit_segments = []
	match _layer:
		LAYER_SERVICES:
			_refresh_services_layer()
		LAYER_TRAFFIC:
			_refresh_traffic_layer()
		LAYER_ZONES:
			_refresh_zones_layer()
		LAYER_DISTRICTS:
			_refresh_districts_layer()
		LAYER_TRANSIT:
			_refresh_transit_layer()
		_:
			_refresh_base_layer_state(base_truncated)


func _base_legend(truncated: int) -> String:
	var roads := _roads.size()
	var placements := _placements.size()
	if roads == 0 and placements == 0:
		return _tr("base.ui.minimap.empty")
	var text := _tr("base.ui.minimap.counts", {
		"roads": _format_int(roads),
		"placements": _format_int(placements),
	})
	if truncated > 0:
		text += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	return text


func _refresh_base_layer_state(truncated: int) -> void:
	var legend := _base_legend(truncated)
	_layer_state = {
		"layer": LAYER_BASE,
		"available": true,
		"empty": _roads.is_empty() and _placements.is_empty(),
		"reason": "",
		"truncated": truncated,
		"roads": _roads.size(),
		"placements": _placements.size(),
		"legend": legend,
	}


func _unavailable_layer_state(layer_name: String, reason_key: String) -> void:
	var reason := _tr(reason_key)
	var legend := _tr("base.ui.minimap.layer.unavailable", {
		"name": _layer_name(layer_name),
		"reason": reason,
	})
	_layer_state = {
		"layer": layer_name,
		"available": false,
		"empty": true,
		"reason": reason_key,
		"truncated": 0,
		"legend": legend,
	}


func _refresh_services_layer() -> void:
	var services: Dictionary = _call_source(_services_source)
	var utilities: Dictionary = _call_source(_utilities_source)
	var services_ok := _services_source.is_valid() and bool(services.get("ok", false))
	var utilities_ok := _utilities_source.is_valid() and bool(utilities.get("ok", false))
	if not services_ok and not utilities_ok:
		_unavailable_layer_state(LAYER_SERVICES, "base.ui.minimap.reason.service_data")
		return
	var services_open := services_ok and bool(services.get("open", false))
	var utilities_open := utilities_ok and bool(utilities.get("open", false))
	if not services_open and not utilities_open:
		_unavailable_layer_state(LAYER_SERVICES, "base.ui.minimap.reason.service_data")
		return

	var live: Array = []
	if utilities_open:
		for site in utilities.get("sites", []):
			if site is Dictionary and str(site.get("kind", "")) in ["water", "power"]:
				live.append(site)
	if services_open:
		for site in services.get("sites", []):
			if site is Dictionary:
				live.append(site)
	var operational: Array = []
	for site in live:
		if float(site.get("build_days_remaining", 0.0)) > 0.0:
			continue
		if not SITE_COLORS.has(str(site.get("kind", ""))):
			continue
		operational.append(site)
	var sites_total := operational.size()
	var sites_drawn := mini(sites_total, MAX_SERVICE_SITES)
	for i in sites_drawn:
		var site: Dictionary = operational[i]
		var kind := str(site.get("kind", ""))
		var color: Color = SITE_COLORS[kind]
		_service_sites.append({
			"center": Vector2(
				float(site.get("center_x", 0.0)), float(site.get("center_z", 0.0))
			),
			"radius": maxf(0.0, float(site.get("radius_m", 0.0))),
			"kind": kind,
			"color": color,
		})
	var by_kind := {}
	for service_site in _service_sites:
		var service_kind := str(service_site["kind"])
		if not by_kind.has(service_kind):
			by_kind[service_kind] = []
		by_kind[service_kind].append(service_site)
	var has_network := not by_kind.is_empty()
	var served := 0
	var unserved := 0
	var none := 0
	for placement in _placements:
		if str(placement.get("kind", "")) != KIND_HOME:
			continue
		var point: Vector2 = placement["center"]
		var home_state := "no_coverage"
		if has_network:
			var covered: bool = _covers_kind(by_kind, "water", point) \
				and _covers_kind(by_kind, "power", point) \
				and (_covers_kind(by_kind, "school", point) \
					or _covers_kind(by_kind, "clinic", point))
			home_state = "served" if covered else "unserved"
		match home_state:
			"served":
				served += 1
			"unserved":
				unserved += 1
			_:
				none += 1
		_service_homes.append({
			"center": point,
			"state": home_state,
			"color": HOME_STATE_COLORS[home_state],
		})
	var homes := _service_homes.size()
	var truncated := maxi(0, sites_total - sites_drawn)
	if sites_total == 0 and homes == 0:
		var reason := "base.ui.minimap.reason.no_sites"
		_unavailable_layer_state(LAYER_SERVICES, reason)
		_layer_state["sites"] = 0
		_layer_state["homes"] = 0
		_layer_state["served"] = 0
		_layer_state["unserved"] = 0
		_layer_state["none"] = 0
		return
	var legend := _tr("base.ui.minimap.layer_services", {
		"sites": _format_int(sites_total),
		"served": _format_int(served),
		"unserved": _format_int(unserved),
		"none": _format_int(none),
	})
	if truncated > 0:
		legend += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	_layer_state = {
		"layer": LAYER_SERVICES,
		"available": true,
		"empty": false,
		"reason": "",
		"truncated": truncated,
		"sites": sites_total,
		"sites_drawn": sites_drawn,
		"homes": homes,
		"served": served,
		"unserved": unserved,
		"none": none,
		"legend": legend,
	}


func _covers_kind(by_kind: Dictionary, kind: String, home: Vector2) -> bool:
	var sites: Array = by_kind.get(kind, [])
	for site in sites:
		var center: Vector2 = site["center"]
		var radius := float(site["radius"])
		var dx := center.x - home.x
		var dz := center.y - home.y
		if dx * dx + dz * dz <= radius * radius:
			return true
	return false


func _refresh_traffic_layer() -> void:
	if not _traffic_source.is_valid():
		_unavailable_layer_state(LAYER_TRAFFIC, "base.ui.minimap.reason.traffic_data")
		return
	var center := _fit.get_center()
	var radius := maxf(50.0, _fit.size.x * 0.75)
	var state = _traffic_source.call(center.x, center.y, radius)
	var payload: Dictionary = state if typeof(state) == TYPE_DICTIONARY else {}
	if not bool(payload.get("ok", false)):
		var code := str(payload.get("error_code", ""))
		var reason := "base.ui.minimap.reason.no_roads" if code == "no_roads" \
			else "base.ui.minimap.reason.traffic_data"
		_unavailable_layer_state(LAYER_TRAFFIC, reason)
		return
	var loaded: Array = []
	var overloaded := 0
	var peak := 0.0
	var edge_rows: Array = payload.get("road_edges", [])
	for edge in edge_rows:
		if not (edge is Dictionary):
			continue
		var from: PackedInt32Array = edge.get("from", PackedInt32Array())
		var to: PackedInt32Array = edge.get("to", PackedInt32Array())
		if from.size() != 2 or to.size() != 2:
			continue
		var capacity := float(edge.get("capacity", 0))
		if capacity <= 0.0:
			continue
		var load := float(edge.get("load", 0))
		if load <= 0.0:
			continue
		var ratio := load / capacity
		if ratio > 1.0:
			overloaded += 1
		peak = maxf(peak, ratio)
		loaded.append({
			"a": Vector2(float(from[0]), float(from[1])),
			"b": Vector2(float(to[0]), float(to[1])),
			"ratio": ratio,
			"color": _traffic_color(ratio),
		})
	var loaded_total := loaded.size()
	if loaded_total == 0:
		var flows := int(payload.get("flows", 0))
		var routed := int(payload.get("routed_flows", 0))
		var reason := "base.ui.minimap.reason.no_commutes"
		if flows > 0 and routed <= 0:
			reason = "base.ui.minimap.reason.no_routed"
		elif flows > 0 and routed > 0:
			reason = "base.ui.minimap.reason.no_loaded_edges"
		_unavailable_layer_state(LAYER_TRAFFIC, reason)
		_layer_state["edges"] = 0
		_layer_state["loaded"] = 0
		_layer_state["overloaded"] = 0
		_layer_state["peak"] = 0.0
		_layer_state["peak_text"] = NOT_AVAILABLE
		return
	var drawn := mini(loaded_total, MAX_TRAFFIC_EDGES)
	_traffic_edges = loaded.slice(0, drawn)
	var truncated := maxi(0, loaded_total - drawn)
	var peak_text := _format_float(peak * 100.0, 1) + "%"
	var legend := _tr("base.ui.minimap.layer_traffic", {
		"edges": _format_int(loaded_total),
		"over": _format_int(overloaded),
		"peak": peak_text,
	})
	if truncated > 0:
		legend += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	_layer_state = {
		"layer": LAYER_TRAFFIC,
		"available": true,
		"empty": false,
		"reason": "",
		"truncated": truncated,
		"edges": drawn,
		"loaded": loaded_total,
		"overloaded": overloaded,
		"peak": peak,
		"peak_text": peak_text,
		"legend": legend,
	}


func _refresh_zones_layer() -> void:
	var payload: Dictionary = _call_source(_zones_source)
	if not _zones_source.is_valid() or not bool(payload.get("ok", false)):
		_unavailable_layer_state(LAYER_ZONES, "base.ui.minimap.reason.zone_data")
		return
	var cell_m := float(payload.get("cell_m", 4.0))
	if cell_m <= 0.0:
		cell_m = 4.0
	var half := cell_m * 0.5
	var cells: Array = payload.get("cells", [])
	var tally := {"residential": 0, "commercial": 0, "industrial": 0, "park": 0}
	for i in mini(cells.size(), MAX_ZONE_CELLS):
		var cell = cells[i]
		if not (cell is Dictionary):
			continue
		var kind := str(cell.get("kind", cell.get("name", "")))
		if not ZONE_COLORS.has(kind):
			continue
		var x := float(int(cell.get("x", 0))) * cell_m + half
		var z := float(int(cell.get("z", 0))) * cell_m + half
		_zone_cells.append({
			"center": Vector2(x, z),
			"size": cell_m,
			"kind": kind,
			"color": ZONE_COLORS[kind],
		})
		tally[kind] = int(tally.get(kind, 0)) + 1
	var raw_total := int(payload.get("count", cells.size()))
	var truncated := maxi(0, raw_total - _zone_cells.size())
	if _zone_cells.is_empty():
		_unavailable_layer_state(LAYER_ZONES, "base.ui.minimap.reason.no_zones")
		_layer_state["cells"] = 0
		_layer_state["counts"] = tally
		return
	var counts := tally
	var source_counts = payload.get("counts", {})
	if source_counts is Dictionary:
		var source_total := 0
		for kind in ZONE_ORDER:
			source_total += int(source_counts.get(kind, 0))
		if source_total > 0:
			counts = {}
			for kind in ZONE_ORDER:
				counts[kind] = int(source_counts.get(kind, 0))
	var legend := _tr("base.ui.minimap.layer_zones", {
		"res": _format_int(int(counts.get("residential", 0))),
		"com": _format_int(int(counts.get("commercial", 0))),
		"ind": _format_int(int(counts.get("industrial", 0))),
		"park": _format_int(int(counts.get("park", 0))),
	})
	if truncated > 0:
		legend += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	_layer_state = {
		"layer": LAYER_ZONES,
		"available": true,
		"empty": false,
		"reason": "",
		"truncated": truncated,
		"cells": _zone_cells.size(),
		"counts": counts,
		"legend": legend,
	}


func _refresh_districts_layer() -> void:
	_district_policies = []
	_settlement_regions = []
	if not _districts_source.is_valid():
		_districts_unavailable("base.ui.minimap.reason.district_data")
		return
	var raw = _districts_source.call()
	var payload: Dictionary = raw if typeof(raw) == TYPE_DICTIONARY else {}
	if not bool(payload.get("ok", false)):
		_districts_unavailable("base.ui.minimap.reason.district_data")
		return
	var raw_policies = payload.get("policies", [])
	var raw_settlements = payload.get("settlements", [])
	var policy_rows: Array = raw_policies if raw_policies is Array else []
	var settlement_rows: Array = raw_settlements if raw_settlements is Array else []
	var districts_total := maxi(
		int(payload.get("districts_count", policy_rows.size())), policy_rows.size()
	)
	var settlements_total := maxi(
		int(payload.get("settlements_count", settlement_rows.size())), settlement_rows.size()
	)
	districts_total = maxi(0, districts_total)
	settlements_total = maxi(0, settlements_total)
	for i in mini(policy_rows.size(), MAX_DISTRICT_POLICIES):
		var record = policy_rows[i]
		if typeof(record) != TYPE_DICTIONARY:
			continue
		var point := _parse_xz(record.get("center", null))
		if not is_finite(point.x) or not is_finite(point.y):
			continue
		var raw_radius = record.get("radius_m", 0)
		if typeof(raw_radius) != TYPE_INT and typeof(raw_radius) != TYPE_FLOAT:
			continue
		var radius := float(raw_radius)
		if not is_finite(radius) or radius <= 0.0:
			continue
		_district_policies.append({
			"id": int(record.get("id", 0)),
			"name": str(record.get("name", "")),
			"center": point,
			"radius": radius,
			"color": Color(0.0, 0.0, 0.0, 0.0),
			"outline": Color(0.0, 0.0, 0.0, 0.0),
		})
	for i in mini(settlement_rows.size(), MAX_SETTLEMENTS):
		var settlement_record = settlement_rows[i]
		if typeof(settlement_record) != TYPE_DICTIONARY:
			continue
		var settlement_point := _parse_xz(settlement_record.get("center", null))
		if not is_finite(settlement_point.x) or not is_finite(settlement_point.y):
			continue
		var settlement_radius_raw = settlement_record.get("radius_m", 0)
		if typeof(settlement_radius_raw) != TYPE_INT \
				and typeof(settlement_radius_raw) != TYPE_FLOAT:
			continue
		var settlement_radius := float(settlement_radius_raw)
		if not is_finite(settlement_radius) or settlement_radius <= 0.0:
			continue
		_settlement_regions.append({
			"id": int(settlement_record.get("id", 0)),
			"name": str(settlement_record.get("name", "")),
			"center": settlement_point,
			"radius": settlement_radius,
			"color": SETTLEMENT_FILL,
			"outline": SETTLEMENT_OUTLINE,
		})
	_district_policies.sort_custom(_region_before)
	_settlement_regions.sort_custom(_region_before)
	for i in _district_policies.size():
		var policy: Dictionary = _district_policies[i]
		policy["color"] = DISTRICT_FILLS[i % DISTRICT_FILLS.size()]
		policy["outline"] = DISTRICT_OUTLINES[i % DISTRICT_OUTLINES.size()]
	if _district_policies.is_empty() and _settlement_regions.is_empty():
		_unavailable_layer_state(LAYER_DISTRICTS, "base.ui.minimap.reason.no_districts")
		_layer_state["districts"] = 0
		_layer_state["districts_drawn"] = 0
		_layer_state["settlements"] = 0
		_layer_state["settlements_drawn"] = 0
		_layer_state["segments"] = 0
		return
	var truncated := maxi(0, districts_total - _district_policies.size()) 		+ maxi(0, settlements_total - _settlement_regions.size())
	var segments := (_district_policies.size() + _settlement_regions.size()) * DISTRICT_SEGMENTS
	var legend := _tr("base.ui.minimap.layer_districts", {
		"districts": _format_int(districts_total),
		"settlements": _format_int(settlements_total),
	})
	if truncated > 0:
		legend += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	_layer_state = {
		"layer": LAYER_DISTRICTS,
		"available": true,
		"empty": false,
		"reason": "",
		"truncated": truncated,
		"districts": districts_total,
		"districts_drawn": _district_policies.size(),
		"settlements": settlements_total,
		"settlements_drawn": _settlement_regions.size(),
		"segments": segments,
		"legend": legend,
	}


func _districts_unavailable(reason_key: String) -> void:
	_unavailable_layer_state(LAYER_DISTRICTS, reason_key)
	_layer_state["districts"] = 0
	_layer_state["districts_drawn"] = 0
	_layer_state["settlements"] = 0
	_layer_state["settlements_drawn"] = 0
	_layer_state["segments"] = 0


## Deterministic per-line colour shared with `bus_lines.gd`: ids 1..N cycle the
## fixed line palette (`max(id, 1)` mirrors the overlay's line_color).
func transit_line_color(line_id: int) -> Color:
	var palette: Array = BusLines.LINE_PALETTE
	if palette.is_empty():
		return Color.WHITE
	return palette[(maxi(line_id, 1) - 1) % palette.size()]


func _refresh_transit_layer() -> void:
	_transit_lines = []
	_transit_stops = []
	_transit_segments = []
	if not _transit_source.is_valid():
		_transit_unavailable("base.ui.minimap.reason.transit_data")
		return
	var raw_state = _transit_source.call()
	var payload: Dictionary = raw_state if typeof(raw_state) == TYPE_DICTIONARY else {}
	if not bool(payload.get("ok", false)):
		_transit_unavailable("base.ui.minimap.reason.transit_data")
		return
	var raw_lines_value = payload.get("lines", [])
	var raw_lines: Array = raw_lines_value if raw_lines_value is Array else []
	var sorted_rows: Array = []
	for raw_line in raw_lines:
		if raw_line is Dictionary:
			sorted_rows.append(raw_line)
	sorted_rows.sort_custom(func(a, b) -> bool:
		var a_id := int(a.get("id", -1))
		var b_id := int(b.get("id", -1))
		if a_id != b_id:
			return a_id < b_id
		return str(a.get("checksum", "")) < str(b.get("checksum", "")))
	var lines_total := maxi(
		int(payload.get("count", sorted_rows.size())), sorted_rows.size()
	)
	lines_total = maxi(0, lines_total)
	var stops_total := 0
	var segments_total := 0
	for row in sorted_rows:
		var line_id := int(row.get("id", -1))
		if line_id < 0:
			continue
		var cells := _parse_transit_stops(row.get("stops", PackedInt32Array()))
		stops_total += cells.size()
		segments_total += maxi(0, cells.size() - 1)
		if cells.size() < 2:
			continue
		if _transit_lines.size() >= MAX_TRANSIT_LINES:
			continue
		var available_stop_slots := maxi(0, MAX_TRANSIT_STOPS - _transit_stops.size())
		var take := mini(cells.size(), available_stop_slots)
		if take < 2:
			continue
		var color := transit_line_color(line_id)
		var line_stop_centers: Array = []
		for index in take:
			var center: Vector2 = cells[index]
			_transit_stops.append({
				"line_id": line_id,
				"index": index + 1,
				"center": center,
				"color": color,
			})
			line_stop_centers.append(center)
		for index in range(1, line_stop_centers.size()):
			if _transit_segments.size() >= MAX_TRANSIT_SEGMENTS:
				break
			var from_center: Vector2 = line_stop_centers[index - 1]
			var to_center: Vector2 = line_stop_centers[index]
			_transit_segments.append({
				"line_id": line_id,
				"from_index": index,
				"to_index": index + 1,
				"a": from_center,
				"b": to_center,
				"color": color,
			})
		_transit_lines.append({
			"id": line_id,
			"color": color,
			"stops": line_stop_centers,
			"capacity": int(row.get("capacity", 0)),
			"headway_s": int(row.get("headway_s", 0)),
			"fare": float(row.get("fare", 0.0)),
			"checksum": str(row.get("checksum", "")),
		})
	if _transit_lines.is_empty():
		_transit_unavailable("base.ui.minimap.reason.no_transit")
		return
	var riders := maxi(0, int(payload.get("riders", 0)))
	var truncated := maxi(0, lines_total - _transit_lines.size()) \
		+ maxi(0, stops_total - _transit_stops.size()) \
		+ maxi(0, segments_total - _transit_segments.size())
	var legend := _tr("base.ui.minimap.layer_transit", {
		"lines": _format_int(lines_total),
		"stops": _format_int(stops_total),
		"riders": _format_int(riders),
	})
	if truncated > 0:
		legend += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	_layer_state = {
		"layer": LAYER_TRANSIT,
		"available": true,
		"empty": false,
		"reason": "",
		"truncated": truncated,
		"lines": lines_total,
		"lines_drawn": _transit_lines.size(),
		"stops": stops_total,
		"stops_drawn": _transit_stops.size(),
		"segments": segments_total,
		"segments_drawn": _transit_segments.size(),
		"riders": riders,
		"legend": legend,
	}


func _transit_unavailable(reason_key: String) -> void:
	_unavailable_layer_state(LAYER_TRANSIT, reason_key)
	_layer_state["lines"] = 0
	_layer_state["lines_drawn"] = 0
	_layer_state["stops"] = 0
	_layer_state["stops_drawn"] = 0
	_layer_state["segments"] = 0
	_layer_state["segments_drawn"] = 0
	_layer_state["riders"] = 0


## Flat `[x, z, ...]` stop pairs in world metres (the bridge's road-cell coords).
func _parse_transit_stops(raw) -> Array[Vector2]:
	var cells: Array[Vector2] = []
	if not (raw is PackedInt32Array or raw is PackedFloat32Array
			or raw is PackedFloat64Array or raw is Array):
		return cells
	var pair_count := int(raw.size() / 2)
	for index in pair_count:
		var x := float(raw[index * 2])
		var z := float(raw[index * 2 + 1])
		if not is_finite(x) or not is_finite(z):
			continue
		cells.append(Vector2(x, z))
	return cells


func _parse_xz(value) -> Vector2:
	if value is PackedFloat32Array or value is PackedInt32Array 			or value is PackedFloat64Array or value is Array:
		if value.size() < 2:
			return Vector2(INF, INF)
		var x := float(value[0])
		var z := float(value[1])
		if is_finite(x) and is_finite(z):
			return Vector2(x, z)
	return Vector2(INF, INF)


func _region_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a.get("id", 0)) != int(b.get("id", 0)):
		return int(a.get("id", 0)) < int(b.get("id", 0))
	return str(a.get("name", "")) < str(b.get("name", ""))


## Recompute `_view` from the fitted rect, the zoom, and a clamped pan. The
## visible square never leaves the fitted city rect: at 1x and below there is
## no room to pan, so the view stays centred.
func _apply_view() -> void:
	if _fit.size.x <= 0.0:
		_view = _fit
		return
	var side := maxf(_fit.size.x / _zoom, 1.0)
	var limit := maxf(0.0, (_fit.size.x - side) * 0.5)
	_pan = Vector2(clampf(_pan.x, -limit, limit), clampf(_pan.y, -limit, limit))
	var center := _fit.get_center() + _pan
	var half := side * 0.5
	_view = Rect2(center - Vector2(half, half), Vector2(side, side))


func _call_source(source: Callable) -> Dictionary:
	if not source.is_valid():
		return {}
	var value = source.call()
	if typeof(value) != TYPE_DICTIONARY:
		return {}
	return value


func _placement_kind(placement: Dictionary) -> String:
	if int(placement.get("resident_capacity", 0)) > 0:
		return KIND_HOME
	if int(placement.get("job_slots", 0)) > 0:
		return KIND_WORK
	return KIND_CIVIC


func _apply_text() -> void:
	if _title == null:
		return
	_title.text = title_text()
	_title.accessibility_name = _tr("base.ui.minimap.title")
	_zoom_label.accessibility_name = _tr("base.ui.minimap.zoom", {"zoom": _format_float(_zoom, 1)})
	_hint_label.text = _tr("base.ui.minimap.hint")
	_hint_label.accessibility_name = _tr("base.ui.minimap.hint")
	_hint_label.accessibility_description = _bounded(_tr("base.ui.minimap.hint"))
	if _live_label != null:
		_live_label.accessibility_name = _bounded(_tr("base.ui.minimap.live_a11y"))
	accessibility_name = _tr("base.ui.minimap.title")
	accessibility_description = _bounded(
		_tr("base.ui.minimap.a11y") + " " + _tr("base.ui.minimap.view_a11y")
	)
	_refresh_zoom_text()
	_refresh_layer_button()
	_refresh_text()


func _refresh_text() -> void:
	if _counts_label == null:
		return
	var text := _format_layer_legend()
	if not _layer_state.is_empty():
		_layer_state["legend"] = text
	_counts_label.text = text
	_counts_label.accessibility_name = _bounded(text)
	var description := text
	if _layer == LAYER_TRANSIT \
			or str(_layer_state.get("layer", "")) == LAYER_TRANSIT:
		description = _tr("base.ui.minimap.transit_a11y")
	_counts_label.accessibility_description = _bounded(description)


## Render the active layer's compact legend from its parsed state in the
## current locale. Pure: no bridge reads, so locale switches refresh copy
## without touching any source.
func _format_layer_legend() -> String:
	if _layer_state.is_empty():
		return _base_legend(0)
	var layer_name := str(_layer_state.get("layer", LAYER_BASE))
	if layer_name == LAYER_BASE:
		return _base_legend(int(_layer_state.get("truncated", 0)))
	if not bool(_layer_state.get("available", false)):
		return _tr("base.ui.minimap.layer.unavailable", {
			"name": _layer_name(layer_name),
			"reason": _tr(str(_layer_state.get("reason", "base.ui.minimap.reason.no_data"))),
		})
	var truncated := int(_layer_state.get("truncated", 0))
	var text := ""
	match layer_name:
		LAYER_SERVICES:
			text = _tr("base.ui.minimap.layer_services", {
				"sites": _format_int(int(_layer_state.get("sites", 0))),
				"served": _format_int(int(_layer_state.get("served", 0))),
				"unserved": _format_int(int(_layer_state.get("unserved", 0))),
				"none": _format_int(int(_layer_state.get("none", 0))),
			})
		LAYER_TRAFFIC:
			text = _tr("base.ui.minimap.layer_traffic", {
				"edges": _format_int(int(_layer_state.get("loaded", 0))),
				"over": _format_int(int(_layer_state.get("overloaded", 0))),
				"peak": str(_layer_state.get("peak_text", NOT_AVAILABLE)),
			})
		LAYER_ZONES:
			var counts: Dictionary = _layer_state.get("counts", {})
			text = _tr("base.ui.minimap.layer_zones", {
				"res": _format_int(int(counts.get("residential", 0))),
				"com": _format_int(int(counts.get("commercial", 0))),
				"ind": _format_int(int(counts.get("industrial", 0))),
				"park": _format_int(int(counts.get("park", 0))),
			})
		LAYER_DISTRICTS:
			text = _tr("base.ui.minimap.layer_districts", {
				"districts": _format_int(int(_layer_state.get("districts", 0))),
				"settlements": _format_int(int(_layer_state.get("settlements", 0))),
			})
		LAYER_TRANSIT:
			text = _tr("base.ui.minimap.layer_transit", {
				"lines": _format_int(int(_layer_state.get("lines", 0))),
				"stops": _format_int(int(_layer_state.get("stops", 0))),
				"riders": _format_int(int(_layer_state.get("riders", 0))),
			})
	if truncated > 0:
		text += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	return text


func _refresh_layer_button() -> void:
	if _layer_button == null:
		return
	var name_text := _layer_name(_layer)
	_layer_button.text = _tr("base.ui.minimap.layer_button", {"name": name_text})
	_layer_button.accessibility_name = _bounded(
		_tr("base.ui.minimap.layer_button_a11y", {"name": name_text})
	)
	_layer_button.accessibility_description = _bounded(_tr("base.ui.minimap.layer_button_a11y", {"name": name_text}))


func _layer_name(layer_name: String) -> String:
	return _tr("base.ui.minimap.layer.%s" % layer_name)


func _announce_layer() -> void:
	if _live_label == null:
		return
	var text := _tr("base.ui.minimap.layer_announce", {"legend": layer_legend_text()})
	var clipped := _bounded_live(text)
	_live_label.text = clipped
	_live_label.accessibility_name = _bounded(_tr("base.ui.minimap.live_a11y"))
	_live_label.accessibility_description = clipped


func _refresh_zoom_text() -> void:
	if _zoom_label == null:
		return
	var text := _tr("base.ui.minimap.zoom", {"zoom": _format_float(_zoom, 1)})
	_zoom_label.text = text
	_zoom_label.accessibility_name = text
	_zoom_label.tooltip_text = _tr("base.ui.minimap.view_a11y")


func _format_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _format_float(value: float, decimals: int) -> String:
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return String.num(value, decimals)


func _tr(key: String, params := {}) -> String:
	if _i18n != null:
		return _i18n.t(key, params)
	return key


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func _bounded_live(text: String) -> String:
	return _bounded(text)


func _map_rect() -> Rect2:
	var width := maxf(4.0, size.x - PADDING * 2.0)
	var height := maxf(4.0, size.y - TITLE_H - LAYER_H - FOOTER_H - HINT_H - 12.0)
	return Rect2(Vector2(PADDING, TITLE_H + LAYER_H + 6.0), Vector2(width, height))


func _px_per_m() -> float:
	if _view.size.x <= 0.0:
		return 0.0
	return _map_rect().size.x / _view.size.x


func _to_panel(point: Vector2) -> Vector2:
	var map := _map_rect()
	if _view.size.x <= 0.0:
		return map.get_center()
	var t := (point - _view.position) / _view.size
	return map.position + Vector2(t.x * map.size.x, t.y * map.size.y)


func _draw() -> void:
	if not _open:
		return
	var outer := Rect2(Vector2.ZERO, size)
	draw_rect(outer, PANEL_BG, true)
	var map := _map_rect()
	draw_rect(map, MAP_BG, true)

	var scale := _px_per_m()
	match _layer:
		LAYER_SERVICES:
			_draw_services(map, scale)
		LAYER_TRAFFIC:
			_draw_traffic(map, scale)
		LAYER_ZONES:
			_draw_zones(map, scale)
		LAYER_DISTRICTS:
			_draw_districts(map, scale)
		LAYER_TRANSIT:
			_draw_transit(map, scale)
		_:
			_draw_base(map, scale)

	if not _camera.is_empty():
		var marker := camera_marker()
		# A zoomed/off-centre view can push the camera out of the window; the
		# marker and cone are drawn only while the target is inside the map.
		if map.has_point(marker):
			draw_colored_polygon(camera_cone(), CONE_COLOR)
			draw_circle(marker, MARKER_RADIUS, CAMERA_COLOR)

	draw_rect(outer, BORDER, false, 2.0)
	if has_focus():
		draw_rect(outer, FOCUS_COLOR, false, 1.0)


func _draw_base(map: Rect2, scale: float) -> void:
	for road in _roads:
		var segment := _clip_segment(_to_panel(road["a"]), _to_panel(road["b"]), map)
		if segment.size() != 2:
			continue
		draw_line(
			segment[0], segment[1], ROAD_COLOR,
			clampf(float(road["w"]) * scale, 2.0, 10.0)
		)
	for placement in _placements:
		_draw_placement(placement, map, scale, 1.0)


func _draw_placement(placement: Dictionary, map: Rect2, scale: float, alpha: float) -> void:
	var polygon := _placement_panel_polygon(placement)
	if polygon.size() < 3 or _polygon_area(polygon) <= 0.0:
		return
	var color := _kind_color(str(placement["kind"]))
	color.a *= alpha
	draw_colored_polygon(polygon, color)


func _draw_roads_context(map: Rect2, scale: float, color: Color = ROAD_CONTEXT_COLOR) -> void:
	for road in _roads:
		var segment := _clip_segment(_to_panel(road["a"]), _to_panel(road["b"]), map)
		if segment.size() != 2:
			continue
		draw_line(
			segment[0], segment[1], color,
			clampf(float(road["w"]) * scale, 2.0, 10.0)
		)


func _draw_services(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale)
	for placement in _placements:
		_draw_placement(placement, map, scale, 0.28)
	for site in _service_sites:
		var color: Color = site["color"]
		_draw_clipped_circle(
			_to_panel(site["center"]),
			maxf(2.0, float(site["radius"]) * scale),
			Color(color.r, color.g, color.b, 0.22),
			Color(color.r, color.g, color.b, 0.85),
			map
		)
	for home in _service_homes:
		var center := _to_panel(home["center"])
		var box := Rect2(
			center - Vector2(HOME_MARKER_PX, HOME_MARKER_PX),
			Vector2(HOME_MARKER_PX * 2.0, HOME_MARKER_PX * 2.0)
		)
		var visible := box.intersection(map)
		if visible.size.x <= 0.0 or visible.size.y <= 0.0:
			continue
		draw_rect(visible, home["color"], true)


func _draw_traffic(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale)
	for edge in _traffic_edges:
		var segment := _clip_segment(_to_panel(edge["a"]), _to_panel(edge["b"]), map)
		if segment.size() != 2:
			continue
		draw_line(
			segment[0], segment[1], edge["color"],
			clampf(8.0 * scale, 3.0, 10.0)
		)


func _draw_zones(map: Rect2, scale: float) -> void:
	for cell in _zone_cells:
		var center := _to_panel(cell["center"])
		var extent := maxf(1.5, float(cell["size"]) * scale)
		var box := Rect2(center - Vector2(extent, extent) * 0.5, Vector2(extent, extent))
		var visible := box.intersection(map)
		if visible.size.x <= 0.0 or visible.size.y <= 0.0:
			continue
		draw_rect(visible, cell["color"], true)
	_draw_roads_context(map, scale, Color(0.78, 0.78, 0.72, 0.85))


func _draw_districts(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale, Color(0.55, 0.60, 0.66, 0.38))
	for settlement in _settlement_regions:
		_draw_district_region(
			settlement, map, scale, SETTLEMENT_OUTLINE_WIDTH
		)
	for policy in _district_policies:
		_draw_district_region(policy, map, scale, DISTRICT_OUTLINE_WIDTH)


func _draw_transit(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale, Color(0.55, 0.60, 0.66, 0.38))
	for segment in _transit_segments:
		var clipped := _clip_segment(
			_to_panel(segment["a"]), _to_panel(segment["b"]), map
		)
		if clipped.size() != 2:
			continue
		draw_line(
			clipped[0], clipped[1], TRANSIT_CASING_COLOR,
			TRANSIT_RIBBON_CASING_PX, true
		)
		draw_line(
			clipped[0], clipped[1], segment["color"],
			TRANSIT_RIBBON_WIDTH_PX, true
		)
	for stop in _transit_stops:
		var center := _to_panel(stop["center"])
		_draw_clipped_circle(
			center,
			TRANSIT_STOP_RADIUS_PX + TRANSIT_STOP_HALO_PX,
			TRANSIT_STOP_HALO_COLOR,
			TRANSIT_STOP_HALO_COLOR,
			map
		)
		_draw_clipped_circle(
			center,
			TRANSIT_STOP_RADIUS_PX,
			stop["color"],
			TRANSIT_STOP_OUTLINE_COLOR,
			map
		)


func _draw_district_region(
	region: Dictionary, map: Rect2, scale: float, outline_width: float
) -> void:
	var center := _to_panel(region["center"])
	var radius_px := maxf(2.0, float(region["radius"]) * scale)
	var clipped := _clip_polygon(
		_circle_points(center, radius_px, DISTRICT_SEGMENTS), map
	)
	if clipped.size() < 3:
		return
	draw_colored_polygon(clipped, region["color"])
	var loop := clipped.duplicate()
	loop.append(clipped[0])
	if loop.size() >= 2:
		draw_polyline(loop, region["outline"], outline_width, true)


func _traffic_color(ratio: float) -> Color:
	if ratio > 1.0:
		return TRAFFIC_OVER_COLOR
	var value := clampf(ratio, 0.0, 1.0)
	var last := TRAFFIC_STOPS.size() - 1
	var scaled := value * float(last)
	var index := clampi(floori(scaled), 0, last - 1)
	return TRAFFIC_STOPS[index].lerp(
		TRAFFIC_STOPS[index + 1], scaled - float(index)
	)


func _circle_points(center: Vector2, radius: float, segments: int = 28) -> PackedVector2Array:
	var points := PackedVector2Array()
	for index in segments:
		var angle := TAU * float(index) / float(segments)
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return points


func _draw_clipped_circle(
	center: Vector2, radius: float, fill: Color, outline: Color, map: Rect2
) -> void:
	var clipped := _clip_polygon(_circle_points(center, radius), map)
	if clipped.size() < 3:
		return
	draw_colored_polygon(clipped, fill)
	var loop := clipped.duplicate()
	loop.append(clipped[0])
	if loop.size() >= 2:
		draw_polyline(loop, outline, 1.25, true)


## Sutherland-Hodgman clip of a convex polygon against the map rect, so site
## circles can never spill over the title, footer, or layer row.
func _clip_polygon(points: PackedVector2Array, rect: Rect2) -> PackedVector2Array:
	var output := points
	for edge in 4:
		if output.is_empty():
			return PackedVector2Array()
		var input := output
		output = PackedVector2Array()
		var previous := input[input.size() - 1]
		var previous_inside := _polygon_inside(previous, edge, rect)
		for current in input:
			var current_inside := _polygon_inside(current, edge, rect)
			if current_inside:
				if not previous_inside:
					output.append(_polygon_intersection(previous, current, edge, rect))
				output.append(current)
			elif previous_inside:
				output.append(_polygon_intersection(previous, current, edge, rect))
			previous = current
			previous_inside = current_inside
	return output


func _polygon_inside(point: Vector2, edge: int, rect: Rect2) -> bool:
	match edge:
		0:
			return point.x >= rect.position.x
		1:
			return point.x <= rect.end.x
		2:
			return point.y >= rect.position.y
		_:
			return point.y <= rect.end.y


func _polygon_intersection(a: Vector2, b: Vector2, edge: int, rect: Rect2) -> Vector2:
	var dx := b.x - a.x
	var dz := b.y - a.y
	match edge:
		0:
			if is_zero_approx(dx):
				return a
			return Vector2(rect.position.x, a.y + dz * (rect.position.x - a.x) / dx)
		1:
			if is_zero_approx(dx):
				return a
			return Vector2(rect.end.x, a.y + dz * (rect.end.x - a.x) / dx)
		2:
			if is_zero_approx(dz):
				return a
			return Vector2(a.x + dx * (rect.position.y - a.y) / dz, rect.position.y)
		_:
			if is_zero_approx(dz):
				return a
			return Vector2(a.x + dx * (rect.end.y - a.y) / dz, rect.end.y)


## Liang-Barsky segment clip against the map rect, so a zoomed view never draws
## roads over the title or the footer.
func _clip_segment(a: Vector2, b: Vector2, rect: Rect2) -> PackedVector2Array:
	var t0 := 0.0
	var t1 := 1.0
	var d := b - a
	var edges := [
		[-d.x, a.x - rect.position.x],
		[d.x, rect.end.x - a.x],
		[-d.y, a.y - rect.position.y],
		[d.y, rect.end.y - a.y],
	]
	for edge in edges:
		var p: float = float(edge[0])
		var q: float = float(edge[1])
		if is_zero_approx(p):
			if q < 0.0:
				return PackedVector2Array()
			continue
		var r := q / p
		if p < 0.0:
			t0 = maxf(t0, r)
		else:
			t1 = minf(t1, r)
		if t0 > t1:
			return PackedVector2Array()
	return PackedVector2Array([a + d * t0, a + d * t1])


func _is_vec3(value) -> bool:
	if value is PackedFloat32Array:
		return value.size() >= 3
	if value is PackedFloat64Array:
		return value.size() >= 3
	if value is Array:
		return value.size() >= 3
	return false


## Local width/depth of the placement footprint. The bridge supplies `bounds`
## (unrotated) beside the already-rotated `footprint`; prefer `bounds` so the
## minimap does not rotate a swapped footprint twice. Fixtures with only
## `footprint` use it as the local size. Degenerate/negative edges clamp to
## 2 m exactly as before.
func _placement_size(placement: Dictionary) -> Vector2:
	var bounds = placement.get("bounds", null)
	if _is_vec3(bounds):
		var bx := float(bounds[0])
		var bz := float(bounds[2])
		if is_finite(bx) and is_finite(bz):
			return Vector2(maxf(2.0, bx), maxf(2.0, bz))
	var footprint = placement.get("footprint", PackedFloat32Array())
	if (footprint is PackedFloat32Array or footprint is PackedFloat64Array
			or footprint is Array) and footprint.size() == 2:
		var fx := float(footprint[0])
		var fz := float(footprint[1])
		if is_finite(fx) and is_finite(fz):
			return Vector2(maxf(2.0, fx), maxf(2.0, fz))
	return Vector2(4.0, 4.0)


## Deterministic rotation normalization in degrees: finite values wrap into
## [0, 360), so 450 -> 90 and -90 -> 270. Non-finite or non-numeric input falls
## back to 0 (axis-aligned) without raising.
func _placement_rotation_deg(placement: Dictionary) -> float:
	var raw = placement.get("rotation_deg", 0.0)
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return 0.0
	var deg := float(raw)
	if not is_finite(deg):
		return 0.0
	var normalized := fposmod(deg, 360.0)
	if not is_finite(normalized):
		return 0.0
	return normalized


func _world_corners(center: Vector2, size: Vector2, rotation_deg: float) -> PackedVector2Array:
	var half := size * 0.5
	var rot := deg_to_rad(rotation_deg)
	return PackedVector2Array([
		center + Vector2(-half.x, -half.y).rotated(rot),
		center + Vector2(half.x, -half.y).rotated(rot),
		center + Vector2(half.x, half.y).rotated(rot),
		center + Vector2(-half.x, half.y).rotated(rot),
	])


func _placement_panel_polygon(placement: Dictionary) -> PackedVector2Array:
	var map := _map_rect()
	var world_size: Vector2 = placement["size"]
	# Rotate the footprint corners in world XZ, then project every corner
	# through the same world-to-panel transform as roads and the camera. Keep
	# the old 2-pixel minimum edge before projecting so sub-pixel footprints
	# remain visible and degenerate input cannot collapse the quad.
	if _view.size.x > 0.0 and _view.size.y > 0.0:
		var sx := map.size.x / _view.size.x
		var sy := map.size.y / _view.size.y
		if sx > 0.0:
			world_size.x = maxf(world_size.x, 2.0 / sx)
		if sy > 0.0:
			world_size.y = maxf(world_size.y, 2.0 / sy)
	var corners := _world_corners(placement["center"], world_size, float(placement["rotation"]))
	var polygon := PackedVector2Array()
	for corner in corners:
		polygon.append(_to_panel(corner))
	return _clip_polygon_to_rect(polygon, map)


## Sutherland-Hodgman polygon clip against the map rect, so a zoomed/pan view
## never draws a footprint over the title, footer, or outside the map square.
func _clip_polygon_to_rect(polygon: PackedVector2Array, rect: Rect2) -> PackedVector2Array:
	var output := polygon
	for edge in 4:
		if output.is_empty():
			return output
		var input := output
		output = PackedVector2Array()
		var prev := input[input.size() - 1]
		var prev_inside := _point_inside_edge(prev, edge, rect)
		for i in input.size():
			var cur := input[i]
			var cur_inside := _point_inside_edge(cur, edge, rect)
			if cur_inside:
				if not prev_inside:
					output.append(_edge_intersection(prev, cur, edge, rect))
				output.append(cur)
			elif prev_inside:
				output.append(_edge_intersection(prev, cur, edge, rect))
			prev = cur
			prev_inside = cur_inside
	return output


func _point_inside_edge(point: Vector2, edge: int, rect: Rect2) -> bool:
	match edge:
		0:
			return point.x >= rect.position.x
		1:
			return point.x <= rect.end.x
		2:
			return point.y >= rect.position.y
		_:
			return point.y <= rect.end.y


func _edge_intersection(a: Vector2, b: Vector2, edge: int, rect: Rect2) -> Vector2:
	var d := b - a
	match edge:
		0:
			if is_zero_approx(d.x):
				return Vector2(rect.position.x, a.y)
			return Vector2(rect.position.x, a.y + d.y * (rect.position.x - a.x) / d.x)
		1:
			if is_zero_approx(d.x):
				return Vector2(rect.end.x, a.y)
			return Vector2(rect.end.x, a.y + d.y * (rect.end.x - a.x) / d.x)
		2:
			if is_zero_approx(d.y):
				return Vector2(a.x, rect.position.y)
			return Vector2(a.x + d.x * (rect.position.y - a.y) / d.y, rect.position.y)
		_:
			if is_zero_approx(d.y):
				return Vector2(a.x, rect.end.y)
			return Vector2(a.x + d.x * (rect.end.y - a.y) / d.y, rect.end.y)


func _polygon_area(points: PackedVector2Array) -> float:
	if points.size() < 3:
		return 0.0
	var area := 0.0
	for i in points.size():
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		area += a.x * b.y - b.x * a.y
	return absf(area) * 0.5


func _kind_color(kind: String) -> Color:
	match kind:
		KIND_HOME:
			return HOME_COLOR
		KIND_WORK:
			return WORK_COLOR
		_:
			return CIVIC_COLOR
