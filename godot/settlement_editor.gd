extends Control

## Standalone developer editor for local settlement ownership and membership.
##
## This page is deliberately outside the world scene and the in-game dashboard:
## it owns one `TownsmithCore` instance and only calls the local data-only
## bridge mutations (`settlement_found`, `settlement_claim`, `settlement_rename`,
## `settlement_transfer`, `settlement_invite`, `settlement_set_role`,
## `settlement_remove_member`, `settlement_set_tax`, `settlement_release`) plus
## `settlements()` reads. No server, protocol, simulation, treasury, or save/load
## code is involved. See `docs/48 - Settlement Boundaries.md` §2.2.
##
## The record list is paged client-side (8 rows per page) so the D-033 1,000
## settlement cap stays usable. `PageUp`/`PageDown` move pages; number keys and
## mutations apply to the visible page only. Paging is display state: it never
## calls the bridge, persists anything, or changes the protocol.
##
## Screen-reader semantics: every control exposes an `accessibility_name` and
## `accessibility_description` from `base.ui.settlement_editor.*`. The list and
## detail are polite live regions, the message line is assertive on errors, and
## `accessibility_snapshot()` is the read-only smoke contract. Gamepad
## navigation walks the toolbar, rows, paging, and actions with
## up/down/left/right/accept/cancel; the release confirmation is a modal that
## traps focus until Cancel/Release. No new bridge command is involved.
##
## Run:
##   godot --path godot res://settlement_editor.tscn
##   godot --headless --path godot res://settlement_editor.tscn -- --smoke
##
## Headless smoke: starts empty, founds two deterministic settlements (one
## unowned, one claimed by player 1), invites a manager and a builder, renames,
## sets tax, transfers ownership twice, changes a role, removes a member, and
## rejects an already-owned claim, an unowned rename, a stale revision, the
## owner role, removing the owner, and player id 0. It then releases a separate
## owned record through the two-press confirmation and rejects a second
## release. Every mutation re-reads the record's `membership_revision` first and
## re-reads `settlements()` after success. Final
## markers:
##   SETTLEMENT_EDITOR status=ok actions=<n> checksum=<16 hex>
##   SETTLEMENT_EDITOR_A11Y status=ok checks=<n>
##   SETTLEMENT_EDITOR_PAD status=ok checks=<n>
##
## The a11y and gamepad checks use their own counters, so the pinned
## `SETTLEMENT_EDITOR` actions/checksum contract stays byte-identical.
##
## The page also uses the local bridge player registry (`players_register`,
## `players_list`) as a developer address book: the header shows the roster,
## `N` registers the next deterministic `Player <n>` name, and `P` cycles the
## pending invite/transfer target so an id never has to be typed by hand. In
## `--smoke` mode only, three names (`Mayor`, `Builder`, `Auditor`) are seeded
## so the smoke can exercise name-to-id selection deterministically.
##
## Strings resolve through the `base.ui.settlement_editor.*` keys in
## `world_i18n.gd`; the standalone page follows the same EN/DE rules as the
## in-game UI. Settlement names, player ids, roles, and bridge error codes stay
## verbatim. Display numbers go through `WorldI18n.format_int` so grouping and
## separators follow `docs/16 - Localization.md`. The new roster/target labels
## stay literal English in this developer-only page because `world_i18n.gd` is
## outside this slice; they are not missing-key leaks.
##
## Copy / Export TSV (`--smoke-export`) presents the FULL modeled settlement
## list in ascending id order, independent of the visible page or selection,
## with localized headers, `—` plus a localized Missing reason for absent
## fields, and standard TSV quoting for tabs, newlines, quotes, and
## backslashes. Export writes atomically to
## `user://exports/settlement_editor.tsv` (injectable path and row/byte bounds
## for tests) under 1,024-row / 1 MiB caps. The final marker is:
##   SETTLEMENT_EDITOR_EXPORT status=ok checks=<n> copy=1 export=1 full=1
##   escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const UiFocus = preload("res://ui_focus.gd")
const UiMotion = preload("res://ui_motion.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SUITE := "settlement_editor"
const DEFAULT_SEED := 2026
const DEFAULT_NAME := "Settlement"
const DEFAULT_OWNER_LABEL := "wilderness"
const DEFAULT_RADIUS_M := 256

# Client-side list paging. The ItemList fits eight rows in the current panel;
# the D-033 cap is 1,000 settlements, so paging keeps every record reachable
# without one giant list. This is display-only state, never bridge state.
const PAGE_SIZE := 8
const PAGING_FIXTURE_COUNT := 23

# Smoke-only seed names. They prove name-to-id selection without wall-clock or
# RNG input; normal runs start with an empty registry.
const SMOKE_PLAYER_NAMES := ["Mayor", "Builder", "Auditor"]
const PLAYER_REGISTRY_CAP := 256

# Copy / Export TSV. `EXPORT_DIR` is the shipped target; the smoke injects its
# own directory under the isolated user data dir. Values are read-only.
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "settlement_editor.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_COLUMN_COUNT := 15
const NOT_AVAILABLE := "—"

## Bounded a11y text for export controls/announcements; the visible status line
## keeps the longer cap.
const A11Y_EXPORT_LIMIT := 120
const A11Y_STATUS_LIMIT := 160

# Mirrors `core_city::settlement`: radius 16..2,000 m, tax 0..=100 percent.
const MIN_RADIUS_M := 16
const MAX_RADIUS_M := 2000
const MAX_TAX_RATE := 100
const MAX_PLAYER_ID := 999999999

# Deterministic, overlap-allowed defaults on a 1,024 m square ring. The smoke
# fixture uses the first two slots and never depends on wall-clock or RNG.
const DEFAULT_CENTERS := [
	Vector2i(0, 0),
	Vector2i(1024, 0),
	Vector2i(0, 1024),
	Vector2i(-1024, 0),
	Vector2i(0, -1024),
	Vector2i(1024, 1024),
	Vector2i(-1024, -1024),
	Vector2i(1024, -1024),
	Vector2i(-1024, 1024),
]

const ROLES := ["manager", "builder", "member"]

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). Selection and detail changes are polite; errors and
## rejections are assertive.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

## Deterministic gamepad focus order, top to bottom. The form fields stay
## keyboard/mouse targets: the pad walks the toolbar, rows, paging, actions, and
## the read-only export pair, and the release modal traps focus while it is open.
const FOCUS_GROUPS := ["toolbar", "rows", "paging", "actions", "export"]
const TOOLBAR_ORDER := ["found", "fixture", "refresh", "new_session"]
const ACTION_ORDER := [
	"claim",
	"rename",
	"transfer",
	"invite",
	"set_role",
	"remove_member",
	"set_tax",
	"release",
	"register_player",
	"cycle_target",
]
const MODAL_FOCUS_ORDER := ["cancel", "confirm"]
const MODAL_CANCEL := 0
const MODAL_CONFIRM := 1

## Read-only Copy / Export TSV pair in the `export` focus group.
const EXPORT_ACTION_ORDER := ["copy", "export"]

const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
]
const STICK_DEADZONE := 0.5

const OK_COLOR := Color(0.36, 0.86, 0.55)
const ERROR_COLOR := Color(0.96, 0.42, 0.38)
const MUTED_COLOR := Color(0.66, 0.71, 0.78)
const TEXT_COLOR := Color(0.88, 0.91, 0.95)

var smoke_mode := false

var _i18n
var _core = null
var _seed := DEFAULT_SEED
var _settlements: Array = []
var _checksum := ""
var _selected_id := 0
var _page := 0
var _page_count := 1
var _actions := 0
var _failures := 0

var _title_label: Label
var _subtitle_label: Label
var _columns: HBoxContainer
var _list_panel: Control
var _detail_panel: Control
var _form_panel: Control
var _state_label: Label
var _roster_label: Label
var _target_label: Label
var _message_label: Label
var _detail_title: Label
var _detail_label: Label
var _page_label: Label
var _list: ItemList
var _form_title: Label
var _help_label: Label
var _footer_label: Label

var _name_edit: LineEdit
var _x_spin: SpinBox
var _z_spin: SpinBox
var _radius_spin: SpinBox
var _player_spin: SpinBox
var _role_option: OptionButton
var _tax_spin: SpinBox

var _players: Array = []
var _target_player_id := 1
var _target_player_name := ""
# Set by the first release press; a second press on the same record confirms.
var _pending_release_id := 0

# Message severity drives the assertive/polite live region.
var _message_error := false

# Copy / Export TSV state. The pair is read-only presentation over the modeled
# settlement list; it never mutates a settlement, the store, or a save.
var _export_smoke_mode := false
var _export_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status_label: Label
var _export_buttons: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _clipboard_writer: Callable
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _status_text := ""
var _last_announcement := ""
var _injected_clipboard_text := ""
var _focus_export := 0
var _export_checks := 0
var _export_failures: Array[String] = []
var _export_flags: Dictionary = {}

# Read-only smoke counters. They never feed `_actions`, so the pinned
# `SETTLEMENT_EDITOR` marker stays byte-identical.
var _a11y_checks := 0
var _gamepad_checks := 0

# Gamepad focus model (logical, engine-focus independent).
var _toolbar_buttons: Dictionary = {}
var _action_buttons: Dictionary = {}
var _page_prev: Button
var _page_next: Button
var _device_label: Label
var _focus_ring: Panel
var _focus_group := "rows"
var _focus_toolbar := 0
var _focus_paging := 0
var _focus_action := 0
var _gamepad_active := false
var _last_action := ""
var _stick_held := false

# Release confirmation modal. It traps focus and never mutates until confirmed.
var _modal_open := false
var _modal_focus := MODAL_CANCEL
var _modal_dim: ColorRect
var _modal_title: Label
var _modal_body: Label
var _modal_error: Label
var _modal_cancel: Button
var _modal_confirm: Button


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	smoke_mode = args.has("--smoke") or args.has("--smoke-de")
	_export_smoke_mode = args.has("--smoke-export")
	_i18n = WorldI18n.new()
	if args.has("--smoke-de"):
		_i18n.set_locale("de")
	_build_ui()
	_reset_session(true)
	_refresh_accessibility()
	_sync_focus_ring()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	if _export_smoke_mode:
		_run_export_smoke()
	elif smoke_mode:
		_run_smoke()


## Active layout direction ("ltr"/"rtl") for editor mirroring (docs/16 §11c).
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Mirror/unmirror the standalone editor root for `direction`. Containers,
## rows, grids, the toolbar, and the release dialog inherit `layout_direction`
## and mirror as a unit. Numeric inputs and bridge data fields stay LTR so
## coordinates, ids, names, roles, radius, and tax values remain readable.
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, UiDirection.normalize(direction))
	_apply_numeric_direction()


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _on_locale_changed(_locale: String) -> void:
	_apply_direction()
	_refresh_accessibility()


func _apply_numeric_direction() -> void:
	for control in [
		_name_edit, _role_option, _x_spin, _z_spin, _radius_spin, _player_spin,
		_tax_spin,
	]:
		UiDirection.apply_ltr_value(control as Control)


# --- Bridge ----------------------------------------------------------------

func _reset_session(reset_seed: bool) -> void:
	_core = TownsmithCore.new()
	_settlements = []
	_checksum = ""
	_selected_id = 0
	_page = 0
	_page_count = 1
	_target_player_id = 1
	_target_player_name = ""
	_pending_release_id = 0
	if reset_seed:
		_seed = DEFAULT_SEED
	if smoke_mode:
		_seed_smoke_players()
	_refresh_players()
	_refresh()
	_set_message(_i18n.t("base.ui.settlement_editor.message.new_session", {
		"seed": _i18n.format_int(_seed),
	}), false)


# --- Player registry (local bridge address book) ---------------------------

## Seed deterministic names for the smoke only. Normal runs start empty and the
## developer registers names with `N` (or through another local bridge caller).
func _seed_smoke_players() -> void:
	if _core == null:
		return
	for player_name in SMOKE_PLAYER_NAMES:
		_core.players_register(player_name)


func _refresh_players() -> void:
	_players = []
	if _core != null:
		var result: Dictionary = _core.players_list()
		if bool(result.get("ok", false)):
			var records = result.get("players", [])
			_players = records if records is Array else []
	_sync_target_name()
	_refresh_roster_label()
	_refresh_target_label()
	_refresh_accessibility()


func _sync_target_name() -> void:
	_target_player_name = ""
	for player in _players:
		if int(player.get("id", 0)) == _target_player_id:
			_target_player_name = str(player.get("name", ""))
			return


func _roster_text() -> String:
	if _players.is_empty():
		return "Players: none"
	var parts := PackedStringArray()
	for player in _players:
		parts.append("#%s %s" % [
			_i18n.format_int(int(player.get("id", 0))),
			str(player.get("name", "")),
		])
	return "Players: " + ", ".join(parts)


func _target_text() -> String:
	if _target_player_name.is_empty():
		return "Target: #%s" % _i18n.format_int(_target_player_id)
	return "Target: #%s %s" % [
		_i18n.format_int(_target_player_id), _target_player_name
	]


func _refresh_roster_label() -> void:
	if _roster_label != null:
		_roster_label.text = _roster_text()


func _refresh_target_label() -> void:
	if _target_label != null:
		_target_label.text = _target_text()


func _player_count(core) -> int:
	if core == null:
		return 0
	var result: Dictionary = core.players_list()
	if bool(result.get("ok", false)):
		return int(result.get("count", 0))
	return 0


## Register a name through the local bridge. UI state only changes for the
## editor's own core; the cap probe reuses this helper on a throwaway core.
func _register_player_on(core, player_name: String) -> Dictionary:
	if core == null:
		return _no_core("register player")
	var result: Dictionary = core.players_register(player_name)
	if core == _core:
		_apply_bridge_result("register player", result)
		_refresh_players()
		if bool(result.get("ok", false)):
			var player = result.get("player", {})
			_set_message("Registered #%s %s." % [
				_i18n.format_int(int(player.get("id", 0))),
				str(player.get("name", "")),
			], false)
	return result


func _register_next_player_on(core) -> Dictionary:
	var next_name := "Player %d" % (_player_count(core) + 1)
	return _register_player_on(core, next_name)


## Cycle the pending invite/transfer target in ascending id order. With no
## registered players the previous id is kept and the failure is reported.
func _cycle_target() -> int:
	if _players.is_empty():
		_set_message("No players registered; keeping target #%s. Press N to register." % [
			_i18n.format_int(_target_player_id)
		], true)
		return _target_player_id
	var next_index := 0
	for index in range(_players.size()):
		if int(_players[index].get("id", 0)) == _target_player_id:
			next_index = (index + 1) % _players.size()
			break
	var player: Dictionary = _players[next_index]
	_target_player_id = int(player.get("id", _target_player_id))
	_target_player_name = str(player.get("name", ""))
	_refresh_target_label()
	_set_message("Target: #%s %s" % [
		_i18n.format_int(_target_player_id), _target_player_name
	], false)
	return _target_player_id


func _refresh() -> void:
	if _core == null:
		_settlements = []
		_checksum = ""
		_rebuild_list()
		return
	var result: Dictionary = _core.settlements()
	if not bool(result.get("ok", false)):
		_settlements = []
		_checksum = ""
		_rebuild_list()
		_apply_bridge_result(_i18n.t("base.ui.settlement_editor.action.list"), result)
		return
	var records = result.get("settlements", [])
	_settlements = records if records is Array else []
	_checksum = str(result.get("checksum", ""))
	if _find_record(_selected_id).is_empty():
		if _selected_id != 0 and _form_title != null:
			_form_title.text = _i18n.t("base.ui.settlement_editor.no_selection")
		_selected_id = 0
	_sync_page_to_selection()
	_rebuild_list()


## Re-read the layer and return one record. Never use a cached record for a
## mutation: `membership_revision` must come from the current store.
func _fresh_record(id: int) -> Dictionary:
	if _core == null:
		return {}
	var result: Dictionary = _core.settlements()
	if not bool(result.get("ok", false)):
		return {}
	var records = result.get("settlements", [])
	if records is Array:
		for record in records:
			if int(record.get("id", 0)) == id:
				return record
	return {}


func _revision_of(id: int) -> int:
	var record := _fresh_record(id)
	return int(record.get("membership_revision", -1))


func _found(name: String, x: int, z: int, radius: int) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.found"))
	var result: Dictionary = _core.settlement_found(
		_seed, name, DEFAULT_OWNER_LABEL, x, z, radius
	)
	_apply_bridge_result("%s %s" % [
		_i18n.t("base.ui.settlement_editor.action.found"), name
	], result)
	_refresh()
	return result


func _claim(id: int, player_id: int) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.claim"))
	var revision := _revision_of(id)
	if revision < 0:
		return _missing(_i18n.t("base.ui.settlement_editor.action.claim"), id)
	var result: Dictionary = _core.settlement_claim(id, player_id, revision)
	return _finish_mutation("%s #%s" % [
		_i18n.t("base.ui.settlement_editor.action.claim"), _i18n.format_int(id)
	], result)


