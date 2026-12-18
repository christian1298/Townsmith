extends Control

## Read-only building detail panel for a selected placement (docs/100, docs/101).
##
## The world supplies one state dictionary built from bridge reads:
## `world_placements`, `world_bulldoze_preview`, `construction_sites`, and the
## population runtime. This node never calls the bridge and never mutates world,
## construction, population, treasury, or save state. It renders name/kind,
## footprint, the D-023 phase list and progress, crew trade/headcount, material
## outstanding, next inspection, occupancy, per-network service connections
## (water, power, waste, school, clinic, police, fire), and the read-only
## Operations summary for completed homes, workplaces, service sites, and
## utility hosts.
##
## A field the current state cannot supply renders `—` plus a reason. The reason
## is a localization key from `state.missing[field]`; the panel never invents a
## value for an absent field.
##
## The panel is presentation only. `show_state` opens it, `refresh` updates an
## open panel, and `close` hides it. `focus_panel` moves pad/keyboard focus to
## the Close button; `handle_action("ui_cancel")` releases that focus. The world
## owns the Esc/B close-and-return-to-selection path.
##
## Reduced motion: `open()` runs its short fade through `UiMotion`, so the
## setting makes the reveal instant and records `last_reveal_instant`.

const UiMotion = preload("res://ui_motion.gd")
const WorldI18n = preload("res://world_i18n.gd")
const ContentI18n = preload("res://content_i18n.gd")

const PANEL_WIDTH := 392.0
const SIDE_MARGIN := 16.0
const TOP_OFFSET := 72.0
const BOTTOM_MARGIN := 128.0
const OPEN_SECONDS := 0.12
const A11Y_DESCRIPTION_MAX := 200
const A11Y_NAME_MAX := 120
const A11Y_LIVE_MAX := 120
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

## D-023 execution order. The last entry is the finished state, not a build
## phase; `phase_index` 7 and `phase` "complete" select it.
const PHASES := [
	{"code": "survey", "key": "base.ui.building_detail.phase.survey", "fallback": "Survey"},
	{"code": "foundation", "key": "base.ui.building_detail.phase.foundation", "fallback": "Foundation"},
	{"code": "structure", "key": "base.ui.building_detail.phase.structure", "fallback": "Structure"},
	{"code": "envelope", "key": "base.ui.building_detail.phase.envelope", "fallback": "Envelope"},
	{"code": "utilities", "key": "base.ui.building_detail.phase.utilities", "fallback": "Utilities"},
	{"code": "finish", "key": "base.ui.building_detail.phase.finish", "fallback": "Finish"},
	{"code": "inspection", "key": "base.ui.building_detail.phase.inspection", "fallback": "Inspection"},
	{"code": "complete", "key": "base.ui.building_detail.phase.complete", "fallback": "Complete"},
]

const TRADES := {
	"laborer": {"key": "base.ui.building_detail.trade.laborer", "fallback": "Laborer"},
	"carpenter": {"key": "base.ui.building_detail.trade.carpenter", "fallback": "Carpenter"},
	"mason": {"key": "base.ui.building_detail.trade.mason", "fallback": "Mason"},
	"steelworker": {"key": "base.ui.building_detail.trade.steelworker", "fallback": "Steelworker"},
	"electrician": {"key": "base.ui.building_detail.trade.electrician", "fallback": "Electrician"},
	"engineer": {"key": "base.ui.building_detail.trade.engineer", "fallback": "Engineer"},
}

const KIND_LABELS := {
	"residential": {"key": "base.ui.building_detail.kind.residential", "fallback": "Residential"},
	"industry": {"key": "base.ui.building_detail.kind.industry", "fallback": "Industry"},
	"civic": {"key": "base.ui.building_detail.kind.civic", "fallback": "Civic"},
}

## Fixed rows, in display order. The field id is also the `state.missing` key
## and the smoke lookup key.
const ROWS := [
	{"id": "name", "key": "base.ui.building_detail.row.name", "fallback": "Name"},
	{"id": "kind", "key": "base.ui.building_detail.row.kind", "fallback": "Kind"},
	{"id": "blueprint", "key": "base.ui.building_detail.row.blueprint", "fallback": "Blueprint"},
	{"id": "footprint", "key": "base.ui.building_detail.row.footprint", "fallback": "Footprint"},
	{"id": "phase", "key": "base.ui.building_detail.row.phase", "fallback": "Phase"},
	{"id": "progress", "key": "base.ui.building_detail.row.progress", "fallback": "Progress"},
	{"id": "build_speed", "key": "base.ui.building_detail.row.build_speed", "fallback": "Build speed"},
	{"id": "crew", "key": "base.ui.building_detail.row.crew", "fallback": "Crew"},
	{"id": "materials", "key": "base.ui.building_detail.row.materials", "fallback": "Materials"},
	{"id": "inspection", "key": "base.ui.building_detail.row.inspection", "fallback": "Next inspection"},
	{"id": "occupancy", "key": "base.ui.building_detail.row.occupancy", "fallback": "Occupancy"},
	{"id": "condition", "key": "base.ui.building_detail.row.condition", "fallback": "Condition"},
	{"id": "service_water", "key": "base.ui.building_detail.row.service_water", "fallback": "Water"},
	{"id": "service_power", "key": "base.ui.building_detail.row.service_power", "fallback": "Power"},
	{"id": "service_waste", "key": "base.ui.building_detail.row.service_waste", "fallback": "Waste"},
	{"id": "service_school", "key": "base.ui.building_detail.row.service_school", "fallback": "School"},
	{"id": "service_clinic", "key": "base.ui.building_detail.row.service_clinic", "fallback": "Clinic"},
	{"id": "service_police", "key": "base.ui.building_detail.row.service_police", "fallback": "Police"},
	{"id": "service_fire", "key": "base.ui.building_detail.row.service_fire", "fallback": "Fire"},
]

## Operations rows for completed placements (docs/100 B-100, docs/101).
## The world supplies only the role-relevant ids and raw derived values; the
## panel owns localization and never invents a missing number.
const OPERATION_ROWS := [
	{"id": "home_occupancy", "key": "base.ui.building_detail.ops.row.residents", "fallback": "Residents"},
	{"id": "home_needs", "key": "base.ui.building_detail.ops.row.needs", "fallback": "Needs"},
	{"id": "home_commute", "key": "base.ui.building_detail.ops.row.home_commute", "fallback": "Commute"},
	{"id": "workforce", "key": "base.ui.building_detail.ops.row.workforce", "fallback": "Workforce"},
	{"id": "workplace_commute", "key": "base.ui.building_detail.ops.row.workplace_commute", "fallback": "Staff commute"},
	{"id": "production", "key": "base.ui.building_detail.ops.row.production", "fallback": "Production"},
	{"id": "service_site", "key": "base.ui.building_detail.ops.row.service_site", "fallback": "Service"},
	{"id": "service_load", "key": "base.ui.building_detail.ops.row.service_load", "fallback": "Service load"},
	{"id": "utility_site", "key": "base.ui.building_detail.ops.row.utility_site", "fallback": "Utility"},
	{"id": "utility_load", "key": "base.ui.building_detail.ops.row.utility_load", "fallback": "Utility load"},
]

const UPGRADE_ROWS := [
	{"id": "tier", "key": "base.ui.building_detail.upgrade.row.tier", "fallback": "Material tier"},
	{"id": "next", "key": "base.ui.building_detail.upgrade.row.next", "fallback": "Next tier"},
	{"id": "cost", "key": "base.ui.building_detail.upgrade.row.cost", "fallback": "Upgrade cost"},
	{"id": "limits", "key": "base.ui.building_detail.upgrade.row.limits", "fallback": "Structure limits"},
]

## Read-only city-economy context rows (docs/100 B-125). The world supplies
## bridge-derived records for the owning settlement, containing district
## policy, effective policy summary, and the building's cached land value/rent;
## the panel only formats them and never invents a value for an absent row.
const CONTEXT_ROWS := [
	{"id": "settlement", "key": "base.ui.building_detail.context.row.settlement", "fallback": "Settlement"},
	{"id": "district", "key": "base.ui.building_detail.context.row.district", "fallback": "District"},
	{"id": "policy", "key": "base.ui.building_detail.context.row.policy", "fallback": "Policy"},
	{"id": "land_value", "key": "base.ui.building_detail.context.row.land_value", "fallback": "Land value"},
]

signal closed
signal repair_requested(id: int)
signal upgrade_requested(id: int, target_tier: int)

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _row_widgets: Dictionary = {}
var _row_values: Dictionary = {}
var _row_missing: Dictionary = {}
var _upgrade_widgets: Dictionary = {}
var _upgrade_values: Dictionary = {}
var _upgrade_missing: Dictionary = {}
var _upgrade_confirm_open := false
var _ops_widgets: Dictionary = {}
var _ops_values: Dictionary = {}
var _ops_missing: Dictionary = {}
var _ops_visible_ids: PackedStringArray = PackedStringArray()
var _context_widgets: Dictionary = {}
var _context_values: Dictionary = {}
var _context_missing: Dictionary = {}
var _context_visible := false

