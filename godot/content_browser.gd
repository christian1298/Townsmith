extends Control

## Standalone content browser over the held live content pack.
##
## The panel reads through the real `TownsmithCore` bridge:
## `content_definitions_json(kind, namespace, after, limit)` for bounded pages
## and `content_definition_json(kind, id)` for one selected definition. It
## never calls `load_live_content`/`clear_live_content` and never writes a
## world, save, profile, or settings file. The sole write is the explicit
## atomic TSV export to `user://exports/content_browser.tsv` (injectable for
## tests) when **Export TSV** is activated; Copy only records clipboard text
## and never touches the filesystem.
##
## Run standalone:
##   godot --path godot res://content_browser.tscn [-- --page-size N --locale de]
##
## Controls:
## - All plus the canonical six kinds (`materials`, `props`, `rooms`,
##   `recipes`, `buildings`, `tech`) are focusable kind buttons. Selecting one
##   resets the cursor and loads the first page.
## - A focusable search field filters the selected kind (All + six) in
##   canonical `(kind, id)` order. The filter scans the bridge deterministically
##   with cursor paging (200-entry bridge pages) up to a bounded cap of 1,024
##   entries, surfaces cap truncation honestly, trims whitespace, matches
##   case-insensitively over id, kind, name key, pack/version, source, and the
##   definition JSON value, and participates in `ui_focus.gd` text isolation.
## - Previous/Next page walk an explicit back-stack of exclusive `<kind>:<id>`
##   cursors from the bridge response (`next_after` / `truncated`) when no
##   filter is active; a filtered result pages locally in `page_size` chunks.
##   Next/Previous are disabled at the ends; short pages and exact-limit pages
##   follow the bridge `truncated` flag rather than a `count == limit` guess.
## - Rows follow the returned canonical `(kind, id)` order with no duplicates.
##   Selecting a row reads its single-definition parity payload and shows the
##   normalized authored `definition` JSON (display text bounded; tooltip keeps
##   the bounded full structure).
## - Focusable Copy and Export TSV buttons serialize the current deterministic
##   filtered result set (kind + namespace + search filter; not just the
##   visible page) as fixed-column TSV up to 1,024 rows / 1 MiB. Clipboard use
##   is honest (headless/unavailable/refused never claims copied); export writes
##   atomically through a `.tmp` sibling and reports explicit refusal/failure
##   reasons. Missing values render `—`; backslashes, tabs, CR, and LF escape.
## - Up/Down selects rows (or steps kinds while a kind button is focused),
##   Left/Right walks the focus ring, Enter activates, Escape returns to the
##   list (or clears/leaves search predictably); the pad uses D-pad/A/B. Mouse
##   clicks select kinds, rows, pages, and actions.
##
## Distinct states: live results, empty results with a live pack, base content
## with no live pack (`status:ok`, null pack fields, zero entries), missing
## entry (`found:false`), bridge-unavailable, and bridge error envelopes
## (`status:error`, stable code/message). None of the non-result states invent
## rows.
##
## Localization/accessibility: every player-facing string, tooltip, and a11y
## name/description resolves through `WorldI18n` under
## `base.ui.content_browser.*` (EN/DE). Dynamic a11y text is clipped to 120
## characters. The root mirrors through `UiDirection.apply_root()` on startup
## and locale changes while ids, keys, checksums, search text, and definition
## text stay LTR-readable. Colors come from the shared `UiTheme` token roles and
## replay on Dark/Light/High contrast. There are no animations or timers.

signal selection_changed(kind: String, id: String)

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const UiFocus = preload("res://ui_focus.gd")
const Design = preload("res://ui_theme.gd")

const KEY_PREFIX := "base.ui.content_browser."
const NO_KIND := "__no_kind__"
const BRIDGE_CLASS := "TownsmithCore"
const KINDS := ["materials", "props", "rooms", "recipes", "buildings", "tech"]
## Kind selector order: All ("") then the canonical six kinds.
const KIND_FILTERS := ["", "materials", "props", "rooms", "recipes", "buildings", "tech"]
const DEFAULT_PAGE_SIZE := 50
const MIN_PAGE_SIZE := 1
const MAX_PAGE_SIZE := 200
const MAX_A11Y := 120
const MAX_ERROR_DISPLAY := 240
const MAX_DETAIL_DISPLAY := 1600
const MAX_DETAIL_TOOLTIP := 4096
const MAX_LABEL_TOOLTIP := 512
const MAX_ROW_TOOLTIP := 512
const MAX_ROW_TEXT := 512
## Bounded whole-kind filter scan: at most 1,024 bridge entries are read using
## deterministic cursor paging (bridge page limit max 200), never an unbounded
## loop. A cap stop with the bridge still truncated is surfaced honestly.
const MAX_SEARCH_SCAN := 1024
const DEFAULT_SEARCH_PAGE := 200
const MAX_SEARCH_QUERY := 128
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "content_browser.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
const EXPORT_COLUMNS := [
	"kind", "id", "name", "source", "pack_id", "pack_version", "definition",
]
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
const STICK_DEADZONE := 0.5

const GAMEPAD_ACTIONS := [
	"ui_up", "ui_down", "ui_left", "ui_right", "ui_accept", "ui_cancel",
	"focus_next", "focus_prev",
]

var _i18n
var _core = null
var _configured_page_size := 0
var _configured_locale := ""
var _direction := UiDirection.LTR

## View/filter state.
var _kind := ""
var _namespace_filter := ""
var _page_size := DEFAULT_PAGE_SIZE
var _after := ""
var _back_stack: Array = []
var _after_echo = null
var _search_text := ""
var _search_query := ""
var _syncing_search := false
var _search_page := 0
var _filtered_entries: Array = []
var _search_scan_count := 0
var _search_scan_pages := 0
var _search_scan_truncated := false
var _search_scan_page_size := DEFAULT_SEARCH_PAGE
var _search_scan_cap := MAX_SEARCH_SCAN

## Export/copy state (the explicit TSV export is the only filesystem write).
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _last_copied_text := ""
var _last_exported_text := ""
var _last_exported_path := ""
var _last_action_kind := ""
var _copy_requests := 0
var _export_requests := 0

## Last page state.
## "ok" | "empty" | "no_pack" | "error"
var _state := "no_pack"
var _pack_id = null
var _pack_version = null
var _checksum = null
var _total := 0
var _limit := DEFAULT_PAGE_SIZE
var _truncated := false
var _next_after = null
var _entries: Array = []
var _selected_index := -1
var _error_code := ""
var _error_message := ""

## Detail state: "none" | "found" | "missing" | "error"
var _detail_state := "none"
var _detail_key := ""
var _detail_payload: Dictionary = {}
var _detail_definition = null
var _detail_pretty := ""
var _detail_code := ""
var _detail_message := ""

## Focus/navigation.
var _focus := "list"
var _gamepad_active := false
var _last_action := ""
var _stick_held := false

## UI nodes.
var _background: ColorRect
var _margin: MarginContainer
var _root_box: VBoxContainer
var _title_label: Label
var _subtitle_label: Label
var _pack_panel: PanelContainer
var _pack_title_label: Label
var _pack_label: Label
var _checksum_label: Label
var _controls_row: HBoxContainer
var _prev_button: Button
var _next_button: Button
var _reload_button: Button
var _page_status_label: Label
var _kind_panel: PanelContainer
var _kind_label: Label
var _kind_flow: HFlowContainer
var _kind_buttons: Dictionary = {}
var _search_panel: PanelContainer
var _search_row: HBoxContainer
var _search_edit: LineEdit
var _search_clear_button: Button
var _copy_button: Button
var _export_button: Button
var _action_status_label: Label
var _columns: HBoxContainer
var _list_panel: PanelContainer
var _list_box: VBoxContainer
var _list_title: Label
var _list_state_label: Label
var _error_label: Label
var _list_scroll: ScrollContainer
var _rows_box: VBoxContainer
var _rows: Array = []
var _detail_panel: PanelContainer
var _detail_box: VBoxContainer
var _detail_title: Label
var _detail_scroll: ScrollContainer
var _detail_content: VBoxContainer
var _detail_meta_label: Label
var _detail_definition_title: Label
var _detail_definition_label: Label
var _footer_row: HBoxContainer
var _focus_label: Label
var _hint_label: Label


func configure(options: Dictionary) -> void:
	if options.has("page_size"):
		var size := int(options.get("page_size", DEFAULT_PAGE_SIZE))
		_configured_page_size = clampi(size, MIN_PAGE_SIZE, MAX_PAGE_SIZE)
		if _title_label != null:
			set_page_size(_configured_page_size)
	if options.has("locale"):
		_configured_locale = str(options.get("locale", "")).strip_edges()
		if _i18n != null and _title_label != null:
			set_locale(_configured_locale)
	if options.has("export_dir"):
		var dir := str(options.get("export_dir", "")).strip_edges()
		if not dir.is_empty():
			set_export_dir(dir)


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--page-size" and index + 1 < args.size():
			_configured_page_size = clampi(
				int(args[index + 1]), MIN_PAGE_SIZE, MAX_PAGE_SIZE
			)
			index += 2
			continue
		if arg == "--locale" and index + 1 < args.size():
			_configured_locale = args[index + 1].strip_edges()
			index += 2
			continue
		if arg == "--export-dir" and index + 1 < args.size():
			_export_dir = args[index + 1].strip_edges()
			index += 2
			continue
		index += 1


func _choose_bridge() -> void:
	_core = null
	if not ClassDB.class_exists(BRIDGE_CLASS):
		return
	var candidate = ClassDB.instantiate(BRIDGE_CLASS)
	if candidate == null:
		return
	# A stale extension can register the class without the current bridge API.
	if not candidate.has_method("content_definitions_json"):
		return
	_core = candidate


func _ready() -> void:
	_parse_args()
	_choose_bridge()
	if _configured_page_size > 0:
		_page_size = clampi(_configured_page_size, MIN_PAGE_SIZE, MAX_PAGE_SIZE)
	_i18n = WorldI18n.new(_configured_locale)
	_build_ui()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_load_page()
	if _state == "ok" and not _entries.is_empty():
		_set_focus("list")
	else:
		_set_focus("kind:all")


func _exit_tree() -> void:
	if get_tree() != null and get_tree().root != null:
		if get_tree().root.theme_changed.is_connected(apply_theme):
			get_tree().root.theme_changed.disconnect(apply_theme)


# --- Theme roles -------------------------------------------------------------

func apply_theme() -> void:
	Design.replay_roles(self)


func _theme_color(control: Control, item: StringName, role: String) -> void:
	Design.set_color_role(control, item, role)


func _apply_panel_chrome(panel: PanelContainer) -> void:
	if panel == null:
		return
	Design.set_style_role(panel, &"panel", func() -> StyleBox: return Design.panel_body_style())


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


func _apply_kind_button_chrome(button: Button, kind: String) -> void:
	if button == null:
		return
	Design.set_refresh_role(
		button, "button_chrome", _render_kind_button_chrome.bind(button, kind)
	)
	_render_kind_button_chrome(button, kind)