func _rename(id: int, name: String) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.rename"))
	var revision := _revision_of(id)
	if revision < 0:
		return _missing(_i18n.t("base.ui.settlement_editor.action.rename"), id)
	var result: Dictionary = _core.settlement_rename(id, name, revision)
	return _finish_mutation("%s #%s" % [
		_i18n.t("base.ui.settlement_editor.action.rename"), _i18n.format_int(id)
	], result)


func _transfer(id: int, player_id: int) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.transfer"))
	var revision := _revision_of(id)
	if revision < 0:
		return _missing(_i18n.t("base.ui.settlement_editor.action.transfer"), id)
	var result: Dictionary = _core.settlement_transfer(id, player_id, revision)
	return _finish_mutation("%s #%s" % [
		_i18n.t("base.ui.settlement_editor.action.transfer"), _i18n.format_int(id)
	], result)


## Admin override: clear owner and every member without an actor. The first
## press arms the selected record; the caller must press again to confirm, so a
## single key press can never release a settlement.
func _release(id: int, confirmed: bool) -> Dictionary:
	if _core == null:
		return _no_core("release")
	if not confirmed:
		var record := _fresh_record(id)
		if record.is_empty():
			_pending_release_id = 0
			return _missing("release", id)
		if not bool(record.get("owned", false)):
			_pending_release_id = 0
			_set_message("Release #%s: settlement is already unowned." % [
				_i18n.format_int(id)
			], true)
			return {
				"ok": false,
				"error_code": "settlement.unowned",
				"error": "settlement is unowned",
			}
		_pending_release_id = id
		_set_message(
			"Release #%s clears owner and members. Press Shift+X again to confirm."
				% _i18n.format_int(id),
			false
		)
		return {
			"ok": false,
			"error_code": "confirm_required",
			"error": "release confirmation required",
		}
	var revision := _revision_of(id)
	if revision < 0:
		_pending_release_id = 0
		return _missing("release", id)
	_pending_release_id = 0
	var result: Dictionary = _core.settlement_release(id, revision)
	return _finish_mutation("release #%s" % _i18n.format_int(id), result)


func _invite(id: int, player_id: int, role: String) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.invite"))
	var revision := _revision_of(id)
	if revision < 0:
		return _missing(_i18n.t("base.ui.settlement_editor.action.invite"), id)
	var result: Dictionary = _core.settlement_invite(id, player_id, role, revision)
	return _finish_mutation("%s #%s" % [
		_i18n.t("base.ui.settlement_editor.action.invite"), _i18n.format_int(id)
	], result)


func _set_role(id: int, player_id: int, role: String) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.set_role"))
	var revision := _revision_of(id)
	if revision < 0:
		return _missing(_i18n.t("base.ui.settlement_editor.action.set_role"), id)
	var result: Dictionary = _core.settlement_set_role(id, player_id, role, revision)
	return _finish_mutation("%s #%s" % [
		_i18n.t("base.ui.settlement_editor.action.set_role"), _i18n.format_int(id)
	], result)


func _remove_member(id: int, player_id: int) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.remove_member"))
	var revision := _revision_of(id)
	if revision < 0:
		return _missing(_i18n.t("base.ui.settlement_editor.action.remove_member"), id)
	var result: Dictionary = _core.settlement_remove_member(id, player_id, revision)
	return _finish_mutation("%s #%s" % [
		_i18n.t("base.ui.settlement_editor.action.remove_member"), _i18n.format_int(id)
	], result)


func _set_tax(id: int, rate: int) -> Dictionary:
	if _core == null:
		return _no_core(_i18n.t("base.ui.settlement_editor.action.set_tax"))
	var result: Dictionary = _core.settlement_set_tax(id, rate)
	return _finish_mutation("%s #%s" % [
		_i18n.t("base.ui.settlement_editor.action.set_tax"), _i18n.format_int(id)
	], result)


func _finish_mutation(context: String, result: Dictionary) -> Dictionary:
	_pending_release_id = 0
	_apply_bridge_result(context, result)
	if bool(result.get("ok", false)):
		_refresh()
	return result


func _no_core(context: String) -> Dictionary:
	_set_message(_i18n.t("base.ui.settlement_editor.message.no_core", {
		"context": context,
	}), true)
	return {"ok": false, "error_code": "no_core", "error": "bridge not loaded"}


func _missing(context: String, id: int) -> Dictionary:
	_set_message(_i18n.t("base.ui.settlement_editor.message.missing", {
		"context": context,
		"id": _i18n.format_int(id),
	}), true)
	return {"ok": false, "error_code": "settlement.unknown", "error": "unknown settlement"}


func _apply_bridge_result(context: String, result: Dictionary) -> bool:
	if bool(result.get("ok", false)):
		_set_message(_i18n.t("base.ui.settlement_editor.message.ok", {
			"context": context,
		}), false)
		return true
	var code := str(result.get("error_code", "error"))
	var message := str(result.get("error", ""))
	_set_message(_i18n.t("base.ui.settlement_editor.message.failed", {
		"context": context,
		"code": code,
		"message": message,
	}), true)
	return false


# --- Editor state ----------------------------------------------------------

func _index_of(id: int) -> int:
	for index in range(_settlements.size()):
		if int(_settlements[index].get("id", 0)) == id:
			return index
	return -1


func _find_record(id: int) -> Dictionary:
	var index := _index_of(id)
	if index < 0:
		return {}
	return _settlements[index]


# --- Paging ----------------------------------------------------------------

func _page_total() -> int:
	return maxi(1, ceili(float(_settlements.size()) / float(PAGE_SIZE)))


func _clamp_page() -> void:
	_page_count = _page_total()
	_page = clampi(_page, 0, _page_count - 1)


func _page_records() -> Array:
	if _settlements.is_empty():
		return []
	var start := _page * PAGE_SIZE
	return _settlements.slice(start, mini(start + PAGE_SIZE, _settlements.size()))


func _first_id_at(page: int) -> int:
	var index := page * PAGE_SIZE
	if index < 0 or index >= _settlements.size():
		return 0
	return int(_settlements[index].get("id", 0))


func _first_id_on_page() -> int:
	return _first_id_at(_page)


## Point `_page` at the selected record when it exists. Used after a re-read so
## a mutation or refresh never silently hides the selected row on another page.
func _sync_page_to_selection() -> void:
	var index := _index_of(_selected_id)
	if index >= 0:
		_page = int(index / float(PAGE_SIZE))
	_clamp_page()


## Move one page and keep a valid selection. When the old selection is not on
## the new page, the first visible row becomes selected. Returns false at the
## first/last page boundary so callers can detect the clamp.
func _page_by(delta: int) -> bool:
	_clamp_page()
	var next_page := clampi(_page + delta, 0, _page_count - 1)
	if next_page == _page:
		return false
	var index := _index_of(_selected_id)
	if index < 0 or int(index / float(PAGE_SIZE)) != next_page:
		var first_id := _first_id_at(next_page)
		if first_id != 0:
			# `_select` points `_page` at the record and rebuilds the list when
			# the page actually changes.
			_select(first_id)
			return true
	_page = next_page
	_rebuild_list()
	return true


## Ids currently rendered in the ItemList, i.e. the visible page only.
func _visible_ids() -> Array:
	var ids: Array = []
	if _list == null:
		return ids
	for index in range(_list.item_count):
		ids.append(int(_list.get_item_metadata(index)))
	return ids


func _members_text(record: Dictionary) -> String:
	var members = record.get("members", [])
	if not (members is Array) or (members as Array).is_empty():
		return _i18n.t("base.ui.settlement_editor.members.none")
	var parts := PackedStringArray()
	for member in members:
		parts.append(
			"%s:%s" % [
				_i18n.format_int(int(member.get("player", 0))),
				str(member.get("role", "")),
			]
		)
	return ", ".join(parts)


func _owner_text(record: Dictionary) -> String:
	var owner_id = record.get("owner_id", null)
	if not bool(record.get("owned", false)) or owner_id == null:
		return _i18n.t("base.ui.settlement_editor.owner.unowned")
	return _i18n.format_int(int(owner_id))


## Locale-independent smoke marker. `_owner_text` is display text; the marker
## contract stays `unowned`/raw id in both EN and DE runs.
func _owner_marker(record: Dictionary) -> String:
	var owner_id = record.get("owner_id", null)
	if not bool(record.get("owned", false)) or owner_id == null:
		return "unowned"
	return str(int(owner_id))


func _row_text(record: Dictionary) -> String:
	return _i18n.t("base.ui.settlement_editor.row", {
		"id": _i18n.format_int(int(record.get("id", 0))),
		"name": str(record.get("name", "")),
		"owner": _owner_text(record),
		"revision": _i18n.format_int(int(record.get("membership_revision", 0))),
		"tax": _i18n.format_int(int(record.get("tax_rate", 0))),
		"members": _members_text(record),
	})


func _rebuild_list() -> void:
	if _list == null:
		return
	_clamp_page()
	_list.clear()
	for record in _page_records():
		var id := int(record.get("id", 0))
		_list.add_item(_row_text(record))
		_list.set_item_metadata(_list.item_count - 1, id)
		if id == _selected_id:
			_list.select(_list.item_count - 1)
	_refresh_page_label()
	_refresh_state_label()
	_refresh_detail()
	_refresh_accessibility()


func _refresh_page_label() -> void:
	if _page_label == null:
		return
	_page_label.visible = _page_count > 1
	if _page_prev != null:
		_page_prev.visible = _page_count > 1
		_page_prev.disabled = _page <= 0
	if _page_next != null:
		_page_next.visible = _page_count > 1
		_page_next.disabled = _page >= _page_count - 1
	if _page_count <= 1:
		_page_label.text = ""
		return
	_page_label.text = "Page %d/%d · %s settlements · PageUp/PageDown" % [
		_page + 1, _page_count, _i18n.format_int(_settlements.size())
	]


func _refresh_state_label() -> void:
	if _state_label == null:
		return
	_state_label.text = _i18n.t("base.ui.settlement_editor.state", {
		"seed": _i18n.format_int(_seed),
		"count": _i18n.format_int(_settlements.size()),
		"checksum": _checksum if not _checksum.is_empty() else "—",
	})


func _refresh_detail() -> void:
	if _detail_label == null:
		return
	var record := _find_record(_selected_id)
	if record.is_empty():
		_detail_label.text = _i18n.t("base.ui.settlement_editor.detail_empty")
		return
	var center = record.get("center", [])
	var center_text := "?"
	if center is PackedInt32Array and center.size() >= 2:
		center_text = "(%s, %s)" % [
			_i18n.format_int(int(center[0])), _i18n.format_int(int(center[1]))
		]
	elif center is Array and center.size() >= 2:
		center_text = "(%s, %s)" % [
			_i18n.format_int(int(center[0])), _i18n.format_int(int(center[1]))
		]
	_detail_label.text = "\n".join([
		str(record.get("name", "")),
		_i18n.t("base.ui.settlement_editor.detail.identity", {
			"id": _i18n.format_int(int(record.get("id", 0))),
			"owned": _i18n.t(
				"base.ui.settlement_editor.owned.yes"
				if bool(record.get("owned", false))
				else "base.ui.settlement_editor.owned.no"
			),
			"owner": _owner_text(record),
			"label": str(record.get("owner", "")),
		}),
		_i18n.t("base.ui.settlement_editor.detail.center", {
			"center": center_text,
			"radius": _i18n.format_int(int(record.get("radius_m", 0))),
			"tax": _i18n.format_int(int(record.get("tax_rate", 0))),
		}),
		_i18n.t("base.ui.settlement_editor.detail.revision", {
			"revision": _i18n.format_int(int(record.get("membership_revision", 0))),
			"checksum": str(record.get("membership_checksum", "—")),
		}),
		_i18n.t("base.ui.settlement_editor.detail.members", {
			"members": _members_text(record),
		}),
	])


func _set_message(text: String, is_error: bool) -> void:
	_message_error = is_error
	if _message_label == null:
		return
	_message_label.text = text
	_message_label.add_theme_color_override("font_color", ERROR_COLOR if is_error else OK_COLOR)
	_refresh_accessibility()


func _select(id: int) -> void:
	_pending_release_id = 0
	var record_index := _index_of(id)
	if record_index < 0:
		_selected_id = 0
		_form_title.text = _i18n.t("base.ui.settlement_editor.no_selection")
		_rebuild_list()
		return
	_selected_id = id
	var page_before := _page
	_page = int(record_index / float(PAGE_SIZE))
	_clamp_page()
	var record: Dictionary = _settlements[record_index]
	_name_edit.text = str(record.get("name", ""))
	_tax_spin.set_value_no_signal(float(record.get("tax_rate", 0)))
	_form_title.text = _i18n.t("base.ui.settlement_editor.form.selected", {
		"id": _i18n.format_int(id),
	})
	if _page != page_before:
		# Selection moved off the visible page; render the new page with the
		# selected row highlighted.
		_rebuild_list()
		return
	for index in range(_list.item_count):
		if int(_list.get_item_metadata(index)) == id:
			_list.select(index)
			break
	_refresh_detail()
	_refresh_accessibility()


func _select_number(index: int) -> void:
	var records := _page_records()
	if index < 0 or index >= records.size():
		return
	_select(int(records[index].get("id", 0)))


func _selected_or_message(context: String) -> int:
	if _selected_id == 0:
		_set_message(_i18n.t("base.ui.settlement_editor.message.no_selection", {
			"context": context,
		}), true)
	return _selected_id


# --- Actions ---------------------------------------------------------------

func _on_found_pressed() -> void:
	var name := _name_edit.text.strip_edges()
	if name.is_empty():
		name = "%s %s" % [DEFAULT_NAME, _i18n.format_int(_settlements.size() + 1)]
	_found(name, int(_x_spin.value), int(_z_spin.value), int(_radius_spin.value))


func _on_fixture_pressed() -> void:
	# Two settlements: #1 stays unowned, #2 is claimed by player 1. This is the
	# same fixture the smoke uses, so a human can replay the script by hand.
	_reset_session(true)
	_found("Smoke Commons", 0, 0, 256)
	_found("Smoke Keep", 1024, 0, 256)
	var second := _find_record(2)
	if not second.is_empty():
		_select(2)


func _on_claim_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.action.claim"))
	if id != 0:
		_claim(id, int(_player_spin.value))


func _on_rename_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.action.rename"))
	if id != 0:
		_rename(id, _name_edit.text.strip_edges())


func _on_transfer_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.action.transfer"))
	if id != 0:
		_transfer(id, _target_player_id)


func _on_invite_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.action.invite"))
	if id != 0:
		_invite(id, _target_player_id, _selected_role())


func _on_set_role_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.action.set_role"))
	if id != 0:
		_set_role(id, int(_player_spin.value), _selected_role())


func _on_remove_member_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.action.remove_member"))
	if id != 0:
		_remove_member(id, int(_player_spin.value))


## Opens the release confirmation modal. The modal is the two-press contract's
## UI: nothing is released until Release is confirmed.
func _on_release_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.button.release"))
	if id != 0:
		_open_release_modal()


func _on_set_tax_pressed() -> void:
	var id := _selected_or_message(_i18n.t("base.ui.settlement_editor.action.set_tax"))
	if id != 0:
		_set_tax(id, int(_tax_spin.value))


func _on_refresh_pressed() -> void:
	_refresh()
	_set_message(_i18n.t("base.ui.settlement_editor.message.refreshed"), false)


func _on_new_session_pressed() -> void:
	_reset_session(true)


func _on_register_player_pressed() -> void:
	_register_next_player_on(_core)


func _on_cycle_target_pressed() -> void:
	_cycle_target()


func _on_list_selected(index: int) -> void:
	_clear_gamepad_modality()
	_select_visible_index(index)


## Select one visible row without changing the input modality. Gamepad row
## movement and accept call this directly so the pad focus stays active.
func _select_visible_index(index: int) -> void:
	if _list == null or index < 0 or index >= _list.item_count:
		return
	_focus_group = "rows"
	_select(int(_list.get_item_metadata(index)))


func _selected_role() -> String:
	var index := _role_option.selected
	if index < 0 or index >= ROLES.size():
		return "member"
	return ROLES[index]


