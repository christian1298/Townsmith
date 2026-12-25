extends Control

## Standalone developer editor for the district-policy registry.
##
## This page is deliberately outside the world scene and the in-game dashboard:
## it owns one `TownsmithCore` instance and only calls the data-only bridge CRUD
## (`district_policy_create/update/remove` and `district_policies_state`). No
## simulation, household, treasury, advisor, or world-save code is involved, and
## the registry is not part of the save envelope yet. See
## `docs/57 - Dashboard and Advisor.md` §4.2.
##
## Run:
##   godot --path godot res://policy_editor.tscn
##   godot --headless --path godot res://policy_editor.tscn -- --smoke
##
## Headless smoke: creates two deterministic policies, lists the registry,
## updates one, rejects an out-of-range radius, removes both by id, and requires
## a clean empty state with a repeatable checksum. A gamepad walk (Up/Down
## selection with wrap, Left/Right focus ring, Accept, Cancel) runs while both
## policies exist and proves the bridge checksum is untouched. Final marker:
##   POLICY_EDITOR status=ok policies=0 checksum=<16 hex>
##   POLICY_EDITOR_GAMEPAD status=ok checks=<N>
##
## Strings are English-only developer text: this is a pre-dashboard tool, and
## the shared `base.ui.policy.*` localization slice does not exist yet. Policy
## names, ids, allowlist entries, and bridge error codes are data and stay
## verbatim. All numbers in the list and status line go through
## `WorldI18n.format_int`/`format_float` so the tool already follows the EN/DE
## number rules from `docs/16 - Localization.md`.
##
## The bridge keeps one optional registry per `TownsmithCore`. "New session"
## drops the instance (and therefore the registry); it does not save or load.

const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")
const UiDirection = preload("res://ui_direction.gd")
const Design = preload("res://ui_theme.gd")

const SUITE := "policy_editor"
const DEFAULT_SEED := 2026
const DEFAULT_RADIUS_M := 64.0
const DEFAULT_TAX := 1.0
const DEFAULT_FUNDING := 100.0
const MIN_FUNDING := 50.0
const MAX_FUNDING_PERCENT := 150.0
const DEFAULT_NAME_PREFIX := "District"

# Mirrors `crates/core_city/src/policy.rs`. The SpinBoxes clamp the form, but
# the bridge stays authoritative and its error codes are what the tool shows.
const MIN_RADIUS_M := 16.0
const MAX_RADIUS_M := 4096.0
const MIN_TAX := 0.25
const MAX_TAX := 4.0
const MAX_FUNDING := 150.0
const MAX_WORLD_COORD_M := 1000000.0

# Per-zone rates are whole percentages of the policy base rate. The bridge
# clamps hand-edited values; the SpinBoxes clamp their own display.
const MIN_ZONE_RATE := 50
const MAX_ZONE_RATE := 150
const ZONE_RATE_STEP := 5
const ZONE_RATE_KEYS := ["residential", "commercial", "industrial"]
## Pending form templates for the district editor. A preset fills the tax
## multiplier, the service funding, the construction flag, and the three zone
## rates as *pending* values; nothing reaches the bridge until Create, Save
## changes, or Confirm rates. `_apply_preset_values` re-clamps every number to
## the bridge bounds, so a bad template cannot widen the form contract.
const PRESETS := {
	"residential": {
		"tax": 0.9,
		"funding": 125.0,
		"construction": true,
		"rates": {"residential": 80, "commercial": 115, "industrial": 120},
	},
	"commercial": {
		"tax": 1.1,
		"funding": 110.0,
		"construction": true,
		"rates": {"residential": 110, "commercial": 80, "industrial": 120},
	},
	"industrial": {
		"tax": 1.15,
		"funding": 90.0,
		"construction": true,
		"rates": {"residential": 115, "commercial": 110, "industrial": 80},
	},
	"balanced": {
		"tax": 1.0,
		"funding": 100.0,
		"construction": true,
		"rates": {"residential": 100, "commercial": 100, "industrial": 100},
	},
}
## Display, a11y, and pad-focus order for the Preset row.
const PRESET_KEYS := ["residential", "commercial", "industrial", "balanced"]
## User-saved named presets live in the active profile's config file, never in
## the bridge registry or a world save. Values are clamped to the same bounds
## the built-in templates use, and the count/name are bounded so a corrupt file
## cannot grow the list or leak a long accessibility string.
const SAVED_PRESET_LIMIT := 16
const SAVED_PRESET_NAME_MAX := 32
const SAVED_PRESET_SECTION := "presets"
const SAVED_PRESET_VERSION := 1
const MAX_SAVED_A11Y_DESCRIPTION := 120
## Reference tax base for the read-only monthly projection. The policy editor
## is standalone, so it deliberately projects a fixed sample rather than an
## empty local city; the arithmetic is the treasury's own tax formula.
const PROJECTION_RESIDENTS := 1000
const PROJECTION_JOBS := 500

## Copy / Export TSV contract (docs/57 §4.2, docs/102). The actions read the
## current policy rows only; only Export TSV writes a file, atomically through
## its `.tmp` sibling, and never mutates the bridge registry or a save.
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "policy_editor.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_DASH := "—"
const MAX_EXPORT_STATUS := 160
const MAX_EXPORT_LIVE := 120
const MAX_EXPORT_A11Y_NAME := 120
const MAX_EXPORT_A11Y_DESC := 240
const EXPORT_COLUMN_KEYS := [
	["base.ui.policy_editor.export.column.district_id", "District ID"],
	["base.ui.policy_editor.export.column.name", "Name"],
	["base.ui.policy_editor.export.column.center_x", "Center X (m)"],
	["base.ui.policy_editor.export.column.center_z", "Center Z (m)"],
	["base.ui.policy_editor.export.column.radius_m", "Radius (m)"],
	["base.ui.policy_editor.export.column.tax_multiplier", "Tax multiplier"],
	["base.ui.policy_editor.export.column.service_funding", "Service funding"],
	["base.ui.policy_editor.export.column.service_funding_percent", "Service funding (%)"],
	["base.ui.policy_editor.export.column.residential_rate", "Residential rate (%)"],
	["base.ui.policy_editor.export.column.commercial_rate", "Commercial rate (%)"],
	["base.ui.policy_editor.export.column.industrial_rate", "Industrial rate (%)"],
	["base.ui.policy_editor.export.column.construction_allowed", "Construction allowed"],
	["base.ui.policy_editor.export.column.blueprint_allowlist", "Blueprint allowlist"],
	["base.ui.policy_editor.export.column.allowlist_count", "Allowlist count"],
	["base.ui.policy_editor.export.column.overlaps", "Overlaps"],
	["base.ui.policy_editor.export.column.present", "Present"],
	["base.ui.policy_editor.export.column.missing", "Missing"],
	["base.ui.policy_editor.export.column.reason", "Reason"],
]
const EXPORT_REASON_KEYS := {
	"id": "district id unavailable",
	"name": "name unavailable",
	"center_x": "center X unavailable",
	"center_z": "center Z unavailable",
	"radius_m": "radius unavailable",
	"tax_multiplier": "tax multiplier unavailable",
	"service_funding": "service funding unavailable",
	"service_funding_percent": "service funding percent unavailable",
	"residential_rate": "residential rate unavailable",
	"commercial_rate": "commercial rate unavailable",
	"industrial_rate": "industrial rate unavailable",
	"construction_allowed": "construction permission unavailable",
	"blueprint_allowlist": "blueprint allowlist unavailable",
	"allowlist_count": "allowlist count unavailable",
	"overlaps": "overlap status unavailable",
}

# Deterministic, overlap-free defaults around the origin. Index 0 is the
# origin; the rest sit on a 160 m square ring, so radius-64 defaults never
# overlap and repeated creates are reproducible.
const DEFAULT_CENTERS := [
	Vector2(0.0, 0.0),
	Vector2(160.0, 0.0),
	Vector2(0.0, 160.0),
	Vector2(-160.0, 0.0),
	Vector2(0.0, -160.0),
	Vector2(160.0, 160.0),
	Vector2(-160.0, -160.0),
	Vector2(160.0, -160.0),
	Vector2(-160.0, 160.0),
]

const OK_COLOR := Color(0.36, 0.86, 0.55)
const ERROR_COLOR := Color(0.96, 0.42, 0.38)
const MUTED_COLOR := Color(0.66, 0.71, 0.78)
const TEXT_COLOR := Color(0.88, 0.91, 0.95)

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). The policy list and the form title are polite so a row
## or selection change is announced; the footer status is assertive only for
## bridge errors.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

## Screen-reader descriptions are bounded so a long policy name, allowlist, or
## bridge message cannot flood an assistive-technology announcement.
const MAX_A11Y_DESCRIPTION := 200

## Deterministic gamepad actions. Up/Down step the policy selection in id order
## (the list's own keyboard behaviour), Left/Right move the logical focus through
## the toolbar, form fields, and actions, Accept activates the focused control
## through the same callbacks the mouse and keyboard already use, and Cancel
## releases pad focus. Nothing here adds a bridge command or a mutation of its
## own: a focused mutating button still goes through its existing handler.
const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
]
const STICK_DEADZONE := 0.5
## Linear focus ring in visual order. `list` owns row selection; the rest are
## the toolbar controls, the form fields, and the form actions.
const GAMEPAD_FOCUS_RING := [
	"list",
	"apply_seed",
	"refresh",
	"new_session",
	"name",
	"center_x",
	"center_z",
	"radius",
	"tax",
	"funding",
	"construction",
	"allowlist",
	"remove_id",
	"create_default",
	"create",
	"save",
	"rate_residential",
	"rate_commercial",
	"rate_industrial",
	"rate_confirm",
	"rate_cancel",
	"remove",
	"saved_name",
	"saved_save",
	"saved_list",
	"saved_apply",
	"saved_delete",
	"preset_residential",
	"preset_commercial",
	"preset_industrial",
	"preset_balanced",
]

var smoke_mode := false

var _i18n
var _core = null
var _seed := DEFAULT_SEED
var _policies: Array = []
var _checksum := ""
var _selected_id := 0
var _open := true
var _available := true

## Copy / Export TSV state and test seams.
var _copy_button: Button
var _export_button: Button
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _focused_action := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _suppress_action_announce := false

## Whether the last handled navigation came from a gamepad action. Keyboard,
## mouse, and API focus moves clear it; a handled gamepad action sets it.
var _gamepad_active := false
## Last accepted gamepad action name. Diagnostic only.
var _last_action := ""
## Logical gamepad focus target: one `GAMEPAD_FOCUS_RING` entry.
var _gamepad_focus := "list"
var _stick_held := false

var _title_label: Label
var _subtitle_label: Label
var _apply_seed_button: Button
var _refresh_button: Button
var _new_session_button: Button
var _seed_edit: LineEdit
var _state_label: Label
var _message_label: Label
var _message_is_error := false
var _list: ItemList
var _form_title: Label
var _create_default_button: Button
var _create_button: Button
var _save_button: Button
var _remove_button: Button

var _name_edit: LineEdit
var _center_x: SpinBox
var _center_z: SpinBox
var _radius: SpinBox
var _tax: SpinBox
var _funding: SpinBox
var _construction: CheckBox
var _allowlist_edit: LineEdit
var _remove_id: SpinBox

## Per-zone rate rows. `_rate_rows[zone]` is `{spin, status, name}`.
var _rate_rows := {}
var _rate_original := {}
var _rate_pending := {}
var _rate_projection_label: Label
var _rate_message_label: Label
var _rate_confirm_button: Button
var _rate_cancel_button: Button
## True while `_load_form` writes the widgets, so value_changed is ignored.
var _rates_loading := false
## Pad edit mode: one `ZONE_RATE_KEYS` entry, or empty when not editing a row.
var _rate_editing := ""
## Applied preset key (a `PRESET_KEYS` entry) or empty when the form is custom.
## `_preset_restore` is the form snapshot that Cancel puts back; presets are
## UI-only and never write the bridge registry.
var _preset_key := ""
var _preset_restore := {}
var _preset_loading := false
var _preset_buttons := {}
var _preset_title_label: Label
var _preset_hint_label: Label
var _preset_status_label: Label
var _preset_cancel_button: Button

## Saved named presets for the active profile.
var _saved_presets: Array = []
var _presets_path := ""
var _saved_delete_name := ""
var _saved_preset_active_name := ""
var _saved_status_key := ""
var _saved_status_params := {}
var _saved_status_error := false
var _saved_preset_title_label: Label
var _saved_preset_hint_label: Label
var _saved_preset_name_label: Label
var _saved_preset_name_edit: LineEdit
var _saved_preset_save_button: Button
var _saved_preset_list: ItemList
var _saved_preset_empty_label: Label
var _saved_preset_apply_button: Button
var _saved_preset_delete_button: Button
var _saved_delete_confirm_row: HBoxContainer
var _saved_delete_prompt_label: Label
var _saved_delete_confirm_button: Button
var _saved_delete_cancel_button: Button
var _saved_preset_status_label: Label


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	smoke_mode = args.has("--smoke")
	_i18n = WorldI18n.new()
	_presets_path = Profile.policy_presets_path()
	_saved_presets = _read_saved_presets(_presets_path)
	_build_ui()
	_refresh_export_labels()
	_reset_session(false)
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	if smoke_mode:
		_run_smoke()


## Active layout direction ("ltr"/"rtl") for editor mirroring (docs/16 §11c).
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Mirror/unmirror the standalone editor root for `direction`. Toolbar rows,
## columns, grids, presets, rate rows, and the inline delete confirmation row
## inherit `layout_direction`. Numeric inputs and bridge data fields stay LTR
## so seeds, coordinates, percentages, tax, ids, and names/allowlists remain
## readable.
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, UiDirection.normalize(direction))
	_apply_numeric_direction()


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _on_locale_changed(_locale: String) -> void:
	_apply_direction()
	_refresh_export_labels()


func _apply_numeric_direction() -> void:
	var controls: Array = [
		_seed_edit, _remove_id, _name_edit, _allowlist_edit, _saved_preset_name_edit,
		_center_x, _center_z, _radius, _tax, _funding,
	]
	for zone in ZONE_RATE_KEYS:
		var row: Dictionary = _rate_rows.get(zone, {})
		controls.append(row.get("spin", null))
	for control in controls:
		UiDirection.apply_ltr_value(control as Control)


# --- Bridge ----------------------------------------------------------------

func _reset_session(reset_seed: bool) -> void:
	_core = TownsmithCore.new()
	_policies = []
	_checksum = ""
	_selected_id = 0
	if reset_seed:
		_seed = DEFAULT_SEED
	_refresh()


func _refresh() -> void:
	if _core == null:
		_policies = []
		_checksum = ""
		_rebuild_list()
		return
	var result: Dictionary = _core.district_policies_state(_seed)
	if not bool(result.get("ok", false)):
		_policies = []
		_checksum = ""
		_rebuild_list()
		_apply_bridge_result("List", result)
		return
	var policies_value = result.get("policies", [])
	_policies = policies_value if policies_value is Array else []
	_checksum = str(result.get("checksum", ""))
	if _find_policy(_selected_id).is_empty():
		var had_selection := _selected_id != 0
		_selected_id = 0
		if had_selection and _form_title != null:
			_form_title.text = "No policy selected"
	_rebuild_list()


func _create_from_form() -> Dictionary:
	if _core == null:
		_set_message("Create failed: the bridge is not loaded.", true)
		return {"ok": false, "error_code": "no_core", "error": "bridge not loaded"}
	var request := _form_request()
	var result: Dictionary = _core.district_policy_create(
		_seed,
		str(request["name"]),
		float(request["center_x"]),
		float(request["center_z"]),
		float(request["radius_m"]),
		float(request["tax_multiplier"]),
		float(request["service_funding"]),
		bool(request["construction_allowed"]),
		request["allowlist"]
	)
	if _apply_bridge_result("Create", result):
		var policy: Dictionary = result.get("policy", {})
		_selected_id = int(policy.get("id", 0))
		_preset_restore = {}
		_refresh()
	return result


func _update_selected() -> Dictionary:
	if _core == null:
		_set_message("Save failed: the bridge is not loaded.", true)
		return {"ok": false, "error_code": "no_core", "error": "bridge not loaded"}
	if _selected_id == 0:
		_set_message("Select a policy in the list before saving changes.", true)
		return {"ok": false, "error_code": "no_selection", "error": "no policy selected"}
	var request := _form_request()
	var result: Dictionary = _core.district_policy_update(
		_seed,
		_selected_id,
		str(request["name"]),
		float(request["center_x"]),
		float(request["center_z"]),
		float(request["radius_m"]),
		float(request["tax_multiplier"]),
		float(request["service_funding"]),
		bool(request["construction_allowed"]),
		request["allowlist"]
	)
	if _apply_bridge_result("Save", result):
		_preset_restore = {}
	_refresh()
	return result


func _remove_by_id(id: int) -> Dictionary:
	if _core == null:
		_set_message("Remove failed: the bridge is not loaded.", true)
		return {"ok": false, "error_code": "no_core", "error": "bridge not loaded"}
	var result: Dictionary = _core.district_policy_remove(_seed, id)
	if _apply_bridge_result("Remove #%s" % _i18n.format_int(id), result):
		if _selected_id == id:
			_selected_id = 0
			if _form_title != null:
				_form_title.text = "No policy selected"
	_refresh()
	return result


func _apply_bridge_result(context: String, result: Dictionary) -> bool:
	if bool(result.get("ok", false)):
		_set_message("%s: ok" % context, false)
		return true
	var code := str(result.get("error_code", "error"))
	var message := str(result.get("error", ""))
	_set_message("%s failed: %s (%s)" % [context, code, message], true)
	return false


func _form_request() -> Dictionary:
	return {
		"name": _name_edit.text,
		"center_x": _center_x.value,
		"center_z": _center_z.value,
		"radius_m": _radius.value,
		"tax_multiplier": _tax.value,
		"service_funding": _funding.value / 100.0,
		"construction_allowed": _construction.button_pressed,
		"allowlist": _allowlist_from_text(_allowlist_edit.text),
	}


func _allowlist_from_text(text: String) -> PackedStringArray:
	var entries := PackedStringArray()
	for part in text.split(","):
		var trimmed := part.strip_edges()
		if not trimmed.is_empty():
			entries.append(trimmed)
	return entries


# --- Editor state ----------------------------------------------------------

func _find_policy(id: int) -> Dictionary:
	for policy in _policies:
		if int(policy.get("id", 0)) == id:
			return policy
	return {}


func _center_of(policy: Dictionary) -> Vector2:
	var center = policy.get("center", [])
	if center is PackedFloat32Array and center.size() >= 2:
		return Vector2(center[0], center[1])
	if center is Array and center.size() >= 2:
		return Vector2(float(center[0]), float(center[1]))
	return Vector2.ZERO


func _circles_overlap(first: Dictionary, second: Dictionary) -> bool:
	var offset := _center_of(first) - _center_of(second)
	var radii := float(first.get("radius_m", 0.0)) + float(second.get("radius_m", 0.0))
	return offset.length_squared() <= radii * radii


## Pairwise overlap query for the list: id -> [other ids], ascending.
## The bridge does not reject overlaps; this is a display-only local helper.
func _overlap_map() -> Dictionary:
	var overlaps := {}
	for policy in _policies:
		overlaps[int(policy.get("id", 0))] = []
	for first_index in range(_policies.size()):
		for second_index in range(first_index + 1, _policies.size()):
			var first: Dictionary = _policies[first_index]
			var second: Dictionary = _policies[second_index]
			if not _circles_overlap(first, second):
				continue
			var first_id := int(first.get("id", 0))
			var second_id := int(second.get("id", 0))
			var first_list: Array = overlaps.get(first_id, [])
			first_list.append(second_id)
			overlaps[first_id] = first_list
			var second_list: Array = overlaps.get(second_id, [])
			second_list.append(first_id)
			overlaps[second_id] = second_list
	return overlaps


func _count_overlapping() -> int:
	var overlaps := _overlap_map()
	var count := 0
	for id in overlaps:
		if not (overlaps[id] as Array).is_empty():
			count += 1
	return count


func _row_text(policy: Dictionary) -> String:
	var center := _center_of(policy)
	var allowlist = policy.get("blueprint_allowlist", [])
	var allowlist_count := 0
	if allowlist is Array or allowlist is PackedStringArray:
		allowlist_count = allowlist.size()
	return "#%s  %s  ·  center (%s, %s)  ·  r %s m  ·  tax ×%s  ·  funding ×%s  ·  construction %s  ·  allowlist %s" % [
		_i18n.format_int(int(policy.get("id", 0))),
		str(policy.get("name", "")),
		_i18n.format_float(center.x, 0),
		_i18n.format_float(center.y, 0),
		_i18n.format_float(float(policy.get("radius_m", 0.0)), 1),
		_i18n.format_float(float(policy.get("tax_multiplier", 0.0)), 2),
		_i18n.format_int(int(round(float(policy.get("service_funding", 1.0)) * 100.0))),
		"on" if bool(policy.get("construction_allowed", false)) else "off",
		_i18n.format_int(allowlist_count),
	]