var _panel: PanelContainer
var _title: Label
var _heading: Label
var _phase_strip: Label
var _rows_box: VBoxContainer
var _ops_section: VBoxContainer
var _ops_title: Label
var _context_section: VBoxContainer
var _context_title: Label
var _upgrade_section: VBoxContainer
var _upgrade_title: Label
var _upgrade_button: Button
var _upgrade_confirm_box: VBoxContainer
var _upgrade_confirm_label: Label
var _upgrade_confirm_button: Button
var _upgrade_cancel_button: Button
var _repair_button: Button
var _repair_benefit: Label
var _close_button: Button
var _hint: Label
var _live: Label


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()
	visible = false


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _title != null:
		_apply_labels()
		_apply_state()


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "BuildingDetail"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The root is a transparent pass-through: clicks outside the card still reach
	# the world. Only the card itself stops pointer input.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.anchor_left = 0.0
	_panel.anchor_right = 0.0
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = SIDE_MARGIN
	_panel.offset_right = SIDE_MARGIN + PANEL_WIDTH
	_panel.offset_top = TOP_OFFSET
	_panel.offset_bottom = -BOTTOM_MARGIN
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.94)
	style.border_color = Color(0.98, 0.78, 0.25, 0.62)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 6)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", 18)
	_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	column.add_child(_title)

	_heading = Label.new()
	_heading.name = "Heading"
	_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_heading.add_theme_font_size_override("font_size", 14)
	column.add_child(_heading)

	_phase_strip = Label.new()
	_phase_strip.name = "PhaseStrip"
	_phase_strip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_phase_strip.add_theme_font_size_override("font_size", 11)
	_phase_strip.add_theme_color_override("font_color", Color(0.68, 0.74, 0.84))
	column.add_child(_phase_strip)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 6)
	scroll.add_child(_rows_box)

	for row_def in ROWS:
		var field := str(row_def["id"])
		var row := VBoxContainer.new()
		row.name = "Row_%s" % field
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 0)
		row.focus_mode = Control.FOCUS_NONE
		_rows_box.add_child(row)

		var line := HBoxContainer.new()
		line.name = "Line"
		line.add_theme_constant_override("separation", 8)
		row.add_child(line)

		var label := Label.new()
		label.name = "Label"
		label.custom_minimum_size = Vector2(118.0, 0.0)
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
		line.add_child(label)

		var value := Label.new()
		value.name = "Value"
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.add_theme_font_size_override("font_size", 13)
		line.add_child(value)

		var reason := Label.new()
		reason.name = "Reason"
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason.add_theme_font_size_override("font_size", 11)
		reason.add_theme_color_override("font_color", Color(0.72, 0.72, 0.66))
		reason.visible = false
		row.add_child(reason)

		_row_widgets[field] = {
			"row": row,
			"label": label,
			"value": value,
			"reason": reason,
		}
		_row_values[field] = NOT_AVAILABLE
		_row_missing[field] = false

	_build_operations_section()
	_build_context_section()

	_repair_button = Button.new()
	_repair_button.name = "Repair"
	_repair_button.focus_mode = Control.FOCUS_ALL
	_repair_button.custom_minimum_size = Vector2(0.0, 32.0)
	_repair_button.visible = false
	_repair_button.pressed.connect(_on_repair_pressed)
	column.add_child(_repair_button)

	_repair_benefit = Label.new()
	_repair_benefit.name = "RepairBenefit"
	_repair_benefit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_repair_benefit.add_theme_font_size_override("font_size", 11)
	_repair_benefit.add_theme_color_override("font_color", Color(0.72, 0.86, 0.68))
	_repair_benefit.visible = false
	column.add_child(_repair_benefit)

	_build_upgrade_section(column)

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.focus_mode = Control.FOCUS_ALL
	_close_button.custom_minimum_size = Vector2(0.0, 36.0)
	_close_button.pressed.connect(close)
	column.add_child(_close_button)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", Color(0.66, 0.72, 0.8))
	column.add_child(_hint)

	_live = Label.new()
	_live.name = "BuildingDetailLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_live)

	accessibility_name = "Building details"
	_panel.accessibility_name = "Building details"


## Read-only Operations summary for completed placements. Built once as a fixed
## superset of rows; each refresh only flips visibility and text, so the 1 Hz
## card cadence allocates no new controls.
func _build_operations_section() -> void:
	_ops_section = VBoxContainer.new()
	_ops_section.name = "OperationsSection"
	_ops_section.visible = false
	_ops_section.add_theme_constant_override("separation", 6)
	_rows_box.add_child(_ops_section)

	_ops_title = Label.new()
	_ops_title.name = "OperationsTitle"
	_ops_title.add_theme_font_size_override("font_size", 13)
	_ops_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	_ops_section.add_child(_ops_title)

	for row_def in OPERATION_ROWS:
		var field := str(row_def["id"])
		var row := VBoxContainer.new()
		row.name = "OpsRow_%s" % field
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 0)
		row.focus_mode = Control.FOCUS_NONE
		row.visible = false
		_ops_section.add_child(row)

		var line := HBoxContainer.new()
		line.name = "Line"
		line.add_theme_constant_override("separation", 8)
		row.add_child(line)

		var label := Label.new()
		label.name = "Label"
		label.custom_minimum_size = Vector2(118.0, 0.0)
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
		line.add_child(label)

		var value := Label.new()
		value.name = "Value"
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.add_theme_font_size_override("font_size", 13)
		line.add_child(value)

		var reason := Label.new()
		reason.name = "Reason"
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason.add_theme_font_size_override("font_size", 11)
		reason.add_theme_color_override("font_color", Color(0.72, 0.72, 0.66))
		reason.visible = false
		row.add_child(reason)

		_ops_widgets[field] = {
			"row": row,
			"label": label,
			"value": value,
			"reason": reason,
		}
		_ops_values[field] = NOT_AVAILABLE
		_ops_missing[field] = false


## Read-only city-economy context rows. Built once as a fixed four-row section;
## each refresh only rewrites text, visibility, and a11y properties, so the
## open-card cadence allocates no controls. Rows are focusable read-only
## buttons sharing the gold focus ring and wired into the Close button ring.
func _build_context_section() -> void:
	_context_section = VBoxContainer.new()
	_context_section.name = "ContextSection"
	_context_section.visible = false
	_context_section.add_theme_constant_override("separation", 6)
	_rows_box.add_child(_context_section)

	_context_title = Label.new()
	_context_title.name = "ContextTitle"
	_context_title.add_theme_font_size_override("font_size", 13)
	_context_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	_context_section.add_child(_context_title)

	for row_def in CONTEXT_ROWS:
		var field := str(row_def["id"])
		var row := VBoxContainer.new()
		row.name = "ContextRow_%s" % field
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 0)
		row.focus_mode = Control.FOCUS_NONE
		row.visible = false
		_context_section.add_child(row)

		var button := Button.new()
		button.name = "ContextButton_%s" % field
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.custom_minimum_size = Vector2(0.0, 24.0)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.add_theme_font_size_override("font_size", 13)
		button.add_theme_color_override("font_color", Color(0.88, 0.91, 0.95))
		button.add_theme_color_override("font_focus_color", Color(0.88, 0.91, 0.95))
		button.add_theme_color_override("font_hover_color", Color(0.88, 0.91, 0.95))
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("focus", _make_context_focus_ring())
		button.pressed.connect(_on_context_row_pressed.bind(field))
		row.add_child(button)

		var reason := Label.new()
		reason.name = "Reason"
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason.add_theme_font_size_override("font_size", 11)
		reason.add_theme_color_override("font_color", Color(0.72, 0.72, 0.66))
		reason.visible = false
		row.add_child(reason)

		_context_widgets[field] = {
			"row": row,
			"button": button,
			"reason": reason,
		}
		_context_values[field] = NOT_AVAILABLE
		_context_missing[field] = false


func _make_context_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


## Material upgrade section (D-024 tiers). It sits outside the read-only
## scroll: the rows preview the next tier, its cost, and the predicted
## max-story/height change; the Upgrade button opens an inline confirmation
## (cost + "cannot undo") that defaults focus to Cancel. Confirm emits
## `upgrade_requested`; the world owns the bridge call and the state refresh.
func _build_upgrade_section(column: VBoxContainer) -> void:
	_upgrade_section = VBoxContainer.new()
	_upgrade_section.name = "UpgradeSection"
	_upgrade_section.visible = false
	_upgrade_section.add_theme_constant_override("separation", 4)
	column.add_child(_upgrade_section)

	_upgrade_title = Label.new()
	_upgrade_title.name = "UpgradeTitle"
	_upgrade_title.add_theme_font_size_override("font_size", 13)
	_upgrade_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	_upgrade_section.add_child(_upgrade_title)

	for row_def in UPGRADE_ROWS:
		var field := str(row_def["id"])
		var row := VBoxContainer.new()
		row.name = "UpgradeRow_%s" % field
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 0)
		row.focus_mode = Control.FOCUS_NONE
		_upgrade_section.add_child(row)

		var line := HBoxContainer.new()
		line.name = "Line"
		line.add_theme_constant_override("separation", 8)
		row.add_child(line)

		var label := Label.new()
		label.name = "Label"
		label.custom_minimum_size = Vector2(118.0, 0.0)
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
		line.add_child(label)

		var value := Label.new()
		value.name = "Value"
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.add_theme_font_size_override("font_size", 13)
		line.add_child(value)

		var reason := Label.new()
		reason.name = "Reason"
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason.add_theme_font_size_override("font_size", 11)
		reason.add_theme_color_override("font_color", Color(0.72, 0.72, 0.66))
		reason.visible = false
		row.add_child(reason)

		_upgrade_widgets[field] = {
			"row": row,
			"label": label,
			"value": value,
			"reason": reason,
		}
		_upgrade_values[field] = NOT_AVAILABLE
		_upgrade_missing[field] = false

	_upgrade_button = Button.new()
	_upgrade_button.name = "Upgrade"
	_upgrade_button.focus_mode = Control.FOCUS_ALL
	_upgrade_button.custom_minimum_size = Vector2(0.0, 32.0)
	_upgrade_button.visible = false
	_upgrade_button.pressed.connect(_on_upgrade_pressed)
	_upgrade_section.add_child(_upgrade_button)

	_upgrade_confirm_box = VBoxContainer.new()
	_upgrade_confirm_box.name = "UpgradeConfirm"
	_upgrade_confirm_box.visible = false
	_upgrade_confirm_box.add_theme_constant_override("separation", 4)
	_upgrade_section.add_child(_upgrade_confirm_box)

	_upgrade_confirm_label = Label.new()
	_upgrade_confirm_label.name = "ConfirmLabel"
	_upgrade_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_upgrade_confirm_label.add_theme_font_size_override("font_size", 12)
	_upgrade_confirm_box.add_child(_upgrade_confirm_label)

	var confirm_row := HBoxContainer.new()
	confirm_row.name = "ConfirmButtons"
	confirm_row.add_theme_constant_override("separation", 6)
	_upgrade_confirm_box.add_child(confirm_row)

	_upgrade_confirm_button = Button.new()
	_upgrade_confirm_button.name = "ConfirmUpgrade"
	_upgrade_confirm_button.focus_mode = Control.FOCUS_ALL
	_upgrade_confirm_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_upgrade_confirm_button.custom_minimum_size = Vector2(0.0, 30.0)
	_upgrade_confirm_button.pressed.connect(_on_upgrade_confirm_pressed)
	confirm_row.add_child(_upgrade_confirm_button)

	_upgrade_cancel_button = Button.new()
	_upgrade_cancel_button.name = "CancelUpgrade"
	_upgrade_cancel_button.focus_mode = Control.FOCUS_ALL
	_upgrade_cancel_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_upgrade_cancel_button.custom_minimum_size = Vector2(0.0, 30.0)
	_upgrade_cancel_button.pressed.connect(_on_upgrade_cancel_pressed)
	confirm_row.add_child(_upgrade_cancel_button)