func _default_center(index: int) -> Vector2i:
	return DEFAULT_CENTERS[index % DEFAULT_CENTERS.size()]


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	_clear_gamepad_modality()
	if _modal_open:
		# Focus trap: the modal owns every key until it closes.
		_handle_modal_key(key)
		get_viewport().set_input_as_handled()
		return
	if UiFocus.has_text_input_focus(self):
		return
	match key.keycode:
		KEY_UP:
			_dispatch_action("ui_up", false)
			get_viewport().set_input_as_handled()
			return
		KEY_DOWN:
			_dispatch_action("ui_down", false)
			get_viewport().set_input_as_handled()
			return
		KEY_LEFT:
			_dispatch_action("ui_left", false)
			get_viewport().set_input_as_handled()
			return
		KEY_RIGHT:
			_dispatch_action("ui_right", false)
			get_viewport().set_input_as_handled()
			return
		KEY_ENTER, KEY_KP_ENTER:
			_dispatch_action("ui_accept", false)
			get_viewport().set_input_as_handled()
			return
		KEY_SPACE, KEY_A:
			# Space/A only accept inside the read-only export pair; every other
			# group keeps its existing key behavior.
			if _focus_group == "export":
				_dispatch_action("ui_accept", false)
				get_viewport().set_input_as_handled()
				return
		KEY_ESCAPE:
			_dispatch_action("ui_cancel", false)
			get_viewport().set_input_as_handled()
			return
	var handled := true
	match key.keycode:
		KEY_PAGEUP:
			_page_by(-1)
		KEY_PAGEDOWN:
			_page_by(1)
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
			_select_number(key.keycode - KEY_1)
		KEY_F:
			_on_found_pressed()
		KEY_C:
			_on_claim_pressed()
		KEY_R:
			_on_rename_pressed()
		KEY_T:
			_on_transfer_pressed()
		KEY_I:
			_on_invite_pressed()
		KEY_P:
			if key.shift_pressed:
				_on_set_role_pressed()
			else:
				_on_cycle_target_pressed()
		KEY_X:
			if key.shift_pressed:
				_on_release_pressed()
			else:
				_on_remove_member_pressed()
		KEY_M:
			_on_set_tax_pressed()
		KEY_N:
			if key.shift_pressed:
				_on_new_session_pressed()
			else:
				_on_register_player_pressed()
		_: handled = false
	if handled:
		get_viewport().set_input_as_handled()


# --- Release confirmation modal --------------------------------------------

func _open_release_modal() -> bool:
	if _selected_id == 0:
		return false
	_modal_open = true
	_modal_focus = MODAL_CANCEL
	_pending_release_id = 0
	_modal_title.text = _i18n.t("base.ui.settlement_editor.release.title", {
		"id": _i18n.format_int(_selected_id),
	})
	_modal_body.text = _i18n.t("base.ui.settlement_editor.release.body")
	_modal_error.text = ""
	_modal_dim.visible = true
	_refresh_accessibility()
	_sync_focus_ring()
	return true


func _close_release_modal() -> void:
	_modal_open = false
	_modal_focus = MODAL_CANCEL
	_pending_release_id = 0
	if _modal_dim != null:
		_modal_dim.visible = false
	_refresh_accessibility()
	_sync_focus_ring()


## Confirm re-reads the revision through `_release(id, true)`. A rejection keeps
## the modal open and fills the assertive error line; a success closes it.
func _confirm_release_modal() -> Dictionary:
	var id := _selected_id
	if id == 0:
		_close_release_modal()
		return {}
	var result := _release(id, true)
	if bool(result.get("ok", false)):
		_close_release_modal()
	else:
		_modal_error.text = _i18n.t("base.ui.settlement_editor.release.failed", {
			"code": str(result.get("error_code", "error")),
			"message": str(result.get("error", "")),
		})
		_refresh_accessibility()
		_sync_focus_ring()
	return result


func _cycle_modal_focus(direction: int) -> void:
	var index := MODAL_FOCUS_ORDER.find(_modal_focus_name())
	if index < 0:
		index = MODAL_CANCEL
	index = posmod(index + direction, MODAL_FOCUS_ORDER.size())
	_modal_focus = MODAL_CANCEL if str(MODAL_FOCUS_ORDER[index]) == "cancel" else MODAL_CONFIRM
	_sync_focus_ring()
	_refresh_accessibility()


func _modal_focus_name() -> String:
	return "cancel" if _modal_focus == MODAL_CANCEL else "confirm"


func _activate_modal_focus() -> void:
	if _modal_focus == MODAL_CONFIRM:
		_confirm_release_modal()
	else:
		_close_release_modal()


func _handle_modal_key(key: InputEventKey) -> void:
	match key.keycode:
		KEY_ESCAPE:
			_close_release_modal()
		KEY_TAB:
			_cycle_modal_focus(-1 if key.shift_pressed else 1)
		KEY_UP, KEY_LEFT:
			_cycle_modal_focus(-1)
		KEY_DOWN, KEY_RIGHT:
			_cycle_modal_focus(1)
		KEY_ENTER, KEY_KP_ENTER:
			_activate_modal_focus()


# --- Gamepad focus model ---------------------------------------------------

func _process(_delta: float) -> void:
	if _gamepad_active and _focus_ring != null and _focus_ring.visible:
		_sync_focus_ring()


## Live joypad events only. Keys are handled by `_unhandled_key_input`; both
## paths reach `_dispatch_action`, so the headless smoke tests the same code.
func _unhandled_input(event: InputEvent) -> void:
	var action := _gamepad_action_for_event(event)
	if action.is_empty():
		return
	if _dispatch_action(action, true):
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


## Synthetic entry point used by the headless smoke; live joypad events call
## the same dispatch. Unknown actions are ignored.
func gamepad_action(action: String) -> Dictionary:
	_dispatch_action(action, true)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"group": _focus_group,
		"selected": _selected_id,
		"page": _page,
		"toolbar": _focus_toolbar,
		"paging": _focus_paging,
		"action": _focus_action,
		"modal": _modal_open,
		"modal_focus": _modal_focus,
	}


func _dispatch_action(action: String, via_gamepad: bool) -> bool:
	if not GAMEPAD_ACTIONS.has(action):
		return false
	if via_gamepad:
		_gamepad_active = true
		_last_action = action
		_refresh_device_label()
	if _modal_open:
		return _dispatch_modal_gamepad(action)
	var handled := false
	match action:
		"ui_up":
			handled = _gamepad_vertical(-1)
		"ui_down":
			handled = _gamepad_vertical(1)
		"ui_left":
			handled = _gamepad_horizontal(-1)
		"ui_right":
			handled = _gamepad_horizontal(1)
		"ui_accept":
			handled = _activate_focus()
		"ui_cancel":
			handled = _handle_cancel()
	if via_gamepad:
		_sync_focus_ring()
		_refresh_accessibility()
	return handled


func _dispatch_modal_gamepad(action: String) -> bool:
	match action:
		"ui_up", "ui_left":
			_cycle_modal_focus(-1)
		"ui_down", "ui_right":
			_cycle_modal_focus(1)
		"ui_accept":
			_activate_modal_focus()
		"ui_cancel":
			_close_release_modal()
		_:
			return false
	return true


## Move within the focused group first; only at an edge move to the adjacent
## group. This keeps row selection stable when crossing groups.
func _gamepad_vertical(direction: int) -> bool:
	var before := _focus_key()
	if _focus_group == "rows":
		_move_row(direction)
	if _focus_key() != before:
		_sync_focus_ring()
		return true
	return _gamepad_adjacent_group(direction)


func _gamepad_horizontal(direction: int) -> bool:
	match _focus_group:
		"toolbar":
			_focus_toolbar = clampi(
				_focus_toolbar + direction, 0, TOOLBAR_ORDER.size() - 1
			)
		"paging":
			_focus_paging = clampi(_focus_paging + direction, 0, 1)
		"actions":
			_focus_action = clampi(
				_focus_action + direction, 0, ACTION_ORDER.size() - 1
			)
		"export":
			_focus_export = clampi(
				_focus_export + direction, 0, EXPORT_ACTION_ORDER.size() - 1
			)
		"rows":
			return _page_by(direction)
		_:
			return false
	_sync_focus_ring()
	return true


func _gamepad_adjacent_group(direction: int) -> bool:
	var start := FOCUS_GROUPS.find(_focus_group)
	if start < 0:
		start = 0
	for step in range(1, FOCUS_GROUPS.size() + 1):
		var index := posmod(start + direction * step, FOCUS_GROUPS.size())
		if _focus_group_available(str(FOCUS_GROUPS[index])):
			_focus_group = str(FOCUS_GROUPS[index])
			_sync_focus_ring()
			return true
	return false


func _focus_group_available(group: String) -> bool:
	match group:
		"rows":
			return _list != null and _list.item_count > 0
		"paging":
			return _page_count > 1
		_:
			return true


func _focus_key() -> String:
	match _focus_group:
		"toolbar":
			return "toolbar:%d" % _focus_toolbar
		"rows":
			return "rows:%d" % _selected_id
		"paging":
			return "paging:%d" % _focus_paging
		"actions":
			return "actions:%d" % _focus_action
		"export":
			return "export:%d" % _focus_export
	return _focus_group


func _selected_row_index() -> int:
	if _list == null:
		return -1
	for index in range(_list.item_count):
		if int(_list.get_item_metadata(index)) == _selected_id:
			return index
	return -1


func _move_row(direction: int) -> bool:
	if _list == null or _list.item_count == 0:
		return false
	var index := _selected_row_index()
	if index < 0:
		index = -1 if direction > 0 else _list.item_count
	var next := clampi(index + direction, 0, _list.item_count - 1)
	if next == index:
		return false
	_select_visible_index(next)
	return true


func _activate_focus() -> bool:
	match _focus_group:
		"toolbar":
			return _press_toolbar(str(TOOLBAR_ORDER[_focus_toolbar]))
		"paging":
			return _press_paging(_focus_paging)
		"actions":
			return _press_action(str(ACTION_ORDER[_focus_action]))
		"export":
			return _press_export(str(EXPORT_ACTION_ORDER[_focus_export]))
		"rows":
			var index := _selected_row_index()
			if index < 0:
				if _list == null or _list.item_count == 0:
					return false
				index = 0
			_select_visible_index(index)
			return true
	return false


func _press_toolbar(id: String) -> bool:
	match id:
		"found":
			_on_found_pressed()
		"fixture":
			_on_fixture_pressed()
		"refresh":
			_on_refresh_pressed()
		"new_session":
			_on_new_session_pressed()
		_:
			return false
	return true


func _press_action(id: String) -> bool:
	match id:
		"claim":
			_on_claim_pressed()
		"rename":
			_on_rename_pressed()
		"transfer":
			_on_transfer_pressed()
		"invite":
			_on_invite_pressed()
		"set_role":
			_on_set_role_pressed()
		"remove_member":
			_on_remove_member_pressed()
		"set_tax":
			_on_set_tax_pressed()
		"release":
			_on_release_pressed()
		"register_player":
			_on_register_player_pressed()
		"cycle_target":
			_on_cycle_target_pressed()
		_:
			return false
	return true


func _press_paging(index: int) -> bool:
	return _page_by(-1 if index == 0 else 1)


func _press_export(id: String) -> bool:
	match id:
		"copy":
			_on_export_action_pressed("copy")
		"export":
			_on_export_action_pressed("export")
		_:
			return false
	return true


## Escape/B contract: close the modal, drop a pending release arm, then clear
## the selection. A cancel never mutates the bridge.
func _handle_cancel() -> bool:
	if _modal_open:
		_close_release_modal()
		return true
	if _pending_release_id != 0:
		_pending_release_id = 0
		_set_message(_i18n.t("base.ui.settlement_editor.release.canceled"), false)
		return true
	if _selected_id != 0:
		_select(0)
		return true
	return false


func _clear_gamepad_modality() -> void:
	if not _gamepad_active:
		return
	_gamepad_active = false
	_refresh_device_label()
	_sync_focus_ring()
	_refresh_accessibility()


func _refresh_device_label() -> void:
	if _device_label == null:
		return
	_device_label.text = _i18n.t(
		"base.ui.settlement_editor.gamepad.pad"
		if _gamepad_active
		else "base.ui.settlement_editor.gamepad.keyboard"
	)


func _focus_control() -> Control:
	if _modal_open:
		return _modal_confirm if _modal_focus == MODAL_CONFIRM else _modal_cancel
	match _focus_group:
		"toolbar":
			return _toolbar_buttons.get(str(TOOLBAR_ORDER[_focus_toolbar])) as Control
		"paging":
			return _page_prev if _focus_paging == 0 else _page_next
		"actions":
			return _action_buttons.get(str(ACTION_ORDER[_focus_action])) as Control
		"export":
			return _export_buttons.get(
				str(EXPORT_ACTION_ORDER[_focus_export])
			) as Control
		"rows":
			return _list
	return null


## Moves the visible focus ring to the logical focus target. The ring is a
## display aid only; `gamepad_snapshot()` owns the deterministic contract.
func _sync_focus_ring() -> void:
	if _focus_ring == null:
		return
	var target := _focus_control()
	var show := (
		_gamepad_active
		and target != null
		and target.is_inside_tree()
		and target.is_visible_in_tree()
	)
	_focus_ring.visible = show
	if not show:
		return
	var rect := target.get_global_rect()
	var origin := get_global_rect().position
	_focus_ring.position = rect.position - origin - Vector2(2, 2)
	_focus_ring.size = rect.size + Vector2(4, 4)


# --- Screen-reader semantics -----------------------------------------------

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


func _action_label(id: String) -> String:
	match id:
		"found":
			return _i18n.t("base.ui.settlement_editor.action.found")
		"fixture":
			return _i18n.t("base.ui.settlement_editor.button.fixture")
		"refresh":
			return _i18n.t("base.ui.settlement_editor.button.refresh")
		"new_session":
			return _i18n.t("base.ui.settlement_editor.button.new_session")
		"claim":
			return _i18n.t("base.ui.settlement_editor.action.claim")
		"rename":
			return _i18n.t("base.ui.settlement_editor.action.rename")
		"transfer":
			return _i18n.t("base.ui.settlement_editor.action.transfer")
		"invite":
			return _i18n.t("base.ui.settlement_editor.action.invite")
		"set_role":
			return _i18n.t("base.ui.settlement_editor.action.set_role")
		"remove_member":
			return _i18n.t("base.ui.settlement_editor.action.remove_member")
		"set_tax":
			return _i18n.t("base.ui.settlement_editor.action.set_tax")
		"release":
			return _i18n.t("base.ui.settlement_editor.button.release")
		"register_player":
			return _i18n.t("base.ui.settlement_editor.button.register_player")
		"cycle_target":
			return _i18n.t("base.ui.settlement_editor.button.next_target")
	return id


## Deterministic snapshot for the headless smoke: every labelled control, the
## action/toolbar maps, current rows, live-region roles, and a label audit.
func accessibility_snapshot() -> Dictionary:
	var entries := {
		"title": _a11y_entry(_title_label, "heading"),
		"subtitle": _a11y_entry(_subtitle_label, "label"),
		"state": _a11y_entry(_state_label, "status"),
		"roster": _a11y_entry(_roster_label, "status"),
		"target": _a11y_entry(_target_label, "status"),
		"page": _a11y_entry(_page_label, "status"),
		"paging_prev": _a11y_entry(_page_prev, "button"),
		"paging_next": _a11y_entry(_page_next, "button"),
		"list": _a11y_entry(_list, "list"),
		"detail_title": _a11y_entry(_detail_title, "heading"),
		"detail": _a11y_entry(_detail_label, "group"),
		"form_title": _a11y_entry(_form_title, "heading"),
		"field_name": _a11y_entry(_name_edit, "text_field"),
		"field_center_x": _a11y_entry(_x_spin, "spin_box"),
		"field_center_z": _a11y_entry(_z_spin, "spin_box"),
		"field_radius": _a11y_entry(_radius_spin, "spin_box"),
		"field_player": _a11y_entry(_player_spin, "spin_box"),
		"field_role": _a11y_entry(_role_option, "option"),
		"field_tax": _a11y_entry(_tax_spin, "spin_box"),
		"message": _a11y_entry(_message_label, "status"),
		"export_group": _a11y_entry(_export_bar, "group"),
		"export_copy": _a11y_entry(_copy_button, "button"),
		"export_tsv": _a11y_entry(_export_button, "button"),
		"export_status": _a11y_entry(_status_label, "status"),
		"help": _a11y_entry(_help_label, "label"),
		"device": _a11y_entry(_device_label, "label"),
		"footer": _a11y_entry(_footer_label, "label"),
		"release_title": _a11y_entry(_modal_title, "heading"),
		"release_body": _a11y_entry(_modal_body, "status"),
		"release_error": _a11y_entry(_modal_error, "status"),
		"release_cancel": _a11y_entry(_modal_cancel, "button"),
		"release_confirm": _a11y_entry(_modal_confirm, "button"),
	}
	var toolbar := {}
	for id in TOOLBAR_ORDER:
		toolbar[id] = _a11y_entry(_toolbar_buttons.get(id) as Control, "button")
	var actions := {}
	for id in ACTION_ORDER:
		actions[id] = _a11y_entry(_action_buttons.get(id) as Control, "button")
	var rows: Array = []
	for index in range(_list.item_count if _list != null else 0):
		rows.append(_list.get_item_text(index))
	var total := entries.size() + toolbar.size() + actions.size()
	var unlabelled: Array[String] = []
	for key in entries.keys():
		if not _a11y_labelled(entries[key]):
			unlabelled.append(str(key))
	for key in toolbar.keys():
		if not _a11y_labelled(toolbar[key]):
			unlabelled.append("toolbar.%s" % str(key))
	for key in actions.keys():
		if not _a11y_labelled(actions[key]):
			unlabelled.append("action.%s" % str(key))
	return {
		"locale": _i18n.locale(),
		"entries": entries,
		"toolbar": toolbar,
		"actions": actions,
		"rows": rows,
		"row_count": rows.size(),
		"live": {
			"list": str(entries["list"]["live"]),
			"detail": str(entries["detail"]["live"]),
			"message": str(entries["message"]["live"]),
			"release_body": str(entries["release_body"]["live"]),
			"release_error": str(entries["release_error"]["live"]),
		},
		"counts": {
			"total": total,
			"labelled": total - unlabelled.size(),
			"unlabelled": unlabelled,
		},
		"has_modal": _modal_open,
		"focus_group": _focus_group,
		"modal_focus": _modal_focus_name(),
	}