func _render_kind_button_chrome(button: Button, kind: String) -> void:
	var style_kind := Design.BUTTON_PRIMARY if kind == _kind else Design.BUTTON_SECONDARY
	var styles := Design.button_styles(style_kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(style_kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _refresh_kind_button_chrome() -> void:
	for kind in _kind_buttons:
		var button: Button = _kind_buttons[kind]
		if button != null and is_instance_valid(button):
			_render_kind_button_chrome(button, kind)


# --- Direction/localization --------------------------------------------------

func ui_direction() -> String:
	return _direction


func apply_direction(direction: String) -> void:
	var normalized := UiDirection.normalize(direction)
	_direction = normalized
	UiDirection.apply_root(self, normalized)
	_apply_value_direction()


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _apply_value_direction() -> void:
	for control in [
		_pack_label, _checksum_label, _page_status_label, _list_state_label,
		_error_label, _detail_meta_label, _detail_definition_label, _focus_label,
		_hint_label, _subtitle_label, _action_status_label,
	]:
		if control is Control:
			UiDirection.apply_ltr_value(control)
	if _search_edit is Control:
		(_search_edit as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for row in _rows:
		if row is Control and is_instance_valid(row):
			(row as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for kind in _kind_buttons:
		var button: Button = _kind_buttons[kind]
		if button != null and is_instance_valid(button):
			button.text_direction = Control.TEXT_DIRECTION_LTR


func set_locale(locale: String) -> String:
	var resolved := "en"
	if _i18n != null:
		resolved = _i18n.set_locale(locale)
		_apply_direction()
		_render_page()
	return resolved


func set_override_table(table: Dictionary) -> void:
	if _i18n != null:
		_i18n.set_override_table(table)
		_render_page()


func _on_locale_changed(_locale: String) -> void:
	_apply_direction()
	_render_page()


# --- Bridge calls ------------------------------------------------------------

func _bridge_error(code: String, message: String = "") -> Dictionary:
	var resolved_code := code.strip_edges()
	if resolved_code.is_empty():
		resolved_code = "unknown"
	return {"ok": false, "code": resolved_code, "message": message.strip_edges()}


func _parse_bridge_response(raw, label: String) -> Dictionary:
	if not (raw is String):
		return _bridge_error(
			"bridge_invalid_payload",
			_i18n.t(KEY_PREFIX + "error.bridge_invalid_payload")
		)
	var parser := JSON.new()
	var parse_status := parser.parse(str(raw))
	if parse_status != OK:
		return _bridge_error(
			"bridge_invalid_json",
			_i18n.t(KEY_PREFIX + "error.bridge_invalid_json")
		)
	if not (parser.data is Dictionary):
		return _bridge_error(
			"bridge_invalid_payload",
			_i18n.t(KEY_PREFIX + "error.bridge_invalid_payload")
		)
	var payload: Dictionary = parser.data
	var status := str(payload.get("status", "")).strip_edges()
	if status == "error":
		var code := str(payload.get("code", "")).strip_edges()
		if code.is_empty():
			code = "unknown"
		return _bridge_error(code, str(payload.get("message", "")))
	if status != "ok":
		return _bridge_error(
			"bridge_invalid_payload",
			_i18n.t(KEY_PREFIX + "error.bridge_invalid_payload")
		)
	return {"ok": true, "payload": payload}


func _call_batch(
	kind: String, namespace_filter: String, after: String, limit: int
) -> Dictionary:
	if _core == null or not _core.has_method("content_definitions_json"):
		return _bridge_error(
			"bridge_unavailable",
			_i18n.t(KEY_PREFIX + "error.bridge_unavailable")
		)
	var raw = _core.content_definitions_json(kind, namespace_filter, after, limit)
	return _parse_bridge_response(raw, "content_definitions_json")


func _call_single(kind: String, id: String) -> Dictionary:
	if _core == null or not _core.has_method("content_definition_json"):
		return _bridge_error(
			"bridge_unavailable",
			_i18n.t(KEY_PREFIX + "error.bridge_unavailable")
		)
	var raw = _core.content_definition_json(kind, id)
	return _parse_bridge_response(raw, "content_definition_json")


# --- UI construction ---------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS

	_background = ColorRect.new()
	_background.name = "Background"
	Design.set_refresh_role(
		_background, "background", func() -> void: _background.color = Design.bg()
	)
	_background.color = Design.bg()
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)

	_margin = MarginContainer.new()
	_margin.name = "Margin"
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin.add_theme_constant_override("margin_left", Design.SPACE_L)
	_margin.add_theme_constant_override("margin_top", Design.SPACE_M)
	_margin.add_theme_constant_override("margin_right", Design.SPACE_L)
	_margin.add_theme_constant_override("margin_bottom", Design.SPACE_M)
	add_child(_margin)

	_root_box = VBoxContainer.new()
	_root_box.name = "RootBox"
	_root_box.add_theme_constant_override("separation", Design.SPACE_S)
	_margin.add_child(_root_box)

	_title_label = _make_label("Title", KEY_PREFIX + "title", Design.TYPE_HEADING, "text")
	_root_box.add_child(_title_label)

	_subtitle_label = _make_label(
		"Subtitle", KEY_PREFIX + "subtitle", Design.TYPE_SMALL, "text_muted", true, true
	)
	_root_box.add_child(_subtitle_label)

	# Pack identity header.
	_pack_panel = PanelContainer.new()
	_pack_panel.name = "PackPanel"
	_pack_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_panel_chrome(_pack_panel)
	var pack_box := VBoxContainer.new()
	pack_box.name = "PackBox"
	pack_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_pack_panel.add_child(pack_box)
	_pack_title_label = _make_label(
		"PackTitle", KEY_PREFIX + "pack.title", Design.TYPE_SMALL, "text_muted"
	)
	pack_box.add_child(_pack_title_label)
	_pack_label = _make_label(
		"PackIdentity", "", Design.TYPE_BODY, "text", false, true
	)
	pack_box.add_child(_pack_label)
	_checksum_label = _make_label(
		"PackChecksum", "", Design.TYPE_SMALL, "text_muted", false, true
	)
	pack_box.add_child(_checksum_label)
	_root_box.add_child(_pack_panel)

	# Paging controls.
	_controls_row = HBoxContainer.new()
	_controls_row.name = "ControlsRow"
	_controls_row.add_theme_constant_override("separation", Design.SPACE_S)
	_root_box.add_child(_controls_row)
	_prev_button = _make_button("PrevButton")
	_prev_button.pressed.connect(_on_prev_pressed)
	_controls_row.add_child(_prev_button)
	_next_button = _make_button("NextButton")
	_next_button.pressed.connect(_on_next_pressed)
	_controls_row.add_child(_next_button)
	_reload_button = _make_button("ReloadButton")
	_reload_button.pressed.connect(_on_reload_pressed)
	_controls_row.add_child(_reload_button)
	_page_status_label = _make_label(
		"PageStatus", "", Design.TYPE_SMALL, "text_muted", false, true
	)
	_page_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_controls_row.add_child(_page_status_label)

	# Kind selector.
	_kind_panel = PanelContainer.new()
	_kind_panel.name = "KindPanel"
	_kind_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_panel_chrome(_kind_panel)
	var kind_row := HBoxContainer.new()
	kind_row.name = "KindRow"
	kind_row.add_theme_constant_override("separation", Design.SPACE_S)
	_kind_panel.add_child(kind_row)
	_kind_label = _make_label("KindLabel", KEY_PREFIX + "kind.label", Design.TYPE_SMALL, "text_muted")
	_kind_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	kind_row.add_child(_kind_label)
	_kind_flow = HFlowContainer.new()
	_kind_flow.name = "KindFlow"
	_kind_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kind_flow.add_theme_constant_override("h_separation", Design.SPACE_XS)
	_kind_flow.add_theme_constant_override("v_separation", Design.SPACE_XS)
	kind_row.add_child(_kind_flow)
	for kind in KIND_FILTERS:
		var button := _make_button("Kind_" + _kind_focus_id(kind))
		button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		button.pressed.connect(_on_kind_pressed.bind(kind))
		button.focus_entered.connect(_on_kind_focus_entered.bind(kind))
		_kind_flow.add_child(button)
		_kind_buttons[kind] = button
		_apply_kind_button_chrome(button, kind)
	_root_box.add_child(_kind_panel)

	# Search/filter and Copy/Export TSV actions.
	_search_panel = PanelContainer.new()
	_search_panel.name = "SearchPanel"
	_search_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_panel_chrome(_search_panel)
	var search_box := VBoxContainer.new()
	search_box.name = "SearchBox"
	search_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_search_panel.add_child(search_box)
	_search_row = HBoxContainer.new()
	_search_row.name = "SearchRow"
	_search_row.add_theme_constant_override("separation", Design.SPACE_S)
	search_box.add_child(_search_row)
	_search_edit = LineEdit.new()
	_search_edit.name = "SearchEdit"
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.custom_minimum_size = Vector2(0.0, 30.0)
	_search_edit.max_length = MAX_SEARCH_QUERY
	_search_edit.focus_mode = Control.FOCUS_ALL
	_search_edit.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_search_edit, &"font_color", "text")
	_theme_color(_search_edit, &"font_placeholder_color", "text_faint")
	Design.set_style_role(_search_edit, &"normal", func() -> StyleBox: return Design.input())
	Design.set_style_role(_search_edit, &"focus", func() -> StyleBox: return Design.input_focus())
	_search_edit.text_changed.connect(_on_search_text_changed)
	_search_edit.text_submitted.connect(_on_search_submitted)
	_search_edit.gui_input.connect(_on_search_gui_input)
	_search_edit.focus_entered.connect(_on_search_focus_entered)
	_search_row.add_child(_search_edit)
	_search_clear_button = _make_button("SearchClearButton")
	_search_clear_button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_search_clear_button.pressed.connect(_on_search_clear_pressed)
	_search_clear_button.focus_entered.connect(_on_search_clear_focus_entered)
	_search_row.add_child(_search_clear_button)
	_copy_button = _make_button("CopyButton")
	_copy_button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_copy_button.pressed.connect(_on_copy_pressed)
	_copy_button.focus_entered.connect(_on_copy_focus_entered)
	_search_row.add_child(_copy_button)
	_export_button = _make_button("ExportButton")
	_export_button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_export_button.pressed.connect(_on_export_pressed)
	_export_button.focus_entered.connect(_on_export_focus_entered)
	_search_row.add_child(_export_button)
	_action_status_label = _make_label(
		"ActionStatus", KEY_PREFIX + "action.idle", Design.TYPE_SMALL, "text_muted", true, true
	)
	search_box.add_child(_action_status_label)
	_root_box.add_child(_search_panel)

	# Two-column list + details area.
	_columns = HBoxContainer.new()
	_columns.name = "Columns"
	_columns.add_theme_constant_override("separation", Design.SPACE_M)
	_columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root_box.add_child(_columns)

	_list_panel = PanelContainer.new()
	_list_panel.name = "ListPanel"
	_list_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_panel.size_flags_stretch_ratio = 1.05
	_apply_panel_chrome(_list_panel)
	_columns.add_child(_list_panel)
	_list_box = VBoxContainer.new()
	_list_box.name = "ListBox"
	_list_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_list_panel.add_child(_list_box)
	_list_title = _make_label("ListTitle", KEY_PREFIX + "list.title", Design.TYPE_TITLE, "text")
	_list_box.add_child(_list_title)
	_list_state_label = _make_label(
		"ListState", "", Design.TYPE_SMALL, "text_muted"
	)
	_list_state_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list_state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_child(_list_state_label)
	_error_label = _make_label("ErrorBanner", "", Design.TYPE_SMALL, "danger")
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_child(_error_label)
	_list_scroll = ScrollContainer.new()
	_list_scroll.name = "ListScroll"
	_list_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_box.add_child(_list_scroll)
	_rows_box = VBoxContainer.new()
	_rows_box.name = "RowsBox"
	_rows_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_scroll.add_child(_rows_box)

	_detail_panel = PanelContainer.new()
	_detail_panel.name = "DetailPanel"
	_detail_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_panel.size_flags_stretch_ratio = 1.0
	_apply_panel_chrome(_detail_panel)
	_columns.add_child(_detail_panel)
	_detail_box = VBoxContainer.new()
	_detail_box.name = "DetailBox"
	_detail_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_detail_panel.add_child(_detail_box)
	_detail_title = _make_label("DetailTitle", KEY_PREFIX + "detail.title", Design.TYPE_TITLE, "text")
	_detail_box.add_child(_detail_title)
	_detail_scroll = ScrollContainer.new()
	_detail_scroll.name = "DetailScroll"
	_detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_detail_box.add_child(_detail_scroll)
	_detail_content = VBoxContainer.new()
	_detail_content.name = "DetailContent"
	_detail_content.add_theme_constant_override("separation", Design.SPACE_XS)
	_detail_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_scroll.add_child(_detail_content)
	_detail_meta_label = _make_label("DetailMeta", "", Design.TYPE_SMALL, "text")
	_detail_meta_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_detail_meta_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_content.add_child(_detail_meta_label)
	_detail_definition_title = _make_label(
		"DetailDefinitionTitle",
		KEY_PREFIX + "detail.definition_title",
		Design.TYPE_SMALL,
		"text_muted"
	)
	_detail_content.add_child(_detail_definition_title)
	_detail_definition_label = _make_label(
		"DetailDefinition", "", Design.TYPE_SMALL, "text"
	)
	_detail_definition_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_detail_definition_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_content.add_child(_detail_definition_label)

	# Footer focus/help.
	_footer_row = HBoxContainer.new()
	_footer_row.name = "FooterRow"
	_footer_row.add_theme_constant_override("separation", Design.SPACE_S)
	_root_box.add_child(_footer_row)
	_focus_label = _make_label("FocusLabel", "", Design.TYPE_SMALL, "text", false, true)
	_focus_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer_row.add_child(_focus_label)
	_hint_label = _make_label("HintLabel", KEY_PREFIX + "help", Design.TYPE_SMALL, "text_muted")
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer_row.add_child(_hint_label)

	# Live regions and focusability.
	_list_state_label.focus_mode = Control.FOCUS_NONE
	_error_label.focus_mode = Control.FOCUS_NONE
	_list_state_label.accessibility_live = A11Y_LIVE_POLITE
	_error_label.accessibility_live = A11Y_LIVE_ASSERTIVE
	_rows_box.accessibility_live = A11Y_LIVE_POLITE
	_detail_meta_label.accessibility_live = A11Y_LIVE_POLITE
	_detail_definition_label.accessibility_live = A11Y_LIVE_POLITE
	_page_status_label.accessibility_live = A11Y_LIVE_POLITE
	_action_status_label.accessibility_live = A11Y_LIVE_POLITE
	_pack_label.accessibility_live = A11Y_LIVE_POLITE
	_checksum_label.accessibility_live = A11Y_LIVE_POLITE
	_focus_label.accessibility_live = A11Y_LIVE_POLITE
	_list_scroll.focus_mode = Control.FOCUS_NONE
	_detail_scroll.focus_mode = Control.FOCUS_NONE
	_detail_content.focus_mode = Control.FOCUS_NONE


func _make_label(
	node_name: String, text_key: String, font_size: int, role: String,
	use_key: bool = true, clip: bool = false
) -> Label:
	var label := Label.new()
	label.name = node_name
	if text_key.is_empty():
		label.text = ""
	elif use_key:
		label.text = _i18n.t(text_key)
	else:
		label.text = text_key
	label.add_theme_font_size_override("font_size", font_size)
	_theme_color(label, &"font_color", role)
	label.focus_mode = Control.FOCUS_NONE
	if clip:
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _make_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	button.custom_minimum_size = Vector2(0.0, 30.0)
	_apply_button_chrome(button)
	return button


# --- State operations --------------------------------------------------------

func _kind_focus_id(kind: String) -> String:
	return "all" if kind.is_empty() else kind


func _kind_from_focus(focus: String) -> String:
	if focus == "kind:all":
		return ""
	if focus.begins_with("kind:"):
		var candidate := focus.trim_prefix("kind:")
		if KINDS.has(candidate):
			return candidate
	return NO_KIND


func _is_kind_valid(kind: String) -> bool:
	return kind.is_empty() or KINDS.has(kind)


func _kind_key(kind: String) -> String:
	return KEY_PREFIX + "kind." + _kind_focus_id(kind)


func _page_index() -> int:
	if _search_active():
		return _search_page + 1
	return _back_stack.size() + 1


func _text_or_none(value) -> String:
	if value == null:
		return _i18n.t(KEY_PREFIX + "value.none")
	var text := str(value)
	if text.is_empty():
		return _i18n.t(KEY_PREFIX + "value.none")
	return text


func _bound_text(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= limit:
		return trimmed
	return trimmed.left(maxi(1, limit - 1)).strip_edges() + "…"


func _bounded_a11y(text: String) -> String:
	return _bound_text(text, MAX_A11Y)


func _validate_entries(entries: Array) -> String:
	var last_kind := -1
	var last_id := ""
	var has_last := false
	for value in entries:
		if not (value is Dictionary):
			return _i18n.t(KEY_PREFIX + "error.invalid_entry")
		var entry: Dictionary = value
		var entry_kind := str(entry.get("kind", ""))
		var entry_id := str(entry.get("id", ""))
		if not KINDS.has(entry_kind) or entry_id.is_empty():
			return _i18n.t(KEY_PREFIX + "error.invalid_entry")
		if not _kind.is_empty() and entry_kind != _kind:
			return _i18n.t(KEY_PREFIX + "error.invalid_entry")
		var kind_index := KINDS.find(entry_kind)
		if has_last:
			if kind_index < last_kind:
				return _i18n.t(KEY_PREFIX + "error.order")
			if kind_index == last_kind and entry_id == last_id:
				return _i18n.t(KEY_PREFIX + "error.duplicate")
			if kind_index == last_kind and entry_id < last_id:
				return _i18n.t(KEY_PREFIX + "error.order")
		last_kind = kind_index
		last_id = entry_id
		has_last = true
	return ""


func _set_error_state(code: String, message: String) -> void:
	_state = "error"
	_error_code = code.strip_edges() if not code.strip_edges().is_empty() else "unknown"
	_error_message = message.strip_edges()
	_pack_id = null
	_pack_version = null
	_checksum = null
	_total = 0
	_limit = _page_size
	_truncated = false
	_next_after = null
	_entries = []
	_selected_index = -1
	_back_stack = []
	_after = ""
	_after_echo = null
	_reset_search_page_state()
	_clear_detail()
	_rebuild_rows()


func _reset_search_page_state() -> void:
	_search_page = 0
	_filtered_entries = []
	_search_scan_count = 0
	_search_scan_pages = 0
	_search_scan_truncated = false


func _reset_paging() -> void:
	_after = ""
	_back_stack = []
	_after_echo = null
	_search_page = 0
	_filtered_entries = []


func _clear_detail() -> void:
	_detail_state = "none"
	_detail_key = ""
	_detail_payload = {}
	_detail_definition = null
	_detail_pretty = ""
	_detail_code = ""
	_detail_message = ""


func _apply_batch_error(code: String, message: String) -> void:
	_set_error_state(code, message)
	_ensure_focus_valid()
	_render_page()


func _load_page() -> void:
	_clear_detail()
	if _search_active():
		_load_search_page()
	else:
		_load_normal_page()


func _parse_batch_payload(payload: Dictionary) -> Dictionary:
	var entries_value = payload.get("entries", null)
	if typeof(entries_value) != TYPE_ARRAY:
		return {
			"ok": false,
			"code": "content_browser_invalid_page",
			"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
		}
	var entries: Array = []
	for value in entries_value:
		if typeof(value) != TYPE_DICTIONARY:
			return {
				"ok": false,
				"code": "content_browser_invalid_page",
				"message": _i18n.t(KEY_PREFIX + "error.invalid_entry"),
			}
		entries.append((value as Dictionary).duplicate(true))
	var validation_error := _validate_entries(entries)
	if not validation_error.is_empty():
		return {
			"ok": false,
			"code": "content_browser_invalid_page",
			"message": validation_error,
		}
	var pack_id_value = payload.get("pack_id", null)
	var pack_version_value = payload.get("pack_version", null)
	var checksum_value = payload.get("checksum", null)
	for pair in [
		["pack_id", pack_id_value], ["pack_version", pack_version_value],
		["checksum", checksum_value],
	]:
		if pair[1] != null and typeof(pair[1]) != TYPE_STRING:
			return {
				"ok": false,
				"code": "content_browser_invalid_page",
				"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
			}
	var declared_count := int(payload.get("count", entries.size()))
	if declared_count != entries.size():
		return {
			"ok": false,
			"code": "content_browser_invalid_page",
			"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
		}
	var total_value := int(payload.get("total", entries.size()))
	if total_value < entries.size():
		return {
			"ok": false,
			"code": "content_browser_invalid_page",
			"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
		}
	var limit_value := int(payload.get("limit", _page_size))
	if limit_value < MIN_PAGE_SIZE or limit_value > MAX_PAGE_SIZE:
		limit_value = _page_size
	var truncated_value := bool(payload.get("truncated", false))
	var next_value = payload.get("next_after", null)
	var next_cursor = null
	if truncated_value:
		if typeof(next_value) != TYPE_STRING or str(next_value).is_empty():
			return {
				"ok": false,
				"code": "content_browser_invalid_page",
				"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
			}
		next_cursor = str(next_value)
	return {
		"ok": true,
		"entries": entries,
		"pack_id": null if pack_id_value == null else str(pack_id_value),
		"pack_version": null if pack_version_value == null else str(pack_version_value),
		"checksum": null if checksum_value == null else str(checksum_value),
		"total": total_value,
		"limit": limit_value,
		"truncated": truncated_value,
		"next_after": next_cursor,
		"after_echo": payload.get("after", null),
	}


func _load_normal_page() -> void:
	var result := _call_batch(_kind, _namespace_filter, _after, _page_size)
	if not bool(result.get("ok", false)):
		var code := str(result.get("code", ""))
		var message := str(result.get("message", ""))
		if code == "bridge_unavailable" and message.is_empty():
			message = _i18n.t(KEY_PREFIX + "error.bridge_unavailable")
		_set_error_state(code, message)
		_ensure_focus_valid()
		_render_page()
		return
	var parsed := _parse_batch_payload(result["payload"])
	if not bool(parsed.get("ok", false)):
		_set_error_state(
			str(parsed.get("code", "content_browser_invalid_page")),
			str(parsed.get("message", ""))
		)
		_ensure_focus_valid()
		_render_page()
		return
	_reset_search_page_state()
	_error_code = ""
	_error_message = ""
	_pack_id = parsed["pack_id"]
	_pack_version = parsed["pack_version"]
	_checksum = parsed["checksum"]
	_total = int(parsed["total"])
	_limit = int(parsed["limit"])
	_truncated = bool(parsed["truncated"])
	_next_after = parsed["next_after"]
	_after_echo = parsed["after_echo"]
	_entries = parsed["entries"]
	_selected_index = 0 if not _entries.is_empty() else -1
	if _entries.is_empty():
		_state = "no_pack" if _pack_id == null else "empty"
	else:
		_state = "ok"
	_rebuild_rows()
	if _state == "ok" and _selected_index >= 0:
		var entry: Dictionary = _entries[_selected_index]
		_load_detail(str(entry.get("kind", "")), str(entry.get("id", "")))
	_ensure_focus_valid()
	_reset_scrolls()
	_render_page()


func _search_active() -> bool:
	return not _search_query.is_empty()


func _safe_text(value) -> String:
	if value == null:
		return ""
	return str(value)


func _entry_matches_search(entry: Dictionary) -> bool:
	if _search_query.is_empty():
		return true
	var parts: Array = [
		_safe_text(entry.get("kind", "")),
		_safe_text(entry.get("id", "")),
		_safe_text(entry.get("name", "")),
		_safe_text(entry.get("pack_id", "")),
		_safe_text(entry.get("pack_version", "")),
		_safe_text(entry.get("source", "")),
	]
	if entry.get("definition", null) != null:
		parts.append(JSON.stringify(entry.get("definition")))
	return "\n".join(parts).to_lower().contains(_search_query)


func _scan_filtered_entries() -> Dictionary:
	var cap := _search_scan_cap
	var page_limit := _search_scan_page_size
	var matches: Array = []
	var scanned_entries: Array = []
	var after := ""
	var seen_cursors := {"": true}
	var scanned := 0
	var pages := 0
	var has_identity := false
	var pack_id_value = null
	var pack_version_value = null
	var checksum_value = null
	var total_reported := -1
	var truncated_result := false
	while scanned < cap:
		var remaining := cap - scanned
		var request_limit := mini(page_limit, remaining)
		if request_limit < 1:
			request_limit = 1
		var batch := _call_batch(_kind, _namespace_filter, after, request_limit)
		if not bool(batch.get("ok", false)):
			var code := str(batch.get("code", "unknown"))
			var message := str(batch.get("message", ""))
			if code == "bridge_unavailable" and message.is_empty():
				message = _i18n.t(KEY_PREFIX + "error.bridge_unavailable")
			return {"ok": false, "code": code, "message": message}
		var parsed := _parse_batch_payload(batch["payload"])
		if not bool(parsed.get("ok", false)):
			return {
				"ok": false,
				"code": str(parsed.get("code", "content_browser_invalid_page")),
				"message": str(parsed.get("message", "")),
			}
		pages += 1
		if pages > cap + 1:
			return {
				"ok": false,
				"code": "content_browser_invalid_page",
				"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
			}
		var entries: Array = parsed["entries"]
		if not has_identity:
			has_identity = true
			pack_id_value = parsed["pack_id"]
			pack_version_value = parsed["pack_version"]
			checksum_value = parsed["checksum"]
			total_reported = int(parsed["total"])
		elif (
			parsed["pack_id"] != pack_id_value
			or parsed["pack_version"] != pack_version_value
			or parsed["checksum"] != checksum_value
			or int(parsed["total"]) != total_reported
		):
			return {
				"ok": false,
				"code": "content_browser_invalid_page",
				"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
			}
		for value in entries:
			if not (value is Dictionary):
				return {
					"ok": false,
					"code": "content_browser_invalid_page",
					"message": _i18n.t(KEY_PREFIX + "error.invalid_entry"),
				}
			scanned_entries.append(value)
			if _entry_matches_search(value):
				matches.append(value)
		scanned += entries.size()
		var truncated_page := bool(parsed["truncated"])
		if not truncated_page:
			truncated_result = false
			break
		if entries.is_empty():
			return {
				"ok": false,
				"code": "content_browser_invalid_page",
				"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
			}
		var next_cursor := str(parsed["next_after"])
		if seen_cursors.has(next_cursor):
			return {
				"ok": false,
				"code": "content_browser_invalid_page",
				"message": _i18n.t(KEY_PREFIX + "error.invalid_page"),
			}
		seen_cursors[next_cursor] = true
		after = next_cursor
		if scanned >= cap:
			truncated_result = true
			break
	var validation_error := _validate_entries(scanned_entries)
	if not validation_error.is_empty():
		return {
			"ok": false,
			"code": "content_browser_invalid_page",
			"message": validation_error,
		}
	return {
		"ok": true,
		"entries": matches,
		"scanned": scanned,
		"pages": pages,
		"truncated": truncated_result,
		"pack_id": pack_id_value,
		"pack_version": pack_version_value,
		"checksum": checksum_value,
		"code": "",
		"message": "",
	}


func _load_search_page() -> void:
	var scan := _scan_filtered_entries()
	if not bool(scan.get("ok", false)):
		_set_error_state(
			str(scan.get("code", "unknown")),
			str(scan.get("message", ""))
		)
		_ensure_focus_valid()
		_render_page()
		return
	_error_code = ""
	_error_message = ""
	_pack_id = scan.get("pack_id", null)
	_pack_version = scan.get("pack_version", null)
	_checksum = scan.get("checksum", null)
	_filtered_entries = scan.get("entries", [])
	_search_page = 0
	_search_scan_count = int(scan.get("scanned", 0))
	_search_scan_pages = int(scan.get("pages", 0))
	_search_scan_truncated = bool(scan.get("truncated", false))
	_apply_search_page()


func _search_page_count() -> int:
	if _filtered_entries.is_empty():
		return 1
	return int(ceil(float(_filtered_entries.size()) / float(maxi(1, _page_size))))


func _apply_search_page() -> void:
	_clear_detail()
	var total := _filtered_entries.size()
	var page_count := _search_page_count()
	if _search_page < 0:
		_search_page = 0
	if _search_page >= page_count:
		_search_page = maxi(0, page_count - 1)
	var start := _search_page * _page_size
	var end := mini(start + _page_size, total)
	_entries = _filtered_entries.slice(start, end) if start < total else []
	_total = total
	_limit = _page_size
	_truncated = _search_page + 1 < page_count
	_next_after = null
	_after = ""
	_after_echo = null
	_selected_index = 0 if not _entries.is_empty() else -1
	if _entries.is_empty():
		_state = "no_pack" if _pack_id == null else "empty"
	else:
		_state = "ok"
	_rebuild_rows()
	if _state == "ok" and _selected_index >= 0:
		var entry: Dictionary = _entries[_selected_index]
		_load_detail(str(entry.get("kind", "")), str(entry.get("id", "")))
	_ensure_focus_valid()
	_reset_scrolls()
	_render_page()


func _reset_scrolls() -> void:
	if _list_scroll != null:
		_list_scroll.scroll_vertical = 0
	if _detail_scroll != null:
		_detail_scroll.scroll_vertical = 0


func _load_detail(kind: String, id: String, force: bool = false) -> Dictionary:
	var key := kind + "/" + id
	if not force and _detail_key == key and _detail_state in ["found", "missing", "error"]:
		return {
			"ok": _detail_state != "error",
			"state": _detail_state,
			"payload": _detail_payload,
		}
	_detail_key = key
	_detail_code = ""
	_detail_message = ""
	_detail_definition = null
	_detail_pretty = ""
	var result := _call_single(kind, id)
	if not bool(result.get("ok", false)):
		_detail_state = "error"
		_detail_code = str(result.get("code", ""))
		if _detail_code.is_empty():
			_detail_code = "unknown"
		_detail_message = str(result.get("message", ""))
		_detail_payload = {
			"status": "error", "kind": kind, "id": id,
			"code": _detail_code, "message": _detail_message,
		}
		return {
			"ok": false,
			"state": "error",
			"payload": _detail_payload,
		}
	var payload: Dictionary = result["payload"]
	_detail_payload = payload.duplicate(true)
	if bool(payload.get("found", false)):
		var definition = payload.get("definition", null)
		if typeof(definition) == TYPE_DICTIONARY:
			_detail_state = "found"
			_detail_definition = (definition as Dictionary).duplicate(true)
			var pretty := JSON.stringify(_detail_definition, "  ", true)
			if pretty.is_empty():
				pretty = JSON.stringify(_detail_definition)
			_detail_pretty = pretty
		else:
			_detail_state = "error"
			_detail_code = "content_browser_invalid_definition"
			_detail_message = _i18n.t(KEY_PREFIX + "error.invalid_definition")
			_detail_definition = null
	else:
		_detail_state = "missing"
		_detail_definition = null
		_detail_pretty = ""
	return {
		"ok": _detail_state != "error",
		"state": _detail_state,
		"payload": _detail_payload,
	}


# --- Public operations -------------------------------------------------------

func refresh() -> Dictionary:
	_reset_paging()
	_load_page()
	return snapshot()


func set_kind(kind: String) -> Dictionary:
	_kind = kind
	_reset_paging()
	_refresh_kind_button_chrome()
	_load_page()
	return snapshot()


func set_namespace_filter(namespace_value: String) -> Dictionary:
	_namespace_filter = namespace_value.strip_edges()
	_reset_paging()
	_load_page()
	return snapshot()


func set_page_size(size: int) -> int:
	var clamped := clampi(size, MIN_PAGE_SIZE, MAX_PAGE_SIZE)
	_page_size = clamped
	if _title_label == null:
		return _page_size
	_reset_paging()
	_load_page()
	return _page_size


func set_search_text(text: String) -> Dictionary:
	var clamped := text.left(MAX_SEARCH_QUERY)
	_search_text = clamped
	_search_query = clamped.strip_edges().to_lower()
	_sync_search_field()
	_reset_paging()
	if _title_label != null:
		_load_page()
	return snapshot()


func clear_search() -> bool:
	var changed := not _search_text.is_empty()
	_search_text = ""
	_search_query = ""
	_sync_search_field()
	_reset_paging()
	if _title_label != null:
		_load_page()
	return changed


func search_text() -> String:
	return _search_text


func search_query() -> String:
	return _search_query


func search_active() -> bool:
	return _search_active()


## Test hook: tighten the filter scan page size/cap (bounded by the shipped
## 200-entry bridge page and 1,024-entry whole-kind scan cap). Non-positive
## arguments restore the shipped defaults.
func set_search_scan_bounds(page_limit: int, cap: int) -> void:
	_search_scan_page_size = (
		clampi(page_limit, 1, MAX_PAGE_SIZE)
		if page_limit > 0 else DEFAULT_SEARCH_PAGE
	)
	_search_scan_cap = (
		clampi(cap, 1, MAX_SEARCH_SCAN)
		if cap > 0 else MAX_SEARCH_SCAN
	)
	if _title_label != null:
		_reset_paging()
		_load_page()


func search_scan_limits() -> Dictionary:
	return {"page": _search_scan_page_size, "cap": _search_scan_cap}


func page_size() -> int:
	return _page_size


func current_kind() -> String:
	return _kind


func current_state() -> String:
	return _state


func _search_has_next_page() -> bool:
	return _search_page + 1 < _search_page_count()


func can_next_page() -> bool:
	if _search_active():
		return _state == "ok" and _search_has_next_page()
	return _state == "ok" and _truncated and _next_after != null and not str(_next_after).is_empty()


func can_previous_page() -> bool:
	if _search_active():
		return _state == "ok" and _search_page > 0
	return _state == "ok" and not _back_stack.is_empty()


func next_page() -> bool:
	if not can_next_page():
		return false
	if _search_active():
		_search_page += 1
		_apply_search_page()
		return _state == "ok"
	_back_stack.append(_after)
	_after = str(_next_after)
	_load_page()
	return _state == "ok"


func previous_page() -> bool:
	if not can_previous_page():
		return false
	if _search_active():
		_search_page -= 1
		_apply_search_page()
		return _state != "error"
	_after = str(_back_stack.pop_back())
	_load_page()
	return _state != "error"


func select_row(index: int) -> bool:
	if index < 0 or index >= _entries.size():
		return false
	_selected_index = index
	var entry: Dictionary = _entries[index]
	_load_detail(str(entry.get("kind", "")), str(entry.get("id", "")))
	if _detail_scroll != null:
		_detail_scroll.scroll_vertical = 0
	_render_page()
	if _detail_state == "found":
		selection_changed.emit(str(entry.get("kind", "")), str(entry.get("id", "")))
	return _detail_state == "found"


## Read-only details probe for one `(kind, id)` pair. Never changes the
## returned rows or the selected index; a missing id or bridge error becomes a
## distinct detail state without inventing a row.
func inspect_entry(kind: String, id: String) -> Dictionary:
	_load_detail(kind, id, true)
	if _detail_scroll != null:
		_detail_scroll.scroll_vertical = 0
	_render_page()
	return detail_snapshot()


## Apply a bridge-style error envelope directly to the UI state (read-only
## coverage hook). The real bridge calls stay the default path.
func apply_error_payload(payload: Dictionary) -> Dictionary:
	var code := str(payload.get("code", "")).strip_edges()
	if code.is_empty():
		code = "unknown"
	var message := str(payload.get("message", "")).strip_edges()
	_set_error_state(code, message)
	_ensure_focus_valid()
	_render_page()
	return snapshot()


# --- Copy / Export TSV -------------------------------------------------------

## Escape one TSV cell so the column shape always survives: a backslash becomes
## `\\`, a tab `\t`, carriage return `\r`, and newline `\n`. Plain text stays
## byte-identical.
static func escape_tsv(value: String) -> String:
	return value.replace("\\", "\\\\").replace("\t", "\\t").replace(
		"\r", "\\r"
	).replace("\n", "\\n")


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## Missing/empty export cells render one consistent marker.
static func export_cell(value) -> String:
	if value == null:
		return NOT_AVAILABLE
	var text := str(value).strip_edges()
	return text if not text.is_empty() else NOT_AVAILABLE


func export_columns() -> Array:
	return EXPORT_COLUMNS.duplicate()


func _entry_export_row(entry: Dictionary) -> Array:
	var definition_text := NOT_AVAILABLE
	var definition = entry.get("definition", null)
	if definition != null:
		var json := JSON.stringify(definition)
		if not json.is_empty():
			definition_text = json
	return [
		export_cell(entry.get("kind", null)),
		export_cell(entry.get("id", null)),
		export_cell(entry.get("name", null)),
		export_cell(entry.get("source", null)),
		export_cell(entry.get("pack_id", null)),
		export_cell(entry.get("pack_version", null)),
		definition_text,
	]


func export_rows_from_entries(entries: Array) -> Array:
	var rows: Array = []
	for value in entries:
		if value is Dictionary:
			rows.append(_entry_export_row(value))
	return rows


func _collect_export_text() -> Dictionary:
	var scan := _scan_filtered_entries()
	if not bool(scan.get("ok", false)):
		return {
			"ok": false,
			"status": "unavailable",
			"reason": str(scan.get("code", "bridge_unavailable")),
			"message": str(scan.get("message", "")),
			"rows": 0,
			"bytes": 0,
			"text": "",
		}
	var entries: Array = scan.get("entries", [])
	var rows := export_rows_from_entries(entries)
	if bool(scan.get("truncated", false)):
		return {
			"ok": false,
			"status": "too_large",
			"reason": "rows_cap",
			"rows": rows.size(),
			"bytes": 0,
			"text": "",
		}
	if rows.is_empty():
		return {
			"ok": false,
			"status": "empty",
			"reason": "no_rows",
			"rows": 0,
			"bytes": 0,
			"text": "",
		}
	if rows.size() > _export_max_rows:
		return {
			"ok": false,
			"status": "too_large",
			"reason": "rows_cap",
			"rows": rows.size(),
			"bytes": 0,
			"text": "",
		}
	var text := format_tsv(export_columns(), rows) + "\n"
	var byte_count := text.to_utf8_buffer().size()
	if byte_count > _export_max_bytes:
		return {
			"ok": false,
			"status": "too_large",
			"reason": "bytes_cap",
			"rows": rows.size(),
			"bytes": byte_count,
			"text": "",
		}
	return {
		"ok": true,
		"status": "ok",
		"reason": "",
		"rows": rows.size(),
		"bytes": byte_count,
		"text": text,
	}


## Test hook: override the export directory; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore shipped
## constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_exported_path() -> String:
	return _last_exported_path


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func search_node() -> LineEdit:
	return _search_edit


func clear_search_button() -> Button:
	return _search_clear_button


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func _copy_status_text(result: Dictionary) -> String:
	var rows_text: String = str(_i18n.format_int(int(result.get("rows", 0))))
	var status := str(result.get("status", ""))
	var reason := str(result.get("reason", ""))
	var text: String = ""
	if status == "copied":
		text = _i18n.t(KEY_PREFIX + "export.copied", {"rows": rows_text})
	elif status == "empty":
		text = _i18n.t(KEY_PREFIX + "export.copy_empty")
	elif status == "too_large":
		if reason == "bytes_cap":
			text = _i18n.t(KEY_PREFIX + "export.copy_too_large_bytes", {
				"bytes": _i18n.format_int(_export_max_bytes),
			})
		else:
			text = _i18n.t(KEY_PREFIX + "export.copy_too_large_rows", {
				"rows": _i18n.format_int(_export_max_rows),
			})
	elif status == "unavailable" and reason in ["seam_refused", "headless", "no_clipboard"]:
		text = _i18n.t(KEY_PREFIX + "export.copy_unavailable", {"rows": rows_text})
	else:
		text = _i18n.t(KEY_PREFIX + "export.unavailable_copy")
	return _bound_text(text, MAX_A11Y)


func _reason_text(reason: String) -> String:
	var key := KEY_PREFIX + "export.reason." + reason
	var text: String = str(_i18n.t(key))
	if text.begins_with("!"):
		return reason
	return text


func _export_status_text(result: Dictionary) -> String:
	var rows_text: String = str(_i18n.format_int(int(result.get("rows", 0))))
	var status := str(result.get("status", ""))
	var reason := str(result.get("reason", ""))
	var text: String = ""
	if status == "exported":
		text = _i18n.t(KEY_PREFIX + "export.exported", {
			"rows": rows_text,
			"file": str(result.get("path", "")).get_file(),
		})
	elif status == "empty":
		text = _i18n.t(KEY_PREFIX + "export.export_empty")
	elif status == "too_large":
		if reason == "bytes_cap":
			text = _i18n.t(KEY_PREFIX + "export.export_too_large_bytes", {
				"bytes": _i18n.format_int(_export_max_bytes),
			})
		else:
			text = _i18n.t(KEY_PREFIX + "export.export_too_large_rows", {
				"rows": _i18n.format_int(_export_max_rows),
			})
	elif status == "failed":
		text = _i18n.t(KEY_PREFIX + "export.failed", {
			"reason": _reason_text(reason),
		})
	else:
		text = _i18n.t(KEY_PREFIX + "export.unavailable_export")
	return _bound_text(text, MAX_A11Y)


func _current_action_status_text() -> String:
	if _last_action_kind == "copy":
		return _copy_status_text(_last_copy_result)
	if _last_action_kind == "export":
		return _export_status_text(_last_export_result)
	return _i18n.t(KEY_PREFIX + "action.idle")


## Copy the current deterministic filtered result set (kind + namespace +
## search; all bounded matching rows in canonical order) as TSV. The injectable
## `clipboard_seam(text) -> bool` is the headless test hook; the real clipboard
## is used only when available. No filesystem write occurs.
func copy_filtered_tsv(clipboard_seam := Callable()) -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"text": "",
		"clipboard": false,
		"written": false,
	}
	var collected := _collect_export_text()
	result["rows"] = int(collected.get("rows", 0))
	result["bytes"] = int(collected.get("bytes", 0))
	if not bool(collected.get("ok", false)):
		result["status"] = str(collected.get("status", "empty"))
		result["reason"] = str(collected.get("reason", ""))
		_last_copy_result = result.duplicate(true)
		_last_action_kind = "copy"
		_render_page()
		return result
	var text := str(collected.get("text", ""))
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	var headless := DisplayServer.get_name() == "headless"
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		if accepted == null or bool(accepted):
			result["clipboard"] = true
			result["written"] = true
			result["status"] = "copied"
		else:
			result["status"] = "unavailable"
			result["reason"] = "seam_refused"
	elif not headless and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)
		result["clipboard"] = true
		result["written"] = true
		result["status"] = "copied"
	else:
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	_last_copy_result = result.duplicate(true)
	_last_action_kind = "copy"
	_render_page()
	return result


## Export the current deterministic filtered result set as TSV through a `.tmp`
## sibling plus rename. This is the browser's only write; `path` overrides the
## configured `user://exports/content_browser.tsv` target (a directory or
## trailing slash joins the filename).
func export_filtered_tsv(path := "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"text": "",
		"clipboard": false,
		"written": false,
	}
	var collected := _collect_export_text()
	result["rows"] = int(collected.get("rows", 0))
	result["bytes"] = int(collected.get("bytes", 0))
	if not bool(collected.get("ok", false)):
		result["status"] = str(collected.get("status", "empty"))
		result["reason"] = str(collected.get("reason", ""))
		_last_export_result = result.duplicate(true)
		_last_action_kind = "export"
		_render_page()
		return result
	var content := str(collected.get("text", ""))
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(EXPORT_FILENAME)
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	if FileAccess.file_exists(abs_dir):
		fail_reason = "mkdir_failed"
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
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["reason"] = fail_reason
		_last_export_result = result.duplicate(true)
		_last_action_kind = "export"
		_render_page()
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["written"] = true
	result["text"] = content
	_last_exported_text = content
	_last_exported_path = abs_path
	_last_export_result = result.duplicate(true)
	_last_action_kind = "export"
	_render_page()
	return result


func detail_snapshot() -> Dictionary:
	return {
		"state": _detail_state,
		"key": _detail_key,
		"payload": _detail_payload.duplicate(true),
		"definition": _detail_definition.duplicate(true) if _detail_definition is Dictionary else null,
		"pretty": _detail_pretty,
		"display": str(_detail_definition_label.text) if _detail_definition_label != null else "",
		"tooltip": str(_detail_definition_label.tooltip_text) if _detail_definition_label != null else "",
		"meta": str(_detail_meta_label.text) if _detail_meta_label != null else "",
		"code": _detail_code,
		"message": _detail_message,
	}


func snapshot() -> Dictionary:
	return {
		"state": _state,
		"kind": _kind,
		"namespace": _namespace_filter,
		"search": _search_text,
		"search_query": _search_query,
		"search_active": _search_active(),
		"search_count": _filtered_entries.size() if _search_active() else _entries.size(),
		"search_scanned": _search_scan_count,
		"search_pages": _search_scan_pages,
		"search_truncated": _search_scan_truncated,
		"search_cap": _search_scan_cap,
		"search_page_size": _search_scan_page_size,
		"search_status_label": (
			str(_page_status_label.text) if _page_status_label != null else ""
		),
		"action_status": (
			str(_action_status_label.text) if _action_status_label != null else ""
		),
		"last_copy_status": str(_last_copy_result.get("status", "")),
		"last_copy_reason": str(_last_copy_result.get("reason", "")),
		"last_export_status": str(_last_export_result.get("status", "")),
		"last_export_reason": str(_last_export_result.get("reason", "")),
		"copy_requests": _copy_requests,
		"export_requests": _export_requests,
		"pack_id": _pack_id,
		"pack_version": _pack_version,
		"checksum": _checksum,
		"total": _total,
		"count": _entries.size(),
		"limit": _limit,
		"page": _page_index(),
		"page_size": _page_size,
		"truncated": _truncated,
		"next_after": _next_after,
		"after": null if _after.is_empty() else _after,
		"after_echo": _after_echo,
		"back_depth": _back_stack.size(),
		"entries": _entries.duplicate(true),
		"row_count": _rows.size(),
		"selected_index": _selected_index,
		"selected_kind": (
			str((_entries[_selected_index] as Dictionary).get("kind", ""))
			if _selected_index >= 0 and _selected_index < _entries.size() else ""
		),
		"selected_id": (
			str((_entries[_selected_index] as Dictionary).get("id", ""))
			if _selected_index >= 0 and _selected_index < _entries.size() else ""
		),
		"detail": detail_snapshot(),
		"error_code": _error_code,
		"error_message": _error_message,
		"pack_label": str(_pack_label.text) if _pack_label != null else "",
		"checksum_label": str(_checksum_label.text) if _checksum_label != null else "",
		"page_label": str(_page_status_label.text) if _page_status_label != null else "",
		"list_state_label": (
			str(_list_state_label.text) if _list_state_label != null and _list_state_label.visible else ""
		),
		"error_label": (
			str(_error_label.text) if _error_label != null and _error_label.visible else ""
		),
		"prev_disabled": bool(_prev_button.disabled) if _prev_button != null else true,
		"next_disabled": bool(_next_button.disabled) if _next_button != null else true,
		"focus": _focus,
		"search_focus": (
			_search_edit != null and _search_edit.has_focus()
		),
	}


func gamepad_action(action: String) -> Dictionary:
	_dispatch_action(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"focus": _focus,
		"selected": _selected_index,
		"selected_kind": (
			str((_entries[_selected_index] as Dictionary).get("kind", ""))
			if _selected_index >= 0 and _selected_index < _entries.size() else ""
		),
		"selected_id": (
			str((_entries[_selected_index] as Dictionary).get("id", ""))
			if _selected_index >= 0 and _selected_index < _entries.size() else ""
		),
		"kind": _kind,
		"state": _state,
		"page": _page_index(),
		"row_count": _rows.size(),
	}


# --- Rendering ---------------------------------------------------------------

func _rebuild_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	_rows = []
	for index in range(_entries.size()):
		var row := Button.new()
		row.name = "Row%d" % index
		row.focus_mode = Control.FOCUS_ALL
		row.clip_text = true
		row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.text_direction = Control.TEXT_DIRECTION_LTR
		row.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		row.custom_minimum_size = Vector2(0.0, 28.0)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.pressed.connect(_on_row_pressed.bind(index))
		row.focus_entered.connect(_on_row_focused.bind(index))
		_rows_box.add_child(row)
		_rows.append(row)
	_apply_value_direction()


func _entry_row_text(entry: Dictionary, index: int) -> String:
	return _i18n.t(KEY_PREFIX + "row.text", {
		"index": _i18n.format_int(index + 1),
		"kind": str(entry.get("kind", "")),
		"id": str(entry.get("id", "")),
		"name": _text_or_none(entry.get("name")),
		"source": _text_or_none(entry.get("source")),
		"pack": _text_or_none(entry.get("pack_id")),
		"version": _text_or_none(entry.get("pack_version")),
	})


func _entry_row_a11y_name(entry: Dictionary) -> String:
	return _bounded_a11y(_i18n.t(KEY_PREFIX + "row.a11y_name", {
		"kind": str(entry.get("kind", "")),
		"id": str(entry.get("id", "")),
	}))


func _entry_row_a11y_desc(entry: Dictionary) -> String:
	return _bounded_a11y(_i18n.t(KEY_PREFIX + "row.a11y_desc", {
		"name": _text_or_none(entry.get("name")),
		"source": _text_or_none(entry.get("source")),
		"pack": _text_or_none(entry.get("pack_id")),
		"version": _text_or_none(entry.get("pack_version")),
	}))


func _row_text_limit() -> int:
	return MAX_ROW_TEXT


func _apply_row_chrome(index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var row: Button = _rows[index]
	if row == null or not is_instance_valid(row):
		return
	var selected := index == _selected_index
	Design.set_style_role(
		row, &"normal",
		func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED if selected else Design.ROW_NORMAL)
	)
	Design.set_style_role(row, &"hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(row, &"pressed", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(row, &"focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
	Design.set_style_role(row, &"disabled", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	for item in [
		&"font_color", &"font_hover_color", &"font_pressed_color",
		&"font_hover_pressed_color", &"font_focus_color",
	]:
		_theme_color(row, item, "text")
	_theme_color(row, &"font_disabled_color", "text_faint")


func _refresh_static_texts() -> void:
	_title_label.text = _i18n.t(KEY_PREFIX + "title")
	_subtitle_label.text = _i18n.t(KEY_PREFIX + "subtitle")
	_pack_title_label.text = _i18n.t(KEY_PREFIX + "pack.title")
	_list_title.text = _i18n.t(KEY_PREFIX + "list.title")
	_detail_title.text = _i18n.t(KEY_PREFIX + "detail.title")
	_detail_definition_title.text = _i18n.t(KEY_PREFIX + "detail.definition_title")
	_kind_label.text = _i18n.t(KEY_PREFIX + "kind.label")
	_hint_label.text = _i18n.t(KEY_PREFIX + "help")
	_prev_button.text = _i18n.t(KEY_PREFIX + "page.prev")
	_next_button.text = _i18n.t(KEY_PREFIX + "page.next")
	_reload_button.text = _i18n.t(KEY_PREFIX + "page.reload")
	_prev_button.tooltip_text = _i18n.t(KEY_PREFIX + "tooltip.prev")
	_next_button.tooltip_text = _i18n.t(KEY_PREFIX + "tooltip.next")
	_reload_button.tooltip_text = _i18n.t(KEY_PREFIX + "tooltip.reload")
	_pack_panel.tooltip_text = _i18n.t(KEY_PREFIX + "tooltip.pack")
	_detail_panel.tooltip_text = _i18n.t(KEY_PREFIX + "tooltip.details")
	if _search_edit != null:
		_search_edit.placeholder_text = _i18n.t(KEY_PREFIX + "search.placeholder")
		_search_edit.tooltip_text = _bounded_a11y(_i18n.t(KEY_PREFIX + "search.tooltip", {
			"cap": _i18n.format_int(_search_scan_cap),
		}))
	if _search_clear_button != null:
		_search_clear_button.text = _i18n.t(KEY_PREFIX + "search.clear")
		_search_clear_button.tooltip_text = _bounded_a11y(
			_i18n.t(KEY_PREFIX + "search.clear_tooltip")
		)
	if _copy_button != null:
		_copy_button.text = _i18n.t(KEY_PREFIX + "copy.button")
		_copy_button.tooltip_text = _bounded_a11y(_i18n.t(KEY_PREFIX + "copy.tooltip"))
	if _export_button != null:
		_export_button.text = _i18n.t(KEY_PREFIX + "export.button")
		_export_button.tooltip_text = _bounded_a11y(_i18n.t(KEY_PREFIX + "export.tooltip"))
	for kind in KIND_FILTERS:
		var button: Button = _kind_buttons.get(kind)
		if button == null:
			continue
		var label: String = str(_i18n.t(_kind_key(kind)))
		button.text = label
		button.tooltip_text = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.kind_button_desc", {
			"kind": label,
		}))