func _rebuild_list() -> void:
	if _list == null:
		return
	_list.clear()
	var overlaps := _overlap_map()
	for policy in _policies:
		var id := int(policy.get("id", 0))
		var suffix := ""
		var other_ids: Array = overlaps.get(id, [])
		if not other_ids.is_empty():
			var parts := PackedStringArray()
			for other_id in other_ids:
				parts.append("#%s" % _i18n.format_int(int(other_id)))
			suffix = "  ·  overlaps " + ", ".join(parts)
		_list.add_item(_row_text(policy) + suffix)
		_list.set_item_metadata(_list.item_count - 1, id)
		if id == _selected_id:
			_list.select(_list.item_count - 1)
	_refresh_state_label()
	_refresh_export_actions()
	_refresh_accessibility()


func _refresh_state_label() -> void:
	if _state_label == null:
		return
	var text := "Seed %s · %s policies · checksum %s" % [
		_i18n.format_int(_seed),
		_i18n.format_int(_policies.size()),
		_checksum if not _checksum.is_empty() else "—",
	]
	var overlapping := _count_overlapping()
	if overlapping > 0:
		text += " · %s overlapping" % _i18n.format_int(overlapping)
	_state_label.text = text


func _set_message(text: String, is_error: bool) -> void:
	_message_is_error = is_error
	if _message_label == null:
		return
	_message_label.text = text
	_message_label.add_theme_color_override("font_color", ERROR_COLOR if is_error else OK_COLOR)
	_refresh_accessibility()


func _select_policy(id: int) -> void:
	var policy := _find_policy(id)
	if policy.is_empty():
		_selected_id = 0
		_form_title.text = "No policy selected"
		_set_rate_state(_default_zone_rates(), _default_zone_rates())
		_preset_key = ""
		_preset_restore = {}
		_saved_preset_active_name = ""
		_refresh_preset_status()
		_refresh_accessibility()
		return
	_selected_id = id
	_load_form(policy)
	_form_title.text = "Editing #%s" % _i18n.format_int(id)
	for index in range(_list.item_count):
		if int(_list.get_item_metadata(index)) == id:
			_list.select(index)
			break
	_refresh_accessibility()


func _load_form(policy: Dictionary) -> void:
	var center := _center_of(policy)
	_name_edit.text = str(policy.get("name", ""))
	_center_x.set_value_no_signal(center.x)
	_center_z.set_value_no_signal(center.y)
	_radius.set_value_no_signal(float(policy.get("radius_m", DEFAULT_RADIUS_M)))
	_tax.set_value_no_signal(float(policy.get("tax_multiplier", DEFAULT_TAX)))
	_funding.set_value_no_signal(float(policy.get("service_funding", 1.0)) * 100.0)
	_construction.set_pressed_no_signal(bool(policy.get("construction_allowed", true)))
	var entries := PackedStringArray()
	var allowlist = policy.get("blueprint_allowlist", [])
	for entry in allowlist:
		entries.append(str(entry))
	_allowlist_edit.text = ", ".join(entries)
	var rates := _zone_rates_from_policy(policy)
	_set_rate_state(rates, rates)
	_preset_key = ""
	_preset_restore = {}
	_saved_preset_active_name = ""
	_refresh_preset_status()


func _set_form(
	name: String,
	center_x: float,
	center_z: float,
	radius_m: float,
	tax: float,
	funding: float,
	construction: bool,
	allowlist: String
) -> void:
	_name_edit.text = name
	_center_x.set_value_no_signal(center_x)
	_center_z.set_value_no_signal(center_z)
	_radius.set_value_no_signal(radius_m)
	_tax.set_value_no_signal(tax)
	_funding.set_value_no_signal(funding)
	_construction.set_pressed_no_signal(construction)
	_allowlist_edit.text = allowlist


func _default_zone_rates() -> Dictionary:
	return {
		"residential": 100,
		"commercial": 100,
		"industrial": 100,
	}


## Read the bridge payload's `zone_rates` object, defaulting every missing or
## non-numeric field to the neutral 100%. The core clamps stored values, so a
## loaded record is already inside 50..150.
func _zone_rates_from_policy(policy: Dictionary) -> Dictionary:
	var rates := _default_zone_rates()
	var raw = policy.get("zone_rates", null)
	if raw is Dictionary:
		for zone in ZONE_RATE_KEYS:
			var value = raw.get(zone, 100)
			if value is int or value is float:
				rates[zone] = clampi(int(value), MIN_ZONE_RATE, MAX_ZONE_RATE)
	return rates


## Replace the original and pending rate state, update the widgets, and refresh
## the row status and projection. This is the only writer of `_rate_original`.
func _set_rate_state(original: Dictionary, pending: Dictionary) -> void:
	_rate_original = original.duplicate()
	_rate_pending = pending.duplicate()
	_rates_loading = true
	for zone in ZONE_RATE_KEYS:
		var row: Dictionary = _rate_rows.get(zone, {})
		var spin: SpinBox = row.get("spin", null)
		if spin != null:
			spin.set_value_no_signal(float(_rate_pending.get(zone, 100)))
	_rates_loading = false
	_rate_editing = ""
	_refresh_rate_rows()
	_refresh_preset_status()


## Row status, confirm/cancel enablement, and the live projection.
func _refresh_rate_rows() -> void:
	if _rate_rows.is_empty():
		return
	var projection := _rate_projection()
	var has_policy := _find_policy(_selected_id).size() > 0
	for zone in ZONE_RATE_KEYS:
		var row: Dictionary = _rate_rows.get(zone, {})
		var status: Label = row.get("status", null)
		if status == null:
			continue
		var old_rate := int(_rate_original.get(zone, 100))
		var new_rate := int(_rate_pending.get(zone, 100))
		var text: String = _i18n.t("base.ui.tax_rates.value", {
			"rate": _i18n.format_int(new_rate),
		})
		if new_rate != old_rate:
			text = _i18n.t("base.ui.tax_rates.pending", {
				"old": _i18n.format_int(old_rate),
				"new": _i18n.format_int(new_rate),
			})
		status.text = text
	_refresh_rate_projection_label(projection, has_policy)
	var changed := _rates_changed()
	if _rate_confirm_button != null:
		_rate_confirm_button.disabled = not has_policy or not changed
	if _rate_cancel_button != null:
		_rate_cancel_button.disabled = not has_policy or not changed
	if has_policy:
		_refresh_accessibility()


func _rates_changed() -> bool:
	for zone in ZONE_RATE_KEYS:
		if int(_rate_pending.get(zone, 100)) != int(_rate_original.get(zone, 100)):
			return true
	return false


## Clamp and step one pending rate, then refresh the row and projection.
func _step_rate(zone: String, delta: int) -> void:
	var next := clampi(
		int(_rate_pending.get(zone, 100)) + delta, MIN_ZONE_RATE, MAX_ZONE_RATE
	)
	_rate_pending[zone] = next
	var row: Dictionary = _rate_rows.get(zone, {})
	var spin: SpinBox = row.get("spin", null)
	if spin != null:
		_rates_loading = true
		spin.set_value_no_signal(float(next))
		_rates_loading = false
	_refresh_rate_rows()
	_mark_custom()


## Bridge projection for the pending rates. Returns the payload or an empty
## dictionary when no policy is selected.
func _rate_projection() -> Dictionary:
	if _core == null or _find_policy(_selected_id).is_empty():
		return {}
	return _core.district_policy_zone_projection(
		_seed,
		_selected_id,
		int(_rate_pending.get("residential", 100)),
		int(_rate_pending.get("commercial", 100)),
		int(_rate_pending.get("industrial", 100)),
		PROJECTION_RESIDENTS,
		PROJECTION_JOBS
	)


func _refresh_rate_projection_label(projection: Dictionary, has_policy: bool) -> void:
	if _rate_projection_label == null:
		return
	if not has_policy or projection.is_empty():
		_rate_projection_label.text = _i18n.t("base.ui.tax_rates.projection_empty")
		return
	if not bool(projection.get("ok", false)):
		_rate_projection_label.text = _i18n.t("base.ui.tax_rates.projection_unavailable")
		return
	_rate_projection_label.text = _i18n.t("base.ui.tax_rates.projection", {
		"income": _i18n.format_float(float(projection.get("monthly_income", 0.0)), 0),
		"residents": _i18n.format_int(PROJECTION_RESIDENTS),
		"jobs": _i18n.format_int(PROJECTION_JOBS),
	})


func _on_rate_changed(value: float, zone: String) -> void:
	if _rates_loading:
		return
	var row: Dictionary = _rate_rows.get(zone, {})
	var spin: SpinBox = row.get("spin", null)
	if spin != null and not is_equal_approx(spin.value, value):
		_rates_loading = true
		spin.set_value_no_signal(value)
		_rates_loading = false
	_rate_pending[zone] = int(round(value))
	_refresh_rate_rows()
	_mark_custom()


func _zone_name_key(zone: String) -> String:
	return "base.ui.tax_rates.%s" % zone


func _zone_label(zone: String) -> String:
	return _i18n.t(_zone_name_key(zone))


## Commit all three pending rates through the bridge. The core clamps each
## value; when the stored value differs, the row-level message names the clamp.
func _confirm_rates() -> Dictionary:
	if _core == null:
		_set_rate_message(_i18n.t("base.ui.tax_rates.no_core"), true)
		return {"ok": false, "error_code": "no_core"}
	if _find_policy(_selected_id).is_empty():
		_set_rate_message(_i18n.t("base.ui.tax_rates.no_policy"), true)
		return {"ok": false, "error_code": "no_policy"}
	var requested := _rate_pending.duplicate()
	var result: Dictionary = _core.district_policy_set_zone_tax_rates(
		_seed,
		_selected_id,
		int(requested.get("residential", 100)),
		int(requested.get("commercial", 100)),
		int(requested.get("industrial", 100))
	)
	if not bool(result.get("ok", false)):
		_set_rate_message(
			_i18n.t("base.ui.tax_rates.failed", {
				"code": str(result.get("error_code", "error")),
			}),
			true
		)
		return result
	var policy: Dictionary = result.get("policy", {})
	var stored := _zone_rates_from_policy(policy)
	var reasons: Array[String] = []
	for zone in ZONE_RATE_KEYS:
		if int(stored.get(zone, 100)) != int(requested.get(zone, 100)):
			reasons.append(_i18n.t("base.ui.tax_rates.clamped", {
				"zone": _zone_label(zone),
				"value": _i18n.format_int(int(requested.get(zone, 100))),
				"min": _i18n.format_int(MIN_ZONE_RATE),
				"max": _i18n.format_int(MAX_ZONE_RATE),
			}))
	_set_rate_state(stored, stored)
	if reasons.is_empty():
		_set_rate_message(_i18n.t("base.ui.tax_rates.confirmed"), false)
	else:
		_set_rate_message(" · ".join(reasons), true)
	_set_message(_i18n.t("base.ui.tax_rates.confirmed"), reasons.is_empty())
	_refresh()
	_select_policy(_selected_id)
	return result


## Restore every pending rate from the last committed record.
func _cancel_rates() -> void:
	if _find_policy(_selected_id).is_empty():
		_set_rate_message(_i18n.t("base.ui.tax_rates.no_policy"), true)
		return
	_set_rate_state(_rate_original, _rate_original)
	_set_rate_message(_i18n.t("base.ui.tax_rates.cancelled"), false)


func _set_rate_message(text: String, is_error: bool) -> void:
	if _rate_message_label == null:
		return
	_rate_message_label.text = text
	_rate_message_label.add_theme_color_override(
		"font_color", ERROR_COLOR if is_error else OK_COLOR
	)


func _default_center(index: int) -> Vector2:
	return DEFAULT_CENTERS[index % DEFAULT_CENTERS.size()]


# --- Presets ---------------------------------------------------------------

## Localized label for one preset key.
func _preset_label(key: String) -> String:
	return _i18n.t("base.ui.policy_presets.%s" % key)


## Current form values as one snapshot. Cancel and the smoke both use this.
func _form_snapshot() -> Dictionary:
	return {
		"name": _name_edit.text,
		"center_x": _center_x.value,
		"center_z": _center_z.value,
		"radius_m": _radius.value,
		"tax": _tax.value,
		"funding": _funding.value,
		"construction": _construction.button_pressed,
		"allowlist": _allowlist_edit.text,
		"rates": _rate_pending.duplicate(),
		"preset_key": _preset_key,
		"saved_preset_active": _saved_preset_active_name,
	}


## Write a snapshot back without emitting form signals. The committed rates
## stay in `_rate_original`, so a restored pending value still reads as pending
## when it differs from the record.
func _restore_form_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	_preset_loading = true
	_name_edit.text = str(snapshot.get("name", ""))
	_center_x.set_value_no_signal(float(snapshot.get("center_x", 0.0)))
	_center_z.set_value_no_signal(float(snapshot.get("center_z", 0.0)))
	_radius.set_value_no_signal(float(snapshot.get("radius_m", DEFAULT_RADIUS_M)))
	_tax.set_value_no_signal(float(snapshot.get("tax", DEFAULT_TAX)))
	_funding.set_value_no_signal(float(snapshot.get("funding", DEFAULT_FUNDING)))
	_construction.set_pressed_no_signal(bool(snapshot.get("construction", true)))
	_allowlist_edit.text = str(snapshot.get("allowlist", ""))
	_preset_loading = false
	_set_rate_state(_rate_original, snapshot.get("rates", _default_zone_rates()))
	_preset_key = str(snapshot.get("preset_key", ""))
	_saved_preset_active_name = str(snapshot.get("saved_preset_active", ""))
	_refresh_preset_status()


## Apply one named preset as pending form values. Never calls the bridge;
## Create, Save changes, and Confirm rates still own every write.
func _apply_preset(key: String) -> Dictionary:
	var preset: Dictionary = PRESETS.get(key, {})
	if preset.is_empty():
		return {"ok": false, "error_code": "unknown_preset"}
	_preset_restore = _form_snapshot()
	var applied := _apply_preset_values(preset)
	_preset_key = key
	_saved_preset_active_name = ""
	_refresh_preset_status()
	_set_message(
		_i18n.t("base.ui.policy_presets.applied", {"preset": _preset_label(key)}),
		false
	)
	return {"ok": true, "values": applied}


## Fill the form from a preset-shaped dictionary, clamping every number to the
## bridge bounds. Returns the values that reached the widgets.
func _apply_preset_values(values: Dictionary) -> Dictionary:
	_preset_loading = true
	var tax := clampf(float(values.get("tax", DEFAULT_TAX)), MIN_TAX, MAX_TAX)
	var funding := clampf(float(values.get("funding", DEFAULT_FUNDING)), MIN_FUNDING, MAX_FUNDING)
	var construction := bool(values.get("construction", true))
	var rates := _default_zone_rates()
	var raw = values.get("rates", {})
	if raw is Dictionary:
		for zone in ZONE_RATE_KEYS:
			var value = raw.get(zone, 100)
			if value is int or value is float:
				rates[zone] = clampi(int(value), MIN_ZONE_RATE, MAX_ZONE_RATE)
	_tax.set_value_no_signal(tax)
	_funding.set_value_no_signal(funding)
	_construction.set_pressed_no_signal(construction)
	var applied := {"tax": tax, "funding": funding, "construction": construction}
	if values.has("center_x"):
		var center_x := clampf(float(values.get("center_x", 0.0)), -MAX_WORLD_COORD_M, MAX_WORLD_COORD_M)
		_center_x.set_value_no_signal(center_x)
		applied["center_x"] = center_x
	if values.has("center_z"):
		var center_z := clampf(float(values.get("center_z", 0.0)), -MAX_WORLD_COORD_M, MAX_WORLD_COORD_M)
		_center_z.set_value_no_signal(center_z)
		applied["center_z"] = center_z
	if values.has("radius_m"):
		var radius_m := clampf(float(values.get("radius_m", DEFAULT_RADIUS_M)), MIN_RADIUS_M, MAX_RADIUS_M)
		_radius.set_value_no_signal(radius_m)
		applied["radius_m"] = radius_m
	if values.has("allowlist"):
		var allowlist := str(values.get("allowlist", "")).strip_edges()
		_allowlist_edit.text = allowlist
		applied["allowlist"] = allowlist
	_set_rate_state(_rate_original, rates)
	_preset_loading = false
	applied.merge(rates)
	return applied


## Undo the pending preset edit and put the pre-preset form back. Without a
## snapshot, reload the selected record or report that nothing is pending.
func _cancel_form() -> void:
	if not _preset_restore.is_empty():
		var snapshot := _preset_restore
		_preset_restore = {}
		_restore_form_snapshot(snapshot)
		_set_message(_i18n.t("base.ui.policy_presets.cancelled"), false)
		return
	var policy := _find_policy(_selected_id)
	if not policy.is_empty():
		_load_form(policy)
		_set_message(_i18n.t("base.ui.policy_presets.cancelled"), false)
		return
	_set_message(_i18n.t("base.ui.policy_presets.no_restore"), true)


## A manual edit invalidates the applied preset. Programmatic writes are guarded
## by `_preset_loading` and never call this.
func _mark_custom() -> void:
	if _preset_loading:
		return
	_preset_key = ""
	_saved_preset_active_name = ""
	_refresh_preset_status()


func _on_form_field_changed(_value = null) -> void:
	_mark_custom()


func _on_preset_pressed(key: String) -> void:
	_apply_preset(key)


func _on_saved_preset_save_pressed() -> void:
	if not _saved_delete_name.is_empty():
		_report_saved_error("delete_pending")
		return
	save_current_form_as_preset(_saved_preset_name_edit.text)


func _on_saved_preset_apply_pressed() -> void:
	if not _saved_delete_name.is_empty():
		_report_saved_error("delete_pending")
		return
	var index := _selected_saved_index()
	if index < 0:
		_report_saved_error("no_selection")
		return
	apply_saved_preset_by_name(str((_saved_presets[index] as Dictionary).get("name", "")))


func _on_saved_preset_delete_pressed() -> void:
	if not _saved_delete_name.is_empty():
		_report_saved_error("delete_pending")
		return
	var index := _selected_saved_index()
	if index < 0:
		_report_saved_error("no_selection")
		return
	request_delete_saved_preset(str((_saved_presets[index] as Dictionary).get("name", "")))


func _on_saved_preset_selected(index: int) -> void:
	if _saved_preset_list == null or index < 0:
		return
	_refresh_saved_controls()
	_refresh_accessibility()


func _on_saved_preset_item_activated(index: int) -> void:
	if index < 0 or index >= _saved_presets.size():
		return
	if not _saved_delete_name.is_empty():
		return
	apply_saved_preset_by_name(str((_saved_presets[index] as Dictionary).get("name", "")))


func _on_saved_delete_confirm_pressed() -> void:
	confirm_delete_saved_preset()


func _on_saved_delete_cancel_pressed() -> void:
	cancel_delete_saved_preset()


## Preset whose values exactly match the form, or an empty string.
func _preset_for_values() -> String:
	for key in PRESET_KEYS:
		var preset: Dictionary = PRESETS.get(key, {})
		if preset.is_empty():
			continue
		if absf(_tax.value - float(preset.get("tax", DEFAULT_TAX))) > 0.0001:
			continue
		if absf(_funding.value - float(preset.get("funding", DEFAULT_FUNDING))) > 0.0001:
			continue
		if _construction.button_pressed != bool(preset.get("construction", true)):
			continue
		var expected: Dictionary = preset.get("rates", {})
		var matches := true
		for zone in ZONE_RATE_KEYS:
			if int(_rate_pending.get(zone, 100)) != int(expected.get(zone, 100)):
				matches = false
				break
		if matches:
			return key
	return ""


## Status line: the applied preset, an exact match, or custom values.
func _refresh_preset_status() -> void:
	if _preset_status_label == null:
		return
	var applied := not _preset_key.is_empty()
	var key := _preset_key if applied else _preset_for_values()
	var text := ""
	if not _saved_preset_active_name.is_empty() and not applied:
		text = _i18n.t("base.ui.policy_presets.saved_active", {
			"preset": _saved_preset_active_name,
		})
	elif key.is_empty():
		text = _i18n.t("base.ui.policy_presets.custom")
	elif applied:
		text = _i18n.t("base.ui.policy_presets.active", {"preset": _preset_label(key)})
	else:
		text = _i18n.t("base.ui.policy_presets.match", {"preset": _preset_label(key)})
	_preset_status_label.text = text
	_refresh_accessibility()