func _a11y_labelled(entry: Dictionary) -> bool:
	return not str(entry.get("name", "")).is_empty() and not str(
		entry.get("description", "")
	).is_empty()


func _a11y_no_leak(a11y: Dictionary) -> bool:
	for section in ["entries", "toolbar", "actions"]:
		for key in (a11y[section] as Dictionary).keys():
			var entry: Dictionary = (a11y[section] as Dictionary)[key]
			for field in ["name", "description"]:
				if str(entry[field]).contains("!base.ui."):
					return false
	return true


## Localized names, descriptions, and live modes for every part of the page.
## Closed modal controls are labelled too, so a label exists before it opens.
func _refresh_accessibility() -> void:
	if _i18n == null or _title_label == null:
		return
	_render_export_bar()
	_title_label.accessibility_name = _i18n.t("base.ui.settlement_editor.title")
	_title_label.accessibility_description = _i18n.t(
		"base.ui.settlement_editor.a11y.title_description"
	)
	if _subtitle_label != null:
		_subtitle_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.subtitle"
		)
		_subtitle_label.accessibility_description = _subtitle_label.text
	if _state_label != null:
		_state_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.state"
		)
		_state_label.accessibility_description = _state_label.text
	if _roster_label != null:
		_roster_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.roster"
		)
		_roster_label.accessibility_description = (
			_roster_label.text
			if not _players.is_empty()
			else _i18n.t("base.ui.settlement_editor.a11y.roster_empty")
		)
	if _target_label != null:
		_target_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.target"
		)
		_target_label.accessibility_description = _target_label.text
	if _page_label != null:
		_page_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.page"
		)
		_page_label.accessibility_description = (
			_page_label.text
			if not _page_label.text.is_empty()
			else _i18n.t("base.ui.settlement_editor.a11y.page_idle")
		)
	if _page_prev != null:
		_page_prev.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.paging_prev"
		)
		_page_prev.accessibility_description = _i18n.t(
			"base.ui.settlement_editor.a11y.paging_prev_hint"
		)
	if _page_next != null:
		_page_next.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.paging_next"
		)
		_page_next.accessibility_description = _i18n.t(
			"base.ui.settlement_editor.a11y.paging_next_hint"
		)
	if _list != null:
		_list.accessibility_name = _i18n.t("base.ui.settlement_editor.a11y.list")
		var record := _find_record(_selected_id)
		_list.accessibility_description = (
			_i18n.t(
				"base.ui.settlement_editor.a11y.list_selected",
				{"row": _row_text(record)}
			)
			if not record.is_empty()
			else _i18n.t("base.ui.settlement_editor.a11y.list_description")
		)
		_list.accessibility_live = A11Y_LIVE_POLITE
	if _detail_title != null:
		_detail_title.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.detail_title"
		)
		_detail_title.accessibility_description = _i18n.t(
			"base.ui.settlement_editor.a11y.detail"
		)
	if _detail_label != null:
		_detail_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.detail"
		)
		_detail_label.accessibility_description = (
			_detail_label.text
			if not _find_record(_selected_id).is_empty()
			else _i18n.t("base.ui.settlement_editor.a11y.detail_empty")
		)
		_detail_label.accessibility_live = A11Y_LIVE_POLITE
	if _form_title != null:
		_form_title.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.form_title"
		)
		_form_title.accessibility_description = (
			_form_title.text
			if _selected_id != 0
			else _i18n.t("base.ui.settlement_editor.a11y.form_description")
		)
	var field_hint: String = _i18n.t("base.ui.settlement_editor.a11y.field_hint")
	for pair in [
		[_name_edit, "field_name"],
		[_x_spin, "field_center_x"],
		[_z_spin, "field_center_z"],
		[_radius_spin, "field_radius"],
		[_player_spin, "field_player"],
		[_role_option, "field_role"],
		[_tax_spin, "field_tax"],
	]:
		var control: Control = pair[0]
		if control == null:
			continue
		control.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.%s" % str(pair[1])
		)
		control.accessibility_description = field_hint
	for id in TOOLBAR_ORDER:
		var toolbar_button: Button = _toolbar_buttons.get(id)
		if toolbar_button == null:
			continue
		toolbar_button.accessibility_name = _action_label(str(id))
		toolbar_button.accessibility_description = _i18n.t(
			"base.ui.settlement_editor.a11y.action_hint",
			{"action": _action_label(str(id))}
		)
	for id in ACTION_ORDER:
		var action_button: Button = _action_buttons.get(id)
		if action_button == null:
			continue
		action_button.accessibility_name = _action_label(str(id))
		action_button.accessibility_description = _i18n.t(
			"base.ui.settlement_editor.a11y.action_hint",
			{"action": _action_label(str(id))}
		)
	if _message_label != null:
		_message_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.message"
		)
		_message_label.accessibility_description = (
			_message_label.text
			if not _message_label.text.is_empty()
			else _i18n.t("base.ui.settlement_editor.a11y.message_idle")
		)
		_message_label.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _message_error else A11Y_LIVE_POLITE
		)
	if _help_label != null:
		_help_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.help"
		)
		_help_label.accessibility_description = _help_label.text
	if _device_label != null:
		_device_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.device"
		)
		_device_label.accessibility_description = _device_label.text
	if _footer_label != null:
		_footer_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.footer"
		)
		_footer_label.accessibility_description = _footer_label.text
	if _status_label != null:
		_status_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.export.status"
		)
		_status_label.accessibility_description = _bounded(
			_status_label.text
			if not _status_label.text.is_empty()
			else _i18n.t("base.ui.settlement_editor.export.idle")
		)
		_status_label.accessibility_live = A11Y_LIVE_POLITE
	if _modal_title != null:
		_modal_title.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.release_title"
		)
		_modal_title.accessibility_description = (
			_modal_title.text
			if _modal_open
			else _i18n.t("base.ui.settlement_editor.a11y.release_hint")
		)
	if _modal_body != null:
		_modal_body.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.release_body"
		)
		_modal_body.accessibility_description = (
			_modal_body.text
			if _modal_open
			else _i18n.t("base.ui.settlement_editor.a11y.release_hint")
		)
		_modal_body.accessibility_live = A11Y_LIVE_POLITE
	if _modal_error != null:
		_modal_error.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.a11y.release_error"
		)
		_modal_error.accessibility_description = (
			_modal_error.text
			if not _modal_error.text.is_empty()
			else _i18n.t("base.ui.settlement_editor.a11y.release_no_error")
		)
		_modal_error.accessibility_live = A11Y_LIVE_ASSERTIVE
	if _modal_cancel != null:
		_modal_cancel.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.release.cancel"
		)
		_modal_cancel.accessibility_description = _i18n.t(
			"base.ui.settlement_editor.a11y.release_cancel_hint"
		)
	if _modal_confirm != null:
		_modal_confirm.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.button.release"
		)
		_modal_confirm.accessibility_description = _i18n.t(
			"base.ui.settlement_editor.a11y.release_confirm_hint"
		)


# --- Copy / Export TSV ------------------------------------------------------
#
# Read-only presentation over the FULL modeled settlement list. Both actions
# walk `_settlements` in ascending id order without touching paging, selection,
# the list, the bridge, or a save. Export writes only its own `.tsv` file. The
# `--smoke-export` contract pins the behavior.

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func export_bar_visible() -> bool:
	return _export_bar != null and _export_bar.visible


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


func last_announcement() -> String:
	return _last_announcement


func export_status_text() -> String:
	return _status_text


## Headless/injectable clipboard seam. A valid writer replaces the platform
## clipboard for tests; an invalid `Callable()` restores the default.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without
## more fixtures; non-positive values restore the shipped constants.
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


func _render_export_bar() -> void:
	if _copy_button == null:
		return
	_copy_button.text = _i18n.t("base.ui.settlement_editor.export.copy")
	_export_button.text = _i18n.t("base.ui.settlement_editor.export.export")
	_copy_button.accessibility_name = _bounded(
		_i18n.t("base.ui.settlement_editor.export.copy_a11y")
	)
	_copy_button.accessibility_description = _bounded(
		_i18n.t("base.ui.settlement_editor.export.copy_desc")
	)
	_export_button.accessibility_name = _bounded(
		_i18n.t("base.ui.settlement_editor.export.export_a11y")
	)
	_export_button.accessibility_description = _bounded(
		_i18n.t("base.ui.settlement_editor.export.export_desc")
	)
	_export_bar.accessibility_name = _bounded(
		_i18n.t("base.ui.settlement_editor.export.group_a11y")
	)
	_export_bar.accessibility_description = _export_bar.accessibility_name


func _on_export_action_pressed(action: String) -> void:
	_focus_group = "export"
	_focus_export = 0 if action == "copy" else 1
	_sync_focus_ring()
	if action == "copy":
		copy_settlements()
	else:
		export_settlements()


## Localized header row. Column order is fixed; every label resolves from
## `base.ui.settlement_editor.export.column.*`.
func export_columns() -> Array:
	return [
		_i18n.t("base.ui.settlement_editor.export.column.id"),
		_i18n.t("base.ui.settlement_editor.export.column.name"),
		_i18n.t("base.ui.settlement_editor.export.column.owner"),
		_i18n.t("base.ui.settlement_editor.export.column.owner_id"),
		_i18n.t("base.ui.settlement_editor.export.column.owner_label"),
		_i18n.t("base.ui.settlement_editor.export.column.owned"),
		_i18n.t("base.ui.settlement_editor.export.column.members"),
		_i18n.t("base.ui.settlement_editor.export.column.roles"),
		_i18n.t("base.ui.settlement_editor.export.column.tax_rate"),
		_i18n.t("base.ui.settlement_editor.export.column.revision"),
		_i18n.t("base.ui.settlement_editor.export.column.radius"),
		_i18n.t("base.ui.settlement_editor.export.column.center_x"),
		_i18n.t("base.ui.settlement_editor.export.column.center_z"),
		_i18n.t("base.ui.settlement_editor.export.column.checksum"),
		_i18n.t("base.ui.settlement_editor.export.column.missing"),
	]


## Every modeled settlement in ascending id order, independent of the visible
## page, selection, or list scroll. Reads only the in-memory editor model.
func _collect_settlement_records() -> Array:
	var records: Array = []
	for record in _settlements:
		if record is Dictionary:
			records.append(record)
	records.sort_custom(_settlement_id_before)
	return records


func _settlement_id_before(a: Dictionary, b: Dictionary) -> bool:
	var a_id := int(a.get("id", 0))
	var b_id := int(b.get("id", 0))
	if a_id != b_id:
		return a_id < b_id
	return str(a.get("name", "")) < str(b.get("name", ""))


func export_rows() -> Array:
	return _rows_from_records(_collect_settlement_records())


func _rows_from_records(records: Array) -> Array:
	var rows: Array = []
	for record in records:
		if record is Dictionary:
			rows.append(export_row(record))
	return rows


## One settlement row as fixed-order cells. Absent or malformed fields render
## `—` and join the trailing `Missing` cell with a localized reason; nothing is
## fabricated (an unowned owner id stays absent while the owner state text says
## `unowned`).
func export_row(settlement: Dictionary) -> Array:
	var missing: Array[String] = []
	var id_text := _export_int_text(settlement, "id", 1, "id", missing)
	var name_text := NOT_AVAILABLE
	var raw_name = settlement.get("name", null)
	if raw_name is String and not str(raw_name).strip_edges().is_empty():
		name_text = str(raw_name).strip_edges()
	else:
		_add_export_missing(missing, "name")

	var owner_text := NOT_AVAILABLE
	var owner_id_text := NOT_AVAILABLE
	var has_owned := settlement.has("owned")
	var owned := bool(settlement.get("owned", false)) if has_owned else false
	var owner_id = settlement.get("owner_id", null)
	var owner_number = _export_number(owner_id)
	if owner_number != null and int(owner_number) > 0:
		owner_id_text = _i18n.format_int(int(owner_number))
		owner_text = owner_id_text
	else:
		if has_owned and not owned:
			owner_text = _i18n.t("base.ui.settlement_editor.owner.unowned")
		else:
			var legacy := str(settlement.get("owner", "")).strip_edges()
			if not legacy.is_empty():
				owner_text = legacy
		_add_export_missing(missing, "owner_id")

	var owner_label_text := NOT_AVAILABLE
	var raw_owner = settlement.get("owner", null)
	if raw_owner is String and not str(raw_owner).strip_edges().is_empty():
		owner_label_text = str(raw_owner).strip_edges()
	else:
		_add_export_missing(missing, "owner_label")

	var owned_text := NOT_AVAILABLE
	if has_owned:
		owned_text = _i18n.t(
			"base.ui.settlement_editor.export.value.yes" if owned
			else "base.ui.settlement_editor.export.value.no"
		)
	else:
		_add_export_missing(missing, "owned")

	var member_count_text := NOT_AVAILABLE
	var roles_text := NOT_AVAILABLE
	var members_value = settlement.get("members", null)
	if members_value is Array:
		var members: Array = members_value
		member_count_text = _i18n.format_int(members.size())
		var role_parts: Array[String] = []
		for member in members:
			if not (member is Dictionary):
				continue
			var member_dict: Dictionary = member
			var player_number = _export_number(member_dict.get("player", null))
			if player_number == null or int(player_number) <= 0:
				continue
			var role := str(member_dict.get("role", ""))
			var permission_number = _export_number(
				member_dict.get("permissions", null)
			)
			role_parts.append("#%s %s [%s]" % [
				_i18n.format_int(int(player_number)),
				role if not role.is_empty() else NOT_AVAILABLE,
				_i18n.format_int(int(permission_number))
					if permission_number != null else NOT_AVAILABLE,
			])
		if not role_parts.is_empty():
			roles_text = "; ".join(role_parts)
		else:
			_add_export_missing(missing, "roles")
	else:
		_add_export_missing(missing, "members")
		_add_export_missing(missing, "roles")

	var tax_text := _export_int_text(
		settlement, "tax_rate", 0, "tax_rate", missing, MAX_TAX_RATE
	)
	var revision_text := _export_int_text(
		settlement, "membership_revision", 0, "revision", missing
	)
	var radius_text := _export_int_text(settlement, "radius_m", 0, "radius", missing)

	var center_x := NOT_AVAILABLE
	var center_z := NOT_AVAILABLE
	var center = _export_center(settlement)
	if center != null:
		center_x = _i18n.format_int(int(center[0]))
		center_z = _i18n.format_int(int(center[1]))
	else:
		_add_export_missing(missing, "center")

	var checksum_text := NOT_AVAILABLE
	var raw_checksum = settlement.get("membership_checksum", null)
	if raw_checksum is String and not str(raw_checksum).strip_edges().is_empty():
		checksum_text = str(raw_checksum).strip_edges()
	else:
		_add_export_missing(missing, "checksum")

	return [
		id_text,
		name_text,
		owner_text,
		owner_id_text,
		owner_label_text,
		owned_text,
		member_count_text,
		roles_text,
		tax_text,
		revision_text,
		radius_text,
		center_x,
		center_z,
		checksum_text,
		"; ".join(PackedStringArray(missing)),
	]


func _export_number(value):
	if value is int:
		return float(value)
	if value is float and is_finite(float(value)):
		return float(value)
	return null


## Integral in-range modeled integer, or `—` plus one missing reason.
func _export_int_text(
	item: Dictionary,
	key: String,
	min_value: int,
	reason: String,
	missing: Array[String],
	max_value: int = -1
) -> String:
	var number = _export_number(item.get(key, null))
	if number != null:
		var value := float(number)
		if value == floorf(value) and value >= float(min_value) \
				and (max_value < 0 or value <= float(max_value)):
			return _i18n.format_int(int(value))
	_add_export_missing(missing, reason)
	return NOT_AVAILABLE