func _apply_labels() -> void:
	if _panel == null:
		return
	_title.text = _t("base.ui.building_detail.title", "Building details")
	_close_button.text = _t("base.ui.building_detail.close", "Close")
	_close_button.accessibility_name = _close_button.text
	_close_button.accessibility_description = _bounded(
		_t("base.ui.building_detail.close_desc", "Close the building details and return to the selected building."))
	_hint.text = _t("base.ui.building_detail.hint", "E focus · Esc/B close")
	_hint.accessibility_name = _hint.text
	_hint.accessibility_description = _bounded(_hint.text)
	accessibility_name = _t("base.ui.building_detail.a11y.title", "Building details")
	_panel.accessibility_name = accessibility_name
	accessibility_description = _bounded(_t(
		"base.ui.building_detail.a11y.description",
		"Read-only construction and occupancy details. E focuses; Esc or B closes."))
	_panel.accessibility_description = accessibility_description
	_title.accessibility_name = accessibility_name
	_title.accessibility_description = accessibility_description
	if _context_title != null:
		_context_title.text = _t("base.ui.building_detail.context.title", "City context")
		_context_title.accessibility_name = _bounded_name(_t(
			"base.ui.building_detail.context.a11y.title", "City context"))
		_context_title.accessibility_description = _bounded(_t(
			"base.ui.building_detail.context.a11y.description",
			"Read-only city economy context for this building."))
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		if _live.accessibility_name.is_empty():
			_live.accessibility_name = _bounded_live(_t(
				"base.ui.building_detail.context.a11y.live_name",
				"City context announcements"))
		_live.accessibility_description = _bounded_live(_t(
			"base.ui.building_detail.context.a11y.live_desc",
			"Read-only settlement, district policy, and land-value context."))


# --- state -----------------------------------------------------------------

## Replace the state and open the panel. An empty state is a no-op.
func show_state(state: Dictionary) -> bool:
	if state.is_empty():
		return false
	_state = state.duplicate(true)
	_apply_state()
	return open()


## Update an open panel. A closed panel keeps its last snapshot until opened.
func refresh(state: Dictionary) -> void:
	if state.is_empty():
		return
	_state = state.duplicate(true)
	if _open:
		_apply_state()


func get_state() -> Dictionary:
	return _state.duplicate(true)


func _apply_state() -> void:
	if _title == null:
		return
	var name_text := _text_value("name")
	var id := int(_state.get("id", -1))
	_title.text = _t("base.ui.building_detail.title", "Building details")
	_heading.text = _t("base.ui.building_detail.subtitle", "#{id} · {name}", {
		"id": _int(id) if id >= 0 else NOT_AVAILABLE,
		"name": name_text,
	})
	_heading.accessibility_name = _heading.text
	_heading.accessibility_description = _bounded(_heading.text)

	_phase_strip.text = _phase_strip_text()
	_phase_strip.accessibility_name = _t(
		"base.ui.building_detail.a11y.phases", "Construction phases")
	_phase_strip.accessibility_description = _bounded(_phase_strip.text)

	for row_def in ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _row_widgets[field]
		var label: Label = widgets["label"]
		var value_label: Label = widgets["value"]
		var reason_label: Label = widgets["reason"]
		var row: VBoxContainer = widgets["row"]
		var value := _row_text(field)
		var reason := _reason(field)
		var missing := value == NOT_AVAILABLE or value.strip_edges().is_empty()
		if missing and value.strip_edges().is_empty():
			value = NOT_AVAILABLE
		# The weather build-speed row only exists when weather is slowing the
		# site; a neutral day hides it instead of printing 100%.
		if field == "build_speed" and not _state.has("build_speed"):
			missing = true
			row.visible = false
		else:
			row.visible = true
		_row_values[field] = value
		_row_missing[field] = missing
		label.text = _t(str(row_def["key"]), str(row_def["fallback"]))
		value_label.text = value
		reason_label.text = reason
		reason_label.visible = missing and reason != ""
		row.accessibility_name = _bounded_name("%s: %s" % [label.text, value])
		row.accessibility_description = _bounded(
			reason if missing and reason != "" else row.accessibility_name)
		label.accessibility_name = _bounded_name(label.text)
		label.accessibility_description = row.accessibility_description
		value_label.accessibility_name = _bounded_name(value)
		value_label.accessibility_description = row.accessibility_description
		reason_label.accessibility_name = _bounded_name(_t(
			"base.ui.building_detail.a11y.reason", "Reason"))
		reason_label.accessibility_description = _bounded(reason)

	_apply_repair_button()
	_apply_operations()
	_apply_context()
	_apply_upgrade_section()


func _apply_operations() -> void:
	if _ops_section == null:
		return
	var ops: Dictionary = _state.get("operations", {})
	var raw_visible = ops.get("visible", [])
	var visible_ids: PackedStringArray = PackedStringArray()
	if _state.has("operations") and raw_visible is Array:
		for item in raw_visible:
			visible_ids.append(str(item))
	_ops_visible_ids = visible_ids
	if _ops_section == null:
		return
	if visible_ids.is_empty():
		_ops_section.visible = false
		for row_def in OPERATION_ROWS:
			var hidden_field := str(row_def["id"])
			var hidden_widgets: Dictionary = _ops_widgets[hidden_field]
			var hidden_row: VBoxContainer = hidden_widgets["row"]
			var hidden_reason: Label = hidden_widgets["reason"]
			hidden_row.visible = false
			hidden_reason.text = ""
			hidden_reason.visible = false
			_ops_values[hidden_field] = NOT_AVAILABLE
			_ops_missing[hidden_field] = false
		return
	_ops_section.visible = true
	_ops_title.text = _t("base.ui.building_detail.ops.title", "Operations")
	_ops_title.accessibility_name = _t(
		"base.ui.building_detail.ops.a11y.title", "Building operations")
	_ops_title.accessibility_description = _bounded(_t(
		"base.ui.building_detail.ops.a11y.description",
		"Read-only operations summary for this completed building."))
	var visible_set := {}
	for field in visible_ids:
		visible_set[field] = true
	for row_def in OPERATION_ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _ops_widgets[field]
		var label: Label = widgets["label"]
		var value_label: Label = widgets["value"]
		var reason_label: Label = widgets["reason"]
		var row: VBoxContainer = widgets["row"]
		if not visible_set.has(field):
			row.visible = false
			reason_label.text = ""
			reason_label.visible = false
			_ops_values[field] = NOT_AVAILABLE
			_ops_missing[field] = false
			continue
		row.visible = true
		var value := _operation_text(field)
		var reason := _operation_reason(field)
		var missing := value == NOT_AVAILABLE or value.strip_edges().is_empty()
		if missing and value.strip_edges().is_empty():
			value = NOT_AVAILABLE
		_ops_values[field] = value
		_ops_missing[field] = missing
		label.text = _t(str(row_def["key"]), str(row_def["fallback"]))
		value_label.text = value
		reason_label.text = reason
		reason_label.visible = missing and reason != ""
		row.accessibility_name = _bounded_name("%s: %s" % [label.text, value])
		row.accessibility_description = _bounded(
			reason if missing and reason != "" else row.accessibility_name)
		label.accessibility_name = _bounded_name(label.text)
		label.accessibility_description = row.accessibility_description
		value_label.accessibility_name = _bounded_name(value)
		value_label.accessibility_description = row.accessibility_description
		reason_label.accessibility_name = _bounded_name(_t(
			"base.ui.building_detail.a11y.reason", "Reason"))
		reason_label.accessibility_description = _bounded(reason)