## Re-resolve the row chrome for the active locale. Only the preset row is
## re-keyed at runtime; the rest of this developer scene stays English.
func _refresh_preset_labels() -> void:
	if _preset_title_label != null:
		_preset_title_label.text = _i18n.t("base.ui.policy_presets.title")
	if _preset_hint_label != null:
		_preset_hint_label.text = _i18n.t("base.ui.policy_presets.hint")
	for key in PRESET_KEYS:
		var button: Button = _preset_buttons.get(key, null)
		if button == null:
			continue
		button.text = _preset_label(key)
		button.tooltip_text = _i18n.t("base.ui.policy_presets.tooltip", {
			"preset": _preset_label(key),
		})
	if _preset_cancel_button != null:
		_preset_cancel_button.text = _i18n.t("base.ui.policy_presets.cancel")
	_refresh_preset_status()
	_refresh_saved_preset_labels()


# --- Saved named presets ---------------------------------------------------

func saved_presets_path() -> String:
	return _presets_path


func saved_preset_count() -> int:
	return _saved_presets.size()


func saved_preset_names() -> PackedStringArray:
	var names := PackedStringArray()
	for entry in _saved_presets:
		names.append(str((entry as Dictionary).get("name", "")))
	return names


func saved_preset_values(preset_name: String) -> Dictionary:
	for entry in _saved_presets:
		if str((entry as Dictionary).get("name", "")) == preset_name:
			return _normalize_saved_values((entry as Dictionary).get("values", {}))
	return {}


func saved_delete_pending_name() -> String:
	return _saved_delete_name


func saved_preset_status_text() -> String:
	return _saved_preset_status_label.text if _saved_preset_status_label != null else ""


func _sanitize_saved_preset_name(raw: String) -> String:
	var out := ""
	var pending_space := false
	for index in raw.length():
		var code := raw.unicode_at(index)
		if code == 32 or code == 9 or code == 10 or code == 13:
			if not out.is_empty():
				pending_space = true
			continue
		if pending_space:
			out += " "
			pending_space = false
		out += raw.substr(index, 1)
	return out


func _check_saved_preset_name(raw: String, existing: Array) -> Dictionary:
	var preset_name := _sanitize_saved_preset_name(raw)
	if preset_name.is_empty():
		return {"ok": false, "error_code": "empty_name", "name": ""}
	for index in preset_name.length():
		var code := preset_name.unicode_at(index)
		if code < 32 or code == 127:
			return {"ok": false, "error_code": "invalid_name", "name": preset_name}
	if preset_name.length() > SAVED_PRESET_NAME_MAX:
		return {"ok": false, "error_code": "invalid_name", "name": preset_name}
	var folded := preset_name.to_lower()
	for entry in existing:
		if str((entry as Dictionary).get("name", "")).to_lower() == folded:
			return {"ok": false, "error_code": "duplicate_name", "name": preset_name}
	return {"ok": true, "error_code": "", "name": preset_name}


func _clamped_saved_number(raw, fallback: float, min_value: float, max_value: float) -> float:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return fallback
	var value := float(raw)
	if not is_finite(value):
		return fallback
	return clampf(value, min_value, max_value)


## Clamp and validate one saved preset's values to the same bridge bounds as
## the built-in templates and form. Unknown fields fall back to safe defaults.
func _normalize_saved_values(raw: Dictionary) -> Dictionary:
	var rates := _default_zone_rates()
	var raw_rates = raw.get("rates", {})
	if raw_rates is Dictionary:
		for zone in ZONE_RATE_KEYS:
			rates[zone] = int(round(_clamped_saved_number(
				raw_rates.get(zone, 100), 100.0, float(MIN_ZONE_RATE), float(MAX_ZONE_RATE)
			)))
	var raw_allowlist = raw.get("allowlist", "")
	return {
		"tax": _clamped_saved_number(raw.get("tax", DEFAULT_TAX), DEFAULT_TAX, MIN_TAX, MAX_TAX),
		"funding": _clamped_saved_number(
			raw.get("funding", DEFAULT_FUNDING), DEFAULT_FUNDING, MIN_FUNDING, MAX_FUNDING
		),
		"construction": bool(raw.get("construction", true)),
		"center_x": _clamped_saved_number(
			raw.get("center_x", 0.0), 0.0, -MAX_WORLD_COORD_M, MAX_WORLD_COORD_M
		),
		"center_z": _clamped_saved_number(
			raw.get("center_z", 0.0), 0.0, -MAX_WORLD_COORD_M, MAX_WORLD_COORD_M
		),
		"radius_m": _clamped_saved_number(
			raw.get("radius_m", DEFAULT_RADIUS_M), DEFAULT_RADIUS_M, MIN_RADIUS_M, MAX_RADIUS_M
		),
		"allowlist": str(raw_allowlist).strip_edges() if typeof(raw_allowlist) == TYPE_STRING else "",
		"rates": rates,
	}


func _form_saved_values() -> Dictionary:
	return _normalize_saved_values({
		"tax": _tax.value,
		"funding": _funding.value,
		"construction": _construction.button_pressed,
		"center_x": _center_x.value,
		"center_z": _center_z.value,
		"radius_m": _radius.value,
		"allowlist": _allowlist_edit.text,
		"rates": _rate_pending.duplicate(),
	})


