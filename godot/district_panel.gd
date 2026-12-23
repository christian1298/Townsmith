extends Control

## Standalone developer overview for settlements and one district.
##
## This page is deliberately outside the world scene and the in-game dashboard:
## it owns one `TownsmithCore` instance and only reads bridge state
## (`settlements`, `district_summary`, and `district_policies_state`). It never
## creates, edits, removes, saves, or loads anything at runtime; the smoke and
## `--fixture` modes populate the in-memory layer through the existing
## `settlement_found` / `district_policy_create` bridge calls before the page
## settles into read-only display. See `docs/57 - Dashboard and Advisor.md` §4.3.
##
## Run:
##   godot --path godot res://district_panel.tscn
##   godot --path godot res://district_panel.tscn -- --fixture
##   godot --headless --path godot res://district_panel.tscn -- --smoke
##   godot --headless --path godot res://district_panel.tscn -- --empty
##
## Headless smoke: starts empty, rejects a blank settlement, founds two
## deterministic settlements (the first claimed by player 7 and given manager,
## member, and builder invites), creates two overlapping policies, selects both
## settlements, checks the 256 m district summary, the smallest-id containing
## policy, the named owner/member rows and the unknown-id fallback in EN and DE,
## exercises button/keyboard stepping, and checks the seed-mismatch unavailable
## state without logging a push_error. Final marker:
##   DISTRICT_PANEL status=ok settlements=2 selected=1 population=0 policy=1 checksum=<8 hex>
##
## The smoke also audits screen-reader semantics and the deterministic gamepad
## focus model without touching the bridge or the panel digest:
##   DISTRICT_PANEL_A11Y status=ok checks=<n>
##   DISTRICT_PANEL_GAMEPAD status=ok checks=<n>
##
## The 256 m painted-zone breakdown is read through the additive read-only
## `district_zone_mix` bridge call and pinned by:
##   DISTRICT_ZONE_MIX status=ok checks=<n> rows=4 empty=1 rounding=1 sum=1 multi=1 select=1 pad=1 i18n=1 readonly=1
##
## `--empty` prints the empty contract:
##   DISTRICT_PANEL status=ok settlements=0 selected=none population=0 policy=none checksum=<8 hex>
##
## Most chrome is still English-only developer text; the settlement member block
## and the per-district zone mix readout are keyed under `base.ui.district.*` so
## the panel already proves the EN/DE slice. Player names come from the local
## bridge registry (`players_list()`, cached once per refresh) and fall back to
## the plain `#id` when an id is absent, empty, or malformed. Settlement names,
## owners, roles, bridge error codes, and policy ids stay verbatim; `--locale
## de` previews the localized block. Display numbers go through
## `WorldI18n.format_int`/`format_float` so the tool follows the EN/DE number
## rules from `docs/16 - Localization.md`.

const WorldI18n = preload("res://world_i18n.gd")
const ZoneMixPanel = preload("res://zone_mix_panel.gd")

const SUITE := "district_panel"
const DEFAULT_SEED := 2026
const DISTRICT_RADIUS_M := 256.0

# Mirrors `core_city::settlement`: radius 16..2,000 m.
const MIN_SETTLEMENT_RADIUS_M := 16
const MAX_SETTLEMENT_RADIUS_M := 2000
# Mirrors `core_city::policy`: radius 16..4,096 m.
const MIN_POLICY_RADIUS_M := 16.0
const MAX_POLICY_RADIUS_M := 4096.0

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "district_panel.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_DASH := "—"
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const EXPORT_ZONE_KEYS: Array[String] = [
	"residential", "commercial", "industrial", "park",
]

# Deterministic fixture. Settlement 1 and 2 are 1,024 m apart, so the 256 m
# district query cannot bleed into the other settlement. Both policies contain
# settlement 1's centre; ids 1 and 2 make "smallest containing id" observable.
# Settlement 2 sits outside both circles and must report no containing policy.
# Settlement 1 is claimed by player 7 and gets three invites so one owned record
# covers owner, manager, member (no permissions), and builder roles; settlement
# 2 stays unowned and must render the unowned member line only.
const FIXTURE_SETTLEMENTS := [
	{
		"name": "Smoke Alpha",
		"owner": "player",
		"x": 0,
		"z": 0,
		"radius": 512,
		"claim": 7,
		"members": [[11, "manager"], [12, "member"], [13, "builder"]],
	},
	{"name": "Smoke Beta", "owner": "ai", "x": 1024, "z": 0, "radius": 256},
]

# Permission bit -> localized token. Mirrors `SettlementPermission` in
# `core_city::settlement`; only granted tokens are rendered.
const MEMBER_PERMISSION_KEYS := [
	[1, "base.ui.district.members.permission.build"],
	[2, "base.ui.district.members.permission.manage"],
	[4, "base.ui.district.members.permission.tax"],
	[8, "base.ui.district.members.permission.members"],
]
# Local bridge registry fixture names. `players_register` assigns ids from 1 in
# registration order, so the filler loop lands the display names on the ids the
# fixture claim/invites already use. Names are display-only and never saved.
const FIXTURE_PLAYER_NAMES := {
	7: "Mayor",
	11: "Manager",
	12: "Member",
	13: "Builder",
}
const FIXTURE_PLAYER_MAX_ID := 13

const FIXTURE_POLICIES := [
	{"name": "Smoke Core", "x": 0.0, "z": 0.0, "radius": 300.0, "tax": 1.25, "funding": 0.5},
	{"name": "Smoke Outer", "x": 0.0, "z": 0.0, "radius": 400.0, "tax": 0.75, "funding": 1.5},
]

# Painted 4 m zone cells for the two 256 m districts. Alpha (centre 0,0) has
# 3/2/2/2 cells = 9 total -> largest-remainder 34/22/22/22 (sum 100). Beta
# (centre 1024,0) has 2/3/0/2 = 7 total -> 29/43/0/28 (sum 100, zero
# industrial exercises an explicit 0 cells · 0% row). Cells near x=0 and
# x=1022 are ~1 km apart, so neither district query can see the other.
const FIXTURE_ZONES := [
	{"kind": "residential", "cells": [[0, 0], [1, 0], [2, 0]]},
	{"kind": "commercial", "cells": [[0, 1], [1, 1]]},
	{"kind": "industrial", "cells": [[0, 2], [1, 2]]},
	{"kind": "park", "cells": [[0, 3], [1, 3]]},
	{"kind": "residential", "cells": [[254, 0], [255, 0]]},
	{"kind": "commercial", "cells": [[254, 1], [255, 1], [256, 1]]},
	{"kind": "park", "cells": [[254, 2], [255, 2]]},
]

const Design = preload("res://ui_theme.gd")

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). The settlement list and selection are polite so a row
## change is announced; the footer status is assertive only for errors.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

## Logical width where the page switches to its narrow layout. 200% UI scale at
## 1920x1080 leaves a 960 px logical viewport while 150% leaves 1280, so the
## wide two-column body and single-row toolbar are unchanged at 100/150%.
const NARROW_LAYOUT_WIDTH := 1100.0

## Deterministic gamepad actions. Up/Down step the settlement selection in id
## order (the list's own keyboard behavior), Left/Right move between the
## Previous/Next paging buttons, Accept presses the focused paging button or
## re-reads the current row, and Cancel releases the gamepad focus. None of
## these mutate the bridge: they only re-read the same three bridge calls.
const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
]
const STICK_DEADZONE := 0.5
## Logical gamepad focus. `list` owns row selection; `previous` / `next` are the
## two read-only paging buttons inside the toolbar.
const GAMEPAD_OVERFLOW_FOCUS := ["previous", "next", "copy", "export"]

var smoke_mode := false
var fixture_mode := false
var empty_mode := false

var _i18n
var _core = null
var _seed := DEFAULT_SEED
var _settlements: Array = []
var _settlement_checksum := ""
var _selected_id := 0
var _locale_override := ""
var _member_lines: Array[String] = []
var _player_names: Dictionary = {}
var _district: Dictionary = {}
var _district_ok := false
var _zone_mix: Dictionary = {}
var _zone_mix_ok := false
var _zone_mix_state_cache: Dictionary = {}
var _policies: Array = []
var _policy_checksum := ""
var _policy_error := ""
var _syncing_list := false
var _message_is_error := false

## Whether the last handled navigation came from a gamepad action. Keyboard,
## mouse, and API focus moves clear it; a handled gamepad action sets it.
var _gamepad_active := false
## Last accepted gamepad action name. Diagnostic only.
var _last_action := ""
## Logical gamepad focus target: `list`, `previous`, or `next`.
var _gamepad_focus := "list"
var _stick_held := false
## Live counters for the two smoke markers; each counted expectation increments
## its counter even when it fails.
var _a11y_checks := 0
var _gamepad_checks := 0

var _title_label: Label
var _seed_edit: LineEdit
var _apply_button: Button
var _refresh_button: Button
var _previous_button: Button
var _next_button: Button
var _state_label: Label
var _message_label: Label
var _list: ItemList
var _empty_label: Label
var _summary_title: Label
var _settlement_line: Label
var _membership_line: Label
var _members_box: VBoxContainer
var _district_line: Label
var _jobs_line: Label
var _needs_line: Label
var _build_line: Label
var _zone_mix_title: Label
var _zone_mix_rows: Dictionary = {}
var _zone_mix_total: Label
var _zone_mix_note: Label
var _policy_title: Label
var _policy_line: Label
var _checksum_line: Label
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _export_status: Label
var _live: Label
var _closed := false
var _unavailable_code := ""
var _status_text := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _clipboard_writer: Callable = Callable()
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _background: ColorRect
## Responsive body/toolbar state; see `_update_responsive_layout`.
var _columns: Container
var _columns_stacked := false
var _toolbar_row: Container
var _toolbar_wrapped := false
var _list_panel: Control
var _summary_panel: Control


func _ready() -> void:
	_parse_args()
	# The headless contract is pinned in English regardless of the host locale;
	# `--locale de` opts into the preview and the smoke switches locales itself.
	var locale := _locale_override
	if locale.is_empty() and smoke_mode:
		locale = "en"
	_i18n = WorldI18n.new(locale)
	_build_ui()
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_reset_session(false)
	if smoke_mode:
		_run_smoke()
	elif empty_mode:
		_run_empty()
	elif fixture_mode:
		_load_fixture()


## Re-resolve the hand-styled chrome from the active theme mode. Connected to
## the root theme change; visual only and safe to call repeatedly.
func apply_theme() -> void:
	if _background != null:
		_background.color = Design.bg()
	Design.replay_roles(self)


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--smoke":
			smoke_mode = true
		elif arg == "--fixture":
			fixture_mode = true
		elif arg == "--empty":
			empty_mode = true
		elif arg == "--seed" and index + 1 < args.size():
			index += 1
			var raw: String = args[index]
			if raw.is_valid_int() and int(raw) >= 0:
				_seed = int(raw)
		elif arg == "--locale" and index + 1 < args.size():
			index += 1
			_locale_override = args[index]
		index += 1


# --- Bridge ----------------------------------------------------------------

func _reset_session(reset_seed: bool) -> void:
	_core = TownsmithCore.new()
	_settlements = []
	_settlement_checksum = ""
	_selected_id = 0
	_district = {}
	_district_ok = false
	_zone_mix = {}
	_zone_mix_ok = false
	_zone_mix_state_cache = {}
	_policies = []
	_policy_checksum = ""
	_policy_error = ""
	_unavailable_code = ""
	if reset_seed:
		_seed = DEFAULT_SEED
	_refresh()


func _refresh() -> void:
	if _core == null:
		_show_unavailable("no_core", "the bridge is not loaded")
		return
	_refresh_player_names()
	var state: Dictionary = _core.settlements()
	if not bool(state.get("ok", false)):
		_show_unavailable(str(state.get("error_code", "error")), str(state.get("error", "")))
		return
	var rows = state.get("settlements", [])
	_settlements = rows if rows is Array else []
	_settlement_checksum = str(state.get("checksum", ""))
	_unavailable_code = ""
	_rebuild_list()
	if _settlements.is_empty():
		_selected_id = 0
		_district = {}
		_district_ok = false
		_zone_mix = {}
		_zone_mix_ok = false
		_zone_mix_state_cache = {}
		_policies = []
		_policy_checksum = ""
		_policy_error = ""
		_show_empty()
		return
	if _find_settlement(_selected_id).is_empty():
		_selected_id = int((_settlements[0] as Dictionary).get("id", 0))
	_select_settlement(_selected_id)


func _select_settlement(id: int) -> void:
	if _find_settlement(id).is_empty():
		_selected_id = 0
		_show_empty()
		return
	_selected_id = id
	_sync_list_selection()
	_load_district()
	_load_zone_mix()
	_load_policies()
	_render_selection()


func _load_district() -> void:
	_district = {}
	_district_ok = false
	var settlement := _find_settlement(_selected_id)
	if settlement.is_empty() or _core == null:
		return
	var center := _settlement_center(settlement)
	var result: Dictionary = _core.district_summary(
		_seed, center.x, center.y, DISTRICT_RADIUS_M
	)
	if bool(result.get("ok", false)):
		_district = result
		_district_ok = true


## Read-only per-district zone mix for the same 256 m circle around the
## settlement centre. A failed query clears the payload so the readout renders
## the explicit unavailable state instead of stale counts.
func _load_zone_mix() -> void:
	_zone_mix = {}
	_zone_mix_ok = false
	var settlement := _find_settlement(_selected_id)
	if settlement.is_empty() or _core == null:
		return
	var center := _settlement_center(settlement)
	var result: Dictionary = _core.district_zone_mix(
		_seed, center.x, center.y, DISTRICT_RADIUS_M
	)
	if bool(result.get("ok", false)):
		_zone_mix = result
		_zone_mix_ok = true


func _load_policies() -> void:
	_policies = []
	_policy_checksum = ""
	_policy_error = ""
	if _core == null:
		return
	var result: Dictionary = _core.district_policies_state(_seed)
	if not bool(result.get("ok", false)):
		_policy_error = str(result.get("error_code", "error"))
		return
	var rows = result.get("policies", [])
	_policies = rows if rows is Array else []
	_policy_checksum = str(result.get("checksum", ""))


## Smallest-id containing policy, matching `DistrictPolicyStore::policy_at`.
## The bridge has no `policy_at` method yet, so the panel reads the state array.
func _containing_policy(point: Vector2) -> Dictionary:
	var best: Dictionary = {}
	for policy in _policies:
		var center := _policy_center(policy)
		var radius := float(policy.get("radius_m", 0.0))
		if point.distance_squared_to(center) > radius * radius:
			continue
		if best.is_empty() or int(policy.get("id", 0)) < int(best.get("id", 0)):
			best = policy
	return best


# --- State helpers ---------------------------------------------------------

func _find_settlement(id: int) -> Dictionary:
	for raw in _settlements:
		if raw is Dictionary:
			var settlement: Dictionary = raw
			if int(settlement.get("id", 0)) == id:
				return settlement
	return {}


func _settlement_center(settlement: Dictionary) -> Vector2:
	return _xy_of(settlement.get("center", []))


func _membership_summary(settlement: Dictionary) -> String:
	var revision := int(settlement.get("membership_revision", 0))
	var tax := " · tax %s%%" % _i18n.format_int(int(settlement.get("tax_rate", 0)))
	if not bool(settlement.get("owned", false)):
		return "Unowned · revision %s%s" % [_i18n.format_int(revision), tax]
	var owner_id := int(settlement.get("owner_id", 0))
	var rows = settlement.get("members", [])
	var counts := {}
	if rows is Array:
		for member in rows:
			if member is Dictionary:
				var role := str(member.get("role", "member"))
				counts[role] = int(counts.get(role, 0)) + 1
	var parts: Array[String] = []
	for role in counts.keys():
		parts.append("%s %s" % [role, _i18n.format_int(int(counts[role]))])
	parts.sort()
	var suffix := "" if parts.is_empty() else " · " + " · ".join(parts)
	return "Owner #%s · %s members · revision %s%s%s" % [
		_i18n.format_int(owner_id),
		_i18n.format_int((rows as Array).size() if rows is Array else 0),
		_i18n.format_int(revision),
		tax,
		suffix,
	]