func _apply_context() -> void:
	if _context_section == null:
		return
	var context = _state.get("context", {})
	var rows: Dictionary = {}
	var missing_map: Dictionary = {}
	if context is Dictionary and not (context as Dictionary).is_empty():
		var raw_rows = (context as Dictionary).get("rows", {})
		if raw_rows is Dictionary:
			rows = raw_rows
		var raw_missing = (context as Dictionary).get("missing", {})
		if raw_missing is Dictionary:
			missing_map = raw_missing
	_context_visible = not rows.is_empty() or not missing_map.is_empty()
	_context_section.visible = _context_visible
	if not _context_visible:
		for row_def in CONTEXT_ROWS:
			var field := str(row_def["id"])
			var widgets: Dictionary = _context_widgets[field]
			var row: VBoxContainer = widgets["row"]
			var button: Button = widgets["button"]
			var reason_label: Label = widgets["reason"]
			row.visible = false
			button.text = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
			reason_label.text = ""
			reason_label.visible = false
			_context_values[field] = NOT_AVAILABLE
			_context_missing[field] = false
		return
	for row_def in CONTEXT_ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _context_widgets[field]
		var row: VBoxContainer = widgets["row"]
		var button: Button = widgets["button"]
		var reason_label: Label = widgets["reason"]
		row.visible = true
		var label_text := _t(str(row_def["key"]), str(row_def["fallback"]))
		var value := _context_text(field, rows)
		var reason := _context_reason(field, missing_map, rows)
		var missing := value == NOT_AVAILABLE or value.strip_edges().is_empty()
		if missing and value.strip_edges().is_empty():
			value = NOT_AVAILABLE
		_context_values[field] = value
		_context_missing[field] = missing
		button.text = "%s: %s" % [label_text, value]
		reason_label.text = reason
		reason_label.visible = missing and reason != ""
		button.accessibility_name = _bounded_name(button.text)
		button.accessibility_description = _bounded(
			reason if missing and reason != "" else button.text)
		reason_label.accessibility_name = _bounded_name(_t(
			"base.ui.building_detail.a11y.reason", "Reason"))
		reason_label.accessibility_description = _bounded(reason)
	_wire_context_focus_ring()


func _context_text(field: String, rows: Dictionary) -> String:
	var raw = rows.get(field, null)
	if not (raw is Dictionary):
		return NOT_AVAILABLE
	var entry: Dictionary = raw
	match field:
		"settlement", "district":
			if bool(entry.get("outside", false)):
				return _t("base.ui.building_detail.context.outside", "Outside")
			var id := int(entry.get("id", -1))
			if id < 0:
				return NOT_AVAILABLE
			var name := str(entry.get("name", "")).strip_edges()
			if name == "":
				return _t("base.ui.building_detail.context.id_line", "#{id}", {
					"id": _int(id),
				})
			return _t("base.ui.building_detail.context.named_line", "{name} (#{id})", {
				"name": name,
				"id": _int(id),
			})
		"policy":
			var parts := PackedStringArray()
			var zone_kind := str(entry.get("zone_kind", ""))
			if zone_kind != "" and entry.has("zone_rate"):
				var zone_label := _t(
					"base.ui.building_detail.context.zone.%s" % zone_kind,
					zone_kind.capitalize())
				parts.append(_t(
					"base.ui.building_detail.context.zone_rate",
					"{kind} {rate}%",
					{
						"kind": zone_label,
						"rate": _int(int(entry.get("zone_rate", 100))),
					}))
			if entry.has("funding_percent"):
				parts.append(_t(
					"base.ui.building_detail.context.funding",
					"funding {percent}%",
					{"percent": _int(int(entry.get("funding_percent", 100)))}))
			if entry.has("tax_multiplier"):
				parts.append(_t(
					"base.ui.building_detail.context.tax",
					"tax ×{multiplier}",
					{"multiplier": _float(float(entry.get("tax_multiplier", 1.0)), 2)}))
			if entry.has("construction_allowed"):
				var allowed := bool(entry.get("construction_allowed", true))
				parts.append(_t(
					"base.ui.building_detail.context.construction_allowed" if allowed
						else "base.ui.building_detail.context.construction_blocked",
					"construction allowed" if allowed else "construction blocked"))
			if parts.is_empty():
				return NOT_AVAILABLE
			return " · ".join(parts)
		"land_value":
			if not entry.has("value"):
				return NOT_AVAILABLE
			var band := str(entry.get("band", "fair"))
			var band_label := _t(
				"base.ui.building_detail.context.band.%s" % band,
				{"low": "Low", "fair": "Fair", "high": "High"}.get(band, "Fair"))
			var value := _float(float(entry.get("value", 0.0)), 2)
			if entry.has("monthly_rent"):
				return _t(
					"base.ui.building_detail.context.land_line",
					"{band} · value {value} · rent {rent}/month",
					{
						"band": band_label,
						"value": value,
						"rent": _int(roundi(float(entry.get("monthly_rent", 0.0)))),
					})
			return _t(
				"base.ui.building_detail.context.land_line_no_rent",
				"{band} · value {value}",
				{"band": band_label, "value": value})
	return NOT_AVAILABLE


func _context_reason(field: String, missing_map: Dictionary, rows: Dictionary) -> String:
	var key := str(missing_map.get(field, ""))
	if key != "":
		return _bounded(_t(key, _fallback_reason(key)))
	if not rows.has(field) or _context_text(field, rows) == NOT_AVAILABLE:
		return _bounded(_t(
			"base.ui.building_detail.missing.generic",
			"No value is reported for this field in the current state."))
	return ""


func _context_button_order() -> Array:
	var controls: Array = []
	for row_def in CONTEXT_ROWS:
		var widgets: Dictionary = _context_widgets.get(str(row_def["id"]), {})
		var button = widgets.get("button", null)
		if button != null:
			controls.append(button)
	if _close_button != null:
		controls.append(_close_button)
	return controls


func _wire_context_focus_ring() -> void:
	var ring := _context_button_order()
	if ring.size() < 2:
		return
	for index in ring.size():
		var previous: Control = ring[(index - 1 + ring.size()) % ring.size()]
		var next: Control = ring[(index + 1) % ring.size()]
		(ring[index] as Control).focus_neighbor_top = previous.get_path()
		(ring[index] as Control).focus_neighbor_bottom = next.get_path()


func _on_context_row_pressed(field: String) -> void:
	if not _open:
		return
	var widgets: Dictionary = _context_widgets.get(field, {})
	var button = widgets.get("button", null)
	if button == null:
		return
	_announce_live(str((button as Button).accessibility_name))


func _announce_context_on_reveal() -> void:
	if _live == null or not _context_visible:
		return
	var parts := PackedStringArray()
	for row_def in CONTEXT_ROWS:
		var field := str(row_def["id"])
		var label_text := _t(str(row_def["key"]), str(row_def["fallback"]))
		parts.append("%s: %s" % [label_text, str(_context_values.get(field, NOT_AVAILABLE))])
	var summary := " · ".join(parts)
	_announce_live(_t(
		"base.ui.building_detail.context.a11y.live",
		"City context: {summary}",
		{"summary": summary}))


func _announce_live(text: String) -> void:
	if _live == null:
		return
	var bounded := _bounded_live(text)
	_live.text = bounded
	_live.accessibility_name = bounded
	_live.accessibility_description = bounded
	_live.accessibility_live = A11Y_LIVE_POLITE


func _apply_repair_button() -> void:
	if _repair_button == null:
		return
	var has_repair := _state.has("can_repair")
	_repair_button.visible = has_repair
	if _repair_benefit != null:
		_repair_benefit.visible = false
	if not has_repair:
		return
	var cost := float(_state.get("repair_cost", 0.0))
	var enabled := bool(_state.get("can_repair", false))
	_repair_button.disabled = not enabled
	_repair_button.text = _t(
		"base.ui.building_detail.repair.button",
		"Repair · {cost}",
		{"cost": _i18n.format_float(cost, 2)})
	_repair_button.accessibility_name = _repair_button.text
	_repair_button.accessibility_description = _t(
		"base.ui.building_detail.repair.a11y",
		"Restores this building's condition to full.",
		{})
	if _repair_benefit != null and _state.has("monthly_income_gain"):
		var gain := float(_state.get("monthly_income_gain", 0.0))
		if gain > 0.0:
			_repair_benefit.text = _t(
				"base.ui.building_detail.repair.benefit",
				"Recovers {income}/month at full efficiency",
				{"income": _format_cost(gain)})
			_repair_benefit.accessibility_name = _repair_benefit.text
			_repair_benefit.accessibility_description = _bounded(_repair_benefit.text)
			_repair_benefit.visible = true


func _on_repair_pressed() -> void:
	if not bool(_state.get("can_repair", false)):
		return
	repair_requested.emit(int(_state.get("id", -1)))


func repair_button_visible() -> bool:
	return _repair_button != null and _repair_button.visible


func repair_button_enabled() -> bool:
	return _repair_button != null and not _repair_button.disabled


func repair_button_text() -> String:
	return _repair_button.text if _repair_button != null else ""


func repair_benefit_text() -> String:
	if _repair_benefit == null or not _repair_benefit.visible:
		return ""
	return _repair_benefit.text


# --- material upgrade section ---------------------------------------------