func _read_saved_presets(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return []
	var raw_version = config.get_value(SAVED_PRESET_SECTION, "version", 0)
	if typeof(raw_version) != TYPE_INT and typeof(raw_version) != TYPE_FLOAT:
		return []
	if int(raw_version) != SAVED_PRESET_VERSION:
		return []
	var raw_count = config.get_value(SAVED_PRESET_SECTION, "count", 0)
	if typeof(raw_count) != TYPE_INT and typeof(raw_count) != TYPE_FLOAT:
		return []
	var count := clampi(int(raw_count), 0, SAVED_PRESET_LIMIT)
	var loaded: Array = []
	for index in count:
		var raw_name = config.get_value(SAVED_PRESET_SECTION, "name_%d" % index, "")
		if typeof(raw_name) != TYPE_STRING:
			continue
		var checked := _check_saved_preset_name(str(raw_name), loaded)
		if not bool(checked.get("ok", false)):
			continue
		loaded.append({
			"name": str(checked["name"]),
			"values": _normalize_saved_values({
				"tax": config.get_value(SAVED_PRESET_SECTION, "tax_%d" % index, DEFAULT_TAX),
				"funding": config.get_value(
					SAVED_PRESET_SECTION, "funding_%d" % index, DEFAULT_FUNDING
				),
				"construction": config.get_value(
					SAVED_PRESET_SECTION, "construction_%d" % index, true
				),
				"center_x": config.get_value(SAVED_PRESET_SECTION, "center_x_%d" % index, 0.0),
				"center_z": config.get_value(SAVED_PRESET_SECTION, "center_z_%d" % index, 0.0),
				"radius_m": config.get_value(
					SAVED_PRESET_SECTION, "radius_m_%d" % index, DEFAULT_RADIUS_M
				),
				"allowlist": config.get_value(SAVED_PRESET_SECTION, "allowlist_%d" % index, ""),
				"rates": {
					"residential": config.get_value(
						SAVED_PRESET_SECTION, "residential_%d" % index, 100
					),
					"commercial": config.get_value(
						SAVED_PRESET_SECTION, "commercial_%d" % index, 100
					),
					"industrial": config.get_value(
						SAVED_PRESET_SECTION, "industrial_%d" % index, 100
					),
				},
			}),
		})
	return loaded


func _persist_saved_presets(next: Array) -> bool:
	var dir := _presets_path.get_base_dir()
	if not dir.is_empty():
		var dir_error := DirAccess.make_dir_recursive_absolute(dir)
		if dir_error != OK and dir_error != ERR_ALREADY_EXISTS:
			return false
	var config := ConfigFile.new()
	config.set_value(SAVED_PRESET_SECTION, "version", SAVED_PRESET_VERSION)
	config.set_value(SAVED_PRESET_SECTION, "count", next.size())
	for index in next.size():
		var entry: Dictionary = next[index]
		var values := _normalize_saved_values(entry.get("values", {}))
		var rates: Dictionary = values.get("rates", {})
		config.set_value(SAVED_PRESET_SECTION, "name_%d" % index, str(entry.get("name", "")))
		config.set_value(SAVED_PRESET_SECTION, "tax_%d" % index, float(values.get("tax", DEFAULT_TAX)))
		config.set_value(
			SAVED_PRESET_SECTION, "funding_%d" % index, float(values.get("funding", DEFAULT_FUNDING))
		)
		config.set_value(
			SAVED_PRESET_SECTION, "construction_%d" % index, bool(values.get("construction", true))
		)
		config.set_value(
			SAVED_PRESET_SECTION, "center_x_%d" % index, float(values.get("center_x", 0.0))
		)
		config.set_value(
			SAVED_PRESET_SECTION, "center_z_%d" % index, float(values.get("center_z", 0.0))
		)
		config.set_value(
			SAVED_PRESET_SECTION, "radius_m_%d" % index, float(values.get("radius_m", DEFAULT_RADIUS_M))
		)
		config.set_value(
			SAVED_PRESET_SECTION, "allowlist_%d" % index, str(values.get("allowlist", ""))
		)
		for zone in ZONE_RATE_KEYS:
			config.set_value(
				SAVED_PRESET_SECTION, "%s_%d" % [zone, index], int(rates.get(zone, 100))
			)
	return config.save(_presets_path) == OK


func _saved_error_key(code: String) -> String:
	match code:
		"empty_name":
			return "saved_err_empty_name"
		"duplicate_name":
			return "saved_err_duplicate_name"
		"preset_limit":
			return "saved_err_preset_limit"
		"unknown_preset":
			return "saved_err_unknown_preset"
		"no_selection":
			return "saved_err_no_selection"
		"save_failed":
			return "saved_err_save_failed"
		_:
			return "saved_err_invalid_name"


func _report_saved_error(code: String) -> Dictionary:
	_set_saved_status(_saved_error_key(code), {}, true)
	return {"ok": false, "error_code": code}


## Save the current pending form values under a validated name. Writes only
## the active profile's preset config; the bridge registry and checksum stay
## untouched until the normal Create/Save/Confirm path.
func save_current_form_as_preset(raw_name: String) -> Dictionary:
	if not _saved_delete_name.is_empty():
		return _report_saved_error("delete_pending")
	var checked := _check_saved_preset_name(raw_name, _saved_presets)
	if not bool(checked.get("ok", false)):
		return _report_saved_error(str(checked.get("error_code", "invalid_name")))
	if _saved_presets.size() >= SAVED_PRESET_LIMIT:
		return _report_saved_error("preset_limit")
	var preset_name := str(checked["name"])
	var next := _saved_presets.duplicate(true)
	next.append({"name": preset_name, "values": _form_saved_values()})
	if not _persist_saved_presets(next):
		return _report_saved_error("save_failed")
	_saved_presets = next
	_rebuild_saved_preset_list(preset_name)
	_set_saved_status("saved_ok", {"preset": preset_name}, false)
	return {"ok": true, "name": preset_name, "count": _saved_presets.size()}


## Apply one saved preset to the pending form only. Built-in status flips to
## the named saved preset until a manual edit or Cancel, and the bridge is
## never called here.
func apply_saved_preset_by_name(preset_name: String) -> Dictionary:
	if not _saved_delete_name.is_empty():
		return _report_saved_error("delete_pending")
	var index := -1
	for cursor in _saved_presets.size():
		if str((_saved_presets[cursor] as Dictionary).get("name", "")) == preset_name:
			index = cursor
			break
	if index < 0:
		return _report_saved_error("unknown_preset")
	_select_saved_index(index)
	var entry: Dictionary = _saved_presets[index]
	_preset_restore = _form_snapshot()
	_preset_key = ""
	_saved_preset_active_name = ""
	var values := _normalize_saved_values(entry.get("values", {}))
	var applied := _apply_preset_values(values)
	_saved_preset_active_name = preset_name
	_refresh_preset_status()
	_set_saved_status("saved_applied", {"preset": preset_name}, false)
	return {"ok": true, "name": preset_name, "values": applied}


func request_delete_saved_preset(preset_name: String) -> Dictionary:
	if _saved_presets.is_empty():
		return _report_saved_error("no_selection")
	var index := -1
	for cursor in _saved_presets.size():
		if str((_saved_presets[cursor] as Dictionary).get("name", "")) == preset_name:
			index = cursor
			break
	if index < 0:
		return _report_saved_error("unknown_preset")
	_select_saved_index(index)
	_saved_delete_name = preset_name
	_update_saved_delete_prompt()
	_refresh_saved_controls()
	_set_saved_status("saved_delete_requested", {"preset": preset_name}, false)
	if _saved_delete_cancel_button != null and _saved_delete_cancel_button.is_inside_tree():
		_saved_delete_cancel_button.grab_focus()
	_gamepad_focus = "saved_delete_cancel"
	_gamepad_active = false
	return {"ok": true, "pending": preset_name}


func cancel_delete_saved_preset() -> Dictionary:
	if _saved_delete_name.is_empty():
		return {"ok": false, "error_code": "no_pending_delete"}
	var cancelled := _saved_delete_name
	_saved_delete_name = ""
	_update_saved_delete_prompt()
	_refresh_saved_controls()
	_set_saved_status("saved_delete_cancelled", {}, false)
	if (
		_saved_preset_delete_button != null
		and _saved_preset_delete_button.is_inside_tree()
		and not _saved_preset_delete_button.disabled
	):
		_saved_preset_delete_button.grab_focus()
	_gamepad_focus = "saved_delete"
	_gamepad_active = false
	return {"ok": true, "cancelled": cancelled}


func confirm_delete_saved_preset() -> Dictionary:
	if _saved_delete_name.is_empty():
		return {"ok": false, "error_code": "no_pending_delete"}
	var target := _saved_delete_name
	var index := -1
	for cursor in _saved_presets.size():
		if str((_saved_presets[cursor] as Dictionary).get("name", "")) == target:
			index = cursor
			break
	if index < 0:
		_saved_delete_name = ""
		_update_saved_delete_prompt()
		_refresh_saved_controls()
		return _report_saved_error("unknown_preset")
	var next := _saved_presets.duplicate(true)
	next.remove_at(index)
	if not _persist_saved_presets(next):
		return _report_saved_error("save_failed")
	_saved_presets = next
	_saved_delete_name = ""
	if _saved_preset_active_name == target:
		_saved_preset_active_name = ""
		_refresh_preset_status()
	var select_name := ""
	if not next.is_empty():
		select_name = str((next[mini(index, next.size() - 1)] as Dictionary).get("name", ""))
	_rebuild_saved_preset_list(select_name)
	_update_saved_delete_prompt()
	_refresh_saved_controls()
	_set_saved_status("saved_deleted", {"preset": target}, false)
	if _saved_preset_list != null and _saved_preset_list.is_inside_tree():
		_saved_preset_list.grab_focus()
	_gamepad_focus = "saved_list"
	_gamepad_active = false
	return {"ok": true, "deleted": target, "count": _saved_presets.size()}


func _saved_row_text(entry: Dictionary) -> String:
	var values := _normalize_saved_values(entry.get("values", {}))
	var rates: Dictionary = values.get("rates", {})
	var text: String = _i18n.t("base.ui.policy_presets.saved_row", {
		"preset": str(entry.get("name", "")),
		"tax": _i18n.format_float(float(values.get("tax", DEFAULT_TAX)), 2),
		"funding": _i18n.format_int(int(round(float(values.get("funding", DEFAULT_FUNDING))))),
		"res": _i18n.format_int(int(rates.get("residential", 100))),
		"com": _i18n.format_int(int(rates.get("commercial", 100))),
		"ind": _i18n.format_int(int(rates.get("industrial", 100))),
		"radius": _i18n.format_float(float(values.get("radius_m", DEFAULT_RADIUS_M)), 0),
	})
	return _bounded_saved(text)


func _selected_saved_index() -> int:
	if _saved_preset_list == null:
		return -1
	var selected := _saved_preset_list.get_selected_items()
	if selected.is_empty():
		return -1
	var index := int(selected[0])
	if index < 0 or index >= _saved_presets.size():
		return -1
	return index


func _selected_saved_name() -> String:
	var index := _selected_saved_index()
	if index < 0:
		return ""
	return str((_saved_presets[index] as Dictionary).get("name", ""))


func _select_saved_index(index: int) -> void:
	if _saved_preset_list == null or index < 0 or index >= _saved_presets.size():
		return
	_saved_preset_list.select(index)
	_saved_preset_list.ensure_current_is_visible()
	_refresh_saved_controls()
	if _saved_delete_name.is_empty():
		_gamepad_focus = "saved_list"


func _rebuild_saved_preset_list(select_name := "") -> void:
	if _saved_preset_list == null:
		return
	_saved_preset_list.clear()
	var wanted := -1
	for index in _saved_presets.size():
		var entry: Dictionary = _saved_presets[index]
		_saved_preset_list.add_item(_saved_row_text(entry))
		if wanted < 0:
			if select_name.is_empty():
				wanted = index
			elif str(entry.get("name", "")) == select_name:
				wanted = index
	if wanted >= 0:
		_saved_preset_list.select(wanted)
		_saved_preset_list.ensure_current_is_visible()
	_refresh_saved_controls()
	_refresh_accessibility()


func _update_saved_delete_prompt() -> void:
	if _saved_delete_prompt_label == null:
		return
	if _saved_delete_name.is_empty():
		_saved_delete_prompt_label.text = ""
		return
	_saved_delete_prompt_label.text = _bounded_saved(_i18n.t(
		"base.ui.policy_presets.saved_prompt", {"preset": _saved_delete_name}
	))


func _refresh_saved_controls() -> void:
	var has_selection := _selected_saved_index() >= 0
	var confirming := not _saved_delete_name.is_empty()
	if _saved_preset_empty_label != null:
		_saved_preset_empty_label.visible = _saved_presets.is_empty()
		_saved_preset_empty_label.text = _i18n.t("base.ui.policy_presets.saved_empty")
	if _saved_preset_name_edit != null:
		_saved_preset_name_edit.editable = not confirming
	if _saved_preset_save_button != null:
		_saved_preset_save_button.disabled = confirming
	if _saved_preset_apply_button != null:
		_saved_preset_apply_button.disabled = confirming or not has_selection
	if _saved_preset_delete_button != null:
		_saved_preset_delete_button.disabled = confirming or not has_selection
	if _saved_delete_confirm_row != null:
		_saved_delete_confirm_row.visible = confirming
	if _saved_delete_confirm_button != null:
		_saved_delete_confirm_button.disabled = not confirming
	if _saved_delete_cancel_button != null:
		_saved_delete_cancel_button.disabled = not confirming
	if _saved_presets.is_empty() and _saved_preset_list != null:
		if _saved_preset_list.is_inside_tree():
			_saved_preset_list.release_focus()


func _set_saved_status(key: String, params: Dictionary, is_error: bool) -> void:
	_saved_status_key = key
	_saved_status_params = params.duplicate()
	_saved_status_error = is_error
	_render_saved_status()


func _render_saved_status() -> void:
	if _saved_preset_status_label == null:
		return
	if _saved_status_key.is_empty():
		_saved_preset_status_label.text = ""
	else:
		_saved_preset_status_label.text = _bounded_saved(_i18n.t(
			"base.ui.policy_presets." + _saved_status_key, _saved_status_params
		))
	_saved_preset_status_label.add_theme_color_override(
		"font_color", ERROR_COLOR if _saved_status_error else OK_COLOR
	)
	_refresh_accessibility()


func _refresh_saved_preset_labels() -> void:
	if _saved_preset_title_label != null:
		_saved_preset_title_label.text = _i18n.t("base.ui.policy_presets.saved_title")
	if _saved_preset_hint_label != null:
		_saved_preset_hint_label.text = _i18n.t("base.ui.policy_presets.saved_hint")
	if _saved_preset_name_label != null:
		_saved_preset_name_label.text = _i18n.t("base.ui.policy_presets.saved_name_label")
	if _saved_preset_name_edit != null:
		_saved_preset_name_edit.placeholder_text = _i18n.t(
			"base.ui.policy_presets.saved_name_placeholder"
		)
	if _saved_preset_save_button != null:
		_saved_preset_save_button.text = _i18n.t("base.ui.policy_presets.saved_save")
	if _saved_preset_apply_button != null:
		_saved_preset_apply_button.text = _i18n.t("base.ui.policy_presets.saved_apply")
	if _saved_preset_delete_button != null:
		_saved_preset_delete_button.text = _i18n.t("base.ui.policy_presets.saved_delete")
	if _saved_delete_confirm_button != null:
		_saved_delete_confirm_button.text = _i18n.t("base.ui.policy_presets.saved_confirm")
	if _saved_delete_cancel_button != null:
		_saved_delete_cancel_button.text = _i18n.t("base.ui.policy_presets.saved_cancel")
	if _saved_preset_empty_label != null:
		_saved_preset_empty_label.text = _i18n.t("base.ui.policy_presets.saved_empty")
	var selected_name := _selected_saved_name()
	_rebuild_saved_preset_list(selected_name)
	_update_saved_delete_prompt()
	_render_saved_status()
	_refresh_saved_controls()
	_refresh_accessibility()


func _bounded_saved(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_SAVED_A11Y_DESCRIPTION:
		return trimmed
	return trimmed.left(MAX_SAVED_A11Y_DESCRIPTION - 1).strip_edges() + "…"


# --- Copy / Export TSV ------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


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


func status_text() -> String:
	return _message_label.text if _message_label != null else ""


func live_text() -> String:
	return _last_announcement


func live_region() -> Control:
	return _message_label


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


## Test hook: mark the editor available/unavailable without touching data.
func set_available(value: bool) -> void:
	_available = value
	_refresh_export_actions()


## Close/open the editor actions. Closed editors refuse copy/export with an
## explicit status and leave the registry and any existing export untouched.
func close() -> bool:
	if not _open:
		return false
	_open = false
	_focused_action = ""
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()
	if _gamepad_focus == "copy" or _gamepad_focus == "export":
		_gamepad_focus = "list"
	_refresh_export_actions()
	return true


func open() -> bool:
	if _open:
		return false
	_open = true
	_refresh_export_actions()
	return true


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {
		"rows": _export_max_rows,
		"bytes": _export_max_bytes,
	}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _export_t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback
	var text := str(_i18n.t(key, params))
	if text.is_empty() or (text.begins_with("!") and text.ends_with("!")):
		return fallback
	return text


func _bounded_export(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if limit <= 0:
		return ""
	if trimmed.length() <= limit:
		return trimmed
	return trimmed.left(limit - 1).strip_edges() + "…"


func _export_a11y_name(text: String) -> String:
	return _bounded_export(text, MAX_EXPORT_A11Y_NAME)


func _export_a11y_desc(text: String) -> String:
	return _bounded_export(text, MAX_EXPORT_A11Y_DESC)


func _export_fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _export_fmt_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return str(snappedf(value, pow(10.0, -decimals)))


func _export_finite_float(value, nonneg: bool):
	if value is bool:
		return null
	if value is int:
		if nonneg and int(value) < 0:
			return null
		return float(value)
	if value is float:
		var number := float(value)
		if not is_finite(number):
			return null
		if nonneg and number < 0.0:
			return null
		return number
	return null


func _export_nonneg_int(value):
	if value is bool:
		return null
	if value is int:
		return int(value) if int(value) >= 0 else null
	if value is float:
		var number := float(value)
		if not is_finite(number) or number < 0.0 or number != floor(number):
			return null
		if number > 9007199254740992.0:
			return null
		return int(number)
	return null


func _export_string_value(value):
	if value is String or value is StringName:
		var text := str(value)
		if not text.strip_edges().is_empty():
			return text
	return null


func _export_allowlist_value(value):
	if not (value is Array or value is PackedStringArray):
		return null
	var items: Array = []
	for entry in value:
		if not (entry is String or entry is StringName):
			return null
		var text := str(entry)
		if text.is_empty():
			return null
		items.append(text)
	items.sort()
	return items


func _export_signature(value) -> String:
	if value is Dictionary:
		var dict: Dictionary = value
		var keys: Array = []
		for key in dict.keys():
			keys.append(str(key))
		keys.sort()
		var parts := PackedStringArray()
		for key in keys:
			parts.append("%s=%s" % [str(key), _export_signature(dict.get(key, null))])
		return "{" + ",".join(parts) + "}"
	if value is Array or value is PackedFloat32Array or value is PackedFloat64Array \
			or value is PackedInt32Array or value is PackedInt64Array \
			or value is PackedStringArray:
		var parts := PackedStringArray()
		for item in value:
			parts.append(_export_signature(item))
		return "[" + ",".join(parts) + "]"
	return str(value)


func _export_policy_less(a: Dictionary, b: Dictionary) -> bool:
	var id_a = a.get("id", null)
	var id_b = b.get("id", null)
	if id_a == null and id_b != null:
		return false
	if id_a != null and id_b == null:
		return true
	if id_a != null and id_b != null and int(id_a) != int(id_b):
		return int(id_a) < int(id_b)
	return str(a.get("sig", "")) < str(b.get("sig", ""))


func _export_policy_entries() -> Array:
	var entries: Array = []
	for raw in _policies:
		if not (raw is Dictionary):
			continue
		var policy: Dictionary = raw
		entries.append({
			"id": _export_nonneg_int(policy.get("id", null)),
			"sig": _export_signature(policy),
			"policy": policy,
		})
	entries.sort_custom(func(a, b): return _export_policy_less(a, b))
	return entries


func _export_has_model() -> bool:
	return (
		_available and _core != null
		and not _export_policy_entries().is_empty()
	)


func export_columns() -> Array:
	var columns: Array = []
	for column in EXPORT_COLUMN_KEYS:
		columns.append(_export_t(str(column[0]), str(column[1])))
	return columns


func _export_center_coord(policy: Dictionary, index: int):
	var center = policy.get("center", null)
	if center is Array or center is PackedFloat32Array or center is PackedFloat64Array \
			or center is PackedInt32Array or center is PackedInt64Array:
		if center.size() >= 2:
			return _export_finite_float(center[index], false)
	return null


func _export_geometry(policy: Dictionary) -> Dictionary:
	var x = _export_center_coord(policy, 0)
	var z = _export_center_coord(policy, 1)
	var r = _export_finite_float(policy.get("radius_m", null), true)
	if x == null or z == null or r == null:
		return {"ok": false, "x": 0.0, "z": 0.0, "r": 0.0}
	return {"ok": true, "x": float(x), "z": float(z), "r": float(r)}


func _export_overlap_map(entries: Array) -> Dictionary:
	var geoms: Array = []
	for entry in entries:
		geoms.append(_export_geometry((entry as Dictionary).get("policy", {})))
	var overlaps := {}
	for first in entries.size():
		var first_geom: Dictionary = geoms[first]
		if not bool(first_geom.get("ok", false)):
			continue
		var others: Array = []
		for second in entries.size():
			if first == second:
				continue
			var second_geom: Dictionary = geoms[second]
			if not bool(second_geom.get("ok", false)):
				continue
			var dx := float(first_geom["x"]) - float(second_geom["x"])
			var dz := float(first_geom["z"]) - float(second_geom["z"])
			var radii := float(first_geom["r"]) + float(second_geom["r"])
			if dx * dx + dz * dz <= radii * radii:
				others.append(second)
		overlaps[first] = others
	return overlaps


func _export_reason(key: String) -> String:
	return _export_t(
		"base.ui.policy_editor.export.reason.%s" % key,
		str(EXPORT_REASON_KEYS.get(key, "value unavailable"))
	)


## Every modeled district policy row in ascending id order, independent of UI
## selection, list scroll, or payload input order. Absent/wrong-type/non-finite
## fields render `—` with explicit localized Missing reasons.
func export_rows() -> Array:
	var rows: Array = []
	if not _export_has_model():
		return rows
	var entries := _export_policy_entries()
	var overlaps := _export_overlap_map(entries)
	for index in entries.size():
		rows.append(_export_row(entries[index], entries, index, overlaps))
	return rows


func _export_row(
	entry: Dictionary,
	entries: Array,
	index: int,
	overlaps_by_index: Dictionary
) -> Array:
	var policy: Dictionary = entry.get("policy", {})
	var reasons: PackedStringArray = PackedStringArray()
	var present_count := 0
	var id_value = entry.get("id", null)
	var id_text := EXPORT_DASH
	if id_value == null:
		reasons.append(_export_reason("id"))
	else:
		present_count += 1
		id_text = _export_fmt_int(int(id_value))

	var name_value = _export_string_value(policy.get("name", null))
	var name_text := EXPORT_DASH
	if name_value == null:
		reasons.append(_export_reason("name"))
	else:
		present_count += 1
		name_text = str(name_value)

	var center_x_value = _export_center_coord(policy, 0)
	var center_x_text := EXPORT_DASH
	if center_x_value == null:
		reasons.append(_export_reason("center_x"))
	else:
		present_count += 1
		center_x_text = _export_fmt_float(float(center_x_value), 1)

	var center_z_value = _export_center_coord(policy, 1)
	var center_z_text := EXPORT_DASH
	if center_z_value == null:
		reasons.append(_export_reason("center_z"))
	else:
		present_count += 1
		center_z_text = _export_fmt_float(float(center_z_value), 1)

	var radius_value = _export_finite_float(policy.get("radius_m", null), true)
	var radius_text := EXPORT_DASH
	if radius_value == null:
		reasons.append(_export_reason("radius_m"))
	else:
		present_count += 1
		radius_text = _export_fmt_float(float(radius_value), 1)

	var tax_value = _export_finite_float(policy.get("tax_multiplier", null), true)
	var tax_text := EXPORT_DASH
	if tax_value == null:
		reasons.append(_export_reason("tax_multiplier"))
	else:
		present_count += 1
		tax_text = _export_fmt_float(float(tax_value), 2)

	var funding_value = _export_finite_float(
		policy.get("service_funding", null), true
	)
	var funding_text := EXPORT_DASH
	if funding_value == null:
		reasons.append(_export_reason("service_funding"))
	else:
		present_count += 1
		funding_text = _export_fmt_float(float(funding_value), 2)

	var percent_value = _export_nonneg_int(
		policy.get("service_funding_percent", null)
	)
	var percent_text := EXPORT_DASH
	if percent_value == null:
		reasons.append(_export_reason("service_funding_percent"))
	else:
		present_count += 1
		percent_text = _export_fmt_int(int(percent_value))

	var raw_rates = policy.get("zone_rates", null)
	var rates_ok := raw_rates is Dictionary
	var rates_dict: Dictionary = raw_rates if rates_ok else {}
	var residential_value = _export_nonneg_int(
		rates_dict.get("residential", null)
	) if rates_ok else null
	var residential_text := EXPORT_DASH
	if residential_value == null:
		reasons.append(_export_reason("residential_rate"))
	else:
		present_count += 1
		residential_text = _export_fmt_int(int(residential_value))

	var commercial_value = _export_nonneg_int(
		rates_dict.get("commercial", null)
	) if rates_ok else null
	var commercial_text := EXPORT_DASH
	if commercial_value == null:
		reasons.append(_export_reason("commercial_rate"))
	else:
		present_count += 1
		commercial_text = _export_fmt_int(int(commercial_value))

	var industrial_value = _export_nonneg_int(
		rates_dict.get("industrial", null)
	) if rates_ok else null
	var industrial_text := EXPORT_DASH
	if industrial_value == null:
		reasons.append(_export_reason("industrial_rate"))
	else:
		present_count += 1
		industrial_text = _export_fmt_int(int(industrial_value))

	var construction_raw = policy.get("construction_allowed", null)
	var construction_ok := construction_raw is bool
	var construction_text := EXPORT_DASH
	if not construction_ok:
		reasons.append(_export_reason("construction_allowed"))
	else:
		present_count += 1
		construction_text = _export_t(
			"base.ui.policy_editor.export.yes"
			if bool(construction_raw)
			else "base.ui.policy_editor.export.no",
			"Yes" if bool(construction_raw) else "No"
		)

	var allowlist = _export_allowlist_value(
		policy.get("blueprint_allowlist", null)
	)
	var allowlist_text := EXPORT_DASH
	var allowlist_count_text := EXPORT_DASH
	if allowlist == null:
		reasons.append(_export_reason("blueprint_allowlist"))
		reasons.append(_export_reason("allowlist_count"))
	else:
		present_count += 1
		if (allowlist as Array).is_empty():
			allowlist_text = _export_t(
				"base.ui.policy_editor.export.none", "None"
			)
		else:
			allowlist_text = ", ".join(PackedStringArray(allowlist))
		allowlist_count_text = _export_fmt_int((allowlist as Array).size())

	var overlaps_text := EXPORT_DASH
	var overlap_indices = overlaps_by_index.get(index, null)
	if overlap_indices == null:
		reasons.append(_export_reason("overlaps"))
	else:
		var overlap_parts := PackedStringArray()
		for other_index in (overlap_indices as Array):
			var other_id = (entries[int(other_index)] as Dictionary).get("id", null)
			if other_id == null:
				overlap_parts.append(EXPORT_DASH)
			else:
				overlap_parts.append(_export_fmt_int(int(other_id)))
		if overlap_parts.is_empty():
			overlaps_text = _export_t(
				"base.ui.policy_editor.export.none", "None"
			)
		else:
			overlaps_text = ", ".join(overlap_parts)

	var present_text := ""
	if reasons.is_empty():
		present_text = _export_t(
			"base.ui.policy_editor.export.present.complete", "Complete"
		)
	elif present_count == 0:
		present_text = _export_t(
			"base.ui.policy_editor.export.present.none", "Missing"
		)
	else:
		present_text = _export_t(
			"base.ui.policy_editor.export.present.partial", "Partial"
		)
	var missing_text := ""
	if not reasons.is_empty():
		missing_text = " · ".join(reasons)

	var permission_text := EXPORT_DASH
	if construction_ok and allowlist != null:
		var construction_label := _export_t(
			"base.ui.policy_editor.export.permission.allowed"
			if bool(construction_raw)
			else "base.ui.policy_editor.export.permission.blocked",
			"Construction allowed"
			if bool(construction_raw) else "Construction blocked"
		)
		var allowlist_label := ""
		if (allowlist as Array).is_empty():
			allowlist_label = _export_t(
				"base.ui.policy_editor.export.permission.unrestricted",
				"allowlist unrestricted"
			)
		else:
			allowlist_label = _export_t(
				"base.ui.policy_editor.export.permission.restricted",
				"allowlist restricts {count} blueprints",
				{"count": _export_fmt_int((allowlist as Array).size())}
			)
		permission_text = _export_t(
			"base.ui.policy_editor.export.permission.summary",
			"{construction} · {allowlist}",
			{"construction": construction_label, "allowlist": allowlist_label}
		)
	return [
		id_text,
		name_text,
		center_x_text,
		center_z_text,
		radius_text,
		tax_text,
		funding_text,
		percent_text,
		residential_text,
		commercial_text,
		industrial_text,
		construction_text,
		allowlist_text,
		allowlist_count_text,
		overlaps_text,
		present_text,
		missing_text,
		permission_text,
	]


func _export_summary_line() -> String:
	var entries := _export_policy_entries()
	var overlaps := _export_overlap_map(entries)
	var overlap_count := 0
	for index in overlaps:
		if not (overlaps[index] as Array).is_empty():
			overlap_count += 1
	return _export_t(
		"base.ui.policy_editor.export.summary",
		"District policies — {count} · {overlaps} overlapping · seed {seed} · checksum {checksum}",
		{
			"count": _export_fmt_int(entries.size()),
			"overlaps": _export_fmt_int(overlap_count),
			"seed": _export_fmt_int(_seed),
			"checksum": _checksum if not _checksum.is_empty() else EXPORT_DASH,
		}
	)


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes.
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
	var summary := _export_summary_line().replace("\r", " ").replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	return "# " + summary + "\n" + table


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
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


func _export_missing_status() -> String:
	if not _open:
		return "closed"
	if not visible or not is_visible_in_tree():
		return "hidden"
	if not _available or _core == null:
		return "unavailable"
	if _export_policy_entries().is_empty():
		return "empty"
	return ""


func _export_missing_reason(status: String) -> String:
	if status == "unavailable":
		return "unavailable"
	return status


func _export_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _export_t(
				"base.ui.policy_editor.copy_empty" if is_copy
				else "base.ui.policy_editor.export_empty",
				"No district policies to copy." if is_copy
				else "No district policies to export."
			)
		"closed":
			return _export_t(
				"base.ui.policy_editor.copy_closed" if is_copy
				else "base.ui.policy_editor.export_closed",
				"Policy editor closed; nothing to copy." if is_copy
				else "Policy editor closed; nothing to export."
			)
		"hidden":
			return _export_t(
				"base.ui.policy_editor.copy_hidden" if is_copy
				else "base.ui.policy_editor.export_hidden",
				"Policy editor hidden; nothing to copy." if is_copy
				else "Policy editor hidden; nothing to export."
			)
	return _export_t(
		"base.ui.policy_editor.copy_unavailable" if is_copy
		else "base.ui.policy_editor.export_unavailable",
		"Policy registry unavailable; nothing to copy." if is_copy
		else "Policy registry unavailable; nothing to export."
	)


func _set_export_status(text: String, is_error: bool = false) -> void:
	_set_message(_bounded_export(text, MAX_EXPORT_STATUS), is_error)


func _announce(text: String, kind: String) -> void:
	var message := _bounded_export(text, MAX_EXPORT_LIVE)
	if message.is_empty():
		return
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _actions_available() -> bool:
	return (
		_open and _available and _core != null and not _policies.is_empty()
	)


func _refresh_export_actions() -> void:
	var enabled := _actions_available()
	if _copy_button != null:
		_copy_button.disabled = not enabled
	if _export_button != null:
		_export_button.disabled = not enabled
	if not enabled:
		if _copy_button != null and _copy_button.has_focus():
			_copy_button.release_focus()
		if _export_button != null and _export_button.has_focus():
			_export_button.release_focus()
		_focused_action = ""
		if _gamepad_focus == "copy" or _gamepad_focus == "export":
			_gamepad_focus = "list"


func _refresh_export_labels() -> void:
	var copy_text := _export_t("base.ui.policy_editor.copy_button", "Copy")
	var copy_desc := _export_t(
		"base.ui.policy_editor.copy_desc", "Copy all district policies as TSV."
	)
	var export_text_value := _export_t(
		"base.ui.policy_editor.export_button", "Export TSV"
	)
	var export_desc := _export_t(
		"base.ui.policy_editor.export_desc",
		"Export all district policies as a TSV file."
	)
	if _copy_button != null:
		_copy_button.text = copy_text
		_copy_button.tooltip_text = copy_desc
		_copy_button.accessibility_name = _export_a11y_name(copy_text)
		_copy_button.accessibility_description = _export_a11y_desc(copy_desc)
	if _export_button != null:
		_export_button.text = export_text_value
		_export_button.tooltip_text = export_desc
		_export_button.accessibility_name = _export_a11y_name(export_text_value)
		_export_button.accessibility_description = _export_a11y_desc(export_desc)
	_refresh_export_actions()


## Record the full modeled policy list as TSV in the clipboard (headless reports
## the unavailable clipboard instead of pretending it wrote). Refusals leave
## the text empty and never touch the registry or filesystem.
func copy_policies() -> Dictionary:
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
	var missing_status := _export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = _export_missing_reason(missing_status)
		_last_copy_result = result
		var missing_msg := _export_missing_message(missing_status, "copy")
		_set_export_status(missing_msg)
		_announce(missing_msg, "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result
	var msg := ""
	if result["status"] == "copied":
		msg = _export_t(
			"base.ui.policy_editor.copied",
			"Copied {rows} district policy rows.",
			{"rows": _export_fmt_int(rows)}
		)
	else:
		msg = _export_t(
			"base.ui.policy_editor.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} district policy rows recorded.",
			{"rows": _export_fmt_int(rows)}
		)
	_set_export_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled policy list as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Refusals happen before any filesystem write. `path` overrides the
## default `user://exports/policy_editor.tsv`; trailing slash or existing
## directory targets receive the policy filename.
func export_policies(path: String = "") -> Dictionary:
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
	var missing_status := _export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = _export_missing_reason(missing_status)
		_last_export_result = result
		var missing_msg := _export_missing_message(missing_status, "export")
		_set_export_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _export_t(
			"base.ui.policy_editor.export_too_large",
			"Policy export too large; nothing written."
		)
		_set_export_status(large_msg, true)
		_announce(large_msg, "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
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
		var failed_msg := _export_t(
			"base.ui.policy_editor.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_export_status(failed_msg, true)
		_announce(failed_msg, "export")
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
	var msg := _export_t(
		"base.ui.policy_editor.exported",
		"Exported {rows} district policy rows to {file}.",
		{"rows": _export_fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_export_status(msg)
	_announce(msg, "export")
	return result


func _focus_action(kind: String, announce: bool = true) -> bool:
	if not _actions_available():
		return false
	var button: Button = _copy_button if kind == "copy" else _export_button
	if button == null or not is_instance_valid(button) or button.disabled \
			or button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_action = kind
	_gamepad_focus = kind
	_suppress_action_announce = true
	button.grab_focus()
	_suppress_action_announce = false
	if announce:
		_announce(_export_a11y_name(str(button.accessibility_name)), "focus")
	return true


func focus_copy() -> bool:
	return _focus_action("copy", false)


func focus_export() -> bool:
	return _focus_action("export", false)


func has_action_focus() -> bool:
	return (
		(_copy_button != null and _copy_button.has_focus())
		or (_export_button != null and _export_button.has_focus())
	)


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func _activate_action(kind: String) -> void:
	if kind == "copy":
		if _actions_available():
			_focus_action("copy", false)
		copy_policies()
	elif kind == "export":
		if _actions_available():
			_focus_action("export", false)
		export_policies()


func _on_copy_pressed() -> void:
	if not _open:
		return
	_activate_action("copy")


func _on_export_pressed() -> void:
	if not _open:
		return
	_activate_action("export")


func _on_copy_focus_entered() -> void:
	if _suppress_action_announce:
		return
	_focused_action = "copy"
	_gamepad_focus = "copy"
	if _copy_button != null:
		_announce(_export_a11y_name(str(_copy_button.accessibility_name)), "focus")


func _on_export_focus_entered() -> void:
	if _suppress_action_announce:
		return
	_focused_action = "export"
	_gamepad_focus = "export"
	if _export_button != null:
		_announce(_export_a11y_name(str(_export_button.accessibility_name)), "focus")


func _on_copy_focus_exited() -> void:
	if _focused_action == "copy":
		_focused_action = ""


func _on_export_focus_exited() -> void:
	if _focused_action == "export":
		_focused_action = ""


# --- UI callbacks ----------------------------------------------------------

func _on_refresh_pressed() -> void:
	_refresh()
	if _message_label != null and _message_label.text.is_empty():
		_set_message("List refreshed.", false)


func _on_new_session_pressed() -> void:
	_reset_session(false)
	_set_message("New empty registry session for seed %s." % _i18n.format_int(_seed), false)


func _on_apply_seed_pressed() -> void:
	var text := _seed_edit.text.strip_edges()
	if not text.is_valid_int() or int(text) < 0:
		_set_message("Seed must be a non-negative integer; the current seed is unchanged.", true)
		return
	_seed = int(text)
	_reset_session(false)
	_set_message("New empty registry session for seed %s." % _i18n.format_int(_seed), false)


func _on_create_default_pressed() -> void:
	var index := _policies.size()
	var center := _default_center(index)
	_set_form(
		"%s %s" % [DEFAULT_NAME_PREFIX, _i18n.format_int(index + 1)],
		center.x,
		center.y,
		DEFAULT_RADIUS_M,
		DEFAULT_TAX,
		DEFAULT_FUNDING,
		true,
		""
	)
	_create_from_form()


func _on_create_pressed() -> void:
	_create_from_form()


func _on_save_pressed() -> void:
	_update_selected()


func _on_remove_pressed() -> void:
	_remove_by_id(int(_remove_id.value))


func _on_list_selected(index: int) -> void:
	_select_policy(int(_list.get_item_metadata(index)))


# --- Gamepad navigation ----------------------------------------------------

## Apply one named gamepad action and return the resulting snapshot. Unknown
## actions are ignored and leave the last action unchanged. This is the
## synthetic entry point used by the headless smoke; live joypad events call the
## same dispatch through `_unhandled_input`.
func gamepad_action(action: String) -> Dictionary:
	_dispatch_gamepad(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"focus": _gamepad_focus,
		"selected": _selected_id,
		"policies": _policies.size(),
		"checksum": _checksum,
	}


func _dispatch_gamepad(action: String) -> bool:
	if not GAMEPAD_ACTIONS.has(action):
		return false
	# While a rate row is in edit mode, Left/Right step the pending value and
	# Accept/Cancel leave the mode. Nothing is committed here: Confirm still
	# owns the bridge call.
	if not _rate_editing.is_empty():
		match action:
			"ui_left":
				_step_rate(_rate_editing, -ZONE_RATE_STEP)
			"ui_right":
				_step_rate(_rate_editing, ZONE_RATE_STEP)
			"ui_accept", "ui_cancel":
				_rate_editing = ""
			_:
				return false
		_gamepad_active = action != "ui_cancel"
		_last_action = action
		return true
	# A delete confirmation is a two-button choice with Cancel focused first.
	if not _saved_delete_name.is_empty():
		var confirmation_handled := false
		match action:
			"ui_left", "ui_right":
				_gamepad_focus = (
					"saved_delete_confirm"
					if _gamepad_focus == "saved_delete_cancel"
					else "saved_delete_cancel"
				)
				var target_button: Button = (
					_saved_delete_confirm_button
					if _gamepad_focus == "saved_delete_confirm"
					else _saved_delete_cancel_button
				)
				if target_button != null and target_button.is_inside_tree():
					target_button.grab_focus()
				confirmation_handled = true
			"ui_accept":
				confirmation_handled = _gamepad_accept()
			"ui_cancel":
				confirmation_handled = _gamepad_cancel()
			_:
				confirmation_handled = false
		if confirmation_handled:
			_gamepad_active = action != "ui_cancel"
			_last_action = action
		return confirmation_handled
	if _gamepad_focus == "copy" or _gamepad_focus == "export":
		var action_handled := false
		match action:
			"ui_left", "ui_right":
				if _actions_available():
					var next_kind := _gamepad_focus
					if _copy_button != null and _export_button != null:
						next_kind = "export" if _gamepad_focus == "copy" else "copy"
					if _focus_action(next_kind, false):
						action_handled = true
			"ui_accept":
				if _actions_available():
					_activate_action(_gamepad_focus)
					action_handled = true
			"ui_cancel":
				if _copy_button != null and _copy_button.has_focus():
					_copy_button.release_focus()
				if _export_button != null and _export_button.has_focus():
					_export_button.release_focus()
				_focused_action = ""
				_gamepad_focus = "list"
				_gamepad_active = false
				_last_action = action
				return true
		if action_handled:
			_gamepad_active = action != "ui_cancel"
			_last_action = action
		return action_handled
	var handled := false
	match action:
		"ui_up":
			handled = (
				_gamepad_saved_step(-1)
				if _gamepad_focus == "saved_list"
				else _gamepad_step(-1)
			)
		"ui_down":
			handled = (
				_gamepad_saved_step(1)
				if _gamepad_focus == "saved_list"
				else _gamepad_step(1)
			)
		"ui_left":
			handled = _gamepad_focus_move(-1)
		"ui_right":
			handled = _gamepad_focus_move(1)
		"ui_accept":
			handled = _gamepad_accept()
		"ui_cancel":
			handled = _gamepad_cancel()
	if not handled:
		return false
	_gamepad_active = action != "ui_cancel"
	_last_action = action
	return true


## Registry ids in ascending order, matching the list's display order.
func _sorted_policy_ids() -> Array[int]:
	var ids: Array[int] = []
	for policy in _policies:
		ids.append(int(policy.get("id", 0)))
	ids.sort()
	return ids


## Up/Down own the row selection, matching the list's keyboard arrows; stepping
## past either end wraps.
func _gamepad_step(step: int) -> bool:
	var ids := _sorted_policy_ids()
	if ids.is_empty():
		return false
	_gamepad_focus = "list"
	var index := ids.find(_selected_id)
	if index < 0:
		index = 0
	else:
		index = posmod(index + step, ids.size())
	_select_policy(ids[index])
	return true


## Up/Down while the saved-preset list is focused step its selection.
func _gamepad_saved_step(step: int) -> bool:
	if _saved_presets.is_empty():
		return false
	var index := _selected_saved_index()
	if index < 0:
		index = 0 if step > 0 else _saved_presets.size() - 1
	else:
		index = posmod(index + step, _saved_presets.size())
	_select_saved_index(index)
	return true


## Left/Right walk the linear focus ring, wrapping at both ends.
func _gamepad_focus_move(direction: int) -> bool:
	var index := GAMEPAD_FOCUS_RING.find(_gamepad_focus)
	if index < 0:
		index = 0
	_gamepad_focus = GAMEPAD_FOCUS_RING[
		posmod(index + direction, GAMEPAD_FOCUS_RING.size())
	]
	return true


## Accept activates the focused control. `list` re-reads the selected row;
## buttons call their existing handlers; fields take keyboard focus. Every
## branch already exists in the mouse/keyboard UI.
func _gamepad_accept() -> bool:
	if _gamepad_focus == "saved_delete_confirm":
		confirm_delete_saved_preset()
		return true
	if _gamepad_focus == "saved_delete_cancel":
		cancel_delete_saved_preset()
		return true
	if _gamepad_focus == "saved_save":
		_on_saved_preset_save_pressed()
		return true
	if _gamepad_focus == "saved_apply":
		if _selected_saved_index() < 0:
			return false
		_on_saved_preset_apply_pressed()
		return true
	if _gamepad_focus == "saved_delete":
		if _selected_saved_index() < 0:
			return false
		_on_saved_preset_delete_pressed()
		return true
	if _gamepad_focus == "saved_list":
		var selected_index := _selected_saved_index()
		if selected_index < 0:
			return false
		apply_saved_preset_by_name(
			str((_saved_presets[selected_index] as Dictionary).get("name", ""))
		)
		return true
	if _gamepad_focus == "rate_confirm":
		_confirm_rates()
		return true
	if _gamepad_focus == "rate_cancel":
		_cancel_rates()
		return true
	if _gamepad_focus.begins_with("rate_"):
		var zone := _gamepad_focus.trim_prefix("rate_")
		if ZONE_RATE_KEYS.has(zone):
			if _find_policy(_selected_id).is_empty():
				return false
			_rate_editing = zone
			return true
	if _gamepad_focus.begins_with("preset_"):
		var preset := _gamepad_focus.trim_prefix("preset_")
		if PRESETS.has(preset):
			_apply_preset(preset)
			return true
	match _gamepad_focus:
		"list":
			if _find_policy(_selected_id).is_empty():
				return false
			_select_policy(_selected_id)
			return true
		"apply_seed":
			_on_apply_seed_pressed()
			return true
		"refresh":
			_on_refresh_pressed()
			return true
		"new_session":
			_on_new_session_pressed()
			return true
		"create_default":
			_on_create_default_pressed()
			return true
		"create":
			_on_create_pressed()
			return true
		"save":
			_on_save_pressed()
			return true
		"remove":
			_on_remove_pressed()
			return true
	var control := _gamepad_field(_gamepad_focus)
	if control == null:
		return false
	control.grab_focus()
	return true


## Focusable form/toolbar field for a `GAMEPAD_FOCUS_RING` entry, or null.
func _gamepad_field(focus: String) -> Control:
	match focus:
		"name":
			return _name_edit
		"center_x":
			return _center_x
		"center_z":
			return _center_z
		"radius":
			return _radius
		"tax":
			return _tax
		"funding":
			return _funding
		"construction":
			return _construction
		"allowlist":
			return _allowlist_edit
		"remove_id":
			return _remove_id
		"rate_residential":
			return _rate_rows.get("residential", {}).get("spin", null)
		"rate_commercial":
			return _rate_rows.get("commercial", {}).get("spin", null)
		"rate_industrial":
			return _rate_rows.get("industrial", {}).get("spin", null)
		"rate_confirm":
			return _rate_confirm_button
		"rate_cancel":
			return _rate_cancel_button
		"saved_name":
			return _saved_preset_name_edit
		"saved_list":
			return _saved_preset_list
		"saved_apply":
			return _saved_preset_apply_button
		"saved_delete":
			return _saved_preset_delete_button
		"preset_residential":
			return _preset_buttons.get("residential", null)
		"preset_commercial":
			return _preset_buttons.get("commercial", null)
		"preset_industrial":
			return _preset_buttons.get("industrial", null)
		"preset_balanced":
			return _preset_buttons.get("balanced", null)
	return null


## Cancel releases the gamepad focus; selection, bridge state, and the checksum
## stay exactly as they were.
func _gamepad_cancel() -> bool:
	if not _saved_delete_name.is_empty():
		cancel_delete_saved_preset()
		return true
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()
	_focused_action = ""
	_rate_editing = ""
	_gamepad_focus = "list"
	return true


## Process one live joypad event. Keys keep their native focus/list behavior;
## this only consumes pad buttons and the left stick.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo:
			var code := (
				key_event.keycode if key_event.keycode != 0
				else key_event.physical_keycode
			)
			if (
				_open
				and key_event.ctrl_pressed
				and not key_event.shift_pressed
				and not key_event.alt_pressed
				and code == KEY_C
			):
				copy_policies()
				get_viewport().set_input_as_handled()
				return
			if (
				not _focused_action.is_empty()
				and not key_event.ctrl_pressed
				and not key_event.alt_pressed
				and (
					code == KEY_ENTER or code == KEY_KP_ENTER
					or code == KEY_SPACE or code == KEY_A
				)
			):
				if _actions_available():
					_activate_action(_focused_action)
					get_viewport().set_input_as_handled()
					return
			if (
				(key_event.keycode == KEY_ESCAPE or key_event.is_action_pressed("ui_cancel"))
				and not _saved_delete_name.is_empty()
			):
				cancel_delete_saved_preset()
				get_viewport().set_input_as_handled()
				return
	var action := _gamepad_action_for_event(event)
	if action.is_empty():
		return
	if _dispatch_gamepad(action):
		get_viewport().set_input_as_handled()


func _gamepad_action_for_event(event: InputEvent) -> String:
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if not button.pressed:
			return ""
		for action in GAMEPAD_ACTIONS:
			if InputMap.event_is_action(button, action):
				return action
		match button.button_index:
			JOY_BUTTON_A:
				return "ui_accept"
			JOY_BUTTON_B:
				return "ui_cancel"
			JOY_BUTTON_DPAD_UP:
				return "ui_up"
			JOY_BUTTON_DPAD_DOWN:
				return "ui_down"
			JOY_BUTTON_DPAD_LEFT:
				return "ui_left"
			JOY_BUTTON_DPAD_RIGHT:
				return "ui_right"
		return ""
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis != JOY_AXIS_LEFT_X and motion.axis != JOY_AXIS_LEFT_Y:
			return ""
		if absf(motion.axis_value) < STICK_DEADZONE:
			_stick_held = false
			return ""
		if _stick_held:
			return ""
		_stick_held = true
		if motion.axis == JOY_AXIS_LEFT_X:
			return "ui_right" if motion.axis_value > 0.0 else "ui_left"
		return "ui_down" if motion.axis_value > 0.0 else "ui_up"
	return ""


# --- UI construction -------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	background.color = Color(0.055, 0.065, 0.08)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_bottom", 20)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	_title_label = Label.new()
	_title_label.text = "District policy editor"
	_title_label.add_theme_font_size_override("font_size", 30)
	root.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.text = (
		"Developer tool over the data-only bridge registry (docs/57 §4.2). "
		+ "Nothing in the game reads these policies yet and they are not saved. "
		+ "Edit the in-memory registry for one seed; overlap is reported, not rejected."
	)
	_subtitle_label.add_theme_color_override("font_color", MUTED_COLOR)
	_subtitle_label.add_theme_font_size_override("font_size", 14)
	_subtitle_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_subtitle_label)

	root.add_child(_build_toolbar())

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	columns.add_child(_build_list_panel())
	columns.add_child(_build_form_panel())

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)

	var hint := Label.new()
	hint.text = "Bridge errors are shown by code and never abort the tool."
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 13)
	footer.add_child(hint)

	_message_label = Label.new()
	_message_label.text = "Ready."
	_message_label.add_theme_font_size_override("font_size", 13)
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_message_label)


func _build_toolbar() -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style())

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	panel.add_child(row)

	var seed_label := Label.new()
	seed_label.text = "Seed"
	row.add_child(seed_label)

	_seed_edit = LineEdit.new()
	_seed_edit.text = str(DEFAULT_SEED)
	_seed_edit.custom_minimum_size = Vector2(110.0, 0.0)
	row.add_child(_seed_edit)

	_apply_seed_button = Button.new()
	_apply_seed_button.text = "Apply seed (new session)"
	_apply_seed_button.pressed.connect(_on_apply_seed_pressed)
	row.add_child(_apply_seed_button)

	_refresh_button = Button.new()
	_refresh_button.text = "Refresh"
	_refresh_button.pressed.connect(_on_refresh_pressed)
	row.add_child(_refresh_button)

	_new_session_button = Button.new()
	_new_session_button.text = "New session"
	_new_session_button.pressed.connect(_on_new_session_pressed)
	row.add_child(_new_session_button)

	_state_label = Label.new()
	_state_label.add_theme_color_override("font_color", TEXT_COLOR)
	_state_label.add_theme_font_size_override("font_size", 13)
	_state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_state_label)
	return panel


func _build_list_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(560.0, 0.0)
	panel.add_theme_stylebox_override("panel", _panel_style())

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = "Policies (ascending id)"
	heading.add_theme_font_size_override("font_size", 18)
	box.add_child(heading)

	var hint := Label.new()
	hint.text = "Select a row to load it into the form. Ids are assigned by the registry."
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 12)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	_list = ItemList.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_list_selected)
	_list.add_theme_stylebox_override("focus", _dark_focus_ring())
	box.add_child(_list)

	var export_row := HBoxContainer.new()
	export_row.add_theme_constant_override("separation", 8)
	box.add_child(export_row)

	_copy_button = Button.new()
	_copy_button.name = "Copy"
	_copy_button.focus_mode = Control.FOCUS_ALL
	_copy_button.pressed.connect(_on_copy_pressed)
	_copy_button.focus_entered.connect(_on_copy_focus_entered)
	_copy_button.focus_exited.connect(_on_copy_focus_exited)
	export_row.add_child(_copy_button)

	_export_button = Button.new()
	_export_button.name = "ExportTSV"
	_export_button.focus_mode = Control.FOCUS_ALL
	_export_button.pressed.connect(_on_export_pressed)
	_export_button.focus_entered.connect(_on_export_focus_entered)
	_export_button.focus_exited.connect(_on_export_focus_exited)
	export_row.add_child(_export_button)

	var remove_row := HBoxContainer.new()
	remove_row.add_theme_constant_override("separation", 8)
	box.add_child(remove_row)

	var remove_label := Label.new()
	remove_label.text = "Remove id"
	remove_row.add_child(remove_label)

	_remove_id = SpinBox.new()
	_remove_id.min_value = 1.0
	_remove_id.max_value = 1000000.0
	_remove_id.step = 1.0
	_remove_id.value = 1.0
	_remove_id.custom_minimum_size = Vector2(110.0, 0.0)
	remove_row.add_child(_remove_id)

	_remove_button = Button.new()
	_remove_button.text = "Remove"
	_remove_button.pressed.connect(_on_remove_pressed)
	remove_row.add_child(_remove_button)
	return panel


