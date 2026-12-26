extends Control

## Standalone mod/pack manager panel with a local single-player selection.
##
## This page is deliberately outside the world scene and the in-game dashboard.
## By default it consumes `TownsmithCore.content_packs_json(dir)`:
##
##   {"status":"ok","format_version":1,
##    "order":["copper:age","example:copper_age"],
##    "packs":[{"id":"copper:age","version":"0.1.0","namespace":"copper",
##              "requires":[],"provides":["copper:demo"],
##              "path":"content/mods/copper-age"}],
##    "errors":[]}
##
## `--mods-dir <path>` selects the directory passed to the bridge (default
## `content/mods`). `--mods-json <path>` reads a fixture payload instead, which
## is also the fallback when the bridge class is not registered. A relative
## `--mods-dir` resolves from the process working directory; the smoke passes
## an absolute path. The panel prints one source marker per smoke run so a
## caller can tell which path produced the rows.
##
## `order` is authoritative for display: the rows render exactly that sequence
## and never iterate the `packs` array for display order. A pack may carry
## `status` (`ok`/`error`) and `message`; those messages and the top-level
## `errors` array are shown in the error section. A bridge error envelope
## (`{"status":"error","code":"content.*","message":"..."}`) is shown as the
## load error without inventing pack rows.
##
## Single-player selection (D-034):
##
## - Every row is a focusable enable/disable toggle. The local choice is stored
##   at `user://mods.cfg` as `[packs] enabled="id1,id2"` (trimmed, deduped, in
##   discovered order) by **Save selection**. **Reset to all** re-enables every
##   discovered pack and writes the file.
## - A missing file means all discovered packs are enabled. An unknown id in
##   the file is ignored with a warning line; it is never a crash.
## - Rows keep the discovered order. There are no reordering controls.
## - The applied set is the enabled subset of the resolved order. The bridge is
##   still called once with the full directory; the filter is local because the
##   bridge pack-list API has no `enabled` parameter. `--mods-json` fixtures use
##   the same path.
## - **Multiplayer stays server-authoritative.** The footer and the title's
##   accessibility description state that the server owns order and selection;
##   this file is only read by a local single-player session.
##
## A saved world records one D-034 pack identity. Before a world is opened,
## `Refuse world save` compares that identity with the active selection and
## shows the existing content-mismatch overlay with the missing/extra pack ids
## when it differs. It never edits the save.
##
## Run:
##   godot --path godot res://mod_manager.tscn -- --mods-dir content/mods
##   godot --path godot res://mod_manager.tscn -- --mods-json /abs/packs.json
##   godot --headless --path godot res://mod_manager.tscn -- --smoke \
##       --mods-dir /abs/content/mods --mods-cfg /tmp/mods.cfg
##
## Headless markers (one each):
##   MOD_MANAGER_SOURCE source=bridge packs=2
##   MOD_MANAGER status=ok packs=2 order=copper:age,example:copper_age errors=0
##   MOD_MANAGER_A11Y status=ok checks=<n>
##   MOD_MANAGER_EMPTY status=ok
##
## `--smoke` also proves the deterministic focus model (Up/Down/Enter/Escape),
## the focus ring, and the screen-reader contract. Strings are English-only
## developer text for now; pack ids, versions, paths, error text, and bridge
## codes stay verbatim.
##
## For RTL locales (docs/16 §11c) the full-rect root mirrors through
## `UiDirection.apply_root()` on startup and on `WorldI18n.locale_changed`:
## columns, toolbar/footer rows, pack rows, buttons, status, and error sections
## mirror while pack ids/versions/namespaces, paths, and config values stay
## LTR-readable. EN/DE/neutral locales stay LTR and restore exact geometry.

const WorldI18n = preload("res://world_i18n.gd")
const ModSelection = preload("res://mod_selection.gd")
const LivePackSelection = preload("res://live_pack_selection.gd")
const MenuSettings = preload("res://menu_settings.gd")
const ContentMismatchScene = preload("res://content_mismatch_screen.tscn")
const UiDirection = preload("res://ui_direction.gd")
## The shared design system (docs/13 §7). The panel is Control-rooted, so the
## UiTheme autoload already reaches it; these aliases let the explicit chrome
## overrides below use the same tokens instead of a second local palette.
const Design = preload("res://ui_theme.gd")

const DEFAULT_PAYLOAD := "res://tests/mod_manager/packs.json"
const DEFAULT_MODS_DIR := "content/mods"
const CONTENT_BROWSER_SCENE := "res://content_browser.tscn"
const BRIDGE_CLASS := "TownsmithCore"
const SUPPORTED_FORMAT := 1

## Semantic tones (docs/13 §7): success for a healthy status, danger for
## load/selection failures, muted for secondary copy, and the primary text tone.
## They are role names, not captured colours, so a live theme switch re-resolves
## every label that uses them.
const OK_ROLE := "success"
const ERROR_ROLE := "danger"
const MUTED_ROLE := "text_muted"
const TEXT_ROLE := "text"

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). The pack list and focus line are polite; the error
## list is assertive while it contains errors, and the footer status is
## assertive only for a load failure.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

const MAX_A11Y_DESCRIPTION := 200
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "mod_detail.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
const MAX_DETAIL_STATUS := 160
const NOT_AVAILABLE := "—"

## Deterministic focus/navigation actions. Up/Down step the pack selection in
## the payload's `order` sequence with wrap, Left/Right walk the focus ring,
## Enter toggles the focused pack (or presses the focused control), and Escape
## returns to the pack list. S saves the selection and R resets it to all; the
## pad uses Y/X for the same two actions. The ring also reaches the
## manifest-detail and full-selection Copy/Export TSV actions.
const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
]
const EXTRA_ACTIONS := [
	"save_selection",
	"reset_selection",
	"copy_detail",
	"export_detail",
	"copy_selection",
	"export_selection",
	"focus_next",
	"focus_prev",
]
const STICK_DEADZONE := 0.5
const GAMEPAD_FOCUS_RING := [
	"search", "clear", "list", "copy", "export", "errors",
	"copy_selection", "export_selection", "reload",
	"live_pack", "live_apply", "live_cancel", "open_browser",
]

var smoke_mode := false

var _i18n
var _payload_path := DEFAULT_PAYLOAD
var _resolved_path := ""
## Path for the persisted single-player selection; `user://mods.cfg` by default.
## `--mods-cfg` overrides it so smokes never touch the player's real file.
var _config_path := ModSelection.CONFIG_PATH
var _load_error := ""
## Extra human-readable detail for a bridge error envelope. Empty otherwise.
var _load_detail := ""
## `bridge` when rows come from `content_packs_json`, `fixture` otherwise.
var _source := "fixture"
## True when `--mods-json` was passed explicitly; it outranks the bridge.
var _payload_explicit := false
## Raw `--mods-dir` value; blank means `DEFAULT_MODS_DIR`.
var _mods_dir := ""
## True when the bridge class (or its `content_packs_json` method) is missing
## and the fixture payload is in use.
var _bridge_unavailable := false
## One `TownsmithCore` instance while the bridge source is active.
var _core = null
var _format_version := 0
var _raw_pack_count := 0
var _order: Array = []
var _ordered_packs: Array = []
var _errors: Array = []
var _selected_index := 0
var _message_is_error := false

## Enabled ids, always a subset of `_order` in discovered order.
var _enabled_ids: Array = []
## Enabled ids present in `_ordered_packs`, in discovered order: what a local
## single-player session would pass to the content loader.
var _applied_ids: Array = []
## True when `user://mods.cfg` existed and carried `[packs] enabled`.
var _selection_configured := false
## Human-readable selection warnings, folded into `_errors` on load.
var _selection_warnings: Array = []
## The last world-save refusal result, if any. Smoke/diagnostic access only.
var _world_refusal: Dictionary = {}
## Pending "disable this required pack and its dependents" prompt.
## `{"id": ..., "dependents": [...], "closure": [...]}` while waiting.
var _pending_disable: Dictionary = {}
## Smoke child instances set this so the panel builds its UI without starting a
## nested `--smoke` run.
var _suppress_smoke := false

## Whether the last handled navigation came from a gamepad action.
var _gamepad_active := false
## Last accepted navigation action name. Diagnostic only.
var _last_action := ""
## Logical focus target: one `GAMEPAD_FOCUS_RING` entry.
var _focus := "list"
var _stick_held := false

## Presentation-only pack filter query text. Filtering never changes the enabled
## set, persisted mods.cfg selection, closure resolution, or refusal logic.
var _filter_text := ""
var _syncing_filter := false
## Ordered-pack indices matching the current query, in original `order`.
var _visible_indices: Array = []

var _title_label: Label
var _subtitle_label: Label
var _path_label: Label
var _search_edit: LineEdit
var _clear_button: Button
var _filter_status: Label
var _no_match_label: Label
var _reload_button: Button
var _save_button: Button
var _reset_button: Button
var _check_button: Button
var _check_path := ""
var _focus_label: Label
var _state_label: Label
var _rows_box: VBoxContainer
var _rows: Array = []
var _detail_title: Label
var _detail_id: Label
var _detail_version: Label
var _detail_namespace: Label
var _detail_requires: Label
var _detail_provides: Label
var _detail_path: Label
var _detail_status: Label
var _detail_action_row: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _detail_status_label: Label
var _detail_status_text := ""
var _selection_copy_button: Button
var _selection_export_button: Button
var _selection_status_label: Label
var _selection_status_text := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _copy_requests := 0
var _export_requests := 0
var _selection_copy_requests := 0
var _selection_export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_selection_copied_text := ""
var _last_selection_exported_text := ""
var _last_selection_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _last_selection_copy_result: Dictionary = {}
var _last_selection_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _errors_title: Label
var _errors_list: ItemList
var _footer_label: Label
var _message_label: Label
## Live-pack single-selection state (Wave 105). The catalog is read-only via
## `content_live_packs_json`; the profile-local selection persists in the
## active profile's settings file under `[live_pack]`.
var _live_config_path := ""
var _live_mods_dir := ""
var _live_catalog_error := ""
var _live_catalog_message := ""
var _live_catalog_entries: Array = []
var _live_catalog_truncated := false
var _live_catalog_omitted := 0
var _live_bridge_available := false
var _live_persisted_id := ""
var _live_persisted_dir := ""
var _live_persisted_configured := false
var _live_persisted_error := ""
var _live_staged_id := ""
var _live_staged_dir := ""
var _live_applied_id := ""
var _live_applied_error := ""
var _live_focus_index := 0
var _live_apply_requests := 0
var _live_apply_ok := false
var _live_last_result: Dictionary = {}
var _live_status_text := ""
var _live_status_is_error := false
var _live_panel: PanelContainer
var _live_title: Label
var _live_hint: Label
var _live_catalog_label: Label
var _live_rows_box: VBoxContainer
var _live_rows: Array = []
var _live_row_ids: Array = []
var _live_row_entries: Array = []
var _live_preview_title: Label
var _live_preview_label: Label
var _live_applied_title: Label
var _live_applied_label: Label
var _live_actions: VBoxContainer
var _live_apply_button: Button
var _live_cancel_button: Button
var _open_browser_button: Button
var _browser_launch_callback: Callable = Callable()
var _browser_launch_requests := 0
var _last_browser_launch := ""
var _live_status_label: Label


func _ready() -> void:
	_parse_args()
	_choose_source()
	var locale := "en" if smoke_mode else ""
	_i18n = WorldI18n.new(locale)
	_build_ui()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	_load_payload()
	_load_live_pack_state()
	_rebuild_live_rows()
	_render()
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	if not _load_error.is_empty():
		var detail := _load_error
		if not _load_detail.is_empty():
			detail += ": " + _load_detail
		_set_message("Cannot read payload (%s)." % detail, true)
	elif _bridge_unavailable:
		_set_message("Bridge unavailable; using fixture payload.", false)
	elif _source == "bridge":
		_set_message("Pack list loaded from the content bridge.", false)
	elif _raw_pack_count == 0 and _order.is_empty():
		_set_message("No packs in this payload.", false)
	else:
		_set_message("Pack payload loaded.", false)
	if not _check_path.is_empty():
		check_world_save(_check_path)
	if smoke_mode and not _suppress_smoke:
		_run_smoke()


# --- Live theme roles -------------------------------------------------------
## Every hand-applied design token records its semantic role here and is
## re-resolved after a live Dark/Light/High contrast switch (docs/13 §7.1,
## docs/102 §4). The panel is Control-rooted, so the root theme still supplies
## defaults; these roles keep the explicit overrides in step with it. Visual
## only: no text, layout, focus, or behavior changes.

## Re-resolve every recorded role from the active theme mode.
func apply_theme() -> void:
	Design.replay_roles(self)


## Apply a palette token and remember it for replay.
func _theme_color(control: Control, item: StringName, role: String) -> void:
	Design.set_color_role(control, item, role)


## Apply the shared panel body chrome as a replayable style role.
func _apply_panel_chrome(panel: PanelContainer) -> void:
	if panel == null:
		return
	Design.set_style_role(panel, &"panel", func() -> StyleBox: return Design.panel_body_style())


## Configure a child instance before it enters the tree. `suppress_smoke` keeps
## the panel from starting its own `--smoke` run when the mod-selection smoke is
## the contract under test; `config_path` points the selection file at an
## isolated temp path.
func configure(
	suppress_smoke: bool, config_path: String = "", live_config_path: String = ""
) -> void:
	_suppress_smoke = suppress_smoke
	if not config_path.is_empty():
		_config_path = config_path
	if not live_config_path.is_empty():
		_live_config_path = live_config_path


## Active layout direction ("ltr"/"rtl") for panel mirroring (docs/16 §11c).
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Switch the display locale for direction/formatting. Developer-only labels
## stay English (GD-03); pack ids, paths, and config values stay verbatim.
func set_locale(locale: String) -> String:
	if _i18n == null:
		return "en"
	var resolved: String = _i18n.set_locale(locale)
	_apply_direction()
	return resolved


## Programmatic pack-filter query text (presentation only). Mirrors the search
## field and applies the same visible-row update as typed input.
func set_filter_text(text: String) -> void:
	_filter_text = text.substr(0, 64)
	_sync_search_field()
	_apply_filter_change()

func filter_text() -> String:
	return _filter_text

func filter_query() -> String:
	return _normalized_filter_query()

func filter_active() -> bool:
	return not _normalized_filter_query().is_empty()

func filter_tokens() -> Array:
	return _normalized_filter_tokens()

func visible_pack_ids() -> Array:
	var ids: Array = []
	for index in _visible_indices:
		if index >= 0 and index < _ordered_packs.size():
			ids.append(str((_ordered_packs[index] as Dictionary).get("id", "")))
	return ids

func visible_count() -> int:
	return _visible_indices.size()

func filter_status_text() -> String:
	return _filter_status.text if _filter_status != null else ""

func no_match_visible() -> bool:
	return _no_match_label != null and _no_match_label.visible

func search_node() -> LineEdit:
	return _search_edit

func clear_button() -> Button:
	return _clear_button

func clear_filter() -> bool:
	var changed := not _filter_text.is_empty()
	_filter_text = ""
	_sync_search_field()
	_apply_filter_change()
	if changed:
		_set_message("Filter cleared; showing all packs.", false)
	return changed


## Mirror/unmirror the standalone mod-manager root for `direction`. Columns,
## toolbar/footer rows, pack rows, buttons, status, and error sections inherit
## `layout_direction` and mirror as a unit. Pack ids/versions/namespaces, paths,
## and config strings keep LTR text/layout so they remain readable verbatim.
func apply_direction(direction: String) -> void:
	var normalized := UiDirection.normalize(direction)
	UiDirection.apply_root(self, normalized)
	_apply_value_direction()
	for child in get_children():
		if child is Control and child.has_method("apply_direction"):
			child.apply_direction(normalized)


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _on_locale_changed(_locale: String) -> void:
	_apply_direction()
	_refresh_selection_texts()
	_refresh_live_pack_texts()


func _refresh_selection_texts() -> void:
	if _selection_copy_button != null:
		_selection_copy_button.text = _i18n.t("base.ui.mod_selection.export.copy")
	if _selection_export_button != null:
		_selection_export_button.text = _i18n.t("base.ui.mod_selection.export.export")
	if _selection_status_label != null and _selection_status_text.is_empty():
		_selection_status_label.text = _i18n.t(
			"base.ui.mod_selection.export.a11y.live_idle"
		)