func _apply_upgrade_section() -> void:
	if _upgrade_section == null:
		return
	var upgrade: Dictionary = _state.get("upgrade", {})
	if not _state.has("upgrade") or upgrade.is_empty():
		_upgrade_section.visible = false
		_upgrade_button.visible = false
		_reset_upgrade_confirm()
		return
	_upgrade_section.visible = true
	var available := bool(upgrade.get("available", false))
	var reason_text := _upgrade_unavailable_text(upgrade, available)

	_upgrade_title.text = _t("base.ui.building_detail.upgrade.title", "Upgrade")
	_upgrade_title.accessibility_name = _t(
		"base.ui.building_detail.upgrade.a11y.title", "Material upgrade")
	_upgrade_title.accessibility_description = _bounded(_upgrade_title.accessibility_name)

	for row_def in UPGRADE_ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _upgrade_widgets[field]
		var label: Label = widgets["label"]
		var value_label: Label = widgets["value"]
		var reason_label: Label = widgets["reason"]
		var row: VBoxContainer = widgets["row"]
		var value := _upgrade_row_text(field, upgrade)
		var missing := value == NOT_AVAILABLE or value.strip_edges().is_empty()
		if value.strip_edges().is_empty():
			value = NOT_AVAILABLE
		var reason := reason_text if missing else ""
		_upgrade_values[field] = value
		_upgrade_missing[field] = missing
		label.text = _t(str(row_def["key"]), str(row_def["fallback"]))
		value_label.text = value
		reason_label.text = reason
		reason_label.visible = missing and reason != ""
		row.accessibility_name = _bounded_name("%s: %s" % [label.text, value])
		row.accessibility_description = _bounded(
			reason if missing and reason != "" else row.accessibility_name)
		label.accessibility_name = _bounded_name(label.text)
		label.accessibility_description = row.accessibility_description
		value_label.accessibility_name = _bounded_name(value)
		value_label.accessibility_description = row.accessibility_description
		reason_label.accessibility_name = _bounded_name(_t(
			"base.ui.building_detail.a11y.reason", "Reason"))
		reason_label.accessibility_description = _bounded(reason)

	_apply_upgrade_button(upgrade, available, reason_text)


func _apply_upgrade_button(upgrade: Dictionary, available: bool, reason_text: String) -> void:
	if _upgrade_button == null:
		return
	_upgrade_button.visible = true
	_upgrade_button.disabled = not available
	var next_name := _upgrade_tier_label(str(upgrade.get("next_tier_name", "")))
	var next_tier := int(upgrade.get("next_tier", -1))
	var cost := float(upgrade.get("cost", 0.0))
	var cost_text := _format_cost(cost)
	var has_next := available and next_tier >= 0 \
		and str(upgrade.get("next_tier_name", "")).strip_edges() != ""
	if has_next:
		_upgrade_button.text = _t(
			"base.ui.building_detail.upgrade.button",
			"Upgrade to {tier} · {cost}",
			{"tier": next_name, "cost": cost_text})
		_upgrade_button.accessibility_name = _upgrade_button.text
		_upgrade_button.accessibility_description = _bounded(_t(
			"base.ui.building_detail.upgrade.a11y",
			"Upgrade this building to {tier} for {cost}. This cannot be undone.",
			{"tier": next_name, "cost": cost_text}))
	else:
		_upgrade_button.text = _t("base.ui.building_detail.upgrade.title", "Upgrade")
		_upgrade_button.accessibility_name = _upgrade_button.text
		_upgrade_button.accessibility_description = _bounded(reason_text)

	var confirm_description := ""
	if has_next:
		confirm_description = _t(
			"base.ui.building_detail.upgrade.confirm",
			"Upgrade to {tier} for {cost}. This cannot be undone.",
			{"tier": next_name, "cost": cost_text})
	_upgrade_confirm_label.text = confirm_description
	_upgrade_confirm_label.accessibility_name = _bounded(confirm_description)
	_upgrade_confirm_label.accessibility_description = _bounded(confirm_description)
	_upgrade_confirm_button.text = _t(
		"base.ui.building_detail.upgrade.confirm_button", "Confirm upgrade")
	_upgrade_confirm_button.accessibility_name = _upgrade_confirm_button.text
	_upgrade_confirm_button.accessibility_description = _bounded(_t(
		"base.ui.building_detail.upgrade.a11y",
		"Upgrade this building to {tier} for {cost}. This cannot be undone.",
		{"tier": next_name, "cost": cost_text}))
	_upgrade_cancel_button.text = _t(
		"base.ui.building_detail.upgrade.cancel_button", "Cancel")
	_upgrade_cancel_button.accessibility_name = _upgrade_cancel_button.text
	_upgrade_cancel_button.accessibility_description = _bounded(_upgrade_cancel_button.text)
	if not has_next:
		_reset_upgrade_confirm()


func _reset_upgrade_confirm() -> void:
	_upgrade_confirm_open = false
	if _upgrade_confirm_box != null:
		_upgrade_confirm_box.visible = false


func _on_upgrade_pressed() -> void:
	var upgrade: Dictionary = _state.get("upgrade", {})
	if upgrade.is_empty() or not bool(upgrade.get("available", false)):
		return
	if str(upgrade.get("next_tier_name", "")).strip_edges() == "":
		return
	_upgrade_confirm_open = true
	_upgrade_confirm_box.visible = true
	# Safe default: focus Cancel so a stray A/Enter cannot confirm a one-way
	# cost. Confirm is one Tab / D-pad Right away.
	_upgrade_cancel_button.grab_focus()


func _on_upgrade_cancel_pressed() -> void:
	_reset_upgrade_confirm()
	if _upgrade_button != null and _upgrade_button.visible and not _upgrade_button.disabled:
		_upgrade_button.grab_focus()


func _on_upgrade_confirm_pressed() -> void:
	var upgrade: Dictionary = _state.get("upgrade", {})
	if upgrade.is_empty() or not bool(upgrade.get("available", false)):
		_reset_upgrade_confirm()
		return
	var id := int(_state.get("id", -1))
	var target := int(upgrade.get("next_tier", -1))
	_reset_upgrade_confirm()
	if id >= 0 and target >= 0:
		upgrade_requested.emit(id, target)


## Cancel an open confirmation without closing the card. Returns true when a
## confirmation owned the Esc/B press.
func cancel_upgrade_confirm() -> bool:
	if not _upgrade_confirm_open:
		return false
	_on_upgrade_cancel_pressed()
	return true


func _upgrade_row_text(field: String, upgrade: Dictionary) -> String:
	var available := bool(upgrade.get("available", false))
	if field == "tier":
		var tier_name := str(upgrade.get("tier_name", "")).strip_edges()
		if tier_name == "":
			return NOT_AVAILABLE
		return _t(
			"base.ui.building_detail.upgrade.next_line",
			"{tier} · {name}",
			{
				"tier": _int(int(upgrade.get("tier", -1))),
				"name": _upgrade_tier_label(tier_name),
			})
	if not available:
		return NOT_AVAILABLE
	match field:
		"next":
			var next_name := str(upgrade.get("next_tier_name", "")).strip_edges()
			if next_name == "":
				return NOT_AVAILABLE
			return _t(
				"base.ui.building_detail.upgrade.next_line",
				"{tier} · {name}",
				{
					"tier": _int(int(upgrade.get("next_tier", -1))),
					"name": _upgrade_tier_label(next_name),
				})
		"cost":
			return _format_cost(float(upgrade.get("cost", 0.0)))
		"limits":
			return _t(
				"base.ui.building_detail.upgrade.limits_line",
				"{from_stories} → {to_stories} stories · {from_height} → {to_height} m",
				{
					"from_stories": _int(int(upgrade.get("from_max_stories", 0))),
					"to_stories": _int(int(upgrade.get("to_max_stories", 0))),
					"from_height": _float(float(upgrade.get("from_max_height_m", 0.0)), 1),
					"to_height": _float(float(upgrade.get("to_max_height_m", 0.0)), 1),
				})
	return NOT_AVAILABLE


## Canonical bridge tier name ("half-timber", "steel/glass") to its localized
## label. Unknown names pass through unchanged.
func _upgrade_tier_label(name: String) -> String:
	var slug := name.strip_edges().to_lower().replace("/", "_").replace("-", "_").replace(" ", "_")
	if slug == "":
		return name
	var key := "base.ui.tier.%s" % slug
	var label := _t(key, name)
	return label


func _upgrade_unavailable_text(upgrade: Dictionary, _available: bool) -> String:
	var code := str(upgrade.get("code", ""))
	if code == "max_tier" or code == "not_higher_tier":
		return _bounded(_t(
			"base.ui.building_detail.upgrade.max_tier",
			"Already at the highest material tier."))
	if code == "not_complete":
		return _bounded(_t(
			"base.ui.building_detail.upgrade.not_complete",
			"The building is still under construction."))
	if not upgrade.has("from_tier"):
		return _bounded(_t(
			"base.ui.building_detail.upgrade.missing.no_preview",
			"No upgrade preview is reported for this building."))
	return _bounded(_t(
		"base.ui.building_detail.upgrade.unavailable",
		"No upgrade is available for this building."))


func _format_cost(cost: float) -> String:
	return _i18n.format_float(cost, 2) if _i18n != null else "%.2f" % cost