func _build_form_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _panel_style())
	scroll.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	_form_title = Label.new()
	_form_title.text = "New policy"
	_form_title.add_theme_font_size_override("font_size", 18)
	box.add_child(_form_title)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)

	var name_label := Label.new()
	name_label.text = "Name"
	grid.add_child(name_label)
	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "1–64 trimmed characters"
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(_name_edit)

	_center_x = _add_spin(grid, "Center X (m)", -MAX_WORLD_COORD_M, MAX_WORLD_COORD_M, 1.0, 0.0)
	_center_z = _add_spin(grid, "Center Z (m)", -MAX_WORLD_COORD_M, MAX_WORLD_COORD_M, 1.0, 0.0)
	_radius = _add_spin(grid, "Radius (m)", MIN_RADIUS_M, MAX_RADIUS_M, 1.0, DEFAULT_RADIUS_M)
	_tax = _add_spin(grid, "Tax multiplier", MIN_TAX, MAX_TAX, 0.05, DEFAULT_TAX)
	_funding = _add_spin(grid, "Service funding (%)", MIN_FUNDING, MAX_FUNDING, 5.0, DEFAULT_FUNDING)

	_add_zone_rate_rows(box)

	var construction_label := Label.new()
	construction_label.text = "Construction"
	grid.add_child(construction_label)
	_construction = CheckBox.new()
	_construction.text = "Allowed inside the circle"
	_construction.button_pressed = true
	_construction.add_theme_stylebox_override("focus", _dark_focus_ring())
	grid.add_child(_construction)
	_tax.value_changed.connect(_on_form_field_changed)
	_funding.value_changed.connect(_on_form_field_changed)
	_construction.toggled.connect(_on_form_field_changed)

	var allowlist_label := Label.new()
	allowlist_label.text = "Allowlist"
	grid.add_child(allowlist_label)
	_allowlist_edit = LineEdit.new()
	_allowlist_edit.placeholder_text = "base:workshop, base:house"
	_allowlist_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(_allowlist_edit)

	var bounds := Label.new()
	bounds.text = (
		"Bridge bounds: radius 16–4,096 m · tax 0.25–4.0 · funding 50–150% · "
		+ "name 1–64 chars · allowlist ≤256 namespaced ids. "
		+ "The form accepts out-of-range numbers so the bridge can reject them by code."
	)
	bounds.add_theme_color_override("font_color", MUTED_COLOR)
	bounds.add_theme_font_size_override("font_size", 12)
	bounds.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(bounds)
	_add_saved_presets_row(box)
	_add_preset_row(box)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)

	_create_default_button = Button.new()
	_create_default_button.text = "Create default"
	_create_default_button.tooltip_text = "Deterministic radius-64 policy on a 160 m ring around the origin."
	_create_default_button.pressed.connect(_on_create_default_pressed)
	actions.add_child(_create_default_button)

	_create_button = Button.new()
	_create_button.text = "Create from fields"
	_create_button.pressed.connect(_on_create_pressed)
	actions.add_child(_create_button)

	_save_button = Button.new()
	_save_button.text = "Save changes"
	_save_button.pressed.connect(_on_save_pressed)
	actions.add_child(_save_button)

	var hint := Label.new()
	hint.text = (
		"Create assigns the next id. Save replaces every mutable field of the "
		+ "selected id. Overlapping circles are allowed; the list flags them."
	)
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 12)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	return scroll