func _export_center(settlement: Dictionary):
	var value = settlement.get("center", null)
	if value is PackedInt32Array and (value as PackedInt32Array).size() >= 2:
		return [int(value[0]), int(value[1])]
	if value is Array and (value as Array).size() >= 2:
		var x = _export_number((value as Array)[0])
		var z = _export_number((value as Array)[1])
		if x != null and z != null:
			return [int(x), int(z)]
	return null


func _add_export_missing(missing: Array[String], reason: String) -> void:
	var text: String = str(
		_i18n.t("base.ui.settlement_editor.export.reason.%s" % reason)
	)
	if not missing.has(text):
		missing.append(text)


func tsv_escape(value: String) -> String:
	if not (value.contains("\t") or value.contains("\n")
			or value.contains("\r") or value.contains("\"")
			or value.contains("\\")):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for index in columns.size():
			var cell := str(cells[index]) if index < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	return _export_text_from(export_rows())


func _export_text_from(rows: Array) -> String:
	if rows.is_empty():
		return ""
	var table := format_tsv(export_columns(), rows)
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	var summary: String = str(_i18n.t(
		"base.ui.settlement_editor.export.summary",
		{
			"title": _i18n.t("base.ui.settlement_editor.title"),
			"count": _i18n.format_int(rows.size()),
			"checksum": _checksum if not _checksum.is_empty() else NOT_AVAILABLE,
		}
	))
	return "# " + summary.replace("\n", " ") + "\n" + table + "\n"


func _export_missing_status() -> String:
	if _core == null:
		return "unavailable"
	if _settlements.is_empty():
		return "empty"
	return ""


func _export_missing_message(status: String, kind: String) -> String:
	if status == "unavailable":
		return _i18n.t(
			"base.ui.settlement_editor.export.copy_unavailable" if kind == "copy"
			else "base.ui.settlement_editor.export.export_unavailable"
		)
	return _i18n.t(
		"base.ui.settlement_editor.export.copy_empty" if kind == "copy"
		else "base.ui.settlement_editor.export.export_empty"
	)


func _too_large_message() -> String:
	return _i18n.t(
		"base.ui.settlement_editor.export.too_large",
		{"max": _i18n.format_int(_export_max_rows)}
	)


## Polite, bounded status for the visible line and the live announcement.
## Reduced motion applies the final alpha in the calling frame (no Tween);
## otherwise a 150 ms cap fade runs through UiMotion.
func _set_export_status(text: String) -> void:
	_status_text = _clip_to(text, A11Y_STATUS_LIMIT)
	_last_announcement = _bounded(text)
	if _status_label != null:
		_status_label.text = _status_text
		_status_label.accessibility_live = A11Y_LIVE_POLITE
		_status_label.accessibility_name = _i18n.t(
			"base.ui.settlement_editor.export.status"
		)
		_status_label.accessibility_description = _bounded(_status_text)
		UiMotion.fade_in(_status_label, 0.15)


## Headless/injectable clipboard seam: a valid writer wins; otherwise the
## platform clipboard is used when a display server supports it, and headless
## runs report the unavailable outcome while the caller records the text.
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


## Copy the full modeled settlement TSV. Read-only: no settlement, store, save,
## page, or selection write. Headless/no-clipboard runs record the exact text and
## report the unavailable clipboard honestly.
func copy_settlements() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "",
		"reason": "",
		"rows": 0,
		"bytes": 0,
		"text": "",
		"clipboard": false,
		"written": false,
	}
	var missing_status := _export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result.duplicate(true)
		_set_export_status(_export_missing_message(missing_status, "copy"))
		return result
	var rows := _rows_from_records(_collect_settlement_records())
	result["rows"] = rows.size()
	if rows.is_empty():
		result["status"] = "empty"
		result["reason"] = "empty"
		_last_copy_result = result.duplicate(true)
		_set_export_status(_export_missing_message("empty", "copy"))
		return result
	if rows.size() > _export_max_rows:
		result["status"] = "too_large"
		result["reason"] = "too_large"
		_last_copy_result = result.duplicate(true)
		_set_export_status(_too_large_message())
		return result
	var text := _export_text_from(rows)
	result["text"] = text
	result["bytes"] = text.to_utf8_buffer().size()
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["reason"] = str(clip.get("reason", ""))
	result["status"] = "copied" if bool(result["written"]) else "unavailable"
	result["ok"] = true
	_last_copied_text = text
	_last_copy_result = result.duplicate(true)
	_set_export_status(_i18n.t(
		"base.ui.settlement_editor.export.copied"
		if result["status"] == "copied"
		else "base.ui.settlement_editor.export.copy_no_clipboard",
		{"rows": _i18n.format_int(rows.size())}
	))
	return result