func _apply_value_direction() -> void:
	# Paths and selection config strings stay LTR even inside the mirrored root.
	UiDirection.apply_ltr_value(_path_label)
	# Data/status lines keep LTR text flow while their containers mirror.
	for control in [
		_detail_title, _detail_id, _detail_version, _detail_namespace,
		_detail_requires, _detail_provides, _detail_path, _detail_status,
		_copy_button, _export_button, _detail_status_label,
		_selection_copy_button, _selection_export_button, _selection_status_label,
		_state_label, _message_label, _errors_title, _focus_label,
		_search_edit, _filter_status, _no_match_label,
		_live_title, _live_hint, _live_catalog_label, _live_preview_title,
		_live_preview_label, _live_applied_title, _live_applied_label,
		_live_apply_button, _live_cancel_button, _open_browser_button,
		_live_status_label,
	]:
		if control is Control:
			(control as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for row in _rows:
		if row is Control and is_instance_valid(row):
			(row as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for row in _live_rows:
		if row is Control and is_instance_valid(row):
			(row as Control).text_direction = Control.TEXT_DIRECTION_LTR


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--smoke":
			smoke_mode = true
		elif arg == "--mods-json" and index + 1 < args.size():
			index += 1
			_payload_path = args[index]
			_payload_explicit = true
		elif arg == "--mods-dir" and index + 1 < args.size():
			index += 1
			_mods_dir = args[index]
		elif arg == "--mods-cfg" and index + 1 < args.size():
			index += 1
			_config_path = args[index]
		elif arg == "--live-pack-cfg" and index + 1 < args.size():
			index += 1
			_live_config_path = args[index]
		elif arg == "--check-world" and index + 1 < args.size():
			index += 1
			_check_path = args[index]
		index += 1


## Pick the payload source once. An explicit `--mods-json` always wins; without
## it the bridge is used unless the class is not registered, in which case the
## fixture payload keeps the panel and its smoke usable.
func _choose_source() -> void:
	_core = null
	if ClassDB.class_exists(BRIDGE_CLASS):
		var candidate = ClassDB.instantiate(BRIDGE_CLASS)
		if candidate != null:
			_core = candidate
	if _payload_explicit:
		_source = "fixture"
		return
	if _core == null:
		_source = "fixture"
		_payload_path = DEFAULT_PAYLOAD
		_bridge_unavailable = true
		return
	# A stale extension can register the class without the current bridge API
	# (GD-02). Probe the optional call once so `_ready` never crashes on it.
	if not _core.has_method("content_packs_json"):
		_core = null
		_source = "fixture"
		_payload_path = DEFAULT_PAYLOAD
		_bridge_unavailable = true
		return
	_source = "bridge"


func _bridge_dir() -> String:
	return _mods_dir if not _mods_dir.is_empty() else DEFAULT_MODS_DIR


# --- Payload -----------------------------------------------------------------

func _resolve_path(raw: String) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		return ""
	# `globalize_path` leaves an absolute path unchanged and resolves a
	# `res://`/`user://` path. The smoke passes an absolute fixture path.
	return ProjectSettings.globalize_path(trimmed)


func _reset_payload() -> void:
	_load_error = ""
	_load_detail = ""
	_format_version = 0
	_raw_pack_count = 0
	_order = []
	_ordered_packs = []
	_errors = []
	_selected_index = 0
	_enabled_ids = []
	_applied_ids = []
	_selection_configured = false
	_selection_warnings = []


func _load_payload() -> void:
	if _source == "bridge" and _core != null:
		_load_from_bridge()
		return
	_source = "fixture"
	_load_from_path()


## Read the read-only pack list straight from the content bridge. The bridge
## returns the same payload shape the fixture uses, plus a typed error envelope
## (`status:error` + `code:content.*` + `message`) that is shown as a load
## error rather than rendered as an empty pack list.
func _load_from_bridge() -> void:
	# Defensive guard: a stale extension that registers the class without the
	# bridge method (GD-02) falls back to the fixture payload instead of
	# raising a missing-method error out of `_ready`.
	if _core == null or not _core.has_method("content_packs_json"):
		_core = null
		_source = "fixture"
		_bridge_unavailable = true
		_payload_path = DEFAULT_PAYLOAD
		_load_from_path()
		return
	_reset_payload()
	_resolved_path = _resolve_mods_dir(_bridge_dir())
	if _resolved_path.is_empty():
		_load_error = "no_path"
		return
	var raw = _core.content_packs_json(_resolved_path)
	if not (raw is String):
		_load_error = "bridge_invalid_payload"
		return
	var parser := JSON.new()
	var parse_status := parser.parse(raw)
	if parse_status != OK:
		_load_error = "bridge_json_parse_%d" % parse_status
		return
	var data = parser.data
	if not (data is Dictionary):
		_load_error = "bridge_invalid_payload"
		return
	var payload: Dictionary = data
	if str(payload.get("status", "")).strip_edges() == "error":
		var code := str(payload.get("code", "")).strip_edges()
		_load_error = code if not code.is_empty() else "content.unknown"
		_load_detail = str(payload.get("message", "")).strip_edges()
		# Show the stable code/message in the read-only error section; never
		# invent pack rows for a failed discovery.
		_apply_payload({
			"format_version": SUPPORTED_FORMAT,
			"order": [],
			"packs": [],
			"errors": [{"code": _load_error, "message": _load_detail}],
		})
		return
	_apply_payload(payload)


## A relative directory is passed to the bridge unchanged; the bridge resolves
## it from the process working directory. `res://`/`user://` paths are made
## absolute first so the bridge never sees a Godot-only scheme.
func _resolve_mods_dir(raw: String) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		return ""
	if trimmed.begins_with("res://") or trimmed.begins_with("user://"):
		return ProjectSettings.globalize_path(trimmed)
	return trimmed


func _load_from_path() -> void:
	_reset_payload()
	_resolved_path = _resolve_path(_payload_path)
	if _resolved_path.is_empty():
		_load_error = "no_path"
		return
	if not FileAccess.file_exists(_resolved_path):
		_load_error = "missing_file"
		return
	var file := FileAccess.open(_resolved_path, FileAccess.READ)
	if file == null:
		_load_error = "open_error_%d" % FileAccess.get_open_error()
		return
	var text := file.get_as_text()
	file.close()
	var parser := JSON.new()
	var parse_status := parser.parse(text)
	if parse_status != OK:
		_load_error = "json_parse_%d" % parse_status
		return
	var data = parser.data
	if not (data is Dictionary):
		_load_error = "invalid_payload"
		return
	_apply_payload(data)


func _apply_payload(payload: Dictionary) -> void:
	var version = payload.get("format_version", null)
	if not (version is int or version is float):
		_load_error = "format_version"
		return
	_format_version = int(version)
	if _format_version != SUPPORTED_FORMAT:
		_load_error = "unsupported_format_%d" % _format_version
		return

	var raw_order = payload.get("order", null)
	var raw_packs = payload.get("packs", null)
	if not (raw_order is Array) or not (raw_packs is Array):
		_load_error = "invalid_payload"
		return
	_raw_pack_count = (raw_packs as Array).size()

	# Payload-level errors first, in payload order. These are data, not a
	# failure to read the payload; the panel still renders and reports them.
	var raw_errors = payload.get("errors", [])
	if raw_errors is Array:
		for value in raw_errors:
			_errors.append("Payload: %s" % _stringify_error(value))
	elif raw_errors != null:
		_errors.append("Payload errors field is not an array; ignored.")

	_order = []
	for value in raw_order:
		_order.append(str(value))

	var by_id := {}
	for pack_value in raw_packs:
		if not (pack_value is Dictionary):
			_errors.append("Ignored a pack entry that is not an object.")
			continue
		var pack: Dictionary = pack_value
		var id := str(pack.get("id", "")).strip_edges()
		if id.is_empty():
			_errors.append("Ignored a pack without an id.")
			continue
		if by_id.has(id):
			_errors.append("Duplicate pack id `%s`; the later entry is ignored." % id)
			continue
		by_id[id] = pack

	var seen_order := {}
	for id in _order:
		var ordered_id := str(id)
		if seen_order.has(ordered_id):
			_errors.append(
				"Duplicate id `%s` in load order; the later entry is ignored." % ordered_id
			)
			continue
		seen_order[ordered_id] = true
		if by_id.has(ordered_id):
			_ordered_packs.append(by_id[ordered_id])
		else:
			_ordered_packs.append({
				"id": ordered_id,
				"version": "",
				"namespace": "",
				"requires": [],
				"provides": [],
				"path": "",
				"status": "error",
				"message": "listed in load order but missing from packs",
				"_missing": true,
			})
			_errors.append(
				"`%s` is in load order but missing from packs." % ordered_id
			)

	# Packs absent from `order` are never displayed: the payload's order is
	# authoritative, and the panel does not invent a second ordering by
	# iterating the packs array.
	for pack_value in raw_packs:
		if not (pack_value is Dictionary):
			continue
		var pack: Dictionary = pack_value
		var id := str(pack.get("id", "")).strip_edges()
		if not id.is_empty() and not seen_order.has(id):
			_errors.append(
				"`%s` is not in the resolved load order and is not shown." % id
			)

	for pack_value in _ordered_packs:
		var pack: Dictionary = pack_value
		if bool(pack.get("_missing", false)):
			continue
		if str(pack.get("status", "ok")).strip_edges() == "error":
			var message := str(pack.get("message", "")).strip_edges()
			_errors.append(
				"%s: %s" % [
					str(pack.get("id", "")),
					message if not message.is_empty() else "status error",
				]
			)

	_load_selection()
	_refresh_applied()


# --- Single-player selection -------------------------------------------------

func _discovered_ids() -> Array:
	var ids: Array = []
	for value in _order:
		var id := str(value).strip_edges()
		if not id.is_empty() and not ids.has(id):
			ids.append(id)
	return ids


## Read `mods.cfg`. A missing file leaves every discovered pack enabled; unknown
## ids become warning lines in the error list rather than rows.
##
## The stored ids are expanded to their requirement closure before they become
## the applied set. A dependent whose requirement is missing or
## version-incompatible stays disabled and reports the stable code; the panel
## never keeps such a pack enabled.
func _load_selection() -> void:
	var result := ModSelection.load_selection(_discovered_ids(), _config_path)
	var requested: Array = result["enabled"]
	var candidate: Array = requested.duplicate()
	_enabled_ids = candidate
	# Drop offending packs until the remaining selection resolves. A missing,
	# version-incompatible, cyclic, or duplicate provider entry must never stay
	# enabled just because it was persisted in mods.cfg.
	while true:
		var resolved := ModSelection.resolve_closure(_ordered_packs, candidate)
		if bool(resolved["ok"]):
			_enabled_ids = resolved["closure"]
			break
		var offender := str(resolved.get("pack", "")).strip_edges()
		# The payload's own `status:error` row already explains a pack the
		# bridge rejected; do not double-count it as a selection error.
		var already_reported := _pack_is_marked_error(offender)
		if not already_reported:
			var code := str(resolved.get("code", "")).strip_edges()
			var prefix := "%s: " % code if not code.is_empty() else ""
			_errors.append("Selection: %s%s." % [prefix, str(resolved["message"])])
		if offender.is_empty() or not candidate.has(offender):
			break
		candidate.erase(offender)
		_enabled_ids = candidate
		if not already_reported:
			_errors.append(
				"Selection: `%s` stays disabled because its requirements are not satisfied."
				% offender
			)
	_selection_configured = bool(result["configured"])
	_selection_warnings = result["warnings"]
	for warning in _selection_warnings:
		_errors.append("Selection: %s." % str(warning))


## Recompute the applied set: enabled ids that actually appear in the resolved
## order, in that authoritative order.
func _refresh_applied() -> void:
	_applied_ids = []
	for pack_value in _ordered_packs:
		var pack: Dictionary = pack_value
		if bool(pack.get("_missing", false)):
			continue
		var id := str(pack.get("id", "")).strip_edges()
		if id.is_empty():
			continue
		if _enabled_ids.has(id) and not _applied_ids.has(id):
			_applied_ids.append(id)


func _pack_is_marked_error(id: String) -> bool:
	if id.is_empty():
		return false
	for pack_value in _ordered_packs:
		var pack: Dictionary = pack_value
		if str(pack.get("id", "")).strip_edges() == id:
			return str(pack.get("status", "ok")).strip_edges() == "error"
	return false


func _count_applied_expected() -> int:
	var count := 0
	for pack_value in _ordered_packs:
		var pack: Dictionary = pack_value
		if bool(pack.get("_missing", false)):
			continue
		if _enabled_ids.has(str(pack.get("id", "")).strip_edges()):
			count += 1
	return count


## `order`-ordered enabled ids: the local single-player applied set.
func applied_order() -> Array:
	return _applied_ids.duplicate()


func is_pack_enabled(id: String) -> bool:
	return _enabled_ids.has(id)


func enabled_ids() -> Array:
	return _enabled_ids.duplicate()


## Toggle one discovered pack. Unknown or missing ids are ignored.
##
## Enabling resolves the requirement closure and auto-enables required packs.
## Disabling a pack that another enabled pack requires does not change state: it
## records a pending prompt naming the dependents and the resulting closure and
## returns false (cancel). Call [`confirm_disable`] to apply the cascade or
## [`cancel_disable`] to clear the prompt. Returns true when the selection
## actually changed.
func set_pack_enabled(id: String, enabled: bool) -> bool:
	var target := str(id).strip_edges()
	if target.is_empty() or not _order.has(target):
		return false
	if not _load_error.is_empty():
		return false

	if enabled:
		if _enabled_ids.has(target):
			return true
		var candidate := _enabled_ids.duplicate()
		candidate.append(target)
		var resolved := ModSelection.resolve_closure(_ordered_packs, candidate)
		if not bool(resolved["ok"]):
			_set_message(
				"Cannot enable `%s`: %s" % [target, str(resolved["message"])], true
			)
			return false
		_enabled_ids = resolved["closure"]
		_pending_disable = {}
		_normalize_enabled()
		_refresh_applied()
		_selection_configured = true
		_update_row_states()
		_refresh_state_label()
		_update_focus_label()
		_refresh_accessibility()
		var added: Array = resolved["added"]
		if added.is_empty():
			_set_message("Enabled `%s`." % target, false)
		else:
			_set_message(
				"Enabled `%s`; required packs also enabled: %s."
				% [target, _format_ids(added)],
				false
			)
		return true

	if not _enabled_ids.has(target):
		return true
	var plan := request_disable(target)
	if bool(plan["needs_confirmation"]):
		_pending_disable = {
			"id": target,
			"dependents": plan["dependents"],
			"closure": plan["closure"],
		}
		_set_message(str(plan["message"]), true)
		return false
	return _apply_disable_plan(target, [])


## Plan disabling `id`: return the direct/transitive enabled dependents and the
## closure that would remain. No state changes; the caller asks the user.
func request_disable(id: String) -> Dictionary:
	var target := str(id).strip_edges()
	var current: Array = _enabled_ids.duplicate()
	if target.is_empty() or not _order.has(target):
		return {
			"ok": false,
			"needs_confirmation": false,
			"target": target,
			"dependents": [],
			"closure": current,
			"message": "Unknown pack `%s`." % target,
		}
	var dependents := ModSelection.required_by(_ordered_packs, _enabled_ids, target)
	var candidate: Array = []
	for value in _enabled_ids:
		var entry := str(value)
		if entry == target or dependents.has(entry):
			continue
		candidate.append(entry)
	var resolved := ModSelection.resolve_closure(_ordered_packs, candidate)
	var closure: Array = resolved["closure"] if bool(resolved["ok"]) else candidate
	var result := {
		"ok": true,
		"needs_confirmation": not dependents.is_empty(),
		"target": target,
		"dependents": dependents,
		"closure": closure,
		"message": "",
	}
	if dependents.is_empty():
		result["message"] = (
			"Disable `%s`; resulting closure: %s."
			% [target, _format_ids(closure)]
		)
	else:
		result["message"] = (
			"`%s` is required by %s. Confirm to disable the dependents too; "
			+ "resulting closure: %s. Cancel keeps the current selection."
		) % [target, _format_ids(dependents), _format_ids(closure)]
	return result


## Apply the pending "disable dependent and required pack" prompt.
func confirm_disable() -> bool:
	if _pending_disable.is_empty():
		return false
	var target := str(_pending_disable.get("id", "")).strip_edges()
	var dependents: Array = _pending_disable.get("dependents", [])
	_pending_disable = {}
	if not _apply_disable_plan(target, dependents):
		return false
	_set_message(
		"Disabled `%s` and dependents; selection closure: %s."
		% [target, _format_ids(_enabled_ids)],
		false
	)
	return true


## Cancel the pending disable prompt without changing the selection.
func cancel_disable() -> bool:
	if _pending_disable.is_empty():
		return false
	_pending_disable = {}
	_set_message("Disable cancelled; selection unchanged.", false)
	return true


## Current pending disable prompt, if any. Remove this diagnostic hook with the
## prompt when the panel grows a real confirmation dialog.
func pending_disable() -> Dictionary:
	return _pending_disable.duplicate()


## Remove `target` and `dependents`, resolve the remaining closure, and update
## the panel. Used by both the direct (no dependents) and confirmed paths.
func _apply_disable_plan(target: String, dependents: Array) -> bool:
	var candidate: Array = []
	for value in _enabled_ids:
		var entry := str(value)
		if entry == target or dependents.has(entry):
			continue
		candidate.append(entry)
	var resolved := ModSelection.resolve_closure(_ordered_packs, candidate)
	if not bool(resolved["ok"]):
		_set_message(
			"Cannot disable `%s`: %s" % [target, str(resolved["message"])], true
		)
		return false
	_enabled_ids = resolved["closure"]
	_normalize_enabled()
	_refresh_applied()
	_selection_configured = true
	_update_row_states()
	_refresh_state_label()
	_update_focus_label()
	_refresh_accessibility()
	return true


func _normalize_enabled() -> void:
	var normalized: Array = []
	for id in _discovered_ids():
		if _enabled_ids.has(id):
			normalized.append(id)
	_enabled_ids = normalized


## Write the current selection to `_config_path`. The requirement closure is
## written (not just the toggles), in discovered order. A missing or
## version-incompatible requirement writes nothing.
func save_selection() -> bool:
	var result := ModSelection.save_selection(
		_enabled_ids, _discovered_ids(), _config_path, _ordered_packs
	)
	if not bool(result["ok"]):
		var detail := str(result.get("message", "")).strip_edges()
		if detail.is_empty():
			detail = "error %d" % int(result["error"])
		_set_message("Cannot write selection (%s): %s." % [_config_path, detail], true)
		return false
	_selection_configured = true
	_set_message(
		"Saved selection to %s (%s enabled)."
		% [_config_path, _i18n.format_int((result["ids"] as Array).size())],
		false
	)
	return true


## Re-enable every discovered pack and write that state.
func reset_selection() -> bool:
	var resolved := ModSelection.resolve_closure(_ordered_packs, _discovered_ids())
	if not bool(resolved["ok"]):
		_set_message(
			"Cannot reset to all packs: %s" % str(resolved["message"]), true
		)
		return false
	_enabled_ids = resolved["closure"]
	_pending_disable = {}
	_refresh_applied()
	_update_row_states()
	_refresh_state_label()
	_update_focus_label()
	_refresh_accessibility()
	var saved := save_selection()
	if saved:
		_set_message("Selection reset to all packs; saved to %s." % _config_path, false)
	return saved


## Compare a saved world's D-034 identity with the active selection. On a
## mismatch, show the existing content-mismatch overlay with the missing/extra
## pack ids and return the refusal. Nothing is opened, migrated, or written.
func check_world_save(path: String) -> Dictionary:
	var result := ModSelection.inspect_world_save(path, _enabled_ids)
	if not bool(result["match"]):
		_world_refusal = result
		_show_content_mismatch(result)
		_set_message(
			"Refused world %s: %s" % [path, str(result["message"])], true
		)
	return result


func _show_content_mismatch(result: Dictionary) -> void:
	var screen = ContentMismatchScene.instantiate()
	screen.name = "ContentMismatch"
	screen.configure(true, str(_i18n.locale()) if _i18n != null else "")
	add_child(screen)
	screen.set_local_failure(
		str(result["code"]),
		str(result["message"]),
		str(result.get("saved_pack_id", ""))
	)
	if screen.has_method("apply_direction"):
		screen.apply_direction(ui_direction())
	_world_refusal = result


# --- Live-pack single-player selection (Wave 105) --------------------------
##
## The catalog is read-only through `content_live_packs_json(dir)`. Every
## valid entry plus None (base) is a focusable CheckButton row; invalid entries
## stay visible but disabled with their refusal reason. Selection is staged
## locally (preview), persisted only by **Apply live pack** into the profile's
## settings file under `[live_pack]`, and applied to the bridge live slot via
## `load_live_content`/`clear_live_content`. **Cancel** restores the staged row
## to the persisted selection without writing. The panel never changes a world
## save or its content identity.

func _resolve_abs_mods_dir(raw: String) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		trimmed = LivePackSelection.DEFAULT_MODS_DIR
	if trimmed.begins_with("res://") or trimmed.begins_with("user://"):
		return ProjectSettings.globalize_path(trimmed).simplify_path()
	if trimmed.is_absolute_path():
		return trimmed.simplify_path()
	var project_root := ProjectSettings.globalize_path("res://").simplify_path()
	var project_parent := project_root.path_join("..").simplify_path()
	var candidate := project_parent.path_join(trimmed).simplify_path()
	if DirAccess.dir_exists_absolute(candidate):
		return candidate
	var cwd := OS.get_environment("PWD")
	if not cwd.is_empty():
		return cwd.path_join(trimmed).simplify_path()
	return candidate


func _load_live_pack_state() -> void:
	if _live_config_path.is_empty():
		_live_config_path = MenuSettings.active_settings_path()
	_live_bridge_available = (
		_core != null
		and _core.has_method("content_live_packs_json")
		and _core.has_method("load_live_content")
		and _core.has_method("clear_live_content")
	)
	_live_mods_dir = _resolve_abs_mods_dir(_bridge_dir())
	_load_live_catalog()
	var persisted := LivePackSelection.load_selection(_live_config_path)
	_live_persisted_configured = bool(persisted.get("configured", false))
	_live_persisted_error = str(persisted.get("error", ""))
	_live_persisted_id = str(persisted.get("pack_id", ""))
	_live_persisted_dir = str(persisted.get("pack_dir", ""))
	_live_staged_id = _live_persisted_id
	_live_staged_dir = _live_persisted_dir
	_live_focus_index = 0
	_apply_bridge_persisted_selection()
	if _live_status_text.is_empty():
		_live_status_text = _i18n.t("base.ui.mod_live_pack.status.idle")


func _load_live_catalog() -> void:
	_live_catalog_error = ""
	_live_catalog_message = ""
	_live_catalog_entries = []
	_live_catalog_truncated = false
	_live_catalog_omitted = 0
	if _core == null or not _core.has_method("content_live_packs_json"):
		_live_catalog_error = "bridge_unavailable"
		_live_catalog_message = "live pack catalog requires the content bridge"
		return
	var raw = _core.content_live_packs_json(_live_mods_dir)
	if not (raw is String):
		_live_catalog_error = "bridge_invalid_payload"
		_live_catalog_message = "content_live_packs_json returned a non-string"
		return
	var parser := JSON.new()
	var parse_status := parser.parse(raw)
	if parse_status != OK:
		_live_catalog_error = "bridge_json_parse_%d" % parse_status
		_live_catalog_message = "live pack catalog is not valid JSON"
		return
	if not (parser.data is Dictionary):
		_live_catalog_error = "bridge_invalid_payload"
		_live_catalog_message = "live pack catalog is not an object"
		return
	var payload: Dictionary = parser.data
	if str(payload.get("status", "")).strip_edges() == "error":
		_live_catalog_error = str(payload.get("code", "content.unknown")).strip_edges()
		if _live_catalog_error.is_empty():
			_live_catalog_error = "content.unknown"
		_live_catalog_message = str(payload.get("message", "")).strip_edges()
		return
	var entries = payload.get("entries", null)
	if not (entries is Array):
		_live_catalog_error = "bridge_invalid_payload"
		_live_catalog_message = "live pack catalog entries are not an array"
		return
	for value in entries:
		if value is Dictionary:
			_live_catalog_entries.append((value as Dictionary).duplicate(true))
	_live_catalog_truncated = bool(payload.get("truncated", false))
	_live_catalog_omitted = int(payload.get("omitted", 0))


func _bridge_load_live(dir: String, pack_id: String) -> Dictionary:
	if _core == null or not _core.has_method("load_live_content"):
		return {"ok": false, "error_code": "bridge_unavailable", "error": "content bridge unavailable"}
	var raw = _core.load_live_content(dir, pack_id)
	if not (raw is String):
		return {"ok": false, "error_code": "bridge_invalid_payload", "error": "bridge returned non-string"}
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return {"ok": false, "error_code": "bridge_invalid_payload", "error": "bridge returned invalid JSON"}
	var data: Dictionary = parsed
	if str(data.get("status", "")) != "ok":
		return {
			"ok": false,
			"error_code": str(data.get("code", "content.load_failed")),
			"error": str(data.get("message", "")),
		}
	return {
		"ok": true,
		"pack_id": str(data.get("pack_id", pack_id)),
		"pack_version": str(data.get("pack_version", "")),
		"definitions": int(data.get("definitions", 0)),
		"checksum": str(data.get("checksum", "")),
	}


func _bridge_clear_live() -> Dictionary:
	if _core == null or not _core.has_method("clear_live_content"):
		return {"ok": false, "error_code": "bridge_unavailable", "error": "content bridge unavailable"}
	var raw = _core.clear_live_content()
	if not (raw is String):
		return {"ok": false, "error_code": "bridge_invalid_payload", "error": "bridge returned non-string"}
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return {"ok": false, "error_code": "bridge_invalid_payload", "error": "bridge returned invalid JSON"}
	if str((parsed as Dictionary).get("status", "")) != "ok":
		return {
			"ok": false,
			"error_code": str((parsed as Dictionary).get("code", "content.clear_failed")),
			"error": str((parsed as Dictionary).get("message", "")),
		}
	return {"ok": true}


func _apply_bridge_persisted_selection() -> void:
	_live_applied_id = ""
	_live_applied_error = ""
	if not _live_persisted_error.is_empty():
		_live_applied_error = _live_persisted_error
		return
	if not _live_bridge_available:
		if not _live_persisted_id.is_empty():
			_live_applied_error = "bridge_unavailable"
		return
	if _live_persisted_id.is_empty():
		var cleared := _bridge_clear_live()
		if not bool(cleared.get("ok", false)):
			_live_applied_error = str(cleared.get("error_code", "content.clear_failed"))
		return
	var loaded := _bridge_load_live(_live_persisted_dir, _live_persisted_id)
	if bool(loaded.get("ok", false)):
		_live_applied_id = str(loaded.get("pack_id", _live_persisted_id))
	else:
		_live_applied_error = str(loaded.get("error_code", "content.live_pack_missing"))


func _live_entry_display_name(entry: Dictionary) -> String:
	var id := str(entry.get("id", "")).strip_edges()
	if not id.is_empty():
		return id
	var path := str(entry.get("path", "")).strip_edges()
	if not path.is_empty():
		return path.get_file()
	return "?"


func _live_entry_reason(entry: Dictionary) -> String:
	var code := str(entry.get("code", "")).strip_edges()
	if code.is_empty():
		code = "content.invalid_manifest"
	var message := str(entry.get("message", "")).strip_edges()
	if message.is_empty():
		return code
	return _i18n.t("base.ui.mod_live_pack.invalid_detail", {
		"code": code, "message": message,
	})


func _live_entry_for_id(id: String) -> Dictionary:
	for entry in _live_catalog_entries:
		var data: Dictionary = entry
		if not bool(data.get("valid", false)):
			continue
		if str(data.get("status", "")).strip_edges() == "error":
			continue
		if str(data.get("id", "")).strip_edges() == id:
			return data
	return {}


func _live_invalid_entry_for_id(id: String) -> Dictionary:
	for entry in _live_catalog_entries:
		var data: Dictionary = entry
		if bool(data.get("valid", false)) and str(data.get("status", "")).strip_edges() != "error":
			continue
		if str(data.get("id", "")).strip_edges() == id:
			return data
	return {}


func _live_counts_text(entry: Dictionary) -> String:
	var raw_counts = entry.get("counts", {})
	var counts: Dictionary = raw_counts if raw_counts is Dictionary else {}
	var primary: String = _i18n.t("base.ui.mod_live_pack.counts.primary", {
		"materials": _i18n.format_int(int(counts.get("materials", 0))),
		"props": _i18n.format_int(int(counts.get("props", 0))),
		"rooms": _i18n.format_int(int(counts.get("rooms", 0))),
	})
	var more: String = _i18n.t("base.ui.mod_live_pack.counts.more", {
		"recipes": _i18n.format_int(int(counts.get("recipes", 0))),
		"buildings": _i18n.format_int(int(counts.get("buildings", 0))),
		"tech": _i18n.format_int(int(counts.get("tech", 0))),
	})
	return _i18n.t("base.ui.mod_live_pack.row_counts", {"primary": primary, "more": more})


func _live_row_text_for(entry: Dictionary, id: String) -> String:
	if entry.is_empty():
		return _i18n.t("base.ui.mod_live_pack.none")
	var valid := bool(entry.get("valid", false)) \
		and str(entry.get("status", "ok")).strip_edges() != "error"
	if not valid:
		return _i18n.t("base.ui.mod_live_pack.row_invalid", {
			"name": _live_entry_display_name(entry),
			"reason": _live_entry_reason(entry),
		})
	if id.is_empty():
		id = str(entry.get("id", "")).strip_edges()
	return "%s · %s" % [
		_i18n.t("base.ui.mod_live_pack.row", {
			"pack": id,
			"version": str(entry.get("version", "")).strip_edges(),
			"namespace": str(entry.get("namespace", "")).strip_edges(),
			"definitions": _i18n.format_int(int(entry.get("definitions", 0))),
		}),
		_live_counts_text(entry),
	]


func _live_row_a11y_name(entry: Dictionary, id: String) -> String:
	if entry.is_empty():
		return _i18n.t("base.ui.mod_live_pack.a11y.none")
	var valid := bool(entry.get("valid", false)) \
		and str(entry.get("status", "ok")).strip_edges() != "error"
	if not valid:
		return _i18n.t("base.ui.mod_live_pack.a11y.invalid", {
			"name": _live_entry_display_name(entry),
		})
	if id.is_empty():
		id = str(entry.get("id", "")).strip_edges()
	return _i18n.t("base.ui.mod_live_pack.a11y.row", {
		"pack": id,
		"version": str(entry.get("version", "")).strip_edges(),
	})


func _live_row_a11y_description(entry: Dictionary, id: String) -> String:
	if entry.is_empty():
		return _bounded(_i18n.t("base.ui.mod_live_pack.a11y.none_desc"))
	var valid := bool(entry.get("valid", false)) \
		and str(entry.get("status", "ok")).strip_edges() != "error"
	if not valid:
		return _bounded(_i18n.t("base.ui.mod_live_pack.a11y.invalid_desc", {
			"reason": _live_entry_reason(entry),
		}))
	return _bounded(_i18n.t("base.ui.mod_live_pack.a11y.row_desc", {
		"namespace": str(entry.get("namespace", "")).strip_edges(),
		"definitions": _i18n.format_int(int(entry.get("definitions", 0))),
	}))


func _rebuild_live_rows() -> void:
	if _live_rows_box == null:
		return
	for child in _live_rows_box.get_children():
		_live_rows_box.remove_child(child)
		child.queue_free()
	_live_rows = []
	_live_row_ids = []
	_live_row_entries = []
	_add_live_row("", {})
	for entry in _live_catalog_entries:
		if not (entry is Dictionary):
			continue
		var data: Dictionary = entry
		var id := str(data.get("id", "")).strip_edges()
		var valid := bool(data.get("valid", false)) \
			and str(data.get("status", "ok")).strip_edges() != "error"
		if valid and not id.is_empty():
			_add_live_row(id, data)
		else:
			_add_live_row("", data)
	_sync_live_focus_index()


func _add_live_row(id: String, entry: Dictionary) -> void:
	var row := CheckButton.new()
	row.text_direction = Control.TEXT_DIRECTION_LTR
	row.clip_text = true
	row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	var valid_entry := not entry.is_empty() and (
		bool(entry.get("valid", false))
		and str(entry.get("status", "ok")).strip_edges() != "error"
	)
	var invalid_entry := not entry.is_empty() and not valid_entry
	var selectable := (not entry.is_empty() and valid_entry) or (entry.is_empty() and id.is_empty())
	if invalid_entry:
		selectable = false
	row.disabled = not selectable
	row.focus_mode = Control.FOCUS_ALL if selectable else Control.FOCUS_NONE
	row.button_pressed = selectable and _live_staged_id == id
	var text := _live_row_text_for(entry, id)
	row.text = text
	row.tooltip_text = text
	row.accessibility_name = _live_row_a11y_name(entry, id)
	row.accessibility_description = _live_row_a11y_description(entry, id)
	var row_index := _live_rows.size()
	if selectable:
		row.pressed.connect(_on_live_row_pressed.bind(id))
		row.focus_entered.connect(_on_live_row_focused.bind(row_index))
	_live_rows_box.add_child(row)
	_live_rows.append(row)
	_live_row_ids.append(id if selectable else "")
	_live_row_entries.append(entry)
	_apply_live_row_chrome(row, row.button_pressed, invalid_entry)


func _apply_live_row_chrome(row: CheckButton, selected: bool, invalid: bool) -> void:
	if row == null or not is_instance_valid(row):
		return
	var selected_state := Design.ROW_SELECTED if selected else Design.ROW_NORMAL
	Design.set_style_role(row, &"normal", func() -> StyleBox: return Design.row_style(selected_state))
	Design.set_style_role(row, &"hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(row, &"pressed", func() -> StyleBox: return Design.row_style(selected_state))
	Design.set_style_role(row, &"hover_pressed", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(row, &"focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
	Design.set_style_role(row, &"disabled", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	var tone := ERROR_ROLE if invalid else TEXT_ROLE
	for item in [
		&"font_color", &"font_hover_color", &"font_pressed_color",
		&"font_hover_pressed_color", &"font_focus_color",
	]:
		_theme_color(row, item, tone)
	_theme_color(row, &"font_disabled_color", ERROR_ROLE if invalid else "text_faint")
	_theme_color(row, &"checkbox_checked_color", "accent")
	_theme_color(row, &"checkbox_unchecked_color", "border_strong")
	_theme_color(row, &"button_checked_color", "accent")
	_theme_color(row, &"button_unchecked_color", "border_strong")


func _update_live_row_states() -> void:
	for index in range(_live_rows.size()):
		if index >= _live_row_entries.size():
			continue
		var row = _live_rows[index]
		if row == null or not is_instance_valid(row):
			continue
		var entry: Dictionary = _live_row_entries[index]
		var id := str(_live_row_ids[index])
		var valid_entry := not entry.is_empty() and (
			bool(entry.get("valid", false))
			and str(entry.get("status", "ok")).strip_edges() != "error"
		)
		var invalid_entry := not entry.is_empty() and not valid_entry
		var text := _live_row_text_for(entry, id)
		row.text = text
		row.tooltip_text = text
		row.accessibility_name = _live_row_a11y_name(entry, id)
		row.accessibility_description = _live_row_a11y_description(entry, id)
		if not row.disabled:
			var selected := _live_staged_id == id
			if row.button_pressed != selected:
				row.set_pressed_no_signal(selected)
			_apply_live_row_chrome(row, selected, false)
		else:
			_apply_live_row_chrome(row, false, invalid_entry)


func _live_selectable_row_indices() -> Array:
	var indices: Array = []
	for index in range(_live_rows.size()):
		var row = _live_rows[index]
		if row != null and is_instance_valid(row) and not row.disabled:
			indices.append(index)
	return indices


func _sync_live_focus_index() -> void:
	var selectable := _live_selectable_row_indices()
	if selectable.is_empty():
		_live_focus_index = 0
		return
	var target := 0
	for position in range(selectable.size()):
		var row_index := int(selectable[position])
		if row_index < _live_row_ids.size() and str(_live_row_ids[row_index]) == _live_staged_id:
			target = position
			break
	_live_focus_index = target


func _live_focused_row_index() -> int:
	var selectable := _live_selectable_row_indices()
	if selectable.is_empty():
		return -1
	return int(selectable[clampi(_live_focus_index, 0, selectable.size() - 1)])


func _focus_live_row() -> void:
	var row_index := _live_focused_row_index()
	if row_index < 0 or row_index >= _live_rows.size():
		return
	var row = _live_rows[row_index]
	if row != null and is_instance_valid(row) and not row.disabled:
		row.grab_focus()


func _on_live_row_pressed(id: String) -> void:
	select_live_pack(id)


func _on_live_row_focused(row_index: int) -> void:
	var selectable := _live_selectable_row_indices()
	var position := selectable.find(row_index)
	if position >= 0:
		_live_focus_index = position
	if _focus != "live_pack":
		_focus = "live_pack"
		_update_focus_label()


func _on_live_apply_focused() -> void:
	if _focus != "live_apply":
		_focus = "live_apply"
		_update_focus_label()


func _on_live_cancel_focused() -> void:
	if _focus != "live_cancel":
		_focus = "live_cancel"
		_update_focus_label()


func _on_open_browser_focused() -> void:
	if _focus != "open_browser":
		_focus = "open_browser"
		_update_focus_label()


func _step_live_selection(step: int) -> bool:
	var selectable := _live_selectable_row_indices()
	if selectable.is_empty():
		return false
	_live_focus_index = posmod(_live_focus_index + step, selectable.size())
	var row_index := int(selectable[_live_focus_index])
	var id := str(_live_row_ids[row_index])
	_focus = "live_pack"
	select_live_pack(id)
	_focus_live_row()
	_update_focus_label()
	return true


## Stage one live pack id (`""` = None/base) without writing the profile file.
func select_live_pack(id: String) -> bool:
	var target := str(id).strip_edges()
	if target.is_empty():
		_live_staged_id = ""
		_live_staged_dir = ""
		_live_status_text = _i18n.t("base.ui.mod_live_pack.status.staged_base")
		_live_status_is_error = false
		_live_last_result = {"ok": true, "pack_id": "", "staged": true}
		_sync_live_focus_index()
		_refresh_live_pack_section()
		return true
	var entry := _live_entry_for_id(target)
	if entry.is_empty():
		var reason := "content.live_pack_missing"
		var invalid := _live_invalid_entry_for_id(target)
		if not invalid.is_empty():
			reason = str(invalid.get("code", "content.invalid_manifest"))
		_live_status_text = _i18n.t("base.ui.mod_live_pack.status.invalid_selection", {
			"pack": target, "reason": reason,
		})
		_live_status_is_error = true
		_live_last_result = {"ok": false, "code": reason}
		_refresh_live_pack_section()
		return false
	_live_staged_id = target
	_live_staged_dir = _live_mods_dir
	_live_status_text = _i18n.t("base.ui.mod_live_pack.status.staged_pack", {
		"pack": target,
		"version": str(entry.get("version", "")).strip_edges(),
	})
	_live_status_is_error = false
	_live_last_result = {"ok": true, "pack_id": target, "staged": true}
	_sync_live_focus_index()
	_refresh_live_pack_section()
	return true


func select_live_none() -> bool:
	return select_live_pack("")


## Persist the staged selection and apply it to the bridge live slot.
## Refuses invalid/missing packs or a bridge failure without writing the file.
func apply_live_pack() -> bool:
	_live_apply_requests += 1
	var id := _live_staged_id
	var dir := _live_staged_dir
	if not id.is_empty():
		var entry := _live_entry_for_id(id)
		if entry.is_empty():
			var reason := "content.live_pack_missing"
			var invalid := _live_invalid_entry_for_id(id)
			if not invalid.is_empty():
				reason = str(invalid.get("code", "content.invalid_manifest"))
			return _live_apply_refuse(reason, "")
	if not _live_bridge_available:
		return _live_apply_refuse("bridge_unavailable", "")
	var applied: Dictionary
	if id.is_empty():
		applied = _bridge_clear_live()
	else:
		applied = _bridge_load_live(dir, id)
	if not bool(applied.get("ok", false)):
		return _live_apply_refuse(
			str(applied.get("error_code", "content.load_failed")),
			str(applied.get("error", "")),
		)
	var persisted := LivePackSelection.save_selection(id, dir, _live_config_path)
	if not bool(persisted.get("ok", false)):
		_restore_bridge_persisted()
		return _live_apply_refuse(
			"save_" + str(persisted.get("error", "failed")), ""
		)
	_live_persisted_id = id
	_live_persisted_dir = dir if not id.is_empty() else ""
	_live_persisted_configured = true
	_live_persisted_error = ""
	_live_applied_id = id if not id.is_empty() else ""
	_live_applied_error = ""
	_live_status_is_error = false
	if id.is_empty():
		_live_status_text = _i18n.t("base.ui.mod_live_pack.status.applied_base")
	else:
		_live_status_text = _i18n.t("base.ui.mod_live_pack.status.applied_pack", {
			"pack": id,
			"version": str(applied.get("pack_version", "")),
		})
	_live_apply_ok = true
	_live_last_result = {
		"ok": true,
		"pack_id": id,
		"pack_version": str(applied.get("pack_version", "")),
		"definitions": int(applied.get("definitions", 0)),
		"checksum": str(applied.get("checksum", "")),
		"persisted": true,
	}
	_refresh_live_pack_section()
	return true


func _live_apply_refuse(code: String, message: String) -> bool:
	_live_apply_ok = false
	_live_status_is_error = true
	_live_status_text = _i18n.t("base.ui.mod_live_pack.status.refused", {
		"reason": code,
	})
	_live_last_result = {"ok": false, "code": code, "message": message}
	_refresh_live_pack_section()
	return false


func _restore_bridge_persisted() -> void:
	if not _live_bridge_available:
		return
	if _live_persisted_id.is_empty():
		_bridge_clear_live()
	else:
		_bridge_load_live(_live_persisted_dir, _live_persisted_id)


## Revert the staged row/preview to the persisted profile choice (no write).
func cancel_live_pack() -> bool:
	_live_staged_id = _live_persisted_id
	_live_staged_dir = _live_persisted_dir
	_live_status_is_error = false
	_live_status_text = _i18n.t("base.ui.mod_live_pack.status.cancelled")
	_live_last_result = {"ok": true, "cancelled": true, "pack_id": _live_staged_id}
	_sync_live_focus_index()
	_refresh_live_pack_section()
	return true


func _live_preview_info() -> Dictionary:
	if not _live_persisted_error.is_empty() and _live_staged_id == _live_persisted_id:
		return {
			"text": _i18n.t("base.ui.mod_live_pack.preview.refusal", {
				"reason": _live_persisted_error,
			}),
			"error": true,
		}
	if _live_staged_id.is_empty():
		return {
			"text": _i18n.t("base.ui.mod_live_pack.preview.base"),
			"error": false,
		}
	var entry := _live_entry_for_id(_live_staged_id)
	if entry.is_empty():
		var reason := "content.live_pack_missing"
		var invalid := _live_invalid_entry_for_id(_live_staged_id)
		if not invalid.is_empty():
			reason = str(invalid.get("code", "content.invalid_manifest"))
		return {
			"text": _i18n.t("base.ui.mod_live_pack.preview.refusal", {
				"reason": reason,
			}),
			"error": true,
		}
	var lines := PackedStringArray()
	lines.append(_i18n.t("base.ui.mod_live_pack.preview.pack", {
		"pack": _live_staged_id,
		"version": str(entry.get("version", "")).strip_edges(),
		"namespace": str(entry.get("namespace", "")).strip_edges(),
	}))
	lines.append(_i18n.t("base.ui.mod_live_pack.preview.definitions", {
		"definitions": _i18n.format_int(int(entry.get("definitions", 0))),
	}))
	lines.append(_live_counts_text(entry))
	var checksum := str(entry.get("checksum", "")).strip_edges()
	if not checksum.is_empty():
		lines.append(_i18n.t("base.ui.mod_live_pack.preview.checksum", {
			"checksum": checksum,
		}))
	return {"text": "\n".join(lines), "error": false}


func _live_applied_info() -> Dictionary:
	if not _live_applied_error.is_empty():
		return {
			"text": _i18n.t("base.ui.mod_live_pack.applied.refused", {
				"reason": _live_applied_error,
			}),
			"error": true,
		}
	if _live_applied_id.is_empty():
		return {
			"text": _i18n.t("base.ui.mod_live_pack.applied.base"),
			"error": false,
		}
	var entry := _live_entry_for_id(_live_applied_id)
	var version := ""
	if not entry.is_empty():
		version = str(entry.get("version", "")).strip_edges()
	return {
		"text": _i18n.t("base.ui.mod_live_pack.applied.pack", {
			"pack": _live_applied_id,
			"version": version,
		}),
		"error": false,
	}


func _live_catalog_text() -> String:
	if not _live_catalog_error.is_empty():
		return _i18n.t("base.ui.mod_live_pack.catalog.error", {
			"code": _live_catalog_error,
			"message": _live_catalog_message,
		})
	if _live_catalog_entries.is_empty():
		return _i18n.t("base.ui.mod_live_pack.catalog.empty")
	var valid := 0
	var invalid := 0
	for entry in _live_catalog_entries:
		if entry is Dictionary and bool((entry as Dictionary).get("valid", false)) \
				and str((entry as Dictionary).get("status", "ok")).strip_edges() != "error":
			valid += 1
		else:
			invalid += 1
	var text: String = _i18n.t("base.ui.mod_live_pack.catalog.summary", {
		"valid": _i18n.format_int(valid),
		"invalid": _i18n.format_int(invalid),
		"count": _i18n.format_int(_live_catalog_entries.size()),
	})
	if _live_catalog_truncated:
		text += " · " + _i18n.t("base.ui.mod_live_pack.catalog.truncated", {
			"omitted": _i18n.format_int(_live_catalog_omitted),
		})
	return text


func _refresh_live_pack_texts() -> void:
	if _live_title == null:
		return
	_live_title.text = _i18n.t("base.ui.mod_live_pack.title")
	_live_hint.text = _i18n.t("base.ui.mod_live_pack.hint")
	_live_preview_title.text = _i18n.t("base.ui.mod_live_pack.preview.title")
	_live_applied_title.text = _i18n.t("base.ui.mod_live_pack.applied.title")
	if _live_apply_button != null:
		_live_apply_button.text = _i18n.t("base.ui.mod_live_pack.apply")
	if _live_cancel_button != null:
		_live_cancel_button.text = _i18n.t("base.ui.mod_live_pack.cancel")
	if _open_browser_button != null:
		_open_browser_button.text = _i18n.t("base.ui.mod_live_pack.browser")
		_open_browser_button.tooltip_text = _i18n.t(
			"base.ui.mod_live_pack.browser_tooltip"
		)
	if _live_status_text.is_empty():
		_live_status_text = _i18n.t("base.ui.mod_live_pack.status.idle")
	_refresh_live_pack_section()


func _refresh_live_pack_section() -> void:
	if _live_panel == null:
		return
	_live_title.text = _i18n.t("base.ui.mod_live_pack.title")
	_live_hint.text = _i18n.t("base.ui.mod_live_pack.hint")
	_live_preview_title.text = _i18n.t("base.ui.mod_live_pack.preview.title")
	_live_applied_title.text = _i18n.t("base.ui.mod_live_pack.applied.title")
	_live_apply_button.text = _i18n.t("base.ui.mod_live_pack.apply")
	_live_cancel_button.text = _i18n.t("base.ui.mod_live_pack.cancel")
	if _open_browser_button != null:
		_open_browser_button.text = _i18n.t("base.ui.mod_live_pack.browser")
		_open_browser_button.tooltip_text = _i18n.t(
			"base.ui.mod_live_pack.browser_tooltip"
		)
	_live_catalog_label.text = _live_catalog_text()
	_theme_color(
		_live_catalog_label, &"font_color",
		ERROR_ROLE if not _live_catalog_error.is_empty() else MUTED_ROLE
	)
	_update_live_row_states()
	var preview := _live_preview_info()
	_live_preview_label.text = str(preview.get("text", ""))
	_theme_color(
		_live_preview_label, &"font_color",
		ERROR_ROLE if bool(preview.get("error", false)) else TEXT_ROLE
	)
	var applied := _live_applied_info()
	_live_applied_label.text = str(applied.get("text", ""))
	_theme_color(
		_live_applied_label, &"font_color",
		ERROR_ROLE if bool(applied.get("error", false)) else OK_ROLE
	)
	if _live_status_text.is_empty():
		_live_status_text = _i18n.t("base.ui.mod_live_pack.status.idle")
	_live_status_label.text = _live_status_text
	_theme_color(
		_live_status_label, &"font_color",
		ERROR_ROLE if _live_status_is_error else MUTED_ROLE
	)
	_live_status_label.accessibility_live = (
		A11Y_LIVE_ASSERTIVE if _live_status_is_error else A11Y_LIVE_POLITE
	)
	_refresh_live_accessibility()


func _refresh_live_accessibility() -> void:
	if _live_title == null:
		return
	_live_title.accessibility_name = _i18n.t("base.ui.mod_live_pack.a11y.section")
	_set_a11y_text(
		_live_title, _i18n.t("base.ui.mod_live_pack.a11y.section"),
		_i18n.t("base.ui.mod_live_pack.title")
	)
	if _live_hint != null:
		_set_a11y_text(
			_live_hint, _i18n.t("base.ui.mod_live_pack.a11y.section"),
			_i18n.t("base.ui.mod_live_pack.hint")
		)
	if _live_catalog_label != null:
		_set_a11y_text(
			_live_catalog_label, "Live pack catalog",
			_live_catalog_label.text
		)
		_live_catalog_label.accessibility_live = A11Y_LIVE_POLITE
	if _live_preview_title != null:
		_set_a11y_text(
			_live_preview_title, _i18n.t("base.ui.mod_live_pack.a11y.preview"),
			_live_preview_title.text
		)
	if _live_applied_title != null:
		_set_a11y_text(
			_live_applied_title, _i18n.t("base.ui.mod_live_pack.a11y.applied"),
			_live_applied_title.text
		)
	if _live_preview_label != null:
		_live_preview_label.accessibility_name = _i18n.t(
			"base.ui.mod_live_pack.a11y.preview"
		)
		_live_preview_label.accessibility_description = _bounded(
			_live_preview_label.text if not _live_preview_label.text.is_empty()
			else _i18n.t("base.ui.mod_live_pack.preview.base")
		)
		_live_preview_label.accessibility_live = A11Y_LIVE_POLITE
	if _live_applied_label != null:
		_live_applied_label.accessibility_name = _i18n.t(
			"base.ui.mod_live_pack.a11y.applied"
		)
		_live_applied_label.accessibility_description = _bounded(
			_live_applied_label.text
		)
	if _live_apply_button != null:
		_live_apply_button.accessibility_name = _i18n.t(
			"base.ui.mod_live_pack.a11y.apply"
		)
		_live_apply_button.accessibility_description = _bounded(
			_i18n.t("base.ui.mod_live_pack.a11y.apply_desc")
		)
	if _live_cancel_button != null:
		_live_cancel_button.accessibility_name = _i18n.t(
			"base.ui.mod_live_pack.a11y.cancel"
		)
		_live_cancel_button.accessibility_description = _bounded(
			_i18n.t("base.ui.mod_live_pack.a11y.cancel_desc")
		)
	if _open_browser_button != null:
		_open_browser_button.accessibility_name = _i18n.t(
			"base.ui.mod_live_pack.browser_a11y_name"
		)
		_open_browser_button.accessibility_description = _bounded(
			_i18n.t("base.ui.mod_live_pack.browser_a11y_desc")
		)
	if _live_status_label != null:
		_live_status_label.accessibility_name = _i18n.t(
			"base.ui.mod_live_pack.a11y.status"
		)
		_live_status_label.accessibility_description = _bounded(
			_live_status_label.text
		)
	if _live_rows_box != null:
		_live_rows_box.accessibility_name = _i18n.t(
			"base.ui.mod_live_pack.a11y.section"
		)
		_live_rows_box.accessibility_description = _bounded(
			_i18n.t("base.ui.mod_live_pack.a11y.section_desc")
		)
		_live_rows_box.accessibility_live = A11Y_LIVE_POLITE


# --- Public live-pack diagnostics (smokes) ---------------------------------

func live_config_path() -> String:
	return _live_config_path

func live_entries() -> Array:
	return _live_catalog_entries.duplicate(true)

func live_catalog_error() -> String:
	return _live_catalog_error

func live_catalog_text() -> String:
	return _live_catalog_label.text if _live_catalog_label != null else ""

func live_persisted_id() -> String:
	return _live_persisted_id

func live_selected_id() -> String:
	return _live_staged_id

func live_applied_id() -> String:
	return _live_applied_id

func live_preview_text() -> String:
	return _live_preview_label.text if _live_preview_label != null else ""

func live_status_text() -> String:
	return _live_status_text

func live_last_result() -> Dictionary:
	return _live_last_result.duplicate(true)

func live_apply_requests() -> int:
	return _live_apply_requests

func live_apply_ok() -> bool:
	return _live_apply_ok

func live_row_count() -> int:
	return _live_rows.size()


func _stringify_error(value) -> String:
	if value is Dictionary:
		var entry: Dictionary = value
		var parts := PackedStringArray()
		var id := str(entry.get("id", "")).strip_edges()
		var code := str(entry.get("code", "")).strip_edges()
		var message := str(entry.get("message", "")).strip_edges()
		if not id.is_empty():
			parts.append(id)
		if not code.is_empty():
			parts.append(code)
		if not message.is_empty():
			parts.append(message)
		if parts.is_empty():
			return JSON.stringify(entry)
		return ": ".join(parts)
	return str(value)


# --- Rendering ---------------------------------------------------------------

func _render() -> void:
	if _selected_index < 0 or _selected_index >= _ordered_packs.size():
		_selected_index = 0
	_recompute_visible_indices()
	_rebuild_rows()
	_ensure_selection_visible()
	_render_selection()
	_render_errors()
	_refresh_state_label()
	_refresh_path_label()
	_refresh_filter_ui()
	_update_focus_label()
	_update_selection_actions()
	_refresh_live_pack_section()
	_refresh_accessibility()


func _refresh_path_label() -> void:
	if _path_label == null:
		return
	var path := _resolved_path
	if path.is_empty():
		path = _resolve_path(_payload_path)
	if path.is_empty():
		path = "—"
	_path_label.text = "%s  ·  source %s  ·  selection %s" % [
		path,
		_source,
		_config_path,
	]


## Build one focusable toggle per row. Selection order is fixed by `_order`;
## toggling never changes the row sequence.
func _rebuild_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	_rows = []
	for index in range(_ordered_packs.size()):
		var pack: Dictionary = _ordered_packs[index]
		var id := str(pack.get("id", "")).strip_edges()
		var row := CheckButton.new()
		row.focus_mode = Control.FOCUS_ALL
		row.text_direction = Control.TEXT_DIRECTION_LTR
		row.clip_text = true
		row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.button_pressed = _enabled_ids.has(id) and not bool(pack.get("_missing", false))
		row.text = _row_text(pack, index)
		row.tooltip_text = (
			"Include `%s` in the local single-player selection. "
			+ "Order is fixed by the server/discovery order."
		) % id
		row.accessibility_name = "Enable pack %s" % id
		row.accessibility_description = _row_a11y_description(pack, index)
		row.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		row.toggled.connect(_on_row_toggled.bind(index))
		row.focus_entered.connect(_on_row_focused.bind(index))
		var matched := _visible_indices.has(index)
		row.visible = matched
		row.focus_mode = Control.FOCUS_ALL if matched else Control.FOCUS_NONE
		_rows_box.add_child(row)
		_rows.append(row)
		_apply_row_chrome(index)
		_apply_row_tone(index)


# --- Presentation-only pack filter -----------------------------------------

func _normalized_filter_query() -> String:
	return _filter_text.strip_edges().to_lower()


func _normalized_filter_tokens() -> Array:
	var tokens: Array = []
	var query := _normalized_filter_query()
	if query.is_empty():
		return tokens
	var spaced := query.replace("\t", " ").replace("\n", " ").replace("\r", " ")
	for part in spaced.split(" ", false):
		var token := str(part).strip_edges()
		if not token.is_empty():
			tokens.append(token)
	return tokens


func _pack_filter_haystack(pack: Dictionary) -> String:
	var parts: Array = []
	for key in ["id", "name", "namespace", "version"]:
		var value := str(pack.get(key, "")).strip_edges()
		if not value.is_empty():
			parts.append(value)
	for key in ["requires", "provides"]:
		var listed = pack.get(key, [])
		if listed is Array or listed is PackedStringArray:
			for item in listed:
				var text := str(item).strip_edges()
				if not text.is_empty():
					parts.append(text)
		elif listed != null:
			var text := str(listed).strip_edges()
			if not text.is_empty():
				parts.append(text)
	return "\n".join(parts).to_lower()


func _pack_matches_filter(pack: Dictionary) -> bool:
	var tokens := _normalized_filter_tokens()
	if tokens.is_empty():
		return true
	var haystack := _pack_filter_haystack(pack)
	for token in tokens:
		if not haystack.contains(str(token)):
			return false
	return true


func _recompute_visible_indices() -> void:
	_visible_indices = []
	for index in range(_ordered_packs.size()):
		if _pack_matches_filter(_ordered_packs[index]):
			_visible_indices.append(index)


## Move the selected/highlighted row to the first visible row when the current
## selection was filtered out. Never changes enabled flags or selection files.
func _ensure_selection_visible() -> void:
	if _visible_indices.is_empty():
		return
	if _visible_indices.has(_selected_index):
		return
	_selected_index = int(_visible_indices[0])


func _apply_row_visibility() -> void:
	for index in range(_rows.size()):
		var row = _rows[index]
		if row == null or not is_instance_valid(row):
			continue
		var matched := _visible_indices.has(index)
		row.visible = matched
		row.focus_mode = Control.FOCUS_ALL if matched else Control.FOCUS_NONE


func _refresh_filter_ui() -> void:
	var total := _ordered_packs.size()
	var shown := _visible_indices.size()
	var active := filter_active()
	var no_match := active and shown == 0
	if _filter_status != null:
		_filter_status.text = "Showing %s of %s %s" % [
			_i18n.format_int(shown),
			_i18n.format_int(total),
			_plural(total, "pack", "packs"),
		]
		_filter_status.visible = true
		_filter_status.accessibility_name = "Pack filter status"
		_filter_status.accessibility_description = _bounded(_filter_status.text)
		_filter_status.accessibility_live = A11Y_LIVE_POLITE
	if _no_match_label != null:
		_no_match_label.visible = no_match
		_no_match_label.text = "No packs match this filter."
		_no_match_label.accessibility_name = "Pack filter no matches"
		_no_match_label.accessibility_description = _bounded(
			"No packs match the current filter. Clear the filter or edit the search text."
		)
		_no_match_label.accessibility_live = A11Y_LIVE_POLITE
	if _clear_button != null:
		_clear_button.disabled = false
	if _search_edit != null:
		_search_edit.accessibility_name = "Search packs"
		_search_edit.accessibility_description = _bounded(
			"Filter the pack rows by id, name, version, or requirement text. "
			+ "Filtering changes only which rows are shown, never the saved selection."
		)
	if _clear_button != null:
		_clear_button.accessibility_name = "Clear pack filter"
		_clear_button.accessibility_description = _bounded(
			"Clears the search text and shows every pack row in the resolved load order."
		)


func _sync_search_field() -> void:
	if _search_edit == null or _search_edit.text == _filter_text:
		return
	_syncing_filter = true
	_search_edit.text = _filter_text
	_syncing_filter = false


func _on_search_text_changed(new_text: String) -> void:
	if _syncing_filter:
		return
	_filter_text = new_text.substr(0, 64)
	_apply_filter_change()


func _on_search_submitted(_text: String) -> void:
	_submit_search()


func _on_search_focus_entered() -> void:
	if _focus != "search":
		_focus = "search"
		_update_focus_label()


func _on_clear_focus_entered() -> void:
	if _focus != "clear":
		_focus = "clear"
		_update_focus_label()


func _on_copy_focus_entered() -> void:
	if _focus != "copy":
		_focus = "copy"
		_update_focus_label()


func _on_export_focus_entered() -> void:
	if _focus != "export":
		_focus = "export"
		_update_focus_label()


func _on_selection_copy_focus_entered() -> void:
	if _focus != "copy_selection":
		_focus = "copy_selection"
		_update_focus_label()


func _on_selection_export_focus_entered() -> void:
	if _focus != "export_selection":
		_focus = "export_selection"
		_update_focus_label()


func _on_search_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.keycode if key.keycode != 0 else key.physical_keycode
	if not (code in [KEY_ESCAPE, KEY_UP, KEY_DOWN, KEY_ENTER, KEY_KP_ENTER]):
		return
	var action := "ui_cancel" if code == KEY_ESCAPE else (
		"ui_accept" if code == KEY_ENTER or code == KEY_KP_ENTER else (
			"ui_up" if code == KEY_UP else "ui_down"
		)
	)
	if _dispatch_action(action):
		get_viewport().set_input_as_handled()


func _on_clear_pressed() -> void:
	if _clear_button != null and _clear_button.visible and is_visible_in_tree():
		_clear_button.grab_focus()
	clear_filter()


func _submit_search() -> void:
	if _visible_indices.is_empty():
		return
	_focus = "list"
	_ensure_selection_visible()
	_focus_selected_row()
	_update_focus_label()
	_refresh_accessibility()


func _apply_filter_change() -> void:
	var keep_search_focus := _search_edit != null and _search_edit.has_focus()
	_recompute_visible_indices()
	_apply_row_visibility()
	_ensure_selection_visible()
	var no_visible := _visible_indices.is_empty()
	if no_visible and _focus == "list" and not keep_search_focus:
		_focus = "search"
		if _search_edit != null:
			_search_edit.grab_focus()
	elif keep_search_focus:
		_focus = "search"
	_render_selection()
	_refresh_filter_ui()
	_update_focus_label()
	_refresh_accessibility()


func _row_a11y_description(pack: Dictionary, index: int) -> String:
	var id := _text_or_dash(pack.get("id", ""))
	var state := "enabled" if _enabled_ids.has(str(pack.get("id", ""))) else "disabled"
	return _bounded(
		"Pack %s at order position %s. %s. Press Enter or A to toggle; the row order is fixed."
		% [id, _i18n.format_int(index + 1), state]
	)


func _on_row_toggled(pressed: bool, index: int) -> void:
	if index < 0 or index >= _ordered_packs.size():
		return
	var pack: Dictionary = _ordered_packs[index]
	var id := str(pack.get("id", "")).strip_edges()
	if id.is_empty() or bool(pack.get("_missing", false)):
		return
	set_pack_enabled(id, pressed)
	# A refused toggle (missing dependency or a required pack with dependents)
	# must visually snap back to the current selection.
	_update_row_states()
	_render_selection()
	_refresh_state_label()
	_refresh_accessibility()


func _on_row_focused(index: int) -> void:
	if index < 0 or index >= _ordered_packs.size():
		return
	if index == _selected_index:
		return
	_selected_index = index
	_render_selection()
	_update_focus_label()
	_refresh_accessibility()


## Refresh row labels/accessibility after a toggle without rebuilding (the
## emitting CheckButton must not be freed inside its own signal).
func _update_row_states() -> void:
	for index in range(_rows.size()):
		if index >= _ordered_packs.size():
			continue
		var row: CheckButton = _rows[index]
		var pack: Dictionary = _ordered_packs[index]
		var id := str(pack.get("id", "")).strip_edges()
		var enabled := _enabled_ids.has(id) and not bool(pack.get("_missing", false))
		if row.button_pressed != enabled:
			row.set_pressed_no_signal(enabled)
		row.text = _row_text(pack, index)
		row.accessibility_description = _row_a11y_description(pack, index)
		_apply_row_tone(index)


func _row_text(pack: Dictionary, index: int) -> String:
	var status := ""
	var id := str(pack.get("id", "")).strip_edges()
	if bool(pack.get("_missing", false)):
		status = "  ·  MISSING"
	elif str(pack.get("status", "ok")).strip_edges() == "error":
		status = "  ·  ERROR"
	var state := "  ·  enabled" if _enabled_ids.has(id) else "  ·  disabled"
	return "#%s  %s  v%s  ·  namespace %s  ·  requires %s  ·  provides %s%s%s" % [
		str(index + 1),
		_text_or_dash(pack.get("id", "")),
		_text_or_dash(pack.get("version", "")),
		_text_or_dash(pack.get("namespace", "")),
		_format_list(pack.get("requires", [])),
		_format_list(pack.get("provides", [])),
		status,
		state,
	]


func _render_selection() -> void:
	_refresh_row_chrome()
	if _ordered_packs.is_empty() or _visible_indices.is_empty():
		var active_no_match := filter_active() and not _ordered_packs.is_empty()
		_detail_title.text = "No matching packs" if active_no_match else "No pack selected"
		_detail_id.text = "Id: —"
		_detail_version.text = "Version: —"
		_detail_namespace.text = "Namespace: —"
		_detail_requires.text = "Requires: —"
		_detail_provides.text = "Provides: —"
		_detail_path.text = "Path: —"
		_detail_status.text = "Status: —"
		_update_detail_actions()
		return
	_ensure_selection_visible()
	var pack: Dictionary = _ordered_packs[_selected_index]
	_detail_title.text = "#%s %s" % [
		str(_selected_index + 1),
		_text_or_dash(pack.get("id", "")),
	]
	_detail_id.text = "Id: %s" % _text_or_dash(pack.get("id", ""))
	_detail_version.text = "Version: %s" % _text_or_dash(pack.get("version", ""))
	_detail_namespace.text = "Namespace: %s" % _text_or_dash(pack.get("namespace", ""))
	_detail_requires.text = "Requires: %s" % _format_list(pack.get("requires", []))
	_detail_provides.text = "Provides: %s" % _format_list(pack.get("provides", []))
	_detail_path.text = "Path: %s" % _text_or_dash(pack.get("path", ""))
	var enabled := _enabled_ids.has(str(pack.get("id", "")).strip_edges())
	var selection := "enabled" if enabled else "disabled"
	if bool(pack.get("_missing", false)):
		selection = "not selectable (missing from packs)"
	_detail_status.text = "Status: %s · selection: %s" % [_status_text(pack), selection]
	_update_detail_actions()


# --- Read-only manifest detail Copy / Export TSV -----------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func detail_actions_visible() -> bool:
	return (
		_copy_button != null and _copy_button.visible and not _copy_button.disabled
		and _export_button != null and _export_button.visible and not _export_button.disabled
	)


func detail_status_text() -> String:
	return _detail_status_text


func detail_status_visible() -> bool:
	return _detail_status_label != null and _detail_status_label.visible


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


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic pack; non-positive values restore the shipped constants.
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


func export_columns() -> Array:
	return ["Field", "Value"]


func _detail_pack() -> Dictionary:
	if _selected_index < 0 or _selected_index >= _ordered_packs.size():
		return {}
	var pack = _ordered_packs[_selected_index]
	return pack if pack is Dictionary else {}


## Explicit refusal for absent/no pack/empty/unavailable states. Never reads
## pack directories or touches mods.cfg; the selected index is used even while
## the list filter/search hides the pack from the visible rows.
func _detail_refusal() -> Dictionary:
	if not _load_error.is_empty():
		return {"status": "unavailable", "reason": _load_error}
	if _ordered_packs.is_empty():
		return {"status": "empty", "reason": "empty"}
	if _selected_index < 0 or _selected_index >= _ordered_packs.size():
		return {"status": "absent", "reason": "no_pack"}
	if _detail_pack().is_empty():
		return {"status": "absent", "reason": "no_pack"}
	return {}


func _manifest_scalar(pack: Dictionary, key: String, label: String) -> Dictionary:
	if not pack.has(key) or pack[key] == null:
		return {"value": "", "missing": "Payload does not model %s." % label}
	var raw = pack[key]
	if raw is String or raw is StringName:
		var text := str(raw).strip_edges()
		if text.is_empty():
			return {"value": "", "missing": "Payload field %s is empty." % label}
		return {"value": text, "missing": ""}
	if raw is bool:
		return {"value": "yes" if raw else "no", "missing": ""}
	if raw is int or raw is float:
		return {"value": str(raw), "missing": ""}
	return {"value": "", "missing": "Payload field %s has an unsupported type." % label}


func _manifest_list(pack: Dictionary, key: String, label: String) -> Dictionary:
	if not pack.has(key) or pack[key] == null:
		return {"value": "", "missing": "Payload does not model %s." % label}
	var raw = pack[key]
	if raw is Array or raw is PackedStringArray:
		var sorted: Array = []
		for item in raw:
			var item_text := str(item).strip_edges()
			if not item_text.is_empty():
				sorted.append(item_text)
		sorted.sort()
		if sorted.is_empty():
			return {"value": "none", "missing": ""}
		var parts := PackedStringArray()
		for item in sorted:
			parts.append(str(item))
		return {"value": ", ".join(parts), "missing": ""}
	if raw is String or raw is StringName:
		var text := str(raw).strip_edges()
		if text.is_empty():
			return {"value": "", "missing": "Payload field %s is empty." % label}
		return {"value": text, "missing": ""}
	return {"value": "", "missing": "Payload field %s has an unsupported type." % label}


func _manifest_cell(result: Dictionary) -> String:
	var missing := str(result.get("missing", ""))
	if not missing.is_empty():
		return "%s [Missing: %s]" % [NOT_AVAILABLE, missing]
	return str(result.get("value", ""))


func _manifest_missing_count(rows: Array) -> int:
	var count := 0
	for raw in rows:
		var cells: Array = raw if raw is Array else []
		if cells.size() >= 2 and str(cells[1]).begins_with(NOT_AVAILABLE + " [Missing: "):
			count += 1
	return count


## Canonical 2-column Field/Value rows for the selected pack model. Lists are
## sorted ascending; absent/unmodeled fields render `—` plus an explicit
## Missing reason instead of a fabricated value.
func export_rows() -> Array:
	if not _detail_refusal().is_empty():
		return []
	var pack := _detail_pack()
	if pack.is_empty():
		return []
	var rows: Array = []
	var pack_id := str(pack.get("id", "")).strip_edges()
	var id_result := _manifest_scalar(pack, "id", "pack id")
	var name_result := _manifest_scalar(pack, "name", "pack name")
	var version_result := _manifest_scalar(pack, "version", "pack version")
	var namespace_result := _manifest_scalar(pack, "namespace", "pack namespace")
	var hash_result := _manifest_scalar(pack, "hash", "pack hash")
	var files_result := _manifest_list(pack, "files", "pack files")
	var enabled := _enabled_ids.has(pack_id) and not bool(pack.get("_missing", false))
	var state := "enabled" if enabled else "disabled"
	if bool(pack.get("_missing", false)):
		state = "not selectable (missing from packs)"
	var status_result := _manifest_scalar(pack, "status", "pack status")
	var message_result := _manifest_scalar(pack, "message", "pack message")
	var requires_result := _manifest_list(pack, "requires", "requires")
	var dependencies_result := _manifest_list(pack, "dependencies", "dependencies")
	var provides_result := _manifest_list(pack, "provides", "provides")
	var path_result := _manifest_scalar(pack, "path", "pack path")
	var requires_count := 0
	var provides_count := 0
	if pack.has("requires") and (pack["requires"] is Array or pack["requires"] is PackedStringArray):
		for item in pack["requires"]:
			if not str(item).strip_edges().is_empty():
				requires_count += 1
	if pack.has("provides") and (pack["provides"] is Array or pack["provides"] is PackedStringArray):
		for item in pack["provides"]:
			if not str(item).strip_edges().is_empty():
				provides_count += 1
	var related_errors := PackedStringArray()
	for error in _errors:
		if not pack_id.is_empty() and str(error).contains(pack_id):
			related_errors.append(str(error))
	var pack_errors := "none" if related_errors.is_empty() else " | ".join(related_errors)
	rows.append(["id", _manifest_cell(id_result)])
	rows.append(["name", _manifest_cell(name_result)])
	rows.append(["version", _manifest_cell(version_result)])
	rows.append(["namespace", _manifest_cell(namespace_result)])
	rows.append(["hash", _manifest_cell(hash_result)])
	rows.append(["files", _manifest_cell(files_result)])
	rows.append(["enabled", "yes" if enabled else "no"])
	rows.append(["selected", "yes"])
	rows.append(["state", state])
	rows.append(["status", _manifest_cell(status_result)])
	rows.append(["detail", _status_text(pack)])
	rows.append(["message", _manifest_cell(message_result)])
	rows.append(["order_index", str(_selected_index + 1)])
	rows.append(["order_total", str(_ordered_packs.size())])
	rows.append(["requires", _manifest_cell(requires_result)])
	rows.append(["requires_count", str(requires_count)])
	rows.append(["dependencies", _manifest_cell(dependencies_result)])
	rows.append(["provides", _manifest_cell(provides_result)])
	rows.append(["provides_count", str(provides_count)])
	rows.append(["path", _manifest_cell(path_result)])
	rows.append(["missing_from_packs", "yes" if bool(pack.get("_missing", false)) else "no"])
	rows.append(["pack_errors", pack_errors])
	rows.append(["error_count", str(_errors.size())])
	rows.append(["total_packs", str(_ordered_packs.size())])
	rows.append(["enabled_count", str(_enabled_ids.size())])
	rows.append(["applied_count", str(_applied_ids.size())])
	rows.append(["selection_configured", "yes" if _selection_configured else "no"])
	rows.append(["format_version", str(_format_version)])
	rows.append(["source", _source])
	return rows


func _export_summary_lines(rows: Array) -> PackedStringArray:
	var pack := _detail_pack()
	var id := str(pack.get("id", "")).strip_edges()
	if id.is_empty():
		id = NOT_AVAILABLE
	id = id.replace("\t", " ").replace("\n", " ").replace("\r", " ")
	var lines := PackedStringArray()
	lines.append("Mod pack manifest detail — %s" % id)
	lines.append("Rows: %d · Missing: %d · Order: %d of %d" % [
		rows.size(),
		_manifest_missing_count(rows),
		_selected_index + 1,
		_ordered_packs.size(),
	])
	lines.append("Scope: selected pack model; independent of list filter and search")
	return lines


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes with
## standard doubled-quote escaping so column shape survives round trips.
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
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _detail_refusal().is_empty():
		return ""
	var rows := export_rows()
	if rows.is_empty():
		return ""
	var lines := PackedStringArray()
	for line in _export_summary_lines(rows):
		lines.append("# " + line)
	var table := format_tsv(export_columns(), rows)
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _detail_refusal().is_empty():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _update_detail_actions() -> void:
	if _copy_button == null or _export_button == null:
		return
	var available := _detail_refusal().is_empty()
	for button in [_copy_button, _export_button]:
		button.visible = true
		button.disabled = not available
		button.focus_mode = Control.FOCUS_ALL if available else Control.FOCUS_NONE
		if not available and button.has_focus():
			button.release_focus()
	if not available and (_focus == "copy" or _focus == "export"):
		_focus = "list"
		_focus_selected_row()
		_update_focus_label()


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


func _bounded_detail_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_DETAIL_STATUS:
		return trimmed
	return trimmed.left(MAX_DETAIL_STATUS - 1).strip_edges() + "…"


func _set_detail_status(text: String, kind: String) -> void:
	var bounded := _bounded_detail_status(text)
	_detail_status_text = bounded
	_last_announcement = bounded
	_last_announcement_kind = kind
	_announce_count += 1
	if _detail_status_label != null:
		_detail_status_label.text = bounded
		_detail_status_label.visible = true
		_detail_status_label.accessibility_name = "Manifest action status"
		_detail_status_label.accessibility_description = _bounded(bounded)
		_detail_status_label.accessibility_live = A11Y_LIVE_POLITE


func _manifest_refusal_message(status: String, reason: String, kind: String) -> String:
	var verb := "copy" if kind == "copy" else "export"
	if status == "empty":
		return "No pack manifest to %s." % verb
	if status == "absent":
		return "No pack selected; nothing to %s." % verb
	if reason == "too_large":
		return "Pack manifest detail too large to %s." % verb
	return "Pack manifest unavailable; nothing to %s." % verb


## Record the selected pack manifest summary in the clipboard. Headless reports
## the unavailable clipboard instead of pretending it wrote; no pack/empty/
## unavailable/oversize states refuse with explicit status and write nothing.
func copy_manifest_detail() -> Dictionary:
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
	var refusal := _detail_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["reason"] = reason
		_last_copy_result = result
		_set_detail_status(_manifest_refusal_message(status, reason, "copy"), "copy")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["reason"] = "too_large"
		_last_copy_result = result
		_set_detail_status(_manifest_refusal_message("too_large", "too_large", "copy"), "copy")
		return result
	var content := export_text()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = content
	var clip := _write_clipboard(content)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(result["written"]) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = content
	_last_copy_result = result
	var message := ""
	if str(result["status"]) == "copied":
		message = "Copied %d manifest rows." % rows
	else:
		message = "Clipboard unavailable; %d manifest rows recorded." % rows
	_set_detail_status(message, "copy")
	return result


## Export the selected pack manifest summary as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Empty/absent/unavailable/oversized states refuse before any
## filesystem write, and failed writes remove their temp file without touching
## the final file. `path` overrides `user://exports/mod_detail.tsv`.
func export_manifest_detail(path: String = "") -> Dictionary:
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
	var refusal := _detail_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["error"] = reason
		_last_export_result = result
		_set_detail_status(_manifest_refusal_message(status, reason, "export"), "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		_set_detail_status(_manifest_refusal_message("too_large", "too_large", "export"), "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/"):
		target = target.path_join(export_filename())
	var written := _write_export_file(content, target)
	if not bool(written["ok"]):
		var fail_reason := str(written["error"])
		result["status"] = "failed"
		result["error"] = fail_reason
		_last_export_result = result
		_set_detail_status("Export failed: %s." % fail_reason, "export")
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = str(written["path"])
	result["file"] = str(written["file"])
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = str(written["path"])
	_last_exported_text = content
	_last_export_result = result
	_set_detail_status(
		"Exported %d manifest rows to %s."
		% [rows, str(written["path"]).get_file()],
		"export"
	)
	return result


func _on_copy_pressed() -> void:
	copy_manifest_detail()


func _on_export_pressed() -> void:
	export_manifest_detail()


# --- Selection table Copy / Export TSV ---------------------------------------

func selection_copy_button() -> Button:
	return _selection_copy_button


func selection_export_button() -> Button:
	return _selection_export_button


func selection_actions_visible() -> bool:
	return (
		_selection_copy_button != null and _selection_copy_button.visible
		and not _selection_copy_button.disabled
		and _selection_export_button != null and _selection_export_button.visible
		and not _selection_export_button.disabled
	)


func selection_status_text() -> String:
	return _selection_status_text


func selection_status_visible() -> bool:
	return _selection_status_label != null and _selection_status_label.visible


func last_selection_copied_text() -> String:
	return _last_selection_copied_text


func last_selection_exported_text() -> String:
	return _last_selection_exported_text


func last_selection_export_path() -> String:
	return _last_selection_export_path


func last_selection_copy_result() -> Dictionary:
	return _last_selection_copy_result.duplicate(true)


func last_selection_export_result() -> Dictionary:
	return _last_selection_export_result.duplicate(true)


func selection_copy_requests() -> int:
	return _selection_copy_requests


func selection_export_requests() -> int:
	return _selection_export_requests


func selection_export_filename() -> String:
	return ModSelection.EXPORT_FILENAME


func selection_export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(selection_export_filename())


func selection_export_columns() -> Array:
	return ModSelection.export_columns(_i18n)


## Every pack row in payload order, independent of the selected index, filter,
## and scroll.
func selection_export_rows() -> Array:
	return ModSelection.export_rows(
		_i18n, _ordered_packs, _enabled_ids, _applied_ids, _errors
	)


func selection_export_text() -> String:
	if not _selection_refusal().is_empty():
		return ""
	return ModSelection.build_export_text(
		_i18n, _ordered_packs, _enabled_ids, _applied_ids, _errors
	)


func selection_export_within_bounds() -> bool:
	if not _selection_refusal().is_empty():
		return false
	var rows := selection_export_rows()
	var text := ModSelection.build_export_text(
		_i18n, _ordered_packs, _enabled_ids, _applied_ids, _errors
	)
	return ModSelection.within_bounds(text, rows.size(), _export_max_rows, _export_max_bytes)


## Refusal for unavailable/empty selection tables. Never reads pack directories
## or touches mods.cfg.
func _selection_refusal() -> Dictionary:
	if not _load_error.is_empty():
		return {"status": "unavailable", "reason": _load_error}
	if _ordered_packs.is_empty():
		return {"status": "empty", "reason": "empty"}
	if selection_export_rows().is_empty():
		return {"status": "empty", "reason": "empty"}
	return {}


func _update_selection_actions() -> void:
	if _selection_copy_button == null or _selection_export_button == null:
		return
	var available := _selection_refusal().is_empty()
	for button in [_selection_copy_button, _selection_export_button]:
		button.visible = true
		button.disabled = not available
		button.focus_mode = Control.FOCUS_ALL if available else Control.FOCUS_NONE
		if not available and button.has_focus():
			button.release_focus()
	if not available and (_focus == "copy_selection" or _focus == "export_selection"):
		_focus = "list"
		_focus_selected_row()
		_update_focus_label()


func _selection_refusal_message(status: String, reason: String, kind: String) -> String:
	var verb := "copy" if kind == "copy" else "export"
	if status == "empty":
		return _i18n.t("base.ui.mod_selection.export.status.%s_empty" % verb)
	if reason == "too_large":
		return _i18n.t("base.ui.mod_selection.export.status.%s_too_large" % verb)
	return _i18n.t("base.ui.mod_selection.export.status.%s_unavailable_panel" % verb)


func _set_selection_status(text: String, kind: String) -> void:
	var bounded := _bounded_detail_status(text)
	_selection_status_text = bounded
	_last_announcement = bounded
	_last_announcement_kind = kind
	_announce_count += 1
	if _selection_status_label != null:
		_selection_status_label.text = bounded
		_selection_status_label.visible = true
		_selection_status_label.accessibility_name = _i18n.t(
			"base.ui.mod_selection.export.a11y.status"
		)
		_selection_status_label.accessibility_description = _bounded(bounded)
		_selection_status_label.accessibility_live = A11Y_LIVE_POLITE


## Record the full selection table in the clipboard. Headless reports the
## unavailable clipboard instead of pretending it wrote; empty/unavailable/
## oversize states refuse with an explicit status and write nothing.
func copy_selection_table() -> Dictionary:
	_selection_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "",
	}
	var refusal := _selection_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["reason"] = reason
		_last_selection_copy_result = result
		_set_selection_status(_selection_refusal_message(status, reason, "copy"), "copy")
		return result
	var rows := selection_export_rows().size()
	result["rows"] = rows
	if not selection_export_within_bounds():
		result["status"] = "too_large"
		result["reason"] = "too_large"
		_last_selection_copy_result = result
		_set_selection_status(
			_selection_refusal_message("too_large", "too_large", "copy"), "copy"
		)
		return result
	var content := selection_export_text()
	result["ok"] = true
	result["text"] = content
	var clip := _write_clipboard(content)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(result["written"]) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_selection_copied_text = content
	_last_selection_copy_result = result
	var message := ""
	if str(result["status"]) == "copied":
		message = _i18n.t(
			"base.ui.mod_selection.export.status.copied",
			{"rows": _i18n.format_int(rows)}
		)
	else:
		message = _i18n.t(
			"base.ui.mod_selection.export.status.copy_unavailable",
			{"rows": _i18n.format_int(rows)}
		)
	_set_selection_status(message, "copy")
	return result


## Export the full selection table as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Empty/unavailable/oversized states refuse before any filesystem write,
## and failed writes remove their temp file without touching the final file.
## `path` overrides `user://exports/mod_selection.tsv`.
func export_selection_table(path: String = "") -> Dictionary:
	_selection_export_requests += 1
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
	var refusal := _selection_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["error"] = reason
		_last_selection_export_result = result
		_set_selection_status(_selection_refusal_message(status, reason, "export"), "export")
		return result
	var rows := selection_export_rows().size()
	result["rows"] = rows
	if not selection_export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_selection_export_result = result
		_set_selection_status(
			_selection_refusal_message("too_large", "too_large", "export"), "export"
		)
		return result
	var content := selection_export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = selection_export_path()
	elif target.ends_with("/"):
		target = target.path_join(selection_export_filename())
	var written := _write_export_file(content, target)
	if not bool(written["ok"]):
		result["status"] = "failed"
		result["error"] = str(written["error"])
		_last_selection_export_result = result
		_set_selection_status(
			_i18n.t(
				"base.ui.mod_selection.export.status.export_failed",
				{"reason": str(written["error"])}
			),
			"export"
		)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = str(written["path"])
	result["file"] = str(written["file"])
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_selection_export_path = str(written["path"])
	_last_selection_exported_text = content
	_last_selection_export_result = result
	_set_selection_status(
		_i18n.t(
			"base.ui.mod_selection.export.status.exported",
			{"rows": _i18n.format_int(rows), "file": str(written["path"]).get_file()}
		),
		"export"
	)
	return result


func _on_selection_copy_pressed() -> void:
	copy_selection_table()


func _on_selection_export_pressed() -> void:
	export_selection_table()


## Atomic export writer shared by the manifest-detail and selection tables:
## `.tmp` sibling plus rename, parent directories created, directory targets
## refused, and a failed write removes its temp file without touching the final
## file. Returns `{"ok", "error", "path", "file"}`.
func _write_export_file(content: String, target: String) -> Dictionary:
	var result := {"ok": false, "error": "", "path": "", "file": target}
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "target_is_directory"
	else:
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
	result["ok"] = fail_reason.is_empty()
	result["error"] = fail_reason
	if result["ok"]:
		result["path"] = abs_path
		result["file"] = target
	return result


func _render_errors() -> void:
	if _errors_title == null or _errors_list == null:
		return
	_errors_title.text = "Load errors (%s)" % _i18n.format_int(_errors.size())
	_errors_list.clear()
	if _errors.is_empty():
		_errors_list.add_item("No errors.")
		_errors_list.set_item_disabled(0, true)
		return
	for index in range(_errors.size()):
		_errors_list.add_item("%s. %s" % [str(index + 1), str(_errors[index])])


func _refresh_state_label() -> void:
	if _state_label == null:
		return
	_state_label.text = "Format %s · %s %s · %s enabled · %s %s · order %s" % [
		_i18n.format_int(_format_version),
		_i18n.format_int(_ordered_packs.size()),
		_plural(_ordered_packs.size(), "pack", "packs"),
		_i18n.format_int(_applied_ids.size()),
		_i18n.format_int(_errors.size()),
		_plural(_errors.size(), "error", "errors"),
		_order_text(),
	]


func _set_message(text: String, is_error: bool) -> void:
	if _message_label == null:
		return
	_message_is_error = is_error
	_message_label.text = text
	_theme_color(_message_label, &"font_color", ERROR_ROLE if is_error else OK_ROLE)
	_refresh_accessibility()


func _status_text(pack: Dictionary) -> String:
	if bool(pack.get("_missing", false)):
		return "error · listed in load order but missing from packs"
	var status := str(pack.get("status", "ok")).strip_edges()
	if status.is_empty():
		status = "ok"
	var message := str(pack.get("message", "")).strip_edges()
	if status == "ok":
		return "ok"
	return "%s · %s" % [status, message if not message.is_empty() else "no message"]


func _text_or_dash(value) -> String:
	var text := str(value).strip_edges()
	return text if not text.is_empty() else "—"


func _format_list(value) -> String:
	if value == null:
		return "—"
	if value is PackedStringArray or value is Array:
		var parts := PackedStringArray()
		for item in value:
			parts.append(str(item))
		return "—" if parts.is_empty() else ", ".join(parts)
	return str(value)


func _order_text() -> String:
	if _order.is_empty():
		return "—"
	return " → ".join(_packed_order())


func _order_marker() -> String:
	if _order.is_empty():
		return "none"
	return ",".join(_packed_order())


func _packed_order() -> PackedStringArray:
	var parts := PackedStringArray()
	for id in _order:
		parts.append(str(id))
	return parts


func _plural(count: int, singular: String, plural: String) -> String:
	return singular if count == 1 else plural


func _format_ids(ids: Array) -> String:
	if ids.is_empty():
		return "none"
	var parts := PackedStringArray()
	for value in ids:
		parts.append(str(value))
	return ", ".join(parts)


func _on_reload_pressed() -> void:
	_reload()


func _on_save_pressed() -> void:
	save_selection()


func _on_reset_pressed() -> void:
	reset_selection()


func _on_check_pressed() -> void:
	if not _check_path.is_empty():
		check_world_save(_check_path)
		return
	var dialog := FileDialog.new()
	dialog.title = "Refuse world save"
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; Townsmith world save"])
	UiDirection.apply_window(dialog, ui_direction())
	dialog.file_selected.connect(
		func(path: String) -> void:
			_check_path = path
			check_world_save(path)
			dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.6)


func _reload() -> void:
	_load_payload()
	_load_live_pack_state()
	_rebuild_live_rows()
	_render()
	if _load_error.is_empty():
		_set_message("Reloaded pack payload and selection.", false)
	else:
		_set_message("Cannot read payload (%s)." % _load_error, true)


# --- Focus and navigation ----------------------------------------------------

func _focus_display(focus: String) -> String:
	match focus:
		"search":
			return "Search packs"
		"clear":
			return "Clear filter"
		"list":
			return "Packs"
		"copy":
			return "Copy manifest detail"
		"export":
			return "Export manifest TSV"
		"copy_selection":
			return _i18n.t("base.ui.mod_selection.export.focus.copy")
		"export_selection":
			return _i18n.t("base.ui.mod_selection.export.focus.export")
		"errors":
			return "Load errors"
		"reload":
			return "Reload file"
		"live_pack":
			return _i18n.t("base.ui.mod_live_pack.focus.live_pack")
		"live_apply":
			return _i18n.t("base.ui.mod_live_pack.focus.live_apply")
		"live_cancel":
			return _i18n.t("base.ui.mod_live_pack.focus.live_cancel")
		"open_browser":
			return _i18n.t("base.ui.mod_live_pack.focus.browser")
	return focus


func _update_focus_label() -> void:
	if _focus_label == null:
		return
	_focus_label.text = "Focus: %s" % _focus_display(_focus)
	_focus_label.accessibility_name = "Focus"
	var focus_text := (
		"Current focus: %s. Type to filter packs; Up/Down steps visible packs; "
		+ "Left/Right or Tab moves the focus ring; Enter toggles the focused pack, "
		+ "submits the search, or activates a Copy/Export TSV action (manifest "
		+ "detail or the full selection); Ctrl+C copies the selected pack manifest "
		+ "detail; S saves the selection, R resets to all; Escape clears a "
		+ "non-empty filter first, then returns to the pack list."
	) % _focus_display(_focus)
	_focus_label.accessibility_description = _bounded(focus_text)
	_focus_label.accessibility_live = A11Y_LIVE_POLITE


func _set_focus(focus: String) -> void:
	_focus = focus
	match focus:
		"search":
			if _search_edit != null:
				_search_edit.grab_focus()
		"clear":
			if _clear_button != null:
				_clear_button.grab_focus()
		"list":
			_focus_selected_row()
		"copy":
			if _copy_button != null and not _copy_button.disabled:
				_copy_button.grab_focus()
		"export":
			if _export_button != null and not _export_button.disabled:
				_export_button.grab_focus()
		"copy_selection":
			if _selection_copy_button != null and not _selection_copy_button.disabled:
				_selection_copy_button.grab_focus()
		"export_selection":
			if _selection_export_button != null and not _selection_export_button.disabled:
				_selection_export_button.grab_focus()
		"errors":
			if _errors_list != null:
				_errors_list.grab_focus()
		"reload":
			if _reload_button != null:
				_reload_button.grab_focus()
		"live_pack":
			_focus_live_row()
		"live_apply":
			if _live_apply_button != null and not _live_apply_button.disabled:
				_live_apply_button.grab_focus()
		"live_cancel":
			if _live_cancel_button != null and not _live_cancel_button.disabled:
				_live_cancel_button.grab_focus()
		"open_browser":
			if _open_browser_button != null:
				_open_browser_button.grab_focus()
	_update_focus_label()


func _focus_selected_row() -> void:
	if _visible_indices.is_empty():
		return
	if _selected_index < 0 or _selected_index >= _rows.size():
		return
	var row = _rows[_selected_index]
	if row != null and is_instance_valid(row) and row.visible:
		row.grab_focus()


func _select_index(index: int) -> void:
	if index < 0 or index >= _ordered_packs.size():
		return
	if filter_active() and not _visible_indices.is_empty() and not _visible_indices.has(index):
		return
	_selected_index = index
	if _focus == "list":
		_focus_selected_row()
	_render_selection()
	_update_focus_label()
	_refresh_accessibility()


## Apply one named navigation action and return the resulting snapshot.
## Unknown actions are ignored and leave the last action unchanged. This is
## the synthetic entry point used by the headless smoke; live keyboard and
## joypad events call the same dispatch through `_unhandled_input`.
func gamepad_action(action: String) -> Dictionary:
	_dispatch_action(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"focus": _focus,
		"selected": _selected_index,
		"selected_id": (
			str((_ordered_packs[_selected_index] as Dictionary).get("id", ""))
			if _selected_index >= 0 and _selected_index < _ordered_packs.size()
			else ""
		),
		"packs": _ordered_packs.size(),
		"order": _order_marker(),
		"enabled": _enabled_marker(),
		"applied": _applied_marker(),
		"errors": _errors.size(),
		"live_selected": _live_staged_id,
		"live_persisted": _live_persisted_id,
		"live_applied": _live_applied_id,
	}


func _enabled_marker() -> String:
	if _enabled_ids.is_empty():
		return "none"
	var parts := PackedStringArray()
	for id in _enabled_ids:
		parts.append(str(id))
	return ",".join(parts)


func _applied_marker() -> String:
	if _applied_ids.is_empty():
		return "none"
	var parts := PackedStringArray()
	for id in _applied_ids:
		parts.append(str(id))
	return ",".join(parts)


func _dispatch_action(action: String) -> bool:
	if not (GAMEPAD_ACTIONS.has(action) or EXTRA_ACTIONS.has(action)):
		return false
	var handled := false
	match action:
		"ui_up":
			handled = _step_selection(-1)
		"ui_down":
			handled = _step_selection(1)
		"ui_left":
			handled = _move_focus(-1)
		"ui_right":
			handled = _move_focus(1)
		"ui_accept":
			handled = _accept_focused()
		"ui_cancel":
			handled = _cancel_focus()
		"save_selection":
			handled = save_selection()
		"reset_selection":
			handled = reset_selection()
		"copy_detail":
			copy_manifest_detail()
			handled = true
		"export_detail":
			export_manifest_detail()
			handled = true
		"copy_selection":
			copy_selection_table()
			handled = true
		"export_selection":
			export_selection_table()
			handled = true
		"focus_next":
			handled = _move_focus(1)
		"focus_prev":
			handled = _move_focus(-1)
	if not handled:
		return false
	_gamepad_active = action != "ui_cancel"
	_last_action = action
	return true


func _step_selection(step: int) -> bool:
	if _focus == "live_pack":
		return _step_live_selection(step)
	if _ordered_packs.is_empty() or _visible_indices.is_empty():
		return false
	_focus = "list"
	var index := _selected_index
	var pos := _visible_indices.find(index)
	if pos < 0:
		index = int(_visible_indices[0])
	else:
		index = int(_visible_indices[posmod(pos + step, _visible_indices.size())])
	_select_index(index)
	_focus_selected_row()
	_update_focus_label()
	return true


func _move_focus(direction: int) -> bool:
	var ring := _focus_ring_entries()
	var index := ring.find(_focus)
	if index < 0:
		index = 0
	var focus: String = ring[posmod(index + direction, ring.size())]
	_set_focus(focus)
	return true


func _focus_ring_entries() -> Array:
	var ring: Array = []
	for entry in GAMEPAD_FOCUS_RING:
		if entry == "copy" and (_copy_button == null or _copy_button.disabled):
			continue
		if entry == "export" and (_export_button == null or _export_button.disabled):
			continue
		if entry == "copy_selection" and (
			_selection_copy_button == null or _selection_copy_button.disabled
		):
			continue
		if entry == "export_selection" and (
			_selection_export_button == null or _selection_export_button.disabled
		):
			continue
		if entry == "live_apply" and (
			_live_apply_button == null or _live_apply_button.disabled
		):
			continue
		if entry == "live_cancel" and (
			_live_cancel_button == null or _live_cancel_button.disabled
		):
			continue
		ring.append(entry)
	if ring.is_empty():
		ring = ["list"]
	return ring


func _accept_focused() -> bool:
	match _focus:
		"search":
			_submit_search()
			return true
		"clear":
			clear_filter()
			return true
		"list":
			if _ordered_packs.is_empty() or _visible_indices.is_empty():
				return false
			if not _visible_indices.has(_selected_index):
				return false
			var id := str((_ordered_packs[_selected_index] as Dictionary).get("id", ""))
			if id.is_empty() or bool((_ordered_packs[_selected_index] as Dictionary).get("_missing", false)):
				return false
			return set_pack_enabled(id, not _enabled_ids.has(id))
		"copy":
			copy_manifest_detail()
			return true
		"export":
			export_manifest_detail()
			return true
		"copy_selection":
			copy_selection_table()
			return true
		"export_selection":
			export_selection_table()
			return true
		"errors":
			if _errors_list != null:
				_errors_list.grab_focus()
			return true
		"reload":
			_reload()
			return true
		"live_pack":
			var live_index := _live_focused_row_index()
			if live_index < 0 or live_index >= _live_row_ids.size():
				return false
			return select_live_pack(str(_live_row_ids[live_index]))
		"live_apply":
			return apply_live_pack()
		"live_cancel":
			return cancel_live_pack()
		"open_browser":
			open_content_browser()
			return true
	return false


func _cancel_focus() -> bool:
	if not _normalized_filter_query().is_empty():
		clear_filter()
		return true
	_focus = "list"
	_focus_selected_row()
	_update_focus_label()
	return true


func _unhandled_input(event: InputEvent) -> void:
	var action := _action_for_event(event)
	if action.is_empty():
		return
	if _dispatch_action(action):
		get_viewport().set_input_as_handled()


func _action_for_event(event: InputEvent) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return ""
		# While the search field owns focus, text-entry keys (letters, digits,
		# Space, Backspace, Home/End, Left/Right, S/R, ...) belong to the field
		# and never trigger panel or world hotkeys.
		if _search_edit != null and _search_edit.has_focus():
			match key.keycode:
				KEY_UP:
					return "ui_up"
				KEY_DOWN:
					return "ui_down"
				KEY_ENTER, KEY_KP_ENTER:
					return "ui_accept"
				KEY_ESCAPE:
					return "ui_cancel"
				KEY_TAB:
					return "focus_prev" if key.shift_pressed else "focus_next"
				_:
					return ""
		if _focus != "search" and key.ctrl_pressed and key.keycode == KEY_C:
			return "copy_detail"
		match key.keycode:
			KEY_UP:
				return "ui_up"
			KEY_DOWN:
				return "ui_down"
			KEY_LEFT:
				return "ui_left"
			KEY_RIGHT:
				return "ui_right"
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				return "ui_accept"
			KEY_TAB:
				return "focus_prev" if key.shift_pressed else "focus_next"
			KEY_ESCAPE:
				return "ui_cancel"
			KEY_S:
				return "save_selection"
			KEY_R:
				return "reset_selection"
		return ""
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
			JOY_BUTTON_Y:
				return "save_selection"
			JOY_BUTTON_X:
				return "reset_selection"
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


# --- UI construction ---------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	Design.set_refresh_role(
		background, "background", func() -> void: background.color = Design.bg()
	)
	background.color = Design.bg()
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_top", Design.SPACE_L)
	margin.add_theme_constant_override("margin_right", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_bottom", Design.SPACE_L)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", Design.SPACE_M)
	margin.add_child(root)

	_title_label = Label.new()
	_title_label.text = "Mod manager"
	_title_label.add_theme_font_size_override("font_size", Design.TYPE_DISPLAY)
	_theme_color(_title_label, &"font_color", TEXT_ROLE)
	root.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.text = (
		"Resolved pack load order (docs/91 §8) with a local single-player "
		+ "selection. By default the rows come from the bridge "
		+ "`content_packs_json`; a fixture JSON payload stands in when the "
		+ "bridge is unavailable. Toggle a row, then Save selection. Rows keep "
		+ "the discovered order; there are no reordering controls. The server "
		+ "stays authoritative for order and selection in multiplayer."
	)
	_theme_color(_subtitle_label, &"font_color", MUTED_ROLE)
	_subtitle_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_subtitle_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_subtitle_label)

	root.add_child(_build_toolbar())

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	columns.add_child(_build_list_panel())
	columns.add_child(_build_detail_panel())

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)

	_footer_label = Label.new()
	_footer_label.text = (
		"Single-player: this page writes the local selection to `mods.cfg`. "
		+ "Multiplayer: the server remains authoritative for pack order and "
		+ "selection; a client never enables, disables, or reorders packs there."
	)
	_theme_color(_footer_label, &"font_color", MUTED_ROLE)
	_footer_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_footer_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_footer_label)

	_message_label = Label.new()
	_message_label.text = "Ready."
	_message_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_message_label, &"font_color", MUTED_ROLE)
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	footer.add_child(_message_label)


func _build_toolbar() -> Control:
	var panel := PanelContainer.new()
	_apply_panel_chrome(panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", Design.SPACE_S)
	panel.add_child(row)

	var payload_label := Label.new()
	payload_label.text = "Payload"
	row.add_child(payload_label)

	_path_label = Label.new()
	_path_label.text = "—"
	_theme_color(_path_label, &"font_color", MUTED_ROLE)
	_path_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_path_label.clip_text = true
	row.add_child(_path_label)

	_save_button = Button.new()
	_save_button.text = "Save selection"
	_save_button.tooltip_text = (
		"Writes [packs] enabled to the local mods.cfg. Multiplayer selection stays server-owned."
	)
	_save_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_save_button, Design.BUTTON_PRIMARY)
	_save_button.pressed.connect(_on_save_pressed)
	row.add_child(_save_button)

	_reset_button = Button.new()
	_reset_button.text = "Reset to all"
	_reset_button.tooltip_text = "Re-enables every discovered pack and writes the selection."
	_reset_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_reset_button)
	_reset_button.pressed.connect(_on_reset_pressed)
	row.add_child(_reset_button)

	_check_button = Button.new()
	_check_button.text = "Refuse world save…"
	_check_button.tooltip_text = (
		"Compares a saved world's content identity with the active selection; mismatches open the content-mismatch screen."
	)
	_check_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_check_button)
	_check_button.pressed.connect(_on_check_pressed)
	row.add_child(_check_button)

	_reload_button = Button.new()
	_reload_button.text = "Reload file"
	_reload_button.tooltip_text = "Re-reads the JSON payload and mods.cfg. No files are written."
	_reload_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_reload_button)
	_reload_button.pressed.connect(_on_reload_pressed)
	row.add_child(_reload_button)

	_focus_label = Label.new()
	_focus_label.text = "Focus: Packs"
	_theme_color(_focus_label, &"font_color", TEXT_ROLE)
	_focus_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_focus_label.clip_text = true
	_focus_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_focus_label)

	_state_label = Label.new()
	_theme_color(_state_label, &"font_color", MUTED_ROLE)
	_state_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_state_label.clip_text = true
	_state_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_state_label)
	return panel