func _refresh_pack_and_page() -> void:
	if _state == "ok" or _state == "empty":
		_pack_label.text = _i18n.t(KEY_PREFIX + "pack.identity", {
			"pack": _text_or_none(_pack_id),
			"version": _text_or_none(_pack_version),
		})
		_checksum_label.text = _i18n.t(KEY_PREFIX + "pack.checksum", {
			"checksum": _text_or_none(_checksum),
		})
		_theme_color(_pack_label, &"font_color", "text")
	elif _state == "no_pack":
		_pack_label.text = _i18n.t(KEY_PREFIX + "pack.base")
		_checksum_label.text = _i18n.t(KEY_PREFIX + "pack.checksum_none")
		_theme_color(_pack_label, &"font_color", "text_muted")
	else:
		_pack_label.text = _i18n.t(KEY_PREFIX + "pack.unavailable")
		_checksum_label.text = _i18n.t(KEY_PREFIX + "pack.checksum_unavailable")
		_theme_color(_pack_label, &"font_color", "text_muted")

	_pack_label.tooltip_text = _bound_text(_pack_label.text, MAX_LABEL_TOOLTIP)
	_checksum_label.tooltip_text = _bound_text(_checksum_label.text, MAX_LABEL_TOOLTIP)

	if _search_active():
		if _search_scan_truncated:
			_page_status_label.text = _i18n.t(KEY_PREFIX + "page.status_search_truncated", {
				"page": _i18n.format_int(_page_index()),
				"count": _i18n.format_int(_entries.size()),
				"total": _i18n.format_int(_total),
				"scanned": _i18n.format_int(_search_scan_count),
				"cap": _i18n.format_int(_search_scan_cap),
			})
		else:
			_page_status_label.text = _i18n.t(KEY_PREFIX + "page.status_search", {
				"page": _i18n.format_int(_page_index()),
				"count": _i18n.format_int(_entries.size()),
				"total": _i18n.format_int(_total),
				"limit": _i18n.format_int(_limit),
			})
	else:
		_page_status_label.text = _i18n.t(KEY_PREFIX + "page.status", {
			"page": _i18n.format_int(_page_index()),
			"count": _i18n.format_int(_entries.size()),
			"total": _i18n.format_int(_total),
			"limit": _i18n.format_int(_limit),
		})
	_page_status_label.tooltip_text = _bound_text(_page_status_label.text, MAX_LABEL_TOOLTIP)
	if _action_status_label != null:
		var action_text := _current_action_status_text()
		_action_status_label.text = action_text
		_action_status_label.tooltip_text = _bound_text(action_text, MAX_LABEL_TOOLTIP)
		_theme_color(_action_status_label, &"font_color", "text_muted")

	if _state == "no_pack":
		_list_state_label.text = _i18n.t(KEY_PREFIX + "list.empty_no_pack")
		_list_state_label.visible = true
		_theme_color(_list_state_label, &"font_color", "text_muted")
		_error_label.visible = false
		_error_label.text = ""
	elif _state == "empty":
		_list_state_label.text = _i18n.t(KEY_PREFIX + "list.empty_results")
		_list_state_label.visible = true
		_theme_color(_list_state_label, &"font_color", "text_muted")
		_error_label.visible = false
		_error_label.text = ""
	elif _state == "error":
		_list_state_label.text = _i18n.t(KEY_PREFIX + "list.error_state")
		_list_state_label.visible = true
		_theme_color(_list_state_label, &"font_color", "danger")
		_error_label.text = _bound_text(_error_banner_text(), MAX_ERROR_DISPLAY)
		_error_label.visible = true
	else:
		_list_state_label.text = ""
		_list_state_label.visible = false
		_error_label.visible = false
		_error_label.text = ""

	_list_state_label.tooltip_text = (
		_bound_text(_list_state_label.text, MAX_LABEL_TOOLTIP)
		if _list_state_label.visible else ""
	)
	_error_label.tooltip_text = (
		_bound_text(_error_label.text, MAX_LABEL_TOOLTIP) if _error_label.visible else ""
	)

	_prev_button.disabled = not can_previous_page()
	_next_button.disabled = not can_next_page()
	_prev_button.focus_mode = Control.FOCUS_ALL if not _prev_button.disabled else Control.FOCUS_NONE
	_next_button.focus_mode = Control.FOCUS_ALL if not _next_button.disabled else Control.FOCUS_NONE