func _row_text(field: String) -> String:
	if field == "build_speed":
		if not _state.has("build_speed"):
			return NOT_AVAILABLE
		var speed := clampf(float(_state.get("build_speed", 1.0)), 0.0, 1.0)
		return _t(
			"base.ui.building_detail.build_speed_line",
			"Weather: build speed {percent}%",
			{"percent": _int(roundi(speed * 100.0))})
	if field == "condition":
		if not _state.has("condition"):
			return NOT_AVAILABLE
		var condition := float(_state.get("condition", -1.0))
		if condition < 0.0:
			return NOT_AVAILABLE
		var condition_percent := roundi(clampf(condition, 0.0, 1.0) * 100.0)
		if _state.has("efficiency"):
			var efficiency := clampf(float(_state.get("efficiency", 1.0)), 0.0, 1.0)
			return _t(
				"base.ui.building_detail.condition_line",
				"Condition {condition}% · efficiency {efficiency}%",
				{
					"condition": _int(condition_percent),
					"efficiency": _int(roundi(efficiency * 100.0)),
				})
		return "%d%%" % condition_percent
	if field == "name":
		var value := str(_state.get("name", "")).strip_edges()
		return value if value != "" else NOT_AVAILABLE
	if field == "kind":
		var code := str(_state.get("kind", ""))
		if code == "":
			return NOT_AVAILABLE
		var entry: Dictionary = KIND_LABELS.get(code, {})
		if entry.is_empty():
			return code
		return _t(str(entry["key"]), str(entry["fallback"]))
	if field == "blueprint":
		var blueprint := str(_state.get("blueprint_id", "")).strip_edges()
		return blueprint if blueprint != "" else NOT_AVAILABLE
	if field == "footprint":
		var footprint = _state.get("footprint", [])
		if not (footprint is Array or footprint is PackedFloat32Array) or footprint.size() != 2:
			return NOT_AVAILABLE
		return "%s × %s m" % [_float(float(footprint[0]), 1), _float(float(footprint[1]), 1)]
	if field == "phase":
		var phase := str(_state.get("phase", ""))
		if phase == "":
			return NOT_AVAILABLE
		var index := _phase_index(phase)
		if index < 0:
			return phase
		if index >= PHASES.size() - 1:
			return _t("base.ui.building_detail.phase_complete", "Complete")
		return _t(
			"base.ui.building_detail.phase_line",
			"Phase {index} of {total} · {label}",
			{
				"index": _int(index + 1),
				"total": _int(PHASES.size() - 1),
				"label": _phase_label(index),
			})
	if field == "progress":
		if not _state.has("progress"):
			return NOT_AVAILABLE
		var overall := clampf(float(_state.get("progress", 0.0)), 0.0, 1.0)
		var phase_progress = _state.get("phase_progress", null)
		if phase_progress == null:
			return _t("base.ui.building_detail.progress_overall", "Overall {overall}%", {
				"overall": _int(roundi(overall * 100.0)),
			})
		return _t(
			"base.ui.building_detail.progress",
			"Overall {overall}% · this phase {phase}%",
			{
				"overall": _int(roundi(overall * 100.0)),
				"phase": _int(roundi(clampf(float(phase_progress), 0.0, 1.0) * 100.0)),
			})
	if field == "crew":
		var crew: Dictionary = _state.get("crew", {})
		if crew.is_empty():
			return NOT_AVAILABLE
		var trade := str(crew.get("trade", ""))
		if trade == "":
			return NOT_AVAILABLE
		var trade_entry: Dictionary = TRADES.get(trade, {})
		var trade_text := trade if trade_entry.is_empty() \
			else _t(str(trade_entry["key"]), str(trade_entry["fallback"]))
		return _t("base.ui.building_detail.crew_line", "{trade} · {assigned} / {required}", {
			"trade": trade_text,
			"assigned": _int(int(crew.get("assigned", 0))),
			"required": _int(int(crew.get("required", 0))),
		})
	if field == "materials":
		var materials: Dictionary = _state.get("materials", {})
		if materials.is_empty():
			return NOT_AVAILABLE
		var required := int(materials.get("required", 0))
		if required <= 0:
			return NOT_AVAILABLE
		var delivered := clampi(int(materials.get("delivered", 0)), 0, required)
		return _t(
			"base.ui.building_detail.materials_line",
			"{delivered} / {required} L delivered · {outstanding} L outstanding",
			{
				"delivered": _int(delivered),
				"required": _int(required),
				"outstanding": _int(required - delivered),
			})
	if field == "inspection":
		var inspection: Dictionary = _state.get("inspection", {})
		if inspection.is_empty():
			return NOT_AVAILABLE
		if str(inspection.get("status", "")) == "in_progress":
			return _t(
				"base.ui.building_detail.inspection_in_progress",
				"Final inspection in progress · {progress}%",
				{"progress": _int(roundi(clampf(float(inspection.get("progress", 0.0)), 0.0, 1.0) * 100.0))})
		return str(inspection.get("label", NOT_AVAILABLE))
	if field == "occupancy":
		var occupancy: Dictionary = _state.get("occupancy", {})
		if occupancy.is_empty():
			return NOT_AVAILABLE
		return _t(
			"base.ui.building_detail.occupancy_line",
			"Residents {residents}/{capacity} · jobs {workers}/{slots}",
			{
				"residents": _int(int(occupancy.get("residents", 0))),
				"capacity": _int(int(occupancy.get("resident_capacity", 0))),
				"workers": _int(int(occupancy.get("workers", 0))),
				"slots": _int(int(occupancy.get("job_slots", 0))),
			})
	if field.begins_with("service_"):
		var record = _state.get(field, null)
		if not (record is Dictionary) or not bool((record as Dictionary).get("tracked", false)):
			return NOT_AVAILABLE
		var connection: Dictionary = record
		if not bool(connection.get("covered", false)):
			return _t("base.ui.building_detail.service.not_covered", "Not covered")
		var source_name := str(connection.get("source_name", "")).strip_edges()
		var source_count := maxi(int(connection.get("source_count", 0)), 0)
		if source_count <= 1 and source_name != "":
			return _t(
				"base.ui.building_detail.service.connected_source",
				"Connected · {name}",
				{"name": source_name})
		return _t(
			"base.ui.building_detail.service.connected_count",
			"Connected · {count}",
			{"count": _int(source_count)})
	return NOT_AVAILABLE


func _content_display(key: String, fallback: String) -> String:
	if _i18n == null:
		return fallback
	var localized := ContentI18n.display(key, str(_i18n.locale()))
	return fallback if localized == key else localized


func _sites_text(sites: Dictionary, domain: String) -> String:
	var order: Array = ["school", "clinic", "fire", "police"] if domain == "service" \
		else ["water", "power"]
	var parts := PackedStringArray()
	for kind in order:
		if not sites.has(kind):
			continue
		var raw = sites.get(kind, {})
		if not (raw is Dictionary):
			continue
		var site: Dictionary = raw
		var kind_label := _content_display(
			"base.content.%s.%s" % [domain, str(kind)], str(kind).capitalize())
		parts.append(_t(
			"base.ui.building_detail.ops.site_entry",
			"{kind} · radius {radius} m · capacity {capacity}",
			{
				"kind": kind_label,
				"radius": _float(float(site.get("radius", 0.0)), 0),
				"capacity": _float(float(site.get("capacity", 0.0)), 0),
			}))
	if parts.is_empty():
		return NOT_AVAILABLE
	return " · ".join(parts)


func _operation_text(field: String) -> String:
	var ops: Dictionary = _state.get("operations", {})
	var rows: Dictionary = ops.get("rows", {})
	if not rows.has(field):
		return NOT_AVAILABLE
	var raw = rows.get(field, {})
	if not (raw is Dictionary):
		return NOT_AVAILABLE
	var data: Dictionary = raw
	match field:
		"home_occupancy":
			return _t(
				"base.ui.building_detail.ops.home_occupancy",
				"{residents} / {capacity} · {vacant} vacant",
				{
					"residents": _int(maxi(int(data.get("residents", 0)), 0)),
					"capacity": _int(maxi(int(data.get("capacity", 0)), 0)),
					"vacant": _int(maxi(int(data.get("vacant", 0)), 0)),
				})
		"home_needs":
			return _t(
				"base.ui.building_detail.ops.home_needs",
				"Food {food}% · water {water}% · rest {rest}%",
				{
					"food": _int(roundi(clampf(float(data.get("food", 0.0)), 0.0, 1.0) * 100.0)),
					"water": _int(roundi(clampf(float(data.get("water", 0.0)), 0.0, 1.0) * 100.0)),
					"rest": _int(roundi(clampf(float(data.get("rest", 0.0)), 0.0, 1.0) * 100.0)),
				})
		"home_commute":
			return _t(
				"base.ui.building_detail.ops.home_commute",
				"{workers} workers · {distance} m · {time} s",
				{
					"workers": _int(maxi(int(data.get("workers", 0)), 0)),
					"distance": _float(maxf(float(data.get("distance", 0.0)), 0.0), 0),
					"time": _float(maxf(float(data.get("time", 0.0)), 0.0), 0),
				})
		"workforce":
			return _t(
				"base.ui.building_detail.ops.workforce",
				"{workers} / {slots} assigned · {open} open",
				{
					"workers": _int(maxi(int(data.get("workers", 0)), 0)),
					"slots": _int(maxi(int(data.get("slots", 0)), 0)),
					"open": _int(maxi(int(data.get("open", 0)), 0)),
				})
		"workplace_commute":
			return _t(
				"base.ui.building_detail.ops.workplace_commute",
				"{commuters} commuting · avg {distance} m · {time} s",
				{
					"commuters": _int(maxi(int(data.get("commuters", 0)), 0)),
					"distance": _float(maxf(float(data.get("distance", 0.0)), 0.0), 0),
					"time": _float(maxf(float(data.get("time", 0.0)), 0.0), 0),
				})
		"production":
			return _operation_production_text(data)
		"service_site":
			return _sites_text(data, "service")
		"service_load":
			var kind := str(data.get("kind", ""))
			if kind == "":
				return NOT_AVAILABLE
			return _t(
				"base.ui.building_detail.ops.service_load",
				"{served} / {demand} served · {supply}% supply · {coverage}% coverage",
				{
					"served": _float(maxf(float(data.get("served", 0.0)), 0.0), 1),
					"demand": _float(maxf(float(data.get("demand", 0.0)), 0.0), 1),
					"supply": _int(roundi(clampf(float(data.get("supply", 0.0)), 0.0, 1.0) * 100.0)),
					"coverage": _int(roundi(clampf(float(data.get("coverage", 0.0)), 0.0, 1.0) * 100.0)),
				})
		"utility_site":
			return _sites_text(data, "utility")
		"utility_load":
			var parts := PackedStringArray()
			for kind in ["water", "power"]:
				if not data.has(kind):
					continue
				var raw_load = data.get(kind, {})
				if not (raw_load is Dictionary):
					continue
				var load: Dictionary = raw_load
				var kind_label := _content_display(
					"base.content.utility.%s" % str(kind), str(kind).capitalize())
				parts.append(_t(
					"base.ui.building_detail.ops.utility_entry",
					"{kind} {served}/{demand} served · {supply}% supply · {coverage}% coverage",
					{
						"kind": kind_label,
						"served": _float(maxf(float(load.get("served", 0.0)), 0.0), 1),
						"demand": _float(maxf(float(load.get("demand", 0.0)), 0.0), 1),
						"supply": _int(roundi(clampf(float(load.get("supply", 0.0)), 0.0, 1.0) * 100.0)),
						"coverage": _int(roundi(clampf(float(load.get("coverage", 0.0)), 0.0, 1.0) * 100.0)),
					}))
			if parts.is_empty():
				return NOT_AVAILABLE
			return " · ".join(parts)
	return NOT_AVAILABLE