func _build_list_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(600.0, 0.0)
	_apply_panel_chrome(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", Design.SPACE_S)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = "Packs (resolved load order)"
	heading.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_color(heading, &"font_color", TEXT_ROLE)
	box.add_child(heading)

	var hint := Label.new()
	hint.text = (
		"Rows follow the payload `order` array exactly. Toggle a row to include "
		+ "or exclude it from the local single-player selection; order stays as "
		+ "discovered. The server remains authoritative in multiplayer."
	)
	_theme_color(hint, &"font_color", MUTED_ROLE)
	hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	var filter_bar := HBoxContainer.new()
	filter_bar.name = "PackFilterBar"
	filter_bar.add_theme_constant_override("separation", Design.SPACE_S)
	box.add_child(filter_bar)

	_search_edit = LineEdit.new()
	_search_edit.name = "PackFilterSearch"
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.custom_minimum_size = Vector2(0.0, 30.0)
	_search_edit.max_length = 64
	_search_edit.focus_mode = Control.FOCUS_ALL
	_search_edit.placeholder_text = "Search packs by id, name, version, or requirement"
	_search_edit.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_search_edit, &"font_color", TEXT_ROLE)
	_theme_color(_search_edit, &"font_placeholder_color", "text_faint")
	Design.set_style_role(_search_edit, &"normal", func() -> StyleBox: return Design.input())
	Design.set_style_role(_search_edit, &"focus", func() -> StyleBox: return Design.input_focus())
	_search_edit.text_changed.connect(_on_search_text_changed)
	_search_edit.text_submitted.connect(_on_search_submitted)
	_search_edit.gui_input.connect(_on_search_gui_input)
	_search_edit.focus_entered.connect(_on_search_focus_entered)
	filter_bar.add_child(_search_edit)

	_clear_button = Button.new()
	_clear_button.name = "PackFilterClear"
	_clear_button.text = "Clear"
	_clear_button.tooltip_text = "Clears the pack filter and shows every row in load order."
	_clear_button.focus_mode = Control.FOCUS_ALL
	_clear_button.custom_minimum_size = Vector2(0.0, 30.0)
	_apply_button_chrome(_clear_button, Design.BUTTON_GHOST)
	_clear_button.pressed.connect(_on_clear_pressed)
	_clear_button.focus_entered.connect(_on_clear_focus_entered)
	filter_bar.add_child(_clear_button)

	_filter_status = Label.new()
	_filter_status.name = "PackFilterStatus"
	_filter_status.text = "Showing 0 of 0 packs"
	_theme_color(_filter_status, &"font_color", MUTED_ROLE)
	_filter_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.focus_mode = Control.FOCUS_NONE
	box.add_child(_filter_status)

	_no_match_label = Label.new()
	_no_match_label.name = "PackFilterNoMatch"
	_no_match_label.text = "No packs match this filter."
	_theme_color(_no_match_label, &"font_color", ERROR_ROLE)
	_no_match_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_no_match_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_no_match_label.focus_mode = Control.FOCUS_NONE
	_no_match_label.visible = false
	box.add_child(_no_match_label)

	var selection_actions := HBoxContainer.new()
	selection_actions.name = "SelectionActions"
	selection_actions.add_theme_constant_override("separation", Design.SPACE_S)
	box.add_child(selection_actions)

	_selection_copy_button = Button.new()
	_selection_copy_button.name = "SelectionCopy"
	_selection_copy_button.text = _i18n.t("base.ui.mod_selection.export.copy")
	_selection_copy_button.tooltip_text = (
		"Copy every pack row and its selection state as deterministic TSV. "
		+ "Read-only; never changes mods.cfg or reads pack directories."
	)
	_selection_copy_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_selection_copy_button)
	_selection_copy_button.pressed.connect(_on_selection_copy_pressed)
	_selection_copy_button.focus_entered.connect(_on_selection_copy_focus_entered)
	selection_actions.add_child(_selection_copy_button)

	_selection_export_button = Button.new()
	_selection_export_button.name = "SelectionExport"
	_selection_export_button.text = _i18n.t("base.ui.mod_selection.export.export")
	_selection_export_button.tooltip_text = (
		"Write every pack row and its selection state to "
		+ "user://exports/mod_selection.tsv. Read-only; only the export file is "
		+ "written when activated."
	)
	_selection_export_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_selection_export_button)
	_selection_export_button.pressed.connect(_on_selection_export_pressed)
	_selection_export_button.focus_entered.connect(_on_selection_export_focus_entered)
	selection_actions.add_child(_selection_export_button)

	_selection_status_label = Label.new()
	_selection_status_label.name = "SelectionStatus"
	_selection_status_label.text = _i18n.t("base.ui.mod_selection.export.a11y.live_idle")
	_selection_status_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_selection_status_label, &"font_color", MUTED_ROLE)
	_selection_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_selection_status_label.accessibility_live = A11Y_LIVE_POLITE
	box.add_child(_selection_status_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "PackRows"
	_rows_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows_box)
	return panel