## Render the read-only member block directly under the owner/revision/tax
## line. Owned records get an owner line plus one row per payload member in
## payload order; unowned records get a single line. Player names come from the
## per-refresh registry map, so a known id renders `Name (#id)` and an unknown,
## empty, or malformed name keeps the plain `#id` row. A missing or non-array
## `members` payload yields no rows rather than synthesized ones.
func _render_members(settlement: Dictionary) -> void:
	_clear_members()
	if _members_box == null:
		return
	if not bool(settlement.get("owned", false)):
		_add_member_line(_i18n.t("base.ui.district.members.unowned"))
		return
	var owner_id := _int_field(settlement.get("owner_id", null))
	if owner_id < 0:
		# `owned` without an identity is contradictory; show the safe fallback
		# instead of inventing an owner line.
		_add_member_line(_i18n.t("base.ui.district.members.unowned"))
		return
	var rows = settlement.get("members", [])
	if not (rows is Array):
		rows = []
	var owner_role := ""
	for member in rows:
		if member is Dictionary and _int_field(member.get("player", null)) == owner_id:
			owner_role = str(member.get("role", ""))
			break
	# The owner record is structurally the `owner` role; the payload repeats it.
	if owner_role.is_empty():
		owner_role = "owner"
	var owner_name := _player_display_name(owner_id)
	var owner_params := {
		"id": str(owner_id),
		"role": owner_role,
	}
	if owner_name.is_empty():
		_add_member_line(_i18n.t("base.ui.district.members.owner", owner_params))
	else:
		owner_params["name"] = owner_name
		_add_member_line(_i18n.t("base.ui.district.members.owner_named", owner_params))
	for member in rows:
		if not (member is Dictionary):
			continue
		var player := _int_field(member.get("player", null))
		var role := str(member.get("role", ""))
		var permissions := _int_field(member.get("permissions", null))
		if player < 0 or role.is_empty() or permissions < 0:
			continue
		var params := {
			"id": str(player),
			"role": role,
			"permissions": _permission_tokens(permissions),
		}
		var name := _player_display_name(player)
		if name.is_empty():
			_add_member_line(_i18n.t("base.ui.district.members.row", params))
		else:
			params["name"] = name
			_add_member_line(_i18n.t("base.ui.district.members.row_named", params))


func _permission_tokens(bits: int) -> String:
	var tokens: Array[String] = []
	for entry in MEMBER_PERMISSION_KEYS:
		if bits & int(entry[0]) != 0:
			tokens.append(_i18n.t(str(entry[1])))
	if tokens.is_empty():
		return _i18n.t("base.ui.district.members.no_permissions")
	return "/".join(tokens)


func _int_field(value) -> int:
	if value is int:
		return int(value)
	if value is float and is_finite(value):
		return int(value)
	return -1


func _add_member_line(text: String) -> void:
	_member_lines.append(text)
	if _members_box != null:
		_add_summary_label(_members_box, text, "text")


func _clear_members() -> void:
	_member_lines.clear()
	if _members_box == null:
		return
	for child in _members_box.get_children():
		_members_box.remove_child(child)
		child.free()


func _member_block_text() -> String:
	return "|".join(_member_lines)


func _member_block_leaks() -> bool:
	for line in _member_lines:
		if line.contains("!base.ui."):
			return true
	return false


## Rebuild the local bridge player id -> name map. Called once per refresh,
## never per row. A failed or malformed `players_list()` clears the map, so
## every lookup keeps the plain `#id` fallback.
func _refresh_player_names() -> void:
	var names := {}
	if _core != null:
		var listed: Dictionary = _core.players_list()
		if bool(listed.get("ok", false)):
			var value = listed.get("players", [])
			var players: Array = value if value is Array else []
			for entry in players:
				if entry is Dictionary:
					var player := _int_field(entry.get("id", null))
					var name := str(entry.get("name", "")).strip_edges()
					if player > 0 and not name.is_empty():
						names[player] = name
	_player_names = names


## Local bridge display name for one id; empty when unknown.
func _player_display_name(player_id: int) -> String:
	return str(_player_names.get(player_id, ""))


func _policy_center(policy: Dictionary) -> Vector2:
	return _xy_of(policy.get("center", []))


func _xy_of(value) -> Vector2:
	if value is PackedInt32Array and value.size() >= 2:
		return Vector2(float(value[0]), float(value[1]))
	if value is PackedFloat32Array and value.size() >= 2:
		return Vector2(value[0], value[1])
	if value is Array and value.size() >= 2:
		return Vector2(float(value[0]), float(value[1]))
	return Vector2.ZERO


func _panel_checksum(selected_id: int, district_checksum: String, policy_id: int) -> String:
	var canonical := "%d|%s|%d|%s|%d" % [
		_seed,
		_settlement_checksum if not _settlement_checksum.is_empty() else "0000000000000000",
		selected_id,
		district_checksum if not district_checksum.is_empty() else "0000000000000000",
		policy_id,
	]
	return "%08x" % _fnv1a32(canonical)


func _fnv1a32(text: String) -> int:
	# Presentation-only digest; never enters save, network, or simulation state.
	var digest := 2166136261
	for byte in text.to_utf8_buffer():
		digest = ((digest ^ int(byte)) * 16777619) & 0xFFFFFFFF
	return digest


func _district_checksum() -> String:
	return str(_district.get("checksum", "0000000000000000")) if _district_ok else "0000000000000000"


func _contained_policy_id() -> int:
	if not _district_ok:
		return 0
	var settlement := _find_settlement(_selected_id)
	if settlement.is_empty():
		return 0
	return int(_containing_policy(_settlement_center(settlement)).get("id", 0))


# --- Rendering -------------------------------------------------------------

func _show_empty() -> void:
	_rebuild_list()
	if _empty_label != null:
		_empty_label.visible = true
		_empty_label.text = (
			"No settlements in this session.\n"
			+ "The page is read-only. Run with --fixture to inspect the deterministic "
			+ "two-settlement fixture, or --smoke for the headless contract."
		)
	if _summary_title != null:
		_summary_title.text = "No settlement selected"
	if _settlement_line != null:
		_settlement_line.text = "—"
		_membership_line.text = "—"
		_clear_members()
		_district_line.text = "—"
		_jobs_line.text = "—"
		_needs_line.text = "—"
		_build_line.text = "—"
		_zone_mix = {}
		_zone_mix_ok = false
		_zone_mix_state_cache = {}
		_render_zone_mix(false)
		_policy_title.text = "Containing policy"
		_policy_line.text = "—"
		_checksum_line.text = "settlements %s · district — · policies —" % _settlement_checksum
	_refresh_export_labels()
	_set_message("Empty settlement layer: %s settlements." % _i18n.format_int(0), false)
	_refresh_state_label()


func _show_unavailable(code: String, message: String) -> void:
	_unavailable_code = code
	_district = {}
	_district_ok = false
	_settlements = []
	_settlement_checksum = ""
	_selected_id = 0
	_policies = []
	_policy_checksum = ""
	_policy_error = ""
	_rebuild_list()
	if _empty_label != null:
		_empty_label.visible = true
		_empty_label.text = "Settlement layer unavailable."
	if _summary_title != null:
		_summary_title.text = "District unavailable"
	if _settlement_line != null:
		_settlement_line.text = (
			"Cannot read settlements: %s (%s)" % [code, message]
			if not message.is_empty()
			else "Cannot read settlements: %s" % code
		)
		_membership_line.text = "—"
		_clear_members()
		_district_line.text = "District unavailable — the panel does not retry."
		_jobs_line.text = "—"
		_needs_line.text = "—"
		_build_line.text = "—"
		_zone_mix = {}
		_zone_mix_ok = false
		_zone_mix_state_cache = {}
		_render_zone_mix(true)
		_policy_title.text = "Containing policy"
		_policy_line.text = "—"
		_checksum_line.text = "settlements — · district — · policies —"
	_refresh_export_labels()
	_set_message("Unavailable: %s" % code, false)
	_refresh_state_label()


func _render_selection() -> void:
	var settlement := _find_settlement(_selected_id)
	if settlement.is_empty():
		_show_empty()
		return
	if _empty_label != null:
		_empty_label.visible = false
	var center := _settlement_center(settlement)
	var settlement_name := str(settlement.get("name", ""))
	var owner := str(settlement.get("owner", ""))
	if _summary_title != null:
		_summary_title.text = "#%s %s" % [_i18n.format_int(_selected_id), settlement_name]
	if _settlement_line != null:
		_settlement_line.text = "#%s %s · owner %s · centre (%s, %s) · radius %s m · tax %s%%" % [
			_i18n.format_int(_selected_id),
			settlement_name,
			owner,
			_i18n.format_float(center.x, 0),
			_i18n.format_float(center.y, 0),
			_i18n.format_int(int(settlement.get("radius_m", 0))),
			_i18n.format_int(int(settlement.get("tax_rate", 0))),
		]
		if _membership_line != null:
			_membership_line.text = _membership_summary(settlement)
		_render_members(settlement)
		_render_district()
		_render_zone_mix(true)
		_render_policy(center)
		_checksum_line.text = "settlements %s · district %s · policies %s" % [
			_settlement_checksum if not _settlement_checksum.is_empty() else "—",
			_district_checksum(),
			_policy_checksum if not _policy_checksum.is_empty() else "—",
		]
	_refresh_export_labels()
	_set_message(
		"Selected #%s %s · 256 m district." % [_i18n.format_int(_selected_id), settlement_name],
		false
	)
	_refresh_state_label()


func _render_district() -> void:
	if not _district_ok:
		_district_line.text = "District summary unavailable (%s)." % (
			"no settlement" if _district.is_empty() else "bridge error"
		)
		_jobs_line.text = "—"
		_needs_line.text = "—"
		_build_line.text = "—"
		return
	var population := int(_district.get("population", 0))
	var happiness := "—"
	var needs := "—"
	if population > 0:
		happiness = _i18n.format_float(float(_district.get("happiness", 0.0)) * 100.0, 0) + "%"
		needs = "food %s%% · water %s%% · rest %s%%" % [
			_i18n.format_float(float(_district.get("food", 0.0)) * 100.0, 0),
			_i18n.format_float(float(_district.get("water", 0.0)) * 100.0, 0),
			_i18n.format_float(float(_district.get("rest", 0.0)) * 100.0, 0),
		]
	_district_line.text = "Population %s · housing %s (%s vacant) · households %s" % [
		_i18n.format_int(population),
		_i18n.format_int(int(_district.get("housing_capacity", 0))),
		_i18n.format_int(int(_district.get("vacancies", 0))),
		_i18n.format_int(int(_district.get("households", 0))),
	]
	_jobs_line.text = "Jobs %s · %s employed · %s unemployed" % [
		_i18n.format_int(int(_district.get("jobs", 0))),
		_i18n.format_int(int(_district.get("employed", 0))),
		_i18n.format_int(int(_district.get("unemployed", 0))),
	]
	_needs_line.text = "Happiness %s · %s · commute %s m" % [
		happiness,
		needs,
		_i18n.format_float(float(_district.get("average_commute_m", 0.0)), 0),
	]
	_build_line.text = "Completed buildings %s · construction sites %s · radius %s m" % [
		_i18n.format_int(int(_district.get("completed_buildings", 0))),
		_i18n.format_int(int(_district.get("construction_sites", 0))),
		_i18n.format_float(float(_district.get("radius_m", DISTRICT_RADIUS_M)), 0),
	]


## Parse the current bridge payload into a stable read-only state. Percentages
## use the shared integer largest-remainder helper so every positive total sums
## to 100; an empty district produces zero counts and no fabricated shares.
func _zone_mix_state_for(payload: Dictionary, payload_ok: bool) -> Dictionary:
	var counts_source = payload.get("counts", null) if payload_ok else null
	var available := payload_ok and bool(payload.get("ok", false)) and counts_source is Dictionary
	var counts := ZoneMixPanel.parse_zone_counts(counts_source if available else {})
	var total := int(counts.get("total", 0))
	var percentages := ZoneMixPanel.largest_remainder_percentages(counts) \
		if available and total > 0 else ZoneMixPanel.largest_remainder_percentages({})
	var percent_sum := 0
	for key in ZoneMixPanel.ZONE_ORDER:
		percent_sum += int(percentages.get(key, 0))
	return {
		"ok": available,
		"selected_id": _selected_id,
		"radius_m": float(payload.get("radius_m", DISTRICT_RADIUS_M)) if available else DISTRICT_RADIUS_M,
		"checksum": str(payload.get("checksum", "0000000000000000")) if available else "0000000000000000",
		"counts": counts,
		"percentages": percentages,
		"percent_sum": percent_sum,
		"total": total,
		"empty": available and total == 0,
	}


## Render the locale-aware read-only zone mix block. `show_unavailable_note`
## is false only for the no-settlement empty-session clearing path.
func _render_zone_mix(show_unavailable_note: bool = true) -> void:
	var state := _zone_mix_state_for(_zone_mix, _zone_mix_ok)
	_zone_mix_state_cache = state
	var available := bool(state.get("ok", false))
	var empty := bool(state.get("empty", false))
	var has_rows := available and not empty
	var counts: Dictionary = state.get("counts", {})
	var percentages: Dictionary = state.get("percentages", {})
	if _zone_mix_title != null:
		_zone_mix_title.text = _i18n.t("base.ui.district.zone_mix.title")
	for key in ZoneMixPanel.ZONE_ORDER:
		var label = _zone_mix_rows.get(key, null)
		if label == null:
			continue
		var row_name: String = _i18n.t("base.ui.world.zone_%s" % key)
		if has_rows:
			label.text = _i18n.t("base.ui.district.zone_mix.row", {
				"name": row_name,
				"count": _i18n.format_int(int(counts.get(key, 0))),
				"percent": _i18n.format_int(int(percentages.get(key, 0))),
			})
			Design.set_color_role(label, "font_color", "text")
		else:
			label.text = _i18n.t("base.ui.district.zone_mix.row_unavailable", {
				"name": row_name,
				"value": _i18n.NOT_AVAILABLE,
			})
			Design.set_color_role(label, "font_color", "text_muted")
	if _zone_mix_total != null:
		if has_rows:
			_zone_mix_total.text = _i18n.t("base.ui.district.zone_mix.total", {
				"count": _i18n.format_int(int(state.get("total", 0))),
			})
			Design.set_color_role(_zone_mix_total, "font_color", "text")
		else:
			_zone_mix_total.text = _i18n.t("base.ui.district.zone_mix.total_unavailable", {
				"value": _i18n.NOT_AVAILABLE,
			})
			Design.set_color_role(_zone_mix_total, "font_color", "text_muted")
	if _zone_mix_note != null:
		if available and empty:
			_zone_mix_note.text = _i18n.t("base.ui.district.zone_mix.empty")
			Design.set_color_role(_zone_mix_note, "font_color", "text_muted")
			_zone_mix_note.visible = true
		elif not available and show_unavailable_note:
			_zone_mix_note.text = _i18n.t("base.ui.district.zone_mix.unavailable")
			Design.set_color_role(_zone_mix_note, "font_color", "danger")
			_zone_mix_note.visible = true
		else:
			_zone_mix_note.text = ""
			_zone_mix_note.visible = false


# --- Read-only state accessors (smoke and tests) ---------------------------

## Current per-district zone mix state. Pure copy; never touches the bridge.
func zone_mix_state() -> Dictionary:
	return _zone_mix_state_cache.duplicate(true)


func zone_mix_title_text() -> String:
	return _zone_mix_title.text if _zone_mix_title != null else ""


func zone_mix_row_text(key: String) -> String:
	var label = _zone_mix_rows.get(key, null)
	return label.text if label != null else ""


func zone_mix_total_text() -> String:
	return _zone_mix_total.text if _zone_mix_total != null else ""


func zone_mix_note_text() -> String:
	return _zone_mix_note.text if _zone_mix_note != null else ""