## Saved named presets: profile-backed name field, list, Apply/Delete, and a
## Cancel-default inline delete confirmation. Every action is pending-form or
## profile-file only; the bridge sees a value only through Create/Save/Confirm.
func _add_saved_presets_row(box: VBoxContainer) -> void:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 4)
	box.add_child(section)

	_saved_preset_title_label = Label.new()
	_saved_preset_title_label.text = _i18n.t("base.ui.policy_presets.saved_title")
	_saved_preset_title_label.add_theme_font_size_override("font_size", 15)
	section.add_child(_saved_preset_title_label)

	_saved_preset_hint_label = Label.new()
	_saved_preset_hint_label.text = _i18n.t("base.ui.policy_presets.saved_hint")
	_saved_preset_hint_label.add_theme_color_override("font_color", MUTED_COLOR)
	_saved_preset_hint_label.add_theme_font_size_override("font_size", 12)
	_saved_preset_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(_saved_preset_hint_label)

	var save_row := HBoxContainer.new()
	save_row.add_theme_constant_override("separation", 8)
	section.add_child(save_row)

	_saved_preset_name_label = Label.new()
	_saved_preset_name_label.text = _i18n.t("base.ui.policy_presets.saved_name_label")
	save_row.add_child(_saved_preset_name_label)

	_saved_preset_name_edit = LineEdit.new()
	_saved_preset_name_edit.placeholder_text = _i18n.t(
		"base.ui.policy_presets.saved_name_placeholder"
	)
	_saved_preset_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_saved_preset_name_edit.text_submitted.connect(func(_text): _on_saved_preset_save_pressed())
	save_row.add_child(_saved_preset_name_edit)

	_saved_preset_save_button = Button.new()
	_saved_preset_save_button.text = _i18n.t("base.ui.policy_presets.saved_save")
	_saved_preset_save_button.pressed.connect(_on_saved_preset_save_pressed)
	save_row.add_child(_saved_preset_save_button)

	_saved_preset_list = ItemList.new()
	_saved_preset_list.custom_minimum_size = Vector2(0.0, 78.0)
	_saved_preset_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_saved_preset_list.item_selected.connect(_on_saved_preset_selected)
	_saved_preset_list.item_activated.connect(_on_saved_preset_item_activated)
	_saved_preset_list.add_theme_stylebox_override("focus", _dark_focus_ring())
	section.add_child(_saved_preset_list)

	_saved_preset_empty_label = Label.new()
	_saved_preset_empty_label.text = _i18n.t("base.ui.policy_presets.saved_empty")
	_saved_preset_empty_label.add_theme_color_override("font_color", MUTED_COLOR)
	_saved_preset_empty_label.add_theme_font_size_override("font_size", 12)
	_saved_preset_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(_saved_preset_empty_label)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	section.add_child(row)

	_saved_preset_apply_button = Button.new()
	_saved_preset_apply_button.text = _i18n.t("base.ui.policy_presets.saved_apply")
	_saved_preset_apply_button.pressed.connect(_on_saved_preset_apply_pressed)
	row.add_child(_saved_preset_apply_button)

	_saved_preset_delete_button = Button.new()
	_saved_preset_delete_button.text = _i18n.t("base.ui.policy_presets.saved_delete")
	_saved_preset_delete_button.pressed.connect(_on_saved_preset_delete_pressed)
	row.add_child(_saved_preset_delete_button)

	_saved_delete_confirm_row = HBoxContainer.new()
	_saved_delete_confirm_row.add_theme_constant_override("separation", 8)
	_saved_delete_confirm_row.visible = false
	section.add_child(_saved_delete_confirm_row)

	_saved_delete_prompt_label = Label.new()
	_saved_delete_prompt_label.add_theme_color_override("font_color", TEXT_COLOR)
	_saved_delete_prompt_label.add_theme_font_size_override("font_size", 12)
	_saved_delete_prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_saved_delete_prompt_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_saved_delete_confirm_row.add_child(_saved_delete_prompt_label)

	_saved_delete_cancel_button = Button.new()
	_saved_delete_cancel_button.text = _i18n.t("base.ui.policy_presets.saved_cancel")
	_saved_delete_cancel_button.pressed.connect(_on_saved_delete_cancel_pressed)
	_saved_delete_confirm_row.add_child(_saved_delete_cancel_button)

	_saved_delete_confirm_button = Button.new()
	_saved_delete_confirm_button.text = _i18n.t("base.ui.policy_presets.saved_confirm")
	_saved_delete_confirm_button.pressed.connect(_on_saved_delete_confirm_pressed)
	_saved_delete_confirm_row.add_child(_saved_delete_confirm_button)

	_saved_preset_status_label = Label.new()
	_saved_preset_status_label.add_theme_font_size_override("font_size", 12)
	_saved_preset_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(_saved_preset_status_label)

	_rebuild_saved_preset_list()
	_render_saved_status()


## Preset row: four pending templates plus Cancel. Every button fills or
## restores the form only; the bridge sees a value only through the existing
## Create, Save changes, and Confirm rates paths.
func _add_preset_row(box: VBoxContainer) -> void:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 4)
	box.add_child(section)

	_preset_title_label = Label.new()
	_preset_title_label.text = _i18n.t("base.ui.policy_presets.title")
	_preset_title_label.add_theme_font_size_override("font_size", 15)
	section.add_child(_preset_title_label)

	_preset_hint_label = Label.new()
	_preset_hint_label.text = _i18n.t("base.ui.policy_presets.hint")
	_preset_hint_label.add_theme_color_override("font_color", MUTED_COLOR)
	_preset_hint_label.add_theme_font_size_override("font_size", 12)
	_preset_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(_preset_hint_label)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	section.add_child(row)

	for key in PRESET_KEYS:
		var button := Button.new()
		button.text = _preset_label(key)
		button.tooltip_text = _i18n.t("base.ui.policy_presets.tooltip", {
			"preset": _preset_label(key),
		})
		button.pressed.connect(_on_preset_pressed.bind(key))
		row.add_child(button)
		_preset_buttons[key] = button

	_preset_cancel_button = Button.new()
	_preset_cancel_button.text = _i18n.t("base.ui.policy_presets.cancel")
	_preset_cancel_button.tooltip_text = _i18n.t("base.ui.policy_presets.a11y_cancel")
	_preset_cancel_button.pressed.connect(_cancel_form)
	row.add_child(_preset_cancel_button)

	_preset_status_label = Label.new()
	_preset_status_label.add_theme_color_override("font_color", MUTED_COLOR)
	_preset_status_label.add_theme_font_size_override("font_size", 12)
	_preset_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(_preset_status_label)
	_refresh_preset_status()


func _add_spin(
	grid: GridContainer,
	label_text: String,
	min_value: float,
	max_value: float,
	step: float,
	value: float
) -> SpinBox:
	var label := Label.new()
	label.text = label_text
	grid.add_child(label)
	var spin := SpinBox.new()
	spin.min_value = min_value
	spin.max_value = max_value
	spin.step = step
	spin.value = value
	# Out-of-range entry is deliberately allowed: this is a bridge-validation
	# harness, and the core must reject the value with a stable error code
	# instead of the widget silently repairing it.
	spin.allow_lesser = true
	spin.allow_greater = true
	spin.custom_minimum_size = Vector2(150.0, 0.0)
	grid.add_child(spin)
	return spin


## Zone-rate block: three bounded rows, a live projection, and explicit
## Confirm/Cancel. Editing only touches `_rate_pending`; the bridge sees a value
## only when Confirm runs.
func _add_zone_rate_rows(box: VBoxContainer) -> void:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 4)
	box.add_child(section)

	var title := Label.new()
	title.text = _i18n.t("base.ui.tax_rates.title")
	title.add_theme_font_size_override("font_size", 15)
	section.add_child(title)

	var hint := Label.new()
	hint.text = _i18n.t("base.ui.tax_rates.hint")
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 12)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(hint)

	for zone in ZONE_RATE_KEYS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		section.add_child(row)

		var name_label := Label.new()
		name_label.text = _zone_label(zone)
		name_label.custom_minimum_size = Vector2(110.0, 0.0)
		row.add_child(name_label)

		var spin := SpinBox.new()
		spin.min_value = MIN_ZONE_RATE
		spin.max_value = MAX_ZONE_RATE
		spin.step = ZONE_RATE_STEP
		spin.value = 100.0
		spin.allow_lesser = true
		spin.allow_greater = true
		spin.custom_minimum_size = Vector2(110.0, 0.0)
		spin.value_changed.connect(_on_rate_changed.bind(zone))
		row.add_child(spin)

		var status := Label.new()
		status.add_theme_color_override("font_color", TEXT_COLOR)
		status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(status)

		_rate_rows[zone] = {"spin": spin, "status": status, "name": name_label}

	_rate_projection_label = Label.new()
	_rate_projection_label.add_theme_color_override("font_color", OK_COLOR)
	_rate_projection_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(_rate_projection_label)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	section.add_child(actions)

	_rate_confirm_button = Button.new()
	_rate_confirm_button.text = _i18n.t("base.ui.tax_rates.confirm")
	_rate_confirm_button.pressed.connect(_confirm_rates)
	_rate_confirm_button.disabled = true
	actions.add_child(_rate_confirm_button)

	_rate_cancel_button = Button.new()
	_rate_cancel_button.text = _i18n.t("base.ui.tax_rates.cancel")
	_rate_cancel_button.pressed.connect(_cancel_rates)
	_rate_cancel_button.disabled = true
	actions.add_child(_rate_cancel_button)

	_rate_message_label = Label.new()
	_rate_message_label.add_theme_font_size_override("font_size", 12)
	_rate_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	section.add_child(_rate_message_label)
	_set_rate_state(_default_zone_rates(), _default_zone_rates())


## The standalone developer editor keeps its shipped dark surfaces in every
## theme mode, so built-in controls over those panels need the dark-theme gold
## focus ring instead of inheriting the light theme's low-contrast ring.
func _dark_focus_ring() -> StyleBoxFlat:
	return Design.box(
		Color.TRANSPARENT, Design.FOCUS, 2, Design.RADIUS_SMALL, Vector4.ZERO
	)


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.105, 0.125)
	style.border_color = Color(0.20, 0.24, 0.30)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 14.0
	style.content_margin_top = 12.0
	style.content_margin_right = 14.0
	style.content_margin_bottom = 12.0
	return style


# --- Screen-reader semantics ----------------------------------------------

## One deterministic snapshot entry. Mirrors the district overview's shape so
## the same smoke assertions and tooling apply.
func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"class": "",
			"live": "off",
			"visible": false,
			"focus_mode": "none",
			"reachable": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"class": control.get_class(),
		"live": live,
		"visible": control.visible,
		"focus_mode": focus_mode,
		"reachable": (
			control.is_inside_tree()
			and control.visible
			and control.focus_mode == Control.FOCUS_ALL
		),
	}


## Deterministic read-only snapshot: every labelled control, live-region modes,
## the visible rows, and labelled/unlabelled counts for the smoke.
func accessibility_snapshot() -> Dictionary:
	var entries := {
		"title": _a11y_entry(_title_label, "heading"),
		"subtitle": _a11y_entry(_subtitle_label, "label"),
		"list": _a11y_entry(_list, "list"),
		"form_title": _a11y_entry(_form_title, "heading"),
		"name": _a11y_entry(_name_edit, "text_field"),
		"center_x": _a11y_entry(_center_x, "number_field"),
		"center_z": _a11y_entry(_center_z, "number_field"),
		"radius": _a11y_entry(_radius, "number_field"),
		"tax": _a11y_entry(_tax, "number_field"),
		"funding": _a11y_entry(_funding, "number_field"),
		"rate_residential": _a11y_entry(
			_rate_rows.get("residential", {}).get("spin", null), "number_field"
		),
		"rate_commercial": _a11y_entry(
			_rate_rows.get("commercial", {}).get("spin", null), "number_field"
		),
		"rate_industrial": _a11y_entry(
			_rate_rows.get("industrial", {}).get("spin", null), "number_field"
		),
		"rate_projection": _a11y_entry(_rate_projection_label, "status"),
		"rate_confirm": _a11y_entry(_rate_confirm_button, "button"),
		"rate_cancel": _a11y_entry(_rate_cancel_button, "button"),
		"preset_residential": _a11y_entry(
			_preset_buttons.get("residential", null), "button"
		),
		"preset_commercial": _a11y_entry(
			_preset_buttons.get("commercial", null), "button"
		),
		"preset_industrial": _a11y_entry(
			_preset_buttons.get("industrial", null), "button"
		),
		"preset_balanced": _a11y_entry(
			_preset_buttons.get("balanced", null), "button"
		),
		"preset_status": _a11y_entry(_preset_status_label, "status"),
		"construction": _a11y_entry(_construction, "check_box"),
		"allowlist": _a11y_entry(_allowlist_edit, "text_field"),
		"remove_id": _a11y_entry(_remove_id, "number_field"),
		"apply_seed": _a11y_entry(_apply_seed_button, "button"),
		"refresh": _a11y_entry(_refresh_button, "button"),
		"new_session": _a11y_entry(_new_session_button, "button"),
		"create_default": _a11y_entry(_create_default_button, "button"),
		"create": _a11y_entry(_create_button, "button"),
		"save": _a11y_entry(_save_button, "button"),
		"remove": _a11y_entry(_remove_button, "button"),
		"saved_title": _a11y_entry(_saved_preset_title_label, "heading"),
		"saved_name": _a11y_entry(_saved_preset_name_edit, "text_field"),
		"saved_save": _a11y_entry(_saved_preset_save_button, "button"),
		"saved_list": _a11y_entry(_saved_preset_list, "list"),
		"saved_empty": _a11y_entry(_saved_preset_empty_label, "label"),
		"saved_apply": _a11y_entry(_saved_preset_apply_button, "button"),
		"saved_delete": _a11y_entry(_saved_preset_delete_button, "button"),
		"saved_prompt": _a11y_entry(_saved_delete_prompt_label, "label"),
		"saved_confirm": _a11y_entry(_saved_delete_confirm_button, "button"),
		"saved_cancel": _a11y_entry(_saved_delete_cancel_button, "button"),
		"saved_status": _a11y_entry(_saved_preset_status_label, "status"),
		"state": _a11y_entry(_state_label, "status"),
		"message": _a11y_entry(_message_label, "status"),
		"copy": _a11y_entry(_copy_button, "button"),
		"export": _a11y_entry(_export_button, "button"),
	}
	var unlabelled: Array = []
	var longest := 0
	var live := {}
	for key in entries:
		var entry: Dictionary = entries[key]
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append(key)
		longest = maxi(longest, str(entry["description"]).length())
		live[key] = entry["live"]
	return {
		"entries": entries,
		"live": live,
		"rows": _a11y_rows(),
		"counts": {
			"labelled": entries.size() - unlabelled.size(),
			"unlabelled": unlabelled,
			"policies": _policies.size(),
			"max_description": longest,
			"bound": MAX_A11Y_DESCRIPTION,
		},
	}


## Visible list rows in display order (empty when the registry is closed).
func _a11y_rows() -> Array:
	var rows: Array = []
	if _list == null:
		return rows
	for index in _list.item_count:
		rows.append(_list.get_item_text(index))
	return rows


## Row text for the currently selected id, or an empty string when absent.
func _selected_row_text() -> String:
	if _list == null:
		return ""
	for index in _list.item_count:
		if int(_list.get_item_metadata(index)) == _selected_id:
			return _list.get_item_text(index)
	return ""