func _operation_production_text(data: Dictionary) -> String:
	var kind := str(data.get("kind", ""))
	if kind == "":
		return NOT_AVAILABLE
	var kind_label := _content_display("base.content.industry.%s" % kind, kind.capitalize())
	var workers := maxi(int(data.get("workers", 0)), 0)
	var power := clampf(float(data.get("power", 0.0)), 0.0, 1.0)
	match kind:
		"lumberjack":
			return _t(
				"base.ui.building_detail.ops.production.lumberjack",
				"{kind} · {output} wood/day · stock {stock} wood",
				{
					"kind": kind_label,
					"output": _float(float(workers) * 8.0 * power, 1),
					"stock": _float(maxf(float(data.get("stock_wood", 0.0)), 0.0), 0),
				})
		"farm":
			return _t(
				"base.ui.building_detail.ops.production.farm",
				"{kind} · {output} food/day · stock {stock} food",
				{
					"kind": kind_label,
					"output": _float(float(workers) * 12.0 * power, 1),
					"stock": _float(maxf(float(data.get("stock_food", 0.0)), 0.0), 0),
				})
		"hunt":
			return _t(
				"base.ui.building_detail.ops.production.hunt",
				"{kind} · {food} food + {hides} hides/day · stock {food_stock}/{hides_stock}",
				{
					"kind": kind_label,
					"food": _float(float(workers) * 6.0 * power, 1),
					"hides": _float(float(workers) * 2.0 * power, 1),
					"food_stock": _float(maxf(float(data.get("stock_food", 0.0)), 0.0), 0),
					"hides_stock": _float(maxf(float(data.get("stock_hides", 0.0)), 0.0), 0),
				})
	return NOT_AVAILABLE


func _operation_reason(field: String) -> String:
	var ops: Dictionary = _state.get("operations", {})
	var missing: Dictionary = ops.get("missing", {})
	var key := str(missing.get(field, ""))
	if key != "":
		return _bounded(_t(key, _fallback_reason(key)))
	if _operation_text(field) == NOT_AVAILABLE:
		return _bounded(_t(
			"base.ui.building_detail.missing.generic",
			"No value is reported for this field in the current state."))
	return ""


func _reason(field: String) -> String:
	var missing: Dictionary = _state.get("missing", {})
	var key := str(missing.get(field, ""))
	if key != "":
		return _bounded(_t(key, _fallback_reason(key)))
	if _row_text(field) == NOT_AVAILABLE:
		return _bounded(_t(
			"base.ui.building_detail.missing.generic",
			"No value is reported for this field in the current state."))
	return ""


func _fallback_reason(key: String) -> String:
	# The table owns every key this panel emits; this path keeps a missing or
	# malformed bridge key honest instead of printing `!key!`.
	return "No value is reported for this field in the current state."


func _phase_index(phase: String) -> int:
	for index in PHASES.size():
		if str((PHASES[index] as Dictionary)["code"]) == phase:
			return index
	return -1


func _phase_label(index: int) -> String:
	if index < 0 or index >= PHASES.size():
		return NOT_AVAILABLE
	var entry: Dictionary = PHASES[index]
	return _t(str(entry["key"]), str(entry["fallback"]))


func _phase_strip_text() -> String:
	var phase := str(_state.get("phase", ""))
	var current := _phase_index(phase)
	var parts := PackedStringArray()
	for index in PHASES.size():
		var label := _phase_label(index)
		if index == current:
			parts.append("[%s]" % label)
		elif current >= 0 and index < current:
			parts.append("✓ %s" % label)
		else:
			parts.append(label)
	return " › ".join(parts)


## Text value used by `show_state`; name is the only field read before rows.
func _text_value(field: String) -> String:
	var value := _row_text(field)
	return value if value != "" else NOT_AVAILABLE


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the panel. Reduced motion makes the fade instant.
func open() -> bool:
	if _open:
		return false
	_apply_labels()
	_apply_state()
	_open = true
	visible = true
	_last_reveal_instant = UiMotion.duration(OPEN_SECONDS) <= 0.0
	if _last_reveal_instant:
		_panel.modulate.a = 1.0
	else:
		UiMotion.fade_in(_panel, OPEN_SECONDS)
	_announce_context_on_reveal()
	return true


## Hide and release focus. The world owns returning focus to the selection.
func close() -> bool:
	if not _open:
		return false
	_open = false
	visible = false
	if _live != null:
		_live.text = ""
	_reset_upgrade_confirm()
	release_focus()
	closed.emit()
	return true


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- focus/input -----------------------------------------------------------

## Focus the Close button so Tab/D-pad can reach the panel controls.
func focus_panel() -> bool:
	if not _open or not visible:
		return false
	_close_button.grab_focus()
	return focus_inside()


func focus_inside() -> bool:
	if _close_button != null and _close_button.has_focus():
		return true
	return context_has_row_focus()


## Pad up/down walks the read-only context rows and Close in one cyclic ring.
## Accept on a context row announces it politely; other controls fall through
## to the GUI/world so the card's action buttons keep their own behavior.
func handle_pad(action: String) -> bool:
	if not _open or not visible or not _context_visible:
		return false
	var ring := _context_button_order()
	if ring.size() < 2:
		return false
	var index := -1
	for i in ring.size():
		if (ring[i] as Control).has_focus():
			index = i
			break
	match action:
		"ui_up":
			var up_index := ring.size() - 1 if index < 0 else posmod(index - 1, ring.size())
			(ring[up_index] as Control).grab_focus()
			return true
		"ui_down":
			var down_index := 0 if index < 0 else posmod(index + 1, ring.size())
			(ring[down_index] as Control).grab_focus()
			return true
		"ui_accept":
			if index >= 0 and index < CONTEXT_ROWS.size():
				_on_context_row_pressed(str(CONTEXT_ROWS[index]["id"]))
				return true
	return false


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


## Esc/B while the panel owns focus releases it without closing; the world's
## Esc/B path closes the panel and returns focus to the building selection.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	if action == "ui_cancel" and _upgrade_confirm_open:
		_on_upgrade_cancel_pressed()
		return true
	if action == "ui_cancel" and focus_inside():
		release_focus()
		return true
	return false


## Move focus to the Upgrade button when the section is shown and enabled.
func focus_upgrade() -> bool:
	if not _open or not visible or _upgrade_button == null:
		return false
	if not _upgrade_button.visible or _upgrade_button.disabled:
		return false
	_upgrade_button.grab_focus()
	return _upgrade_button.has_focus()


func upgrade_focus_inside() -> bool:
	return _upgrade_button != null and (
		_upgrade_button.has_focus()
		or _upgrade_confirm_button.has_focus()
		or _upgrade_cancel_button.has_focus())


# --- smoke interface -------------------------------------------------------

func title_text() -> String:
	return _title.text if _title != null else ""


func heading_text() -> String:
	return _heading.text if _heading != null else ""


func phase_strip_text() -> String:
	return _phase_strip.text if _phase_strip != null else ""


func close_text() -> String:
	return _close_button.text if _close_button != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func row_value(field: String) -> String:
	return str(_row_values.get(field, NOT_AVAILABLE))


func row_reason(field: String) -> String:
	var widgets: Dictionary = _row_widgets.get(field, {})
	var reason: Label = widgets.get("reason", null)
	return str(reason.text) if reason != null else ""


func row_missing(field: String) -> bool:
	return bool(_row_missing.get(field, false))


func row_order() -> PackedStringArray:
	var fields := PackedStringArray()
	for row_def in ROWS:
		fields.append(str(row_def["id"]))
	return fields


# --- operations smoke interface -------------------------------------------

func operations_visible() -> bool:
	return _ops_section != null and _ops_section.visible


func operations_title_text() -> String:
	return _ops_title.text if _ops_title != null else ""


func operations_order() -> PackedStringArray:
	return _ops_visible_ids


func operation_value(field: String) -> String:
	return str(_ops_values.get(field, NOT_AVAILABLE))


func operation_reason(field: String) -> String:
	var widgets: Dictionary = _ops_widgets.get(field, {})
	var reason: Label = widgets.get("reason", null)
	return str(reason.text) if reason != null else ""


func operation_missing(field: String) -> bool:
	return bool(_ops_missing.get(field, false))