func zone_mix_empty_visible() -> bool:
	return _zone_mix_note != null and _zone_mix_note.visible


func _render_policy(settlement_center: Vector2) -> void:
	if not _policy_error.is_empty():
		_policy_line.text = "Policies unavailable (%s)." % _policy_error
		return
	var policy := _containing_policy(settlement_center)
	if policy.is_empty():
		_policy_line.text = "No containing policy."
		return
	var center := _policy_center(policy)
	_policy_line.text = "#%s %s · centre (%s, %s) · r %s m · tax ×%s · funding ×%s · construction %s" % [
		_i18n.format_int(int(policy.get("id", 0))),
		str(policy.get("name", "")),
		_i18n.format_float(center.x, 0),
		_i18n.format_float(center.y, 0),
		_i18n.format_float(float(policy.get("radius_m", 0.0)), 1),
		_i18n.format_float(float(policy.get("tax_multiplier", 0.0)), 2),
		_i18n.format_float(float(policy.get("service_funding", 0.0)), 2),
		"on" if bool(policy.get("construction_allowed", false)) else "off",
	]


# --- Copy / Export TSV -----------------------------------------------------

func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n != null:
		return _i18n.t(key, params)
	if params.is_empty():
		return fallback
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % str(name), str(params[name]))
	return text


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return str(snappedf(value, pow(10.0, -decimals)))