func _error_banner_text() -> String:
	var code := _error_code if not _error_code.is_empty() else "unknown"
	var message := _error_message
	if message.is_empty():
		message = _i18n.t(KEY_PREFIX + "error.unknown")
	return _i18n.t(KEY_PREFIX + "error.envelope", {"code": code, "message": message})


func _refresh_row_widgets() -> void:
	for index in range(_rows.size()):
		var row: Button = _rows[index]
		if row == null or not is_instance_valid(row):
			continue
		if index >= _entries.size():
			row.visible = false
			continue
		var entry: Dictionary = _entries[index]
		row.visible = true
		row.text = _bound_text(_entry_row_text(entry, index), _row_text_limit())
		row.tooltip_text = _bound_text(row.text, MAX_ROW_TOOLTIP)
		row.accessibility_name = _entry_row_a11y_name(entry)
		row.accessibility_description = _entry_row_a11y_desc(entry)
		row.text_direction = Control.TEXT_DIRECTION_LTR
		_apply_row_chrome(index)


func _detail_meta_text() -> String:
	match _detail_state:
		"found":
			var payload := _detail_payload
			return _i18n.t(KEY_PREFIX + "detail.meta", {
				"kind": _text_or_none(payload.get("kind", "")),
				"id": _text_or_none(payload.get("id", "")),
				"name": _text_or_none(payload.get("name")),
				"source": _text_or_none(payload.get("source")),
				"pack": _text_or_none(payload.get("pack_id")),
				"version": _text_or_none(payload.get("pack_version")),
			})
		"missing":
			return _i18n.t(KEY_PREFIX + "detail.missing", {
				"kind": str(_detail_payload.get("kind", "")),
				"id": str(_detail_payload.get("id", "")),
			})
		"error":
			var code := _detail_code if not _detail_code.is_empty() else "unknown"
			var message := _detail_message
			if message.is_empty():
				message = _i18n.t(KEY_PREFIX + "error.unknown")
			return _i18n.t(KEY_PREFIX + "detail.error", {
				"code": code, "message": message,
			})
	return _i18n.t(KEY_PREFIX + "detail.none")