func _build_detail_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var detail_stack := VBoxContainer.new()
	detail_stack.name = "DetailStack"
	detail_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_stack.add_theme_constant_override("separation", Design.SPACE_M)
	scroll.add_child(detail_stack)

	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_panel_chrome(panel)
	detail_stack.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", Design.SPACE_XS)
	panel.add_child(box)

	_detail_title = Label.new()
	_detail_title.text = "No pack selected"
	_detail_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_color(_detail_title, &"font_color", TEXT_ROLE)
	box.add_child(_detail_title)

	_detail_id = _add_detail_label(box, "Id: —")
	_detail_version = _add_detail_label(box, "Version: —")
	_detail_namespace = _add_detail_label(box, "Namespace: —")
	_detail_requires = _add_detail_label(box, "Requires: —")
	_detail_provides = _add_detail_label(box, "Provides: —")
	_detail_path = _add_detail_label(box, "Path: —")
	_detail_status = _add_detail_label(box, "Status: —")

	_detail_action_row = HBoxContainer.new()
	_detail_action_row.name = "DetailActions"
	_detail_action_row.add_theme_constant_override("separation", Design.SPACE_S)
	box.add_child(_detail_action_row)

	_copy_button = Button.new()
	_copy_button.name = "DetailCopy"
	_copy_button.text = "Copy"
	_copy_button.tooltip_text = (
		"Copy the selected pack manifest summary as deterministic TSV. Read-only; "
		+ "never changes mods.cfg or reads pack directories."
	)
	_copy_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_copy_button)
	_copy_button.pressed.connect(_on_copy_pressed)
	_copy_button.focus_entered.connect(_on_copy_focus_entered)
	_detail_action_row.add_child(_copy_button)

	_export_button = Button.new()
	_export_button.name = "DetailExport"
	_export_button.text = "Export TSV"
	_export_button.tooltip_text = (
		"Write the selected pack manifest summary to user://exports/mod_detail.tsv. "
		+ "Read-only; only the export file is written when activated."
	)
	_export_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_export_button)
	_export_button.pressed.connect(_on_export_pressed)
	_export_button.focus_entered.connect(_on_export_focus_entered)
	_detail_action_row.add_child(_export_button)

	_detail_status_label = Label.new()
	_detail_status_label.name = "DetailStatus"
	_detail_status_label.text = "No manifest action yet."
	_detail_status_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_detail_status_label, &"font_color", MUTED_ROLE)
	_detail_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_status_label.accessibility_live = A11Y_LIVE_POLITE
	box.add_child(_detail_status_label)

	_errors_title = Label.new()
	_errors_title.text = "Load errors (0)"
	Design.section_label(_errors_title)
	_theme_color(_errors_title, &"font_color", MUTED_ROLE)
	_errors_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	box.add_child(_errors_title)

	_errors_list = ItemList.new()
	_errors_list.focus_mode = Control.FOCUS_ALL
	_errors_list.custom_minimum_size = Vector2(0.0, 140.0)
	_errors_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Design.set_style_role(_errors_list, &"focus", func() -> StyleBox: return Design.focus_ring())
	box.add_child(_errors_list)

	var hint := Label.new()
	hint.text = (
		"Top-level `errors` entries and per-pack `status:error` messages are "
		+ "listed here. They are read-only data from the payload."
	)
	_theme_color(hint, &"font_color", MUTED_ROLE)
	hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	detail_stack.add_child(_build_live_pack_panel())
	return scroll