func _clip_export(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return is_visible_in_tree() and _action_bar != null \
		and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible \
		and _export_actions_available()


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _export_status != null and _export_status.visible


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


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func has_action_focus() -> bool:
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func has_control_focus() -> bool:
	return has_action_focus() or (_list != null and _list.has_focus()) \
		or (_seed_edit != null and _seed_edit.has_focus())


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled:
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


func action_focus_neighbors_ok() -> bool:
	if _copy_button == null or _export_button == null:
		return false
	for button in [_copy_button, _export_button]:
		if not button.has_theme_stylebox_override("focus"):
			return false
		if button.focus_mode != Control.FOCUS_ALL:
			return false
		if button.focus_neighbor_left.is_empty() \
				or button.focus_neighbor_right.is_empty() \
				or button.focus_neighbor_top.is_empty() \
				or button.focus_neighbor_bottom.is_empty():
			return false
	return true


func export_snapshot() -> Dictionary:
	return {
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"status": _export_status.accessibility_name if _export_status != null else "",
		"status_desc": _export_status.accessibility_description if _export_status != null else "",
		"live": _live.accessibility_description if _live != null else "",
		"live_name": _live.accessibility_name if _live != null else "",
		"live_level": int(_live.accessibility_live) if _live != null else 0,
		"copy_visible": _copy_button != null and _copy_button.visible,
		"export_visible": _export_button != null and _export_button.visible,
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"export_enabled": _export_button != null and not _export_button.disabled,
	}


## Override the clipboard writer for tests; an invalid Callable restores the
## DisplayServer/headless seam.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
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


## Developer/smoke seam: mark the panel closed or reopened. The scene is always
## open by default; closing hides and disables the actions and refuses direct
## copy/export calls without touching the bridge.
func set_closed(value: bool) -> void:
	_closed = value
	if _closed and has_action_focus():
		_release_action_focus()
	_refresh_export_labels()


func is_closed() -> bool:
	return _closed


func _export_actions_available() -> bool:
	if _closed or not _unavailable_code.is_empty() or _core == null:
		return false
	return not _export_source_entries().is_empty()


func _refresh_export_labels() -> void:
	if _copy_button != null:
		var copy_text := _t("base.ui.district_panel.copy", "Copy")
		_copy_button.text = copy_text
		_copy_button.accessibility_name = _clip_export(copy_text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip_export(_t(
			"base.ui.district_panel.copy_desc",
			"Copy the full district overview as TSV."
		), A11Y_DESCRIPTION_LIMIT)
		_copy_button.tooltip_text = _copy_button.accessibility_description
	if _export_button != null:
		var export_text := _t("base.ui.district_panel.export", "Export TSV")
		_export_button.text = export_text
		_export_button.accessibility_name = _clip_export(export_text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip_export(_t(
			"base.ui.district_panel.export_desc",
			"Save the full district overview as a TSV file."
		), A11Y_DESCRIPTION_LIMIT)
		_export_button.tooltip_text = _export_button.accessibility_description
	if _live != null:
		_live.accessibility_name = _clip_export(_t(
			"base.ui.district_panel.a11y.live", "District panel announcements"
		), A11Y_NAME_LIMIT)
		if _last_announcement.is_empty():
			_live.accessibility_description = _clip_export(
				_t("base.ui.district_panel.a11y.live", "District panel announcements"),
				A11Y_DESCRIPTION_LIMIT
			)
	_refresh_export_actions()


func _refresh_export_actions() -> void:
	var populated := _export_actions_available()
	if _action_bar != null:
		_action_bar.visible = populated
	if _copy_button != null:
		_copy_button.visible = populated
		_copy_button.disabled = not populated
	if _export_button != null:
		_export_button.visible = populated
		_export_button.disabled = not populated
	if not populated and has_action_focus():
		_release_action_focus()
	_wire_action_neighbors()


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	_copy_button.focus_neighbor_top = _copy_button.get_path()
	_copy_button.focus_neighbor_bottom = _copy_button.get_path()
	_export_button.focus_neighbor_top = _export_button.get_path()
	_export_button.focus_neighbor_bottom = _export_button.get_path()


func _release_action_focus() -> void:
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


func _activate_action() -> bool:
	if _copy_button != null and _copy_button.has_focus():
		copy_district_panel()
		return true
	if _export_button != null and _export_button.has_focus():
		export_district_panel()
		return true
	return false


func _switch_action(step: int) -> void:
	var actions: Array = [_copy_button, _export_button]
	if actions.is_empty():
		return
	var index := 0
	for i in actions.size():
		if (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	var next_button: Button = actions[next]
	next_button.grab_focus()
	if next_button.has_focus():
		_gamepad_focus = "copy" if next == 0 else "export"


func _move_action_controls(direction: int) -> bool:
	var effective := -direction if is_layout_rtl() else direction
	_switch_action(effective)
	return has_action_focus()


func _export_nonneg_int(value):
	if value is bool:
		return null
	if value is int:
		return int(value) if int(value) >= 0 else null
	if value is float:
		var number := float(value)
		if not is_finite(number) or number < 0.0 or number != floor(number):
			return null
		return int(number)
	return null


func _export_nonneg_number(value):
	if value is bool:
		return null
	if value is int:
		return float(value) if int(value) >= 0 else null
	if value is float:
		var number := float(value)
		if not is_finite(number) or number < 0.0:
			return null
		return number
	return null


func _export_text(value) -> String:
	if value is String or value is StringName:
		var text := str(value)
		if not text.strip_edges().is_empty():
			return text
	return ""


func _export_center(value):
	if value is Vector2:
		var vec := value as Vector2
		if is_finite(vec.x) and is_finite(vec.y):
			return vec
		return null
	var values: Array = []
	if value is Array or value is PackedFloat32Array or value is PackedFloat64Array \
			or value is PackedInt32Array or value is PackedInt64Array:
		for item in value:
			values.append(item)
	else:
		return null
	if values.size() < 2 or values[0] is bool or values[1] is bool:
		return null
	if not (values[0] is int or values[0] is float):
		return null
	if not (values[1] is int or values[1] is float):
		return null
	var x := float(values[0])
	var z := float(values[1])
	if not is_finite(x) or not is_finite(z):
		return null
	return Vector2(x, z)


func _export_signature(value) -> String:
	if value is Dictionary:
		var dict: Dictionary = value
		var keys: Array = []
		for key in dict.keys():
			keys.append(str(key))
		keys.sort()
		var parts: PackedStringArray = PackedStringArray()
		for key in keys:
			parts.append("%s=%s" % [str(key), _export_signature(dict.get(key, null))])
		return "{" + ",".join(parts) + "}"
	if value is Array or value is PackedFloat32Array or value is PackedFloat64Array \
			or value is PackedInt32Array or value is PackedInt64Array \
			or value is PackedStringArray:
		var parts: PackedStringArray = PackedStringArray()
		for item in value:
			parts.append(_export_signature(item))
		return "[" + ",".join(parts) + "]"
	return str(value)


func _export_settlement_less(a, b) -> bool:
	var a_dict: Dictionary = a
	var b_dict: Dictionary = b
	var a_id = _export_nonneg_int(a_dict.get("id", null))
	var b_id = _export_nonneg_int(b_dict.get("id", null))
	if a_id == null or b_id == null:
		if a_id != null:
			return true
		if b_id != null:
			return false
		return _export_signature(a_dict) < _export_signature(b_dict)
	if int(a_id) != int(b_id):
		return int(a_id) < int(b_id)
	return _export_signature(a_dict) < _export_signature(b_dict)


func _export_source_entries() -> Array:
	var entries: Array = []
	for raw in _settlements:
		if raw is Dictionary:
			entries.append(raw)
	entries.sort_custom(_export_settlement_less)
	return entries


func _export_model_ok() -> bool:
	if _core == null or not _unavailable_code.is_empty():
		return false
	return not _export_source_entries().is_empty()


func _export_district_payload(settlement: Dictionary) -> Dictionary:
	var center = _export_center(settlement.get("center", null))
	if center == null:
		return {"ok": false, "payload": {}, "code": "center"}
	if _core == null:
		return {"ok": false, "payload": {}, "code": "no_core"}
	var result: Dictionary = _core.district_summary(
		_seed, center.x, center.y, DISTRICT_RADIUS_M
	)
	if bool(result.get("ok", false)):
		return {"ok": true, "payload": result, "code": ""}
	return {
		"ok": false,
		"payload": result,
		"code": str(result.get("error_code", result.get("error", "unavailable"))),
	}


func _export_zone_payload(settlement: Dictionary) -> Dictionary:
	var center = _export_center(settlement.get("center", null))
	if center == null:
		return {"ok": false, "payload": {}, "code": "center"}
	if _core == null:
		return {"ok": false, "payload": {}, "code": "no_core"}
	var result: Dictionary = _core.district_zone_mix(
		_seed, center.x, center.y, DISTRICT_RADIUS_M
	)
	if bool(result.get("ok", false)):
		return {"ok": true, "payload": result, "code": ""}
	return {
		"ok": false,
		"payload": result,
		"code": str(result.get("error_code", result.get("error", "unavailable"))),
	}


func export_columns() -> Array:
	return [
		_t("base.ui.district_panel.export.column.settlement_id", "Settlement ID"),
		_t("base.ui.district_panel.export.column.settlement_name", "Settlement name"),
		_t("base.ui.district_panel.export.column.owner", "Owner"),
		_t("base.ui.district_panel.export.column.center_x", "Centre X"),
		_t("base.ui.district_panel.export.column.center_z", "Centre Z"),
		_t("base.ui.district_panel.export.column.radius_m", "Radius m"),
		_t("base.ui.district_panel.export.column.tax_rate", "Tax %"),
		_t("base.ui.district_panel.export.column.owned", "Owned"),
		_t("base.ui.district_panel.export.column.owner_id", "Owner ID"),
		_t("base.ui.district_panel.export.column.member_count", "Members"),
		_t("base.ui.district_panel.export.column.membership_revision", "Membership revision"),
		_t("base.ui.district_panel.export.column.district_state", "District state"),
		_t("base.ui.district_panel.export.column.district_radius_m", "District radius m"),
		_t("base.ui.district_panel.export.column.population", "Population"),
		_t("base.ui.district_panel.export.column.housing_capacity", "Housing capacity"),
		_t("base.ui.district_panel.export.column.vacancies", "Vacancies"),
		_t("base.ui.district_panel.export.column.households", "Households"),
		_t("base.ui.district_panel.export.column.jobs", "Jobs"),
		_t("base.ui.district_panel.export.column.employed", "Employed"),
		_t("base.ui.district_panel.export.column.unemployed", "Unemployed"),
		_t("base.ui.district_panel.export.column.happiness", "Happiness %"),
		_t("base.ui.district_panel.export.column.food", "Food %"),
		_t("base.ui.district_panel.export.column.water", "Water %"),
		_t("base.ui.district_panel.export.column.rest", "Rest %"),
		_t("base.ui.district_panel.export.column.avg_commute_m", "Avg commute m"),
		_t("base.ui.district_panel.export.column.completed_buildings", "Completed buildings"),
		_t("base.ui.district_panel.export.column.construction_sites", "Construction sites"),
		_t("base.ui.district_panel.export.column.zone_residential", "Residential cells"),
		_t("base.ui.district_panel.export.column.zone_commercial", "Commercial cells"),
		_t("base.ui.district_panel.export.column.zone_industrial", "Industrial cells"),
		_t("base.ui.district_panel.export.column.zone_park", "Park cells"),
		_t("base.ui.district_panel.export.column.zone_total", "Total zoned cells"),
		_t("base.ui.district_panel.export.column.policy_id", "Policy ID"),
		_t("base.ui.district_panel.export.column.policy_name", "Policy name"),
		_t("base.ui.district_panel.export.column.policy_center_x", "Policy centre X"),
		_t("base.ui.district_panel.export.column.policy_center_z", "Policy centre Z"),
		_t("base.ui.district_panel.export.column.policy_radius_m", "Policy radius m"),
		_t("base.ui.district_panel.export.column.policy_tax", "Policy tax ×"),
		_t("base.ui.district_panel.export.column.policy_funding", "Policy funding ×"),
		_t("base.ui.district_panel.export.column.policy_construction", "Construction allowed"),
		_t("base.ui.district_panel.export.column.missing", "Missing"),
	]


func _export_add_reason(reasons: Array, key: String) -> void:
	if not reasons.has(key):
		reasons.append(key)


func _export_reason_fallback(key: String) -> String:
	match key:
		"missing.id":
			return "settlement ID unavailable"
		"missing.name":
			return "settlement name unavailable"
		"missing.owner":
			return "owner unavailable"
		"missing.center":
			return "centre unavailable"
		"missing.radius":
			return "radius unavailable"
		"missing.tax":
			return "tax rate unavailable"
		"missing.ownership":
			return "ownership unavailable"
		"missing.owner_id":
			return "owner ID unavailable"
		"missing.members":
			return "membership unavailable"
		"missing.membership_revision":
			return "membership revision unavailable"
		"missing.district":
			return "district summary unavailable"
		"missing.district_radius":
			return "district radius unavailable"
		"missing.population":
			return "population unavailable"
		"missing.housing":
			return "housing unavailable"
		"missing.vacancies":
			return "vacancies unavailable"
		"missing.households":
			return "households unavailable"
		"missing.jobs":
			return "jobs unavailable"
		"missing.employed":
			return "employed unavailable"
		"missing.unemployed":
			return "unemployed unavailable"
		"missing.happiness":
			return "happiness unavailable"
		"missing.food":
			return "food unavailable"
		"missing.water":
			return "water unavailable"
		"missing.rest":
			return "rest unavailable"
		"missing.commute":
			return "commute unavailable"
		"missing.completed_buildings":
			return "completed buildings unavailable"
		"missing.construction_sites":
			return "construction sites unavailable"
		"missing.zone_mix":
			return "zone mix unavailable"
		"missing.zone_residential":
			return "residential cells unavailable"
		"missing.zone_commercial":
			return "commercial cells unavailable"
		"missing.zone_industrial":
			return "industrial cells unavailable"
		"missing.zone_park":
			return "park cells unavailable"
		"missing.zone_total":
			return "total zoned cells unavailable"
		"missing.policy":
			return "policy state unavailable"
		"missing.policy_id":
			return "policy ID unavailable"
		"missing.policy_name":
			return "policy name unavailable"
		"missing.policy_center":
			return "policy centre unavailable"
		"missing.policy_radius":
			return "policy radius unavailable"
		"missing.policy_tax":
			return "policy tax unavailable"
		"missing.policy_funding":
			return "policy funding unavailable"
		"missing.policy_construction":
			return "construction switch unavailable"
		"reason.unowned":
			return "unowned"
		"reason.no_policy":
			return "no containing policy"
	return key


func _export_reason_text(reasons: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for key in reasons:
		var code := str(key)
		parts.append(_t(
			"base.ui.district_panel.export." + code,
			_export_reason_fallback(code)
		))
	return " · ".join(parts)


func _export_int_cell(value, reasons: Array, key: String) -> String:
	var parsed = _export_nonneg_int(value)
	if parsed == null:
		_export_add_reason(reasons, "missing." + key)
		return EXPORT_DASH
	return _fmt_int(int(parsed))


func _export_number_cell(value, reasons: Array, key: String, scale: float = 1.0, suffix: String = "") -> String:
	var parsed = _export_nonneg_number(value)
	if parsed == null:
		_export_add_reason(reasons, "missing." + key)
		return EXPORT_DASH
	return _fmt_float(float(parsed) * scale, 0) + suffix


func _export_row(settlement: Dictionary) -> Array:
	var reasons: Array = []

	# Settlement identity and membership.
	var id_value = _export_nonneg_int(settlement.get("id", null))
	var id_text := EXPORT_DASH
	if id_value == null:
		_export_add_reason(reasons, "missing.id")
	else:
		id_text = _fmt_int(int(id_value))

	var name_value := _export_text(settlement.get("name", null))
	var name_text := EXPORT_DASH
	if name_value.is_empty():
		_export_add_reason(reasons, "missing.name")
	else:
		name_text = name_value

	var owner_value := _export_text(settlement.get("owner", null))
	var owner_text := EXPORT_DASH
	if owner_value.is_empty():
		_export_add_reason(reasons, "missing.owner")
	else:
		owner_text = owner_value

	var center = _export_center(settlement.get("center", null))
	var center_x_text := EXPORT_DASH
	var center_z_text := EXPORT_DASH
	if center == null:
		_export_add_reason(reasons, "missing.center")
	else:
		center_x_text = _fmt_float((center as Vector2).x, 0)
		center_z_text = _fmt_float((center as Vector2).y, 0)

	var radius_value = _export_nonneg_number(settlement.get("radius_m", null))
	var radius_text := EXPORT_DASH
	if radius_value == null:
		_export_add_reason(reasons, "missing.radius")
	else:
		var radius_num := float(radius_value)
		radius_text = _fmt_int(int(radius_num)) if radius_num == floor(radius_num) \
			else _fmt_float(radius_num, 1)

	var tax_value = _export_nonneg_int(settlement.get("tax_rate", null))
	var tax_text := EXPORT_DASH
	if tax_value == null:
		_export_add_reason(reasons, "missing.tax")
	else:
		tax_text = _fmt_int(int(tax_value))

	var owned_raw = settlement.get("owned", null)
	var owned_valid := owned_raw is bool
	var owned_text := EXPORT_DASH
	var owned := false
	if owned_valid:
		owned = bool(owned_raw)
		owned_text = _t(
			"base.ui.district_panel.export.yes" if owned
			else "base.ui.district_panel.export.no",
			"Yes" if owned else "No"
		)
	else:
		_export_add_reason(reasons, "missing.ownership")

	var owner_id_text := EXPORT_DASH
	if owned_valid and not owned:
		_export_add_reason(reasons, "reason.unowned")
	else:
		var owner_id_value = _export_nonneg_int(settlement.get("owner_id", null))
		if owner_id_value == null:
			_export_add_reason(reasons, "missing.owner_id")
		else:
			owner_id_text = _fmt_int(int(owner_id_value))

	var members_raw = settlement.get("members", null)
	var member_count_text := EXPORT_DASH
	if members_raw is Array:
		member_count_text = _fmt_int((members_raw as Array).size())
	else:
		_export_add_reason(reasons, "missing.members")

	var revision_value = _export_nonneg_int(
		settlement.get("membership_revision", null)
	)
	var revision_text := EXPORT_DASH
	if revision_value == null:
		_export_add_reason(reasons, "missing.membership_revision")
	else:
		revision_text = _fmt_int(int(revision_value))

	# District summary (derived, read-only bridge query per row).
	var district_result := _export_district_payload(settlement)
	var district_ok := bool(district_result.get("ok", false))
	var district_payload: Dictionary = district_result.get("payload", {})
	var district_state_text := _t(
		"base.ui.district_panel.export.state.available" if district_ok
		else "base.ui.district_panel.export.state.unavailable",
		"Available" if district_ok else "Unavailable"
	)
	var district_cells: Array = []
	if district_ok:
		district_cells = [
			_export_int_cell(district_payload.get("radius_m", null), reasons, "district_radius"),
			_export_int_cell(district_payload.get("population", null), reasons, "population"),
			_export_int_cell(district_payload.get("housing_capacity", null), reasons, "housing"),
			_export_int_cell(district_payload.get("vacancies", null), reasons, "vacancies"),
			_export_int_cell(district_payload.get("households", null), reasons, "households"),
			_export_int_cell(district_payload.get("jobs", null), reasons, "jobs"),
			_export_int_cell(district_payload.get("employed", null), reasons, "employed"),
			_export_int_cell(district_payload.get("unemployed", null), reasons, "unemployed"),
			_export_number_cell(district_payload.get("happiness", null), reasons, "happiness", 100.0, "%"),
			_export_number_cell(district_payload.get("food", null), reasons, "food", 100.0, "%"),
			_export_number_cell(district_payload.get("water", null), reasons, "water", 100.0, "%"),
			_export_number_cell(district_payload.get("rest", null), reasons, "rest", 100.0, "%"),
			_export_number_cell(district_payload.get("average_commute_m", null), reasons, "commute"),
			_export_int_cell(district_payload.get("completed_buildings", null), reasons, "completed_buildings"),
			_export_int_cell(district_payload.get("construction_sites", null), reasons, "construction_sites"),
		]
	else:
		_export_add_reason(reasons, "missing.district")
		for _index in 15:
			district_cells.append(EXPORT_DASH)

	# Per-district zone mix counts (derived, read-only bridge query per row).
	var zone_result := _export_zone_payload(settlement)
	var zone_ok := bool(zone_result.get("ok", false))
	var zone_payload: Dictionary = zone_result.get("payload", {})
	var zone_cells: Array = []
	if zone_ok:
		var counts_value = zone_payload.get("counts", null)
		if counts_value is Dictionary:
			var counts: Dictionary = counts_value
			for zone_key in EXPORT_ZONE_KEYS:
				zone_cells.append(_export_int_cell(
					counts.get(zone_key, null), reasons, "zone_" + zone_key
				))
			zone_cells.append(_export_int_cell(
				counts.get("total", null), reasons, "zone_total"
			))
		else:
			_export_add_reason(reasons, "missing.zone_mix")
			for _index in 5:
				zone_cells.append(EXPORT_DASH)
	else:
		_export_add_reason(reasons, "missing.zone_mix")
		for _index in 5:
			zone_cells.append(EXPORT_DASH)

	# Smallest-id containing policy, as displayed in the summary.
	var policy_cells: Array = [EXPORT_DASH, EXPORT_DASH, EXPORT_DASH, EXPORT_DASH,
		EXPORT_DASH, EXPORT_DASH, EXPORT_DASH, EXPORT_DASH]
	if not _policy_error.is_empty():
		_export_add_reason(reasons, "missing.policy")
	elif center == null:
		_export_add_reason(reasons, "missing.policy")
	else:
		var policy := _containing_policy(center)
		if policy.is_empty():
			_export_add_reason(reasons, "reason.no_policy")
		else:
			var p_id = _export_nonneg_int(policy.get("id", null))
			if p_id == null:
				_export_add_reason(reasons, "missing.policy_id")
			else:
				policy_cells[0] = _fmt_int(int(p_id))
			var p_name := _export_text(policy.get("name", null))
			if p_name.is_empty():
				_export_add_reason(reasons, "missing.policy_name")
			else:
				policy_cells[1] = p_name
			var p_center = _export_center(policy.get("center", null))
			if p_center == null:
				_export_add_reason(reasons, "missing.policy_center")
			else:
				policy_cells[2] = _fmt_float((p_center as Vector2).x, 0)
				policy_cells[3] = _fmt_float((p_center as Vector2).y, 0)
			var p_radius = _export_nonneg_number(policy.get("radius_m", null))
			if p_radius == null:
				_export_add_reason(reasons, "missing.policy_radius")
			else:
				var p_radius_num := float(p_radius)
				policy_cells[4] = _fmt_int(int(p_radius_num)) if p_radius_num == floor(p_radius_num) \
					else _fmt_float(p_radius_num, 1)
			var p_tax = _export_nonneg_number(policy.get("tax_multiplier", null))
			if p_tax == null:
				_export_add_reason(reasons, "missing.policy_tax")
			else:
				policy_cells[5] = _fmt_float(float(p_tax), 2)
			var p_funding = _export_nonneg_number(policy.get("service_funding", null))
			if p_funding == null:
				_export_add_reason(reasons, "missing.policy_funding")
			else:
				policy_cells[6] = _fmt_float(float(p_funding), 2)
			var p_construction = policy.get("construction_allowed", null)
			if p_construction is bool:
				policy_cells[7] = _t(
					"base.ui.district_panel.export.allowed" if bool(p_construction)
					else "base.ui.district_panel.export.blocked",
					"Allowed" if bool(p_construction) else "Blocked"
				)
			else:
				_export_add_reason(reasons, "missing.policy_construction")

	var row: Array = [
		id_text,
		name_text,
		owner_text,
		center_x_text,
		center_z_text,
		radius_text,
		tax_text,
		owned_text,
		owner_id_text,
		member_count_text,
		revision_text,
		district_state_text,
	]
	row.append_array(district_cells)
	row.append_array(zone_cells)
	row.append_array(policy_cells)
	row.append(_export_reason_text(reasons))
	return row


## Every modeled settlement/district row in deterministic ascending settlement
## id order, independent of UI selection, list scroll, and payload order.
## Absent, wrong-type, non-finite, or negative fields stay `—` with an explicit
## localized Missing reason; nothing is fabricated.
func export_rows() -> Array:
	var rows: Array = []
	if not _export_model_ok():
		return rows
	for settlement in _export_source_entries():
		rows.append(_export_row(settlement))
	return rows


func _export_summary_line(rows: Array = []) -> String:
	var district_count := 0
	var policy_count := 0
	var available_text := _t(
		"base.ui.district_panel.export.state.available", "Available"
	)
	for raw in rows:
		if not (raw is Array):
			continue
		var row: Array = raw
		if row.size() > 32 and str(row[11]) == available_text:
			district_count += 1
		if row.size() > 32 and str(row[32]) != EXPORT_DASH:
			policy_count += 1
	return _t(
		"base.ui.district_panel.export.summary",
		"Districts — {settlements} settlements · {districts} districts · {policies} policies",
		{
			"settlements": _fmt_int(rows.size()),
			"districts": _fmt_int(district_count),
			"policies": _fmt_int(policy_count),
		}
	)


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so column shape survives round trips.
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
	if not _export_model_ok():
		return ""
	var rows := export_rows()
	if rows.is_empty():
		return ""
	var summary := _export_summary_line(rows).replace("\r", " ").replace("\n", " ")
	var table := format_tsv(export_columns(), rows)
	return "# " + summary + "\n" + table


func export_within_bounds() -> bool:
	if not _export_model_ok():
		return false
	var entries := _export_source_entries()
	if entries.is_empty() or entries.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			var injected_dict: Dictionary = injected
			var written := bool(injected_dict.get(
				"written", injected_dict.get("clipboard", false)
			))
			return {
				"clipboard": bool(injected_dict.get("clipboard", written)),
				"written": written,
				"reason": str(injected_dict.get(
					"reason", "" if written else "no_clipboard"
				)),
			}
		var accepted := bool(injected)
		return {
			"clipboard": accepted,
			"written": accepted,
			"reason": "" if accepted else "no_clipboard",
		}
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


func _missing_status() -> String:
	if _closed:
		return "closed"
	if not is_inside_tree() or not is_visible_in_tree():
		return "hidden"
	if _core == null or not _unavailable_code.is_empty():
		return "unavailable"
	if _export_source_entries().is_empty():
		return "empty"
	return ""


func _missing_reason(status: String) -> String:
	if status == "unavailable":
		return _unavailable_code if not _unavailable_code.is_empty() else "unavailable"
	return status


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _t(
				"base.ui.district_panel.copy_empty" if is_copy
				else "base.ui.district_panel.export_empty",
				"No settlements to copy." if is_copy else "No settlements to export."
			)
		"closed":
			return _t(
				"base.ui.district_panel.copy_closed" if is_copy
				else "base.ui.district_panel.export_closed",
				"District panel closed; nothing to copy." if is_copy
				else "District panel closed; nothing to export."
			)
		"hidden":
			return _t(
				"base.ui.district_panel.copy_hidden" if is_copy
				else "base.ui.district_panel.export_hidden",
				"District panel hidden; nothing to copy." if is_copy
				else "District panel hidden; nothing to export."
			)
	return _t(
		"base.ui.district_panel.copy_unavailable" if is_copy
		else "base.ui.district_panel.export_unavailable",
		"District overview unavailable; nothing to copy." if is_copy
		else "District overview unavailable; nothing to export."
	)


## Record the full modeled district/settlement rows as TSV in the clipboard
## (headless reports the unavailable clipboard instead of pretending it wrote).
## Closed, hidden, empty, or unavailable panels refuse with explicit status.
func copy_district_panel() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"filtered": false,
		"reason": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = _missing_reason(missing_status)
		_last_copy_result = result
		var missing_msg := _missing_message(missing_status, "copy")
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
		msg = _t(
			"base.ui.district_panel.copied",
			"Copied {rows} settlement rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.district_panel.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} settlement rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_export_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled district/settlement rows as deterministic TSV.
## Writes through a `.tmp` sibling plus rename so a partial file never appears
## under the final name. Closed/hidden/empty/unavailable/oversized panels refuse
## before any filesystem write; write failures clean the `.tmp` sibling and
## leave an existing final file untouched. `path` overrides the default
## `user://exports/district_panel.tsv`; a trailing slash or existing directory
## target receives the panel filename.
func export_district_panel(path: String = "") -> Dictionary:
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
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = _missing_reason(missing_status)
		_last_export_result = result
		var missing_msg := _missing_message(missing_status, "export")
		_set_export_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := _export_source_entries().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.district_panel.export_too_large",
			"District overview too large to export."
		)
		_set_export_status(large_msg)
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
	var blocked_ancestor := false
	var probe := abs_dir
	while not probe.is_empty():
		if FileAccess.file_exists(probe):
			blocked_ancestor = true
			break
		var parent_dir := probe.get_base_dir()
		if parent_dir == probe:
			break
		probe = parent_dir
	var make_error := ERR_ALREADY_EXISTS
	if not blocked_ancestor:
		make_error = DirAccess.make_dir_recursive_absolute(abs_dir)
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
		var failed_msg := _t(
			"base.ui.district_panel.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_export_status(failed_msg)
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
	var msg := _t(
		"base.ui.district_panel.exported",
		"Exported {rows} settlement rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_export_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_district_panel()


func _on_export_pressed() -> void:
	export_district_panel()


func _set_export_status(text: String) -> void:
	_status_text = _clip_export(text, A11Y_STATUS_LIMIT)
	if _export_status != null:
		_export_status.text = _status_text
		_export_status.visible = not _status_text.is_empty()
		_export_status.accessibility_name = _clip_export(_t(
			"base.ui.district_panel.a11y.status", "Export status"
		), A11Y_NAME_LIMIT)
		_export_status.accessibility_description = _clip_export(
			_status_text if not _status_text.is_empty() else _status_text,
			A11Y_DESCRIPTION_LIMIT
		)


func _announce(text: String, kind: String) -> void:
	var message := _clip_export(text, A11Y_LIVE_LIMIT)
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		_live.text = message
		_live.accessibility_name = _clip_export(_t(
			"base.ui.district_panel.a11y.live", "District panel announcements"
		), A11Y_NAME_LIMIT)
		_live.accessibility_description = _clip_export(message, A11Y_DESCRIPTION_LIMIT)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(104.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "district_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


## Re-resolve one action button preset from the active mode. Split so a replay
## never rewrites the role registry it is iterating.
func _render_action_button(button: Button) -> void:
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _rebuild_list() -> void:
	if _list == null:
		return
	_syncing_list = true
	_list.clear()
	for raw in _settlements:
		if not (raw is Dictionary):
			continue
		var settlement: Dictionary = raw
		var id := int(settlement.get("id", 0))
		var center := _settlement_center(settlement)
		_list.add_item("#%s  %s  ·  %s  ·  centre (%s, %s)  ·  r %s m  ·  tax %s%%" % [
			_i18n.format_int(id),
			str(settlement.get("name", "")),
			str(settlement.get("owner", "")),
			_i18n.format_float(center.x, 0),
			_i18n.format_float(center.y, 0),
			_i18n.format_int(int(settlement.get("radius_m", 0))),
			_i18n.format_int(int(settlement.get("tax_rate", 0))),
		])
		_list.set_item_metadata(_list.item_count - 1, id)
		if id == _selected_id:
			_list.select(_list.item_count - 1)
	_syncing_list = false
	_refresh_export_actions()
	_refresh_state_label()


func _sync_list_selection() -> void:
	if _list == null:
		return
	_syncing_list = true
	for index in range(_list.item_count):
		if int(_list.get_item_metadata(index)) == _selected_id:
			_list.select(index)
			_list.ensure_current_is_visible()
			break
	_syncing_list = false


func _refresh_state_label() -> void:
	if _state_label == null:
		return
	var selected_text: String = (
		"none" if _selected_id == 0 else "#" + _i18n.format_int(_selected_id)
	)
	var policy_id := _contained_policy_id()
	var policy_text: String = "none" if policy_id == 0 else "#" + _i18n.format_int(policy_id)
	_state_label.text = "Seed %s · %s settlements · selected %s · policy %s · checksum %s" % [
		_i18n.format_int(_seed),
		_i18n.format_int(_settlements.size()),
		selected_text,
		policy_text,
		_panel_checksum(_selected_id, _district_checksum(), policy_id),
	]
	_refresh_accessibility()


func _set_message(text: String, is_error: bool) -> void:
	if _message_label == null:
		return
	_message_is_error = is_error
	_message_label.text = text
	Design.set_color_role(_message_label, "font_color", "danger" if is_error else "success")
	_refresh_accessibility()


func _step_selection(step: int) -> void:
	if _settlements.is_empty():
		return
	var ids: Array[int] = []
	for raw in _settlements:
		if raw is Dictionary:
			ids.append(int((raw as Dictionary).get("id", 0)))
	ids.sort()
	var index := ids.find(_selected_id)
	if index < 0:
		index = 0
	else:
		index = posmod(index + step, ids.size())
	_select_settlement(ids[index])


# --- Screen-reader semantics -----------------------------------------------

## One control's semantic entry. The district chrome stays English-only, so
## names/descriptions are literal developer text; readout descriptions mirror
## the visible line (which already follows the EN/DE number and member rules).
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
## the selected row text, and a labelled/unlabelled count for the smoke.
func accessibility_snapshot() -> Dictionary:
	var entries := {
		"title": _a11y_entry(_title_label, "heading"),
		"list": _a11y_entry(_list, "list"),
		"selection": _a11y_entry(_summary_title, "heading"),
		"settlement": _a11y_entry(_settlement_line, "label"),
		"membership": _a11y_entry(_membership_line, "label"),
		"members": _a11y_entry(_members_box, "group"),
		"district": _a11y_entry(_district_line, "status"),
		"jobs": _a11y_entry(_jobs_line, "status"),
		"needs": _a11y_entry(_needs_line, "status"),
		"build": _a11y_entry(_build_line, "status"),
		"zone_mix_title": _a11y_entry(_zone_mix_title, "heading"),
		"zone_mix_residential": _a11y_entry(_zone_mix_rows.get("residential", null), "status"),
		"zone_mix_commercial": _a11y_entry(_zone_mix_rows.get("commercial", null), "status"),
		"zone_mix_industrial": _a11y_entry(_zone_mix_rows.get("industrial", null), "status"),
		"zone_mix_park": _a11y_entry(_zone_mix_rows.get("park", null), "status"),
		"zone_mix_total": _a11y_entry(_zone_mix_total, "status"),
		"zone_mix_note": _a11y_entry(_zone_mix_note, "status"),
		"policy_heading": _a11y_entry(_policy_title, "heading"),
		"policy": _a11y_entry(_policy_line, "status"),
		"checksum": _a11y_entry(_checksum_line, "status"),
		"state": _a11y_entry(_state_label, "status"),
		"seed": _a11y_entry(_seed_edit, "text_field"),
		"apply_seed": _a11y_entry(_apply_button, "button"),
		"refresh": _a11y_entry(_refresh_button, "button"),
		"previous": _a11y_entry(_previous_button, "button"),
		"next": _a11y_entry(_next_button, "button"),
		"copy": _a11y_entry(_copy_button, "button"),
		"export": _a11y_entry(_export_button, "button"),
		"export_status": _a11y_entry(_export_status, "status"),
		"export_live": _a11y_entry(_live, "status"),
		"empty": _a11y_entry(_empty_label, "status"),
		"message": _a11y_entry(_message_label, "status"),
	}
	var unlabelled: Array[String] = []
	for key in entries.keys():
		if not _a11y_labelled(entries[key]):
			unlabelled.append(str(key))
	return {
		"locale": _i18n.locale(),
		"entries": entries,
		"rows": _row_texts(),
		"selected": _selected_id,
		"live": {
			"list": str((entries["list"] as Dictionary)["live"]),
			"selection": str((entries["selection"] as Dictionary)["live"]),
			"empty": str((entries["empty"] as Dictionary)["live"]),
			"message": str((entries["message"] as Dictionary)["live"]),
		},
		"counts": {
			"total": entries.size(),
			"labelled": entries.size() - unlabelled.size(),
			"unlabelled": unlabelled,
		},
	}


func _a11y_labelled(entry: Dictionary) -> bool:
	return not str(entry.get("name", "")).is_empty() and not str(
		entry.get("description", "")
	).is_empty()


## Whether every name/description stayed free of `WorldI18n`'s `!key!` fallback.
func _a11y_no_leak(a11y: Dictionary) -> bool:
	for key in (a11y["entries"] as Dictionary).keys():
		var entry: Dictionary = (a11y["entries"] as Dictionary)[key]
		for field in ["name", "description"]:
			if str(entry[field]).contains("!base.ui.") or str(entry[field]).begins_with("!"):
				return false
	return true


func _row_texts() -> Array:
	var rows: Array = []
	if _list == null:
		return rows
	for index in _list.item_count:
		rows.append(_list.get_item_text(index))
	return rows


## Localized numbers are already baked into each label; this only copies the
## current line into the semantic description and sets the live mode.
func _refresh_accessibility() -> void:
	if _title_label == null:
		return
	_title_label.accessibility_name = "District overview"
	_title_label.accessibility_description = (
		"Read-only settlements list, one 256 m district summary, and the "
		+ "smallest-id containing policy. Nothing is saved, loaded, or applied."
	)
	if _list != null:
		_list.accessibility_name = "Settlements"
		var selected_row := _selected_row_text()
		_list.accessibility_description = (
			"%s · %s settlements · Up/Down steps in id order" % [
				selected_row if not selected_row.is_empty() else "No row selected",
				_i18n.format_int(_settlements.size()),
			]
			if not _settlements.is_empty()
			else "No settlements in this session."
		)
		_list.accessibility_live = A11Y_LIVE_POLITE
	if _summary_title != null:
		_summary_title.accessibility_name = "Selected settlement"
		_summary_title.accessibility_description = _summary_title.text
		_summary_title.accessibility_live = A11Y_LIVE_POLITE
	if _settlement_line != null:
		_set_a11y_text(
			_settlement_line,
			"Settlement details and tax",
			"Settlement id, name, owner, centre, radius, and tax rate."
		)
	if _membership_line != null:
		_set_a11y_text(
			_membership_line,
			"Membership and tax",
			"Owner, member count, role counts, membership revision, and tax rate."
		)
	if _members_box != null:
		var member_text := _member_block_text()
		_set_a11y_text(
			_members_box,
			"Members",
			member_text if not member_text.is_empty() else "—"
		)
	if _district_line != null:
		_set_a11y_text(
			_district_line,
			"District population and housing",
			"Population, housing capacity, vacancies, and households within 256 m."
		)
	if _jobs_line != null:
		_set_a11y_text(
			_jobs_line, "District jobs", "Jobs, employed, and unemployed counts."
		)
	if _needs_line != null:
		_set_a11y_text(
			_needs_line,
			"District happiness and needs",
			"Happiness, food, water, rest, and average commute."
		)
	if _build_line != null:
		_set_a11y_text(
			_build_line,
			"District buildings",
			"Completed buildings, construction sites, and query radius."
		)
	if _zone_mix_title != null:
		_zone_mix_title.accessibility_name = _i18n.t(
			"base.ui.district.zone_mix.a11y.title"
		)
		_zone_mix_title.accessibility_description = _clip_text(
			_i18n.t("base.ui.district.zone_mix.title"), 240
		)
	var zone_state := zone_mix_state()
	var zone_available := bool(zone_state.get("ok", false))
	var zone_has_rows := zone_available and not bool(zone_state.get("empty", false))
	var zone_counts: Dictionary = zone_state.get("counts", {})
	var zone_percentages: Dictionary = zone_state.get("percentages", {})
	for key in ZoneMixPanel.ZONE_ORDER:
		var zone_label = _zone_mix_rows.get(key, null)
		if zone_label == null:
			continue
		var zone_name: String = _i18n.t("base.ui.world.zone_%s" % key)
		if zone_has_rows:
			zone_label.accessibility_name = _clip_text(_i18n.t(
				"base.ui.district.zone_mix.a11y.row", {
					"name": zone_name,
					"count": _i18n.format_int(int(zone_counts.get(key, 0))),
					"percent": _i18n.format_int(int(zone_percentages.get(key, 0))),
				}
			), 120)
		else:
			zone_label.accessibility_name = _clip_text(_i18n.t(
				"base.ui.district.zone_mix.a11y.row_unavailable",
				{"name": zone_name}
			), 120)
		zone_label.accessibility_description = _clip_text(
			_i18n.t("base.ui.district.zone_mix.a11y.title") + " · " + zone_label.text,
			240
		)
	if _zone_mix_total != null:
		if zone_has_rows:
			_zone_mix_total.accessibility_name = _clip_text(_i18n.t(
				"base.ui.district.zone_mix.a11y.total",
				{"count": _i18n.format_int(int(zone_state.get("total", 0)))}
			), 120)
		else:
			_zone_mix_total.accessibility_name = _clip_text(_i18n.t(
				"base.ui.district.zone_mix.a11y.total_unavailable"
			), 120)
		_zone_mix_total.accessibility_description = _clip_text(
			_i18n.t("base.ui.district.zone_mix.a11y.title") + " · " + _zone_mix_total.text,
			240
		)
	if _zone_mix_note != null:
		var note_name: String = _i18n.t(
			"base.ui.district.zone_mix.a11y.empty"
			if zone_available
			else "base.ui.district.zone_mix.a11y.unavailable"
		)
		_set_a11y_text(_zone_mix_note, note_name, note_name)
	if _policy_title != null:
		_policy_title.accessibility_name = "Containing policy"
		_policy_title.accessibility_description = (
			"The smallest-id policy whose circle contains the settlement centre."
		)
	if _policy_line != null:
		_set_a11y_text(
			_policy_line,
			"Containing policy, tax, and service funding",
			"Policy id, name, centre, radius, tax multiplier, service funding, "
			+ "and construction switch. No policy value is applied here."
		)
	if _checksum_line != null:
		_set_a11y_text(
			_checksum_line, "Bridge checksums", "Settlement, district, and policy checksums."
		)
	if _state_label != null:
		_set_a11y_text(
			_state_label,
			"Panel state",
			"Seed, settlement count, selection, containing policy, and panel digest."
		)
	if _seed_edit != null:
		_seed_edit.accessibility_name = "Seed"
		_seed_edit.accessibility_description = (
			"World seed for the next session. Apply seed starts a new read-only session."
		)
	if _apply_button != null:
		_apply_button.accessibility_name = "Apply seed (new session)"
		_apply_button.accessibility_description = (
			"Starts a new in-memory read-only session for the typed seed. "
			+ "Nothing is saved or loaded."
		)
	if _refresh_button != null:
		_refresh_button.accessibility_name = "Refresh"
		_refresh_button.accessibility_description = (
			"Re-reads the settlement list, district summary, and policy state. "
			+ "No data is changed."
		)
	if _previous_button != null:
		_previous_button.accessibility_name = "Previous settlement"
		_previous_button.accessibility_description = (
			"Selects the previous settlement in ascending id order, wrapping."
		)
	if _next_button != null:
		_next_button.accessibility_name = "Next settlement"
		_next_button.accessibility_description = (
			"Selects the next settlement in ascending id order, wrapping."
		)
	if _copy_button != null:
		var copy_text := _t("base.ui.district_panel.copy", "Copy")
		_copy_button.accessibility_name = _clip_export(copy_text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip_export(_t(
			"base.ui.district_panel.copy_desc",
			"Copy the full district overview as TSV."
		), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		var export_text := _t("base.ui.district_panel.export", "Export TSV")
		_export_button.accessibility_name = _clip_export(export_text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip_export(_t(
			"base.ui.district_panel.export_desc",
			"Save the full district overview as a TSV file."
		), A11Y_DESCRIPTION_LIMIT)
	if _export_status != null:
		var status_name := _clip_export(_t(
			"base.ui.district_panel.a11y.status", "Export status"
		), A11Y_NAME_LIMIT)
		_export_status.accessibility_name = status_name
		_export_status.accessibility_description = _clip_export(
			_status_text if not _status_text.is_empty() else status_name,
			A11Y_DESCRIPTION_LIMIT
		)
	if _live != null:
		var live_name := _clip_export(_t(
			"base.ui.district_panel.a11y.live", "District panel announcements"
		), A11Y_NAME_LIMIT)
		_live.accessibility_name = live_name
		_live.accessibility_live = A11Y_LIVE_POLITE
		_live.accessibility_description = _clip_export(
			_last_announcement if not _last_announcement.is_empty() else live_name,
			A11Y_DESCRIPTION_LIMIT
		)
	if _empty_label != null:
		_empty_label.accessibility_name = "Settlement list status"
		_empty_label.accessibility_description = _empty_label.text
		_empty_label.accessibility_live = A11Y_LIVE_POLITE
	if _message_label != null:
		_message_label.accessibility_name = "Panel status"
		_message_label.accessibility_description = _message_label.text
		_message_label.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _message_is_error else A11Y_LIVE_POLITE
		)


func _set_a11y_text(control: Control, name: String, fallback: String) -> void:
	control.accessibility_name = _clip_text(name, 120)
	var text := ""
	if control is Label:
		text = (control as Label).text.strip_edges()
	elif control is Button:
		text = (control as Button).text.strip_edges()
	control.accessibility_description = _clip_text(
		text if not text.is_empty() else fallback, 240
	)


func _clip_text(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped


## Row text for the currently selected id, or an empty string when absent.
func _selected_row_text() -> String:
	if _list == null:
		return ""
	for index in _list.item_count:
		if int(_list.get_item_metadata(index)) == _selected_id:
			return _list.get_item_text(index)
	return ""


# --- Gamepad navigation ----------------------------------------------------

## Apply one named gamepad action and return the resulting snapshot. Unknown
## actions are ignored and leave the last action unchanged. This is the
## synthetic entry point used by the headless smoke; live joypad events call the
## same dispatch through `_unhandled_input`.
## Keyboard routing for focused Copy/Export controls and Ctrl+C. Row/seed
## navigation stays on the existing native focus path; unknown keys fall through.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if ctrl and not shift and code == KEY_C:
		copy_district_panel()
		return true
	if has_action_focus():
		if not shift and not ctrl and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			return _activate_action()
		if not shift and not ctrl and code == KEY_LEFT:
			return _move_action_controls(-1)
		if not shift and not ctrl and code == KEY_RIGHT:
			return _move_action_controls(1)
	return false


## Pad routing for the focusable action pair. Rows/paging keep the existing
## deterministic gamepad model in `gamepad_action`.
func handle_pad(action: String) -> bool:
	if not has_action_focus():
		return false
	match action:
		"ui_left":
			return _move_action_controls(-1)
		"ui_right":
			return _move_action_controls(1)
		"ui_accept":
			return _activate_action()
		"ui_cancel":
			_release_action_focus()
			_gamepad_focus = "list"
			return true
	return false


func _text_entry_has_focus() -> bool:
	if not is_inside_tree() or get_viewport() == null:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	return owner is LineEdit or owner is TextEdit


func gamepad_action(action: String) -> Dictionary:
	_dispatch_gamepad(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"focus": _gamepad_focus,
		"selected": _selected_id,
		"settlements": _settlements.size(),
		"policy": _contained_policy_id(),
		"checksum": _panel_checksum(
			_selected_id, _district_checksum(), _contained_policy_id()
		),
	}


func _dispatch_gamepad(action: String) -> bool:
	if not GAMEPAD_ACTIONS.has(action):
		return false
	var handled := false
	if has_action_focus():
		match action:
			"ui_left":
				handled = _move_action_controls(-1)
			"ui_right":
				handled = _move_action_controls(1)
			"ui_accept":
				handled = _activate_action()
			"ui_cancel":
				handled = _gamepad_cancel()
	else:
		match action:
			"ui_up":
				handled = _gamepad_step(-1)
			"ui_down":
				handled = _gamepad_step(1)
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


## Up/Down own the row selection, matching the list's keyboard arrows and the
## Previous/Next buttons, which step the same ascending-id order with wrap.
func _gamepad_step(step: int) -> bool:
	if _settlements.is_empty():
		return false
	_release_action_focus()
	_gamepad_focus = "list"
	_step_selection(step)
	return true


## Left/Right move the logical focus onto the two read-only paging buttons,
## then onto the Copy/Export action pair when it is visible. From the list the
## first step keeps the original Previous (left) / Next (right) semantics.
func _gamepad_focus_move(direction: int) -> bool:
	var ring: Array[String] = ["previous", "next"]
	if _export_actions_available():
		ring.append("copy")
		ring.append("export")
	var effective := -direction if is_layout_rtl() else direction
	if not ring.has(_gamepad_focus):
		if effective < 0:
			_gamepad_focus = "previous"
		else:
			_gamepad_focus = "next"
	else:
		var index := ring.find(_gamepad_focus)
		_gamepad_focus = str(ring[posmod(index + effective, ring.size())])
	if _gamepad_focus == "copy" and _copy_button != null and _copy_button.visible 			and not _copy_button.disabled:
		_copy_button.grab_focus()
	elif _gamepad_focus == "export" and _export_button != null 			and _export_button.visible and not _export_button.disabled:
		_export_button.grab_focus()
	else:
		_release_action_focus()
	return true


## Accept presses the focused paging button or Copy/Export action, or re-reads
## the selected row when focus is on the list. Every branch is a read except
## the explicit copy/export action (still read-only over the bridge).
func _gamepad_accept() -> bool:
	match _gamepad_focus:
		"previous":
			if _settlements.is_empty():
				return false
			_on_previous_pressed()
			return true
		"next":
			if _settlements.is_empty():
				return false
			_on_next_pressed()
			return true
		"copy":
			copy_district_panel()
			return true
		"export":
			export_district_panel()
			return true
		"list":
			if _settlements.is_empty():
				return false
			_select_settlement(_selected_id)
			return true
	return false


## Cancel releases the gamepad focus; selection, bridge state, and the panel
## digest stay exactly as they were.
func _gamepad_cancel() -> bool:
	_release_action_focus()
	_gamepad_focus = "list"
	return true


## Process one live joypad event. Keys keep their native focus/list behavior;
## this only consumes pad buttons and the left stick.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and not _text_entry_has_focus():
			var code := key.keycode if key.keycode != 0 else key.physical_keycode
			if handle_key(code, key.shift_pressed, key.ctrl_pressed):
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


# --- UI --------------------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_background = ColorRect.new()
	_background.color = Design.bg()
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", Design.SPACE_L)
	margin.add_theme_constant_override("margin_top", Design.SPACE_L)
	margin.add_theme_constant_override("margin_right", Design.SPACE_L)
	margin.add_theme_constant_override("margin_bottom", Design.SPACE_L)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	_title_label = Label.new()
	_title_label.text = "District Overview"
	_title_label.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_title_label, "font_color", "text")
	root.add_child(_title_label)

	var subtitle := Label.new()
	subtitle.text = (
		"Developer-only read-only panel: one settlement per row, its 256 m "
		+ "district summary, and the smallest-id containing policy. Nothing here "
		+ "is saved, loaded, or applied to simulation."
	)
	Design.set_color_role(subtitle, "font_color", "text_muted")
	subtitle.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(subtitle)

	root.add_child(_build_toolbar())

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	_columns = columns
	_list_panel = _build_list_panel()
	_summary_panel = _build_summary_panel()
	columns.add_child(_list_panel)
	columns.add_child(_summary_panel)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)

	var hint := Label.new()
	hint.text = "Empty and unavailable states are displayed, never logged as errors."
	Design.set_color_role(hint, "font_color", "text_muted")
	hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	footer.add_child(hint)

	_message_label = Label.new()
	_message_label.text = "Ready."
	_message_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_message_label)

	_export_status = Label.new()
	_export_status.name = "DistrictPanelExportStatus"
	_export_status.text = ""
	_export_status.visible = false
	Design.set_color_role(_export_status, "font_color", "text")
	_export_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_export_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_export_status)

	_live = Label.new()
	_live.name = "DistrictPanelExportLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	root.add_child(_live)
	_refresh_export_labels()
	resized.connect(_on_panel_resized)
	_update_responsive_layout()


func _build_toolbar() -> Control:
	var panel := PanelContainer.new()
	Design.set_style_role(panel, "panel", func() -> StyleBox: return Design.panel_body_style())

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

	_apply_button = Button.new()
	_apply_button.text = "Apply seed (new session)"
	_apply_button.pressed.connect(_on_apply_seed_pressed)
	row.add_child(_apply_button)

	_refresh_button = Button.new()
	_refresh_button.text = "Refresh"
	_refresh_button.pressed.connect(_on_refresh_pressed)
	row.add_child(_refresh_button)

	_previous_button = Button.new()
	_previous_button.text = "Previous"
	_previous_button.pressed.connect(_on_previous_pressed)
	row.add_child(_previous_button)

	_next_button = Button.new()
	_next_button.text = "Next"
	_next_button.pressed.connect(_on_next_pressed)
	row.add_child(_next_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "DistrictPanelActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	row.add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "DistrictPanelCopy")
	_copy_button.visible = false
	_copy_button.disabled = true
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "DistrictPanelExport")
	_export_button.visible = false
	_export_button.disabled = true
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_state_label = Label.new()
	Design.set_color_role(_state_label, "font_color", "text")
	_state_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_state_label)
	_toolbar_row = row
	return panel


func _build_list_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(560.0, 0.0)
	Design.set_style_role(panel, "panel", func() -> StyleBox: return Design.panel_body_style())

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = "Settlements (ascending id)"
	heading.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	box.add_child(heading)

	var hint := Label.new()
	hint.text = (
		"Select a row, or focus the list and use Up/Down. Previous/Next step the "
		+ "bounds in id order."
	)
	Design.set_color_role(hint, "font_color", "text_muted")
	hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	_list = ItemList.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	Design.set_style_role(_list, "focus", func() -> StyleBox: return Design.focus_ring(Design.RADIUS_CARD))
	Design.set_style_role(_list, "hovered", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(_list, "selected", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
	Design.set_style_role(_list, "selected_focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
	Design.set_color_role(_list, "font_color", "text")
	Design.set_color_role(_list, "font_selected_color", "text")
	_list.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_list.item_selected.connect(_on_list_selected)
	box.add_child(_list)

	_empty_label = Label.new()
	_empty_label.text = "No settlements in this session."
	Design.set_color_role(_empty_label, "font_color", "text_muted")
	_empty_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_empty_label)
	return panel


func _build_summary_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Design.set_style_role(panel, "panel", func() -> StyleBox: return Design.panel_body_style())
	scroll.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	_summary_title = Label.new()
	_summary_title.text = "No settlement selected"
	_summary_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_summary_title, "font_color", "text")
	box.add_child(_summary_title)

	_settlement_line = _add_summary_label(box, "—", "text")
	_add_summary_heading(box, "Membership (read-only)")
	_membership_line = _add_summary_label(box, "—", "text")
	_members_box = VBoxContainer.new()
	_members_box.add_theme_constant_override("separation", 2)
	_members_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_members_box)
	_add_summary_heading(box, "District (256 m around the settlement centre)")
	_district_line = _add_summary_label(box, "—", "text")
	_jobs_line = _add_summary_label(box, "—", "text")
	_needs_line = _add_summary_label(box, "—", "text")
	_build_line = _add_summary_label(box, "—", "text")
	_zone_mix_title = _add_summary_heading(
		box, _i18n.t("base.ui.district.zone_mix.title")
	)
	_zone_mix_title.text = _i18n.t("base.ui.district.zone_mix.title")
	for key in ZoneMixPanel.ZONE_ORDER:
		var row_label := _add_summary_label(box, "—", "text_muted")
		_zone_mix_rows[key] = row_label
	_zone_mix_total = _add_summary_label(box, "—", "text_muted")
	_zone_mix_note = _add_summary_label(box, "", "text_muted")
	_zone_mix_note.visible = false

	_policy_title = _add_summary_heading(box, "Containing policy")
	_policy_line = _add_summary_label(box, "—", "text")
	_policy_title.text = "Containing policy"

	_add_summary_heading(box, "Bridge checksums")
	_checksum_line = _add_summary_label(box, "—", "text_muted")

	var note := Label.new()
	note.text = (
		"Containment is a squared-radius test over district_policies_state; the "
		+ "smallest containing id wins, matching DistrictPolicyStore::policy_at. "
		+ "No policy value is applied."
	)
	Design.set_color_role(note, "font_color", "text_muted")
	note.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(note)
	return scroll


func _add_summary_heading(box: VBoxContainer, text: String) -> Label:
	var label := Label.new()
	Design.section_label(label, text)
	Design.set_color_role(label, "font_color", "text_muted")
	box.add_child(label)
	return label


func _add_summary_label(box: VBoxContainer, text: String, role: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(label, "font_color", role)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(label)
	return label


## Below `NARROW_LAYOUT_WIDTH` (200% UI scale at 1080p is a 960 px logical
## viewport) the two-column body stacks vertically and the toolbar wraps, so
## the detail column and the header stay inside the viewport instead of being
## clipped at its right edge. 100/150% keep the original wide arrangement.
## Deferred from `resized` so the swap never runs inside an active layout pass.
func _on_panel_resized() -> void:
	_update_responsive_layout.call_deferred()


func _update_responsive_layout() -> void:
	if not is_inside_tree():
		return
	var narrow := size.x > 0.0 and size.x < NARROW_LAYOUT_WIDTH
	if narrow == _columns_stacked and narrow == _toolbar_wrapped:
		return
	_columns_stacked = narrow
	_toolbar_wrapped = narrow
	_columns = _swap_layout_box(
		_columns, VBoxContainer.new() if narrow else HBoxContainer.new()
	)
	_columns.add_theme_constant_override("separation", 16)
	_columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_toolbar_row = _swap_layout_box(
		_toolbar_row, HFlowContainer.new() if narrow else HBoxContainer.new()
	)
	_toolbar_row.add_theme_constant_override("separation", 8)


## Move every child of `old` into `replacement`, put `replacement` at the same
## tree position, and free `old`. Layout-only helper for the responsive switch.
func _swap_layout_box(old: Container, replacement: Container) -> Container:
	var parent := old.get_parent()
	var index := old.get_index()
	for child in old.get_children():
		(child as Node).reparent(replacement, false)
	parent.add_child(replacement)
	parent.move_child(replacement, index)
	old.queue_free()
	return replacement


## Narrow-layout state for the 200% layout smoke.
func columns_stacked() -> bool:
	return _columns_stacked


func list_panel() -> Control:
	return _list_panel


func summary_panel() -> Control:
	return _summary_panel


func _on_apply_seed_pressed() -> void:
	var raw := _seed_edit.text.strip_edges()
	if not raw.is_valid_int() or int(raw) < 0:
		_set_message("Seed must be a non-negative integer; session unchanged.", true)
		return
	_seed = int(raw)
	_reset_session(false)
	_set_message("New session for seed %s." % _i18n.format_int(_seed), false)


func _on_refresh_pressed() -> void:
	_refresh()


func _on_previous_pressed() -> void:
	_step_selection(-1)


func _on_next_pressed() -> void:
	_step_selection(1)


func _on_list_selected(index: int) -> void:
	if _syncing_list or index < 0 or index >= _list.item_count:
		return
	_select_settlement(int(_list.get_item_metadata(index)))


# --- Fixture ---------------------------------------------------------------

## Populate the in-memory bridge for display. This is developer fixture setup,
## not a panel action: the buttons and list never mutate the bridge.
func _load_fixture() -> bool:
	if _core == null:
		_show_unavailable("no_core", "the bridge is not loaded")
		return false
	for entry in FIXTURE_SETTLEMENTS:
		var result: Dictionary = _core.settlement_found(
			_seed,
			str(entry["name"]),
			str(entry["owner"]),
			int(entry["x"]),
			int(entry["z"]),
			int(entry["radius"])
		)
		if not bool(result.get("ok", false)):
			_set_message(
				"Fixture settlement failed: %s" % str(result.get("error_code", "error")),
				true
			)
			return false
		var created := _mutation_record(result)
		var id := int(created.get("id", 0))
		var revision := int(created.get("membership_revision", 0))
		if entry.has("claim"):
			var claim: Dictionary = _core.settlement_claim(
				id, int(entry["claim"]), revision
			)
			if not bool(claim.get("ok", false)):
				_set_message(
					"Fixture claim failed: %s" % str(claim.get("error_code", "error")),
					true
				)
				return false
			revision = int(_mutation_record(claim).get("membership_revision", revision))
		for invited in entry.get("members", []):
			var invite: Dictionary = _core.settlement_invite(
				id, int(invited[0]), str(invited[1]), revision
			)
			if not bool(invite.get("ok", false)):
				_set_message(
					"Fixture invite failed: %s" % str(invite.get("error_code", "error")),
					true
				)
				return false
			revision = int(_mutation_record(invite).get("membership_revision", revision))
	for entry in FIXTURE_POLICIES:
		var result: Dictionary = _core.district_policy_create(
			_seed,
			str(entry["name"]),
			float(entry["x"]),
			float(entry["z"]),
			float(entry["radius"]),
			float(entry["tax"]),
			float(entry["funding"]),
			true,
			PackedStringArray()
		)
		if not bool(result.get("ok", false)):
			_set_message(
				"Fixture policy failed: %s" % str(result.get("error_code", "error")),
				true
			)
			return false
	for entry in FIXTURE_ZONES:
		var packed := PackedInt32Array()
		for cell in entry["cells"]:
			packed.append(int(cell[0]))
			packed.append(int(cell[1]))
		var painted: Dictionary = _core.zone_paint(
			_seed, packed, str(entry["kind"])
		)
		if not bool(painted.get("ok", false)):
			_set_message(
				"Fixture zones failed: %s" % str(painted.get("error_code", "error")),
				true
			)
			return false
	if not _register_fixture_players():
		return false
	_refresh()
	_set_message(
		"Deterministic fixture loaded (2 settlements, 2 policies, 16 zone cells).",
		false
	)
	return true


func _mutation_record(result: Dictionary) -> Dictionary:
	var value = result.get("settlement", {})
	return value if value is Dictionary else {}


## Register the deterministic display names through the local bridge registry.
## Ids start at 1 and follow registration order, so fillers advance the counter
## to the ids the fixture claim/invites already use. Re-running is idempotent
## because registration reuses an existing name.
func _register_fixture_players() -> bool:
	for player_id in range(1, FIXTURE_PLAYER_MAX_ID + 1):
		var player_name := str(FIXTURE_PLAYER_NAMES.get(player_id, "Player %d" % player_id))
		var result: Dictionary = _core.players_register(player_name)
		if not bool(result.get("ok", false)):
			_set_message(
				"Fixture player failed: %s" % str(result.get("error_code", "error")),
				true
			)
			return false
		var player = result.get("player", {})
		if not (player is Dictionary) or _int_field(player.get("id", null)) != player_id:
			_set_message("Fixture player id drift at %d." % player_id, true)
			return false
	return true


# --- Headless smoke --------------------------------------------------------

func _run_empty() -> void:
	var status := "ok"
	if _core == null:
		status = "no_core"
	var state: Dictionary = _core.settlements() if _core != null else {}
	if status == "ok" and (not bool(state.get("ok", false)) or int(state.get("count", -1)) != 0):
		status = "empty_count"
	if status == "ok" and _settlements.size() != 0:
		status = "empty_list"
	if status == "ok" and _selected_id != 0:
		status = "empty_selection"
	if status == "ok" and _district_ok:
		status = "empty_district"
	_print_marker(status, 0, 0, 0, 0)
	get_tree().quit(0 if status == "ok" else 1)


func _zone_expect(
	out: Dictionary,
	condition: bool,
	reason: String,
	flag: String = ""
) -> bool:
	out["checks"] = int(out.get("checks", 0)) + 1
	if not condition:
		out["status"] = reason
		if not flag.is_empty():
			var flags: Dictionary = out["flags"]
			flags[flag] = 0
	return condition


## Read-only per-district zone mix contract: bridge bounds/read-only, mixed
## districts, zero kind, empty/unavailable fallbacks, largest-remainder sum,
## keyboard/pad selection switches, EN/DE, and bounded a11y. Leaves selection 1
## and locale EN for the existing markers that follow.
func _run_zone_mix_smoke(seed: int) -> Dictionary:
	var out := {
		"status": "ok",
		"checks": 0,
		"flags": {
			"rows": 4,
			"empty": 1,
			"rounding": 1,
			"sum": 1,
			"multi": 1,
			"select": 1,
			"pad": 1,
			"i18n": 1,
			"readonly": 1,
		},
	}
	if _core == null or _settlements.size() != 2:
		out["status"] = "fixture"
		return out

	var zones_before := str(_core.zone_state(seed).get("checksum", ""))
	var placements_before := str(_core.world_placement_checksum())
	var settlements_before := str(_core.settlements().get("checksum", ""))
	var policies_before := str(_core.district_policies_state(seed).get("checksum", ""))

	# 1. Bridge query: bounded validation, deterministic payload, read-only
	# zone checksum, and mixed 256 m district counts.
	var alpha_payload: Dictionary = _core.district_zone_mix(
		seed, 0.0, 0.0, DISTRICT_RADIUS_M
	)
	var alpha_again: Dictionary = _core.district_zone_mix(
		seed, 0.0, 0.0, DISTRICT_RADIUS_M
	)
	_zone_expect(out, bool(alpha_payload.get("ok", false)), "bridge_ok", "readonly")
	_zone_expect(out, str(alpha_payload) == str(alpha_again), "bridge_deterministic", "readonly")
	_zone_expect(
		out,
		str(alpha_payload.get("checksum", "")) == zones_before and zones_before != "",
		"bridge_checksum",
		"readonly"
	)
	_zone_expect(
		out,
		not bool((_core.district_zone_mix(seed, 0.0, 0.0, -1.0)).get("ok", true))
			and str((_core.district_zone_mix(seed, 0.0, 0.0, -1.0)).get("error_code", ""))
				== "invalid_radius",
		"bridge_invalid_radius",
		"readonly"
	)
	_zone_expect(
		out,
		str((_core.district_zone_mix(seed + 1, 0.0, 0.0, DISTRICT_RADIUS_M)).get("error_code", ""))
			== "seed_mismatch",
		"bridge_foreign_seed",
		"readonly"
	)
	var alpha_counts: Dictionary = alpha_payload.get("counts", {})
	_zone_expect(
		out,
		int(alpha_counts.get("residential", -1)) == 3
			and int(alpha_counts.get("commercial", -1)) == 2
			and int(alpha_counts.get("industrial", -1)) == 2
			and int(alpha_counts.get("park", -1)) == 2
			and int(alpha_counts.get("total", -1)) == 9,
		"bridge_alpha_counts",
		"rows"
	)
	var beta_payload: Dictionary = _core.district_zone_mix(
		seed, 1024.0, 0.0, DISTRICT_RADIUS_M
	)
	var beta_counts: Dictionary = beta_payload.get("counts", {})
	_zone_expect(
		out,
		bool(beta_payload.get("ok", false))
			and int(beta_counts.get("residential", -1)) == 2
			and int(beta_counts.get("commercial", -1)) == 3
			and int(beta_counts.get("industrial", -1)) == 0
			and int(beta_counts.get("park", -1)) == 2
			and int(beta_counts.get("total", -1)) == 7,
		"bridge_beta_counts",
		"multi"
	)

	# 2. Alpha district: all four rows, deterministic largest-remainder
	# percentages (34/22/22/22, not rounded 33/22/22/22 which sums to 99), total.
	_select_settlement(1)
	var alpha_state := zone_mix_state()
	_zone_expect(out, bool(alpha_state.get("ok", false)), "alpha_state_ok", "rows")
	_zone_expect(out, int(alpha_state.get("selected_id", 0)) == 1, "alpha_selected", "select")
	_zone_expect(
		out,
		zone_mix_title_text() == "Zone mix (256 m)",
		"alpha_title",
		"rows"
	)
	_zone_expect(
		out,
		zone_mix_row_text("residential").contains("Residential: 3 cells · 34%")
			and zone_mix_row_text("commercial").contains("Commercial: 2 cells · 22%")
			and zone_mix_row_text("industrial").contains("Industrial: 2 cells · 22%")
			and zone_mix_row_text("park").contains("Park: 2 cells · 22%"),
		"alpha_rows",
		"rows"
	)
	_zone_expect(
		out,
		zone_mix_total_text().contains("Total zoned cells: 9")
			and not zone_mix_empty_visible(),
		"alpha_total",
		"rows"
	)
	var alpha_percentages: Dictionary = alpha_state.get("percentages", {})
	_zone_expect(
		out,
		int(alpha_percentages.get("residential", -1)) == 34
			and int(alpha_percentages.get("commercial", -1)) == 22
			and int(alpha_percentages.get("industrial", -1)) == 22
			and int(alpha_percentages.get("park", -1)) == 22,
		"alpha_rounding",
		"rounding"
	)
	_zone_expect(
		out,
		int(alpha_state.get("percent_sum", 0)) == 100,
		"alpha_sum",
		"sum"
	)

	# 3. Beta district: selection switch swaps counts, zero industrial shows
	# 0 cells · 0%, percentages still sum to 100.
	_select_settlement(2)
	var beta_state := zone_mix_state()
	_zone_expect(
		out,
		bool(beta_state.get("ok", false))
			and int(beta_state.get("selected_id", 0)) == 2
			and int(beta_state.get("total", -1)) == 7,
		"beta_state",
		"multi"
	)
	_zone_expect(
		out,
		zone_mix_row_text("residential").contains("Residential: 2 cells · 29%")
			and zone_mix_row_text("commercial").contains("Commercial: 3 cells · 43%")
			and zone_mix_row_text("industrial").contains("Industrial: 0 cells · 0%")
			and zone_mix_row_text("park").contains("Park: 2 cells · 28%"),
		"beta_rows",
		"multi"
	)
	_zone_expect(
		out,
		int(beta_state.get("percent_sum", 0)) == 100
			and zone_mix_total_text().contains("Total zoned cells: 7"),
		"beta_sum",
		"sum"
	)

	# 4. Keyboard/button and pad selection switches keep the readout in sync.
	_select_settlement(1)
	_on_next_pressed()
	_zone_expect(
		out,
		_selected_id == 2
			and zone_mix_state().get("counts", {}).get("total", -1) == 7,
		"keyboard_next",
		"select"
	)
	_on_previous_pressed()
	_zone_expect(
		out,
		_selected_id == 1
			and zone_mix_state().get("counts", {}).get("total", -1) == 9,
		"keyboard_previous",
		"select"
	)
	var pad_result: Dictionary = gamepad_action("ui_down")
	_zone_expect(
		out,
		int(pad_result.get("selected", 0)) == 2
			and zone_mix_state().get("counts", {}).get("total", -1) == 7,
		"pad_down",
		"pad"
	)
	pad_result = gamepad_action("ui_up")
	_zone_expect(
		out,
		int(pad_result.get("selected", 0)) == 1
			and zone_mix_state().get("counts", {}).get("total", -1) == 9,
		"pad_up",
		"pad"
	)
	gamepad_action("ui_cancel")

	# 5. Empty and unavailable payloads: no fake percentages, explicit em-dash
	# and localized named state. Probe the panel renderer directly so the
	# fixture selection and bridge stores stay untouched.
	var empty_payload: Dictionary = _core.district_zone_mix(
		seed, 4096.0, 4096.0, DISTRICT_RADIUS_M
	)
	_zone_expect(
		out,
		bool(empty_payload.get("ok", false))
			and int(empty_payload.get("count", -1)) == 0
			and int(empty_payload.get("counts", {}).get("total", -1)) == 0,
		"bridge_empty",
		"empty"
	)
	var saved_payload := _zone_mix.duplicate(true)
	var saved_payload_ok := _zone_mix_ok
	_zone_mix = empty_payload
	_zone_mix_ok = true
	_render_zone_mix(true)
	var empty_state := zone_mix_state()
	_zone_expect(
		out,
		bool(empty_state.get("empty", false))
			and int(empty_state.get("total", -1)) == 0
			and int(empty_state.get("percent_sum", 0)) == 0,
		"empty_state",
		"empty"
	)
	var empty_rows_ok := true
	for key in ZoneMixPanel.ZONE_ORDER:
		var text := zone_mix_row_text(key)
		empty_rows_ok = empty_rows_ok and text.contains("—") and not text.contains("%")
	_zone_expect(out, empty_rows_ok, "empty_rows_dash", "empty")
	_zone_expect(
		out,
		zone_mix_total_text().contains("—")
			and not zone_mix_total_text().contains("0")
			and zone_mix_empty_visible()
			and zone_mix_note_text().contains("No zoned cells in this district"),
		"empty_total_note",
		"empty"
	)
	_zone_mix = {"ok": false, "error_code": "invalid_radius"}
	_zone_mix_ok = false
	_render_zone_mix(true)
	var unavailable_state := zone_mix_state()
	_zone_expect(
		out,
		not bool(unavailable_state.get("ok", true))
			and int(unavailable_state.get("total", -1)) == 0
			and zone_mix_row_text("park").contains("—")
			and zone_mix_total_text().contains("—")
			and zone_mix_empty_visible()
			and zone_mix_note_text().contains("Zone mix unavailable"),
		"unavailable_state",
		"empty"
	)
	_zone_mix = saved_payload
	_zone_mix_ok = saved_payload_ok
	_render_zone_mix(true)

	# 6. EN/DE localized labels, counts, percentages, empty/unavailable copy,
	# bounded a11y names/descriptions, and preserved polite live regions.
	var snapshot := accessibility_snapshot()
	var entries: Dictionary = snapshot.get("entries", {})
	for key in ["zone_mix_title", "zone_mix_residential", "zone_mix_commercial", "zone_mix_industrial", "zone_mix_park", "zone_mix_total", "zone_mix_note"]:
		var entry: Dictionary = entries.get(key, {})
		_zone_expect(
			out,
			not entry.is_empty()
				and _a11y_labelled(entry)
				and str(entry.get("name", "")).length() <= 120
				and str(entry.get("description", "")).length() <= 240,
			"a11y_" + key,
			"i18n"
		)
	_zone_expect(out, _a11y_no_leak(snapshot), "a11y_no_leak", "i18n")
	_zone_expect(
		out,
		str(entries.get("zone_mix_residential", {}).get("name", "")).contains("3 cells")
			and str(entries.get("zone_mix_residential", {}).get("name", "")).contains("34 percent"),
		"a11y_row_text",
		"i18n"
	)
	var live_snapshot: Dictionary = snapshot.get("live", {})
	_zone_expect(
		out,
		str(live_snapshot.get("list", "")) == "polite"
			and str(live_snapshot.get("selection", "")) == "polite"
			and str(live_snapshot.get("empty", "")) == "polite"
			and str(live_snapshot.get("message", "")) == "polite",
		"a11y_live",
		"i18n"
	)

	_i18n.set_locale("de")
	_render_selection()
	_zone_expect(
		out,
		zone_mix_title_text() == "Zonenmix (256 m)"
			and zone_mix_row_text("residential").contains("Wohngebiet: 3 Zellen · 34%")
			and zone_mix_total_text().contains("Zonenzellen gesamt: 9")
			and not zone_mix_row_text("residential").contains("!base.ui."),
		"de_active",
		"i18n"
	)
	var de_snapshot := accessibility_snapshot()
	_zone_expect(
		out,
		_a11y_no_leak(de_snapshot)
			and str((de_snapshot.get("entries", {}) as Dictionary).get(
				"zone_mix_residential", {}
			).get("name", "")).contains("3 Zellen")
			and str((de_snapshot.get("entries", {}) as Dictionary).get(
				"zone_mix_residential", {}
			).get("name", "")).contains("34 Prozent"),
		"de_a11y",
		"i18n"
	)
	_zone_mix = empty_payload
	_zone_mix_ok = true
	_render_zone_mix(true)
	_zone_expect(
		out,
		zone_mix_empty_visible()
			and zone_mix_note_text().contains("Keine Zonenzellen in diesem Stadtteil")
			and zone_mix_row_text("park").contains("—"),
		"de_empty",
		"i18n"
	)
	_zone_mix = {"ok": false, "error_code": "invalid_radius"}
	_zone_mix_ok = false
	_render_zone_mix(true)
	_zone_expect(
		out,
		zone_mix_note_text().contains("Zonenmix nicht verfügbar")
			and not zone_mix_note_text().contains("!base.ui."),
		"de_unavailable",
		"i18n"
	)
	_i18n.set_locale("en")
	_zone_mix = saved_payload
	_zone_mix_ok = saved_payload_ok
	_select_settlement(1)

	# 7. Read-only: no bridge store, checksum, or save-path state changed by the
	# fixture reads, selection switches, locale switches, or panel rendering.
	_zone_expect(
		out,
		str(_core.zone_state(seed).get("checksum", "")) == zones_before,
		"readonly_zones",
		"readonly"
	)
	_zone_expect(
		out,
		str(_core.world_placement_checksum()) == placements_before,
		"readonly_placements",
		"readonly"
	)
	_zone_expect(
		out,
		str(_core.settlements().get("checksum", "")) == settlements_before,
		"readonly_settlements",
		"readonly"
	)
	_zone_expect(
		out,
		str(_core.district_policies_state(seed).get("checksum", "")) == policies_before,
		"readonly_policies",
		"readonly"
	)
	return out


func _run_smoke() -> void:
	var seed := DEFAULT_SEED
	_seed = seed
	_reset_session(false)

	var status := "ok"
	var rejection_code := "none"
	var selected_id := 0
	var contained_id := 0
	var unavailable_code := "none"
	var fixture_ok := false
	var member_block_en := ""
	var member_block_de := ""
	var member_block_unowned := ""
	var fallback_block := ""

	# 1. Initial empty state: settlement layer closed, no list rows, no district
	# query, and the empty label visible. No store may be created by a read.
	if _core == null:
		status = "no_core"
	if status == "ok":
		var initial: Dictionary = _core.settlements()
		if not bool(initial.get("ok", true)):
			status = "initial_state"
		elif bool(initial.get("open", true)) or int(initial.get("count", -1)) != 0:
			status = "initial_open"
		elif _settlements.size() != 0 or _list.item_count != 0:
			status = "initial_list"
		elif _selected_id != 0 or _district_ok:
			status = "initial_selection"
		elif _empty_label == null or not _empty_label.visible:
			status = "initial_empty_label"
		elif not _empty_label.text.contains("No settlements"):
			status = "initial_empty_text"

	# 2. A rejected first settlement leaves no store behind. The panel shows the
	# bridge code in the footer instead of logging an error.
	if status == "ok":
		var rejected: Dictionary = _core.settlement_found(seed, "", "player", 0, 0, 64)
		rejection_code = str(rejected.get("error_code", "none"))
		if bool(rejected.get("ok", true)):
			status = "reject_accepted"
		elif int(rejected.get("count", 0)) != 0:
			status = "reject_count"
		elif bool((_core.settlements() as Dictionary).get("open", true)):
			status = "reject_opened"
		elif _settlements.size() != 0:
			status = "reject_list"

	# 3. Found two settlements and two overlapping policies through the bridge.
	if status == "ok":
		fixture_ok = _load_fixture()
		if not fixture_ok:
			status = "fixture"
	if status == "ok" and (_settlements.size() != 2 or _list.item_count != 2):
		status = "fixture_list"
	if status == "ok" and (_policies.size() != 2 or _policy_checksum == ""):
		status = "fixture_policies"
	if status == "ok":
		var first_row := _list.get_item_text(0)
		var second_row := _list.get_item_text(1)
		if not first_row.contains("Smoke Alpha") or not first_row.contains("player"):
			status = "fixture_row_first"
		elif not second_row.contains("Smoke Beta") or not second_row.contains("ai"):
			status = "fixture_row_second"
		elif not first_row.contains("#1") or not second_row.contains("#2"):
			status = "fixture_row_ids"
		elif not first_row.contains("tax 0%") or not second_row.contains("tax 0%"):
			status = "fixture_row_tax"
		elif int(_list.get_item_metadata(0)) != 1 or int(_list.get_item_metadata(1)) != 2:
			status = "fixture_metadata"
		elif _selected_id != 1:
			status = "fixture_default_selection"

	# 4. Settlement 1: the 256 m district is readable, empty of buildings, and
	# the smallest containing policy is id 1 (both fixture policies contain it).
	if status == "ok":
		_select_settlement(1)
		selected_id = _selected_id
		contained_id = _contained_policy_id()
		if selected_id != 1 or contained_id != 1:
			status = "select_first"
		elif not _district_ok:
			status = "select_first_district"
		elif absf(float(_district.get("radius_m", -1.0)) - DISTRICT_RADIUS_M) > 0.001:
			status = "select_first_radius"
		elif int(_district.get("population", -1)) != 0:
			status = "select_first_population"
		elif str(_district.get("checksum", "")).length() != 16:
			status = "select_first_district_checksum"
		elif not _settlement_line.text.contains("Smoke Alpha"):
			status = "select_first_title"
		elif not _membership_line.text.contains("Owner #7"):
			status = "select_first_membership"
		elif not _membership_line.text.contains("revision 4"):
			status = "select_first_membership_revision"
		elif _member_lines.size() != 5 or _members_box.get_child_count() != 5:
			status = "select_first_member_rows"
		elif _member_lines[0] != "Owner Mayor (#7) · owner":
			status = "select_first_member_owner"
		elif not _member_block_text().contains("Manager (#11) manager · build/manage/tax/members"):
			status = "select_first_member_manager"
		elif not _member_block_text().contains("Member (#12) member · no permissions"):
			status = "select_first_member_no_permissions"
		elif not _member_block_text().contains("Builder (#13) builder · build"):
			status = "select_first_member_builder"
		elif not _member_block_text().contains("Mayor (#7) owner · build/manage/tax/members"):
			status = "select_first_member_owner_row"
		elif _member_block_leaks():
			status = "select_first_member_en_key"
		elif not _settlement_line.text.contains("tax 0%"):
			status = "select_first_tax"
		elif not _membership_line.text.contains("tax 0%"):
			status = "select_first_membership_tax"
		elif not _district_line.text.contains("Population 0"):
			status = "select_first_row"
		elif not _policy_line.text.contains("#1") or not _policy_line.text.contains("Smoke Core"):
			status = "select_first_policy_row"
		else:
			member_block_en = _member_block_text()

	# 4b. The member block is keyed, not hardcoded English: the same selection
	# renders German labels and never leaks `!base.ui.*!` for either locale.
	if status == "ok":
		_i18n.set_locale("de")
		_render_selection()
		member_block_de = _member_block_text()
		if _member_block_leaks():
			status = "select_first_member_de_key"
		elif not member_block_de.contains("Eigentümer Mayor (#7)"):
			status = "select_first_member_de_owner"
		elif not member_block_de.contains("keine Berechtigungen"):
			status = "select_first_member_de_no_permissions"
		elif not member_block_de.contains("Manager (#11) manager · bauen/verwalten/Steuern/Mitglieder"):
			status = "select_first_member_de_tokens"
		_i18n.set_locale("en")
		_render_selection()

	# 4c. A member id the local registry does not know keeps the plain `#id`
	# row. The probe copies the selected record so the fixture store, membership
	# revision, and panel checksum stay untouched.
	if status == "ok":
		var probe := _find_settlement(1).duplicate(true)
		var probe_rows = probe.get("members", [])
		if not (probe_rows is Array):
			status = "fallback_member_payload"
		else:
			(probe_rows as Array).append({
				"player": 9001,
				"role": "member",
				"permissions": 0,
			})
			_render_members(probe)
			fallback_block = _member_block_text()
			if not fallback_block.contains("#9001 member · no permissions"):
				status = "fallback_member_row"
			elif _member_block_leaks():
				status = "fallback_member_key"
		_render_selection()

	# 5. Settlement 2 is 1,024 m away and outside both policy circles: the
	# summary still succeeds and containment reports no policy.
	if status == "ok":
		_select_settlement(2)
		selected_id = _selected_id
		contained_id = _contained_policy_id()
		if selected_id != 2 or contained_id != 0:
			status = "select_second"
		elif not _district_ok:
			status = "select_second_district"
		elif not _policy_line.text.contains("No containing policy"):
			status = "select_second_policy_row"
		elif not _summary_title.text.contains("Smoke Beta"):
			status = "select_second_title"
		elif _member_lines.size() != 1 or _members_box.get_child_count() != 1:
			status = "select_second_member_rows"
		elif _member_lines[0] != _i18n.t("base.ui.district.members.unowned"):
			status = "select_second_member_unowned"
		elif _member_block_leaks():
			status = "select_second_member_key"
		elif not _settlement_line.text.contains("tax 0%"):
			status = "select_second_tax"
		else:
			member_block_unowned = _member_block_text()

	# 6. Keyboard/button stepping wraps in id order.
	if status == "ok":
		_select_settlement(1)
		_on_next_pressed()
		if _selected_id != 2:
			status = "step_next"
		else:
			_on_next_pressed()
			if _selected_id != 1:
				status = "step_wrap"
			else:
				_on_previous_pressed()
				if _selected_id != 2:
					status = "step_previous"
		if status == "ok":
			_select_settlement(1)

	# 7. Unavailable state: a foreign seed is a seed_mismatch for both the
	# district and the policy registry. The panel must render it, not push_error
	# or abort, and the next refresh must recover.
	if status == "ok":
		_seed = seed + 1
		_refresh()
		if _district_ok:
			status = "unavailable_district_ok"
		elif _selected_id != 1 or _settlements.size() != 2:
			status = "unavailable_selection"
		elif not _policy_error.is_empty() and _policy_error != "seed_mismatch":
			status = "unavailable_policy_code"
		elif not _message_label.text.contains("Selected"):
			status = "unavailable_message"
		unavailable_code = _policy_error if not _policy_error.is_empty() else "none"
		_seed = seed
		_refresh()
		if status == "ok" and (not _district_ok or _contained_policy_id() != 1):
			status = "unavailable_recovery"

	# 8. Repeated reads are stable: the panel digest and the two bridge
	# checksums must not drift across refreshes.
	if status == "ok":
		_select_settlement(1)
		var first_digest := _panel_checksum(
			_selected_id, _district_checksum(), _contained_policy_id()
		)
		var first_settlements := _settlement_checksum
		var first_policies := _policy_checksum
		_refresh()
		var second_digest := _panel_checksum(
			_selected_id, _district_checksum(), _contained_policy_id()
		)
		if first_digest != second_digest:
			status = "digest_unstable"
		elif first_settlements != _settlement_checksum:
			status = "settlement_checksum_unstable"
		elif first_policies != _policy_checksum:
			status = "policy_checksum_unstable"

	# 8b. Per-district zone mix readout: bridge bounds, mixed districts,
	# rounding/sum, empty/unavailable fallback, selection/pad switches, EN/DE,
	# a11y and read-only checksums.
	var zone_result := _run_zone_mix_smoke(seed)
	var zone_flags: Dictionary = zone_result.get("flags", {})
	print("DISTRICT_ZONE_MIX status=%s checks=%d rows=%d empty=%d rounding=%d sum=%d multi=%d select=%d pad=%d i18n=%d readonly=%d" % [
		"ok" if str(zone_result.get("status", "")) == "ok" else "failed",
		int(zone_result.get("checks", 0)),
		int(zone_flags.get("rows", 0)),
		int(zone_flags.get("empty", 0)),
		int(zone_flags.get("rounding", 0)),
		int(zone_flags.get("sum", 0)),
		int(zone_flags.get("multi", 0)),
		int(zone_flags.get("select", 0)),
		int(zone_flags.get("pad", 0)),
		int(zone_flags.get("i18n", 0)),
		int(zone_flags.get("readonly", 0)),
	])
	if str(zone_result.get("status", "")) != "ok" and status == "ok":
		status = "zone_mix_" + str(zone_result.get("status", "failed"))

	# 9. Accessibility model: every entry is labelled, nothing leaks an i18n
	# fallback, and the live regions stay polite except an error message.
	var a11y_checks := 0
	var a11y_status := "ok"
	var a11y: Dictionary = accessibility_snapshot()
	a11y_checks += 1
	if int((a11y["counts"] as Dictionary)["unlabelled"].size()) != 0:
		a11y_status = "unlabelled"
	a11y_checks += 1
	if not _a11y_no_leak(a11y):
		a11y_status = "leak"
	var live: Dictionary = a11y["live"]
	for key in ["list", "selection", "empty"]:
		a11y_checks += 1
		if str(live[key]) != "polite":
			a11y_status = "live_" + str(key)
	a11y_checks += 1
	if str(live["message"]) != "polite":
		a11y_status = "live_message"
	_set_message("Read-only district.", true)
	a11y_checks += 1
	if str((accessibility_snapshot()["live"] as Dictionary)["message"]) != "assertive":
		a11y_status = "assertive_error"
	_set_message("Read-only district.", false)
	a11y_checks += 1
	if str((accessibility_snapshot()["live"] as Dictionary)["message"]) != "polite":
		a11y_status = "restore_polite"
	print("DISTRICT_PANEL_A11Y status=%s checks=%d" % [a11y_status, a11y_checks])
	if a11y_status != "ok" and status == "ok":
		status = "a11y_" + a11y_status

	# 10. Gamepad navigation is selection/paging only; no bridge mutation.
	var gamepad_checks := 0
	var gamepad_status := "ok"
	_select_settlement(1)
	var gamepad_settlements := _settlement_checksum
	var gamepad_district := _district_checksum()
	var gamepad_policy := _policy_checksum
	var pad: Dictionary = gamepad_action("ui_down")
	gamepad_checks += 1
	if int(pad["selected"]) != 2 or str(pad["focus"]) != "list":
		gamepad_status = "down"
	pad = gamepad_action("ui_down")
	gamepad_checks += 1
	if int(pad["selected"]) != 1:
		gamepad_status = "wrap_down"
	pad = gamepad_action("ui_up")
	gamepad_checks += 1
	if int(pad["selected"]) != 2:
		gamepad_status = "wrap_up"
	pad = gamepad_action("ui_left")
	gamepad_checks += 1
	if str(pad["focus"]) != "previous":
		gamepad_status = "left"
	pad = gamepad_action("ui_accept")
	gamepad_checks += 1
	if int(pad["selected"]) != 1:
		gamepad_status = "accept_previous"
	pad = gamepad_action("ui_right")
	gamepad_checks += 1
	if str(pad["focus"]) != "next":
		gamepad_status = "right"
	pad = gamepad_action("ui_accept")
	gamepad_checks += 1
	if int(pad["selected"]) != 2:
		gamepad_status = "accept_next"
	pad = gamepad_action("ui_cancel")
	gamepad_checks += 1
	if str(pad["focus"]) != "list" or int(pad["selected"]) != 2 or bool(pad["active"]):
		gamepad_status = "cancel"
	gamepad_checks += 1
	if (
		_settlement_checksum != gamepad_settlements
		or _district_checksum() != gamepad_district
		or _policy_checksum != gamepad_policy
	):
		gamepad_status = "checksum"
	print("DISTRICT_PANEL_GAMEPAD status=%s checks=%d" % [gamepad_status, gamepad_checks])
	if gamepad_status != "ok" and status == "ok":
		status = "gamepad_" + gamepad_status
	_select_settlement(1)

	selected_id = _selected_id
	contained_id = _contained_policy_id()
	var population := int(_district.get("population", 0)) if _district_ok else 0
	print("DISTRICT_PANEL_STATE seed=%d settlements=%d policies=%d selected=%d centre=(%s,%s) district=%s policy=%s reject=%s unavailable=%s" % [
		seed,
		_settlements.size(),
		_policies.size(),
		selected_id,
		_i18n.format_float(_settlement_center(_find_settlement(selected_id)).x, 0),
		_i18n.format_float(_settlement_center(_find_settlement(selected_id)).y, 0),
		_district_checksum(),
		contained_id,
		rejection_code,
		unavailable_code,
	])
	var alpha_tax := int(_find_settlement(1).get("tax_rate", 0))
	var beta_tax := int(_find_settlement(2).get("tax_rate", 0))
	var selected_tax := int(_find_settlement(selected_id).get("tax_rate", 0)) if selected_id != 0 else 0
	print("DISTRICT_TAX alpha=%d%% beta=%d%% selected=%d%%" % [
		alpha_tax,
		beta_tax,
		selected_tax,
	])
	print("DISTRICT_MEMBERS en=%s" % member_block_en)
	print("DISTRICT_MEMBERS de=%s" % member_block_de)
	print("DISTRICT_MEMBERS unowned=%s" % member_block_unowned)
	print("DISTRICT_NAMES fallback=%s" % fallback_block)
	_print_marker(status, _settlements.size(), selected_id, population, contained_id)
	get_tree().quit(0 if status == "ok" else 1)


func _print_marker(
	status: String,
	settlement_count: int,
	selected_id: int,
	population: int,
	policy_id: int
) -> void:
	var marker := "DISTRICT_PANEL status=%s settlements=%d selected=%s population=%d policy=%s checksum=%s" % [
		"ok" if status == "ok" else "failed",
		settlement_count,
		"none" if selected_id == 0 else _i18n.format_int(selected_id),
		population,
		"none" if policy_id == 0 else _i18n.format_int(policy_id),
		_panel_checksum(selected_id, _district_checksum(), policy_id),
	]
	if status != "ok":
		marker += " reason=" + status
	print(marker)
	if status != "ok":
		printerr("District panel smoke failed: " + status)