func _detail_display_text() -> String:
	if _detail_state != "found":
		return ""
	if _detail_pretty.length() <= MAX_DETAIL_DISPLAY:
		return _detail_pretty
	return (
		_detail_pretty.left(MAX_DETAIL_DISPLAY).strip_edges()
		+ "\n" + _i18n.t(KEY_PREFIX + "detail.truncated")
	)


func _detail_tooltip_text() -> String:
	if _detail_state != "found":
		return _bound_text(_detail_meta_label.text, MAX_DETAIL_TOOLTIP)
	return _bound_text(_detail_pretty, MAX_DETAIL_TOOLTIP)


func _render_details() -> void:
	var meta := _detail_meta_text()
	_detail_meta_label.text = meta
	_detail_meta_label.tooltip_text = _bound_text(meta, MAX_LABEL_TOOLTIP)
	if _detail_state == "found":
		_theme_color(_detail_meta_label, &"font_color", "text")
		_detail_definition_title.visible = true
		_detail_definition_label.visible = true
		_detail_definition_label.text = _detail_display_text()
		_detail_definition_label.tooltip_text = _detail_tooltip_text()
	else:
		_theme_color(
			_detail_meta_label, &"font_color",
			"danger" if _detail_state in ["missing", "error"] else "text_muted"
		)
		_detail_definition_title.visible = false
		_detail_definition_label.visible = false
		_detail_definition_label.text = ""
		_detail_definition_label.tooltip_text = ""