## Export the full modeled settlement TSV atomically (`.tmp` sibling plus
## rename) to `path`, an injected directory target, or
## `user://exports/settlement_editor.tsv`. Read-only: the export file is the
## only write. Refuses unavailable/empty/oversized stores before touching a file.
func export_settlements(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "",
		"reason": "",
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
		result["reason"] = missing_status
		result["error"] = missing_status
		_last_export_result = result.duplicate(true)
		_set_export_status(_export_missing_message(missing_status, "export"))
		return result
	var rows := _rows_from_records(_collect_settlement_records())
	result["rows"] = rows.size()
	if rows.is_empty():
		result["status"] = "empty"
		result["reason"] = "empty"
		result["error"] = "empty"
		_last_export_result = result.duplicate(true)
		_set_export_status(_export_missing_message("empty", "export"))
		return result
	var content := _export_text_from(rows)
	if rows.size() > _export_max_rows \
			or content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["reason"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		_set_export_status(_too_large_message())
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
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
		result["reason"] = fail_reason
		result["error"] = fail_reason
		_last_export_result = result.duplicate(true)
		_set_export_status(_i18n.t(
			"base.ui.settlement_editor.export.failed",
			{"reason": fail_reason}
		))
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
	_last_export_result = result.duplicate(true)
	_set_export_status(_i18n.t(
		"base.ui.settlement_editor.export.exported",
		{"rows": _i18n.format_int(rows.size()), "file": abs_path.get_file()}
	))
	return result


## Bound a11y text to the 120-character export limit; the status line keeps its
## own 160-character limit.
func _bounded(text: String) -> String:
	return _clip_to(text, A11Y_EXPORT_LIMIT)


func _clip_to(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > limit:
		return trimmed.substr(0, limit).strip_edges()
	return trimmed


# --- Smoke -----------------------------------------------------------------

func _expect_ok(label: String, result: Dictionary) -> bool:
	_actions += 1
	var ok := bool(result.get("ok", false))
	var code := "-" if ok else str(result.get("error_code", "error"))
	print(
		"SETTLEMENT_EDITOR_ACTION seq=%s name=%s ok=%s code=%s" % [
			_i18n.format_int(_actions), label, "1" if ok else "0", code
		]
	)
	if not ok:
		_failures += 1
		print("SETTLEMENT_EDITOR_FAIL seq=%s name=%s code=%s" % [
			_i18n.format_int(_actions), label, code
		])
	return ok


func _expect_error(label: String, result: Dictionary, expected: String) -> bool:
	_actions += 1
	var ok := bool(result.get("ok", false))
	var code := str(result.get("error_code", ""))
	var matched := (not ok) and code == expected
	print(
		"SETTLEMENT_EDITOR_ERROR seq=%s name=%s code=%s expected=%s match=%s" % [
			_i18n.format_int(_actions), label, code, expected, "1" if matched else "0"
		]
	)
	if not matched:
		_failures += 1
		print("SETTLEMENT_EDITOR_FAIL seq=%s name=%s code=%s expected=%s" % [
			_i18n.format_int(_actions), label, code, expected
		])
	return matched


func _check(label: String, condition: bool) -> bool:
	_actions += 1
	print(
		"SETTLEMENT_EDITOR_CHECK seq=%s name=%s ok=%s" % [
			_i18n.format_int(_actions), label, "1" if condition else "0"
		]
	)
	if not condition:
		_failures += 1
		print("SETTLEMENT_EDITOR_FAIL seq=%s name=%s code=check" % [
			_i18n.format_int(_actions), label
		])
	return condition


func _smoke_player_registry() -> void:
	var seeded_ok := _players.size() == 3
	if seeded_ok:
		for index in range(SMOKE_PLAYER_NAMES.size()):
			seeded_ok = seeded_ok \
				and int(_players[index].get("id", 0)) == index + 1 \
				and str(_players[index].get("name", "")) == SMOKE_PLAYER_NAMES[index]
	print("SETTLEMENT_EDITOR_PLAYERS phase=seed count=%s roster=%s" % [
		_i18n.format_int(_players.size()), _roster_text()
	])
	_check(
		"players_seeded",
		seeded_ok \
			and _roster_label.text == "Players: #1 Mayor, #2 Builder, #3 Auditor"
	)

	var fourth := _register_next_player_on(_core)
	_expect_ok("register_player_4", fourth)
	var fourth_player = fourth.get("player", {})
	print("SETTLEMENT_EDITOR_PLAYERS phase=register count=%s roster=%s" % [
		_i18n.format_int(_players.size()), _roster_text()
	])
	_check(
		"player_four_registered",
		int(fourth_player.get("id", 0)) == 4
			and str(fourth_player.get("name", "")) == "Player 4"
			and _players.size() == 4
			and _roster_label.text
				== "Players: #1 Mayor, #2 Builder, #3 Auditor, #4 Player 4"
	)

	var cycle_one := _cycle_target()
	print("SETTLEMENT_EDITOR_TARGET id=%s name=%s" % [
		_i18n.format_int(cycle_one), _target_player_name
	])
	_check(
		"cycle_target_builder",
		cycle_one == 2 and _target_player_name == "Builder"
	)
	var cycle_two := _cycle_target()
	print("SETTLEMENT_EDITOR_TARGET id=%s name=%s" % [
		_i18n.format_int(cycle_two), _target_player_name
	])
	_check(
		"cycle_target_auditor",
		cycle_two == 3 and _target_player_name == "Auditor"
	)

	# Empty registry: keep the previous id and report it without crashing.
	var saved_players := _players
	var saved_name := _target_player_name
	_players = []
	var kept := _cycle_target()
	var empty_message := _message_label.text.begins_with("No players registered")
	_players = saved_players
	_target_player_name = saved_name
	_refresh_roster_label()
	_refresh_target_label()
	print("SETTLEMENT_EDITOR_TARGET_EMPTY kept=%s message=%s" % [
		_i18n.format_int(kept), "1" if empty_message else "0"
	])
	_check(
		"cycle_target_empty_keeps_target",
		kept == 3 and empty_message
	)

	# Cap and invalid-name rejections on a throwaway core; the editor roster
	# must stay untouched.
	var cap_core = TownsmithCore.new()
	for index in range(PLAYER_REGISTRY_CAP):
		cap_core.players_register("Player %d" % (index + 1))
	_expect_error("player_limit", _register_next_player_on(cap_core), "player.limit")
	_expect_error(
		"player_invalid_name",
		_register_player_on(cap_core, ""),
		"player.invalid_name"
	)


func _smoke_paging() -> void:
	_reset_session(true)
	var empty_hidden := _page_count == 1 and not _page_label.visible and _list.item_count == 0
	print("SETTLEMENT_EDITOR_PAGING phase=empty page=1/1 hidden=%s rows=%s" % [
		"1" if not _page_label.visible else "0",
		_i18n.format_int(_list.item_count),
	])
	_check("paging_empty_hidden", empty_hidden)

	_found("Paged 1", 0, 0, 256)
	var single_hidden := _page_count == 1 and not _page_label.visible and _list.item_count == 1
	print("SETTLEMENT_EDITOR_PAGING phase=single page=1/1 hidden=%s rows=%s" % [
		"1" if not _page_label.visible else "0",
		_i18n.format_int(_list.item_count),
	])
	_check("paging_single_hidden", single_hidden)

	for index in range(1, PAGING_FIXTURE_COUNT):
		_found("Paged %d" % (index + 1), 0, 0, 256)
	var seeded_ok := _settlements.size() == PAGING_FIXTURE_COUNT \
		and _page_count == 3 and _page == 0 and _list.item_count == PAGE_SIZE \
		and _page_label.visible \
		and _page_label.text == "Page 1/3 · 23 settlements · PageUp/PageDown"
	print("SETTLEMENT_EDITOR_PAGING phase=seed count=%s page=1/%s hidden=%s rows=%s" % [
		_i18n.format_int(_settlements.size()), _i18n.format_int(_page_count),
		"0" if _page_label.visible else "1", _i18n.format_int(_list.item_count),
	])
	_check("paging_seeded_pages", seeded_ok)

	# Off-page fallback: selecting id 1 and moving to page 2 must select the
	# first visible row (id 9), not keep an invisible selection.
	_select(1)
	_page_by(1)
	var down_ids := _visible_ids()
	print("SETTLEMENT_EDITOR_PAGING phase=down page=%s/%s selected=%s rows=%s first=%s last=%s" % [
		_i18n.format_int(_page + 1), _i18n.format_int(_page_count),
		_i18n.format_int(_selected_id), _i18n.format_int(down_ids.size()),
		_i18n.format_int(int(down_ids[0])), _i18n.format_int(int(down_ids[-1])),
	])
	_check(
		"paging_page_down",
		_page == 1 and _selected_id == 9 and down_ids.size() == 8 \
			and int(down_ids[0]) == 9 and int(down_ids[-1]) == 16
	)

	_page_by(1)
	var last_ids := _visible_ids()
	print("SETTLEMENT_EDITOR_PAGING phase=down_last page=%s/%s selected=%s rows=%s first=%s last=%s" % [
		_i18n.format_int(_page + 1), _i18n.format_int(_page_count),
		_i18n.format_int(_selected_id), _i18n.format_int(last_ids.size()),
		_i18n.format_int(int(last_ids[0])), _i18n.format_int(int(last_ids[-1])),
	])
	_check(
		"paging_page_down_last",
		_page == 2 and _selected_id == 17 and last_ids.size() == 7 \
			and int(last_ids[0]) == 17 and int(last_ids[-1]) == 23
	)

	# PageDown at the last page clamps and leaves the visible selection alone.
	var clamped := not _page_by(1)
	print("SETTLEMENT_EDITOR_PAGING phase=clamp page=%s/%s selected=%s clamped=%s" % [
		_i18n.format_int(_page + 1), _i18n.format_int(_page_count),
		_i18n.format_int(_selected_id), "1" if clamped else "0",
	])
	_check("paging_clamp_end", clamped and _page == 2 and _selected_id == 17)

	_page_by(-1)
	var up_ids := _visible_ids()
	print("SETTLEMENT_EDITOR_PAGING phase=up page=%s/%s selected=%s rows=%s first=%s last=%s" % [
		_i18n.format_int(_page + 1), _i18n.format_int(_page_count),
		_i18n.format_int(_selected_id), _i18n.format_int(up_ids.size()),
		_i18n.format_int(int(up_ids[0])), _i18n.format_int(int(up_ids[-1])),
	])
	_check(
		"paging_page_up",
		_page == 1 and _selected_id == 9 and up_ids.size() == 8 \
			and int(up_ids[0]) == 9 and int(up_ids[-1]) == 16
	)

	# Number keys index the visible page, not the global array.
	_select_number(2)
	print("SETTLEMENT_EDITOR_PAGING phase=number page=%s/%s index=3 selected=%s" % [
		_i18n.format_int(_page + 1), _i18n.format_int(_page_count),
		_i18n.format_int(_selected_id),
	])
	_check("paging_number_key", _page == 1 and _selected_id == 11)

	# An external/refresh selection on another page moves the page to it, and
	# the id survives a re-read.
	_select(23)
	var jump_ids := _visible_ids()
	print("SETTLEMENT_EDITOR_PAGING phase=jump page=%s/%s selected=%s rows=%s" % [
		_i18n.format_int(_page + 1), _i18n.format_int(_page_count),
		_i18n.format_int(_selected_id), _i18n.format_int(jump_ids.size()),
	])
	_check(
		"paging_jump_selected",
		_page == 2 and _selected_id == 23 and jump_ids.size() == 7 \
			and int(jump_ids[-1]) == 23
	)
	_refresh()
	print("SETTLEMENT_EDITOR_PAGING phase=refresh page=%s/%s selected=%s checked=%s" % [
		_i18n.format_int(_page + 1), _i18n.format_int(_page_count),
		_i18n.format_int(_selected_id),
		"1" if _visible_ids().has(23) else "0",
	])
	_check(
		"paging_refresh_stable",
		_page == 2 and _selected_id == 23 and _visible_ids().has(23)
	)

	# Walk every page once and prove each seeded id is reachable exactly once.
	_select(1)
	var walked: Array = []
	var rows := PackedStringArray()
	while true:
		var ids := _visible_ids()
		rows.append(str(ids.size()))
		for id in ids:
			walked.append(id)
		if not _page_by(1):
			break
	var unique := {}
	for id in walked:
		unique[id] = true
	var sorted_ids := walked.duplicate()
	sorted_ids.sort()
	var expected: Array = []
	for index in range(PAGING_FIXTURE_COUNT):
		expected.append(index + 1)
	print("SETTLEMENT_EDITOR_PAGING phase=walk pages=%s ids=%s unique=%s rows=%s" % [
		_i18n.format_int(_page_count), _i18n.format_int(walked.size()),
		_i18n.format_int(unique.size()), "/".join(rows),
	])
	_check(
		"paging_walk_unique",
		walked.size() == PAGING_FIXTURE_COUNT
			and unique.size() == PAGING_FIXTURE_COUNT
			and sorted_ids == expected
			and "/".join(rows) == "8/8/7"
	)


func _a11y_expect(condition: bool, label: String) -> bool:
	_a11y_checks += 1
	if not condition:
		_failures += 1
		print("SETTLEMENT_EDITOR_A11Y_FAIL label=%s" % label)
	return condition


func _pad_expect(condition: bool, label: String) -> bool:
	_gamepad_checks += 1
	if not condition:
		_failures += 1
		print("SETTLEMENT_EDITOR_PAD_FAIL label=%s" % label)
	return condition


func _press_editor_key(keycode: int, shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	event.shift_pressed = shift
	_unhandled_key_input(event)


## Read-only screen-reader audit. It opens and closes the release modal without
## confirming, so no bridge mutation and no pinned marker changes.
func _run_a11y_checks() -> void:
	var failures_before := _failures
	_refresh_accessibility()
	var initial_locale: String = _i18n.locale()
	var snap := accessibility_snapshot()
	var counts: Dictionary = snap["counts"]
	_a11y_expect(int(counts["total"]) > 0, "counts_total")
	_a11y_expect((counts["unlabelled"] as Array).is_empty(), "counts_unlabelled")
	_a11y_expect(
		int(counts["labelled"]) == int(counts["total"]), "counts_labelled"
	)
	_a11y_expect(_a11y_no_leak(snap), "no_leak")
	for key in [
		"title",
		"subtitle",
		"state",
		"roster",
		"target",
		"page",
		"paging_prev",
		"paging_next",
		"list",
		"detail_title",
		"detail",
		"form_title",
		"field_name",
		"field_center_x",
		"field_center_z",
		"field_radius",
		"field_player",
		"field_role",
		"field_tax",
		"message",
		"export_group",
		"export_copy",
		"export_tsv",
		"export_status",
		"help",
		"device",
		"footer",
		"release_title",
		"release_body",
		"release_error",
		"release_cancel",
		"release_confirm",
	]:
		_a11y_expect(
			_a11y_labelled((snap["entries"] as Dictionary)[key]),
			"entry_" + str(key)
		)
	for id in TOOLBAR_ORDER:
		_a11y_expect(
			_a11y_labelled((snap["toolbar"] as Dictionary)[id]),
			"toolbar_" + str(id)
		)
	for id in ACTION_ORDER:
		_a11y_expect(
			_a11y_labelled((snap["actions"] as Dictionary)[id]),
			"action_" + str(id)
		)
	var live: Dictionary = snap["live"]
	_a11y_expect(str(live["list"]) == "polite", "live_list")
	_a11y_expect(str(live["detail"]) == "polite", "live_detail")
	_a11y_expect(
		["polite", "assertive"].has(str(live["message"])), "live_message_valid"
	)
	_a11y_expect(str(live["release_error"]) == "assertive", "live_release_error")
	_a11y_expect(int(snap["row_count"]) == _list.item_count, "rows_match_page")
	if _list.item_count > 0:
		_a11y_expect(
			not str((snap["rows"] as Array)[0]).is_empty(), "row_text"
		)
	# The message live mode follows the error flag and is restored afterwards.
	var saved_text := _message_label.text
	var saved_error := _message_error
	_message_label.text = "assertive probe"
	_message_error = true
	_refresh_accessibility()
	_a11y_expect(
		str((accessibility_snapshot()["live"] as Dictionary)["message"]) == "assertive",
		"live_message_error"
	)
	_message_label.text = saved_text
	_message_error = saved_error
	_refresh_accessibility()
	# Modal: labelled while closed, labelled and assertive once open.
	_a11y_expect(not _modal_open, "modal_closed")
	_on_release_pressed()
	_a11y_expect(_modal_open, "modal_open")
	snap = accessibility_snapshot()
	_a11y_expect(bool(snap["has_modal"]), "modal_flag")
	for key in [
		"release_title", "release_body", "release_error",
		"release_cancel", "release_confirm",
	]:
		_a11y_expect(
			_a11y_labelled((snap["entries"] as Dictionary)[key]),
			"modal_entry_" + str(key)
		)
	_a11y_expect(
		str((snap["live"] as Dictionary)["release_error"]) == "assertive",
		"modal_error_live"
	)
	_close_release_modal()
	_a11y_expect(not _modal_open, "modal_closed_again")
	# EN/DE switch proves localized names and no key leak, then restores locale.
	_i18n.set_locale("en")
	_refresh_accessibility()
	var en_title := str(
		(accessibility_snapshot()["entries"] as Dictionary)["title"]["name"]
	)
	_i18n.set_locale("de")
	_refresh_accessibility()
	var de_snap := accessibility_snapshot()
	_a11y_expect(str(de_snap["locale"]) == "de", "de_locale")
	_a11y_expect(_a11y_no_leak(de_snap), "de_no_leak")
	_a11y_expect(
		int((de_snap["counts"] as Dictionary)["labelled"])
			== int((de_snap["counts"] as Dictionary)["total"]),
		"de_labelled"
	)
	_a11y_expect(
		str((de_snap["entries"] as Dictionary)["title"]["name"]) != en_title,
		"de_title_switched"
	)
	_a11y_expect(
		str((de_snap["entries"] as Dictionary)["title"]["name"])
			== _i18n.t("base.ui.settlement_editor.title"),
		"de_title_key"
	)
	_i18n.set_locale(initial_locale)
	_refresh_accessibility()
	_a11y_expect(
		str(accessibility_snapshot()["locale"]) == initial_locale,
		"locale_restored"
	)
	print("SETTLEMENT_EDITOR_A11Y status=%s checks=%d" % [
		"ok" if _failures == failures_before else "failed", _a11y_checks
	])


## Deterministic gamepad walk over rows, paging, toolbar, actions, and the
## modal focus trap. It ends with page 3 selected, and it never confirms a
## release, so the bridge state and the pinned markers stay untouched.
func _run_gamepad_checks() -> void:
	var failures_before := _failures
	_focus_group = "rows"
	_focus_toolbar = 0
	_focus_paging = 0
	_focus_action = 0
	_gamepad_active = false
	_sync_focus_ring()
	var pad := gamepad_snapshot()
	_pad_expect(str(pad["group"]) == "rows", "start_rows")
	_pad_expect(_page == 2 and _selected_id == 17, "start_page")
	pad = gamepad_action("ui_down")
	_pad_expect(_selected_id == 18 and str(pad["group"]) == "rows", "row_down")
	pad = gamepad_action("ui_up")
	_pad_expect(_selected_id == 17 and str(pad["group"]) == "rows", "row_up")
	pad = gamepad_action("ui_up")
	_pad_expect(str(pad["group"]) == "toolbar", "row_up_toolbar")
	_pad_expect(bool(pad["active"]), "pad_active")
	_pad_expect(str(pad["last_action"]) == "ui_up", "last_action")
	pad = gamepad_action("ui_right")
	_pad_expect(int(pad["toolbar"]) == 1, "toolbar_right")
	pad = gamepad_action("ui_left")
	_pad_expect(int(pad["toolbar"]) == 0, "toolbar_left")
	pad = gamepad_action("ui_right")
	pad = gamepad_action("ui_right")
	_pad_expect(int(pad["toolbar"]) == 2, "toolbar_refresh_focus")
	var count_before := _settlements.size()
	pad = gamepad_action("ui_accept")
	_pad_expect(
		_settlements.size() == count_before and _selected_id == 17,
		"toolbar_refresh_accept"
	)
	pad = gamepad_action("ui_down")
	_pad_expect(str(pad["group"]) == "rows", "toolbar_down_rows")
	for _step in range(7):
		pad = gamepad_action("ui_down")
	_pad_expect(str(pad["group"]) == "paging", "rows_edge_paging")
	pad = gamepad_action("ui_right")
	_pad_expect(int(pad["paging"]) == 1, "paging_next_focus")
	pad = gamepad_action("ui_accept")
	_pad_expect(_page == 2 and _selected_id == 23, "paging_clamp_end")
	pad = gamepad_action("ui_left")
	_pad_expect(int(pad["paging"]) == 0, "paging_prev_focus")
	pad = gamepad_action("ui_accept")
	_pad_expect(_page == 1 and _selected_id == 9, "paging_prev_page")
	pad = gamepad_action("ui_up")
	_pad_expect(str(pad["group"]) == "rows", "paging_up_rows")
	pad = gamepad_action("ui_right")
	_pad_expect(_page == 2 and _selected_id == 17, "rows_page_down")
	pad = gamepad_action("ui_left")
	_pad_expect(_page == 1 and _selected_id == 9, "rows_page_up")
	for _step in range(9):
		pad = gamepad_action("ui_down")
	_pad_expect(str(pad["group"]) == "actions", "rows_to_actions")
	pad = gamepad_action("ui_right")
	_pad_expect(int(pad["action"]) == 1, "action_right")
	pad = gamepad_action("ui_left")
	_pad_expect(int(pad["action"]) == 0, "action_left")
	for _step in range(9):
		pad = gamepad_action("ui_right")
	_pad_expect(int(pad["action"]) == 9, "action_target_focus")
	var target_before := _target_player_id
	pad = gamepad_action("ui_accept")
	_pad_expect(
		_target_player_id != target_before and str(pad["last_action"]) == "ui_accept",
		"action_accept_target"
	)
	# Modal focus trap: rows stay selected, focus cycles inside the dialog.
	_select(23)
	_focus_group = "rows"
	_gamepad_active = true
	_on_release_pressed()
	_pad_expect(_modal_open and _modal_focus == MODAL_CANCEL, "modal_open_cancel")
	pad = gamepad_action("ui_right")
	_pad_expect(int(pad["modal_focus"]) == MODAL_CONFIRM, "modal_right_confirm")
	pad = gamepad_action("ui_left")
	_pad_expect(int(pad["modal_focus"]) == MODAL_CANCEL, "modal_left_cancel")
	pad = gamepad_action("ui_down")
	_pad_expect(
		int(pad["modal_focus"]) == MODAL_CONFIRM and str(pad["group"]) == "rows",
		"modal_trap_group"
	)
	pad = gamepad_action("ui_accept")
	_pad_expect(_modal_open, "modal_stays_on_rejection")
	_pad_expect(
		_modal_error.text.contains("settlement.unowned"), "modal_rejection_code"
	)
	pad = gamepad_action("ui_cancel")
	_pad_expect(not _modal_open, "modal_cancel_closes")
	# Keyboard nav clears the pad modality and keeps the logical focus model.
	_press_editor_key(KEY_DOWN)
	_pad_expect(not _gamepad_active, "keyboard_clears_pad")
	_pad_expect(_focus_group == "paging", "keyboard_nav")
	_pad_expect(
		_device_label.text == _i18n.t("base.ui.settlement_editor.gamepad.keyboard"),
		"device_keyboard"
	)
	_press_editor_key(KEY_UP)
	_pad_expect(_focus_group == "rows", "keyboard_nav_rows")
	gamepad_action("ui_down")
	_pad_expect(
		_device_label.text == _i18n.t("base.ui.settlement_editor.gamepad.pad"),
		"device_pad"
	)
	var last_action := str(gamepad_snapshot()["last_action"])
	gamepad_action("bogus")
	_pad_expect(
		str(gamepad_snapshot()["last_action"]) == last_action, "unknown_ignored"
	)
	print("SETTLEMENT_EDITOR_PAD status=%s checks=%d" % [
		"ok" if _failures == failures_before else "failed", _gamepad_checks
	])


# --- Export smoke ----------------------------------------------------------

func _export_expect(group: String, condition: bool, label: String) -> void:
	_export_checks += 1
	if condition:
		return
	_export_flags[group] = false
	_export_failures.append("%s.%s" % [group, label])


## Deterministic Copy / Export TSV contract over a 10-record, two-page fixture:
## full id-ordered export independent of page/selection, absent reasons, TSV
## escaping, clipboard seam, atomic bounded file writes, the focus ring
## (keyboard/pad/click), EN/DE plus pseudo bounds, Reduced motion, and an
## unchanged settlement store.
func _run_export_smoke() -> void:
	_export_checks = 0
	_export_failures = []
	_export_flags = {
		"copy": true,
		"export": true,
		"full": true,
		"escape": true,
		"absent": true,
		"empty": true,
		"bounds": true,
		"focus": true,
		"pad": true,
		"i18n": true,
		"readonly": true,
	}
	var base := OS.get_user_data_dir().path_join("settlement_editor_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	set_export_dir(base.path_join("default"))

	# --- Fixture: 10 records over two 8-row pages. #1 is owned with two
	# members and tax 12; #2 is owned by player 2; #4 is released; the rest
	# stay unowned.
	_reset_session(true)
	var first_found := _found("Scale 01", 0, 0, 64)
	_export_expect("full", bool(first_found.get("ok", false)), "found")
	for index in range(1, 10):
		_found("Scale %02d" % (index + 1), index * 512, 0, 64 + index * 16)
	_claim(1, 1)
	_invite(1, 2, "manager")
	_invite(1, 3, "builder")
	_set_tax(1, 12)
	_claim(2, 2)
	_invite(2, 3, "member")
	_claim(4, 1)
	_invite(4, 2, "manager")
	_release(4, true)
	_export_expect("full", _settlements.size() == 10, "fixture_count")

	# --- Full modeled set: ascending id, page/selection independent --------
	var rows := export_rows()
	_export_expect("full", rows.size() == 10, "count")
	var ids: Array = []
	for row in rows:
		ids.append(str((row as Array)[0]))
	var expected_ids: Array = []
	for index in range(1, 11):
		expected_ids.append(str(index))
	_export_expect("full", ids == expected_ids, "id_order")
	var full_text := export_text()
	_export_expect(
		"full",
		full_text.begins_with("# ") and full_text.ends_with("\n")
			and full_text.contains("\tMissing\n"),
		"text_shape"
	)
	var row1: Array = rows[0]
	_export_expect(
		"full",
		str(row1[0]) == "1" and str(row1[1]) == "Scale 01"
			and str(row1[2]) == "1" and str(row1[3]) == "1"
			and str(row1[4]) == DEFAULT_OWNER_LABEL
			and str(row1[5])
				== _i18n.t("base.ui.settlement_editor.export.value.yes")
			and str(row1[6]) == "3"
			and str(row1[7]).contains("#1 owner")
			and str(row1[7]).contains("#2 manager")
			and str(row1[7]).contains("#3 builder")
			and str(row1[8]) == "12" and str(row1[9]) == "3"
			and str(row1[10]) == "64" and str(row1[11]) == "0"
			and str(row1[12]) == "0" and str(row1[13]).length() == 16
			and str(row1[14]).is_empty(),
		"row1"
	)
	var row4: Array = rows[3]
	_export_expect(
		"full",
		str(row4[2]) == _i18n.t("base.ui.settlement_editor.owner.unowned")
			and str(row4[3]) == NOT_AVAILABLE
			and str(row4[5])
				== _i18n.t("base.ui.settlement_editor.export.value.no")
			and str(row4[6]) == "0" and str(row4[7]) == NOT_AVAILABLE
			and str(row4[14]).contains(
				_i18n.t("base.ui.settlement_editor.export.reason.owner_id")
			)
			and str(row4[14]).contains(
				_i18n.t("base.ui.settlement_editor.export.reason.roles")
			),
		"row4_unowned"
	)
	var row6: Array = rows[5]
	_export_expect(
		"full",
		str(row6[8]) == "0" and str(row6[9]) == "0" and str(row6[6]) == "0",
		"row6_zero"
	)
	_select(9)
	_page_by(1)
	_export_expect("full", _page == 1 and _selected_id == 9, "page_moved")
	_export_expect(
		"full",
		JSON.stringify(export_rows()) == JSON.stringify(rows),
		"page_independent"
	)
	_select(0)
	_export_expect(
		"full",
		JSON.stringify(export_rows()) == JSON.stringify(rows),
		"selection_independent"
	)

	# --- Absent fields: `—` plus localized reasons --------------------------
	var blank: Array = export_row({})
	_export_expect("absent", blank.size() == EXPORT_COLUMN_COUNT, "blank_size")
	var all_absent := true
	for index in range(EXPORT_COLUMN_COUNT - 1):
		if str(blank[index]) != NOT_AVAILABLE:
			all_absent = false
	_export_expect("absent", all_absent, "blank_cells")
	var blank_missing := str(blank[EXPORT_COLUMN_COUNT - 1])
	var all_reasons := true
	for reason in [
		"id", "name", "owner_id", "owner_label", "owned", "members", "roles",
		"tax_rate", "revision", "radius", "center", "checksum",
	]:
		if not blank_missing.contains(
			_i18n.t("base.ui.settlement_editor.export.reason.%s" % reason)
		):
			all_reasons = false
	_export_expect("absent", all_reasons, "blank_reasons")

	# --- TSV escaping: tabs, newlines, quotes, backslashes ------------------
	_export_expect("escape", tsv_escape("a\tb") == "\"a\tb\"", "tab")
	_export_expect("escape", tsv_escape("a\"b") == "\"a\"\"b\"", "quote")
	_export_expect("escape", tsv_escape("a\nb") == "\"a\nb\"", "newline")
	_export_expect("escape", tsv_escape("a\rb") == "\"a\rb\"", "carriage")
	_export_expect("escape", tsv_escape("a\\b") == "\"a\\b\"", "backslash")
	_export_expect("escape", tsv_escape("plain") == "plain", "plain")
	var special_row: Array = export_row({
		"id": 5,
		"name": "A\tB\"C\\D\nE",
		"owner": "own\tlabel",
		"owned": false,
		"members": [],
		"center": [1, 2],
		"tax_rate": 0,
		"radius_m": 1,
		"membership_revision": 0,
		"membership_checksum": "abc",
	})
	var special_table := format_tsv(export_columns(), [special_row])
	_export_expect(
		"escape",
		special_table.contains("\"A\tB\"\"C\\D")
			and special_table.contains("\"own\tlabel\"")
			and special_table.ends_with("\n"),
		"formatted_cell"
	)

	# --- copy: exact text, clipboard seam, honest headless fallback --------
	var text_before := export_text()
	set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var copy_before := copy_requests()
	var copied := copy_settlements()
	_export_expect(
		"copy",
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "copied"
			and _injected_clipboard_text == text_before
			and last_copied_text() == text_before
			and int(copied.get("rows", 0)) == 10
			and copy_requests() == copy_before + 1,
		"seam_exact"
	)
	_export_expect(
		"copy",
		last_announcement() == _bounded(_status_text)
			and not _last_announcement.is_empty(),
		"announcement"
	)
	set_clipboard_writer(Callable())
	var headless_copy := copy_settlements()
	_export_expect(
		"copy",
		str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless"
			and last_copied_text() == text_before,
		"headless_honest"
	)

	# --- export: atomic, overwrite, directory and injected default ---------
	var target := base.path_join("out").path_join("settlement_editor.tsv")
	var export_before := export_requests()
	var exported := export_settlements(target)
	_export_expect(
		"export",
		bool(exported.get("ok", false))
			and bool(exported.get("written", false))
			and int(exported.get("rows", 0)) == 10
			and int(exported.get("bytes", 0))
				== text_before.to_utf8_buffer().size()
			and export_requests() == export_before + 1,
		"ok"
	)
	_export_expect(
		"export",
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and last_exported_text() == text_before
			and last_export_path() == ProjectSettings.globalize_path(target),
		"content_atomic"
	)
	var overwritten := export_settlements(target)
	_export_expect(
		"export",
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"overwrite"
	)
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result := export_settlements(dir_target)
	_export_expect(
		"export",
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("settlement_editor.tsv")
			and FileAccess.get_file_as_string(
				dir_target.path_join("settlement_editor.tsv")
			) == text_before,
		"dir_target"
	)
	var default_path := base.path_join("default").path_join("settlement_editor.tsv")
	var default_result := export_settlements()
	_export_expect(
		"export",
		bool(default_result.get("ok", false))
			and FileAccess.file_exists(default_path)
			and export_filename() == "settlement_editor.tsv"
			and export_path()
				== base.path_join("default").path_join("settlement_editor.tsv"),
		"default_path"
	)

	# --- bounds and IO failure never clobber the final file ----------------
	set_export_bounds(9, 0)
	var too_many := export_settlements(base.path_join("too_many.tsv"))
	_export_expect(
		"bounds",
		str(too_many.get("status", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and not FileAccess.file_exists(base.path_join("too_many.tsv") + ".tmp")
			and FileAccess.get_file_as_string(target) == text_before,
		"rows"
	)
	set_export_bounds(0, 20)
	var too_big := export_settlements(base.path_join("too_big.tsv"))
	_export_expect(
		"bounds",
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("too_big.tsv")),
		"bytes"
	)
	set_export_bounds(0, 0)
	_export_expect(
		"bounds",
		export_limits().get("rows", -1) == MAX_EXPORT_ROWS
			and export_limits().get("bytes", -1) == MAX_EXPORT_BYTES,
		"restore"
	)
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failed := export_settlements(
		blocked_parent.path_join("settlement_editor.tsv")
	)
	_export_expect(
		"bounds",
		str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true)),
		"io_failure"
	)
	_export_expect(
		"bounds", _status_text.length() <= A11Y_STATUS_LIMIT, "status_bounded"
	)

	# --- focus ring: pad reach, Enter/Space/A, click ------------------------
	_focus_group = "actions"
	_focus_action = 0
	var pad := gamepad_action("ui_down")
	_export_expect("pad", str(pad["group"]) == "export", "pad_enters_export")
	pad = gamepad_action("ui_right")
	_export_expect(
		"pad", _focus_export == 1 and bool(pad["active"]), "pad_right"
	)
	var pad_export := export_requests()
	gamepad_action("ui_accept")
	_export_expect(
		"pad", export_requests() == pad_export + 1, "pad_accept_export"
	)
	gamepad_action("ui_left")
	_export_expect("pad", _focus_export == 0, "pad_left")
	var pad_copy := copy_requests()
	gamepad_action("ui_accept")
	_export_expect("pad", copy_requests() == pad_copy + 1, "pad_accept_copy")

	_focus_group = "export"
	_focus_export = 0
	var enter_copy := copy_requests()
	_press_editor_key(KEY_ENTER)
	_export_expect("focus", copy_requests() == enter_copy + 1, "enter_copy")
	var space_copy := copy_requests()
	_press_editor_key(KEY_SPACE)
	_export_expect("focus", copy_requests() == space_copy + 1, "space_copy")
	var a_copy := copy_requests()
	_press_editor_key(KEY_A)
	_export_expect("focus", copy_requests() == a_copy + 1, "a_copy")
	_press_editor_key(KEY_RIGHT)
	_export_expect("focus", _focus_export == 1, "right_export")
	var enter_export := export_requests()
	_press_editor_key(KEY_ENTER)
	_export_expect(
		"focus", export_requests() == enter_export + 1, "enter_export"
	)
	var click_copy := copy_requests()
	_copy_button.pressed.emit()
	_export_expect("focus", copy_requests() == click_copy + 1, "click_copy")
	_focus_export = 0
	_export_expect("focus", _focus_control() == _copy_button, "ring_copy")
	_focus_export = 1
	_export_expect("focus", _focus_control() == _export_button, "ring_export")

	# --- i18n: DE labels/columns/reasons and pseudo bounds -----------------
	var en_copy := _copy_button.text
	var en_export := _export_button.text
	var en_columns := export_columns()
	_i18n.set_locale("de")
	var de_copy := _copy_button.text
	var de_export := _export_button.text
	var de_columns := export_columns()
	_export_expect(
		"i18n",
		de_copy == "Kopieren" and de_export == "TSV exportieren"
			and de_copy != en_copy and de_export != en_export
			and str(de_columns[1]) == "Name"
			and str(de_columns[8]) == "Steuersatz"
			and str(de_columns[14]) == "Fehlend"
			and de_columns != en_columns,
		"de_labels_columns"
	)
	var de_blank := export_row({})
	var de_missing := str(de_blank[EXPORT_COLUMN_COUNT - 1])
	_export_expect(
		"i18n",
		de_missing.contains("Eigentümer-ID nicht verfügbar")
			and de_missing.contains("Zentrum nicht verfügbar")
			and not de_missing.contains("unavailable"),
		"de_reasons"
	)
	_i18n.set_locale("en")
	var pseudo_table := {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.settlement_editor.export."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	_i18n.set_override_table(pseudo_table)
	_render_export_bar()
	_refresh_accessibility()
	copy_settlements()
	var pseudo_texts: Array = [
		_copy_button.accessibility_name,
		_copy_button.accessibility_description,
		_export_button.accessibility_name,
		_export_button.accessibility_description,
		_export_bar.accessibility_name,
		_export_bar.accessibility_description,
		_last_announcement,
	]
	var pseudo_bounded := true
	for text in pseudo_texts:
		if str(text).length() > A11Y_EXPORT_LIMIT:
			pseudo_bounded = false
		if str(text).contains("!base.ui."):
			pseudo_bounded = false
	_export_expect("i18n", pseudo_bounded, "pseudo_bounds")
	_i18n.set_override_table({})
	_render_export_bar()
	_refresh_accessibility()

	# --- read-only: no settlement, store, page, or selection write ---------
	var store_before := str(_core.settlements().get("checksum", ""))
	var count_before := int(_core.settlement_count())
	var rows_before := JSON.stringify(_settlements)
	var page_before := _page
	var selected_before := _selected_id
	copy_settlements()
	export_settlements(target)
	_export_expect(
		"readonly",
		store_before == str(_core.settlements().get("checksum", ""))
			and not store_before.is_empty()
			and int(_core.settlement_count()) == count_before
			and JSON.stringify(_settlements) == rows_before
			and _page == page_before and _selected_id == selected_before,
		"unchanged_state"
	)

	# --- Reduced motion: instant under the setting, capped tween otherwise -
	var reduced_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	copy_settlements()
	_export_expect(
		"focus",
		not UiMotion.is_active(_status_label)
			and is_equal_approx(_status_label.modulate.a, 1.0),
		"reduced_instant"
	)
	MenuSettings.apply_reduced_motion(false)
	copy_settlements()
	_export_expect("focus", _status_label.modulate.a < 1.0, "motion_tween")
	UiMotion.fade_in(_status_label, 0.0)
	MenuSettings.apply_reduced_motion(reduced_before)

	# --- empty / unavailable refusals --------------------------------------
	var saved_rows := _settlements
	var saved_checksum := _checksum
	_settlements = []
	_checksum = ""
	var empty_copy := copy_settlements()
	var empty_export := export_settlements(base.path_join("empty.tsv"))
	_export_expect(
		"empty",
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_export.get("status", "")) == "empty"
			and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty_refusal"
	)
	_settlements = saved_rows
	_checksum = saved_checksum
	var saved_core = _core
	_core = null
	var unavailable_copy := copy_settlements()
	var unavailable_export := export_settlements(
		base.path_join("unavailable.tsv")
	)
	_core = saved_core
	_export_expect(
		"empty",
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"unavailable_refusal"
	)

	_remove_tree(base)
	_report_export()


## Deterministic clipboard seam for the headless smoke.
func _inject_clipboard(text: String) -> Dictionary:
	_injected_clipboard_text = text
	return {"clipboard": true, "written": true, "reason": ""}


func _report_export() -> void:
	var parts: Array[String] = []
	for key in [
		"copy", "export", "full", "escape", "absent", "empty", "bounds",
		"focus", "pad", "i18n", "readonly",
	]:
		parts.append("%s=%d" % [key, 1 if bool(_export_flags.get(key, true)) else 0])
	print("SETTLEMENT_EDITOR_EXPORT status=%s checks=%d %s" % [
		"ok" if _export_failures.is_empty() else "failed",
		_export_checks,
		" ".join(parts),
	])
	if _export_failures.is_empty():
		get_tree().quit(0)
		return
	for failure in _export_failures:
		print("SETTLEMENT_EDITOR_EXPORT_FAIL %s" % failure)
	get_tree().quit(1)


func _pseudo_text(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var body := ""
	var index := 0
	while index < text.length():
		var character := text.substr(index, 1)
		if character == "{":
			var end := text.find("}", index)
			if end >= 0:
				body += text.substr(index, end - index + 1)
				index = end + 1
				continue
		body += str(accents.get(character, character))
		index += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _run_smoke() -> void:
	print("SETTLEMENT_EDITOR_SMOKE start seed=%s" % _i18n.format_int(_seed))
	_reset_session(true)
	print("SETTLEMENT_EDITOR_UI locale=%s title=%s state=%s" % [
		_i18n.locale(), _title_label.text, _state_label.text
	])

	var empty: Dictionary = _core.settlements()
	_check(
		"empty",
		bool(empty.get("ok", false))
			and not bool(empty.get("open", true))
			and int(empty.get("count", -1)) == 0
			and str(empty.get("checksum", "")) == "0000000000000000"
	)

	_smoke_player_registry()

	# --- Fixture: one unowned, one claimed by player 1. ---
	var alpha := _found("Smoke Commons", 0, 0, 256)
	_expect_ok("found_alpha", alpha)
	_select(1)
	var beta := _found("Smoke Keep", 1024, 0, 256)
	_expect_ok("found_beta", beta)

	var claimed := _claim(2, 1)
	_expect_ok("claim_beta_p1", claimed)
	var beta_record := _fresh_record(2)
	_check(
		"claim_revision",
		int(beta_record.get("membership_revision", -1)) == 1
			and bool(beta_record.get("owned", false))
			and int(beta_record.get("owner_id", 0)) == 1
	)
	_check("alpha_unowned", not bool(_fresh_record(1).get("owned", true)))

	_expect_ok("invite_p2_manager", _invite(2, 2, "manager"))
	_expect_ok("invite_p3_builder", _invite(2, 3, "builder"))
	var members := _fresh_record(2)
	_check(
		"members_after_invite",
		_members_text(members) == "1:owner, 2:manager, 3:builder"
			and int(members.get("membership_revision", -1)) == 3
	)

	_expect_ok("rename_beta", _rename(2, "Smoke Keep Renamed"))
	_expect_ok("set_tax_beta", _set_tax(2, 12))
	_check(
		"tax_without_revision_bump",
		int(_fresh_record(2).get("membership_revision", -1)) == 4
			and int(_fresh_record(2).get("tax_rate", -1)) == 12
	)

	_expect_ok("transfer_beta_p2", _transfer(2, 2))
	_check(
		"transfer_demotes_previous_owner",
		_members_text(_fresh_record(2)) == "1:manager, 2:owner, 3:builder"
			and int(_fresh_record(2).get("owner_id", 0)) == 2
	)

	_expect_ok("set_role_p3_member", _set_role(2, 3, "member"))
	_expect_ok("remove_p3", _remove_member(2, 3))
	_check(
		"members_after_remove",
		_members_text(_fresh_record(2)) == "1:manager, 2:owner"
	)

	_expect_ok("transfer_beta_p3", _transfer(2, 3))

	# --- Rejections; none may mutate the store. ---
	var revision_before := _revision_of(2)
	var checksum_before := str(_core.settlements().get("checksum", ""))
	_expect_error("claim_already_owned", _claim(2, 4), "settlement.already_owned")
	_expect_error("rename_unowned", _rename(1, "Nope"), "settlement.unowned")
	_expect_error(
		"claim_player_zero",
		_core.settlement_claim(2, 0, _revision_of(2)),
		"invalid_player_id"
	)
	# A stale revision is supplied directly: `_rename` always re-reads.
	_expect_error(
		"stale_revision",
		_core.settlement_rename(2, "Stale", 1),
		"settlement.revision_conflict"
	)
	_expect_error(
		"owner_role_rejected",
		_invite(2, 4, "owner"),
		"settlement.role_invalid"
	)
	_expect_error(
		"remove_owner_rejected",
		_remove_member(2, 3),
		"settlement.owner_required"
	)
	_check(
		"rejections_leave_store_unchanged",
		_revision_of(2) == revision_before
			and str(_core.settlements().get("checksum", "")) == checksum_before
	)

	var final_record := _fresh_record(2)
	print(
		"SETTLEMENT_EDITOR_STATE count=%s id=2 owned=%s owner=%s revision=%s tax=%s members=%s" % [
			_i18n.format_int(_settlements.size()),
			"1" if bool(final_record.get("owned", false)) else "0",
			_owner_marker(final_record),
			_i18n.format_int(int(final_record.get("membership_revision", 0))),
			_i18n.format_int(int(final_record.get("tax_rate", 0))),
			_members_text(final_record),
		]
	)
	print(
		"SETTLEMENT_EDITOR_UNOWNED id=1 owned=%s owner=%s revision=%s" % [
			"1" if bool(_fresh_record(1).get("owned", false)) else "0",
			_owner_marker(_fresh_record(1)),
			_i18n.format_int(int(_fresh_record(1).get("membership_revision", 0))),
		]
	)

	# --- Release probe on a throwaway owned settlement. The first press only
	# arms the record; the second clears owner + members and bumps revision. ---
	var release_found := _found("Release Keep", 0, -1024, 256)
	_expect_ok("release_probe_found", release_found)
	var release_id := int(release_found.get("settlement", {}).get("id", -1))
	_expect_ok("release_probe_claim", _claim(release_id, 1))
	_expect_ok("release_probe_invite", _invite(release_id, 2, "manager"))
	var release_revision := _revision_of(release_id)
	var release_members := _members_text(_fresh_record(release_id))
	_expect_error("release_arm", _release(release_id, false), "confirm_required")
	_check(
		"release_arm_unchanged",
		_revision_of(release_id) == release_revision
			and _members_text(_fresh_record(release_id)) == release_members
	)
	var released := _release(release_id, true)
	_check("release_confirm", bool(released.get("ok", false)))
	var released_record := _fresh_record(release_id)
	_check(
		"release_clears_owner_and_members",
		not bool(released_record.get("owned", false))
			and released_record.get("owner_id", null) == null
			and _members_text(released_record) == _members_text({})
			and int(released_record.get("membership_revision", 0)) == release_revision + 1
	)
	_expect_error("release_repeat", _release(release_id, true), "settlement.unowned")
	print(
		"SETTLEMENT_EDITOR_RELEASE phase=arm code=confirm_required revision=%s members=%s" % [
			_i18n.format_int(release_revision), release_members
		]
	)
	print(
		"SETTLEMENT_EDITOR_RELEASE phase=confirm owned=%s owner=%s members=%s revision=%s checksum=%s" % [
			"1" if bool(released_record.get("owned", false)) else "0",
			_owner_marker(released_record),
			_members_text(released_record),
			_i18n.format_int(int(released_record.get("membership_revision", 0))),
			_checksum,
		]
	)
	print(
		"SETTLEMENT_EDITOR_RELEASE phase=repeat code=settlement.unowned revision=%s" % (
			_i18n.format_int(int(_fresh_record(release_id).get("membership_revision", 0)))
		)
	)

	# --- Name-based invite path on a throwaway settlement. The main fixture
	# markers and checksum above stay pinned; this probe proves that `P` set
	# the pending id and `_on_invite_pressed` used that id. ---
	var main_checksum := _checksum
	var probe_found := _found("Registry Probe", 0, 1024, 256)
	_expect_ok("registry_probe_found", probe_found)
	var probe_id := int(probe_found.get("settlement", {}).get("id", -1))
	_expect_ok("registry_probe_claim", _claim(probe_id, 1))
	_select(probe_id)
	_target_player_id = 1
	_target_player_name = "Mayor"
	_refresh_target_label()
	var invite_target := _cycle_target()
	_check(
		"target_before_registry_invite",
		invite_target == 2 and _target_player_name == "Builder"
	)
	_on_invite_pressed()
	var probe_record := _fresh_record(probe_id)
	print("SETTLEMENT_EDITOR_INVITE settlement=%s target=2 name=Builder members=%s" % [
		_i18n.format_int(probe_id), _members_text(probe_record)
	])
	_check(
		"invite_uses_selected_name_id",
		_members_text(probe_record) == "1:owner, 2:manager"
			and int(probe_record.get("membership_revision", -1)) == 2
	)

	# --- Client-side paging over a 23-record fixture (8 per page). Runs last so
	# the pinned two-settlement state, release, and registry markers above are
	# unaffected; `main_checksum` is captured before the throwaway probes. ---
	_smoke_paging()

	# Read-only screen-reader audit and the gamepad focus walk. Both use their
	# own counters, so `SETTLEMENT_EDITOR status=ok actions=56` is unchanged.
	_run_a11y_checks()
	_run_gamepad_checks()

	if _failures > 0:
		print("SETTLEMENT_EDITOR status=failed actions=%s failures=%s checksum=%s" % [
			_i18n.format_int(_actions),
			_i18n.format_int(_failures),
			main_checksum,
		])
		get_tree().quit(1)
		return
	print("SETTLEMENT_EDITOR status=ok actions=%s checksum=%s" % [
		_i18n.format_int(_actions), main_checksum
	])
	get_tree().quit(0)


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
	_title_label.text = _i18n.t("base.ui.settlement_editor.title")
	_title_label.add_theme_font_size_override("font_size", 30)
	root.add_child(_title_label)

	var subtitle := Label.new()
	subtitle.text = _i18n.t("base.ui.settlement_editor.subtitle")
	subtitle.add_theme_color_override("font_color", MUTED_COLOR)
	subtitle.add_theme_font_size_override("font_size", 14)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(subtitle)
	_subtitle_label = subtitle

	_list_panel = _build_list_panel()
	root.add_child(_list_panel)

	_columns = HBoxContainer.new()
	_columns.add_theme_constant_override("separation", 20)
	_columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_columns)
	_detail_panel = _build_detail_panel()
	_form_panel = _build_form_panel()
	_columns.add_child(_detail_panel)
	_columns.add_child(_form_panel)

	_build_export_bar(root)

	_message_label = Label.new()
	_message_label.text = _i18n.t("base.ui.settlement_editor.ready")
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_message_label)

	var help := Label.new()
	help.text = _i18n.t("base.ui.settlement_editor.help") + "\n" + \
		"PageUp/PageDown page · " + \
		"Players: N register · P cycle target · Shift+P set role · " + \
		"Shift+X release (modal) · Shift+N new session"
	help.add_theme_color_override("font_color", MUTED_COLOR)
	help.add_theme_font_size_override("font_size", 13)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(help)
	_help_label = help

	var footer := Label.new()
	footer.text = _i18n.t("base.ui.settlement_editor.footer")
	footer.add_theme_color_override("font_color", MUTED_COLOR)
	footer.add_theme_font_size_override("font_size", 12)
	root.add_child(footer)
	_footer_label = footer

	_device_label = Label.new()
	_device_label.text = _i18n.t("base.ui.settlement_editor.gamepad.keyboard")
	_device_label.add_theme_color_override("font_color", MUTED_COLOR)
	_device_label.add_theme_font_size_override("font_size", 12)
	_device_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_device_label)

	_build_release_modal()
	_focus_ring = _build_focus_ring()
	_refresh_accessibility()
	_sync_focus_ring()


func _build_list_panel() -> Control:
	var panel := VBoxContainer.new()
	panel.custom_minimum_size = Vector2(620, 220)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_constant_override("separation", 6)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 8)
	panel.add_child(toolbar)

	var seed_label := Label.new()
	seed_label.text = _i18n.t("base.ui.settlement_editor.seed", {
		"seed": _i18n.format_int(DEFAULT_SEED),
	})
	seed_label.add_theme_color_override("font_color", MUTED_COLOR)
	toolbar.add_child(seed_label)

	toolbar.add_child(_toolbar_button("found", "%s (F)" % _i18n.t(
		"base.ui.settlement_editor.action.found"
	), _on_found_pressed))
	toolbar.add_child(_toolbar_button("fixture", _i18n.t(
		"base.ui.settlement_editor.button.fixture"
	), _on_fixture_pressed))
	toolbar.add_child(_toolbar_button("refresh", _i18n.t(
		"base.ui.settlement_editor.button.refresh"
	), _on_refresh_pressed))
	toolbar.add_child(_toolbar_button("new_session", _i18n.t(
		"base.ui.settlement_editor.button.new_session"
	), _on_new_session_pressed))

	_state_label = Label.new()
	_state_label.add_theme_color_override("font_color", TEXT_COLOR)
	panel.add_child(_state_label)

	var registry_row := HBoxContainer.new()
	registry_row.add_theme_constant_override("separation", 18)
	panel.add_child(registry_row)
	_roster_label = Label.new()
	_roster_label.add_theme_color_override("font_color", TEXT_COLOR)
	registry_row.add_child(_roster_label)
	_target_label = Label.new()
	_target_label.add_theme_color_override("font_color", MUTED_COLOR)
	registry_row.add_child(_target_label)

	var paging_row := HBoxContainer.new()
	paging_row.add_theme_constant_override("separation", 8)
	panel.add_child(paging_row)
	_page_prev = _button(_i18n.t("base.ui.settlement_editor.button.prev_page"),
		_on_page_prev_pressed)
	_page_prev.visible = false
	paging_row.add_child(_page_prev)
	_page_label = Label.new()
	_page_label.add_theme_color_override("font_color", MUTED_COLOR)
	_page_label.visible = false
	paging_row.add_child(_page_label)
	_page_next = _button(_i18n.t("base.ui.settlement_editor.button.next_page"),
		_on_page_next_pressed)
	_page_next.visible = false
	paging_row.add_child(_page_next)

	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0, 180)
	_list.item_selected.connect(_on_list_selected)
	panel.add_child(_list)
	return panel