func _build_live_pack_panel() -> PanelContainer:
	_live_panel = PanelContainer.new()
	_live_panel.name = "LivePackPanel"
	_live_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_panel_chrome(_live_panel)

	var box := VBoxContainer.new()
	box.name = "LivePackBox"
	box.add_theme_constant_override("separation", Design.SPACE_XS)
	_live_panel.add_child(box)

	_live_title = Label.new()
	_live_title.name = "LivePackTitle"
	_live_title.text = _i18n.t("base.ui.mod_live_pack.title")
	_live_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_color(_live_title, &"font_color", TEXT_ROLE)
	box.add_child(_live_title)

	_live_hint = Label.new()
	_live_hint.name = "LivePackHint"
	_live_hint.text = _i18n.t("base.ui.mod_live_pack.hint")
	_live_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_live_hint, &"font_color", MUTED_ROLE)
	_live_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_live_hint)

	_live_catalog_label = Label.new()
	_live_catalog_label.name = "LivePackCatalogStatus"
	_live_catalog_label.text = _i18n.t("base.ui.mod_live_pack.catalog.empty")
	_live_catalog_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_live_catalog_label, &"font_color", MUTED_ROLE)
	_live_catalog_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_live_catalog_label.accessibility_live = A11Y_LIVE_POLITE
	box.add_child(_live_catalog_label)

	_live_rows_box = VBoxContainer.new()
	_live_rows_box.name = "LivePackRows"
	_live_rows_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_live_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_live_rows_box)

	_live_preview_title = Label.new()
	_live_preview_title.name = "LivePackPreviewTitle"
	_live_preview_title.text = _i18n.t("base.ui.mod_live_pack.preview.title")
	_live_preview_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_color(_live_preview_title, &"font_color", TEXT_ROLE)
	box.add_child(_live_preview_title)

	_live_preview_label = Label.new()
	_live_preview_label.name = "LivePackPreview"
	_live_preview_label.text = _i18n.t("base.ui.mod_live_pack.preview.base")
	_live_preview_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_live_preview_label, &"font_color", TEXT_ROLE)
	_live_preview_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_live_preview_label.accessibility_live = A11Y_LIVE_POLITE
	box.add_child(_live_preview_label)

	_live_applied_title = Label.new()
	_live_applied_title.name = "LivePackAppliedTitle"
	_live_applied_title.text = _i18n.t("base.ui.mod_live_pack.applied.title")
	_live_applied_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_color(_live_applied_title, &"font_color", TEXT_ROLE)
	box.add_child(_live_applied_title)

	_live_applied_label = Label.new()
	_live_applied_label.name = "LivePackApplied"
	_live_applied_label.text = _i18n.t("base.ui.mod_live_pack.applied.base")
	_live_applied_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_live_applied_label, &"font_color", OK_ROLE)
	_live_applied_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_live_applied_label)

	_live_actions = VBoxContainer.new()
	_live_actions.name = "LivePackActions"
	_live_actions.add_theme_constant_override("separation", Design.SPACE_XS)
	box.add_child(_live_actions)
	var live_apply_row := HBoxContainer.new()
	live_apply_row.name = "LivePackApplyRow"
	live_apply_row.add_theme_constant_override("separation", Design.SPACE_S)
	_live_actions.add_child(live_apply_row)

	_live_apply_button = Button.new()
	_live_apply_button.name = "LivePackApply"
	_live_apply_button.text = _i18n.t("base.ui.mod_live_pack.apply")
	_live_apply_button.focus_mode = Control.FOCUS_ALL
	_live_apply_button.custom_minimum_size = Vector2(0.0, 30.0)
	_apply_button_chrome(_live_apply_button, Design.BUTTON_PRIMARY)
	_live_apply_button.pressed.connect(_on_live_apply_pressed)
	_live_apply_button.focus_entered.connect(_on_live_apply_focused)
	live_apply_row.add_child(_live_apply_button)

	_live_cancel_button = Button.new()
	_live_cancel_button.name = "LivePackCancel"
	_live_cancel_button.text = _i18n.t("base.ui.mod_live_pack.cancel")
	_live_cancel_button.focus_mode = Control.FOCUS_ALL
	_live_cancel_button.custom_minimum_size = Vector2(0.0, 30.0)
	_apply_button_chrome(_live_cancel_button)
	_live_cancel_button.pressed.connect(_on_live_cancel_pressed)
	_live_cancel_button.focus_entered.connect(_on_live_cancel_focused)
	live_apply_row.add_child(_live_cancel_button)

	_open_browser_button = Button.new()
	_open_browser_button.name = "LivePackOpenContentBrowser"
	_open_browser_button.text = _i18n.t("base.ui.mod_live_pack.browser")
	_open_browser_button.tooltip_text = _i18n.t(
		"base.ui.mod_live_pack.browser_tooltip"
	)
	_open_browser_button.focus_mode = Control.FOCUS_ALL
	_open_browser_button.custom_minimum_size = Vector2(0.0, 30.0)
	_apply_button_chrome(_open_browser_button)
	_open_browser_button.pressed.connect(_on_open_browser_pressed)
	_open_browser_button.focus_entered.connect(_on_open_browser_focused)
	_live_actions.add_child(_open_browser_button)

	_live_status_label = Label.new()
	_live_status_label.name = "LivePackStatus"
	_live_status_label.text = _i18n.t("base.ui.mod_live_pack.status.idle")
	_live_status_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_live_status_label, &"font_color", MUTED_ROLE)
	_live_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_live_status_label.accessibility_live = A11Y_LIVE_POLITE
	box.add_child(_live_status_label)
	return _live_panel