func _focus_display() -> String:
	if _focus == "list":
		return _i18n.t(KEY_PREFIX + "focus.list")
	if _focus == "search":
		return _i18n.t(KEY_PREFIX + "focus.search")
	if _focus == "clear":
		return _i18n.t(KEY_PREFIX + "focus.clear")
	if _focus == "copy":
		return _i18n.t(KEY_PREFIX + "focus.copy")
	if _focus == "export":
		return _i18n.t(KEY_PREFIX + "focus.export")
	if _focus == "prev":
		return _i18n.t(KEY_PREFIX + "focus.prev")
	if _focus == "next":
		return _i18n.t(KEY_PREFIX + "focus.next")
	if _focus == "reload":
		return _i18n.t(KEY_PREFIX + "focus.reload")
	var kind := _kind_from_focus(_focus)
	if kind != NO_KIND:
		return _i18n.t(KEY_PREFIX + "focus.kind", {
			"kind": _i18n.t(_kind_key(kind)),
		})
	return _i18n.t(KEY_PREFIX + "focus.list")


func _refresh_focus_label() -> void:
	if _focus_label == null:
		return
	_focus_label.text = _i18n.t(KEY_PREFIX + "focus.status", {
		"target": _focus_display(),
	})
	_focus_label.tooltip_text = _bound_text(_focus_label.text, MAX_LABEL_TOOLTIP)