## Read-only Copy / Export TSV row plus the visible polite status line.
func _build_export_bar(parent: Control) -> void:
	_export_bar = HBoxContainer.new()
	_export_bar.add_theme_constant_override("separation", 8)
	parent.add_child(_export_bar)
	_copy_button = _button(
		_i18n.t("base.ui.settlement_editor.export.copy"),
		_on_export_action_pressed.bind("copy")
	)
	_export_buttons["copy"] = _copy_button
	_export_bar.add_child(_copy_button)
	_export_button = _button(
		_i18n.t("base.ui.settlement_editor.export.export"),
		_on_export_action_pressed.bind("export")
	)
	_export_buttons["export"] = _export_button
	_export_bar.add_child(_export_button)
	_status_label = Label.new()
	_status_label.text = _i18n.t("base.ui.settlement_editor.export.idle")
	_status_text = _status_label.text
	_status_label.add_theme_color_override("font_color", MUTED_COLOR)
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.accessibility_live = A11Y_LIVE_POLITE
	_export_bar.add_child(_status_label)


func _build_detail_panel() -> Control:
	var panel := VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_constant_override("separation", 6)

	var title := Label.new()
	title.text = _i18n.t("base.ui.settlement_editor.selected_record")
	title.add_theme_font_size_override("font_size", 20)
	panel.add_child(title)
	_detail_title = title

	_detail_label = Label.new()
	_detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(_detail_label)
	return panel