# --- context smoke interface ---------------------------------------------

func context_visible() -> bool:
	return _context_visible and _context_section != null and _context_section.visible


func context_title_text() -> String:
	return _context_title.text if _context_title != null else ""


func context_order() -> PackedStringArray:
	var fields := PackedStringArray()
	for row_def in CONTEXT_ROWS:
		fields.append(str(row_def["id"]))
	return fields


func context_value(field: String) -> String:
	return str(_context_values.get(field, NOT_AVAILABLE))


func context_reason(field: String) -> String:
	var widgets: Dictionary = _context_widgets.get(field, {})
	var reason: Label = widgets.get("reason", null)
	return str(reason.text) if reason != null else ""


func context_missing(field: String) -> bool:
	return bool(_context_missing.get(field, false))


func context_has_row_focus() -> bool:
	for row_def in CONTEXT_ROWS:
		var widgets: Dictionary = _context_widgets.get(str(row_def["id"]), {})
		var button = widgets.get("button", null)
		if button != null and (button as Button).has_focus():
			return true
	return false


func context_focused_row() -> String:
	for row_def in CONTEXT_ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _context_widgets.get(field, {})
		var button = widgets.get("button", null)
		if button != null and (button as Button).has_focus():
			return field
	return ""


func focus_context_first() -> bool:
	if not _open or not visible or not _context_visible:
		return false
	var widgets: Dictionary = _context_widgets.get(str(CONTEXT_ROWS[0]["id"]), {})
	var button = widgets.get("button", null)
	if button == null:
		return false
	(button as Button).grab_focus()
	return (button as Button).has_focus()


func focus_context_row(field: String) -> bool:
	if not _open or not visible or not _context_visible:
		return false
	var widgets: Dictionary = _context_widgets.get(field, {})
	var button = widgets.get("button", null)
	if button == null:
		return false
	(button as Button).grab_focus()
	return (button as Button).has_focus()


func context_focus_style_present() -> bool:
	if _context_widgets.is_empty():
		return false
	var widgets: Dictionary = _context_widgets.get(str(CONTEXT_ROWS[0]["id"]), {})
	var button = widgets.get("button", null)
	return button != null and (button as Button).has_theme_stylebox_override("focus")


func context_focus_neighbors_ok() -> bool:
	for row_def in CONTEXT_ROWS:
		var widgets: Dictionary = _context_widgets.get(str(row_def["id"]), {})
		var button = widgets.get("button", null)
		if button == null or (button as Button).focus_neighbor_top.is_empty() \
				or (button as Button).focus_neighbor_bottom.is_empty():
			return false
	return true


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func live_level() -> int:
	return int(_live.accessibility_live) if _live != null else 0


# --- upgrade smoke interface ----------------------------------------------

func upgrade_section_visible() -> bool:
	return _upgrade_section != null and _upgrade_section.visible


func upgrade_title_text() -> String:
	return _upgrade_title.text if _upgrade_title != null else ""


func upgrade_row_order() -> PackedStringArray:
	var fields := PackedStringArray()
	for row_def in UPGRADE_ROWS:
		fields.append(str(row_def["id"]))
	return fields


func upgrade_row_value(field: String) -> String:
	return str(_upgrade_values.get(field, NOT_AVAILABLE))


func upgrade_row_reason(field: String) -> String:
	var widgets: Dictionary = _upgrade_widgets.get(field, {})
	var reason: Label = widgets.get("reason", null)
	return str(reason.text) if reason != null else ""


func upgrade_row_missing(field: String) -> bool:
	return bool(_upgrade_missing.get(field, false))


func upgrade_button_visible() -> bool:
	return _upgrade_button != null and _upgrade_button.visible


func upgrade_button_enabled() -> bool:
	return _upgrade_button != null and _upgrade_button.visible and not _upgrade_button.disabled


func upgrade_button_text() -> String:
	return _upgrade_button.text if _upgrade_button != null else ""


func upgrade_button_a11y() -> Dictionary:
	if _upgrade_button == null:
		return {"name": "", "description": ""}
	return {
		"name": str(_upgrade_button.accessibility_name),
		"description": str(_upgrade_button.accessibility_description),
	}


func upgrade_confirm_open() -> bool:
	return _upgrade_confirm_open and _upgrade_confirm_box != null and _upgrade_confirm_box.visible


func upgrade_confirm_text() -> String:
	return _upgrade_confirm_label.text if _upgrade_confirm_label != null else ""


func upgrade_confirm_button_text() -> String:
	return _upgrade_confirm_button.text if _upgrade_confirm_button != null else ""


func upgrade_cancel_button_text() -> String:
	return _upgrade_cancel_button.text if _upgrade_cancel_button != null else ""


## Simulate the player pressing the Upgrade button. A disabled button opens
## nothing and returns false.
func press_upgrade() -> bool:
	if _upgrade_button == null or not _upgrade_button.visible or _upgrade_button.disabled:
		return false
	_on_upgrade_pressed()
	return _upgrade_confirm_open


func confirm_upgrade() -> bool:
	if not _upgrade_confirm_open:
		return false
	_on_upgrade_confirm_pressed()
	return true


func cancel_upgrade() -> bool:
	if not _upgrade_confirm_open:
		return false
	_on_upgrade_cancel_pressed()
	return not _upgrade_confirm_open


func context_snapshot_rows() -> Array:
	var rows: Array = []
	for row_def in CONTEXT_ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _context_widgets.get(field, {})
		var button = widgets.get("button", null)
		var label_text := _t(str(row_def["key"]), str(row_def["fallback"]))
		rows.append({
			"id": field,
			"label": label_text,
			"value": context_value(field),
			"missing": context_missing(field),
			"reason": context_reason(field),
			"name": (button as Button).accessibility_name if button != null else "",
			"description": (button as Button).accessibility_description if button != null else "",
		})
	return rows


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for row_def in ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _row_widgets.get(field, {})
		var row: VBoxContainer = widgets.get("row", null)
		rows.append({
			"id": field,
			"value": row_value(field),
			"missing": row_missing(field),
			"reason": row_reason(field),
			"name": row.accessibility_name if row != null else "",
			"description": row.accessibility_description if row != null else "",
		})
	var upgrade_rows: Array = []
	for row_def in UPGRADE_ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _upgrade_widgets.get(field, {})
		var row: VBoxContainer = widgets.get("row", null)
		upgrade_rows.append({
			"id": field,
			"value": upgrade_row_value(field),
			"missing": upgrade_row_missing(field),
			"reason": upgrade_row_reason(field),
			"name": row.accessibility_name if row != null else "",
			"description": row.accessibility_description if row != null else "",
		})
	var ops_rows: Array = []
	for row_def in OPERATION_ROWS:
		var field := str(row_def["id"])
		if not _ops_visible_ids.has(field):
			continue
		var widgets: Dictionary = _ops_widgets.get(field, {})
		var row: VBoxContainer = widgets.get("row", null)
		ops_rows.append({
			"id": field,
			"value": operation_value(field),
			"missing": operation_missing(field),
			"reason": operation_reason(field),
			"name": row.accessibility_name if row != null else "",
			"description": row.accessibility_description if row != null else "",
		})
	return {
		"title": {
			"name": accessibility_name,
			"description": accessibility_description,
		},
		"heading": {
			"name": _heading.accessibility_name if _heading != null else "",
			"description": _heading.accessibility_description if _heading != null else "",
		},
		"close": {
			"name": _close_button.accessibility_name if _close_button != null else "",
			"description": _close_button.accessibility_description if _close_button != null else "",
		},
		"rows": rows,
		"operations": {
			"visible": operations_visible(),
			"title": {
				"name": _ops_title.accessibility_name if _ops_title != null else "",
				"description": _ops_title.accessibility_description if _ops_title != null else "",
			},
			"rows": ops_rows,
		},
		"context": {
			"visible": context_visible(),
			"title": {
				"name": _context_title.accessibility_name if _context_title != null else "",
				"description": _context_title.accessibility_description if _context_title != null else "",
			},
			"rows": context_snapshot_rows(),
			"live": {
				"name": _live.accessibility_name if _live != null else "",
				"description": _live.accessibility_description if _live != null else "",
				"text": _live.text if _live != null else "",
				"level": int(_live.accessibility_live) if _live != null else 0,
			},
		},
		"upgrade": {
			"visible": upgrade_section_visible(),
			"title": {
				"name": _upgrade_title.accessibility_name if _upgrade_title != null else "",
				"description": (
					_upgrade_title.accessibility_description if _upgrade_title != null else ""),
			},
			"rows": upgrade_rows,
			"button": upgrade_button_a11y(),
			"confirm": {
				"name": (
					_upgrade_confirm_label.accessibility_name
					if _upgrade_confirm_label != null else ""),
				"description": (
					_upgrade_confirm_label.accessibility_description
					if _upgrade_confirm_label != null else ""),
				"confirm_button": (
					_upgrade_confirm_button.accessibility_name
					if _upgrade_confirm_button != null else ""),
				"cancel_button": (
					_upgrade_cancel_button.accessibility_name
					if _upgrade_cancel_button != null else ""),
			},
		},
	}


# --- helpers ---------------------------------------------------------------

func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback.format(params)
	return value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


func _bounded_name(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_NAME_MAX:
		return trimmed.substr(0, A11Y_NAME_MAX).strip_edges()
	return trimmed


func _bounded_live(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_LIVE_MAX:
		return trimmed.substr(0, A11Y_LIVE_MAX).strip_edges()
	return trimmed


func _int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _float(value: float, decimals: int) -> String:
	return _i18n.format_float(value, decimals) if _i18n != null else str(value)