func _render_page() -> void:
	if _title_label == null or _i18n == null:
		return
	_refresh_static_texts()
	_refresh_pack_and_page()
	_refresh_row_widgets()
	_render_details()
	_refresh_focus_label()
	_refresh_accessibility()


# --- Accessibility -----------------------------------------------------------

func _set_a11y_text(control: Control, name: String, fallback: String) -> void:
	if control == null:
		return
	control.accessibility_name = _bounded_a11y(name)
	var text := ""
	if control is Label:
		text = (control as Label).text.strip_edges()
	elif control is Button:
		text = (control as Button).text.strip_edges()
	control.accessibility_description = _bounded_a11y(text if not text.is_empty() else fallback)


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
		"hint": _a11y_entry(_hint_label, "label"),
		"pack_title": _a11y_entry(_pack_title_label, "label"),
		"pack": _a11y_entry(_pack_label, "status"),
		"checksum": _a11y_entry(_checksum_label, "status"),
		"kind_label": _a11y_entry(_kind_label, "label"),
		"kinds": _a11y_entry(_kind_flow, "group"),
		"page_status": _a11y_entry(_page_status_label, "status"),
		"prev": _a11y_entry(_prev_button, "button"),
		"next": _a11y_entry(_next_button, "button"),
		"reload": _a11y_entry(_reload_button, "button"),
		"list_title": _a11y_entry(_list_title, "heading"),
		"list": _a11y_entry(_rows_box, "list"),
		"list_state": _a11y_entry(_list_state_label, "status"),
		"search": _a11y_entry(_search_edit, "text_field"),
		"search_clear": _a11y_entry(_search_clear_button, "button"),
		"copy": _a11y_entry(_copy_button, "button"),
		"export": _a11y_entry(_export_button, "button"),
		"action_status": _a11y_entry(_action_status_label, "status"),
		"error": _a11y_entry(_error_label, "status"),
		"detail_title": _a11y_entry(_detail_title, "heading"),
		"detail_meta": _a11y_entry(_detail_meta_label, "status"),
		"detail_definition_title": _a11y_entry(_detail_definition_title, "heading"),
		"detail_definition": _a11y_entry(_detail_definition_label, "label"),
		"focus": _a11y_entry(_focus_label, "status"),
	}
	var kind_buttons: Array = []
	for kind in KIND_FILTERS:
		var button: Button = _kind_buttons.get(kind)
		kind_buttons.append(_a11y_entry(button, "button"))
	var rows: Array = []
	for row in _rows:
		rows.append(_a11y_entry(row, "button"))
	var unlabelled: Array[String] = []
	var longest := 0
	var live := {}
	for key in entries.keys():
		var entry: Dictionary = entries[key]
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append(str(key))
		longest = maxi(longest, name.length())
		longest = maxi(longest, description.length())
		live[key] = entry["live"]
	for index in range(kind_buttons.size()):
		var entry: Dictionary = kind_buttons[index]
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append("kind_button:" + str(index))
		longest = maxi(longest, name.length())
		longest = maxi(longest, description.length())
	for index in range(rows.size()):
		var entry: Dictionary = rows[index]
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append("row:" + str(index))
		longest = maxi(longest, name.length())
		longest = maxi(longest, description.length())
	return {
		"entries": entries,
		"kind_buttons": kind_buttons,
		"rows": rows,
		"live": live,
		"state": _state,
		"kind": _kind,
		"counts": {
			"total": entries.size() + kind_buttons.size() + rows.size(),
			"unlabelled": unlabelled,
			"max_length": longest,
			"bound": MAX_A11Y,
			"rows": rows.size(),
			"kind_buttons": kind_buttons.size(),
		},
	}


func _refresh_accessibility() -> void:
	if _title_label == null:
		return
	_title_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.title_name"))
	_title_label.accessibility_description = _bounded_a11y(_title_label.text)
	_subtitle_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.subtitle_name"))
	_subtitle_label.accessibility_description = _bounded_a11y(_subtitle_label.text)
	_hint_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.hint_name"))
	_hint_label.accessibility_description = _bounded_a11y(_hint_label.text)
	_pack_title_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.pack_name"))
	_pack_title_label.accessibility_description = _bounded_a11y(_pack_title_label.text)
	_pack_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.pack_name"))
	_pack_label.accessibility_description = _bounded_a11y(_pack_label.text)
	_checksum_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.checksum_name"))
	_checksum_label.accessibility_description = _bounded_a11y(_checksum_label.text)
	_kind_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "kind.label"))
	_kind_label.accessibility_description = _bounded_a11y(_kind_label.text)
	_kind_flow.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.kind_selector_name"))
	_kind_flow.accessibility_description = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.kind_selector_desc"))
	for kind in KIND_FILTERS:
		var button: Button = _kind_buttons.get(kind)
		if button == null:
			continue
		var label: String = str(_i18n.t(_kind_key(kind)))
		button.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.kind_button_name", {
			"kind": label,
		}))
		button.accessibility_description = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.kind_button_desc", {
			"kind": label,
		}))
	_page_status_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.page_name"))
	_page_status_label.accessibility_description = _bounded_a11y(_page_status_label.text)
	_prev_button.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.prev_name"))
	_prev_button.accessibility_description = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.prev_desc"))
	_next_button.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.next_name"))
	_next_button.accessibility_description = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.next_desc"))
	_reload_button.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.reload_name"))
	_reload_button.accessibility_description = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.reload_desc"))
	if _search_edit != null:
		_search_edit.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.search_name"))
		if _search_active():
			_search_edit.accessibility_description = _bounded_a11y(_i18n.t(
				KEY_PREFIX + "a11y.search_desc_active", {
					"query": _search_query,
					"matches": _i18n.format_int(_filtered_entries.size()),
					"scanned": _i18n.format_int(_search_scan_count),
				}
			))
		else:
			_search_edit.accessibility_description = _bounded_a11y(
				_i18n.t(KEY_PREFIX + "a11y.search_desc")
			)
	if _search_clear_button != null:
		_search_clear_button.accessibility_name = _bounded_a11y(
			_i18n.t(KEY_PREFIX + "a11y.search_clear_name")
		)
		_search_clear_button.accessibility_description = _bounded_a11y(
			_i18n.t(KEY_PREFIX + "a11y.search_clear_desc")
		)
	if _copy_button != null:
		_copy_button.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.copy_name"))
		_copy_button.accessibility_description = _bounded_a11y(
			_i18n.t(KEY_PREFIX + "a11y.copy_desc")
		)
	if _export_button != null:
		_export_button.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.export_name"))
		_export_button.accessibility_description = _bounded_a11y(
			_i18n.t(KEY_PREFIX + "a11y.export_desc")
		)
	if _action_status_label != null:
		_action_status_label.accessibility_name = _bounded_a11y(
			_i18n.t(KEY_PREFIX + "a11y.action_status_name")
		)
		_action_status_label.accessibility_description = _bounded_a11y(
			_action_status_label.text if not _action_status_label.text.is_empty()
			else _i18n.t(KEY_PREFIX + "action.idle")
		)
	_list_title.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "list.title"))
	_list_title.accessibility_description = _bounded_a11y(_list_title.text)
	_rows_box.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.list_name"))
	var list_desc := ""
	if _state == "no_pack":
		list_desc = _i18n.t(KEY_PREFIX + "a11y.list_no_pack")
	elif _state == "empty":
		list_desc = _i18n.t(KEY_PREFIX + "a11y.list_empty")
	elif _state == "error":
		list_desc = _i18n.t(KEY_PREFIX + "a11y.list_error")
	elif _search_active():
		list_desc = _i18n.t(KEY_PREFIX + "a11y.list_desc", {
			"count": _i18n.format_int(_entries.size()),
			"total": _i18n.format_int(_total),
			"page": _i18n.format_int(_page_index()),
		})
		if _search_scan_truncated:
			list_desc += " " + _i18n.t(KEY_PREFIX + "search.truncated", {
				"cap": _i18n.format_int(_search_scan_cap),
			})
	else:
		list_desc = _i18n.t(KEY_PREFIX + "a11y.list_desc", {
			"count": _i18n.format_int(_entries.size()),
			"total": _i18n.format_int(_total),
			"page": _i18n.format_int(_page_index()),
		})
	_rows_box.accessibility_description = _bounded_a11y(list_desc)
	_list_state_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.list_state_name"))
	_list_state_label.accessibility_description = _bounded_a11y(
		_list_state_label.text if _list_state_label.visible else list_desc
	)
	_error_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.error_name"))
	_error_label.accessibility_description = _bounded_a11y(
		_error_label.text if _error_label.visible else _i18n.t(KEY_PREFIX + "a11y.error_none")
	)
	_error_label.accessibility_live = (
		A11Y_LIVE_ASSERTIVE if _error_label.visible else A11Y_LIVE_OFF
	)
	_detail_title.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "detail.title"))
	_detail_title.accessibility_description = _bounded_a11y(_detail_title.text)
	_detail_meta_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.detail_name"))
	_detail_meta_label.accessibility_description = _bounded_a11y(_detail_meta_label.text)
	_detail_definition_title.accessibility_name = _bounded_a11y(
		_i18n.t(KEY_PREFIX + "a11y.definition_name")
	)
	_detail_definition_title.accessibility_description = _bounded_a11y(
		_detail_definition_title.text
	)
	_detail_definition_label.accessibility_name = _bounded_a11y(
		_i18n.t(KEY_PREFIX + "a11y.definition_name")
	)
	if _detail_state == "found":
		_detail_definition_label.accessibility_description = _bounded_a11y(
			_i18n.t(KEY_PREFIX + "a11y.definition_desc", {
				"kind": str(_detail_payload.get("kind", "")),
				"id": str(_detail_payload.get("id", "")),
			})
		)
	else:
		_detail_definition_label.accessibility_description = _bounded_a11y(
			_detail_meta_label.text
		)
	_focus_label.accessibility_name = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.focus_name"))
	_focus_label.accessibility_description = _bounded_a11y(_i18n.t(KEY_PREFIX + "a11y.focus_desc", {
		"target": _focus_display(),
	}))