func _on_live_apply_pressed() -> void:
	apply_live_pack()


func _on_live_cancel_pressed() -> void:
	cancel_live_pack()


func _on_open_browser_pressed() -> void:
	open_content_browser()


## Test seam: override the scene-change call while still exercising the same
## launch helper and request diagnostics. An invalid callable restores the real
## `change_scene_to_file` path.
func set_browser_launch_callback(cb: Callable) -> void:
	_browser_launch_callback = cb


func open_browser_button() -> Button:
	return _open_browser_button


func browser_launch_requests() -> int:
	return _browser_launch_requests


func last_browser_launch() -> String:
	return _last_browser_launch


## Launch the read-only content browser over whatever live pack is currently
## held in the bridge slot. Never edits content, saves, or settings.
func open_content_browser() -> bool:
	_browser_launch_requests += 1
	_last_browser_launch = CONTENT_BROWSER_SCENE
	if _browser_launch_callback.is_valid():
		var accepted = _browser_launch_callback.call(CONTENT_BROWSER_SCENE)
		if accepted is bool and not accepted:
			_set_message("Cannot open content browser.", true)
			return false
		return true
	if get_tree() == null or not ResourceLoader.exists(CONTENT_BROWSER_SCENE):
		_set_message("Cannot open content browser.", true)
		return false
	var err := get_tree().change_scene_to_file(CONTENT_BROWSER_SCENE)
	if err != OK:
		_set_message("Cannot open content browser (error %d)." % err, true)
		return false
	return true