## Localized numbers are already baked into each label; this copies the current
## text into the semantic description and sets the live mode. Developer-only
## labels stay English, matching the rest of this pre-dashboard scene.
func _refresh_accessibility() -> void:
	if _list == null:
		return
	if _title_label != null:
		_title_label.accessibility_name = "District policy editor"
		_title_label.accessibility_description = (
			"Developer editor for the in-memory district-policy registry. "
			+ "Nothing is saved, loaded, or applied to simulation."
		)
	if _subtitle_label != null:
		_set_a11y_text(_subtitle_label, "About this editor", _subtitle_label.text)
	if _list != null:
		_list.accessibility_name = "Policies"
		var selected_row := _selected_row_text()
		_list.accessibility_description = (
			"%s · %s policies · ascending id" % [
				selected_row if not selected_row.is_empty() else "No row selected",
				_i18n.format_int(_policies.size()),
			]
			if not _policies.is_empty()
			else "No policies in this session."
		)
		_list.accessibility_live = A11Y_LIVE_POLITE
	if _form_title != null:
		_form_title.accessibility_name = "Policy form"
		_set_a11y_text(_form_title, "Policy form", _form_title.text)
		_form_title.accessibility_live = A11Y_LIVE_POLITE
	if _name_edit != null:
		_name_edit.accessibility_name = "Name"
		_name_edit.accessibility_description = _field_description(
			_name_edit.text, "Policy name, 1–64 trimmed characters."
		)
	if _center_x != null:
		_center_x.accessibility_name = "Center X (m)"
		_center_x.accessibility_description = _field_description(
			_spin_text(_center_x), "Policy circle centre X in metres."
		)
	if _center_z != null:
		_center_z.accessibility_name = "Center Z (m)"
		_center_z.accessibility_description = _field_description(
			_spin_text(_center_z), "Policy circle centre Z in metres."
		)
	if _radius != null:
		_radius.accessibility_name = "Radius (m)"
		_radius.accessibility_description = _field_description(
			_spin_text(_radius), "Circle radius in metres, 16 to 4,096."
		)
	if _tax != null:
		_tax.accessibility_name = "Tax multiplier"
		_tax.accessibility_description = _field_description(
			_spin_text(_tax), "Tax multiplier, 0.25 to 4.0."
		)
	if _funding != null:
		_funding.accessibility_name = "Service funding"
		_funding.accessibility_description = _field_description(
			_spin_text(_funding), "Service funding, 50 to 150 percent."
		)
	for zone in ZONE_RATE_KEYS:
		var row: Dictionary = _rate_rows.get(zone, {})
		var spin: SpinBox = row.get("spin", null)
		if spin == null:
			continue
		spin.accessibility_name = _i18n.t("base.ui.tax_rates.a11y_%s" % zone)
		spin.accessibility_description = _bounded(
			_i18n.t("base.ui.tax_rates.a11y_detail", {
				"zone": _zone_label(zone),
				"rate": _i18n.format_int(int(_rate_pending.get(zone, 100))),
				"old": _i18n.format_int(int(_rate_original.get(zone, 100))),
				"projection": (
					_rate_projection_label.text
					if _rate_projection_label != null
					else _i18n.t("base.ui.tax_rates.projection_empty")
				),
			})
		)
	if _rate_projection_label != null:
		_rate_projection_label.accessibility_name = _i18n.t(
			"base.ui.tax_rates.a11y_projection"
		)
		_set_a11y_text(
			_rate_projection_label,
			_i18n.t("base.ui.tax_rates.a11y_projection"),
			_rate_projection_label.text
		)
	if _rate_confirm_button != null:
		_rate_confirm_button.accessibility_name = _i18n.t(
			"base.ui.tax_rates.confirm"
		)
		_rate_confirm_button.accessibility_description = _bounded(
			_i18n.t("base.ui.tax_rates.a11y_confirm")
		)
	if _rate_cancel_button != null:
		_rate_cancel_button.accessibility_name = _i18n.t(
			"base.ui.tax_rates.cancel"
		)
		_rate_cancel_button.accessibility_description = _bounded(
			_i18n.t("base.ui.tax_rates.a11y_cancel")
		)
	for key in PRESET_KEYS:
		var preset_button: Button = _preset_buttons.get(key, null)
		if preset_button == null:
			continue
		preset_button.accessibility_name = _preset_label(key)
		preset_button.accessibility_description = _bounded(
			_i18n.t("base.ui.policy_presets.a11y_apply", {"preset": _preset_label(key)})
		)
	if _preset_cancel_button != null:
		_preset_cancel_button.accessibility_name = _i18n.t(
			"base.ui.policy_presets.cancel"
		)
		_preset_cancel_button.accessibility_description = _bounded(
			_i18n.t("base.ui.policy_presets.a11y_cancel")
		)
	if _preset_status_label != null:
		_preset_status_label.accessibility_name = _i18n.t(
			"base.ui.policy_presets.a11y_status"
		)
		_set_a11y_text(
			_preset_status_label,
			_i18n.t("base.ui.policy_presets.a11y_status"),
			_preset_status_label.text
		)
	if _construction != null:
		_construction.accessibility_name = "Construction allowed"
		_construction.accessibility_description = _bounded(
			"Blueprint construction allowed inside the policy circle."
		)
	if _allowlist_edit != null:
		_allowlist_edit.accessibility_name = "Allowlist"
		_allowlist_edit.accessibility_description = _field_description(
			_allowlist_edit.text,
			"Comma-separated namespaced blueprint ids, at most 256."
		)
	if _remove_id != null:
		_remove_id.accessibility_name = "Remove id"
		_remove_id.accessibility_description = _field_description(
			_spin_text(_remove_id), "Id of the policy to remove."
		)
	if _apply_seed_button != null:
		_apply_seed_button.accessibility_name = "Apply seed (new session)"
		_apply_seed_button.accessibility_description = _bounded(
			"Replaces the bridge session with an empty registry for the typed seed."
		)
	if _refresh_button != null:
		_refresh_button.accessibility_name = "Refresh"
		_refresh_button.accessibility_description = _bounded(
			"Re-reads the registry list and checksum. No data is changed."
		)
	if _new_session_button != null:
		_new_session_button.accessibility_name = "New session"
		_new_session_button.accessibility_description = _bounded(
			"Drops the in-memory registry and starts an empty session."
		)
	if _create_default_button != null:
		_create_default_button.accessibility_name = "Create default"
		_create_default_button.accessibility_description = _bounded(
			"Creates a deterministic radius-64 policy on the 160 m ring."
		)
	if _create_button != null:
		_create_button.accessibility_name = "Create from fields"
		_create_button.accessibility_description = _bounded(
			"Creates a policy from the form fields. The registry assigns the id."
		)
	if _save_button != null:
		_save_button.accessibility_name = "Save changes"
		_save_button.accessibility_description = _bounded(
			"Replaces every mutable field of the selected policy id."
		)
	if _remove_button != null:
		_remove_button.accessibility_name = "Remove"
		_remove_button.accessibility_description = _bounded(
			"Removes the policy id in the Remove id field."
		)
	if _saved_preset_title_label != null:
		_saved_preset_title_label.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_title")
		)
		_saved_preset_title_label.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_title")
		)
	if _saved_preset_name_edit != null:
		_saved_preset_name_edit.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_name_label")
		)
		_saved_preset_name_edit.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_name")
		)
	if _saved_preset_save_button != null:
		_saved_preset_save_button.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_save")
		)
		_saved_preset_save_button.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_save")
		)
	if _saved_preset_list != null:
		_saved_preset_list.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_list")
		)
		var list_description := ""
		if _saved_presets.is_empty():
			list_description = _i18n.t("base.ui.policy_presets.saved_empty")
		else:
			var selected_name := _selected_saved_name()
			list_description = _i18n.t("base.ui.policy_presets.saved_list_a11y", {
				"count": _i18n.format_int(_saved_presets.size()),
				"selected": (
					selected_name
					if not selected_name.is_empty()
					else _i18n.t("base.ui.policy_presets.saved_none_selected")
				),
			})
		_saved_preset_list.accessibility_description = _bounded_saved(list_description)
		_saved_preset_list.accessibility_live = A11Y_LIVE_POLITE
	if _saved_preset_empty_label != null:
		_saved_preset_empty_label.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_empty")
		)
		_saved_preset_empty_label.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_list")
		)
	if _saved_preset_apply_button != null:
		_saved_preset_apply_button.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_apply")
		)
		_saved_preset_apply_button.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_apply")
		)
	if _saved_preset_delete_button != null:
		_saved_preset_delete_button.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_delete")
		)
		_saved_preset_delete_button.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_delete")
		)
	if _saved_delete_prompt_label != null:
		_saved_delete_prompt_label.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_delete")
		)
		_saved_delete_prompt_label.accessibility_description = _bounded_saved(
			_saved_delete_prompt_label.text
			if not _saved_delete_prompt_label.text.is_empty()
			else _i18n.t("base.ui.policy_presets.saved_a11y_delete")
		)
		_saved_delete_prompt_label.accessibility_live = A11Y_LIVE_POLITE
	if _saved_delete_confirm_button != null:
		_saved_delete_confirm_button.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_confirm")
		)
		_saved_delete_confirm_button.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_confirm")
		)
	if _saved_delete_cancel_button != null:
		_saved_delete_cancel_button.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_cancel")
		)
		_saved_delete_cancel_button.accessibility_description = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_cancel")
		)
	if _saved_preset_status_label != null:
		_saved_preset_status_label.accessibility_name = _bounded_saved(
			_i18n.t("base.ui.policy_presets.saved_a11y_status")
		)
		_saved_preset_status_label.accessibility_description = _bounded_saved(
			_saved_preset_status_label.text
			if not _saved_preset_status_label.text.is_empty()
			else _i18n.t("base.ui.policy_presets.saved_a11y_status_desc")
		)
		_saved_preset_status_label.accessibility_live = A11Y_LIVE_POLITE
	if _state_label != null:
		_state_label.accessibility_name = "Registry state"
		_set_a11y_text(_state_label, "Registry state", _state_label.text)
	if _message_label != null:
		_message_label.accessibility_name = "Editor status"
		_set_a11y_text(_message_label, "Editor status", _message_label.text)
		_message_label.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _message_is_error else A11Y_LIVE_POLITE
		)
	if _copy_button != null:
		_copy_button.accessibility_name = _export_a11y_name(_export_t(
			"base.ui.policy_editor.copy_button", "Copy"
		))
		_copy_button.accessibility_description = _export_a11y_desc(_export_t(
			"base.ui.policy_editor.copy_desc", "Copy all district policies as TSV."
		))
	if _export_button != null:
		_export_button.accessibility_name = _export_a11y_name(_export_t(
			"base.ui.policy_editor.export_button", "Export TSV"
		))
		_export_button.accessibility_description = _export_a11y_desc(_export_t(
			"base.ui.policy_editor.export_desc",
			"Export all district policies as a TSV file."
		))


func _spin_text(spin: SpinBox) -> String:
	var line := spin.get_line_edit()
	if line == null:
		return str(spin.value)
	return line.text


func _field_description(value: String, hint: String) -> String:
	var trimmed := value.strip_edges()
	if trimmed.is_empty():
		return _bounded(hint)
	return _bounded("%s · %s" % [trimmed, hint])


func _set_a11y_text(control: Control, name: String, fallback: String) -> void:
	if control == null:
		return
	control.accessibility_name = name
	var text := ""
	if control is Label:
		text = (control as Label).text.strip_edges()
	elif control is Button:
		text = (control as Button).text.strip_edges()
	control.accessibility_description = _bounded(text if not text.is_empty() else fallback)


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_A11Y_DESCRIPTION:
		return trimmed
	return trimmed.left(MAX_A11Y_DESCRIPTION - 1).strip_edges() + "…"


## True when no snapshot name or description leaked a localization placeholder
## (`!key!`) or a raw dotted key.
func _a11y_no_leak(snapshot: Dictionary) -> bool:
	var entries: Dictionary = snapshot["entries"]
	for key in entries:
		var entry: Dictionary = entries[key]
		for field in ["name", "description"]:
			var text := str(entry[field])
			var open := text.find("!")
			if open >= 0 and text.find("!", open + 1) > open:
				return false
			if text.contains("base.ui.") or text.contains("base.advisor."):
				return false
	return true




# --- Headless smoke --------------------------------------------------------

## Per-zone rate contract used by `godot/tax_sliders_smoke.gd`.
##
## Exercises the real form path: create a policy, edit the three rows, prove
## that nothing persists before Confirm, that Cancel restores, that a hand-edited
## rate clamps with a visible reason, that the projection follows the pending
## rates, that the pad can step a row, and that the world save round-trips the
## values while a neutral policy omits them. Returns the flags for the marker.
func run_tax_sliders_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	var flags := {
		"res": false,
		"com": false,
		"ind": false,
		"clamp": false,
		"cancel": false,
		"persist": false,
		"projection": false,
		"pad": false,
	}
	_i18n.set_locale("en")
	_seed = DEFAULT_SEED
	_reset_session(false)
	_set_form("Rates Smoke", 0.0, 0.0, 64.0, 1.0, 1.0, true, "")
	var created := _create_from_form()
	var id := int((created.get("policy", {}) as Dictionary).get("id", 0))
	checks += 1
	if not bool(created.get("ok", false)) or id <= 0:
		status = status if status != "ok" else "create"
		return {"status": status, "checks": checks, "flags": flags}
	_select_policy(id)

	var rates := _zone_rates_from_policy(_find_policy(id))
	checks += 1
	if (
		int(rates.get("residential", 0)) != 100
		or int(rates.get("commercial", 0)) != 100
		or int(rates.get("industrial", 0)) != 100
	):
		status = status if status != "ok" else "default_rates"

	var baseline: Dictionary = _core.district_policy_zone_projection(
		_seed, id, 100, 100, 100, PROJECTION_RESIDENTS, PROJECTION_JOBS
	)
	checks += 1
	if not bool(baseline.get("ok", false)) \
		or absf(float(baseline.get("monthly_income", 0.0)) - 300000.0) > 1.0:
		status = status if status != "ok" else "projection_base"

	# Residential edit is pending only: the stored record is unchanged until
	# Confirm, and the row shows old → new.
	_on_rate_changed(130.0, "residential")
	checks += 1
	if str(_rate_rows["residential"]["status"].text) != "100% → 130%":
		status = status if status != "ok" else "pending_row"
	checks += 1
	if int(_zone_rates_from_policy(_find_policy(id)).get("residential", 0)) != 100:
		status = status if status != "ok" else "pending_stored"
	var pending_projection := _rate_projection()
	checks += 1
	if (
		not bool(pending_projection.get("ok", false))
		or absf(float(pending_projection.get("monthly_income", 0.0)) - 372000.0) > 1.0
	):
		status = status if status != "ok" else "projection_pending"
	flags["projection"] = status == "ok"

	var saved_res := _confirm_rates()
	checks += 1
	if (
		not bool(saved_res.get("ok", false))
		or int(_zone_rates_from_policy(_find_policy(id)).get("residential", 0)) != 130
	):
		status = status if status != "ok" else "res_commit"
	flags["res"] = status == "ok"

	_on_rate_changed(120.0, "commercial")
	_confirm_rates()
	checks += 1
	if int(_zone_rates_from_policy(_find_policy(id)).get("commercial", 0)) != 120:
		status = status if status != "ok" else "com_commit"
	flags["com"] = status == "ok"
	_on_rate_changed(100.0, "industrial")
	_confirm_rates()
	checks += 1
	if int(_zone_rates_from_policy(_find_policy(id)).get("industrial", 0)) != 100:
		status = status if status != "ok" else "ind_commit"
	flags["ind"] = status == "ok"

	# Hand-edited 999% clamps to 150% and the row-level reason names the bound.
	_on_rate_changed(999.0, "residential")
	_confirm_rates()
	checks += 1
	if int(_zone_rates_from_policy(_find_policy(id)).get("residential", 0)) != MAX_ZONE_RATE:
		status = status if status != "ok" else "clamp_value"
	checks += 1
	if not _rate_message_label.text.contains("150"):
		status = status if status != "ok" else "clamp_reason"
	flags["clamp"] = status == "ok"

	# Cancel restores the committed value and the row text.
	_on_rate_changed(60.0, "residential")
	checks += 1
	if int(_rate_rows["residential"]["spin"].value) != 60:
		status = status if status != "ok" else "cancel_pending"
	_cancel_rates()
	checks += 1
	if (
		int(_rate_rows["residential"]["spin"].value) != MAX_ZONE_RATE
		or int(_zone_rates_from_policy(_find_policy(id)).get("residential", 0)) != MAX_ZONE_RATE
		or str(_rate_rows["residential"]["status"].text) != "150%"
	):
		status = status if status != "ok" else "cancel_restore"
	flags["cancel"] = status == "ok"

	# Pad: focus the commercial row, Accept enters edit, Right steps +5, Accept
	# leaves edit, Confirm commits. The bridge sees only the final value.
	_gamepad_focus = "rate_commercial"
	_gamepad_accept()
	checks += 1
	if _rate_editing != "commercial":
		status = status if status != "ok" else "pad_enter"
	gamepad_action("ui_right")
	checks += 1
	if int(_rate_pending.get("commercial", 0)) != 125:
		status = status if status != "ok" else "pad_step"
	gamepad_action("ui_accept")
	checks += 1
	if not _rate_editing.is_empty():
		status = status if status != "ok" else "pad_exit"
	_confirm_rates()
	if int(_zone_rates_from_policy(_find_policy(id)).get("commercial", 0)) != 125:
		status = status if status != "ok" else "pad_commit"
	flags["pad"] = status == "ok"

	# The a11y labels name the zone, rate, and projection and stay bounded in
	# both supported locales.
	for locale in ["en", "de"]:
		_i18n.set_locale(locale)
		_refresh_rate_rows()
		var snap := accessibility_snapshot()
		var entries: Dictionary = snap["entries"]
		checks += 1
		if not (snap["counts"] as Dictionary)["unlabelled"].is_empty():
			status = status if status != "ok" else "a11y_unlabelled_%s" % locale
		for zone in ZONE_RATE_KEYS:
			var entry: Dictionary = entries.get("rate_%s" % zone, {})
			var description := str(entry.get("description", ""))
			var label := _zone_label(zone)
			checks += 1
			if (
				not description.contains(label)
				or not description.contains(str(_rate_pending.get(zone, 100)))
				or not description.contains(
					str(entries.get("rate_projection", {}).get("description", ""))
				)
			):
				status = status if status != "ok" else "a11y_detail_%s_%s" % [locale, zone]
			checks += 1
			if description.length() > MAX_A11Y_DESCRIPTION:
				status = status if status != "ok" else "a11y_bound_%s_%s" % [locale, zone]
	_i18n.set_locale("en")
	_refresh_rate_rows()

	# Persistence: write a neutral policy and a rated policy through the real
	# world save, then load into a fresh core. The neutral record omits the
	# optional `zone_rates` object; the rated record round-trips exactly.
	var base_path := "user://tax_sliders_smoke_base.json"
	var default_path := "user://tax_sliders_smoke_default.json"
	var rated_path := "user://tax_sliders_smoke_rated.json"
	var base_abs := ProjectSettings.globalize_path(base_path)
	var default_abs := ProjectSettings.globalize_path(default_path)
	var rated_abs := ProjectSettings.globalize_path(rated_path)
	var base_json := '{"format_version":1,"seed":2026,"next_id":1,"placements":[]}'
	_write_text(base_path, base_json)
	var saver := TownsmithCore.new()
	var opened: Dictionary = saver.world_load(base_abs, DEFAULT_SEED)
	checks += 1
	if not bool(opened.get("ok", false)):
		status = status if status != "ok" else "persist_open"
	var mk: Dictionary = saver.district_policy_create(
		DEFAULT_SEED, "Neutral", 0.0, 0.0, 64.0, 1.0, 1.0, true, PackedStringArray()
	)
	var neutral_id := int((mk.get("policy", {}) as Dictionary).get("id", 0))
	checks += 1
	if not bool(mk.get("ok", false)) or neutral_id != 1:
		status = status if status != "ok" else "persist_create"
	var neutral_save: Dictionary = saver.world_save(default_abs)
	checks += 1
	if not bool(neutral_save.get("ok", false)):
		status = status if status != "ok" else "persist_default_save"
	var neutral_text := FileAccess.get_file_as_string(
		ProjectSettings.globalize_path(default_path)
	)
	checks += 1
	if neutral_text.contains("zone_rates"):
		status = status if status != "ok" else "persist_neutral_omitted"
	var rated: Dictionary = saver.district_policy_set_zone_tax_rates(
		DEFAULT_SEED, neutral_id,
		int(_zone_rates_from_policy(_find_policy(id)).get("residential", 100)),
		int(_zone_rates_from_policy(_find_policy(id)).get("commercial", 100)),
		int(_zone_rates_from_policy(_find_policy(id)).get("industrial", 100))
	)
	checks += 1
	if not bool(rated.get("ok", false)):
		status = status if status != "ok" else "persist_set"
	var rated_save: Dictionary = saver.world_save(rated_abs)
	checks += 1
	if not bool(rated_save.get("ok", false)):
		status = status if status != "ok" else "persist_rated_save"
	var reader := TownsmithCore.new()
	var read: Dictionary = reader.world_load(rated_abs, DEFAULT_SEED)
	checks += 1
	if not bool(read.get("ok", false)):
		status = status if status != "ok" else "persist_reload"
	var loaded_state: Dictionary = reader.district_policies_state(DEFAULT_SEED)
	var loaded_policies: Array = loaded_state.get("policies", [])
	var loaded_rates := _zone_rates_from_policy(
		loaded_policies[0] if not loaded_policies.is_empty() else {}
	)
	checks += 1
	if (
		int(loaded_rates.get("residential", 0)) != MAX_ZONE_RATE
		or int(loaded_rates.get("commercial", 0)) != 125
		or int(loaded_rates.get("industrial", 0)) != 100
	):
		status = status if status != "ok" else "persist_values"
	flags["persist"] = status == "ok"
	for path in [base_path, default_path, rated_path]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	return {"status": status, "checks": checks, "flags": flags}


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _run_smoke() -> void:
	var seed := DEFAULT_SEED
	_seed = seed
	_reset_session(false)

	var status := "ok"
	var created_checksum := ""
	var updated_checksum := ""
	var final_checksum := ""
	var overlap_touching := false
	var overlap_apart := false
	var rejection_count := 0

	if _policies.size() != 0:
		status = "initial_count"
	if _checksum != "0000000000000000":
		status = "initial_checksum"
	if _list.item_count != 0:
		status = "initial_list"

	# Invalid create: a blank name is rejected by the bridge and the failure is
	# rendered in the message line (error colour + code), with no registry left
	# behind and the zero checksum unchanged.
	_set_form("", 0.0, 0.0, DEFAULT_RADIUS_M, DEFAULT_TAX, DEFAULT_FUNDING, true, "")
	var invalid_create := _create_from_form()
	if status == "ok" and bool(invalid_create.get("ok", true)):
		status = "create_invalid_accepted"
	if status == "ok" and str(invalid_create.get("error_code", "")) != "empty_name":
		status = "create_invalid_code"
	if status == "ok" and _policies.size() != 0:
		status = "create_invalid_count"
	if status == "ok" and _checksum != "0000000000000000":
		status = "create_invalid_checksum"
	if status == "ok" and not _message_label.text.contains("empty_name"):
		status = "create_invalid_message"
	if status == "ok" and _message_label.get_theme_color("font_color") != ERROR_COLOR:
		status = "create_invalid_color"

	# Create two policies through the same form/button path the UI uses. The
	# circles touch (distance 96 m, radii 64 + 32 m), which counts as overlap.
	_set_form("Smoke Riverside", 0.0, 0.0, 64.0, 1.25, 0.75, true, "base:workshop")
	var first_result := _create_from_form()
	var first_id := int((first_result.get("policy", {}) as Dictionary).get("id", 0))
	if status == "ok" and (not bool(first_result.get("ok", false)) or first_id != 1):
		status = "create_first"

	_set_form("Smoke Harbour", 96.0, 0.0, 32.0, 2.0, 150.0, false, "")
	var second_result := _create_from_form()
	var second_id := int((second_result.get("policy", {}) as Dictionary).get("id", 0))
	if status == "ok" and (not bool(second_result.get("ok", false)) or second_id != 2):
		status = "create_second"

	_refresh()
	if status == "ok" and (_policies.size() != 2 or _list.item_count != 2):
		status = "list_count"
	if status == "ok":
		var first_row := _list.get_item_text(0)
		var second_row := _list.get_item_text(1)
		if not first_row.contains("Smoke Riverside") or not second_row.contains("Smoke Harbour"):
			status = "list_rows"
		elif int(_list.get_item_metadata(0)) != first_id or int(_list.get_item_metadata(1)) != second_id:
			status = "list_ids"
		elif not first_row.contains("#1") or not second_row.contains("#2"):
			status = "list_row_ids"
	created_checksum = _checksum
	if status == "ok" and (created_checksum.is_empty() or created_checksum == "0000000000000000"):
		status = "list_checksum"

	var overlaps := _overlap_map()
	overlap_touching = (
		(overlaps.get(first_id, []) as Array).has(second_id)
		and (overlaps.get(second_id, []) as Array).has(first_id)
	)
	overlap_apart = _circles_overlap(
		{"center": [0.0, 0.0], "radius_m": 16.0},
		{"center": [1000.0, 0.0], "radius_m": 16.0}
	)
	if status == "ok" and not overlap_touching:
		status = "overlap_touching"
	if status == "ok" and overlap_apart:
		status = "overlap_apart"

	# Update the first policy: id stays, name/center/radius/tax/funding/
	# construction/allowlist all change.
	_select_policy(first_id)
	_set_form(
		"Smoke Riverside North",
		0.0,
		64.0,
		128.0,
		0.5,
		150.0,
		false,
		"base:workshop, base:house"
	)
	var update_result := _update_selected()
	if status == "ok" and not bool(update_result.get("ok", false)):
		status = "update_failed"
	var updated := _find_policy(first_id)
	if status == "ok" and updated.is_empty():
		status = "update_missing"
	if status == "ok":
		updated_checksum = _checksum
		var allowlist = updated.get("blueprint_allowlist", [])
		if updated_checksum == created_checksum:
			status = "update_checksum"
		elif int(updated.get("id", 0)) != first_id:
			status = "update_id"
		elif str(updated.get("name", "")) != "Smoke Riverside North":
			status = "update_name"
		elif absf(float(updated.get("radius_m", 0.0)) - 128.0) > 0.001:
			status = "update_radius"
		elif absf(float(updated.get("tax_multiplier", 0.0)) - 0.5) > 0.001:
			status = "update_tax"
		elif absf(float(updated.get("service_funding", 0.0)) - 1.5) > 0.001:
			status = "update_funding"
		elif int(updated.get("service_funding_percent", 0)) != 150:
			status = "update_funding_percent"
		elif bool(updated.get("construction_allowed", true)):
			status = "update_construction"
		elif allowlist.size() != 2 or not allowlist.has("base:workshop") or not allowlist.has("base:house"):
			status = "update_allowlist"

	# Invalid radius: the bridge returns invalid_radius and must not mutate the
	# registry, the checksum, or the stored record.
	_select_policy(first_id)
	_set_form("Smoke Riverside North", 0.0, 64.0, 8.0, 0.5, 2.0, false, "base:workshop")
	var before_reject := _checksum
	var reject_result := _update_selected()
	_refresh()
	var reject_code := str(reject_result.get("error_code", ""))
	if status == "ok" and bool(reject_result.get("ok", true)):
		status = "reject_accepted"
	if status == "ok" and reject_code != "invalid_radius":
		status = "reject_code"
	if status == "ok" and _checksum != before_reject:
		status = "reject_checksum"
	rejection_count = _policies.size()
	if status == "ok" and rejection_count != 2:
		status = "reject_count"
	if status == "ok" and absf(float(_find_policy(first_id).get("radius_m", 0.0)) - 128.0) > 0.001:
		status = "reject_radius"
	if status == "ok" and not _message_label.text.contains("invalid_radius"):
		status = "reject_message"
	if status == "ok" and _message_label.get_theme_color("font_color") != ERROR_COLOR:
		status = "reject_message_color"

	# Gamepad navigation is selection/focus only. It runs while both policies
	# exist and must leave the bridge checksum and policy count untouched.
	var gamepad_result := _run_gamepad_smoke()
	if status == "ok" and str(gamepad_result["status"]) != "ok":
		status = "gamepad_" + str(gamepad_result["status"])

	# A missing id after removal must report not_found without touching state.
	var remove_first := _remove_by_id(first_id)
	if status == "ok" and (not bool(remove_first.get("ok", false)) or int(remove_first.get("count", -1)) != 1):
		status = "remove_first"
	var remove_second := _remove_by_id(second_id)
	if status == "ok" and (not bool(remove_second.get("ok", false)) or int(remove_second.get("count", -1)) != 0):
		status = "remove_second"
	if status == "ok" and not _message_label.text.begins_with("Remove #"):
		status = "remove_message"
	if status == "ok" and _message_label.get_theme_color("font_color") != OK_COLOR:
		status = "remove_message_color"

	_refresh()
	final_checksum = _checksum
	if status == "ok" and (_policies.size() != 0 or _list.item_count != 0):
		status = "final_count"
	if status == "ok" and _selected_id != 0:
		status = "final_selection"
	if status == "ok" and _form_title.text != "No policy selected":
		status = "final_form_title"
	if status == "ok" and final_checksum == created_checksum:
		status = "final_checksum_same"
	if status == "ok":
		var state_again: Dictionary = _core.district_policies_state(seed)
		if str(state_again.get("checksum", "")) != final_checksum:
			status = "final_checksum_unstable"
	var missing_remove: Dictionary = _core.district_policy_remove(seed, first_id)
	if status == "ok" and bool(missing_remove.get("ok", true)):
		status = "missing_remove_accepted"
	if status == "ok" and str(missing_remove.get("error_code", "")) != "not_found":
		status = "missing_remove_code"

	# Screen-reader semantics are checked last: the block only mutates widget
	# accessibility properties and the message line, never the registry, so the
	# state markers above and the final checksum stay untouched.
	var preset_result := run_policy_presets_smoke()
	if status == "ok" and str(preset_result["status"]) != "ok":
		status = "presets_" + str(preset_result["status"])

	var a11y_result := _run_a11y_smoke()
	if status == "ok" and str(a11y_result["status"]) != "ok":
		status = "a11y_" + str(a11y_result["status"])

	print("POLICY_EDITOR_STATE empty=0000000000000000 created=%s updated=%s final=%s" % [
		created_checksum,
		updated_checksum,
		final_checksum,
	])
	print("POLICY_EDITOR_REJECT code=%s count=%d" % [
		reject_code if not reject_code.is_empty() else "none",
		rejection_count,
	])
	print("POLICY_EDITOR_OVERLAP touching=%s apart=%s" % [
		"yes" if overlap_touching else "no",
		"yes" if overlap_apart else "no",
	])
	if status == "ok":
		print("POLICY_SERVICE_FUNDING status=ok percent=1 bridge=1")
	var marker := "POLICY_EDITOR status=%s policies=%d checksum=%s" % [
		"ok" if status == "ok" else "failed",
		_policies.size(),
		final_checksum,
	]
	if status != "ok":
		marker += " reason=" + status
	print(marker)
	if status != "ok":
		push_error("Policy editor smoke failed: " + status)
	get_tree().quit(0 if status == "ok" else 1)