# --- Focus and navigation ----------------------------------------------------

func _focus_ring_entries() -> Array:
	var ring: Array = []
	for kind in KIND_FILTERS:
		ring.append("kind:" + _kind_focus_id(kind))
	ring.append("search")
	ring.append("clear")
	ring.append("copy")
	ring.append("export")
	ring.append("list")
	if _prev_button != null and not _prev_button.disabled:
		ring.append("prev")
	if _next_button != null and not _next_button.disabled:
		ring.append("next")
	ring.append("reload")
	return ring


func _focus_is_disabled(focus: String) -> bool:
	if focus == "prev":
		return _prev_button == null or _prev_button.disabled
	if focus == "next":
		return _next_button == null or _next_button.disabled
	return false


func _ensure_focus_valid() -> void:
	if _focus_is_disabled(_focus):
		_focus = "list"


func _focus_selected_row() -> void:
	if _selected_index < 0 or _selected_index >= _rows.size():
		return
	var row = _rows[_selected_index]
	if row != null and is_instance_valid(row) and row.visible:
		row.grab_focus()
		if _list_scroll != null:
			_list_scroll.ensure_control_visible(row)


func _focus_kind_button(kind: String) -> void:
	var button: Button = _kind_buttons.get(kind)
	if button != null and is_instance_valid(button):
		button.grab_focus()


func _set_focus(focus: String) -> void:
	if focus.is_empty():
		focus = "list"
	if _focus_is_disabled(focus):
		focus = "list"
	_focus = focus
	if focus == "list":
		_focus_selected_row()
	elif focus == "search":
		if _search_edit != null:
			_search_edit.grab_focus()
	elif focus == "clear":
		if _search_clear_button != null:
			_search_clear_button.grab_focus()
	elif focus == "copy":
		if _copy_button != null:
			_copy_button.grab_focus()
	elif focus == "export":
		if _export_button != null:
			_export_button.grab_focus()
	elif focus == "prev":
		if _prev_button != null and not _prev_button.disabled:
			_prev_button.grab_focus()
	elif focus == "next":
		if _next_button != null and not _next_button.disabled:
			_next_button.grab_focus()
	elif focus == "reload":
		if _reload_button != null:
			_reload_button.grab_focus()
	elif focus.begins_with("kind:"):
		var kind := _kind_from_focus(focus)
		if kind != NO_KIND:
			_focus_kind_button(kind)
	_refresh_focus_label()
	_refresh_accessibility()


func _sync_focus(focus: String) -> void:
	if _focus == focus:
		return
	_focus = focus
	_refresh_focus_label()
	_refresh_accessibility()


func _step_kind(step: int) -> bool:
	var kind := _kind_from_focus(_focus)
	if kind == NO_KIND:
		return false
	var index := KIND_FILTERS.find(kind)
	var next_kind: String = KIND_FILTERS[posmod(index + step, KIND_FILTERS.size())]
	var focus_id := "kind:" + _kind_focus_id(next_kind)
	set_kind(next_kind)
	_focus = focus_id
	_focus_kind_button(next_kind)
	_refresh_focus_label()
	_refresh_accessibility()
	return true


func _step_row(step: int) -> bool:
	if _entries.is_empty():
		return false
	_focus = "list"
	var index := _selected_index
	if index < 0 or index >= _entries.size():
		index = 0
	else:
		index = posmod(index + step, _entries.size())
	select_row(index)
	_focus_selected_row()
	_refresh_focus_label()
	_refresh_accessibility()
	return true


func _move_focus(direction: int) -> bool:
	var ring := _focus_ring_entries()
	if ring.is_empty():
		return false
	var index := ring.find(_focus)
	if index < 0:
		index = 0
	var focus: String = ring[posmod(index + direction, ring.size())]
	_set_focus(focus)
	return true


func _accept_focused() -> bool:
	match _focus:
		"search":
			_submit_search()
			return true
		"clear":
			clear_search()
			return true
		"copy":
			copy_filtered_tsv()
			return true
		"export":
			export_filtered_tsv()
			return true
		"list":
			if _selected_index < 0 or _selected_index >= _entries.size():
				return false
			var entry: Dictionary = _entries[_selected_index]
			_load_detail(str(entry.get("kind", "")), str(entry.get("id", "")), true)
			_render_page()
			return _detail_state != "none"
		"prev":
			if not can_previous_page():
				return false
			return previous_page()
		"next":
			if not can_next_page():
				return false
			return next_page()
		"reload":
			refresh()
			return true
	if _focus.begins_with("kind:"):
		var kind := _kind_from_focus(_focus)
		if kind == NO_KIND:
			return false
		set_kind(kind)
		return true
	return false


func _cancel_focus() -> bool:
	if _focus == "search" and not _search_query.is_empty():
		clear_search()
		_focus = "search"
		if _search_edit != null:
			_search_edit.grab_focus()
		_refresh_focus_label()
		_refresh_accessibility()
		return true
	_focus = "list"
	if not _rows.is_empty():
		_focus_selected_row()
	_refresh_focus_label()
	_refresh_accessibility()
	return true


func _dispatch_action(action: String) -> bool:
	if not GAMEPAD_ACTIONS.has(action):
		return false
	var handled := false
	match action:
		"ui_up":
			if _focus.begins_with("kind:"):
				handled = _step_kind(-1)
			elif _focus == "search":
				_submit_search()
				handled = _step_row(-1)
			else:
				handled = _step_row(-1)
		"ui_down":
			if _focus.begins_with("kind:"):
				handled = _step_kind(1)
			elif _focus == "search":
				_submit_search()
				handled = _step_row(1)
			else:
				handled = _step_row(1)
		"ui_left":
			handled = _move_focus(-1)
		"ui_right":
			handled = _move_focus(1)
		"ui_accept":
			handled = _accept_focused()
		"ui_cancel":
			handled = _cancel_focus()
		"focus_next":
			handled = _move_focus(1)
		"focus_prev":
			handled = _move_focus(-1)
	if not handled:
		return false
	_gamepad_active = action != "ui_cancel"
	_last_action = action
	return true


func _action_for_event(event: InputEvent) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return ""
		# A focused LineEdit owns printable keys, editing shortcuts, and its
		# own Enter/Escape/Tab/arrow conventions (see `_on_search_gui_input`).
		if UiFocus.has_text_input_focus(self):
			return ""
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


func _unhandled_input(event: InputEvent) -> void:
	var action := _action_for_event(event)
	if action.is_empty():
		return
	if _dispatch_action(action):
		get_viewport().set_input_as_handled()


# --- Control callbacks -------------------------------------------------------

func _on_kind_pressed(kind: String) -> void:
	_focus = "kind:" + _kind_focus_id(kind)
	set_kind(kind)
	_focus = "kind:" + _kind_focus_id(kind)
	_refresh_focus_label()
	_refresh_accessibility()


func _on_kind_focus_entered(kind: String) -> void:
	_sync_focus("kind:" + _kind_focus_id(kind))


func _on_row_pressed(index: int) -> void:
	_focus = "list"
	if index < 0 or index >= _entries.size():
		return
	select_row(index)
	_refresh_focus_label()
	_refresh_accessibility()


func _on_row_focused(index: int) -> void:
	_sync_focus("list")
	if index < 0 or index >= _entries.size():
		return
	var entry: Dictionary = _entries[index]
	var key := str(entry.get("kind", "")) + "/" + str(entry.get("id", ""))
	if index != _selected_index or _detail_key != key:
		select_row(index)


func _on_prev_pressed() -> void:
	previous_page()


func _on_next_pressed() -> void:
	next_page()


func _on_reload_pressed() -> void:
	refresh()


func _sync_search_field() -> void:
	if _search_edit == null or _search_edit.text == _search_text:
		return
	_syncing_search = true
	_search_edit.text = _search_text
	_syncing_search = false


func _on_search_text_changed(new_text: String) -> void:
	if _syncing_search:
		return
	var clamped := new_text.left(MAX_SEARCH_QUERY)
	if _search_edit != null and _search_edit.text != clamped:
		_syncing_search = true
		_search_edit.text = clamped
		_syncing_search = false
	_search_text = clamped
	_search_query = clamped.strip_edges().to_lower()
	_reset_paging()
	_load_page()


func _on_search_submitted(_text: String) -> void:
	_submit_search()


func _on_search_focus_entered() -> void:
	_sync_focus("search")


func _on_search_clear_focus_entered() -> void:
	_sync_focus("clear")


func _on_copy_focus_entered() -> void:
	_sync_focus("copy")


func _on_export_focus_entered() -> void:
	_sync_focus("export")


func _on_search_clear_pressed() -> void:
	clear_search()
	_focus = "search"
	if _search_edit != null and _search_edit.is_visible_in_tree():
		_search_edit.grab_focus()
	_refresh_focus_label()
	_refresh_accessibility()


func _on_copy_pressed() -> void:
	copy_filtered_tsv()


func _on_export_pressed() -> void:
	export_filtered_tsv()


func _submit_search() -> void:
	if _rows.is_empty():
		_focus = "search"
		if _search_edit != null and _search_edit.is_visible_in_tree():
			_search_edit.grab_focus()
	else:
		_focus = "list"
		_focus_selected_row()
	_refresh_focus_label()
	_refresh_accessibility()


func _on_search_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.keycode if key.keycode != 0 else key.physical_keycode
	match code:
		KEY_ESCAPE:
			if not _search_query.is_empty():
				clear_search()
				_focus = "search"
				if _search_edit != null:
					_search_edit.grab_focus()
				_refresh_focus_label()
				_refresh_accessibility()
			else:
				_cancel_focus()
			get_viewport().set_input_as_handled()
		KEY_ENTER, KEY_KP_ENTER:
			_submit_search()
			get_viewport().set_input_as_handled()
		KEY_UP:
			_submit_search()
			_step_row(-1)
			get_viewport().set_input_as_handled()
		KEY_DOWN:
			_submit_search()
			_step_row(1)
			get_viewport().set_input_as_handled()
		KEY_TAB:
			_move_focus(-1 if key.shift_pressed else 1)
			get_viewport().set_input_as_handled()