func _add_detail_label(box: VBoxContainer, text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(label, &"font_color", TEXT_ROLE)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(label)
	return label


## Apply one design-system button preset (`primary`, `secondary`, `ghost`,
## `danger`). The preset owns the surface, border, radius, disabled palette, and
## the 2 px focus ring; per-control overrides set afterwards still win. The kind
## is recorded so a live theme switch re-applies the matching preset.
func _apply_button_chrome(button: Button, kind: String = Design.BUTTON_SECONDARY) -> void:
	if button == null:
		return
	Design.set_refresh_role(button, "button_chrome", _render_button_chrome.bind(button, kind))
	_render_button_chrome(button, kind)


func _render_button_chrome(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


## Apply the shared list-row states to a pack row. The "selected" tint marks the
## row whose manifest is in the detail panel; the check icon still carries the
## enabled/disabled choice, so toggling never repaints the whole list. Each state
## is a style factory, so replay follows a live theme switch.
func _apply_row_chrome(index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var row: CheckButton = _rows[index]
	if row == null or not is_instance_valid(row):
		return
	var selected := index == _selected_index
	var selected_state := Design.ROW_SELECTED if selected else Design.ROW_NORMAL
	Design.set_style_role(row, &"normal", func() -> StyleBox: return Design.row_style(selected_state))
	Design.set_style_role(row, &"hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(row, &"pressed", func() -> StyleBox: return Design.row_style(selected_state))
	Design.set_style_role(row, &"hover_pressed", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(row, &"focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
	Design.set_style_role(row, &"disabled", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))


## Repaint the selected-row tint without rebuilding the list.
func _refresh_row_chrome() -> void:
	for index in range(_rows.size()):
		_apply_row_chrome(index)


## Map a pack row's data state to the palette: errors/missing use danger, an
## excluded pack is muted, and an included pack keeps the primary text tone.
func _apply_row_tone(index: int) -> void:
	if index < 0 or index >= _rows.size() or index >= _ordered_packs.size():
		return
	var row: CheckButton = _rows[index]
	if row == null or not is_instance_valid(row):
		return
	var pack: Dictionary = _ordered_packs[index]
	var id := str(pack.get("id", "")).strip_edges()
	var tone := TEXT_ROLE
	if bool(pack.get("_missing", false)) \
			or str(pack.get("status", "ok")).strip_edges() == "error":
		tone = ERROR_ROLE
	elif not _enabled_ids.has(id):
		tone = MUTED_ROLE
	for item in [
		&"font_color", &"font_hover_color", &"font_pressed_color",
		&"font_hover_pressed_color", &"font_focus_color",
	]:
		_theme_color(row, item, tone)
	_theme_color(row, &"font_disabled_color", "text_faint")
	_theme_color(row, &"checkbox_checked_color", "accent")
	_theme_color(row, &"checkbox_unchecked_color", "border_strong")
	_theme_color(row, &"button_checked_color", "accent")
	_theme_color(row, &"button_unchecked_color", "border_strong")


# --- Screen-reader semantics -------------------------------------------------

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


func accessibility_snapshot() -> Dictionary:
	var entries := {
		"title": _a11y_entry(_title_label, "heading"),
		"subtitle": _a11y_entry(_subtitle_label, "label"),
		"path": _a11y_entry(_path_label, "status"),
		"focus": _a11y_entry(_focus_label, "status"),
		"search": _a11y_entry(_search_edit, "text_field"),
		"clear_filter": _a11y_entry(_clear_button, "button"),
		"filter_status": _a11y_entry(_filter_status, "status"),
		"no_match": _a11y_entry(_no_match_label, "status"),
		"list": _a11y_entry(_rows_box, "list"),
		"detail_title": _a11y_entry(_detail_title, "heading"),
		"detail_id": _a11y_entry(_detail_id, "label"),
		"detail_version": _a11y_entry(_detail_version, "label"),
		"detail_namespace": _a11y_entry(_detail_namespace, "label"),
		"detail_requires": _a11y_entry(_detail_requires, "label"),
		"detail_provides": _a11y_entry(_detail_provides, "label"),
		"detail_path": _a11y_entry(_detail_path, "label"),
		"detail_status": _a11y_entry(_detail_status, "status"),
		"detail_copy": _a11y_entry(_copy_button, "button"),
		"detail_export": _a11y_entry(_export_button, "button"),
		"detail_action_status": _a11y_entry(_detail_status_label, "status"),
		"selection_copy": _a11y_entry(_selection_copy_button, "button"),
		"selection_export": _a11y_entry(_selection_export_button, "button"),
		"selection_action_status": _a11y_entry(_selection_status_label, "status"),
		"errors_title": _a11y_entry(_errors_title, "heading"),
		"errors": _a11y_entry(_errors_list, "list"),
		"save_selection": _a11y_entry(_save_button, "button"),
		"reset_selection": _a11y_entry(_reset_button, "button"),
		"check_world": _a11y_entry(_check_button, "button"),
		"reload": _a11y_entry(_reload_button, "button"),
		"footer": _a11y_entry(_footer_label, "label"),
		"state": _a11y_entry(_state_label, "status"),
		"message": _a11y_entry(_message_label, "status"),
		"live_title": _a11y_entry(_live_title, "heading"),
		"live_hint": _a11y_entry(_live_hint, "label"),
		"live_catalog": _a11y_entry(_live_catalog_label, "status"),
		"live_preview_title": _a11y_entry(_live_preview_title, "heading"),
		"live_preview": _a11y_entry(_live_preview_label, "status"),
		"live_applied_title": _a11y_entry(_live_applied_title, "heading"),
		"live_applied": _a11y_entry(_live_applied_label, "status"),
		"live_apply": _a11y_entry(_live_apply_button, "button"),
		"live_cancel": _a11y_entry(_live_cancel_button, "button"),
		"open_browser": _a11y_entry(_open_browser_button, "button"),
		"live_status": _a11y_entry(_live_status_label, "status"),
	}
	var toggles: Array = []
	for row in _rows:
		toggles.append(_a11y_entry(row, "toggle"))
	var live_rows: Array = []
	for row in _live_rows:
		live_rows.append(_a11y_entry(row, "radio" if row != null and not row.disabled else "button"))
	var unlabelled: Array[String] = []
	var longest := 0
	var live := {}
	for key in entries.keys():
		var entry: Dictionary = entries[key]
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append(str(key))
		longest = maxi(longest, str(entry["description"]).length())
		live[key] = entry["live"]
	for entry in toggles:
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append("toggle:" + name)
		longest = maxi(longest, description.length())
	for entry in live_rows:
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append("live_row:" + name)
		longest = maxi(longest, description.length())
	return {
		"entries": entries,
		"toggles": toggles,
		"live_rows": live_rows,
		"live": live,
		"rows": _row_texts(),
		"error_rows": _error_texts(),
		"order": _order.duplicate(),
		"enabled": _enabled_ids.duplicate(),
		"applied": _applied_ids.duplicate(),
		"filter": {
			"text": _filter_text,
			"query": _normalized_filter_query(),
			"active": filter_active(),
			"visible": _visible_indices.size(),
			"total": _ordered_packs.size(),
			"no_match": no_match_visible(),
		},
		"counts": {
			"total": entries.size(),
			"labelled": entries.size() + toggles.size() + live_rows.size() - unlabelled.size(),
			"unlabelled": unlabelled,
			"packs": _ordered_packs.size(),
			"toggles": toggles.size(),
			"live_rows": live_rows.size(),
			"errors": _errors.size(),
			"max_description": longest,
			"bound": MAX_A11Y_DESCRIPTION,
		},
	}


func _row_texts() -> Array:
	var rows: Array = []
	for row in _rows:
		if row != null and is_instance_valid(row) and row.visible:
			rows.append(row.text)
	return rows


func _error_texts() -> Array:
	var rows: Array = []
	if _errors_list == null:
		return rows
	for index in _errors_list.item_count:
		rows.append(_errors_list.get_item_text(index))
	return rows


func _refresh_accessibility() -> void:
	if _title_label == null:
		return
	_title_label.accessibility_name = "Mod manager"
	_title_label.accessibility_description = _bounded(
		"Mod and content-pack manager. Single-player: toggle packs, Save "
		+ "selection, or Reset to all. Multiplayer: the server remains "
		+ "authoritative for pack order and selection."
	)
	if _subtitle_label != null:
		_set_a11y_text(_subtitle_label, "About this panel", _subtitle_label.text)
	if _path_label != null:
		_path_label.accessibility_name = "Payload source"
		_path_label.accessibility_description = _bounded(
			"Pack source: %s. Path: %s. Selection file: %s."
			% [
				_source,
				_resolved_path if not _resolved_path.is_empty() else "none",
				_config_path,
			]
		)
	if _focus_label != null:
		_update_focus_label()
	if _search_edit != null:
		_search_edit.accessibility_name = "Search packs"
		_search_edit.accessibility_description = _bounded(
			"Filter the pack rows by id, name, version, or requirement text. "
			+ "Filtering changes only which rows are shown, never the saved selection."
		)
	if _clear_button != null:
		_clear_button.accessibility_name = "Clear pack filter"
		_clear_button.accessibility_description = _bounded(
			"Clears the search text and shows every pack row in the resolved load order."
		)
	if _filter_status != null:
		_filter_status.accessibility_name = "Pack filter status"
		_set_a11y_text(_filter_status, "Pack filter status", "Showing pack filter result count.")
	if _no_match_label != null:
		_no_match_label.accessibility_name = "Pack filter no matches"
		_no_match_label.accessibility_description = _bounded(
			"No packs match the current filter. Clear the filter or edit the search text."
		)
	if _rows_box != null:
		_rows_box.accessibility_name = "Packs in resolved load order"
		var selected_row := _selected_row_text()
		_rows_box.accessibility_description = _bounded(
			"%s %s in resolved load order; %s enabled; %s applied. Selected: %s."
			% [
				_i18n.format_int(_ordered_packs.size()),
				_plural(_ordered_packs.size(), "pack", "packs"),
				_i18n.format_int(_enabled_ids.size()),
				_i18n.format_int(_applied_ids.size()),
				selected_row if not selected_row.is_empty() else "none",
			]
		)
		_rows_box.accessibility_live = A11Y_LIVE_POLITE
	if _detail_title != null:
		_detail_title.accessibility_name = "Selected pack"
		_set_a11y_text(_detail_title, "Selected pack", _detail_title.text)
		_detail_title.accessibility_live = A11Y_LIVE_POLITE
	if _detail_id != null:
		_set_a11y_text(_detail_id, "Selected pack id", "Pack id in the payload.")
	if _detail_version != null:
		_set_a11y_text(_detail_version, "Selected pack version", "Pack version.")
	if _detail_namespace != null:
		_set_a11y_text(_detail_namespace, "Selected pack namespace", "Pack namespace.")
	if _detail_requires != null:
		_set_a11y_text(
			_detail_requires, "Selected pack requires", "Pack dependencies, in payload order."
		)
	if _detail_provides != null:
		_set_a11y_text(
			_detail_provides, "Selected pack provides", "Content ids provided by the pack."
		)
	if _detail_path != null:
		_set_a11y_text(_detail_path, "Selected pack path", "Pack path from the payload.")
	if _detail_status != null:
		_set_a11y_text(
			_detail_status, "Selected pack status", "Pack status and error message."
		)
	if _copy_button != null:
		_copy_button.accessibility_name = "Copy manifest detail"
		_copy_button.accessibility_description = _bounded(
			"Copies the selected pack manifest summary as TSV. Read-only; never changes mods.cfg."
		)
	if _export_button != null:
		_export_button.accessibility_name = "Export manifest TSV"
		_export_button.accessibility_description = _bounded(
			"Writes the selected pack manifest summary to user://exports/mod_detail.tsv. Read-only; only the export file is written."
		)
	if _selection_copy_button != null:
		_selection_copy_button.accessibility_name = _i18n.t(
			"base.ui.mod_selection.export.a11y.copy"
		)
		_selection_copy_button.accessibility_description = _bounded(
			_i18n.t("base.ui.mod_selection.export.a11y.copy_desc")
		)
	if _selection_export_button != null:
		_selection_export_button.accessibility_name = _i18n.t(
			"base.ui.mod_selection.export.a11y.export"
		)
		_selection_export_button.accessibility_description = _bounded(
			_i18n.t("base.ui.mod_selection.export.a11y.export_desc")
		)
	if _selection_status_label != null:
		_selection_status_label.accessibility_name = _i18n.t(
			"base.ui.mod_selection.export.a11y.status"
		)
		_selection_status_label.accessibility_description = _bounded(
			_selection_status_text
			if not _selection_status_text.is_empty()
			else _i18n.t("base.ui.mod_selection.export.a11y.live_idle")
		)
		_selection_status_label.accessibility_live = A11Y_LIVE_POLITE
	if _detail_status_label != null:
		_detail_status_label.accessibility_name = "Manifest action status"
		_detail_status_label.accessibility_description = _bounded(
			_detail_status_text if not _detail_status_text.is_empty() else "No manifest action yet."
		)
		_detail_status_label.accessibility_live = A11Y_LIVE_POLITE
	if _errors_title != null:
		_errors_title.accessibility_name = "Load errors heading"
		_set_a11y_text(_errors_title, "Load errors heading", _errors_title.text)
	if _errors_list != null:
		_errors_list.accessibility_name = "Load errors"
		var first_error := str(_errors[0]) if not _errors.is_empty() else "No errors."
		_errors_list.accessibility_description = _bounded(
			"%s %s. %s" % [
				_i18n.format_int(_errors.size()),
				_plural(_errors.size(), "error", "errors"),
				first_error,
			]
		)
		_errors_list.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if not _errors.is_empty() else A11Y_LIVE_POLITE
		)
	if _save_button != null:
		_save_button.accessibility_name = "Save selection"
		_save_button.accessibility_description = _bounded(
			"Writes [packs] enabled to the local mods.cfg. Single-player only; multiplayer stays server-authoritative."
		)
	if _reset_button != null:
		_reset_button.accessibility_name = "Reset to all"
		_reset_button.accessibility_description = _bounded(
			"Re-enables every discovered pack and writes the selection."
		)
	if _check_button != null:
		_check_button.accessibility_name = "Refuse world save"
		_check_button.accessibility_description = _bounded(
			"Compares a saved world's content identity with the active selection and shows the content-mismatch screen when they differ."
		)
	if _reload_button != null:
		_reload_button.accessibility_name = "Reload file"
		_reload_button.accessibility_description = _bounded(
			"Re-reads the JSON payload and mods.cfg. No files are written."
		)
	if _footer_label != null:
		_footer_label.accessibility_name = "Multiplayer authority notice"
		_set_a11y_text(_footer_label, "Multiplayer authority notice", _footer_label.text)
	if _state_label != null:
		_state_label.accessibility_name = "Panel state"
		_set_a11y_text(_state_label, "Panel state", _state_label.text)
	if _message_label != null:
		_message_label.accessibility_name = "Panel status"
		_set_a11y_text(_message_label, "Panel status", _message_label.text)
		_message_label.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _message_is_error else A11Y_LIVE_POLITE
		)
	_refresh_live_accessibility()


func _selected_row_text() -> String:
	if _visible_indices.is_empty():
		return ""
	if _selected_index < 0 or _selected_index >= _rows.size():
		return ""
	var row = _rows[_selected_index]
	if row == null or not is_instance_valid(row) or not row.visible:
		return ""
	return row.text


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


func _a11y_no_leak(snapshot: Dictionary) -> bool:
	var groups: Array = [snapshot["entries"]]
	if snapshot.has("toggles"):
		groups.append(snapshot["toggles"])
	if snapshot.has("live_rows"):
		groups.append(snapshot["live_rows"])
	for group in groups:
		if group is Dictionary:
			for key in group:
				var entry: Dictionary = group[key]
				for field in ["name", "description"]:
					if _a11y_text_leaks(str(entry[field])):
						return false
		elif group is Array:
			for entry in group:
				for field in ["name", "description"]:
					if _a11y_text_leaks(str(entry[field])):
						return false
	return true


func _a11y_text_leaks(text: String) -> bool:
	return text.contains("!base.ui.") or text.begins_with("!")


# --- Headless smoke ----------------------------------------------------------

func _run_smoke() -> void:
	print("MOD_MANAGER_SOURCE source=%s packs=%d" % [_source, _ordered_packs.size()])
	if not _load_error.is_empty():
		print("MOD_MANAGER status=failed reason=%s" % _load_error)
		get_tree().quit(1)
		return

	var status := "ok"
	var checks := 0

	checks += 1
	if _format_version != SUPPORTED_FORMAT:
		status = "format"
	checks += 1
	if _ordered_packs.size() != _order.size():
		status = "order_size"
	for index in range(_ordered_packs.size()):
		checks += 1
		if (
			status == "ok"
			and str((_ordered_packs[index] as Dictionary).get("id", ""))
			!= str(_order[index])
		):
			status = "order_%d" % index
	checks += 1
	if _rows.size() != _ordered_packs.size():
		status = "list_count"
	checks += 1
	for index in range(_rows.size()):
		var row = _rows[index]
		if row == null or not is_instance_valid(row):
			status = "row_instance"
			break
		if bool(row.button_pressed) != _enabled_ids.has(
			str((_ordered_packs[index] as Dictionary).get("id", "")).strip_edges()
		):
			status = "row_toggle"
			break
	checks += 1
	if _selected_index != 0:
		status = "selection"
	checks += 1
	if _applied_ids.size() != _count_applied_expected():
		status = "applied"
	checks += 1
	if _errors_list.item_count != maxi(1, _errors.size()):
		status = "errors_list"
	checks += 1
	if _footer_label == null or not _footer_label.text.contains("server"):
		status = "footer"

	# GD-02 bridge contract: the bridge source is only reported when the
	# optional `content_packs_json` call is actually present.
	checks += 1
	if _source == "bridge" and (_core == null or not _core.has_method("content_packs_json")):
		status = "bridge_contract"
	if _source == "fixture" and _bridge_unavailable:
		checks += 1
		if _payload_path != DEFAULT_PAYLOAD:
			status = "bridge_fallback_payload"

	# Empty payload contract. A payload with packs but no order is not
	# "empty": it renders the structural errors instead.
	if _raw_pack_count == 0 and _order.is_empty() and _ordered_packs.is_empty():
		print("MOD_MANAGER_EMPTY status=ok")
		get_tree().quit(0)
		return

	var gamepad := _run_gamepad_smoke()
	if status == "ok" and str(gamepad["status"]) != "ok":
		status = "gamepad_" + str(gamepad["status"])

	var a11y := _run_a11y_smoke()
	if status == "ok" and str(a11y["status"]) != "ok":
		status = "a11y_" + str(a11y["status"])

	var marker := "MOD_MANAGER status=%s packs=%d order=%s errors=%d" % [
		"ok" if status == "ok" else "failed",
		_ordered_packs.size(),
		_order_marker(),
		_errors.size(),
	]
	if status != "ok":
		marker += " reason=" + status
	print(marker)
	print(
		"MOD_MANAGER_SELECTION status=%s enabled=%s applied=%s configured=%d"
		% [
			"ok" if status == "ok" else "failed",
			_enabled_marker(),
			_applied_marker(),
			1 if _selection_configured else 0,
		]
	)
	if status != "ok":
		push_error("Mod manager smoke failed: " + status)
	get_tree().quit(0 if status == "ok" else 1)


func _run_gamepad_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	var start_index := _selected_index
	var start_focus := _focus
	var start_order := _order_marker()
	if _ordered_packs.is_empty():
		print("MOD_MANAGER_GAMEPAD status=setup checks=0")
		return {"status": "setup", "checks": 0}

	_select_index(0)
	_set_focus("list")

	var pad: Dictionary
	if _ordered_packs.size() >= 2:
		pad = gamepad_action("ui_down")
		checks += 1
		if int(pad["selected"]) != 1 or str(pad["focus"]) != "list":
			status = "down"
		pad = gamepad_action("ui_down")
		checks += 1
		if status == "ok" and int(pad["selected"]) != 0:
			status = "wrap_down"
		pad = gamepad_action("ui_up")
		checks += 1
		if status == "ok" and int(pad["selected"]) != 1:
			status = "wrap_up"
	else:
		pad = gamepad_action("ui_down")
		checks += 1
		if int(pad["selected"]) != 0:
			status = "single_down"

	pad = gamepad_action("ui_left")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "clear":
		status = "left_wrap"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "list":
		status = "right_wrap"
	# Detail action ring entries (copy, export) sit between list and errors.
	pad = gamepad_action("ui_right")
	pad = gamepad_action("ui_right")
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "errors":
		status = "right_errors"
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "errors":
		status = "accept_errors"
	pad = gamepad_action("ui_unknown")
	checks += 1
	if status == "ok" and (
		str(pad["focus"]) != "errors" or str(pad["last_action"]) != "ui_accept"
	):
		status = "unknown"
	pad = gamepad_action("ui_cancel")
	checks += 1
	if status == "ok" and (str(pad["focus"]) != "list" or bool(pad["active"])):
		status = "cancel"
	checks += 1
	if status == "ok" and _order_marker() != start_order:
		status = "order_mutated"

	# Leave the scene as the walkthrough found it for the accessibility and
	# marker blocks that follow.
	_select_index(start_index)
	_set_focus(start_focus)

	print("MOD_MANAGER_GAMEPAD status=%s checks=%d" % [status, checks])
	return {"status": status, "checks": checks}


func _run_a11y_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	var start_index := _selected_index
	var start_focus := _focus
	_i18n.set_locale("en")
	_selected_index = 0
	_focus = "list"
	_update_focus_label()
	_refresh_accessibility()
	var snap := accessibility_snapshot()
	var entries: Dictionary = snap["entries"]

	checks += 1
	if not (snap["counts"]["unlabelled"] as Array).is_empty():
		status = "unlabelled"

	var required := [
		"title",
		"subtitle",
		"path",
		"focus",
		"list",
		"detail_title",
		"detail_id",
		"detail_version",
		"detail_namespace",
		"detail_requires",
		"detail_provides",
		"detail_path",
		"detail_status",
		"errors_title",
		"errors",
		"reload",
		"footer",
		"state",
		"message",
		"open_browser",
	]
	for key in required:
		checks += 1
		if status == "ok" and not entries.has(key):
			status = "missing_" + str(key)

	checks += 1
	if status == "ok" and str(snap["live"]["list"]) != "polite":
		status = "live_list"
	checks += 1
	var expected_errors_live := "assertive" if not _errors.is_empty() else "polite"
	if status == "ok" and str(snap["live"]["errors"]) != expected_errors_live:
		status = "live_errors"
	checks += 1
	var expected_message_live := "assertive" if _message_is_error else "polite"
	if status == "ok" and str(snap["live"]["message"]) != expected_message_live:
		status = "live_message"
	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak"
	checks += 1
	if status == "ok" and int((snap["counts"] as Dictionary)["max_description"]) > MAX_A11Y_DESCRIPTION:
		status = "bound"
	checks += 1
	if status == "ok" and str(entries["title"]["name"]) != "Mod manager":
		status = "title_name"
	checks += 1
	if status == "ok" and not str(entries["list"]["description"]).contains(
		"%s %s" % [
			_i18n.format_int(_ordered_packs.size()),
			_plural(_ordered_packs.size(), "pack", "packs"),
		]
	):
		status = "list_count"
	checks += 1
	if status == "ok" and (snap["rows"] as Array).size() != _ordered_packs.size():
		status = "rows_count"
	checks += 1
	if status == "ok":
		var rows: Array = snap["rows"]
		for index in range(rows.size()):
			if not str(rows[index]).contains(str(_order[index])):
				status = "rows_order"
				break
	checks += 1
	if status == "ok" and not str(entries["detail_id"]["description"]).contains(
		str(_order[0]) if not _order.is_empty() else "—"
	):
		status = "detail_id"
	checks += 1
	if status == "ok" and not str(entries["state"]["description"]).contains("order"):
		status = "state_order"
	checks += 1
	if status == "ok" and not str(entries["footer"]["description"]).contains("server"):
		status = "footer_server"
	checks += 1
	if status == "ok" and not str(entries["reload"]["description"]).contains("No files"):
		status = "reload_read_only"
	checks += 1
	if status == "ok" and not str(entries["open_browser"]["description"]).to_lower().contains(
		"content browser"
	):
		status = "open_browser_desc"
	checks += 1
	if status == "ok" and not str(entries["errors"]["description"]).contains(
		"%s %s" % [
			_i18n.format_int(_errors.size()),
			_plural(_errors.size(), "error", "errors"),
		]
	):
		status = "errors_count"

	print("MOD_MANAGER_A11Y status=%s checks=%d" % [status, checks])

	_selected_index = start_index
	_focus = start_focus
	_render()
	return {"status": status, "checks": checks}