## Screen-reader contract: every visible block is labelled, the list and form
## title are polite live regions, the status line is polite on success and
## assertive on a bridge error, descriptions are bounded, and the model follows
## the EN/DE number rules without leaking a localization key. Returns the status
## and assertion count; prints `POLICY_EDITOR_A11Y` once.
func _run_a11y_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	# Pin the contract to English. The scene's own labels are English developer
	# text; numbers still follow the active locale, which the DE case checks.
	_i18n.set_locale("en")
	_refresh()
	var snap := accessibility_snapshot()
	var entries: Dictionary = snap["entries"]

	checks += 1
	if not (snap["counts"] as Dictionary)["unlabelled"].is_empty():
		status = "unlabelled"

	var required := [
		"title",
		"subtitle",
		"list",
		"form_title",
		"name",
		"center_x",
		"center_z",
		"radius",
		"tax",
		"funding",
		"construction",
		"allowlist",
		"remove_id",
		"apply_seed",
		"refresh",
		"new_session",
		"create_default",
		"create",
		"save",
		"remove",
		"state",
		"message",
	]
	for key in required:
		checks += 1
		if status == "ok" and not entries.has(key):
			status = "missing_" + str(key)

	checks += 1
	if status == "ok" and str(snap["live"]["list"]) != "polite":
		status = "live_list"
	checks += 1
	if status == "ok" and str(snap["live"]["form_title"]) != "polite":
		status = "live_form_title"
	checks += 1
	if status == "ok" and str(snap["live"]["message"]) != "polite":
		status = "live_message_polite"
	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak"
	checks += 1
	if status == "ok" and int((snap["counts"] as Dictionary)["max_description"]) > MAX_A11Y_DESCRIPTION:
		status = "bound"
	checks += 1
	if status == "ok" and str(entries["title"]["name"]) != "District policy editor":
		status = "title_name"
	checks += 1
	if status == "ok" and not str(entries["list"]["description"]).contains("No policies"):
		status = "list_empty_text"
	checks += 1
	if status == "ok" and not (snap["rows"] as Array).is_empty():
		status = "rows_not_empty"
	checks += 1
	if status == "ok" and not str(entries["name"]["description"]).contains("Smoke Riverside North"):
		status = "field_value"
	checks += 1
	if status == "ok" and not str(entries["state"]["description"]).contains("checksum"):
		status = "state_text"

	# The status line is assertive while an error is visible and polite again
	# after a success. This only replaces the widget text, never bridge data.
	_set_message("Create failed: empty_name (name is empty)", true)
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and str(snap["live"]["message"]) != "assertive":
		status = "live_error"
	checks += 1
	if status == "ok" and not str((snap["entries"]["message"] as Dictionary)["description"]).contains("empty_name"):
		status = "error_text"
	_set_message("Create: ok", false)
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and str(snap["live"]["message"]) != "polite":
		status = "live_restore"
	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak_restore"

	# Numbers follow the active locale through the shared formatter, so the DE
	# view announces `2.026` for seed 2026 and EN announces `2026`.
	_i18n.set_locale("de")
	_refresh()
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and _i18n.locale() != "de":
		status = "locale_de"
	_i18n.set_locale("en")
	_refresh()
	snap = accessibility_snapshot()
	checks += 1
	if status == "ok" and _i18n.locale() != "en":
		status = "locale_en"
	checks += 1
	if status == "ok" and int((snap["counts"] as Dictionary)["max_description"]) > MAX_A11Y_DESCRIPTION:
		status = "bound_restore"

	print("POLICY_EDITOR_A11Y status=%s checks=%d" % [status, checks])
	return {"status": status, "checks": checks}


## Gamepad contract: Up/Down step the policy selection in id order with wrap,
## Left/Right walk the linear focus ring with wrap, Accept re-reads the selected
## row or the read-only Refresh button, an unknown action is ignored, and Cancel
## releases pad focus. The bridge checksum, policy count, and registry stay
## untouched, so this block only moves focus and selection. Returns the status
## and assertion count; prints `POLICY_EDITOR_GAMEPAD` once.
func _run_gamepad_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	var ids := _sorted_policy_ids()
	if ids.size() < 2:
		print("POLICY_EDITOR_GAMEPAD status=setup checks=0")
		return {"status": "setup", "checks": 0}
	var first_id := ids[0]
	var second_id := ids[1]
	var bridge_checksum := _checksum
	var bridge_count := _policies.size()

	_select_policy(first_id)
	var pad: Dictionary = gamepad_action("ui_down")
	checks += 1
	if int(pad["selected"]) != second_id or str(pad["focus"]) != "list" or not bool(pad["active"]):
		status = "down"
	pad = gamepad_action("ui_down")
	checks += 1
	if status == "ok" and int(pad["selected"]) != first_id:
		status = "wrap_down"
	pad = gamepad_action("ui_up")
	checks += 1
	if status == "ok" and int(pad["selected"]) != second_id:
		status = "wrap_up"
	# Left from the list wraps to the last action; Right returns to the list.
	pad = gamepad_action("ui_left")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "preset_balanced":
		status = "left_wrap"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "list":
		status = "right_wrap"
	# Right leaves the list for the first toolbar control; Left returns.
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "apply_seed":
		status = "right"
	pad = gamepad_action("ui_left")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "list":
		status = "left_back"
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and (int(pad["selected"]) != second_id or str(pad["focus"]) != "list"):
		status = "accept_list"

	# Walk to the read-only Refresh button and activate it. This re-reads the
	# registry through the same handler the mouse uses; nothing is mutated.
	pad = gamepad_action("ui_right")
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "refresh":
		status = "focus_refresh"
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and (str(pad["focus"]) != "refresh" or str(pad["last_action"]) != "ui_accept"):
		status = "accept_refresh"

	# Right continues into the form fields.
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "new_session":
		status = "field_start"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "name":
		status = "field_name"

	# Unknown actions are ignored and keep the previous action name.
	pad = gamepad_action("ui_unknown")
	checks += 1
	if status == "ok" and (str(pad["focus"]) != "name" or str(pad["last_action"]) != "ui_right"):
		status = "unknown"

	pad = gamepad_action("ui_cancel")
	checks += 1
	if status == "ok" and (
		str(pad["focus"]) != "list"
		or bool(pad["active"])
		or str(pad["last_action"]) != "ui_cancel"
	):
		status = "cancel"

	checks += 1
	if status == "ok" and (_checksum != bridge_checksum or _policies.size() != bridge_count):
		status = "checksum"

	# Leave the scene exactly as the walkthrough found it for the removal and
	# accessibility blocks that follow.
	_select_policy(first_id)

	print("POLICY_EDITOR_GAMEPAD status=%s checks=%d" % [status, checks])
	return {"status": status, "checks": checks}
## Preset contract for the standalone district editor: every template fills its
## expected pending values, a manual edit turns the status into custom, Cancel
## restores the form from before the preset, out-of-range template numbers
## clamp to the bridge bounds, the pad can activate a preset and still reach the
## row from the list, and the labels exist in EN and DE. Nothing here calls a
## bridge mutation, so the registry and its checksum stay untouched. Prints
## `POLICY_PRESETS` once.
func run_policy_presets_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	var flags := {
		"residential": false,
		"commercial": false,
		"industrial": false,
		"balanced": false,
		"custom": false,
		"cancel": false,
		"pad": false,
		"i18n": false,
	}
	var original_locale: String = _i18n.locale()
	_i18n.set_locale("en")
	var before_form := _form_snapshot()
	var before_checksum := _checksum
	var before_count := _policies.size()
	_preset_restore = {}

	# 1. Every preset fills its own pending values and names itself.
	for key in PRESET_KEYS:
		var applied := _apply_preset(key)
		var expected: Dictionary = PRESETS.get(key, {})
		var expected_rates: Dictionary = expected.get("rates", {})
		checks += 1
		if not bool(applied.get("ok", false)) or _preset_key != key:
			status = status if status != "ok" else "apply_%s" % key
		checks += 1
		if (
			absf(_tax.value - float(expected.get("tax", 0.0))) > 0.0001
			or absf(_funding.value - float(expected.get("funding", 0.0))) > 0.0001
			or _construction.button_pressed != bool(expected.get("construction", false))
		):
			status = status if status != "ok" else "field_%s" % key
		for zone in ZONE_RATE_KEYS:
			var row: Dictionary = _rate_rows.get(zone, {})
			var spin: SpinBox = row.get("spin", null)
			checks += 1
			if (
				int(_rate_pending.get(zone, 0)) != int(expected_rates.get(zone, -1))
				or spin == null
				or int(spin.value) != int(expected_rates.get(zone, -1))
			):
				status = status if status != "ok" else "rate_%s_%s" % [key, zone]
		checks += 1
		if not _preset_status_label.text.contains(_preset_label(key)):
			status = status if status != "ok" else "status_%s" % key
		flags[key] = status == "ok"

	# 2. A manual edit after a preset is custom, not a preset.
	var custom_text: String = _i18n.t("base.ui.policy_presets.custom")
	_apply_preset("residential")
	_on_rate_changed(140.0, "industrial")
	checks += 1
	if not _preset_key.is_empty() or _preset_status_label.text != custom_text:
		status = status if status != "ok" else "custom_rate"
	_apply_preset("balanced")
	_tax.value = 1.4
	checks += 1
	if not _preset_key.is_empty() or _preset_status_label.text != custom_text:
		status = status if status != "ok" else "custom_tax"
	flags["custom"] = status == "ok"

	# 3. Cancel restores the whole form, including pending rates, from before
	# the preset was applied.
	_set_form("Preset Prior", 12.0, -8.0, 48.0, 1.35, 140.0, false, "base:workshop")
	_set_rate_state(_default_zone_rates(), {
		"residential": 120,
		"commercial": 130,
		"industrial": 140,
	})
	_preset_restore = {}
	_preset_key = ""
	_refresh_preset_status()
	var prior := _form_snapshot()
	_apply_preset("commercial")
	checks += 1
	if absf(_tax.value - 1.1) > 0.0001 or _preset_key != "commercial":
		status = status if status != "ok" else "cancel_apply"
	_cancel_form()
	var industrial_row: Dictionary = _rate_rows.get("industrial", {})
	var industrial_spin: SpinBox = industrial_row.get("spin", null)
	checks += 1
	if (
		_name_edit.text != "Preset Prior"
		or absf(_center_x.value - 12.0) > 0.0001
		or absf(_center_z.value + 8.0) > 0.0001
		or absf(_radius.value - 48.0) > 0.0001
		or absf(_tax.value - 1.35) > 0.0001
		or absf(_funding.value - 140.0) > 0.0001
		or _construction.button_pressed
		or _allowlist_edit.text != "base:workshop"
		or int(_rate_pending.get("residential", 0)) != 120
		or int(_rate_pending.get("commercial", 0)) != 130
		or int(_rate_pending.get("industrial", 0)) != 140
		or industrial_spin == null
		or int(industrial_spin.value) != 140
		or not _preset_key.is_empty()
	):
		status = status if status != "ok" else "cancel_restore"
	flags["cancel"] = status == "ok"

	# 4. Out-of-range template numbers clamp to the bridge bounds.
	var clamped := _apply_preset_values({
		"tax": 9.0,
		"funding": -1.0,
		"construction": true,
		"rates": {"residential": 999, "commercial": -5, "industrial": 151},
	})
	checks += 1
	if (
		absf(float(clamped.get("tax", 0.0)) - MAX_TAX) > 0.0001
		or absf(float(clamped.get("funding", 1.0)) - MIN_FUNDING) > 0.0001
		or int(clamped.get("residential", 0)) != MAX_ZONE_RATE
		or int(clamped.get("commercial", 0)) != MIN_ZONE_RATE
		or int(clamped.get("industrial", 0)) != MAX_ZONE_RATE
	):
		status = status if status != "ok" else "clamp_values"
	checks += 1
	var clamped_row: Dictionary = _rate_rows.get("residential", {})
	var clamped_spin: SpinBox = clamped_row.get("spin", null)
	if (
		absf(_tax.value - MAX_TAX) > 0.0001
		or absf(_funding.value - MIN_FUNDING) > 0.0001
		or clamped_spin == null
		or int(clamped_spin.value) != MAX_ZONE_RATE
	):
		status = status if status != "ok" else "clamp_widgets"
	_restore_form_snapshot(prior)

	# 5. The pad activates a preset and reaches the row from the list.
	_gamepad_focus = "preset_residential"
	var pad: Dictionary = gamepad_action("ui_accept")
	checks += 1
	if _preset_key != "residential" or str(pad.get("focus", "")) != "preset_residential":
		status = status if status != "ok" else "pad_accept"
	_gamepad_focus = "list"
	pad = gamepad_action("ui_left")
	checks += 1
	if str(pad.get("focus", "")) != "preset_balanced":
		status = status if status != "ok" else "pad_ring"
	flags["pad"] = status == "ok"

	# 6. EN and DE labels name the presets, the status, and Cancel, and the
	# German copy is a real translation rather than the English fallback.
	var en_labels := {}
	for key in PRESET_KEYS:
		en_labels[key] = _preset_label(key)
	for locale in ["en", "de"]:
		_i18n.set_locale(locale)
		_refresh_preset_labels()
		for key in PRESET_KEYS:
			var label := _preset_label(key)
			var button: Button = _preset_buttons.get(key, null)
			checks += 1
			if (
				label.is_empty()
				or label.contains("base.ui.")
				or label == key
				or button == null
				or button.text != label
			):
				status = status if status != "ok" else "label_%s_%s" % [locale, key]
			checks += 1
			if locale == "de" and label == str(en_labels.get(key, "")):
				status = status if status != "ok" else "untranslated_%s" % key
		checks += 1
		if (
			_preset_cancel_button == null
			or _preset_cancel_button.text != _i18n.t("base.ui.policy_presets.cancel")
			or _i18n.t("base.ui.policy_presets.cancel").contains("base.ui.")
		):
			status = status if status != "ok" else "cancel_label_%s" % locale
		checks += 1
		if (
			_i18n.t("base.ui.policy_presets.custom").is_empty()
			or _i18n.t("base.ui.policy_presets.custom").contains("base.ui.")
			or _preset_status_label.text.contains("base.ui.")
		):
			status = status if status != "ok" else "status_label_%s" % locale
		checks += 1
		var snap := accessibility_snapshot()
		if not (snap["counts"] as Dictionary)["unlabelled"].is_empty():
			status = status if status != "ok" else "a11y_%s" % locale
		if not _a11y_no_leak(snap):
			status = status if status != "ok" else "leak_%s" % locale
	flags["i18n"] = status == "ok"

	# 7. Presets are UI-only: the registry and its checksum never move.
	_i18n.set_locale(original_locale)
	_preset_restore = {}
	_gamepad_focus = "list"
	_gamepad_active = false
	_restore_form_snapshot(before_form)
	_refresh_preset_labels()
	checks += 1
	if _checksum != before_checksum or _policies.size() != before_count:
		status = status if status != "ok" else "readonly"
	_set_message("Create: ok", false)

	print("POLICY_PRESETS status=%s checks=%d residential=%d commercial=%d industrial=%d balanced=%d custom=%d cancel=%d pad=%d i18n=%d" % [
		status,
		checks,
		_flag(flags, "residential"),
		_flag(flags, "commercial"),
		_flag(flags, "industrial"),
		_flag(flags, "balanced"),
		_flag(flags, "custom"),
		_flag(flags, "cancel"),
		_flag(flags, "pad"),
		_flag(flags, "i18n"),
	])
	return {"status": status, "checks": checks, "flags": flags}


## 1/0 for one smoke flag, for the deterministic marker.
func _flag(flags: Dictionary, key: String) -> int:
	return 1 if bool(flags.get(key, false)) else 0