func _build_form_panel() -> Control:
	var panel := VBoxContainer.new()
	panel.custom_minimum_size = Vector2(420, 0)
	panel.add_theme_constant_override("separation", 8)

	_form_title = Label.new()
	_form_title.text = _i18n.t("base.ui.settlement_editor.no_selection")
	_form_title.add_theme_font_size_override("font_size", 20)
	panel.add_child(_form_title)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	panel.add_child(grid)

	grid.add_child(_label(_i18n.t("base.ui.settlement_editor.label.name")))
	_name_edit = LineEdit.new()
	_name_edit.text = DEFAULT_NAME
	_name_edit.custom_minimum_size = Vector2(240, 0)
	grid.add_child(_name_edit)

	grid.add_child(_label(_i18n.t("base.ui.settlement_editor.label.center_x")))
	_x_spin = _spin(-1000000, 1000000, 0)
	grid.add_child(_x_spin)

	grid.add_child(_label(_i18n.t("base.ui.settlement_editor.label.center_z")))
	_z_spin = _spin(-1000000, 1000000, 0)
	grid.add_child(_z_spin)

	grid.add_child(_label(_i18n.t("base.ui.settlement_editor.label.radius_m")))
	_radius_spin = _spin(MIN_RADIUS_M, MAX_RADIUS_M, DEFAULT_RADIUS_M)
	grid.add_child(_radius_spin)

	grid.add_child(_label(_i18n.t("base.ui.settlement_editor.label.player_id")))
	_player_spin = _spin(1, MAX_PLAYER_ID, 1)
	grid.add_child(_player_spin)

	grid.add_child(_label(_i18n.t("base.ui.settlement_editor.label.role")))
	_role_option = OptionButton.new()
	for role in ROLES:
		_role_option.add_item(role)
	grid.add_child(_role_option)

	grid.add_child(_label(_i18n.t("base.ui.settlement_editor.label.tax_percent")))
	_tax_spin = _spin(0, MAX_TAX_RATE, 0)
	grid.add_child(_tax_spin)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	panel.add_child(actions)
	actions.add_child(_action_button("claim", "%s (C)" % _i18n.t(
		"base.ui.settlement_editor.action.claim"
	), _on_claim_pressed))
	actions.add_child(_action_button("rename", "%s (R)" % _i18n.t(
		"base.ui.settlement_editor.action.rename"
	), _on_rename_pressed))
	actions.add_child(_action_button("transfer", "%s (T)" % _i18n.t(
		"base.ui.settlement_editor.action.transfer"
	), _on_transfer_pressed))

	var actions_two := HBoxContainer.new()
	actions_two.add_theme_constant_override("separation", 6)
	panel.add_child(actions_two)
	actions_two.add_child(_action_button("invite", "%s (I)" % _i18n.t(
		"base.ui.settlement_editor.action.invite"
	), _on_invite_pressed))
	actions_two.add_child(_action_button("set_role", "%s (P)" % _i18n.t(
		"base.ui.settlement_editor.action.set_role"
	), _on_set_role_pressed))
	actions_two.add_child(_action_button("remove_member", "%s (X)" % _i18n.t(
		"base.ui.settlement_editor.action.remove_member"
	), _on_remove_member_pressed))
	actions_two.add_child(_action_button("set_tax", "%s (M)" % _i18n.t(
		"base.ui.settlement_editor.action.set_tax"
	), _on_set_tax_pressed))

	var actions_three := HBoxContainer.new()
	actions_three.add_theme_constant_override("separation", 6)
	panel.add_child(actions_three)
	actions_three.add_child(_action_button("release", "%s (Shift+X)" % _i18n.t(
		"base.ui.settlement_editor.button.release"
	), _on_release_pressed))

	var registry_actions := HBoxContainer.new()
	registry_actions.add_theme_constant_override("separation", 6)
	panel.add_child(registry_actions)
	registry_actions.add_child(_action_button(
		"register_player",
		"%s (N)" % _i18n.t("base.ui.settlement_editor.button.register_player"),
		_on_register_player_pressed
	))
	registry_actions.add_child(_action_button(
		"cycle_target",
		"%s (P)" % _i18n.t("base.ui.settlement_editor.button.next_target"),
		_on_cycle_target_pressed
	))

	var note := Label.new()
	note.text = _i18n.t("base.ui.settlement_editor.note")
	note.add_theme_color_override("font_color", MUTED_COLOR)
	note.add_theme_font_size_override("font_size", 12)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(note)
	return panel


func _button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(callback)
	return button


func _toolbar_button(id: String, text: String, callback: Callable) -> Button:
	var button := _button(text, callback)
	_toolbar_buttons[id] = button
	return button


func _action_button(id: String, text: String, callback: Callable) -> Button:
	var button := _button(text, callback)
	_action_buttons[id] = button
	return button


func _on_page_prev_pressed() -> void:
	_focus_group = "paging"
	_focus_paging = 0
	_page_by(-1)


func _on_page_next_pressed() -> void:
	_focus_group = "paging"
	_focus_paging = 1
	_page_by(1)


## Dimmed, centered confirmation surface. Its controls are labelled before the
## modal ever opens so screen readers always have a name and description.
func _build_release_modal() -> void:
	_modal_dim = ColorRect.new()
	_modal_dim.color = Color(0.02, 0.025, 0.035, 0.72)
	_modal_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_dim.visible = false
	add_child(_modal_dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal_dim.add_child(center)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.105, 0.13)
	style.border_color = Color(0.30, 0.36, 0.45)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(18)
	panel.add_theme_stylebox_override("panel", style)
	panel.custom_minimum_size = Vector2(420, 0)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	_modal_title = Label.new()
	_modal_title.add_theme_font_size_override("font_size", 22)
	box.add_child(_modal_title)

	_modal_body = Label.new()
	_modal_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_modal_body)

	_modal_error = Label.new()
	_modal_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_modal_error.add_theme_color_override("font_color", ERROR_COLOR)
	box.add_child(_modal_error)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(buttons)
	_modal_cancel = _button(_i18n.t("base.ui.settlement_editor.release.cancel"),
		_close_release_modal)
	buttons.add_child(_modal_cancel)
	_modal_confirm = _button(_i18n.t("base.ui.settlement_editor.button.release"),
		_confirm_release_modal)
	buttons.add_child(_modal_confirm)


## Border-only overlay that marks the logical gamepad focus target.
func _build_focus_ring() -> Panel:
	var ring := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0)
	style.border_color = Color(0.40, 0.78, 1.0)
	style.set_border_width_all(2)
	style.set_corner_radius_all(3)
	ring.add_theme_stylebox_override("panel", style)
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ring.visible = false
	add_child(ring)
	return ring


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label


func _spin(minimum: int, maximum: int, value: int) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = 1
	spin.value = value
	spin.custom_minimum_size = Vector2(140, 0)
	return spin
