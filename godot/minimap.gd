extends Control

const BusLines = preload("res://bus_lines.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const MinimapLegendControl = preload("res://minimap_legend.gd")
const Design = preload("res://ui_theme.gd")

## Read-only corner minimap (M in Mayor mode), with a session-only zoom/pan view
## and seven data layers: Base, Services, Traffic, Zones, Districts, Transit,
## and Events.
##
## A small top-down view of the city. Base shows road segments, placement
## footprints coloured by kind, active construction sites (joined to their
## placement footprint), and the Mayor camera's target plus a view cone.
## Services overlays operational utility/civic coverage radii and tinted homes
## from `services_state()` / `utilities_state()` / `world_placements_compact()`. Traffic
## colours road edges by the live `traffic_congestion` load/capacity metric with
## a peak hint. Zones paints `zone_state()` cells (residential, commercial,
## industrial, park). Districts draws named district policy circles with
## colour-coded fills and distinguishable outlines plus tinted settlement
## boundary rings from the read-only `district_policies_state()` and
## `settlements()` reads. Transit draws committed bus line ribbons and stop
## markers from the read-only `transit_lines()` payload (colour-coded by line id
## through `bus_lines.gd`'s deterministic palette). Events draws active and
## upcoming city-event markers from the cached read-only `events_state()`
## payload (active soonest end first, then upcoming soonest start, bounded cap).
## Every mode is a pure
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
## `fit_rect()`; the wheel (over the panel), the pad's LT/RT, keyboard `+`/`=`
## and `-`, and the focusable **Zoom +** / **Zoom −** buttons then zoom between
## `MIN_ZOOM` and `MAX_ZOOM`, while the middle button or the arrow keys (while
## the panel itself has focus) pan. `Home` / `0` and the focusable **Reset**
## button return to the fitted view. A left click inside the map square, or
## `Enter`/pad A while the panel itself has focus (or activation of a focused
## control via Enter/Space/A/Left/Right), recentres only on the panel itself;
## focused controls stay local. A handled map click is consumed; clicks outside
## the square still pass through to the world. The panel, **Layer** button,
## **Zoom +**, **Zoom −**, and **Reset** form one local focus ring: Tab/Shift+Tab
## cycle it, and while a button owns focus Up/Down also walk the ring while
## Left/Right/Enter/Space/A activate that button through the existing clamped
## `zoom_by` / `reset_view` methods. Controls keep focus at MIN/MAX/default and
## refuse politely there with dimmed state and tooltip/a11y copy. The zoom
## keys are local to the focused minimap, so world `=`/`-`/`0` hotkeys never
## fire behind it. Zoom, pan, and recentre are session state only: they are
## never written to a profile, a save, or the bridge, and they are applied in
## one step, so there is still no animation to gate on Reduced motion. A single
## world-to-panel transform (`world_to_panel`) serves every layer, so zoom and
## pan cannot desynchronise roads, footprints, the marker, or its cone.
##
## Data sources are `Callable`s rather than a bridge object, so the headless
## smoke can feed fixed dictionaries without a world, a save, or a server.

const REFRESH_SECONDS := 0.5
const ACTION_H := 16.0
const ACTION_ROW_GAP := 2.0
## Two action rows: the layer export pair and the legend key export pair.
const ACTION_ROWS := 2
const ACTION_FONT_SIZE := Design.TYPE_CAPTION
## Minimap legend copy/export caps (matching the research/TSV pattern).
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "minimap.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const STATUS_MAX := 160
## Bounded read budgets. A 250k-placement save must not stall the panel.
const MAX_ROADS := 512
const MAX_PLACEMENTS := 4096
## Deterministic cap for active construction markers on Base (ascending placement
## id; overflow is reported as `+N more`), matching the service-site budget.
const MAX_CONSTRUCTION_SITES := 256
## Deterministic cap for active/upcoming event markers on Events (active first,
## then upcoming; overflow is reported as `+N more`).
const MAX_EVENT_MARKERS := 256
## Event coordinates must be finite and within the bridge's ±1,000,000 m pick range.
const EVENT_COORD_LIMIT_M := 1000000.0
## Deterministic one-way arrow budget on the minimap: one arrow per eligible
## segment (centre, along `start -> end`), short segments are skipped to avoid
## clutter, and a dense graph is sampled evenly after a stable id/geometry sort.
const MAX_ONEWAY_ARROWS := 128
const MIN_ONEWAY_ARROW_LENGTH_M := 10.0
const ONE_WAY_ARROW_LEN_PX := 6.0
const ONE_WAY_ARROW_HALF_WIDTH_PX := 2.6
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
## Actual-character cap that keeps 1.3x pseudo expansion under A11Y_MAX.
const A11Y_BOUND_CHARS := 90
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
const LAYER_EVENTS := "events"
const LAYER_ORDER: Array[String] = [
	LAYER_BASE, LAYER_SERVICES, LAYER_TRAFFIC, LAYER_ZONES, LAYER_DISTRICTS,
	LAYER_TRANSIT, LAYER_EVENTS,
]
const EXPORT_FIELD_BASE := [
	["roads", "base.ui.minimap.export.field.roads", "int", "base.ui.minimap.export.unit.count"],
	["placements", "base.ui.minimap.export.field.placements", "int", "base.ui.minimap.export.unit.count"],
	["construction", "base.ui.minimap.export.field.construction", "int", "base.ui.minimap.export.unit.count"],
	["construction_total", "base.ui.minimap.export.field.construction_total", "int", "base.ui.minimap.export.unit.count"],
	["construction_completed", "base.ui.minimap.export.field.construction_completed", "int", "base.ui.minimap.export.unit.count"],
	["construction_active", "base.ui.minimap.export.field.construction_active", "int", "base.ui.minimap.export.unit.count"],
	["construction_skipped", "base.ui.minimap.export.field.construction_skipped", "int", "base.ui.minimap.export.unit.count"],
	["construction_drawn", "base.ui.minimap.export.field.construction_drawn", "int", "base.ui.minimap.export.unit.count"],
	["construction_truncated", "base.ui.minimap.export.field.construction_truncated", "int", "base.ui.minimap.export.unit.count"],
	["construction_state", "base.ui.minimap.export.field.construction_state", "string", ""],
	["construction_empty", "base.ui.minimap.export.field.construction_empty", "bool", ""],
	["one_way_segments", "base.ui.minimap.export.field.one_way_segments", "int", "base.ui.minimap.export.unit.count"],
	["one_way_arrows", "base.ui.minimap.export.field.one_way_arrows", "int", "base.ui.minimap.export.unit.count"],
	["one_way_short", "base.ui.minimap.export.field.one_way_short", "int", "base.ui.minimap.export.unit.count"],
	["one_way_malformed", "base.ui.minimap.export.field.one_way_malformed", "int", "base.ui.minimap.export.unit.count"],
	["one_way_truncated", "base.ui.minimap.export.field.one_way_truncated", "int", "base.ui.minimap.export.unit.count"],
	["truncated", "base.ui.minimap.export.field.truncated", "overflow", "base.ui.minimap.export.unit.count"],
]
const EXPORT_FIELD_SERVICES := [
	["sites", "base.ui.minimap.export.field.sites", "int", "base.ui.minimap.export.unit.count"],
	["sites_drawn", "base.ui.minimap.export.field.sites_drawn", "int", "base.ui.minimap.export.unit.count"],
	["homes", "base.ui.minimap.export.field.homes", "int", "base.ui.minimap.export.unit.count"],
	["served", "base.ui.minimap.export.field.served", "int", "base.ui.minimap.export.unit.count"],
	["unserved", "base.ui.minimap.export.field.unserved", "int", "base.ui.minimap.export.unit.count"],
	["none", "base.ui.minimap.export.field.none", "int", "base.ui.minimap.export.unit.count"],
	["truncated", "base.ui.minimap.export.field.truncated", "overflow", "base.ui.minimap.export.unit.count"],
]
const EXPORT_FIELD_TRAFFIC := [
	["edges", "base.ui.minimap.export.field.edges", "int", "base.ui.minimap.export.unit.count"],
	["loaded", "base.ui.minimap.export.field.loaded", "int", "base.ui.minimap.export.unit.count"],
	["overloaded", "base.ui.minimap.export.field.overloaded", "int", "base.ui.minimap.export.unit.count"],
	["peak", "base.ui.minimap.export.field.peak", "float", "base.ui.minimap.export.unit.ratio"],
	["peak_text", "base.ui.minimap.export.field.peak_text", "string", ""],
	["truncated", "base.ui.minimap.export.field.truncated", "overflow", "base.ui.minimap.export.unit.count"],
]
const EXPORT_FIELD_ZONES := [
	["cells", "base.ui.minimap.export.field.cells", "int", "base.ui.minimap.export.unit.count"],
	["counts.residential", "base.ui.minimap.legend.residential", "nested_int", "base.ui.minimap.export.unit.count"],
	["counts.commercial", "base.ui.minimap.legend.commercial", "nested_int", "base.ui.minimap.export.unit.count"],
	["counts.industrial", "base.ui.minimap.legend.industrial", "nested_int", "base.ui.minimap.export.unit.count"],
	["counts.park", "base.ui.minimap.legend.park", "nested_int", "base.ui.minimap.export.unit.count"],
	["truncated", "base.ui.minimap.export.field.truncated", "overflow", "base.ui.minimap.export.unit.count"],
]
const EXPORT_FIELD_DISTRICTS := [
	["districts", "base.ui.minimap.export.field.districts", "int", "base.ui.minimap.export.unit.count"],
	["districts_drawn", "base.ui.minimap.export.field.districts_drawn", "int", "base.ui.minimap.export.unit.count"],
	["settlements", "base.ui.minimap.export.field.settlements", "int", "base.ui.minimap.export.unit.count"],
	["settlements_drawn", "base.ui.minimap.export.field.settlements_drawn", "int", "base.ui.minimap.export.unit.count"],
	["segments", "base.ui.minimap.export.field.segments", "int", "base.ui.minimap.export.unit.count"],
	["truncated", "base.ui.minimap.export.field.truncated", "overflow", "base.ui.minimap.export.unit.count"],
]
const EXPORT_FIELD_TRANSIT := [
	["lines", "base.ui.minimap.export.field.lines", "int", "base.ui.minimap.export.unit.count"],
	["lines_drawn", "base.ui.minimap.export.field.lines_drawn", "int", "base.ui.minimap.export.unit.count"],
	["stops", "base.ui.minimap.export.field.stops", "int", "base.ui.minimap.export.unit.count"],
	["stops_drawn", "base.ui.minimap.export.field.stops_drawn", "int", "base.ui.minimap.export.unit.count"],
	["segments", "base.ui.minimap.export.field.segments", "int", "base.ui.minimap.export.unit.count"],
	["segments_drawn", "base.ui.minimap.export.field.segments_drawn", "int", "base.ui.minimap.export.unit.count"],
	["riders", "base.ui.minimap.export.field.riders", "int", "base.ui.minimap.export.unit.count"],
	["truncated", "base.ui.minimap.export.field.truncated", "overflow", "base.ui.minimap.export.unit.count"],
]
const EXPORT_FIELD_EVENTS := [
	["events", "base.ui.minimap.export.field.events", "int", "base.ui.minimap.export.unit.count"],
	["events_total", "base.ui.minimap.export.field.events_total", "int", "base.ui.minimap.export.unit.count"],
	["active", "base.ui.minimap.export.field.active", "int", "base.ui.minimap.export.unit.count"],
	["upcoming", "base.ui.minimap.export.field.upcoming", "int", "base.ui.minimap.export.unit.count"],
	["skipped", "base.ui.minimap.export.field.skipped", "int", "base.ui.minimap.export.unit.count"],
	["drawn", "base.ui.minimap.export.field.drawn", "int", "base.ui.minimap.export.unit.count"],
	["active_drawn", "base.ui.minimap.export.field.active_drawn", "int", "base.ui.minimap.export.unit.count"],
	["upcoming_drawn", "base.ui.minimap.export.field.upcoming_drawn", "int", "base.ui.minimap.export.unit.count"],
	["event_state", "base.ui.minimap.export.field.event_state", "string", ""],
	["truncated", "base.ui.minimap.export.field.truncated", "overflow", "base.ui.minimap.export.unit.count"],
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
const ZOOM_BUTTON_W := 24.0
const ZOOM_BUTTON_GAP := 3.0
const LAYER_BUTTON_GAP := 4.0
const FOOTER_H := 16.0
const HINT_H := 14.0
const LEGEND_H := 26.0
const LEGEND_GAP := 2.0
const ZOOM_LABEL_W := 76.0
const MARKER_RADIUS := 4.0
const CAMERA_CONE_PX := 30.0
const CAMERA_CONE_DEG := 34.0

## Chrome reads from the design tokens (docs/13 §7.1) through the mode-aware
## accessors, so a live Dark/Light switch recolours the frame on the next
## refresh. The layer palette below stays literal: those colours are map data,
## not chrome.
## Off-mode focus tone from the design system (docs/13 §7). The live ring
## follows the active colour mode through `_palette["focus"]`; this member is
## the pinned token source (`minimap_color_mode_smoke.gd`, #1283) and must keep
## matching `Design.FOCUS`.
const FOCUS_COLOR := Design.FOCUS
## Compact padding that keeps the 16-18 px control rows on their old heights.
## Horizontal padding stays at XS so a single-glyph button's minimum width
## (glyph + margins) still fits its fixed 24 px slot; otherwise `size` clamps
## past the slot and RTL mirroring drifts.
const CONTROL_MARGINS := Vector4(Design.SPACE_XS, 1, Design.SPACE_XS, 1)
const ROAD_COLOR := Color(0.78, 0.78, 0.72)
## Shipped one-way arrow amber, matching the world road overlay's arrow color.
const ONE_WAY_COLOR := Color(1.0, 0.78, 0.20, 0.90)
const HOME_COLOR := Color(0.45, 0.82, 0.50)
const WORK_COLOR := Color(0.45, 0.65, 0.95)
const CIVIC_COLOR := Color(0.95, 0.78, 0.35)
## High-visibility magenta, distinct from roads/kinds and the palette modes.
const CONSTRUCTION_COLOR := Color(0.98, 0.42, 0.82, 0.95)
const CONSTRUCTION_FILL_ALPHA := 0.26
const CONSTRUCTION_OUTLINE_WIDTH := 1.5
const CONSTRUCTION_MARKER_RADIUS := 2.0
## City-event markers: active events draw as filled warm circles, upcoming
## events as cool hollow diamonds, so the two states read apart by shape+color.
const EVENT_ACTIVE_COLOR := Color(0.98, 0.50, 0.18, 0.98)
const EVENT_UPCOMING_COLOR := Color(0.42, 0.72, 1.0, 0.95)
const EVENT_ACTIVE_RADIUS_PX := 4.0
const EVENT_UPCOMING_RADIUS_PX := 5.0
const EVENT_OUTLINE_WIDTH := 1.5
const EVENT_UPCOMING_FILL_ALPHA := 0.22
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
var _palette_mode := "off"
var _palette: Dictionary = {}
## Last theme mode the frame chrome was resolved for. `apply_theme()` is a
## no-op until this changes, so the 0.5 s refresh can call it every time.
var _theme_mode := ""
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
var _construction_source := Callable()
var _events_source := Callable()
var _title: Label
var _layer_button: Button
var _zoom_in_button: Button
var _zoom_out_button: Button
var _reset_button: Button
var _copy_button: Button
var _export_button: Button
var _legend_copy_button: Button
var _legend_export_button: Button
var _live_label: Label
var _zoom_label: Label
var _counts_label: Label
var _hint_label: Label
var _legend
var _legend_entries: Array = []
var _legend_status := "ok"
var _legend_status_text := ""
var _open := false
var _refresh_accum := 0.0
# Cached draw data, rebuilt only by `refresh()`.
var _roads: Array = []
var _one_way_arrows: Array = []
var _one_way_stats: Dictionary = {
	"segments": 0, "eligible": 0, "arrows": 0, "short": 0,
	"malformed": 0, "truncated": 0,
}
var _placements: Array = []
var _construction_sites: Array = []
var _construction_stats: Dictionary = {
	"total": 0, "completed": 0, "skipped": 0, "active": 0,
	"drawn": 0, "truncated": 0,
}
var _event_markers: Array = []
var _event_stats: Dictionary = {
	"total": 0, "active": 0, "upcoming": 0, "skipped": 0,
	"drawn": 0, "active_drawn": 0, "upcoming_drawn": 0, "truncated": 0,
}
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
var _status_text := ""
var _last_announcement_kind := ""
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _copy_requests := 0
var _export_requests := 0
var _legend_copy_requests := 0
var _legend_export_requests := 0
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES


func _init() -> void:
	_ensure_palette()


func _ready() -> void:
	_ensure_palette()
	_ensure_ui()
	_wire_focus_ring()
	_layout_zoom_controls()
	_apply_text()
	set_process(true)


func _ensure_palette() -> void:
	if _palette.is_empty():
		_palette_mode = OverlayPalette.sanitize_mode(_palette_mode)
		_palette = OverlayPalette.minimap(_palette_mode)


## Active minimap color-mode name (`off`, `high_contrast`, `protanopia`,
## `deuteranopia`, or `tritanopia`).
func palette_mode() -> String:
	return _palette_mode


## Recolor cached minimap data for a color mode without re-reading any source,
## changing the active layer, or touching a save, bridge store, or checksum.
## `off` restores the exact shipped literals/alphas.
func set_palette_mode(mode) -> String:
	var next := OverlayPalette.sanitize_mode(mode)
	_ensure_palette()
	if next == _palette_mode:
		return _palette_mode
	_palette_mode = next
	_palette = OverlayPalette.minimap(_palette_mode)
	_recolor_cached()
	_apply_focus_style()
	_refresh_legend()
	queue_redraw()
	return _palette_mode


func _recolor_cached() -> void:
	var sites: Dictionary = _palette["sites"]
	var home_states: Dictionary = _palette["home_states"]
	var zones: Dictionary = _palette["zones"]
	var fills: Array = _palette["district_fills"]
	var outlines: Array = _palette["district_outlines"]
	for site in _service_sites:
		site["color"] = sites.get(str(site.get("kind", "")), Color.WHITE)
	for home in _service_homes:
		home["color"] = home_states.get(
			str(home.get("state", "no_coverage")), Color.WHITE
		)
	for edge in _traffic_edges:
		edge["color"] = _traffic_color(float(edge.get("ratio", 0.0)))
	for cell in _zone_cells:
		cell["color"] = zones.get(str(cell.get("kind", "")), Color.WHITE)
	for i in _district_policies.size():
		var policy: Dictionary = _district_policies[i]
		if not fills.is_empty():
			policy["color"] = fills[i % fills.size()]
			policy["outline"] = outlines[i % outlines.size()]
	for settlement in _settlement_regions:
		settlement["color"] = _palette["settlement_fill"]
		settlement["outline"] = _palette["settlement_outline"]
	for line in _transit_lines:
		line["color"] = transit_line_color(int(line.get("id", -1)))
	for stop in _transit_stops:
		stop["color"] = transit_line_color(int(stop.get("line_id", -1)))
	for segment in _transit_segments:
		segment["color"] = transit_line_color(int(segment.get("line_id", -1)))
	for arrow in _one_way_arrows:
		arrow["color"] = _palette["one_way"]
	for site in _construction_sites:
		site["color"] = _palette["construction"]
	for marker in _event_markers:
		if str(marker.get("status", "upcoming")) == "active":
			marker["color"] = _palette["event_active"]
		else:
			marker["color"] = _palette["event_upcoming"]


func _apply_focus_style() -> void:
	if _layer_button == null:
		return
	# The focus tone follows the active colour mode's palette (docs/102); the
	# fill, ring width, radius, and padding come from the design tokens.
	# The default (off) overlay colour mode follows the active theme's focus
	# token so Light and High contrast keep the 3:1 non-text contrast floor;
	# the other palette modes keep their explicit map focus tones.
	var focus: Color = Design.focus() if _palette_mode == "off" else _palette["focus"]
	for button in _control_buttons():
		if button == null:
			continue
		button.add_theme_color_override("font_focus_color", focus)
		button.add_theme_color_override("font_pressed_color", focus)
		button.add_theme_stylebox_override(
			"pressed", _layer_style(Color(focus, 0.18), focus)
		)
		button.add_theme_stylebox_override(
			"focus", _layer_style(Color.TRANSPARENT, focus, Vector4.ZERO, 2)
		)


## Re-resolve the frame chrome from the active theme mode (docs/13 §7.1). The
## minimap sits under the HUD CanvasLayer, so the root theme never reaches it.
## Idempotent: the 0.5 s refresh calls it and it is a no-op until the mode
## actually changes. Map data colours are untouched - only chrome and labels.
func apply_theme(force := false) -> void:
	var mode := Design.mode()
	if not force and mode == _theme_mode:
		return
	_theme_mode = mode
	if _title == null:
		return
	for label in [_title, _zoom_label, _counts_label]:
		label.add_theme_color_override("font_color", Design.text())
	_hint_label.add_theme_color_override("font_color", Design.text_muted())
	for button in [_layer_button, _zoom_in_button, _zoom_out_button, _reset_button]:
		_style_control_button(button, Design.TYPE_CAPTION)
	for button in [_copy_button, _export_button, _legend_copy_button, _legend_export_button]:
		_style_action_button(button)
	_apply_focus_style()
	queue_redraw()


func _ensure_ui() -> void:
	_ensure_palette()
	if _title != null:
		return
	# PASS: the panel reads the wheel and the middle button, consumes a handled
	# map click, and still lets an outside or closed click fall through.
	mouse_filter = Control.MOUSE_FILTER_PASS
	# ALL puts the open panel in the local focus ring so keyboard players can
	# pan/recentre without a mouse; the arrow keys pan only while the panel
	# itself owns focus and the local ring wraps across the panel and buttons.
	focus_mode = Control.FOCUS_ALL
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	_title = Label.new()
	_title.name = "MinimapTitle"
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	_title.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_title.add_theme_color_override("font_color", Design.text())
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
	_zoom_label.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_zoom_label.add_theme_color_override("font_color", Design.text())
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
	_counts_label.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_counts_label.add_theme_color_override("font_color", Design.text())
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
	_hint_label.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_hint_label.add_theme_color_override("font_color", Design.text_muted())
	_hint_label.anchor_top = 1.0
	_hint_label.anchor_bottom = 1.0
	_hint_label.offset_left = PADDING
	_hint_label.offset_right = -PADDING
	_hint_label.offset_top = -FOOTER_H - HINT_H - 2.0
	_hint_label.offset_bottom = -FOOTER_H - 2.0
	add_child(_hint_label)
	# Dedicated read-only per-layer key row between the map square and hint.
	# Mouse-transparent and non-focusable, so it adds no focus stop or hotkey
	# path and never intercepts a map click.
	_legend = MinimapLegendControl.new()
	_legend.name = "MinimapLegend"
	add_child(_legend)
	_layout_legend()
	# Focusable on-panel layer control. It sits below the title and outside the
	# map square, so it never intercepts a recentre click and keeps its own
	# focus stop in the local minimap ring.
	_layer_button = Button.new()
	_layer_button.name = "MinimapLayer"
	_layer_button.focus_mode = Control.FOCUS_ALL
	_layer_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_style_control_button(_layer_button, Design.TYPE_CAPTION)
	_apply_focus_style()
	_layer_button.pressed.connect(_on_layer_button_pressed)
	_layer_button.gui_input.connect(_on_layer_button_gui_input)
	add_child(_layer_button)
	# Compact focusable view controls in their own header row outside the map
	# square. They join the Layer button and the panel itself in one local
	# focus ring; button state/dimming/tooltips follow the clamps and reset.
	_zoom_in_button = Button.new()
	_zoom_in_button.name = "MinimapZoomIn"
	_style_control_button(_zoom_in_button, Design.TYPE_CAPTION)
	_zoom_in_button.pressed.connect(_on_zoom_in_pressed)
	_zoom_in_button.gui_input.connect(_on_control_gui_input)
	add_child(_zoom_in_button)
	_zoom_out_button = Button.new()
	_zoom_out_button.name = "MinimapZoomOut"
	_style_control_button(_zoom_out_button, Design.TYPE_CAPTION)
	_zoom_out_button.pressed.connect(_on_zoom_out_pressed)
	_zoom_out_button.gui_input.connect(_on_control_gui_input)
	add_child(_zoom_out_button)
	_reset_button = Button.new()
	_reset_button.name = "MinimapReset"
	_style_control_button(_reset_button, Design.TYPE_CAPTION)
	_reset_button.pressed.connect(_on_reset_pressed)
	_reset_button.gui_input.connect(_on_control_gui_input)
	add_child(_reset_button)
	# Focusable legend actions below the control row, outside the map square.
	_copy_button = Button.new()
	_copy_button.name = "MinimapCopy"
	_style_action_button(_copy_button)
	_copy_button.visible = false
	_copy_button.disabled = true
	_copy_button.pressed.connect(_on_copy_pressed)
	_copy_button.gui_input.connect(_on_control_gui_input)
	add_child(_copy_button)
	_export_button = Button.new()
	_export_button.name = "MinimapExport"
	_style_action_button(_export_button)
	_export_button.visible = false
	_export_button.disabled = true
	_export_button.pressed.connect(_on_export_pressed)
	_export_button.gui_input.connect(_on_control_gui_input)
	add_child(_export_button)
	# Second action row: the legend key's own Copy / Export TSV pair. Same
	# focusable styling and local ring; the rich symbol table lives in
	# minimap_legend.gd so the drawn key and the exported key share one model.
	_legend_copy_button = Button.new()
	_legend_copy_button.name = "MinimapLegendCopy"
	_style_action_button(_legend_copy_button)
	_legend_copy_button.visible = false
	_legend_copy_button.disabled = true
	_legend_copy_button.pressed.connect(_on_legend_copy_pressed)
	_legend_copy_button.gui_input.connect(_on_control_gui_input)
	add_child(_legend_copy_button)
	_legend_export_button = Button.new()
	_legend_export_button.name = "MinimapLegendExport"
	_style_action_button(_legend_export_button)
	_legend_export_button.visible = false
	_legend_export_button.disabled = true
	_legend_export_button.pressed.connect(_on_legend_export_pressed)
	_legend_export_button.gui_input.connect(_on_control_gui_input)
	add_child(_legend_export_button)
	_apply_focus_style()
	_wire_focus_ring()
	_layout_zoom_controls()
	# Zero-alpha polite live region for layer/zoom changes and refusals
	# (screen-reader feedback without adding visible chrome or animation).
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
	_refresh_legend()
	_refresh_action_buttons()


## Compact control surface from the design tokens. `margins` defaults to the
## control-row padding; focus states pass zero so the ring hugs the button.
func _layer_style(
	bg: Color, border: Color, margins: Vector4 = CONTROL_MARGINS, width: int = 1
) -> StyleBoxFlat:
	return Design.box(bg, border, width, Design.RADIUS_SMALL, margins)


func _style_control_button(button: Button, font_size: int) -> void:
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_color_override("font_color", Design.text())
	button.add_theme_color_override("font_hover_color", Design.text())
	button.add_theme_stylebox_override(
		"normal", _layer_style(Design.surface_alt(), Design.border())
	)
	button.add_theme_stylebox_override(
		"hover", _layer_style(Design.surface_raised(), Design.border_strong())
	)


func _style_action_button(button: Button) -> void:
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.add_theme_font_size_override("font_size", ACTION_FONT_SIZE)
	button.add_theme_color_override("font_color", Design.text())
	button.add_theme_color_override("font_hover_color", Design.text())
	var compact := Vector4(2.0, 0.0, 2.0, 0.0)
	button.add_theme_stylebox_override(
		"normal", _layer_style(Design.surface_alt(), Design.border(), compact)
	)
	button.add_theme_stylebox_override(
		"hover", _layer_style(Design.surface_raised(), Design.border_strong(), compact)
	)


func _control_buttons() -> Array:
	return [
		_layer_button, _zoom_in_button, _zoom_out_button, _reset_button,
		_copy_button, _export_button, _legend_copy_button, _legend_export_button,
	]


func _ring_order() -> Array[String]:
	return [
		"panel", "layer", "zoom_in", "zoom_out", "reset", "copy", "export",
		"legend_copy", "legend_export",
	]


func _wire_focus_ring() -> void:
	if not is_inside_tree():
		return
	var controls: Array = [
		self, _layer_button, _zoom_in_button, _zoom_out_button, _reset_button,
		_copy_button, _export_button, _legend_copy_button, _legend_export_button,
	]
	var count := controls.size()
	for index in count:
		var control = controls[index]
		if control == null:
			continue
		var previous = controls[(index - 1 + count) % count]
		var next = controls[(index + 1) % count]
		control.focus_next = control.get_path_to(next)
		control.focus_previous = control.get_path_to(previous)
		control.focus_neighbor_top = control.get_path_to(previous)
		control.focus_neighbor_bottom = control.get_path_to(next)
		control.focus_neighbor_left = NodePath()
		control.focus_neighbor_right = NodePath()


func _layout_zoom_controls() -> void:
	if _layer_button == null or _zoom_in_button == null \
			or _zoom_out_button == null or _reset_button == null:
		return
	var inner_left := PADDING
	var inner_w := maxf(3.0, size.x - PADDING * 2.0)
	var controls_w := ZOOM_BUTTON_W * 3.0 + ZOOM_BUTTON_GAP * 2.0
	var layer_w := maxf(8.0, inner_w - controls_w - LAYER_BUTTON_GAP)
	var top := TITLE_H + 1.0
	var rtl := is_layout_rtl()
	# LTR: Layer [Zoom+] [Zoom-] [Reset]; RTL mirrors the whole row.
	var entries: Array = [
		[_layer_button, inner_left, layer_w],
		[_zoom_in_button, inner_left + layer_w + LAYER_BUTTON_GAP, ZOOM_BUTTON_W],
		[
			_zoom_out_button,
			inner_left + layer_w + LAYER_BUTTON_GAP + ZOOM_BUTTON_W + ZOOM_BUTTON_GAP,
			ZOOM_BUTTON_W,
		],
		[
			_reset_button,
			inner_left + layer_w + LAYER_BUTTON_GAP \
				+ (ZOOM_BUTTON_W + ZOOM_BUTTON_GAP) * 2.0,
			ZOOM_BUTTON_W,
		],
	]
	for entry in entries:
		var button: Button = entry[0]
		var ltr_x := float(entry[1])
		var width := float(entry[2])
		var x := ltr_x
		if rtl:
			x = inner_left + inner_w - (ltr_x - inner_left) - width
		button.position = Vector2(x, top)
		button.size = Vector2(width, LAYER_H)
	_layout_action_buttons()


func _layout_action_buttons() -> void:
	if _copy_button == null or _export_button == null:
		return
	var inner_left := PADDING
	var inner_w := maxf(4.0, size.x - PADDING * 2.0)
	var gap := 4.0
	var width := maxf(8.0, (inner_w - gap) * 0.5)
	var top := TITLE_H + LAYER_H + 1.0
	var second_top := top + ACTION_H + ACTION_ROW_GAP
	var rtl := is_layout_rtl()
	var ltr_copy_x := inner_left
	var ltr_export_x := inner_left + width + gap
	if rtl:
		ltr_copy_x = inner_left + inner_w - (ltr_copy_x - inner_left) - width
		ltr_export_x = inner_left + inner_w - (ltr_export_x - inner_left) - width
	_copy_button.position = Vector2(ltr_copy_x, top)
	_copy_button.size = Vector2(width, ACTION_H)
	_export_button.position = Vector2(ltr_export_x, top)
	_export_button.size = Vector2(width, ACTION_H)
	if _legend_copy_button == null or _legend_export_button == null:
		return
	_legend_copy_button.position = Vector2(ltr_copy_x, second_top)
	_legend_copy_button.size = Vector2(width, ACTION_H)
	_legend_export_button.position = Vector2(ltr_export_x, second_top)
	_legend_export_button.size = Vector2(width, ACTION_H)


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
	transit_source: Callable = Callable(),
	construction_source: Callable = Callable(),
	events_source: Callable = Callable()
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
	_construction_source = construction_source
	_events_source = events_source
	if _i18n != null and _i18n.has_signal("locale_changed"):
		var locale_callback := Callable(self, "_on_locale_changed")
		if not _i18n.is_connected("locale_changed", locale_callback):
			_i18n.connect("locale_changed", locale_callback)
	_ensure_ui()
	_apply_text()
	queue_redraw()


func _on_locale_changed(_locale: String) -> void:
	_apply_text()


## Active minimap layer (`base`, `services`, `traffic`, `zones`, `districts`,
## `transit`, or `events`).
func layer() -> String:
	return _layer


## Cached one-way arrow records (`id`, world `center`, unit world `direction`
## from stored `start -> end`, world `length`, palette `color`). Read-only copy.
func one_way_arrows() -> Array:
	return _one_way_arrows.duplicate(true)


## Parsed one-way statistics for the current road snapshot (counts are real
## payload facts; malformed/short/truncated segments are reported, not hidden).
func one_way_stats() -> Dictionary:
	return _one_way_stats.duplicate(true)


## True on layers whose draw pass includes the cached one-way arrows (Base and
## the Traffic/Zones road underlays).
func layer_has_one_way_arrows(layer_name: String = "") -> bool:
	var target := _layer if layer_name.is_empty() else layer_name
	return target == LAYER_BASE or target == LAYER_TRAFFIC or target == LAYER_ZONES


## Clipped, panel-space arrowhead polygon for a cached one-way arrow. Empty for
## an out-of-range index or an arrow fully clipped by the current zoom/pan view.
func one_way_arrow_polygon(index: int) -> PackedVector2Array:
	if index < 0 or index >= _one_way_arrows.size():
		return PackedVector2Array()
	return _one_way_arrow_panel_polygon(_one_way_arrows[index], _map_rect())


func layer_button() -> Button:
	return _layer_button


func zoom_in_button() -> Button:
	return _zoom_in_button


func zoom_out_button() -> Button:
	return _zoom_out_button


func reset_button() -> Button:
	return _reset_button


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


## Focusable minimap controls in ring order (Layer, Zoom +, Zoom -, Reset,
## Copy, Export TSV).
func control_buttons() -> Array:
	return _control_buttons()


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


## Dedicated read-only per-layer key control (no focus stop; mouse ignores).
func legend_control():
	return _legend


func legend_node():
	return _legend


## Panel-space rect of the compact legend row.
func legend_rect() -> Rect2:
	return _legend_rect()


## Displayed key entries for the active layer and palette (empty when the
## layer is unavailable/empty and the row carries its honest status text).
func legend_entries() -> Array:
	return _legend_entries.duplicate(true)


## Semantic key entries for the active layer and palette regardless of state;
## pure palette/label lookup, never a bridge read.
func legend_key_entries() -> Array:
	return _build_legend_entries()


## Panel-space swatch records (rect plus exact palette color/outline) for the
## currently displayed key, or [] for an empty/unavailable status row.
func legend_swatches() -> Array:
	var layout := legend_layout()
	return layout.get("swatches", [])


## Panel-space layout snapshot (entries, swatches, text rects, status rect).
func legend_layout() -> Dictionary:
	if _legend == null:
		return {}
	_layout_legend()
	var layout: Dictionary = _legend.layout_state()
	var origin := _legend_rect().position
	var out := layout.duplicate(false)
	var status_rect: Rect2 = layout.get("status_rect", Rect2())
	out["status_rect"] = Rect2(status_rect.position + origin, status_rect.size)
	var swatches: Array = []
	for item in layout.get("swatches", []):
		var copy: Dictionary = (item as Dictionary).duplicate(false)
		var rect: Rect2 = item["rect"]
		copy["rect"] = Rect2(rect.position + origin, rect.size)
		swatches.append(copy)
	out["swatches"] = swatches
	var entries: Array = []
	for item in layout.get("entries", []):
		var copy: Dictionary = (item as Dictionary).duplicate(false)
		var rect: Rect2 = item["rect"]
		copy["rect"] = Rect2(rect.position + origin, rect.size)
		var text_rect: Rect2 = item["text_rect"]
		copy["text_rect"] = Rect2(text_rect.position + origin, text_rect.size)
		var swatch_rects: Array = []
		for swatch_rect in item.get("swatch_rects", []):
			swatch_rects.append(Rect2(
				(swatch_rect as Rect2).position + origin, (swatch_rect as Rect2).size
			))
		copy["swatch_rects"] = swatch_rects
		entries.append(copy)
	out["entries"] = entries
	return out


## Compact localized legend labels for the active layer/state.
func legend_text() -> String:
	if _legend_status != "ok" and not _legend_status_text.is_empty():
		return _legend_status_text
	var parts: Array[String] = []
	for entry in _legend_entries:
		parts.append(str(entry.get("label", "")))
	return " · ".join(parts)


## Bounded screen-reader sentence for the legend row.
func legend_a11y_text() -> String:
	if _legend_status != "ok":
		return _bounded(legend_text())
	return _bounded(_tr("base.ui.minimap.legend_a11y", {
		"layer": _layer_name(_layer),
		"legend": legend_text(),
	}))


## `"ok"`, `"empty"`, or `"unavailable"` for the current legend row.
func legend_status() -> String:
	return _legend_status


func legend_status_text() -> String:
	return _legend_status_text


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


## Cycle Base -> Services -> Traffic -> Zones -> Districts -> Transit -> Events
## -> Base while open. Returns the new layer id, or "" while closed (the
## selection is retained).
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


func _can_interact() -> bool:
	return _open and visible and (not is_inside_tree() or is_visible_in_tree())


func set_open(value: bool) -> bool:
	_open = value
	visible = value
	if value:
		_layout_zoom_controls()
		refresh()
	else:
		_refresh_accum = 0.0
		# A held trigger must not count as a fresh press after reopening.
		_left_trigger_held = false
		_right_trigger_held = false
		_panning = false
		_release_minimap_focus()
		_refresh_action_buttons()
	return _open


func toggle() -> bool:
	return set_open(not _open)


func title_text() -> String:
	return _tr("base.ui.minimap.title")


func hint_text() -> String:
	if _layer == LAYER_BASE:
		return _tr("base.ui.minimap.hint_base")
	if _layer == LAYER_EVENTS:
		return _tr("base.ui.minimap.hint_events")
	return _tr("base.ui.minimap.hint")


func marker_counts() -> Dictionary:
	var counts := {
		"roads": _roads.size(),
		"placements": _placements.size(),
		"construction": _construction_sites.size(),
		"events": _event_markers.size(),
	}
	counts["camera"] = 0 if _camera.is_empty() else 1
	return counts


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


## Cached active construction marker records (ascending placement id, capped to
## `MAX_CONSTRUCTION_SITES`), with world centre/size/rotation and palette colour.
## Empty on every non-Base layer and whenever no active site has geometry.
func construction_markers() -> Array:
	return _construction_sites.duplicate(true)


## Parsed construction-site statistics for the last Base refresh: `total`,
## `completed`, `skipped`, `active`, `drawn`, `truncated`.
func construction_stats() -> Dictionary:
	return _construction_stats.duplicate(true)


## Clipped, panel-space footprint polygon for a cached construction marker.
## Empty on non-Base layers or for an out-of-range/clipped-away index.
func construction_marker_polygon(index: int) -> PackedVector2Array:
	if _layer != LAYER_BASE or index < 0 or index >= _construction_sites.size():
		return PackedVector2Array()
	return _placement_panel_polygon(_construction_sites[index])


## Topmost construction marker under a panel-space point on the open Base layer,
## or -1 when the panel is closed, another layer is active, or no marker hits.
func construction_marker_at(panel_point: Vector2) -> int:
	if not _open or _layer != LAYER_BASE or _construction_sites.is_empty():
		return -1
	for i in range(_construction_sites.size() - 1, -1, -1):
		var polygon := _placement_panel_polygon(_construction_sites[i])
		if polygon.size() >= 3 and Geometry2D.is_point_in_polygon(panel_point, polygon):
			return i
	return -1


## Cached event marker records (`id`, `kind`, `status`, world `center`, day
## range, palette `color`) in deterministic active-then-upcoming order, capped
## to `MAX_EVENT_MARKERS`. Empty on every non-Events layer.
func event_markers() -> Array:
	return _event_markers.duplicate(true)


## Parsed event statistics for the last Events refresh: `total`, `active`,
## `upcoming`, `skipped`, `drawn`, `active_drawn`, `upcoming_drawn`, `truncated`.
func event_stats() -> Dictionary:
	return _event_stats.duplicate(true)


## Clipped, panel-space marker polygon for a cached event marker. Empty on
## non-Events layers or for an out-of-range/clipped-away index.
func event_marker_polygon(index: int) -> PackedVector2Array:
	if _layer != LAYER_EVENTS or index < 0 or index >= _event_markers.size():
		return PackedVector2Array()
	return _event_marker_panel_polygon(_event_markers[index])


## Topmost event marker under a panel-space point on the open Events layer, or
## -1 when the panel is closed, another layer is active, or no marker hits.
func event_marker_at(panel_point: Vector2) -> int:
	if not _open or _layer != LAYER_EVENTS or _event_markers.is_empty():
		return -1
	for i in range(_event_markers.size() - 1, -1, -1):
		var polygon := _event_marker_panel_polygon(_event_markers[i])
		if polygon.size() >= 3 and Geometry2D.is_point_in_polygon(panel_point, polygon):
			return i
	return -1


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
	if not _can_interact():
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
	_layout_legend()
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
	_refresh_zoom_controls()
	_layout_legend()
	queue_redraw()
	return _pan


## Back to the fitted snapshot. Session-only; a closed/hidden panel rejects it.
func reset_view() -> bool:
	if not _can_interact():
		return false
	_zoom = 1.0
	_pan = Vector2.ZERO
	_apply_view()
	_refresh_zoom_text()
	_layout_legend()
	queue_redraw()
	return true


func is_default_view() -> bool:
	return is_equal_approx(_zoom, 1.0) and _pan.is_zero_approx()


## True when zooming further in is possible (not at MAX_ZOOM).
func can_zoom_in() -> bool:
	return _zoom < MAX_ZOOM - 0.0001


## True when zooming further out is possible (not at MIN_ZOOM).
func can_zoom_out() -> bool:
	return _zoom > MIN_ZOOM + 0.0001


## True when reset would change the session view.
func can_reset_view() -> bool:
	return not is_default_view()


## Focusable Zoom + action: clamped step in, refusing politely at MAX_ZOOM.
func zoom_in_action() -> bool:
	return _zoom_action(1.0, true)


## Focusable Zoom - action: clamped step out, refusing politely at MIN_ZOOM.
func zoom_out_action() -> bool:
	return _zoom_action(-1.0, true)


## Focusable Reset action: restores the fitted view, refusing politely at default.
func reset_action() -> bool:
	if not _can_interact():
		return false
	if is_default_view():
		_announce_zoom("refuse_default")
		return false
	if not reset_view():
		return false
	_announce_zoom("reset")
	return true


func _zoom_action(steps: float, announce: bool) -> bool:
	if not _can_interact():
		return false
	if steps > 0.0 and not can_zoom_in():
		if announce:
			_announce_zoom("refuse_max")
		return false
	if steps < 0.0 and not can_zoom_out():
		if announce:
			_announce_zoom("refuse_min")
		return false
	zoom_by(steps)
	if announce:
		_announce_zoom("zoom")
	return true


## Wheel over the panel. Returns true when the panel consumed the event.
func handle_wheel(button: int) -> bool:
	if not _can_interact():
		return false
	match button:
		MOUSE_BUTTON_WHEEL_UP:
			_zoom_action(1.0, true)
			return true
		MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_action(-1.0, true)
			return true
	return false


## Panel-local key handling. `+`/`=` zoom in, `-` zooms out, `Home`/`0`
## resets, the arrow keys pan while the panel itself owns focus, `Enter`
## recentres, `L` cycles the layer, and Tab/Shift+Tab walk the local ring.
func handle_key(keycode: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _can_interact():
		return false
	if ctrl and not shift and keycode == KEY_C:
		if _legend_action_focused():
			copy_minimap_legend()
		else:
			copy_minimap()
		return true
	var focused := focused_control_id()
	if focused != "" and focused != "panel":
		return _handle_button_key(focused, keycode, shift)
	return _handle_panel_key(keycode, shift)


func _handle_panel_key(keycode: int, shift: bool) -> bool:
	match keycode:
		KEY_HOME, KEY_0, KEY_KP_0:
			reset_action()
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
			_zoom_action(1.0, true)
		KEY_MINUS, KEY_KP_SUBTRACT:
			_zoom_action(-1.0, true)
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
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
		_:
			return false
	return true


func _handle_button_key(control_id: String, keycode: int, shift: bool) -> bool:
	match keycode:
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
		KEY_UP:
			_cycle_focus(-1)
		KEY_DOWN:
			_cycle_focus(1)
		KEY_LEFT, KEY_RIGHT:
			var left := keycode == KEY_LEFT
			if control_id == "copy" or control_id == "export":
				focus_control("copy" if left else "export")
			elif control_id == "legend_copy" or control_id == "legend_export":
				focus_control("legend_copy" if left else "legend_export")
			else:
				_activate_button(control_id)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
			_activate_button(control_id)
		KEY_HOME, KEY_0, KEY_KP_0:
			reset_action()
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
			_zoom_action(1.0, true)
		KEY_MINUS, KEY_KP_SUBTRACT:
			_zoom_action(-1.0, true)
		KEY_L:
			cycle_layer()
		_:
			return false
	return true


## Route a focused key event to the panel or focused button. Returns true when
## the minimap consumed it. Used by the panel/button `_gui_input` hooks and by
## the world's `_unhandled_input` fallback so world hotkeys never fire behind a
## focused minimap.
func handle_focused_key(event: InputEvent) -> bool:
	if not _can_interact() or not (event is InputEventKey):
		return false
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return false
	var focused := focused_control_id()
	if focused == "":
		return false
	var primary := key.physical_keycode if key.physical_keycode != 0 else key.keycode
	var secondary := key.keycode
	if key.ctrl_pressed and not key.shift_pressed and not key.alt_pressed:
		var copy_code := primary if primary != 0 else secondary
		if copy_code == KEY_C:
			# Local to the focused minimap; world Ctrl+C shortcuts never fire.
			if _legend_action_focused():
				copy_minimap_legend()
			else:
				copy_minimap()
			return true
	if focused == "panel":
		if _handle_panel_key(primary, key.shift_pressed):
			return true
		if secondary != 0 and secondary != primary:
			return _handle_panel_key(secondary, key.shift_pressed)
		return false
	if _handle_button_key(focused, primary, key.shift_pressed):
		return true
	if secondary != 0 and secondary != primary:
		return _handle_button_key(focused, secondary, key.shift_pressed)
	return false


## Active focused control id (`panel`, `layer`, `zoom_in`, `zoom_out`,
## `reset`) or `""` when focus is elsewhere.
func focused_control_id() -> String:
	if has_focus():
		return "panel"
	if _layer_button != null and _layer_button.has_focus():
		return "layer"
	if _zoom_in_button != null and _zoom_in_button.has_focus():
		return "zoom_in"
	if _zoom_out_button != null and _zoom_out_button.has_focus():
		return "zoom_out"
	if _reset_button != null and _reset_button.has_focus():
		return "reset"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	if _legend_copy_button != null and _legend_copy_button.has_focus():
		return "legend_copy"
	if _legend_export_button != null and _legend_export_button.has_focus():
		return "legend_export"
	return ""


func owns_focus() -> bool:
	return focused_control_id() != ""


func _legend_action_focused() -> bool:
	var focused := focused_control_id()
	return focused == "legend_copy" or focused == "legend_export"


func focus_control(control_id: String) -> bool:
	if not _can_interact():
		return false
	match control_id:
		"panel":
			grab_focus()
			return has_focus()
		"layer":
			return _focus_button(_layer_button)
		"zoom_in":
			return _focus_button(_zoom_in_button)
		"zoom_out":
			return _focus_button(_zoom_out_button)
		"reset":
			return _focus_button(_reset_button)
		"copy":
			return _focus_button(_copy_button)
		"export":
			return _focus_button(_export_button)
		"legend_copy":
			return _focus_button(_legend_copy_button)
		"legend_export":
			return _focus_button(_legend_export_button)
	return false


func _focus_button(button: Button) -> bool:
	if button == null:
		return false
	button.grab_focus()
	return button.has_focus()


func _cycle_focus(step: int) -> void:
	var order := _ring_order()
	var current := order.find(focused_control_id())
	var next := 0
	if current >= 0:
		next = wrapi(current + step, 0, order.size())
	else:
		next = 0 if step > 0 else order.size() - 1
	focus_control(str(order[next]))


func _activate_button(control_id: String) -> void:
	match control_id:
		"layer":
			if _can_interact():
				cycle_layer()
		"zoom_in":
			zoom_in_action()
		"zoom_out":
			zoom_out_action()
		"reset":
			reset_action()
		"copy":
			copy_minimap()
		"export":
			export_minimap()
		"legend_copy":
			copy_minimap_legend()
		"legend_export":
			export_minimap_legend()


func _release_minimap_focus() -> void:
	if not is_inside_tree():
		return
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and (owner == self or is_ancestor_of(owner)):
		owner.release_focus()


## Pad LT/RT zoom, pad A activation/recentre, pad X layer cycle, and focused
## button D-pad ring navigation; routed by the world after its modal gates.
## Triggers step once per press: holding does not keep stepping.
func handle_pad(event: InputEvent) -> bool:
	if not _can_interact():
		return false
	var focused := focused_control_id()
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if not button.pressed:
			return false
		match button.button_index:
			JOY_BUTTON_A:
				if focused == "panel":
					return recentre_at(_map_rect().get_center())
				if focused != "":
					_activate_button(focused)
					return true
			JOY_BUTTON_X:
				if focused != "":
					# Local focused-minimap cycle only; world actions keep X when
					# the minimap does not own focus.
					cycle_layer()
					return true
			JOY_BUTTON_DPAD_UP:
				if focused == "panel":
					pan_by_pixels(Vector2(0.0, -PAN_STEP_PX))
					return true
				if focused != "":
					_cycle_focus(-1)
					return true
			JOY_BUTTON_DPAD_DOWN:
				if focused == "panel":
					pan_by_pixels(Vector2(0.0, PAN_STEP_PX))
					return true
				if focused != "":
					_cycle_focus(1)
					return true
			JOY_BUTTON_DPAD_LEFT:
				if focused == "panel":
					pan_by_pixels(Vector2(-PAN_STEP_PX, 0.0))
					return true
				if focused == "copy" or focused == "export":
					focus_control("copy")
					return true
				if focused == "legend_copy" or focused == "legend_export":
					focus_control("legend_copy")
					return true
				if focused != "":
					_activate_button(focused)
					return true
			JOY_BUTTON_DPAD_RIGHT:
				if focused == "panel":
					pan_by_pixels(Vector2(PAN_STEP_PX, 0.0))
					return true
				if focused == "copy" or focused == "export":
					focus_control("export")
					return true
				if focused == "legend_copy" or focused == "legend_export":
					focus_control("legend_export")
					return true
				if focused != "":
					_activate_button(focused)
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
			_zoom_action(1.0, true)
		_right_trigger_held = held
	else:
		if held and not _left_trigger_held:
			_zoom_action(-1.0, true)
		_left_trigger_held = held
	return true


func _on_layer_button_pressed() -> void:
	if _can_interact():
		cycle_layer()


func _on_zoom_in_pressed() -> void:
	zoom_in_action()


func _on_zoom_out_pressed() -> void:
	zoom_out_action()


func _on_reset_pressed() -> void:
	reset_action()


func _on_copy_pressed() -> void:
	copy_minimap()


func _on_export_pressed() -> void:
	export_minimap()


func _on_legend_copy_pressed() -> void:
	copy_minimap_legend()


func _on_legend_export_pressed() -> void:
	export_minimap_legend()


func _on_layer_button_gui_input(event: InputEvent) -> void:
	_on_control_gui_input(event)


func _on_control_gui_input(event: InputEvent) -> void:
	if not _can_interact() or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if handle_focused_key(key):
		accept_event()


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
		if handle_focused_key(key):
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
	apply_theme()
	_ensure_palette()
	_roads = []
	_one_way_arrows = []
	_one_way_stats = {
		"segments": 0, "eligible": 0, "arrows": 0, "short": 0,
		"malformed": 0, "truncated": 0,
	}
	_placements = []
	_construction_sites = []
	_construction_stats = {
		"total": 0, "completed": 0, "skipped": 0, "active": 0,
		"drawn": 0, "truncated": 0,
	}
	_event_markers = []
	_event_stats = {
		"total": 0, "active": 0, "upcoming": 0, "skipped": 0,
		"drawn": 0, "active_drawn": 0, "upcoming_drawn": 0, "truncated": 0,
	}
	_kind_counts = {KIND_HOME: 0, KIND_WORK: 0, KIND_CIVIC: 0}
	var min_point := Vector2(INF, INF)
	var max_point := Vector2(-INF, -INF)

	var roads_state: Dictionary = _call_source(_roads_source)
	var road_rows: Array = roads_state.get("roads", [])
	var one_way_malformed := 0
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
		var one_way := false
		if road.has("one_way"):
			var raw_one_way = road.get("one_way")
			if typeof(raw_one_way) == TYPE_BOOL:
				one_way = raw_one_way
			else:
				one_way_malformed += 1
		_roads.append({
			"id": _parse_road_id(road.get("id", -1)),
			"a": a,
			"b": b,
			"w": maxf(2.0, float(road.get("width_m", 8))),
			"one_way": one_way,
		})
		min_point = min_point.min(a).min(b)
		max_point = max_point.max(a).max(b)
	_build_one_way_arrows(one_way_malformed)

	var placement_state: Dictionary = _call_placements_source(_placements_source)
	var placement_rows: Array = placement_state.get("placements", [])
	for i in mini(placement_rows.size(), MAX_PLACEMENTS):
		var placement = placement_rows[i]
		if typeof(placement) != TYPE_DICTIONARY:
			continue
		var center = placement.get("center", PackedFloat32Array())
		if not _is_vec3(center):
			continue
		var point := Vector2(float(center[0]), float(center[2]))
		if not is_finite(point.x) or not is_finite(point.y):
			continue
		var extent := _placement_size(placement)
		var rotation := _placement_rotation_deg(placement)
		var kind := _placement_kind(placement)
		_kind_counts[kind] = int(_kind_counts.get(kind, 0)) + 1
		_placements.append({
			"id": _parse_road_id(placement.get("id", -1)),
			"center": point,
			"size": extent,
			"rotation": rotation,
			"kind": kind,
		})
		for corner in _world_corners(point, extent, rotation):
			min_point = min_point.min(corner)
			max_point = max_point.max(corner)

	if _layer == LAYER_BASE:
		_refresh_construction_sites()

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
		+ maxi(0, placements_total - _placements.size()) \
		+ int(_construction_stats.get("truncated", 0))
	_refresh_layer(base_truncated)

	_refresh_text()
	_refresh_hint()
	_refresh_zoom_text()
	_refresh_layer_button()
	_refresh_legend()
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
	_event_markers = []
	_event_stats = {
		"total": 0, "active": 0, "upcoming": 0, "skipped": 0,
		"drawn": 0, "active_drawn": 0, "upcoming_drawn": 0, "truncated": 0,
	}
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
		LAYER_EVENTS:
			_refresh_events_layer()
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
	if _construction_sites.is_empty():
		text += " · " + _tr("base.ui.minimap.construction_empty")
	else:
		text += " · " + _tr("base.ui.minimap.construction_count", {
			"sites": _format_int(_construction_sites.size()),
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
		"construction": _construction_sites.size(),
		"construction_total": int(_construction_stats.get("total", 0)),
		"construction_completed": int(_construction_stats.get("completed", 0)),
		"construction_skipped": int(_construction_stats.get("skipped", 0)),
		"construction_active": int(_construction_stats.get("active", 0)),
		"construction_drawn": int(_construction_stats.get("drawn", 0)),
		"construction_truncated": int(_construction_stats.get("truncated", 0)),
		"construction_state": "empty" if _construction_sites.is_empty() else "active",
		"construction_empty": _construction_sites.is_empty(),
		"one_way_segments": int(_one_way_stats.get("segments", 0)),
		"one_way_arrows": int(_one_way_stats.get("arrows", 0)),
		"one_way_short": int(_one_way_stats.get("short", 0)),
		"one_way_malformed": int(_one_way_stats.get("malformed", 0)),
		"one_way_truncated": int(_one_way_stats.get("truncated", 0)),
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
	var site_colors: Dictionary = _palette["sites"]
	var operational: Array = []
	for site in live:
		if float(site.get("build_days_remaining", 0.0)) > 0.0:
			continue
		if not site_colors.has(str(site.get("kind", ""))):
			continue
		operational.append(site)
	var sites_total := operational.size()
	var sites_drawn := mini(sites_total, MAX_SERVICE_SITES)
	for i in sites_drawn:
		var site: Dictionary = operational[i]
		var kind := str(site.get("kind", ""))
		var color: Color = site_colors[kind]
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
	var home_colors: Dictionary = _palette["home_states"]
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
			"color": home_colors[home_state],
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
	var zone_colors: Dictionary = _palette["zones"]
	var cells: Array = payload.get("cells", [])
	var tally := {"residential": 0, "commercial": 0, "industrial": 0, "park": 0}
	for i in mini(cells.size(), MAX_ZONE_CELLS):
		var cell = cells[i]
		if not (cell is Dictionary):
			continue
		var kind := str(cell.get("kind", cell.get("name", "")))
		if not zone_colors.has(kind):
			continue
		var x := float(int(cell.get("x", 0))) * cell_m + half
		var z := float(int(cell.get("z", 0))) * cell_m + half
		_zone_cells.append({
			"center": Vector2(x, z),
			"size": cell_m,
			"kind": kind,
			"color": zone_colors[kind],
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
			"color": _palette["settlement_fill"],
			"outline": _palette["settlement_outline"],
		})
	_district_policies.sort_custom(_region_before)
	_settlement_regions.sort_custom(_region_before)
	var fills: Array = _palette["district_fills"]
	var outlines: Array = _palette["district_outlines"]
	for i in _district_policies.size():
		var policy: Dictionary = _district_policies[i]
		policy["color"] = fills[i % fills.size()]
		policy["outline"] = outlines[i % outlines.size()]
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
	var palette: Array = _palette.get("transit_lines", OverlayPalette.transit_lines(_palette_mode))
	if palette.is_empty():
		palette = BusLines.LINE_PALETTE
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


func _parse_road_id(value) -> int:
	if typeof(value) == TYPE_INT:
		return int(value)
	if typeof(value) == TYPE_FLOAT:
		var numeric := float(value)
		if is_finite(numeric):
			return int(numeric)
	return -1


## Stable sort: id, then centre, then unit direction. Payload order never
## decides which dense-graph arrows survive the cap.
func _one_way_candidate_before(a: Dictionary, b: Dictionary) -> bool:
	var a_id := int(a.get("id", -1))
	var b_id := int(b.get("id", -1))
	if a_id != b_id:
		return a_id < b_id
	var a_center: Vector2 = a["center"]
	var b_center: Vector2 = b["center"]
	if a_center.x != b_center.x:
		return a_center.x < b_center.x
	if a_center.y != b_center.y:
		return a_center.y < b_center.y
	var a_length := float(a.get("length", 0.0))
	var b_length := float(b.get("length", 0.0))
	if a_length != b_length:
		return a_length < b_length
	var a_dir: Vector2 = a["direction"]
	var b_dir: Vector2 = b["direction"]
	if a_dir.x != b_dir.x:
		return a_dir.x < b_dir.x
	return a_dir.y < b_dir.y


## One deterministic arrowhead per eligible one-way segment (stored start ->
## end), skipping short segments and sampling evenly across the stable sort when
## the eligible count exceeds `MAX_ONEWAY_ARROWS`. Malformed/unknown `one_way`
## values are counted and never invent a direction.
func _build_one_way_arrows(malformed: int) -> void:
	var candidates: Array = []
	var segments := 0
	var short_count := 0
	for road in _roads:
		if not bool(road.get("one_way", false)):
			continue
		segments += 1
		var a: Vector2 = road["a"]
		var b: Vector2 = road["b"]
		var delta := b - a
		var length := delta.length()
		if not is_finite(length) or length < MIN_ONEWAY_ARROW_LENGTH_M:
			short_count += 1
			continue
		candidates.append({
			"id": int(road.get("id", -1)),
			"center": (a + b) * 0.5,
			"direction": delta / length,
			"length": length,
			"color": _palette["one_way"],
		})
	candidates.sort_custom(_one_way_candidate_before)
	var eligible := candidates.size()
	if eligible <= MAX_ONEWAY_ARROWS:
		_one_way_arrows = candidates
	else:
		_one_way_arrows = []
		for i in MAX_ONEWAY_ARROWS:
			var index := int(
				floor(float(i) * float(eligible) / float(MAX_ONEWAY_ARROWS))
			)
			_one_way_arrows.append(candidates[mini(index, eligible - 1)])
	_one_way_stats = {
		"segments": segments,
		"eligible": eligible,
		"arrows": _one_way_arrows.size(),
		"short": short_count,
		"malformed": malformed,
		"truncated": maxi(0, eligible - _one_way_arrows.size()),
	}


func _construction_candidate_before(a: Dictionary, b: Dictionary) -> bool:
	var a_id := int(a.get("id", -1))
	var b_id := int(b.get("id", -1))
	if a_id != b_id:
		return a_id < b_id
	return int(a.get("index", 0)) < int(b.get("index", 0))


## Join active `construction_sites()` rows with the already-parsed
## `world_placements_compact()` geometry by placement id. Completed sites are excluded,
## malformed/missing-geometry rows are counted as skipped, and remaining rows
## sort by ascending placement id before the deterministic cap.
func _refresh_construction_sites() -> void:
	_construction_sites = []
	_construction_stats = {
		"total": 0, "completed": 0, "skipped": 0, "active": 0,
		"drawn": 0, "truncated": 0,
	}
	if not _construction_source.is_valid():
		return
	var state: Dictionary = _call_source(_construction_source)
	if not bool(state.get("ok", false)):
		return
	var raw_rows = state.get("sites", [])
	if not (raw_rows is Array):
		return
	var rows: Array = raw_rows
	var by_id := {}
	for placement in _placements:
		var pid := int(placement.get("id", -1))
		if pid >= 0 and not by_id.has(pid):
			by_id[pid] = placement
	var total: int = rows.size()
	var completed := 0
	var skipped := 0
	var candidates: Array = []
	for index in total:
		var site = rows[index]
		if typeof(site) != TYPE_DICTIONARY:
			skipped += 1
			continue
		var id := _parse_road_id(site.get("id", -1))
		if id < 0:
			skipped += 1
			continue
		var complete = site.get("complete", false)
		if typeof(complete) != TYPE_BOOL:
			skipped += 1
			continue
		if bool(complete):
			completed += 1
			continue
		if not by_id.has(id):
			skipped += 1
			continue
		var placement: Dictionary = by_id[id]
		var center: Vector2 = placement["center"]
		var size: Vector2 = placement["size"]
		var rotation := float(placement["rotation"])
		if not is_finite(center.x) or not is_finite(center.y) \
				or not is_finite(size.x) or not is_finite(size.y) \
				or not is_finite(rotation):
			skipped += 1
			continue
		candidates.append({
			"id": id,
			"index": index,
			"center": center,
			"size": size,
			"rotation": rotation,
			"phase": str(site.get("phase", "")),
			"color": _palette["construction"],
		})
	candidates.sort_custom(_construction_candidate_before)
	var active := candidates.size()
	var drawn := mini(active, MAX_CONSTRUCTION_SITES)
	for i in drawn:
		var item: Dictionary = candidates[i].duplicate()
		item.erase("index")
		_construction_sites.append(item)
	_construction_stats = {
		"total": total,
		"completed": completed,
		"skipped": skipped,
		"active": active,
		"drawn": drawn,
		"truncated": maxi(0, active - drawn),
	}


func _event_coordinate(row: Dictionary) -> Vector2:
	var has_x := row.has("x")
	var has_z := row.has("z")
	if has_x or has_z:
		if not has_x or not has_z:
			return Vector2(INF, INF)
		var raw_x = row.get("x")
		var raw_z = row.get("z")
		if (typeof(raw_x) != TYPE_INT and typeof(raw_x) != TYPE_FLOAT) \
				or (typeof(raw_z) != TYPE_INT and typeof(raw_z) != TYPE_FLOAT):
			return Vector2(INF, INF)
		var x := float(raw_x)
		var z := float(raw_z)
		if not is_finite(x) or not is_finite(z) \
				or absf(x) > EVENT_COORD_LIMIT_M or absf(z) > EVENT_COORD_LIMIT_M:
			return Vector2(INF, INF)
		return Vector2(x, z)
	if not row.has("cell"):
		return Vector2(INF, INF)
	var cell = row.get("cell")
	var px := INF
	var pz := INF
	if cell is Vector2:
		var vec := cell as Vector2
		px = vec.x
		pz = vec.y
	elif cell is PackedFloat32Array or cell is PackedFloat64Array \
			or cell is PackedInt32Array or cell is Array:
		if cell.size() >= 2:
			px = float(cell[0])
			pz = float(cell[1])
	if not is_finite(px) or not is_finite(pz) \
			or absf(px) > EVENT_COORD_LIMIT_M or absf(pz) > EVENT_COORD_LIMIT_M:
		return Vector2(INF, INF)
	return Vector2(px, pz)


func _event_day_field(row: Dictionary, key: String) -> int:
	var value = row.get(key, null)
	if typeof(value) == TYPE_INT:
		if int(value) < 0:
			return -1
		return int(value)
	if typeof(value) == TYPE_FLOAT:
		var numeric := float(value)
		if not is_finite(numeric) or numeric < 0.0:
			return -1
		return int(numeric)
	return -1


## Validate one authoritative event row (id, day range, x/z or cell geometry)
## and return its cached marker record, or {} when malformed (counted skipped).
func _parse_event_row(row, status: String) -> Dictionary:
	if typeof(row) != TYPE_DICTIONARY:
		return {}
	var source: Dictionary = row
	var id := _parse_road_id(source.get("id", -1))
	if id < 0:
		return {}
	var center := _event_coordinate(source)
	if not is_finite(center.x) or not is_finite(center.y):
		return {}
	var start_day := _event_day_field(source, "start_day")
	var end_day := _event_day_field(source, "end_day")
	if start_day < 0 or end_day < 0:
		return {}
	return {
		"id": id,
		"kind": str(source.get("kind", "")),
		"status": status,
		"center": center,
		"start_day": start_day,
		"end_day": end_day,
		"color": _palette["event_active"] if status == "active" \
			else _palette["event_upcoming"],
	}


func _event_active_before(a: Dictionary, b: Dictionary) -> bool:
	return _event_row_before(a, b, "end_day", "start_day")


func _event_upcoming_before(a: Dictionary, b: Dictionary) -> bool:
	return _event_row_before(a, b, "start_day", "end_day")


func _event_row_before(a: Dictionary, b: Dictionary, primary: String, secondary: String) -> bool:
	var a_primary := int(a.get(primary, 0))
	var b_primary := int(b.get(primary, 0))
	if a_primary != b_primary:
		return a_primary < b_primary
	var a_secondary := int(a.get(secondary, 0))
	var b_secondary := int(b.get(secondary, 0))
	if a_secondary != b_secondary:
		return a_secondary < b_secondary
	var a_id := int(a.get("id", -1))
	var b_id := int(b.get("id", -1))
	if a_id != b_id:
		return a_id < b_id
	var a_center: Vector2 = a["center"]
	var b_center: Vector2 = b["center"]
	if a_center.x != b_center.x:
		return a_center.x < b_center.x
	return a_center.y < b_center.y


## Source the cached authoritative `events_state()` payload only while Events is
## active. Active rows sort first by soonest end, then upcoming rows by soonest
## start, each deterministically tie-broken by id/cell, before the bounded cap.
## Rows lacking valid id, day range, or in-range finite x/z/cell geometry are
## counted as skipped; no coordinate is invented.
func _refresh_events_layer() -> void:
	_event_markers = []
	_event_stats = {
		"total": 0, "active": 0, "upcoming": 0, "skipped": 0,
		"drawn": 0, "active_drawn": 0, "upcoming_drawn": 0, "truncated": 0,
	}
	if not _events_source.is_valid():
		_events_unavailable("base.ui.minimap.reason.event_data")
		return
	var state: Dictionary = _call_source(_events_source)
	if not bool(state.get("ok", false)):
		_events_unavailable("base.ui.minimap.reason.event_data")
		return
	var raw_active = state.get("active", [])
	var raw_upcoming = state.get("upcoming", [])
	if not (raw_active is Array) or not (raw_upcoming is Array):
		_events_unavailable("base.ui.minimap.reason.event_data")
		return
	var active_rows: Array = raw_active
	var upcoming_rows: Array = raw_upcoming
	var total: int = active_rows.size() + upcoming_rows.size()
	var skipped := 0
	var active_candidates: Array = []
	for row in active_rows:
		var parsed := _parse_event_row(row, "active")
		if parsed.is_empty():
			skipped += 1
			continue
		active_candidates.append(parsed)
	var upcoming_candidates: Array = []
	for row in upcoming_rows:
		var parsed := _parse_event_row(row, "upcoming")
		if parsed.is_empty():
			skipped += 1
			continue
		upcoming_candidates.append(parsed)
	active_candidates.sort_custom(_event_active_before)
	upcoming_candidates.sort_custom(_event_upcoming_before)
	var active_total := active_candidates.size()
	var upcoming_total := upcoming_candidates.size()
	var active_drawn := 0
	var upcoming_drawn := 0
	for item in active_candidates:
		if _event_markers.size() >= MAX_EVENT_MARKERS:
			break
		_event_markers.append(item.duplicate())
		active_drawn += 1
	for item in upcoming_candidates:
		if _event_markers.size() >= MAX_EVENT_MARKERS:
			break
		_event_markers.append(item.duplicate())
		upcoming_drawn += 1
	var valid_total := active_total + upcoming_total
	var truncated := maxi(0, valid_total - _event_markers.size())
	_event_stats = {
		"total": total,
		"active": active_total,
		"upcoming": upcoming_total,
		"skipped": skipped,
		"drawn": _event_markers.size(),
		"active_drawn": active_drawn,
		"upcoming_drawn": upcoming_drawn,
		"truncated": truncated,
	}
	if _event_markers.is_empty():
		_layer_state = {
			"layer": LAYER_EVENTS,
			"available": true,
			"empty": true,
			"reason": "base.ui.minimap.reason.no_events",
			"truncated": 0,
			"events": 0,
			"active": 0,
			"upcoming": 0,
			"skipped": skipped,
			"drawn": 0,
			"active_drawn": 0,
			"upcoming_drawn": 0,
			"events_total": total,
			"event_state": "empty",
			"legend": _tr("base.ui.minimap.events_empty"),
		}
		return
	var legend := _tr("base.ui.minimap.layer_events", {
		"active": _format_int(active_total),
		"upcoming": _format_int(upcoming_total),
	})
	if truncated > 0:
		legend += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	_layer_state = {
		"layer": LAYER_EVENTS,
		"available": true,
		"empty": false,
		"reason": "",
		"truncated": truncated,
		"events": _event_markers.size(),
		"events_total": valid_total,
		"active": active_total,
		"upcoming": upcoming_total,
		"skipped": skipped,
		"drawn": _event_markers.size(),
		"active_drawn": active_drawn,
		"upcoming_drawn": upcoming_drawn,
		"event_state": "active",
		"legend": legend,
	}


func _events_unavailable(reason_key: String) -> void:
	_unavailable_layer_state(LAYER_EVENTS, reason_key)
	_layer_state["events"] = 0
	_layer_state["events_total"] = 0
	_layer_state["active"] = 0
	_layer_state["upcoming"] = 0
	_layer_state["skipped"] = 0
	_layer_state["drawn"] = 0
	_layer_state["active_drawn"] = 0
	_layer_state["upcoming_drawn"] = 0
	_layer_state["event_state"] = "unavailable"


func _call_source(source: Callable) -> Dictionary:
	if not source.is_valid():
		return {}
	var value = source.call()
	if typeof(value) != TYPE_DICTIONARY:
		return {}
	return value


## Request the compact bounded placement projection. The source receives the
## minimap's existing 4,096-placement cap so the bridge never serialises the
## full placement list on the hot refresh path.
func _call_placements_source(source: Callable) -> Dictionary:
	if not source.is_valid():
		return {}
	var value = source.call(MAX_PLACEMENTS)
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
	_refresh_hint()
	if _live_label != null:
		_live_label.accessibility_name = _bounded(_tr("base.ui.minimap.live_a11y"))
	accessibility_name = _tr("base.ui.minimap.title")
	accessibility_description = _bounded(
		_tr("base.ui.minimap.a11y") + " " + _tr("base.ui.minimap.controls_a11y")
	)
	_refresh_zoom_text()
	_refresh_layer_button()
	_refresh_text()
	_refresh_legend()
	_refresh_action_buttons()
	_layout_zoom_controls()


func _refresh_hint() -> void:
	if _hint_label == null:
		return
	var text := hint_text()
	_hint_label.text = text
	_hint_label.accessibility_name = _bounded(text)
	_hint_label.accessibility_description = _bounded(text)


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
		LAYER_EVENTS:
			if bool(_layer_state.get("empty", false)):
				return _tr("base.ui.minimap.events_empty")
			text = _tr("base.ui.minimap.layer_events", {
				"active": _format_int(int(_layer_state.get("active", 0))),
				"upcoming": _format_int(int(_layer_state.get("upcoming", 0))),
			})
	if truncated > 0:
		text += _tr("base.ui.minimap.layer_more", {"more": _format_int(truncated)})
	return text


func _legend_entry(
	id: String,
	label_key: String,
	kind: String,
	colors: Array,
	outline = null,
	palette_keys: Array = []
) -> Dictionary:
	var normalized: Array = []
	for color in colors:
		normalized.append(color as Color)
	var first: Color = normalized[0] if not normalized.is_empty() else Color.WHITE
	return {
		"id": id,
		"label": _tr(label_key),
		"kind": kind,
		"color": first,
		"colors": normalized,
		"outline": outline,
		"palette_keys": palette_keys,
	}


## Pure projection of the active layer + palette into compact key entries.
## Every color is read directly from `_palette`, so Off/all modes stay exact.
func _build_legend_entries() -> Array:
	_ensure_palette()
	var out: Array = []
	match _layer:
		LAYER_BASE:
			out.append(_legend_entry(
				"road", "base.ui.minimap.legend.road", "line",
				[_palette["road"]], null, ["road"]
			))
			out.append(_legend_entry(
				"one_way", "base.ui.minimap.legend.one_way", "arrow",
				[_palette["one_way"]], null, ["one_way"]
			))
			var kinds: Dictionary = _palette["kinds"]
			for kind in ["home", "work", "civic"]:
				var key := "base.ui.minimap.legend.%s" % kind
				out.append(_legend_entry(
					kind, key, "rect",
					[kinds.get(kind, Color.WHITE)], null, ["kinds.%s" % kind]
				))
			out.append(_legend_entry(
				"construction", "base.ui.minimap.legend.construction", "rect",
				[_palette["construction"]], null, ["construction"]
			))
		LAYER_SERVICES:
			var sites: Dictionary = _palette["sites"]
			for kind in ["water", "power", "school", "clinic", "fire", "police"]:
				if not sites.has(kind):
					continue
				out.append(_legend_entry(
					kind, "base.ui.minimap.legend.%s" % kind, "rect",
					[sites[kind]], null, ["sites.%s" % kind]
				))
			var home_states: Dictionary = _palette["home_states"]
			for state in ["served", "unserved", "no_coverage"]:
				var legend_id: String = "none" if state == "no_coverage" else str(state)
				out.append(_legend_entry(
					legend_id, "base.ui.minimap.legend.%s" % legend_id, "rect",
					[home_states.get(state, Color.WHITE)], null,
					["home_states.%s" % state]
				))
		LAYER_TRAFFIC:
			out.append(_legend_entry(
				"network", "base.ui.minimap.legend.network", "line",
				[_palette["road_context"]], null, ["road_context"]
			))
			var stops: Array = _palette["traffic_stops"]
			var ramp_ids := ["low", "mid", "high"]
			for index in mini(stops.size(), ramp_ids.size()):
				var ramp_id: String = ramp_ids[index]
				out.append(_legend_entry(
					"traffic_%s" % ramp_id,
					"base.ui.minimap.legend.%s" % ramp_id,
					"line",
					[stops[index]],
					null,
					["traffic_stops.%d" % index]
				))
			out.append(_legend_entry(
				"traffic_over", "base.ui.minimap.legend.over", "line",
				[_palette["traffic_over"]], null, ["traffic_over"]
			))
		LAYER_ZONES:
			var zones: Dictionary = _palette["zones"]
			for kind in ZONE_ORDER:
				out.append(_legend_entry(
					kind, "base.ui.minimap.legend.%s" % kind, "rect",
					[zones.get(kind, Color.WHITE)], null, ["zones.%s" % kind]
				))
		LAYER_DISTRICTS:
			var fills: Array = _palette["district_fills"]
			var outlines: Array = _palette["district_outlines"]
			var fill: Color = fills[0] if not fills.is_empty() else Color.WHITE
			var outline: Color = outlines[0] if not outlines.is_empty() \
				else Color.WHITE
			out.append(_legend_entry(
				"district", "base.ui.minimap.legend.district", "ring",
				[fill], outline, ["district_fills.0", "district_outlines.0"]
			))
			out.append(_legend_entry(
				"settlement", "base.ui.minimap.legend.settlement", "ring",
				[_palette["settlement_fill"]], _palette["settlement_outline"],
				["settlement_fill", "settlement_outline"]
			))
		LAYER_TRANSIT:
			var lines: Array = _palette["transit_lines"]
			out.append(_legend_entry(
				"lines", "base.ui.minimap.legend.lines", "multi",
				lines, null, ["transit_lines"]
			))
			out.append(_legend_entry(
				"stops", "base.ui.minimap.legend.stops", "stop",
				[
					_palette["transit_stop_outline"],
					_palette["transit_stop_halo"],
					_palette["transit_casing"],
				],
				_palette["transit_casing"],
				["transit_stop_outline", "transit_stop_halo", "transit_casing"]
			))
		LAYER_EVENTS:
			out.append(_legend_entry(
				"event_active", "base.ui.minimap.legend.event_active", "circle",
				[_palette["event_active"]], null, ["event_active"]
			))
			out.append(_legend_entry(
				"event_upcoming", "base.ui.minimap.legend.event_upcoming", "diamond",
				[_palette["event_upcoming"]], null, ["event_upcoming"]
			))
	return out


## Pure legend refresh (locale/palette/layer state only; zero source reads).
func _refresh_legend() -> void:
	if _legend == null:
		return
	_layout_legend()
	_legend.set_export_context(_i18n, _layer, _layer_name(_layer))
	var key_entries := _build_legend_entries()
	var status_mode := "ok"
	var status_text := ""
	if not _layer_state.is_empty():
		var layer_name := str(_layer_state.get("layer", _layer))
		var available := bool(_layer_state.get("available", false))
		var empty := bool(_layer_state.get("empty", false))
		if not available:
			status_mode = "unavailable"
			status_text = _tr("base.ui.minimap.layer.unavailable", {
				"name": _layer_name(layer_name),
				"reason": _tr(str(_layer_state.get(
					"reason", "base.ui.minimap.reason.no_data"
				))),
			})
		elif empty:
			status_mode = "empty"
			if layer_name == LAYER_BASE:
				status_text = _tr("base.ui.minimap.empty")
			elif layer_name == LAYER_EVENTS:
				status_text = _tr("base.ui.minimap.events_empty")
			else:
				status_text = _tr("base.ui.minimap.layer.unavailable", {
					"name": _layer_name(layer_name),
					"reason": _tr(str(_layer_state.get(
						"reason", "base.ui.minimap.reason.no_data"
					))),
				})
	_legend_status = status_mode
	_legend_status_text = status_text
	if status_mode == "ok":
		_legend_entries = key_entries
		_legend.set_legend(_legend_entries, status_mode, "")
	else:
		_legend_entries = []
		_legend.set_legend([], status_mode, status_text)
	_legend.accessibility_name = _bounded(
		_tr("base.ui.minimap.legend_a11y_name")
	)
	_legend.accessibility_description = legend_a11y_text()
	_refresh_action_buttons()


func _legend_rect() -> Rect2:
	var width := maxf(4.0, size.x - PADDING * 2.0)
	var bottom := size.y - FOOTER_H - HINT_H - 2.0 - LEGEND_GAP
	return Rect2(Vector2(PADDING, bottom - LEGEND_H), Vector2(width, LEGEND_H))


func _layout_legend() -> void:
	if _legend == null:
		return
	var rect := _legend_rect()
	_legend.position = rect.position
	_legend.size = rect.size
	_legend.queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED \
			or what == NOTIFICATION_LAYOUT_DIRECTION_CHANGED:
		if _legend != null:
			_layout_legend()
		_layout_zoom_controls()
		if what == NOTIFICATION_LAYOUT_DIRECTION_CHANGED:
			# The direction property can settle after this notification fires.
			call_deferred("_layout_zoom_controls")
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		_refresh_action_buttons()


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
	_announce_live(_tr("base.ui.minimap.layer_announce", {"legend": layer_legend_text()}))


func _announce_zoom(kind: String) -> void:
	var text := ""
	match kind:
		"zoom":
			text = _tr("base.ui.minimap.zoom_announce", {
				"zoom": _format_float(_zoom, 1),
			})
		"reset":
			text = _tr("base.ui.minimap.reset_announce", {
				"zoom": _format_float(_zoom, 1),
			})
		"refuse_max":
			text = _tr("base.ui.minimap.zoom_refuse_max")
		"refuse_min":
			text = _tr("base.ui.minimap.zoom_refuse_min")
		"refuse_default":
			text = _tr("base.ui.minimap.zoom_refuse_default")
		_:
			text = ""
	_announce_live(text)


func _announce_live(text: String) -> void:
	if _live_label == null:
		return
	var clipped := _bounded_live(text)
	_live_label.text = clipped
	_live_label.accessibility_name = _bounded(_tr("base.ui.minimap.live_a11y"))
	_live_label.accessibility_description = clipped



## --- copy / export -------------------------------------------------------

func status_text() -> String:
	return _status_text


func last_announcement() -> String:
	return _live_label.text if _live_label != null else _status_text


func last_announcement_kind() -> String:
	return _last_announcement_kind


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore the defaults.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _export_has_model() -> bool:
	if not _open or not _can_interact():
		return false
	if _layer_state.is_empty():
		return false
	if not bool(_layer_state.get("available", false)):
		return false
	if bool(_layer_state.get("empty", false)):
		return false
	return _legend_status == "ok"


func _export_refusal_status() -> String:
	if not _open:
		return "unavailable"
	if not visible or (is_inside_tree() and not is_visible_in_tree()):
		return "unavailable"
	if _layer_state.is_empty() \
			or not bool(_layer_state.get("available", false)):
		return "unavailable"
	if bool(_layer_state.get("empty", false)) or _legend_status == "empty":
		return "empty"
	if _legend_status != "ok":
		return "unavailable"
	return ""


func _export_refusal_reason() -> String:
	if not _open:
		return "closed"
	if not visible or (is_inside_tree() and not is_visible_in_tree()):
		return "hidden"
	if _layer_state.is_empty():
		return "no_model"
	if not bool(_layer_state.get("available", false)):
		return "unavailable"
	if bool(_layer_state.get("empty", false)) or _legend_status == "empty":
		return "empty"
	if _legend_status != "ok":
		return "unavailable"
	return ""


func _export_refusal_message(action_name: String, status_name: String, reason: String) -> String:
	if status_name == "empty":
		return _tr("base.ui.minimap.%s_empty" % action_name)
	if reason == "closed":
		return _tr("base.ui.minimap.%s_refused_closed" % action_name)
	if reason == "hidden":
		return _tr("base.ui.minimap.%s_refused_hidden" % action_name)
	return _tr("base.ui.minimap.%s_unavailable" % action_name)


func _set_status(text: String, kind: String) -> void:
	_status_text = _bounded_status(text)
	_last_announcement_kind = kind
	_announce_live(_status_text)


func _bounded_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > STATUS_MAX:
		return trimmed.substr(0, STATUS_MAX).strip_edges()
	return trimmed


func export_columns() -> Array:
	return [
		_tr("base.ui.minimap.export.column.layer"),
		_tr("base.ui.minimap.export.column.section"),
		_tr("base.ui.minimap.export.column.field"),
		_tr("base.ui.minimap.export.column.value"),
		_tr("base.ui.minimap.export.column.unit"),
		_tr("base.ui.minimap.export.column.status"),
		_tr("base.ui.minimap.export.column.reason"),
		_tr("base.ui.minimap.export.column.missing"),
	]


func _missing_reason(code: String) -> String:
	return _tr("base.ui.minimap.export.missing.%s" % code)


func _export_number_field(source: Dictionary, key: String, empty_code: String = "") -> Dictionary:
	if source.is_empty() and not empty_code.is_empty():
		return {"ok": false, "missing": _missing_reason(empty_code)}
	if not source.has(key):
		return {"ok": false, "missing": _missing_reason("absent")}
	var raw = source.get(key)
	var kind := typeof(raw)
	if kind != TYPE_INT and kind != TYPE_FLOAT:
		return {"ok": false, "missing": _missing_reason("wrong_type")}
	var value := float(raw)
	if not is_finite(value):
		return {"ok": false, "missing": _missing_reason("non_finite")}
	return {"ok": true, "value": value}


func _export_int_field(source: Dictionary, key: String, empty_code: String = "") -> Dictionary:
	if source.is_empty() and not empty_code.is_empty():
		return {"ok": false, "missing": _missing_reason(empty_code)}
	if not source.has(key):
		return {"ok": false, "missing": _missing_reason("absent")}
	var raw = source.get(key)
	var kind := typeof(raw)
	if kind != TYPE_INT and kind != TYPE_FLOAT:
		return {"ok": false, "missing": _missing_reason("wrong_type")}
	var value := float(raw)
	if not is_finite(value):
		return {"ok": false, "missing": _missing_reason("non_finite")}
	if absf(value - roundf(value)) > 0.000001:
		return {"ok": false, "missing": _missing_reason("invalid")}
	var integer := int(roundf(value))
	if integer < 0:
		return {"ok": false, "missing": _missing_reason("invalid")}
	return {"ok": true, "value": integer}


func _export_positive_number_field(source: Dictionary, key: String) -> Dictionary:
	var result := _export_number_field(source, key)
	if bool(result.get("ok", false)) and float(result.get("value", 0.0)) <= 0.0:
		return {"ok": false, "missing": _missing_reason("invalid")}
	return result


func _export_string_field(
	source: Dictionary,
	key: String,
	empty_code: String = "",
	allow_empty: bool = false
) -> Dictionary:
	if source.is_empty() and not empty_code.is_empty():
		return {"ok": false, "missing": _missing_reason(empty_code)}
	if not source.has(key):
		return {"ok": false, "missing": _missing_reason("absent")}
	var raw = source.get(key)
	if typeof(raw) != TYPE_STRING:
		return {"ok": false, "missing": _missing_reason("wrong_type")}
	var value := str(raw)
	if not allow_empty and value.is_empty():
		return {"ok": false, "missing": _missing_reason("invalid")}
	return {"ok": true, "value": value}


func _export_bool_field(source: Dictionary, key: String) -> Dictionary:
	if not source.has(key):
		return {"ok": false, "missing": _missing_reason("absent")}
	var raw = source.get(key)
	if typeof(raw) != TYPE_BOOL:
		return {"ok": false, "missing": _missing_reason("wrong_type")}
	return {"ok": true, "value": bool(raw)}


func _export_state_string(value: String, allow_empty: bool) -> String:
	if value.is_empty():
		return _tr("base.ui.minimap.export.none") if allow_empty else NOT_AVAILABLE
	if value.begins_with("base.ui.minimap."):
		var localized := _tr(value)
		if localized != value:
			return localized
	return value


func _export_status_label(code: String) -> String:
	match code:
		"ok":
			return _tr("base.ui.minimap.export.status.ok")
		"empty":
			return _tr("base.ui.minimap.export.status.empty")
		"unavailable":
			return _tr("base.ui.minimap.export.status.unavailable")
	return NOT_AVAILABLE


func _append_export_row(
	rows: Array,
	layer_label: String,
	section_key: String,
	field_key: String,
	result: Dictionary,
	kind: String,
	unit_key: String = ""
) -> void:
	var field_text := _tr(field_key)
	var section_text := _tr(section_key)
	if not bool(result.get("ok", false)):
		rows.append([
			layer_label,
			section_text,
			field_text,
			NOT_AVAILABLE,
			"" if unit_key.is_empty() else _tr(unit_key),
			_tr("base.ui.minimap.export.status.missing"),
			"",
			str(result.get("missing", _missing_reason("invalid"))),
		])
		return
	var value_text := ""
	var status_key := "base.ui.minimap.export.status.ok"
	match kind:
		"int":
			value_text = _format_int(int(result.get("value", 0)))
		"float":
			value_text = _format_float(float(result.get("value", 0.0)), 2)
		"bool":
			value_text = _tr("base.ui.minimap.export.yes") \
				if bool(result.get("value", false)) \
				else _tr("base.ui.minimap.export.no")
		"overflow":
			var number := int(result.get("value", 0))
			value_text = _format_int(number)
			if number > 0:
				status_key = "base.ui.minimap.export.status.truncated"
		_:
			value_text = str(result.get("value", ""))
	rows.append([
		layer_label,
		section_text,
		field_text,
		value_text,
		"" if unit_key.is_empty() else _tr(unit_key),
		_tr(status_key),
		"",
		"",
	])


func _export_state_fields(layer_name: String) -> Array:
	match layer_name:
		LAYER_BASE:
			return EXPORT_FIELD_BASE
		LAYER_SERVICES:
			return EXPORT_FIELD_SERVICES
		LAYER_TRAFFIC:
			return EXPORT_FIELD_TRAFFIC
		LAYER_ZONES:
			return EXPORT_FIELD_ZONES
		LAYER_DISTRICTS:
			return EXPORT_FIELD_DISTRICTS
		LAYER_TRANSIT:
			return EXPORT_FIELD_TRANSIT
		LAYER_EVENTS:
			return EXPORT_FIELD_EVENTS
	return []


func _export_field_result(
	state: Dictionary,
	state_key: String,
	kind: String
) -> Dictionary:
	if kind == "nested_int":
		var dot := state_key.find(".")
		if dot < 0:
			return {"ok": false, "missing": _missing_reason("invalid")}
		var parent_key := state_key.substr(0, dot)
		var child_key := state_key.substr(dot + 1)
		if not state.has(parent_key):
			return {"ok": false, "missing": _missing_reason("absent")}
		var parent = state.get(parent_key)
		if typeof(parent) != TYPE_DICTIONARY:
			return {"ok": false, "missing": _missing_reason("wrong_type")}
		return _export_int_field(parent, child_key)
	match kind:
		"int", "overflow":
			return _export_int_field(state, state_key)
		"float":
			return _export_number_field(state, state_key)
		"bool":
			return _export_bool_field(state, state_key)
		_:
			var res := _export_string_field(state, state_key)
			if bool(res.get("ok", false)):
				res["value"] = _export_state_string(str(res.get("value", "")), false)
			return res


## Deterministic rows for the active layer's full modeled legend/status plus
## shared map metadata. Independent of focus, selection, or dictionary order.
## Absent/invalid/non-finite/wrong-type fields render `—` with a localized
## Missing reason; nothing is fabricated.
func export_rows() -> Array:
	var rows: Array = []
	var state: Dictionary = _layer_state
	var layer_id_result := _export_string_field(state, "layer")
	var layer_id := str(layer_id_result.get("value", "")) \
		if bool(layer_id_result.get("ok", false)) else ""
	if not LAYER_ORDER.has(layer_id):
		layer_id_result = {"ok": false, "missing": _missing_reason("invalid")}
		layer_id = ""
	var layer_label := _layer_name(layer_id) if layer_id != "" else NOT_AVAILABLE

	# Map metadata.
	var map_section := "base.ui.minimap.export.section.map"
	_append_export_row(
		rows, layer_label, map_section,
		"base.ui.minimap.export.field.layer_id", layer_id_result, "string"
	)
	var label_result := {}
	if layer_id != "":
		label_result = {"ok": true, "value": layer_label}
	else:
		label_result = {"ok": false, "missing": _missing_reason("invalid")}
	_append_export_row(
		rows, layer_label, map_section,
		"base.ui.minimap.export.field.layer_label", label_result, "string"
	)
	_append_export_row(
		rows, layer_label, map_section,
		"base.ui.minimap.export.field.palette",
		_export_string_field({"palette": _palette_mode}, "palette"), "string"
	)

	# Camera metadata.
	var camera_section := "base.ui.minimap.export.section.camera"
	_append_export_row(
		rows, layer_label, camera_section,
		"base.ui.minimap.export.field.camera_x",
		_export_number_field(_camera, "x", "camera"), "float",
		"base.ui.minimap.export.unit.m"
	)
	_append_export_row(
		rows, layer_label, camera_section,
		"base.ui.minimap.export.field.camera_z",
		_export_number_field(_camera, "z", "camera"), "float",
		"base.ui.minimap.export.unit.m"
	)
	_append_export_row(
		rows, layer_label, camera_section,
		"base.ui.minimap.export.field.camera_yaw",
		_export_number_field(_camera, "yaw_deg", "camera"), "float",
		"base.ui.minimap.export.unit.degrees"
	)

	# View metadata from the current session view.
	var view_center := _view.get_center()
	var view_source := {
		"center_x": view_center.x,
		"center_z": view_center.y,
		"span": _view.size.x,
		"zoom": _zoom,
		"pan_x": _pan.x,
		"pan_z": _pan.y,
	}
	var view_section := "base.ui.minimap.export.section.view"
	for entry in [
		["center_x", "base.ui.minimap.export.field.view_center_x", "float", "base.ui.minimap.export.unit.m"],
		["center_z", "base.ui.minimap.export.field.view_center_z", "float", "base.ui.minimap.export.unit.m"],
		["span", "base.ui.minimap.export.field.view_span", "positive", "base.ui.minimap.export.unit.m"],
		["zoom", "base.ui.minimap.export.field.zoom", "positive", "base.ui.minimap.export.unit.ratio"],
		["pan_x", "base.ui.minimap.export.field.pan_x", "float", "base.ui.minimap.export.unit.m"],
		["pan_z", "base.ui.minimap.export.field.pan_z", "float", "base.ui.minimap.export.unit.m"],
	]:
		var view_result: Dictionary
		if str(entry[2]) == "positive":
			view_result = _export_positive_number_field(view_source, str(entry[0]))
		else:
			view_result = _export_number_field(view_source, str(entry[0]))
		_append_export_row(
			rows, layer_label, view_section, str(entry[1]), view_result, "float", str(entry[3])
		)

	# Layer status metadata.
	var status_section := "base.ui.minimap.export.section.status"
	_append_export_row(
		rows, layer_label, status_section,
		"base.ui.minimap.export.field.available",
		_export_bool_field(state, "available"), "bool"
	)
	_append_export_row(
		rows, layer_label, status_section,
		"base.ui.minimap.export.field.empty",
		_export_bool_field(state, "empty"), "bool"
	)
	var reason_result := _export_string_field(state, "reason", "", true)
	if bool(reason_result.get("ok", false)):
		reason_result["value"] = _export_state_string(
			str(reason_result.get("value", "")), true
		)
	_append_export_row(
		rows, layer_label, status_section,
		"base.ui.minimap.export.field.reason", reason_result, "string"
	)
	_append_export_row(
		rows, layer_label, status_section,
		"base.ui.minimap.export.field.truncated",
		_export_int_field(state, "truncated"), "overflow",
		"base.ui.minimap.export.unit.count"
	)
	var legend_status_result := {}
	if _legend_status in ["ok", "empty", "unavailable"]:
		legend_status_result = {
			"ok": true, "value": _export_status_label(_legend_status),
		}
	else:
		legend_status_result = {"ok": false, "missing": _missing_reason("invalid")}
	_append_export_row(
		rows, layer_label, status_section,
		"base.ui.minimap.export.field.legend_status",
		legend_status_result, "string"
	)
	_append_export_row(
		rows, layer_label, status_section,
		"base.ui.minimap.export.field.legend_entries",
		{"ok": true, "value": _legend_entries.size()}, "int",
		"base.ui.minimap.export.unit.count"
	)
	var legend_summary_result := _export_string_field(state, "legend")
	_append_export_row(
		rows, layer_label, status_section,
		"base.ui.minimap.export.field.legend_summary",
		legend_summary_result, "string"
	)

	# Counts for the active layer in fixed schema order.
	var counts_section := "base.ui.minimap.export.section.counts"
	for field in _export_state_fields(layer_id):
		var field_result := _export_field_result(
			state, str(field[0]), str(field[2])
		)
		_append_export_row(
			rows, layer_label, counts_section, str(field[1]), field_result,
			str(field[2]) if str(field[2]) != "nested_int" else "int",
			str(field[3])
		)

	# Displayed legend key entries in deterministic order.
	var legend_section := "base.ui.minimap.export.section.legend"
	for raw_entry in _legend_entries:
		var missing: PackedStringArray = PackedStringArray()
		var entry_id := ""
		var label := ""
		var kind := ""
		if not (raw_entry is Dictionary):
			missing.append(_missing_reason("wrong_type"))
		else:
			var entry: Dictionary = raw_entry
			if entry.has("id") and typeof(entry.get("id")) == TYPE_STRING \
					and not str(entry.get("id", "")).is_empty():
				entry_id = str(entry.get("id", ""))
			else:
				missing.append(_missing_reason("invalid"))
			if entry.has("label") and typeof(entry.get("label")) == TYPE_STRING \
					and not str(entry.get("label", "")).is_empty():
				label = str(entry.get("label", ""))
			else:
				missing.append(_missing_reason("label"))
			if entry.has("kind") and typeof(entry.get("kind")) == TYPE_STRING \
					and not str(entry.get("kind", "")).is_empty():
				kind = str(entry.get("kind", ""))
			else:
				missing.append(_missing_reason("invalid"))
		var missing_text := " · ".join(missing)
		rows.append([
			layer_label,
			_tr(legend_section),
			entry_id if entry_id != "" else NOT_AVAILABLE,
			label if label != "" else NOT_AVAILABLE,
			kind if kind != "" else NOT_AVAILABLE,
			_tr("base.ui.minimap.export.status.missing") \
				if not missing.is_empty() \
				else _tr("base.ui.minimap.export.status.ok"),
			"",
			missing_text,
		])
	return rows


func _export_value_or_dash(result: Dictionary, formatted: String) -> String:
	return formatted if bool(result.get("ok", false)) else NOT_AVAILABLE


func _export_summary_lines(rows: Array) -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var state: Dictionary = _layer_state
	var layer_id_result := _export_string_field(state, "layer")
	var layer_id := str(layer_id_result.get("value", "")) \
		if bool(layer_id_result.get("ok", false)) else ""
	var layer_label := _layer_name(layer_id) \
		if LAYER_ORDER.has(layer_id) else NOT_AVAILABLE
	var legend_res := _export_string_field(state, "legend")
	var legend_text := str(legend_res.get("value", "")) \
		if bool(legend_res.get("ok", false)) else NOT_AVAILABLE
	lines.append(_tr("base.ui.minimap.export.summary.layer", {
		"layer": layer_label,
		"legend": legend_text,
	}))
	var camera_x := _export_value_or_dash(
		_export_number_field(_camera, "x", "camera"),
		_format_float(float(_export_number_field(_camera, "x", "camera").get("value", 0.0)), 2)
	)
	var camera_z := _export_value_or_dash(
		_export_number_field(_camera, "z", "camera"),
		_format_float(float(_export_number_field(_camera, "z", "camera").get("value", 0.0)), 2)
	)
	var zoom_result := _export_positive_number_field({"zoom": _zoom}, "zoom")
	var zoom_text := _export_value_or_dash(
		zoom_result, _format_float(float(zoom_result.get("value", 0.0)), 2)
	)
	var pan_x_result := _export_number_field({"pan_x": _pan.x}, "pan_x")
	var pan_x_text := _export_value_or_dash(
		pan_x_result, _format_float(float(pan_x_result.get("value", 0.0)), 2)
	)
	var pan_z_result := _export_number_field({"pan_z": _pan.y}, "pan_z")
	var pan_z_text := _export_value_or_dash(
		pan_z_result, _format_float(float(pan_z_result.get("value", 0.0)), 2)
	)
	var span_result := _export_positive_number_field({"span": _view.size.x}, "span")
	var span_text := _export_value_or_dash(
		span_result, _format_float(float(span_result.get("value", 0.0)), 2)
	)
	lines.append(_tr("base.ui.minimap.export.summary.map", {
		"cx": camera_x, "cz": camera_z, "zoom": zoom_text,
		"px": pan_x_text, "pz": pan_z_text, "span": span_text,
	}))
	var legend_status_text := _export_status_label(_legend_status)
	lines.append(_tr("base.ui.minimap.export.summary.legend", {
		"status": legend_status_text,
		"entries": _format_int(_legend_entries.size()),
		"rows": _format_int(rows.size()),
	}))
	var overflow := _export_int_field(state, "truncated")
	if bool(overflow.get("ok", false)) and int(overflow.get("value", 0)) > 0:
		lines.append(_tr("base.ui.minimap.export.summary.overflow", {
			"more": _format_int(int(overflow.get("value", 0))),
		}))
	var missing_items: PackedStringArray = PackedStringArray()
	for row in rows:
		var cells: Array = row
		if cells.size() >= 8 and not str(cells[7]).is_empty():
			missing_items.append(_tr("base.ui.minimap.export.missing_item", {
				"name": str(cells[2]),
				"reason": str(cells[7]),
			}))
	if not missing_items.is_empty():
		lines.append(_tr("base.ui.minimap.export.summary.missing", {
			"items": " · ".join(missing_items),
		}))
	return lines


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _export_has_model():
		return ""
	var rows := export_rows()
	var lines: PackedStringArray = PackedStringArray()
	for line in _export_summary_lines(rows):
		lines.append("# " + line)
	var table := format_tsv(export_columns(), rows)
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	if export_rows().size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


## Record the active layer's modeled legend as TSV in the clipboard (headless
## reports the unavailable clipboard instead of pretending it wrote). Empty,
## closed, hidden, or unavailable layers refuse with explicit localized status.
func copy_minimap() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "",
	}
	if not _export_has_model():
		var missing_status := _export_refusal_status()
		if missing_status.is_empty():
			missing_status = "unavailable"
		var missing_reason := _export_refusal_reason()
		if missing_reason.is_empty():
			missing_reason = "unavailable"
		result["status"] = missing_status
		result["reason"] = missing_reason
		_last_copy_result = result
		_set_status(_export_refusal_message("copy", missing_status, missing_reason), "copy")
		return result
	var text := export_text()
	var row_count := export_rows().size()
	result["ok"] = true
	result["rows"] = row_count
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result
	var msg: String
	if result["status"] == "copied":
		msg = _tr("base.ui.minimap.copied", {"rows": _format_int(row_count)})
	else:
		msg = _tr("base.ui.minimap.copy_clipboard_unavailable", {
			"rows": _format_int(row_count),
		})
	_set_status(msg, "copy")
	return result


## Export the active layer's modeled legend as deterministic TSV atomically via
## a `.tmp` sibling plus rename. Refuses empty/closed/hidden/unavailable layers,
## directory targets, oversized output, and write failures without touching an
## existing final file.
func export_minimap(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if not _export_has_model():
		var missing_status := _export_refusal_status()
		if missing_status.is_empty():
			missing_status = "unavailable"
		var missing_reason := _export_refusal_reason()
		if missing_reason.is_empty():
			missing_reason = "unavailable"
		result["status"] = missing_status
		result["error"] = missing_reason
		_last_export_result = result
		_set_status(_export_refusal_message("export", missing_status, missing_reason), "export")
		return result
	var row_count := export_rows().size()
	result["rows"] = row_count
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		_set_status(_tr("base.ui.minimap.export_too_large"), "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	var abs_path := ProjectSettings.globalize_path(target)
	var fail_reason := ""
	if target.ends_with("/") or DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "dir_target"
	else:
		var abs_dir := abs_path.get_base_dir()
		var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
		if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
			fail_reason = "mkdir_failed"
		else:
			var tmp_path := abs_path + ".tmp"
			var file := FileAccess.open(tmp_path, FileAccess.WRITE)
			if file == null:
				fail_reason = "open_failed"
			else:
				file.store_string(content)
				file.flush()
				var write_error := file.get_error()
				file.close()
				if write_error != OK:
					fail_reason = "write_failed"
					DirAccess.remove_absolute(tmp_path)
				elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
					fail_reason = "rename_failed"
					DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		_last_export_result = result
		_set_status(_tr("base.ui.minimap.export_failed", {"reason": fail_reason}), "export")
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	_last_export_result = result
	var msg := _tr("base.ui.minimap.exported", {
		"rows": _format_int(row_count),
		"file": abs_path.get_file(),
	})
	_set_status(msg, "export")
	return result


# --- legend key copy / export ---------------------------------------------

func legend_copy_button() -> Button:
	return _legend_copy_button


func legend_export_button() -> Button:
	return _legend_export_button


func legend_copy_requests() -> int:
	return _legend_copy_requests


func legend_export_requests() -> int:
	return _legend_export_requests


## The legend control's export model (columns, rows, caps, last results).
func legend_export_model():
	return _legend


func legend_export_columns() -> Array:
	return _legend.export_columns() if _legend != null else []


func legend_export_rows() -> Array:
	return _legend.export_rows() if _legend != null else []


func legend_export_text() -> String:
	return _legend.export_text() if _legend != null else ""


func legend_export_path() -> String:
	return _legend.export_path() if _legend != null else ""


func legend_export_limits() -> Dictionary:
	return _legend.export_limits() if _legend != null \
		else {"rows": MAX_EXPORT_ROWS, "bytes": MAX_EXPORT_BYTES}


## Override the legend export directory for tests; empty restores
## `user://exports`.
func set_legend_export_dir(dir: String) -> void:
	if _legend != null:
		_legend.set_export_dir(dir)


## Test hook: tighten the legend export bounds; non-positive values restore
## the shipped 1,024-row / 1 MiB constants.
func set_legend_export_bounds(max_rows: int, max_bytes: int) -> void:
	if _legend != null:
		_legend.set_export_bounds(max_rows, max_bytes)


func _legend_export_available() -> bool:
	return _legend != null and _legend.export_available() and _can_interact()


func _legend_action_refusal() -> String:
	if not _open:
		return "closed"
	if not visible or (is_inside_tree() and not is_visible_in_tree()):
		return "hidden"
	if _legend_status == "empty":
		return "empty"
	if _legend_status != "ok" or _legend == null \
			or not _legend.export_available():
		return "unavailable"
	return ""


func _legend_refusal_message(action: String, reason: String) -> String:
	match reason:
		"closed":
			return _tr("base.ui.minimap.legend_export.%s_refused_closed" % action)
		"hidden":
			return _tr("base.ui.minimap.legend_export.%s_refused_hidden" % action)
		"empty":
			return _tr("base.ui.minimap.legend_export.%s_empty" % action)
	return _tr("base.ui.minimap.legend_export.%s_unavailable" % action)


## Copy the full modeled legend key as TSV through the existing clipboard seam.
## Independent of the two-row display cap, focus, or selection; read-only.
func copy_minimap_legend(clipboard_seam := Callable()) -> Dictionary:
	_legend_copy_requests += 1
	var reason := _legend_action_refusal()
	if not reason.is_empty():
		var refused := {
			"ok": false,
			"status": "empty" if reason == "empty" else "unavailable",
			"reason": reason,
			"text": "",
			"rows": 0,
			"clipboard": false,
			"written": false,
		}
		_set_status(_legend_refusal_message("copy", reason), "copy")
		return refused
	var result: Dictionary = _legend.copy_export(clipboard_seam)
	_set_status(_legend.copy_status_text(result), "copy")
	return result


## Export the full modeled legend key as deterministic TSV atomically via a
## `.tmp` sibling plus rename. Refuses closed/hidden/empty/unavailable states,
## oversized output, directory targets, and write failures without touching an
## existing final file. Read-only: never mutates the legend, view, or a store.
func export_minimap_legend(path: String = "") -> Dictionary:
	_legend_export_requests += 1
	var reason := _legend_action_refusal()
	if not reason.is_empty():
		var refused := {
			"ok": false,
			"status": "empty" if reason == "empty" else "unavailable",
			"reason": reason,
			"path": "",
			"file": "",
			"rows": 0,
			"bytes": 0,
			"written": false,
			"text": "",
		}
		_set_status(_legend_refusal_message("export", reason), "export")
		return refused
	var result: Dictionary = _legend.export_tsv(path)
	_set_status(_legend.export_status_text(result), "export")
	return result


func _refresh_action_buttons() -> void:
	if _copy_button == null or _export_button == null:
		return
	var has_model := _export_has_model()
	var copy_text := _tr("base.ui.minimap.copy_button")
	var export_text_value := _tr("base.ui.minimap.export_button")
	_copy_button.text = copy_text
	_copy_button.accessibility_name = _bounded(_tr("base.ui.minimap.copy_a11y"))
	var copy_desc := _bounded(_tr("base.ui.minimap.copy_desc"))
	_copy_button.tooltip_text = copy_desc
	_copy_button.accessibility_description = copy_desc
	_copy_button.visible = has_model
	_copy_button.disabled = not has_model
	_copy_button.set_meta("unavailable", not has_model)
	_export_button.text = export_text_value
	_export_button.accessibility_name = _bounded(_tr("base.ui.minimap.export_a11y"))
	var export_desc := _bounded(_tr("base.ui.minimap.export_desc"))
	_export_button.tooltip_text = export_desc
	_export_button.accessibility_description = export_desc
	_export_button.visible = has_model
	_export_button.disabled = not has_model
	_export_button.set_meta("unavailable", not has_model)
	if _legend_copy_button != null and _legend_export_button != null:
		var legend_has_model: bool = _legend != null \
			and _legend.export_available() and _can_interact()
		var a11y: Dictionary = _legend.action_a11y() if _legend != null else {}
		var copy_info: Dictionary = a11y.get("copy", {})
		var export_info: Dictionary = a11y.get("export", {})
		_legend_copy_button.text = copy_text
		_legend_copy_button.accessibility_name = str(copy_info.get("name", ""))
		_legend_copy_button.tooltip_text = str(copy_info.get("description", ""))
		_legend_copy_button.accessibility_description = str(
			copy_info.get("description", "")
		)
		_legend_copy_button.visible = legend_has_model
		_legend_copy_button.disabled = not legend_has_model
		_legend_copy_button.set_meta("unavailable", not legend_has_model)
		_legend_export_button.text = export_text_value
		_legend_export_button.accessibility_name = str(export_info.get("name", ""))
		_legend_export_button.tooltip_text = str(export_info.get("description", ""))
		_legend_export_button.accessibility_description = str(
			export_info.get("description", "")
		)
		_legend_export_button.visible = legend_has_model
		_legend_export_button.disabled = not legend_has_model
		_legend_export_button.set_meta("unavailable", not legend_has_model)
		if not legend_has_model:
			for button in [_legend_copy_button, _legend_export_button]:
				if button.has_focus():
					button.release_focus()
	_layout_action_buttons()

func _refresh_zoom_text() -> void:
	if _zoom_label == null:
		return
	var text := _tr("base.ui.minimap.zoom", {"zoom": _format_float(_zoom, 1)})
	_zoom_label.text = text
	_zoom_label.accessibility_name = text
	_zoom_label.tooltip_text = _tr("base.ui.minimap.view_a11y")
	_refresh_zoom_controls()


func _refresh_zoom_controls() -> void:
	if _zoom_in_button == null:
		return
	_configure_zoom_button(
		_zoom_in_button, can_zoom_in(),
		"base.ui.minimap.zoom_in_button", "base.ui.minimap.zoom_in_a11y",
		"base.ui.minimap.zoom_in_desc", "base.ui.minimap.zoom_state_max"
	)
	_configure_zoom_button(
		_zoom_out_button, can_zoom_out(),
		"base.ui.minimap.zoom_out_button", "base.ui.minimap.zoom_out_a11y",
		"base.ui.minimap.zoom_out_desc", "base.ui.minimap.zoom_state_min"
	)
	_configure_zoom_button(
		_reset_button, can_reset_view(),
		"base.ui.minimap.reset_button", "base.ui.minimap.reset_a11y",
		"base.ui.minimap.reset_desc", "base.ui.minimap.zoom_state_default"
	)


func _configure_zoom_button(
	button: Button,
	available: bool,
	label_key: String,
	name_key: String,
	desc_key: String,
	state_key: String
) -> void:
	button.text = _tr(label_key)
	var desc := _tr(desc_key)
	if not available:
		var state := _tr(state_key)
		desc += " · " + state
	button.tooltip_text = _bounded(desc)
	button.accessibility_name = _bounded(_tr(name_key))
	button.accessibility_description = _bounded(desc)
	button.modulate = Color(1.0, 1.0, 1.0, 1.0) if available else Color(1.0, 1.0, 1.0, 0.55)
	button.set_meta("unavailable", not available)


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
	if trimmed.length() > A11Y_BOUND_CHARS:
		return trimmed.substr(0, A11Y_BOUND_CHARS).strip_edges()
	return trimmed


func _bounded_live(text: String) -> String:
	return _bounded(text)


func _map_rect() -> Rect2:
	var inner_w := maxf(4.0, size.x - PADDING * 2.0)
	var actions_h := ACTION_H * float(ACTION_ROWS) \
		+ ACTION_ROW_GAP * float(ACTION_ROWS - 1)
	var height := maxf(
		4.0,
		size.y - TITLE_H - LAYER_H - actions_h - FOOTER_H - HINT_H - LEGEND_H - 12.0
	)
	# Keep the map's historical wide aspect ratio (< 1.9) after the action rows
	# take vertical space; the square world view fills the centred rect.
	var width := minf(inner_w, height * 1.9)
	var x := PADDING + (inner_w - width) * 0.5
	return Rect2(
		Vector2(x, TITLE_H + LAYER_H + actions_h + 6.0),
		Vector2(width, height)
	)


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
	# Card chrome: rounded surface, hairline border, and a raised header strip
	# behind the title row (both are chrome; the map data stays untouched).
	draw_style_box(Design.card(), outer)
	draw_style_box(
		Design.panel_header_style(), Rect2(0.0, 0.0, size.x, TITLE_H)
	)
	var map := _map_rect()
	draw_rect(map, Design.surface_alt(), true)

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
		LAYER_EVENTS:
			_draw_events(map, scale)
		_:
			_draw_base(map, scale)

	if not _camera.is_empty():
		var marker := camera_marker()
		# A zoomed/off-centre view can push the camera out of the window; the
		# marker and cone are drawn only while the target is inside the map.
		if map.has_point(marker):
			draw_colored_polygon(camera_cone(), _palette["cone"])
			draw_circle(marker, MARKER_RADIUS, _palette["camera"])

	draw_rect(map, Design.border(), false, 1.0)
	if has_focus():
		draw_style_box(
			Design.box(
				Color.TRANSPARENT, _palette["focus"], 2, Design.RADIUS_CARD,
				Vector4.ZERO
			),
			outer
		)


func _draw_base(map: Rect2, scale: float) -> void:
	for road in _roads:
		var segment := _clip_segment(_to_panel(road["a"]), _to_panel(road["b"]), map)
		if segment.size() != 2:
			continue
		draw_line(
			segment[0], segment[1], _palette["road"],
			clampf(float(road["w"]) * scale, 2.0, 10.0)
		)
	if layer_has_one_way_arrows(LAYER_BASE):
		_draw_one_way_arrows(map)
	for placement in _placements:
		_draw_placement(placement, map, scale, 1.0)
	for site in _construction_sites:
		_draw_construction_marker(site, map)


func _draw_placement(placement: Dictionary, map: Rect2, scale: float, alpha: float) -> void:
	var polygon := _placement_panel_polygon(placement)
	if polygon.size() < 3 or _polygon_area(polygon) <= 0.0:
		return
	var color := _kind_color(str(placement["kind"]))
	color.a *= alpha
	draw_colored_polygon(polygon, color)


## Active construction sites use a distinct hollow/outlined footprint plus a
## centre pip so they read apart from solid completed-building footprints.
func _draw_construction_marker(site: Dictionary, map: Rect2) -> void:
	var polygon := _placement_panel_polygon(site)
	if polygon.size() < 3 or _polygon_area(polygon) <= 0.0:
		return
	var color: Color = site.get("color", _palette["construction"])
	var fill := Color(color.r, color.g, color.b, CONSTRUCTION_FILL_ALPHA)
	draw_colored_polygon(polygon, fill)
	var loop := polygon.duplicate()
	loop.append(polygon[0])
	draw_polyline(loop, color, CONSTRUCTION_OUTLINE_WIDTH, true)
	var center_world: Vector2 = site["center"]
	var center := _to_panel(center_world)
	if map.has_point(center):
		draw_circle(center, CONSTRUCTION_MARKER_RADIUS, color)


func _draw_roads_context(map: Rect2, scale: float, color: Color) -> void:
	for road in _roads:
		var segment := _clip_segment(_to_panel(road["a"]), _to_panel(road["b"]), map)
		if segment.size() != 2:
			continue
		draw_line(
			segment[0], segment[1], color,
			clampf(float(road["w"]) * scale, 2.0, 10.0)
		)


func _draw_one_way_arrows(map: Rect2) -> void:
	for arrow in _one_way_arrows:
		var polygon := _one_way_arrow_panel_polygon(arrow, map)
		if polygon.size() < 3 or _polygon_area(polygon) <= 0.0:
			continue
		var color: Color = arrow.get("color", _palette["one_way"])
		draw_colored_polygon(polygon, color)


func _one_way_arrow_panel_polygon(arrow: Dictionary, map: Rect2) -> PackedVector2Array:
	var center_world: Vector2 = arrow["center"]
	var direction_world: Vector2 = arrow["direction"]
	var center := _to_panel(center_world)
	var ahead := _to_panel(center_world + direction_world) - center
	if ahead.length_squared() <= 0.000001:
		return PackedVector2Array()
	var dir := ahead.normalized()
	var perp := Vector2(-dir.y, dir.x)
	var tip := center + dir * (ONE_WAY_ARROW_LEN_PX * 0.5)
	var back := center - dir * (ONE_WAY_ARROW_LEN_PX * 0.5)
	var left := back + perp * ONE_WAY_ARROW_HALF_WIDTH_PX
	var right := back - perp * ONE_WAY_ARROW_HALF_WIDTH_PX
	return _clip_polygon_to_rect(
		PackedVector2Array([tip, left, right]), map
	)


func _draw_services(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale, _palette["road_context"])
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
	_draw_roads_context(map, scale, _palette["road_context"])
	for edge in _traffic_edges:
		var segment := _clip_segment(_to_panel(edge["a"]), _to_panel(edge["b"]), map)
		if segment.size() != 2:
			continue
		draw_line(
			segment[0], segment[1], edge["color"],
			clampf(8.0 * scale, 3.0, 10.0)
		)
	if layer_has_one_way_arrows(LAYER_TRAFFIC):
		_draw_one_way_arrows(map)


func _draw_zones(map: Rect2, scale: float) -> void:
	for cell in _zone_cells:
		var center := _to_panel(cell["center"])
		var extent := maxf(1.5, float(cell["size"]) * scale)
		var box := Rect2(center - Vector2(extent, extent) * 0.5, Vector2(extent, extent))
		var visible := box.intersection(map)
		if visible.size.x <= 0.0 or visible.size.y <= 0.0:
			continue
		draw_rect(visible, cell["color"], true)
	_draw_roads_context(map, scale, _palette["road_context_zones"])
	if layer_has_one_way_arrows(LAYER_ZONES):
		_draw_one_way_arrows(map)


func _draw_districts(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale, _palette["road_context_regions"])
	for settlement in _settlement_regions:
		_draw_district_region(
			settlement, map, scale, SETTLEMENT_OUTLINE_WIDTH
		)
	for policy in _district_policies:
		_draw_district_region(policy, map, scale, DISTRICT_OUTLINE_WIDTH)


func _draw_transit(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale, _palette["road_context_regions"])
	for segment in _transit_segments:
		var clipped := _clip_segment(
			_to_panel(segment["a"]), _to_panel(segment["b"]), map
		)
		if clipped.size() != 2:
			continue
		draw_line(
			clipped[0], clipped[1], _palette["transit_casing"],
			TRANSIT_RIBBON_CASING_PX, true
		)
		draw_line(
			clipped[0], clipped[1], segment["color"],
			TRANSIT_RIBBON_WIDTH_PX, true
		)
	var halo: Color = _palette["transit_stop_halo"]
	var outline: Color = _palette["transit_stop_outline"]
	for stop in _transit_stops:
		var center := _to_panel(stop["center"])
		_draw_clipped_circle(
			center,
			TRANSIT_STOP_RADIUS_PX + TRANSIT_STOP_HALO_PX,
			halo,
			halo,
			map
		)
		_draw_clipped_circle(
			center,
			TRANSIT_STOP_RADIUS_PX,
			stop["color"],
			outline,
			map
		)


func _draw_events(map: Rect2, scale: float) -> void:
	_draw_roads_context(map, scale, _palette["road_context_regions"])
	for marker in _event_markers:
		_draw_event_marker(marker, map)


func _event_marker_panel_polygon(marker: Dictionary) -> PackedVector2Array:
	if _view.size.x <= 0.0 or _map_rect().size.x <= 0.0:
		return PackedVector2Array()
	var map := _map_rect()
	var center_world: Vector2 = marker["center"]
	var center := _to_panel(center_world)
	if not is_finite(center.x) or not is_finite(center.y):
		return PackedVector2Array()
	var status := str(marker.get("status", "upcoming"))
	if status == "active":
		return _clip_polygon(
			_circle_points(center, EVENT_ACTIVE_RADIUS_PX, 16), map
		)
	var radius := EVENT_UPCOMING_RADIUS_PX
	return _clip_polygon(PackedVector2Array([
		center + Vector2(0.0, -radius),
		center + Vector2(radius, 0.0),
		center + Vector2(0.0, radius),
		center + Vector2(-radius, 0.0),
	]), map)


## Active events draw as filled warm circles; upcoming events draw as cool
## hollow outlined diamonds with a faint fill, both clipped to the map square.
func _draw_event_marker(marker: Dictionary, map: Rect2) -> void:
	var polygon := _event_marker_panel_polygon(marker)
	if polygon.size() < 3 or _polygon_area(polygon) <= 0.0:
		return
	var color: Color = marker.get("color", _palette["event_upcoming"])
	var status := str(marker.get("status", "upcoming"))
	if status == "active":
		draw_colored_polygon(polygon, color)
		var loop := polygon.duplicate()
		loop.append(polygon[0])
		if loop.size() >= 2:
			draw_polyline(loop, color, EVENT_OUTLINE_WIDTH, true)
		return
	var fill := Color(color.r, color.g, color.b, color.a * EVENT_UPCOMING_FILL_ALPHA)
	draw_colored_polygon(polygon, fill)
	var loop := polygon.duplicate()
	loop.append(polygon[0])
	if loop.size() >= 2:
		draw_polyline(loop, color, EVENT_OUTLINE_WIDTH, true)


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
		return _palette["traffic_over"]
	var stops: Array = _palette["traffic_stops"]
	if stops.is_empty():
		return Color.WHITE
	var value := clampf(ratio, 0.0, 1.0)
	var last := stops.size() - 1
	var scaled := value * float(last)
	var index := clampi(floori(scaled), 0, maxi(last - 1, 0))
	if last == 0:
		return stops[0] as Color
	return (stops[index] as Color).lerp(
		stops[index + 1] as Color, scaled - float(index)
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
	var kinds: Dictionary = _palette["kinds"]
	if kinds.has(kind):
		return kinds[kind]
	return kinds.get(KIND_CIVIC, CIVIC_COLOR)
