extends Control

## Emitted when an embedded host should close the overlay (Esc in shared mode).
signal close_requested

## Standalone production settlement screen shell (local bridge mutations).
##
## Implements `docs/85 - Connected Settlement Surface.md` §7 over the local
## bridge: a cursor-paged list over `settlements_page(after_id, limit)`, the
## detail pane with `players_list()` names and the D-039 `tax_projection(rate)`
## preview, plus local claim, rename, tax, invite, role, remove, transfer, and
## release actions. The header records the `Local` authority mode.
##
## Every mutation re-reads the selected record/page first and sends the fresh
## `membership_revision`; a rejection never changes a row, the selected member,
## or the page. Rename and the destructive actions use an explicit confirm or
## two-press flow. Settlement founding stays outside this screen.
##
## Run:
##   godot --path godot res://settlement_screen.tscn
##   godot --path godot res://settlement_screen.tscn -- --empty
##   godot --headless --path godot res://settlement_screen.tscn -- --smoke
##   godot --path godot res://settlement_screen.tscn -- --connected --host H --port P --name NAME
##   godot --headless --path godot res://settlement_screen.tscn -- --smoke --connected --port P
##
## Embedded mode (`world_placement.gd`, `F10`): the host calls
## `configure_shared(core, seed)` before adding this scene, so the screen reads,
## mutates, and projects tax over the live world core instead of creating a
## second `TownsmithCore`. The screen never frees the injected core, emits
## `close_requested` on `Esc`, and `is_visible_in_tree()` gates all input while
## the host keeps the overlay hidden. The standalone launch path still creates
## and owns its own local core.
##
## Final smoke markers, printed twice with identical output:
##   SETTLEMENT_SCREEN status=ok pages=3 settlements=23 actions=13 accepted=8 rejected=5 checksum=<16 hex>
##   SETTLEMENT_SCREEN_CONNECTED status=ok settlements=1 players=2 actions=10 accepted=8 rejected=2 checksum=<16 hex>
##
## Copy / Export TSV: a focusable Copy / Export TSV pair sits under the action
## bar and joins the focus ring as the `export` group (Tab/arrows, Left/Right
## switches the pair, Enter/Space/A or click activates, pad D-pad/A works).
## Both read the FULL settlement store through the read-only bridge page/list
## calls - every page, ascending id, independent of the visible page,
## selection, or scroll - with localized headers, `—` plus an explicit reason
## for absent fields, and TSV quoting for tabs, newlines, carriage returns,
## quotes, and backslashes. Export writes atomically (`.tmp` + rename) to
## `user://exports/settlements.tsv`, injectable for tests, capped at 1,024
## rows / 1 MiB, and refuses closed/empty/unavailable/oversized/IO failures.
## Neither action mutates a settlement, the store, or a save. The headless
## contract is `SETTLEMENT_SCREEN_EXPORT status=ok checks=<n> copy=1 export=1
## full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`
## (`--smoke-export`, scripts/smoke_settlement_screen_export.sh).
##
## Connected mode is the server-authoritative slice: reads come from
## `settlement_list`/`player_list`, and claim, rename, tax, invite, set-role,
## remove, transfer, and release all send the D-033 commands through
## `settlement_screen_net.gd`. Every mutation re-reads the selected record and
## uses that fresh `membership_revision`; a reject keeps the cached row, the
## selection, and the world checksum unchanged and shows the stable code.
## Release is enabled for an owned record because the server owns the Admin
## ceiling: a Mayor session gets `role.forbidden` back and shows the localized
## `release requires Admin` reason. Local mode is unchanged.
##
## For RTL locales the full-rect root (and the rename/picker/confirm overlays
## beneath it) mirrors through `UiDirection.apply_root()` on startup and on
## `WorldI18n.locale_changed`; columns, rows, panels, and buttons flip while
## the rename field stays LTR so ids, names, numbers, roles, tax values, and
## bridge messages remain readable. EN/DE stay LTR and restore exact geometry.

const WorldI18n = preload("res://world_i18n.gd")
const SettlementScreenNet = preload("res://settlement_screen_net.gd")
const UiDirection = preload("res://ui_direction.gd")
const UiMotion = preload("res://ui_motion.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SUITE := "settlement_screen"
const DEFAULT_SEED := 2026
const PAGE_SIZE := 8
const MAX_TAX_RATE := 100
const TAX_STEP := 5
const NAME_MAX_CHARS := 48
const MEMBER_ROLE_CYCLE := ["member", "builder", "manager"]

## Copy / Export TSV. The actions are read-only presentation over the full
## settlement store: `EXPORT_DIR` is the shipped target and the smoke injects
## its own directory. Caps keep one export bounded and are tightened by tests.
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "settlements.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
## Both bridge and server clamp one settlement page to 256 records.
const EXPORT_PAGE_LIMIT := 256
## Page-read guard: 1,025 rows at 256 per page needs five pages; the cap keeps
## a misbehaving bridge from looping forever.
const EXPORT_MAX_PAGES := 64
const NOT_AVAILABLE := "—"
## Bounded a11y name/description and live announcement (docs/102).
const A11Y_EXPORT_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const EXPORT_COLUMN_COUNT := 14

## Visible action order and keyboard shortcuts. Number keys 1–8 and the page
## keys stay list navigation; these are the only action shortcuts.
const ACTION_ORDER := [
	["claim", "C"],
	["rename", "N"],
	["tax", "T"],
	["transfer", "Y"],
	["invite", "I"],
	["cycle_role", "M"],
	["remove_member", "Del"],
	["release", "X"],
]
const ACTION_LABEL_KEYS := {
	"claim": "base.ui.settlement_screen.action.claim",
	"rename": "base.ui.settlement_screen.action.rename",
	"tax": "base.ui.settlement_screen.action.tax",
	"transfer": "base.ui.settlement_screen.action.transfer",
	"invite": "base.ui.settlement_screen.action.invite",
	"cycle_role": "base.ui.settlement_screen.action.cycle_role",
	"remove_member": "base.ui.settlement_screen.action.remove_member",
	"release": "base.ui.settlement_screen.action.release",
}

## Fixed Tab order from docs/85 §7.2 extended with the read-only `export` pair.
## Rows, detail, and members are skipped while they have no content; tax and the
## action bar are always present.
const FOCUS_GROUPS := ["header", "paging", "rows", "detail", "stale", "members", "tax", "actions", "export"]
## Actions reachable from the focus model's action group. Tax is its own stop.
const FOCUS_ACTION_ORDER := [
	"claim",
	"rename",
	"transfer",
	"invite",
	"cycle_role",
	"remove_member",
	"release",
]
## Read-only Copy / Export TSV pair in the `export` focus group.
const EXPORT_ACTION_ORDER := ["copy", "export"]
const MODAL_EDIT := 0
const MODAL_CANCEL := 1
const MODAL_SAVE := 2
const MODAL_FOCUS_ORDER := [MODAL_EDIT, MODAL_CANCEL, MODAL_SAVE]
## Destructive confirmation modal focus. Cancel is the default so a stray
## accept never sends the command.
const CONFIRM_FOCUS_CANCEL := 0
const CONFIRM_FOCUS_ACCEPT := 1
const CONFIRM_FOCUS_ORDER := [CONFIRM_FOCUS_CANCEL, CONFIRM_FOCUS_ACCEPT]

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named constants). The list and detail use polite announcements; errors and
## rejections use assertive.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
## Deterministic gamepad actions. Live joypad events resolve through the input
## map first, then the local button fallbacks, so a stock map still works.
const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
]
const STICK_DEADZONE := 0.5

## Compact names for the joypad controls read from the active InputMap. This
## table only names the buttons; the footer reads the bindings themselves.
const JOY_BUTTON_GLYPHS := {
	JOY_BUTTON_A: "A",
	JOY_BUTTON_B: "B",
	JOY_BUTTON_X: "X",
	JOY_BUTTON_Y: "Y",
	JOY_BUTTON_LEFT_SHOULDER: "LB",
	JOY_BUTTON_RIGHT_SHOULDER: "RB",
	JOY_BUTTON_BACK: "Back",
	JOY_BUTTON_START: "Start",
	JOY_BUTTON_DPAD_UP: "D-pad Up",
	JOY_BUTTON_DPAD_DOWN: "D-pad Down",
	JOY_BUTTON_DPAD_LEFT: "D-pad Left",
	JOY_BUTTON_DPAD_RIGHT: "D-pad Right",
}
const JOY_AXIS_GLYPHS := {
	JOY_AXIS_LEFT_X: "Left Stick",
	JOY_AXIS_LEFT_Y: "Left Stick",
	JOY_AXIS_TRIGGER_LEFT: "LT",
	JOY_AXIS_TRIGGER_RIGHT: "RT",
}
## Shape of the local button fallbacks in `_gamepad_action_for_event`. Used
## only when the active InputMap has no joypad binding for an action, so the
## footer never claims a control the pad cannot press.
const JOY_ACTION_FALLBACK_GLYPHS := {
	"ui_up": "D-pad Up/Left Stick",
	"ui_down": "D-pad Down/Left Stick",
	"ui_left": "D-pad Left/Left Stick",
	"ui_right": "D-pad Right/Left Stick",
	"ui_accept": "A",
	"ui_cancel": "B",
}

## Local rename codes are shape validation, not server rejection codes. They
## map to the `rename.*` text keys instead of leaking the raw code.
const RENAME_ERROR_KEYS := {
	"empty_name": "base.ui.settlement_screen.rename.empty",
	"name_too_long": "base.ui.settlement_screen.rename.too_long",
	"name_unchanged": "base.ui.settlement_screen.rename.unchanged",
	"invalid_name": "base.ui.settlement_screen.rename.invalid",
}

## Permission bit -> localized token. Mirrors `SettlementPermission` in
## `core_city::settlement`; only granted tokens are rendered.
const MEMBER_PERMISSION_KEYS := [
	[1, "base.ui.settlement_screen.permission.build"],
	[2, "base.ui.settlement_screen.permission.manage"],
	[4, "base.ui.settlement_screen.permission.tax"],
	[8, "base.ui.settlement_screen.permission.members"],
]

const FIXTURE_PLAYER_NAMES := {
	7: "Mayor",
	11: "Manager",
	12: "Member",
	13: "Builder",
}
const FIXTURE_PLAYER_MAX_ID := 13
const FIXTURE_UNOWNED_OWNER := "ai"
const FIXTURE_SETTLEMENT_COUNT := 23
## Claimed by an id with no registered display name, so the `#id` owner
## fallback is exercised through the real bridge path.
const FIXTURE_FALLBACK_OWNER_ID := 9002
## Invited to settlement 2 without a registered name: the `#id` member fallback.
const FIXTURE_FALLBACK_MEMBER_ID := 9001

const MUTED_COLOR := Color(0.66, 0.71, 0.78)
const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const FOCUS_COLOR := Color(0.36, 0.78, 1.0, 0.95)
const FOCUS_HALO_COLOR := Color(0.36, 0.78, 1.0, 0.3)

const DEFAULT_HOST := "127.0.0.1"
const DEFAULT_PORT := 47015
const DEFAULT_PLAYER_NAME := "settlement-screen"
const CONNECTED_FOUND_NAME := "Harbor"
const CONNECTED_RENAMED_NAME := "Port Harbor"
const CONNECTED_FOUND_RADIUS_M := 64
## Smoke-only second session. The main Mayor session opens first, so the roster
## is Mayor=1, Builder=2 before the screen reads it.
const CONNECTED_SEED_PLAYER := "Builder"

var smoke_mode := false
var empty_mode := false
var unavailable_mode := false
var _connected_mode := false
var _export_smoke_mode := false

var _i18n
var _core = null
var _shared_core = null
var _shared := false
var _net = null
var _seed := DEFAULT_SEED
var _locale_override := ""
var _host := DEFAULT_HOST
var _port := DEFAULT_PORT
var _player_name := DEFAULT_PLAYER_NAME
var _world_checksum := ""

# Page model. The cursor stack holds the exclusive `after_id` for each visited
# page; forward paging appends the response `next_after`, never an array index.
var _cursor_stack: Array[int] = [0]
var _page_index := 0
var _next_after := 0
var _rows: Array = []
var _crime_state: Dictionary = {}
var _crime_rows: Dictionary = {}
var _matched := 0
var _has_more := false
var _checksum := ""
var _selected_index := 0
var _selected_id := 0
var _error_code := ""

var _player_names: Dictionary = {}
var _syncing_list := false

# Mutation state. `_selected_member` is a player id, so a page refresh keeps
# the member selection by identity. Pending confirmations are scoped to the
# settlement id and player id that armed them.
var _selected_member := 0
var _pending_remove_id := 0
var _pending_remove_player := 0
var _pending_release_id := 0
# Destructive confirmation modal. `_confirm_action` is release, transfer, or
# remove_member; the pending ids above mirror the target while it is open and
# are cleared with it. Confirm always re-reads the record and re-opens the
# dialog when the revision moved instead of mutating blindly.
var _confirm_open := false
var _confirm_action := ""
var _confirm_settlement_id := 0
var _confirm_settlement_name := ""
var _confirm_settlement_display := ""
var _confirm_owner_text := ""
var _confirm_target_id := 0
var _confirm_target_text := ""
var _confirm_revision := 0
var _confirm_focus := CONFIRM_FOCUS_CANCEL
var _confirm_opener_group := "actions"
var _confirm_opener_action := "release"
var _status_text := ""
## True while `_status_text` carries a rejection or unavailable reason. Drives
## the assertive live role without changing the rendered text or the smoke
## counters.
var _status_error := false
var _rename_open := false
var _rename_target_id := 0
var _action_count := 0
var _accepted_count := 0
var _rejected_count := 0

# Focus model. The screen owns focus explicitly so keyboard, mouse, and the
# headless smoke all move through the same deterministic groups.
var _focus_group := "header"
var _focus_paging := 0
var _focus_action := 0
var _focus_export := 0
var _focus_member_index := 0
var _modal_focus := MODAL_EDIT
var _modal_opener_group := "actions"
var _modal_opener_action := "rename"

# Gamepad modality. This is presentation state only: every action routes through
# the same focus groups and handlers as the keyboard, and it never mutates the
# settlement store by itself.
var _gamepad_active := false
var _last_action := ""
## Smoke-only count of the `SETTLEMENT_SCREEN_GAMEPAD` assertions.
var _gamepad_checks := 0
var _stick_held := false
var _virtual_keyboard_requested := false
var _virtual_keyboard_requests := 0
var _virtual_keyboard_clears := 0

var _title_label: Label
var _authority_label: Label
var _world_checksum_label: Label
var _header: HBoxContainer
var _page_bar: HBoxContainer
var _page_prev: Button
var _page_next: Button
var _page_label: Label
var _list: ItemList
var _more_label: Label
var _help_label: Label
var _detail_box: VBoxContainer
var _detail_title: Label
var _detail_center: Label
var _detail_owner: Label
var _detail_tax: Label
var _detail_revision: Label
var _projection_label: Label
var _detail_police: Label
var _detail_crime: Label
var _stale_row: HBoxContainer
var _stale_label: Label
var _stale_retry: Button
var _stale_id := 0
var _stale_old_revision := 0
var _stale_fresh_revision := 0
var _members_title: Label
var _members_box: VBoxContainer
var _member_buttons: Array[Button] = []
var _detail_empty: Label
var _status_label: Label
var _footer_label: Label
var _rename_hint: Label
var _action_bar: HFlowContainer
var _action_buttons: Dictionary = {}
var _focus_ring: Control

# Copy / Export TSV. The pair is read-only presentation: it reads the full
# settlement store and writes only the optional export file.
var _export_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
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
var _last_announcement := ""
var _export_checks := 0
var _export_failures: Array[String] = []
var _export_flags: Dictionary = {}
var _injected_clipboard_text := ""

var _rename_overlay: Control
var _rename_title: Label
var _rename_edit: LineEdit
var _rename_count: Label
var _rename_error: Label
var _rename_cancel: Button
var _rename_save: Button

# Connected roster picker. Rows are a filtered view of `_player_names`, so the
# existing paged name cache is the only roster read. Focus starts on Cancel and
# the opener's focus group/action is restored on close.
var _picker_open := false
var _picker_action := ""
var _picker_target_id := 0
var _picker_target_name := ""
var _picker_self_id := 0
var _picker_owner_id := 0
var _picker_title: Label
var _picker_list: ItemList
var _picker_page_label: Label
var _picker_empty: Label
var _picker_hint: Label
var _picker_cancel: Button
var _picker_overlay: Control
var _picker_container: VBoxContainer
var _picker_rows: Array = []
var _picker_selected := 0
var _picker_focus_cancel := true
var _picker_opener_group := "actions"
var _picker_opener_action := "invite"
var _picker_checks := 0
var _confirm_checks := 0
var _a11y_checks := 0

var _confirm_overlay: Control
var _confirm_title: Label
var _confirm_body: Label
var _confirm_consequence: Label
var _confirm_hint: Label
var _confirm_cancel: Button
var _confirm_accept: Button


## Host entry point for embedded mode. Call before `add_child`; the screen
## never frees or resets the injected core.
func configure_shared(core: Object, seed: int) -> void:
	_shared = true
	_shared_core = core
	_seed = seed


func is_shared() -> bool:
	return _shared


func _ready() -> void:
	if not _shared:
		_parse_args()
	# The headless contract is pinned in English; `--locale de` previews the
	# localized UI and the smoke switches locales itself.
	var locale := _locale_override
	if locale.is_empty() and smoke_mode:
		locale = "en"
	_i18n = WorldI18n.new(locale)
	_build_ui()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	if _shared:
		_core = _shared_core
		_refresh_player_names()
		_load_page(0)
		return
	if _connected_mode:
		if smoke_mode:
			_run_connected_smoke()
		else:
			_start_connected_session()
	elif smoke_mode:
		if _export_smoke_mode:
			_run_export_smoke()
		else:
			_run_smoke()
	elif empty_mode:
		_run_empty()
	elif unavailable_mode:
		_run_unavailable()
	else:
		_start_local_session()


## Active layout direction ("ltr"/"rtl") for settlement-screen mirroring (docs/16 §11c).
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Mirror/unmirror the full-rect settlement screen root for `direction`. The
## header, body columns, list/detail panes, page/action bars, rows, buttons,
## and rename/picker/confirm overlays inherit `layout_direction` and mirror as
## a unit. The rename field stays LTR so settlement ids, names, numbers,
## player names/roles, tax values, and bridge codes remain readable.
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, UiDirection.normalize(direction))
	_apply_value_direction()


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _on_locale_changed(_locale: String) -> void:
	_apply_direction()


func _apply_value_direction() -> void:
	UiDirection.apply_ltr_value(_rename_edit)


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--smoke":
			smoke_mode = true
		elif arg == "--smoke-export":
			smoke_mode = true
			_export_smoke_mode = true
		elif arg == "--connected":
			_connected_mode = true
		elif arg == "--empty":
			empty_mode = true
		elif arg == "--unavailable":
			unavailable_mode = true
		elif arg == "--host" and index + 1 < args.size():
			index += 1
			_host = args[index]
		elif arg == "--port" and index + 1 < args.size():
			index += 1
			var port_text: String = args[index]
			if port_text.is_valid_int() and int(port_text) >= 1 and int(port_text) <= 65535:
				_port = int(port_text)
		elif arg == "--name" and index + 1 < args.size():
			index += 1
			_player_name = args[index]
		elif arg == "--seed" and index + 1 < args.size():
			index += 1
			var raw: String = args[index]
			if raw.is_valid_int() and int(raw) >= 0:
				_seed = int(raw)
		elif arg == "--locale" and index + 1 < args.size():
			index += 1
			_locale_override = args[index]
		index += 1


# --- UI --------------------------------------------------------------------

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	header.mouse_filter = Control.MOUSE_FILTER_STOP
	header.gui_input.connect(_on_header_gui_input)
	_header = header
	_title_label = Label.new()
	_title_label.add_theme_font_size_override("font_size", 22)
	_title_label.add_theme_color_override("font_color", TEXT_COLOR)
	header.add_child(_title_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	_authority_label = Label.new()
	_authority_label.add_theme_color_override("font_color", MUTED_COLOR)
	_authority_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(_authority_label)
	_world_checksum_label = Label.new()
	_world_checksum_label.add_theme_color_override("font_color", MUTED_COLOR)
	_world_checksum_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(_world_checksum_label)
	root.add_child(header)
	root.add_child(HSeparator.new())

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 16)
	root.add_child(body)

	# List pane.
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(680, 0)
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 6)
	body.add_child(left)

	_page_bar = HBoxContainer.new()
	_page_bar.add_theme_constant_override("separation", 6)
	left.add_child(_page_bar)
	_page_prev = Button.new()
	_page_prev.focus_mode = Control.FOCUS_NONE
	_page_prev.pressed.connect(_on_page_prev_pressed)
	_page_bar.add_child(_page_prev)
	_page_label = Label.new()
	_page_label.add_theme_color_override("font_color", MUTED_COLOR)
	_page_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_page_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_bar.add_child(_page_label)
	_page_next = Button.new()
	_page_next.focus_mode = Control.FOCUS_NONE
	_page_next.pressed.connect(_on_page_next_pressed)
	_page_bar.add_child(_page_next)

	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0, PAGE_SIZE * 30 + 20)
	_list.allow_reselect = true
	_list.focus_mode = Control.FOCUS_NONE
	_list.item_selected.connect(_on_item_selected)
	_list.item_clicked.connect(_on_item_clicked)
	left.add_child(_list)

	_more_label = Label.new()
	_more_label.add_theme_color_override("font_color", MUTED_COLOR)
	left.add_child(_more_label)

	_help_label = Label.new()
	_help_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_help_label.add_theme_color_override("font_color", MUTED_COLOR)
	left.add_child(_help_label)

	# Detail pane.
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	body.add_child(right)

	_detail_box = VBoxContainer.new()
	_detail_box.add_theme_constant_override("separation", 6)
	_detail_box.mouse_filter = Control.MOUSE_FILTER_STOP
	_detail_box.gui_input.connect(_on_detail_gui_input)
	right.add_child(_detail_box)
	_detail_title = _detail_label(_detail_box, 20)
	_detail_center = _detail_label(_detail_box)
	_detail_owner = _detail_label(_detail_box)
	_detail_tax = _detail_label(_detail_box)
	_detail_revision = _detail_label(_detail_box)
	_projection_label = _detail_label(_detail_box)
	_projection_label.add_theme_color_override("font_color", MUTED_COLOR)
	_detail_police = _detail_label(_detail_box)
	_detail_crime = _detail_label(_detail_box)
	_stale_row = HBoxContainer.new()
	_stale_row.add_theme_constant_override("separation", 8)
	_stale_label = Label.new()
	_stale_label.add_theme_color_override("font_color", Color(0.95, 0.55, 0.48))
	_stale_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stale_row.add_child(_stale_label)
	_stale_retry = Button.new()
	_stale_retry.focus_mode = Control.FOCUS_ALL
	_stale_retry.pressed.connect(_retry_stale)
	_stale_row.add_child(_stale_retry)
	_stale_row.visible = false
	_detail_box.add_child(_stale_row)
	_members_title = _detail_label(right)
	_members_title.add_theme_color_override("font_color", MUTED_COLOR)

	var members_scroll := ScrollContainer.new()
	members_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(members_scroll)
	_members_box = VBoxContainer.new()
	_members_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_members_box.add_theme_constant_override("separation", 2)
	members_scroll.add_child(_members_box)

	_detail_empty = Label.new()
	_detail_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_empty.add_theme_color_override("font_color", MUTED_COLOR)
	right.add_child(_detail_empty)

	root.add_child(HSeparator.new())
	_action_bar = HFlowContainer.new()
	_action_bar.add_theme_constant_override("h_separation", 6)
	_action_bar.add_theme_constant_override("v_separation", 4)
	root.add_child(_action_bar)
	for entry in ACTION_ORDER:
		var name := str(entry[0])
		var button := Button.new()
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_on_action_pressed.bind(name))
		button.gui_input.connect(_on_action_gui_input.bind(name))
		_action_bar.add_child(button)
		_action_buttons[name] = button

	# Read-only Copy / Export TSV pair. It joins the focus ring as its own
	# `export` group after the mutation actions and hides when no settlement
	# data is modeled.
	_export_bar = HBoxContainer.new()
	_export_bar.add_theme_constant_override("separation", 6)
	root.add_child(_export_bar)
	_copy_button = Button.new()
	_copy_button.focus_mode = Control.FOCUS_NONE
	_copy_button.pressed.connect(_on_export_action_pressed.bind("copy"))
	_copy_button.gui_input.connect(_on_export_action_gui_input.bind("copy"))
	_export_bar.add_child(_copy_button)
	_export_button = Button.new()
	_export_button.focus_mode = Control.FOCUS_NONE
	_export_button.pressed.connect(_on_export_action_pressed.bind("export"))
	_export_button.gui_input.connect(_on_export_action_gui_input.bind("export"))
	_export_bar.add_child(_export_button)

	# Footer help. One line, always visible, and always the modality in use:
	# gamepad glyphs from the active InputMap, or the keyboard keys. It never
	# lists a shortcut the screen does not dispatch.
	_footer_label = Label.new()
	_footer_label.name = "FooterHelp"
	_footer_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer_label.add_theme_font_size_override("font_size", 11)
	_footer_label.add_theme_color_override("font_color", MUTED_COLOR)
	root.add_child(_footer_label)

	_status_label = Label.new()
	_status_label.add_theme_color_override("font_color", MUTED_COLOR)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_status_label)

	# Full-rect ring drawn above the screen content. It follows the explicit
	# focus target, so mouse clicks, Tab, and render rebuilds agree.
	_focus_ring = Control.new()
	_focus_ring.set_anchors_preset(Control.PRESET_FULL_RECT)
	_focus_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_focus_ring.z_index = 100
	_focus_ring.draw.connect(_draw_focus_ring)
	add_child(_focus_ring)

	_build_rename_modal()
	_build_picker_modal()
	_build_confirm_modal()


func _build_rename_modal() -> void:
	_rename_overlay = Control.new()
	_rename_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rename_overlay.visible = false
	_rename_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_rename_overlay)

	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0.02, 0.03, 0.05, 0.72)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	_rename_overlay.add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rename_overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(440, 0)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	_rename_title = Label.new()
	_rename_title.add_theme_font_size_override("font_size", 18)
	_rename_title.add_theme_color_override("font_color", TEXT_COLOR)
	box.add_child(_rename_title)

	_rename_edit = LineEdit.new()
	_rename_edit.max_length = NAME_MAX_CHARS
	_rename_edit.select_all_on_focus = true
	_rename_edit.text_changed.connect(_on_rename_text_changed)
	_rename_edit.text_submitted.connect(func(_text: String) -> void: _save_rename())
	box.add_child(_rename_edit)

	_rename_count = Label.new()
	_rename_count.add_theme_color_override("font_color", MUTED_COLOR)
	box.add_child(_rename_count)

	# Modal help. The screen footer sits under the overlay, so the modal repeats
	# the active modality line: commit/cancel and the virtual-keyboard intent.
	_rename_hint = Label.new()
	_rename_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rename_hint.add_theme_font_size_override("font_size", 11)
	_rename_hint.add_theme_color_override("font_color", MUTED_COLOR)
	box.add_child(_rename_hint)

	_rename_error = Label.new()
	_rename_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rename_error.add_theme_color_override("font_color", Color(0.95, 0.55, 0.48))
	box.add_child(_rename_error)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_rename_cancel = Button.new()
	_rename_cancel.focus_mode = Control.FOCUS_NONE
	_rename_cancel.text = _i18n.t("base.ui.settlement_screen.rename.cancel")
	_rename_cancel.pressed.connect(_close_rename)
	row.add_child(_rename_cancel)
	_rename_save = Button.new()
	_rename_save.focus_mode = Control.FOCUS_NONE
	_rename_save.text = _i18n.t("base.ui.settlement_screen.rename.save")
	_rename_save.pressed.connect(_save_rename)
	row.add_child(_rename_save)


func _build_picker_modal() -> void:
	_picker_overlay = Control.new()
	_picker_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picker_overlay.visible = false
	_picker_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_picker_overlay)

	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0.02, 0.03, 0.05, 0.72)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	_picker_overlay.add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picker_overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	_picker_container = box

	_picker_title = Label.new()
	_picker_title.add_theme_font_size_override("font_size", 18)
	_picker_title.add_theme_color_override("font_color", TEXT_COLOR)
	box.add_child(_picker_title)

	_picker_page_label = Label.new()
	_picker_page_label.add_theme_color_override("font_color", MUTED_COLOR)
	box.add_child(_picker_page_label)

	_picker_list = ItemList.new()
	_picker_list.custom_minimum_size = Vector2(0, PAGE_SIZE * 30 + 10)
	_picker_list.focus_mode = Control.FOCUS_NONE
	_picker_list.item_selected.connect(_on_picker_item_selected)
	_picker_list.item_clicked.connect(_on_picker_item_clicked)
	box.add_child(_picker_list)

	_picker_empty = Label.new()
	_picker_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_picker_empty.add_theme_color_override("font_color", MUTED_COLOR)
	box.add_child(_picker_empty)

	_picker_hint = Label.new()
	_picker_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_picker_hint.add_theme_font_size_override("font_size", 11)
	_picker_hint.add_theme_color_override("font_color", MUTED_COLOR)
	box.add_child(_picker_hint)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_picker_cancel = Button.new()
	_picker_cancel.focus_mode = Control.FOCUS_NONE
	_picker_cancel.text = _i18n.t("base.ui.settlement_screen.roster.cancel")
	_picker_cancel.pressed.connect(_close_picker)
	row.add_child(_picker_cancel)


## Destructive confirmation modal. Names the settlement, the current owner, and
## the target/consequence; Cancel is the default focus and the accept button
## repeats the action verb. Mouse, keyboard, and gamepad all route through the
## same `_confirm_focus` state.
func _build_confirm_modal() -> void:
	_confirm_overlay = Control.new()
	_confirm_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_confirm_overlay.visible = false
	_confirm_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_confirm_overlay)

	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0.02, 0.03, 0.05, 0.72)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	_confirm_overlay.add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_confirm_overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	_confirm_title = Label.new()
	_confirm_title.add_theme_font_size_override("font_size", 18)
	_confirm_title.add_theme_color_override("font_color", TEXT_COLOR)
	box.add_child(_confirm_title)

	_confirm_body = Label.new()
	_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_body.add_theme_color_override("font_color", TEXT_COLOR)
	box.add_child(_confirm_body)

	_confirm_consequence = Label.new()
	_confirm_consequence.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_consequence.add_theme_color_override("font_color", Color(0.95, 0.72, 0.48))
	box.add_child(_confirm_consequence)

	_confirm_hint = Label.new()
	_confirm_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_hint.add_theme_font_size_override("font_size", 11)
	_confirm_hint.add_theme_color_override("font_color", MUTED_COLOR)
	box.add_child(_confirm_hint)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_confirm_cancel = Button.new()
	_confirm_cancel.focus_mode = Control.FOCUS_NONE
	_confirm_cancel.text = _i18n.t("base.ui.settlement_screen.confirm.cancel")
	_confirm_cancel.pressed.connect(_close_confirm)
	row.add_child(_confirm_cancel)
	_confirm_accept = Button.new()
	_confirm_accept.focus_mode = Control.FOCUS_NONE
	_confirm_accept.text = _i18n.t("base.ui.settlement_screen.confirm.accept.release")
	_confirm_accept.pressed.connect(_activate_confirm)
	row.add_child(_confirm_accept)


func _detail_label(parent: Node, font_size: int = 16) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", TEXT_COLOR)
	if font_size != 16:
		label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label


# --- Session / bridge reads ------------------------------------------------

func _start_local_session() -> void:
	if _shared and _shared_core != null:
		_core = _shared_core
	else:
		_core = TownsmithCore.new()
	_refresh_player_names()
	_load_page(0)


func _start_connected_session() -> void:
	_net = SettlementScreenNet.new()
	var opened: Dictionary = _net.open(_host, _port, _player_name)
	if not bool(opened.get("ok", false)):
		_show_unavailable(str(opened.get("error_code", "connect_failed")))
		_render_authority()
		return
	_refresh_player_names()
	_load_page(0)
	if _error_code.is_empty():
		_status_error = false
		_status_text = _i18n.t(
			"base.ui.settlement_screen.connected_status",
			{
				"host": _host,
				"port": str(_port),
				"name": _player_name,
			}
		)
		_render_detail()


func _run_empty() -> void:
	_core = TownsmithCore.new()
	_refresh_player_names()
	_load_page(0)
	if _status_label.text != _i18n.t("base.ui.settlement_screen.empty"):
		print("SETTLEMENT_SCREEN status=failed reason=empty-state")
		get_tree().quit(1)
		return
	print("SETTLEMENT_SCREEN status=empty settlements=0")
	get_tree().quit(0)


func _run_unavailable() -> void:
	_core = null
	_show_unavailable("no_core")
	if not _status_label.text.contains("no_core") or _status_label.text.contains("!base.ui."):
		print("SETTLEMENT_SCREEN status=failed reason=unavailable-state")
		get_tree().quit(1)
		return
	print("SETTLEMENT_SCREEN status=unavailable code=no_core")
	get_tree().quit(0)


func _refresh_player_names() -> void:
	_player_names = {}
	if _connected_mode:
		_refresh_connected_player_names()
		return
	if _core == null:
		return
	var result: Dictionary = _core.players_list()
	if not bool(result.get("ok", false)):
		return
	var players = result.get("players", [])
	if not (players is Array):
		return
	for record in players:
		if not (record is Dictionary):
			continue
		var id := int(record.get("id", 0))
		var name := str(record.get("name", ""))
		if id > 0 and not name.is_empty():
			_player_names[id] = name


## Connected name cache: page `player_list` from cursor 0 until `has_more`
## clears. The registry is capped at 256 players, so 64 pages of 8 is bounded.
func _refresh_connected_player_names() -> void:
	if _net == null:
		return
	var after := 0
	for _page in range(64):
		var response: Dictionary = _net.request({
			"type": "player_list",
			"after_id": after,
			"limit": PAGE_SIZE,
		})
		if not bool(response.get("ok", false)):
			return
		var message: Dictionary = response.get("message", {})
		if str(message.get("type", "")) != "player_list":
			return
		var players = message.get("players", [])
		if not (players is Array):
			return
		for record in players:
			if not (record is Dictionary):
				continue
			var id := int(record.get("id", 0))
			var name := str(record.get("name", ""))
			if id > 0 and not name.is_empty():
				_player_names[id] = name
		if not bool(message.get("has_more", false)):
			return
		var next_after := int(message.get("next_after", 0))
		if next_after <= after:
			return
		after = next_after


func _load_page(index: int) -> void:
	if _connected_mode:
		_load_connected_page(index)
		return
	if _core == null:
		_show_unavailable("no_core")
		return
	if index < 0 or index >= _cursor_stack.size():
		return
	var after := int(_cursor_stack[index])
	var response: Dictionary = _core.settlements_page(after, PAGE_SIZE)
	if not bool(response.get("ok", false)):
		_show_unavailable(str(response.get("error_code", "error")))
		return
	var rows = response.get("settlements", [])
	_rows = rows if rows is Array else []
	_matched = int(response.get("matched", 0))
	_has_more = bool(response.get("has_more", false))
	_next_after = int(response.get("next_after", 0))
	_checksum = str(response.get("checksum", ""))
	_refresh_crime_state()
	_apply_page(index)


## Connected read: `settlement_list {after_id, limit}` with the same cursor
## semantics as the local bridge page. A failed read leaves the cache intact
## and shows the localized unavailable state.
func _load_connected_page(index: int) -> void:
	if _net == null:
		_show_unavailable("no_core")
		_render_authority()
		return
	if index < 0 or index >= _cursor_stack.size():
		return
	var after := int(_cursor_stack[index])
	var response: Dictionary = _net.request({
		"type": "settlement_list",
		"after_id": after,
		"limit": PAGE_SIZE,
	})
	if not bool(response.get("ok", false)):
		_show_unavailable(str(response.get("error_code", "error")))
		_render_authority()
		return
	var message: Dictionary = response.get("message", {})
	if str(message.get("type", "")) != "settlement_list":
		_show_unavailable("protocol.malformed")
		_render_authority()
		return
	var rows = message.get("settlements", [])
	if not (rows is Array):
		_show_unavailable("protocol.malformed")
		_render_authority()
		return
	_rows = rows
	_matched = int(message.get("matched", 0))
	_has_more = bool(message.get("has_more", false))
	_next_after = int(message.get("next_after", 0))
	_checksum = str(message.get("checksum", ""))
	_crime_state = {"ok": false, "error_code": "connected_unavailable"}
	_crime_rows = {}
	_apply_page(index)


## Shared page application: cursor stack, selection by id, and render.
func _apply_page(index: int) -> void:
	_page_index = index
	_error_code = ""
	_status_error = false
	# Keep one forward cursor per page. A refresh that returns a different
	# `next_after` discards the stale deeper pages.
	if _has_more:
		if index + 1 < _cursor_stack.size():
			if _cursor_stack[index + 1] != _next_after:
				_cursor_stack.resize(index + 1)
				_cursor_stack.append(_next_after)
		else:
			_cursor_stack.append(_next_after)
	elif index + 1 < _cursor_stack.size():
		_cursor_stack.resize(index + 1)

	var keep_id := _selected_id
	_selected_index = 0
	var found := _index_of(keep_id)
	if found >= 0:
		_selected_index = found
	if _rows.is_empty():
		_selected_id = 0
	else:
		_selected_id = int((_rows[_selected_index] as Dictionary).get("id", 0))
	if _selected_id != keep_id:
		_reset_pending()
	_render_all()


func _page_down() -> void:
	if _has_more:
		_load_page(_page_index + 1)


func _page_up() -> void:
	if _page_index > 0:
		_load_page(_page_index - 1)


func _page_count() -> int:
	if _matched <= 0:
		return 1
	return ceili(float(_matched) / float(PAGE_SIZE))


func _index_of(id: int) -> int:
	for index in _rows.size():
		if int((_rows[index] as Dictionary).get("id", 0)) == id:
			return index
	return -1


func _select_index(index: int) -> void:
	if _rows.is_empty() or index < 0 or index >= _rows.size():
		return
	var next_id := int((_rows[index] as Dictionary).get("id", 0))
	if next_id != _selected_id:
		_reset_pending()
		_selected_member = 0
	_selected_index = index
	_selected_id = next_id
	if not _syncing_list:
		_syncing_list = true
		_list.select(index)
		_syncing_list = false
	_render_detail()
	_sync_focus_ring()


## A pending remove/release confirmation belongs to exactly the row and player
## that armed it. Changing selection or closing the modal clears it.
func _reset_pending() -> void:
	_pending_remove_id = 0
	_pending_remove_player = 0
	_pending_release_id = 0
	if _confirm_open:
		_confirm_open = false
		if _confirm_overlay != null:
			_confirm_overlay.visible = false


func _select_page_number(number: int) -> void:
	if number < 1 or number > PAGE_SIZE:
		return
	_select_index(number - 1)


func _on_item_selected(index: int) -> void:
	if _syncing_list:
		return
	_clear_gamepad_modality()
	_focus_group = "rows"
	_select_index(index)
	_sync_focus_ring()


func _on_item_clicked(index: int, _at_position: Vector2, _mouse_button_index: int) -> void:
	_clear_gamepad_modality()
	_focus_group = "rows"
	_select_index(index)
	_sync_focus_ring()


func _on_page_prev_pressed() -> void:
	if not _set_focus_group("paging"):
		return
	_focus_paging = 0
	_page_up()


func _on_page_next_pressed() -> void:
	if not _set_focus_group("paging"):
		return
	_focus_paging = 1
	_page_down()


func _on_header_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_clear_gamepad_modality()
			_set_focus_group("header")


func _on_detail_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_clear_gamepad_modality()
			_set_focus_group("detail")


func _on_action_gui_input(event: InputEvent, action: String) -> void:
	if event is InputEventMouseButton and event.pressed:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_clear_gamepad_modality()
			_focus_action_control(action)


# --- Focus model -----------------------------------------------------------

## Engine key path. The smoke calls `_handle_key` directly so the exact same
## branch runs without a display or an Input singleton.
func _input(event: InputEvent) -> void:
	if _handle_key(event):
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if _shared and not is_visible_in_tree():
		return
	if _focus_ring != null:
		_focus_ring.queue_redraw()


func _handle_key(event: InputEvent) -> bool:
	if _shared and not is_visible_in_tree():
		return false
	if not (event is InputEventKey):
		return false
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return false
	_clear_gamepad_modality()
	if _picker_open:
		return _handle_picker_key(key)
	if _confirm_open:
		return _handle_confirm_key(key)
	if _rename_open:
		return _handle_modal_key(key)
	if _line_edit_has_focus():
		return false
	return _handle_screen_key(key)


func _line_edit_has_focus() -> bool:
	var owner := get_viewport().gui_get_focus_owner()
	return owner is LineEdit and owner.is_visible_in_tree()


func _handle_modal_key(key: InputEventKey) -> bool:
	match key.keycode:
		KEY_ESCAPE:
			_close_rename()
			return true
		KEY_TAB:
			_cycle_modal_focus(-1 if key.shift_pressed else 1)
			return true
	if _modal_focus == MODAL_EDIT and _line_edit_has_focus():
		# The field owns text, caret navigation (Home/End/arrows), and Enter;
		# text_submitted saves.
		return false
	match key.keycode:
		KEY_HOME:
			_set_modal_focus(MODAL_EDIT)
			return true
		KEY_END:
			_set_modal_focus(MODAL_SAVE)
			return true
	if _modal_focus == MODAL_EDIT:
		# The field owns text, Space, and Enter; text_submitted saves.
		return false
	match key.keycode:
		KEY_UP, KEY_LEFT:
			_cycle_modal_focus(-1)
		KEY_DOWN, KEY_RIGHT:
			_cycle_modal_focus(1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_modal_focus()
		_:
			return false
	return true


func _handle_screen_key(key: InputEventKey) -> bool:
	# In embedded mode Esc closes the overlay before the local detail-clearing
	# behavior; the host owns the show/hide lifecycle.
	if _shared and key.keycode == KEY_ESCAPE:
		close_requested.emit()
		return true
	match key.keycode:
		KEY_TAB:
			_cycle_focus(-1 if key.shift_pressed else 1)
		KEY_ESCAPE:
			_handle_escape()
		KEY_UP, KEY_LEFT:
			return _move_focus(-1)
		KEY_DOWN, KEY_RIGHT:
			return _move_focus(1)
		KEY_HOME:
			return _focus_edge(true)
		KEY_END:
			return _focus_edge(false)
		KEY_PAGEUP:
			if _focus_group == "paging" or _focus_group == "rows":
				_page_up()
		KEY_PAGEDOWN:
			if _focus_group == "paging" or _focus_group == "rows":
				_page_down()
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_focus()
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8:
			_select_page_number(key.keycode - KEY_0)
			_set_focus_group("rows")
		KEY_BRACKETLEFT:
			if _set_focus_group("members"):
				_cycle_selected_member(-1)
		KEY_BRACKETRIGHT:
			if _set_focus_group("members"):
				_cycle_selected_member(1)
		KEY_A:
			# Keyboard accept for the read-only Copy / Export pair only; the
			# mutation actions keep their letter shortcuts.
			if _focus_group == "export":
				_activate_focus()
		KEY_C:
			_on_action_pressed("claim")
		KEY_N:
			_on_action_pressed("rename")
		KEY_T:
			_on_action_pressed("tax")
		KEY_Y:
			_on_action_pressed("transfer")
		KEY_I:
			_on_action_pressed("invite")
		KEY_M:
			_on_action_pressed("cycle_role")
		KEY_DELETE:
			_on_action_pressed("remove_member")
		KEY_X:
			_on_action_pressed("release")
		_:
			return false
	return true


## Process one live joypad event. Keys are handled by `_input`; this only
## handles pad buttons and the left stick, and consumes what it dispatches.
func _unhandled_input(event: InputEvent) -> void:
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


## Apply one named gamepad action and return the resulting snapshot. Unknown
## actions are ignored and do not change the last action.
func gamepad_action(action: String) -> Dictionary:
	_dispatch_gamepad(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"group": _focus_group,
		"selected": _selected_id,
		"focus_paging": _focus_paging,
		"focus_action": _focus_action,
		"modal": _rename_open,
		"modal_focus": _modal_focus,
		"vk_requested": _virtual_keyboard_requested,
		"vk_requests": _virtual_keyboard_requests,
		"vk_clears": _virtual_keyboard_clears,
	}


func _dispatch_gamepad(action: String) -> bool:
	if _shared and not is_visible_in_tree():
		return false
	if not GAMEPAD_ACTIONS.has(action):
		return false
	var switched := not _gamepad_active
	_gamepad_active = true
	_last_action = action
	if switched:
		_render_footer()
	if _picker_open:
		return _dispatch_picker_gamepad(action)
	if _confirm_open:
		return _dispatch_confirm_gamepad(action)
	if _rename_open:
		return _dispatch_modal_gamepad(action)
	match action:
		"ui_up":
			return _gamepad_vertical(-1)
		"ui_down":
			return _gamepad_vertical(1)
		"ui_left":
			return _gamepad_horizontal(-1)
		"ui_right":
			return _gamepad_horizontal(1)
		"ui_accept":
			return _activate_focus()
		"ui_cancel":
			if _shared:
				close_requested.emit()
				return true
			return _handle_escape()
	return false


func _dispatch_modal_gamepad(action: String) -> bool:
	match action:
		"ui_up", "ui_left":
			_cycle_modal_focus(-1)
		"ui_down", "ui_right":
			_cycle_modal_focus(1)
		"ui_accept":
			_activate_modal_focus()
		"ui_cancel":
			_close_rename()
		_:
			return false
	return true


## Move within the focused group first; only at an edge move to the adjacent
## group. This keeps row selection stable when crossing groups.
func _gamepad_vertical(direction: int) -> bool:
	var before := _gamepad_focus_key()
	_move_focus(direction)
	if _gamepad_focus_key() != before:
		return true
	return _gamepad_adjacent_group(direction)


func _gamepad_horizontal(direction: int) -> bool:
	match _focus_group:
		"paging":
			_focus_paging = 0 if direction < 0 else 1
			_sync_focus_ring()
			return true
		"rows", "members":
			return _gamepad_vertical(direction)
		"actions":
			_focus_action = clampi(
				_focus_action + direction, 0, FOCUS_ACTION_ORDER.size() - 1
			)
			_sync_focus_ring()
			return true
		"export":
			_focus_export = clampi(
				_focus_export + direction, 0, EXPORT_ACTION_ORDER.size() - 1
			)
			_sync_focus_ring()
			return true
	return false


func _gamepad_focus_key() -> String:
	match _focus_group:
		"paging":
			return "paging:%d" % _focus_paging
		"rows":
			return "rows:%d" % _selected_index
		"members":
			return "members:%d" % _focus_member_index
		"actions":
			return "actions:%d" % _focus_action
		"export":
			return "export:%d" % _focus_export
	return _focus_group


func _gamepad_adjacent_group(direction: int) -> bool:
	var start := FOCUS_GROUPS.find(_focus_group)
	if start < 0:
		start = 0
	for step in range(1, FOCUS_GROUPS.size() + 1):
		var index := posmod(start + direction * step, FOCUS_GROUPS.size())
		var group := str(FOCUS_GROUPS[index])
		if _focus_group_available(group):
			return _set_focus_group(group)
	return false


func _clear_gamepad_modality() -> void:
	if not _gamepad_active:
		return
	_gamepad_active = false
	_render_footer()


## Footer text of the current modality. The gamepad line is built from the
## active InputMap bindings; `ui_accept`/`ui_cancel` stay in the text so the
## headless smoke can pin the accept/back hints without a device.
func gamepad_footer() -> String:
	if _footer_label != null:
		return _footer_label.text
	return _footer_text()


func _render_footer() -> void:
	var text := _footer_text()
	if _footer_label != null:
		_footer_label.text = text
		_footer_label.visible = true
	if _rename_hint != null:
		_rename_hint.text = text if _rename_open else ""
	if _confirm_hint != null:
		_confirm_hint.text = _confirm_hint_text() if _confirm_open else ""
	if _picker_hint != null and _picker_open:
		_picker_hint.text = _picker_hint_text()


func _footer_text() -> String:
	if _picker_open:
		return _picker_hint_text()
	if _confirm_open:
		if _gamepad_active:
			return _i18n.t(
				"base.ui.settlement_screen.footer.confirm",
				{"bindings": _bindings_text(["ui_accept", "ui_cancel"])}
			)
		return _i18n.t("base.ui.settlement_screen.footer.confirm_keyboard")
	if _rename_open:
		if _gamepad_active:
			return _i18n.t(
				"base.ui.settlement_screen.footer.rename",
				{
					"bindings": _bindings_text(["ui_accept", "ui_cancel"]),
					"save": _i18n.t("base.ui.settlement_screen.rename.save"),
				}
			)
		return _i18n.t("base.ui.settlement_screen.footer.rename_keyboard")
	if _gamepad_active:
		return _i18n.t(
			"base.ui.settlement_screen.footer.gamepad",
			{"bindings": _bindings_text(GAMEPAD_ACTIONS)}
		)
	return _i18n.t("base.ui.settlement_screen.footer.keyboard")


func _bindings_text(actions: Array) -> String:
	var parts: Array[String] = []
	for action in actions:
		parts.append("%s=%s" % [str(action), _action_glyph(str(action))])
	return "  ".join(parts)


## Every joypad control bound to the action, de-duplicated in InputMap order.
## An unbound action falls back to `action (local glyph)`, so the footer never
## claims a control the pad cannot press.
func _action_glyph(action: String) -> String:
	var glyphs: Array[String] = []
	for event in InputMap.action_get_events(action):
		var glyph := ""
		if event is InputEventJoypadButton:
			var button := (event as InputEventJoypadButton).button_index
			glyph = str(JOY_BUTTON_GLYPHS.get(button, "Button %d" % int(button)))
		elif event is InputEventJoypadMotion:
			var axis := (event as InputEventJoypadMotion).axis
			if JOY_AXIS_GLYPHS.has(axis):
				glyph = str(JOY_AXIS_GLYPHS[axis])
		if not glyph.is_empty() and not glyphs.has(glyph):
			glyphs.append(glyph)
	if glyphs.is_empty():
		return "%s (%s)" % [
			action, str(JOY_ACTION_FALLBACK_GLYPHS.get(action, action))
		]
	return "/".join(glyphs)


func _virtual_keyboard_supported() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	return DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD)


## Request or clear the platform keyboard for the rename field. Intent is
## counted on every platform so the headless smoke stays deterministic; the
## display-server call is made only when the feature exists.
func _sync_virtual_keyboard(show_keyboard: bool) -> void:
	if show_keyboard:
		if _virtual_keyboard_requested:
			return
		_virtual_keyboard_requested = true
		_virtual_keyboard_requests += 1
		if _virtual_keyboard_supported():
			DisplayServer.virtual_keyboard_show(_rename_edit.text)
		return
	if not _virtual_keyboard_requested:
		return
	_virtual_keyboard_requested = false
	_virtual_keyboard_clears += 1
	if _virtual_keyboard_supported():
		DisplayServer.virtual_keyboard_hide()


## Esc returns to the list first; a second press clears the row selection.
func _handle_escape() -> bool:
	if _focus_group != "rows":
		if _set_focus_group("rows"):
			return true
	if _selected_id > 0:
		_clear_row_selection()
	return true


func _clear_row_selection() -> void:
	_selected_id = 0
	_selected_index = -1
	_selected_member = 0
	_reset_pending()
	_status_text = ""
	_status_error = false
	_syncing_list = true
	_list.deselect_all()
	_syncing_list = false
	_render_detail()
	_sync_focus_ring()


func _move_focus(direction: int) -> bool:
	match _focus_group:
		"paging":
			_focus_paging = clampi(_focus_paging + direction, 0, 1)
		"rows":
			_move_row_focus(direction)
		"detail":
			if direction > 0 and _focus_group_available("stale"):
				return _set_focus_group("stale")
		"stale":
			return _move_stale_focus(direction)
		"members":
			if direction < 0 and _focus_group_available("stale"):
				return _set_focus_group("stale")
			_move_member_focus(direction)
		"tax":
			if direction < 0 and _focus_group_available("stale"):
				return _set_focus_group("stale")
		"actions":
			_focus_action = clampi(_focus_action + direction, 0, FOCUS_ACTION_ORDER.size() - 1)
		"export":
			_focus_export = clampi(_focus_export + direction, 0, EXPORT_ACTION_ORDER.size() - 1)
		_:
			return true
	_sync_focus_ring()
	return true


## The stale Retry stop is a single control. Arrow keys leave it for the
## neighbouring group in the same order as gamepad adjacency.
func _move_stale_focus(direction: int) -> bool:
	return _gamepad_adjacent_group(direction)


func _focus_edge(first: bool) -> bool:
	match _focus_group:
		"paging":
			_focus_paging = 0 if first else 1
		"rows":
			_select_index(0 if first else _rows.size() - 1)
		"stale":
			pass
		"members":
			_focus_member_edge(first)
		"actions":
			_focus_action = 0 if first else FOCUS_ACTION_ORDER.size() - 1
		"export":
			_focus_export = 0 if first else EXPORT_ACTION_ORDER.size() - 1
		_:
			return true
	_sync_focus_ring()
	return true


func _move_row_focus(direction: int) -> void:
	if _rows.is_empty():
		return
	if _selected_index < 0 or _selected_index >= _rows.size():
		_select_index(0 if direction > 0 else _rows.size() - 1)
		return
	_select_index(clampi(_selected_index + direction, 0, _rows.size() - 1))


func _move_member_focus(direction: int) -> void:
	var members := _assignable_members(_current_record())
	if members.is_empty():
		_focus_group = "tax"
		return
	var index := _member_index_of(_selected_member, members)
	_focus_selected_member(members, clampi(index + direction, 0, members.size() - 1))


func _focus_member_edge(first: bool) -> void:
	var members := _assignable_members(_current_record())
	if members.is_empty():
		return
	_focus_selected_member(members, 0 if first else members.size() - 1)


func _focus_selected_member(members: Array, index: int) -> void:
	_selected_member = int((members[index] as Dictionary).get("player", 0))
	_focus_member_index = index
	_reset_pending()
	_render_detail()
	_sync_focus_ring()


func _member_index_of(player: int, members: Array) -> int:
	for index in members.size():
		if int((members[index] as Dictionary).get("player", 0)) == player:
			return index
	return 0


func _activate_focus() -> bool:
	match _focus_group:
		"paging":
			_activate_paging()
		"rows":
			if _selected_id > 0:
				_set_focus_group("detail")
		"detail":
			if not _set_focus_group("members"):
				_set_focus_group("tax")
		"stale":
			_retry_stale()
		"members":
			_set_focus_group("tax")
		"tax":
			_on_action_pressed("tax")
		"actions":
			_on_action_pressed(_focused_action_name())
		"export":
			_on_export_action_pressed(str(EXPORT_ACTION_ORDER[_focus_export]))
	return true


func _activate_paging() -> void:
	if _focus_paging == 0:
		if _page_index > 0:
			_page_up()
	elif _has_more:
		_page_down()


func _focused_action_name() -> String:
	if FOCUS_ACTION_ORDER.is_empty():
		return ""
	var index := clampi(_focus_action, 0, FOCUS_ACTION_ORDER.size() - 1)
	return str(FOCUS_ACTION_ORDER[index])


func _set_focus_group(group: String) -> bool:
	if not FOCUS_GROUPS.has(group) or not _focus_group_available(group):
		return false
	_focus_group = group
	match group:
		"paging":
			_focus_paging = clampi(_focus_paging, 0, 1)
		"rows":
			if _selected_id <= 0 and not _rows.is_empty():
				_select_index(0)
		"members":
			var members := _assignable_members(_current_record())
			_focus_member_index = _member_index_of(_selected_member, members)
		"actions":
			_focus_action = clampi(_focus_action, 0, FOCUS_ACTION_ORDER.size() - 1)
		"export":
			_focus_export = clampi(_focus_export, 0, EXPORT_ACTION_ORDER.size() - 1)
	_sync_focus_ring()
	return true


func _focus_group_available(group: String) -> bool:
	match group:
		"rows":
			return not _rows.is_empty()
		"detail":
			return _selected_id > 0
		"stale":
			return _is_stale()
		"members":
			return not _assignable_members(_current_record()).is_empty()
		"export":
			return _export_available()
	return true


func _cycle_focus(direction: int) -> void:
	var start := FOCUS_GROUPS.find(_focus_group)
	if start < 0:
		start = 0
	for step in range(1, FOCUS_GROUPS.size() + 1):
		var index := posmod(start + direction * step, FOCUS_GROUPS.size())
		var group := str(FOCUS_GROUPS[index])
		if _focus_group_available(group):
			_set_focus_group(group)
			return


func _focus_action_control(action: String) -> void:
	if action == "tax":
		_set_focus_group("tax")
		return
	var index := FOCUS_ACTION_ORDER.find(action)
	if index < 0 or not _set_focus_group("actions"):
		return
	_focus_action = index
	_sync_focus_ring()


func _cycle_modal_focus(direction: int) -> void:
	var index := MODAL_FOCUS_ORDER.find(_modal_focus)
	if index < 0:
		index = 0
	_set_modal_focus(int(MODAL_FOCUS_ORDER[posmod(index + direction, MODAL_FOCUS_ORDER.size())]))


func _set_modal_focus(value: int) -> void:
	_modal_focus = clampi(value, MODAL_EDIT, MODAL_SAVE)
	if _modal_focus == MODAL_EDIT:
		_rename_edit.grab_focus()
	else:
		_rename_edit.release_focus()
	_sync_focus_ring()


func _activate_modal_focus() -> void:
	match _modal_focus:
		MODAL_CANCEL:
			_close_rename()
		MODAL_SAVE:
			_save_rename()
		_:
			_rename_edit.grab_focus()


func _restore_modal_opener() -> void:
	_restore_focus_to(_modal_opener_group, _modal_opener_action)


func _restore_focus_to(group: String, action: String) -> void:
	if group == "actions":
		_focus_action_control(action)
	elif group == "tax":
		_set_focus_group("tax")
	elif not _set_focus_group(group):
		if not _set_focus_group("rows"):
			_set_focus_group("header")


# --- Connected roster picker ----------------------------------------------

## The picker is a connected-only overlay. Local invite/transfer keep their
## existing next-registered-player behavior and never open it.
func _open_picker(action: String) -> void:
	if not _connected_mode or _net == null:
		return
	if action != "invite" and action != "transfer":
		return
	var record := _fresh_selected_record()
	if record.is_empty():
		_finish_action(action, _error("settlement.unknown"), 0)
		return
	if not bool(record.get("owned", false)):
		_finish_action(action, _error("settlement.unowned"), _revision(record))
		return
	_picker_opener_group = _focus_group
	_picker_opener_action = action
	_picker_action = action
	_picker_target_id = _record_id(record)
	_picker_target_name = _display_name(record)
	_picker_self_id = _self_player_id()
	var owner = record.get("owner_id")
	_picker_owner_id = int(owner) if owner != null else 0
	_picker_open = true
	_picker_focus_cancel = true
	_picker_selected = 0
	_build_picker_rows()
	_picker_overlay.visible = true
	_render_picker()
	_render_footer()
	_sync_focus_ring()


## Close and restore the opener. `cancelled` keeps the existing cancel status;
## selecting a row clears the status before the mutation result replaces it.
func _close_picker(cancelled := true) -> void:
	if not _picker_open:
		return
	_picker_open = false
	_picker_overlay.visible = false
	_picker_rows = []
	_picker_selected = 0
	_picker_focus_cancel = true
	if cancelled:
		_status_error = false
		_status_text = _i18n.t("base.ui.settlement_screen.action.cancelled")
	_restore_focus_to(_picker_opener_group, _picker_opener_action)
	_render_footer()
	_render_detail()


## Rows are a filtered view of the cached `player_list` names. Self is always
## excluded; transfer also excludes the current owner.
func _build_picker_rows() -> void:
	_picker_rows = []
	for id in _registered_ids():
		if id <= 0:
			continue
		if _picker_self_id > 0 and id == _picker_self_id:
			continue
		if _picker_action == "transfer" and _picker_owner_id > 0 and id == _picker_owner_id:
			continue
		_picker_rows.append({"id": id, "name": str(_player_names.get(id, ""))})
	# Keep the selection on the previous id when it is still a candidate.
	var keep := _picker_selected
	if keep >= 0 and keep < _picker_rows.size():
		return
	_picker_selected = 0


func _handle_picker_key(key: InputEventKey) -> bool:
	match key.keycode:
		KEY_ESCAPE:
			_close_picker()
			return true
		KEY_UP:
			_picker_move(-1)
			return true
		KEY_DOWN:
			_picker_move(1)
			return true
		KEY_TAB:
			_picker_move(1)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_picker_activate()
			return true
	return false


func _dispatch_picker_gamepad(action: String) -> bool:
	match action:
		"ui_up":
			_picker_move(-1)
		"ui_down":
			_picker_move(1)
		"ui_accept":
			_picker_activate()
		"ui_cancel":
			_close_picker()
		"ui_left", "ui_right":
			return false
		_:
			return false
	return true


## Focus starts on Cancel. Up/Down moves between Cancel and the rows; the rows
## wrap back to Cancel at both ends so no direction is a dead stop.
func _picker_move(direction: int) -> void:
	if _picker_rows.is_empty():
		_picker_focus_cancel = true
		_sync_focus_ring()
		return
	if _picker_focus_cancel:
		_picker_focus_cancel = false
		_picker_selected = 0 if direction > 0 else _picker_rows.size() - 1
		_render_picker()
		return
	_picker_selected += direction
	if _picker_selected < 0:
		_picker_selected = 0
		_picker_focus_cancel = true
	elif _picker_selected >= _picker_rows.size():
		_picker_selected = _picker_rows.size() - 1
		_picker_focus_cancel = true
	_render_picker()


func _picker_select_index(index: int) -> void:
	if index < 0 or index >= _picker_rows.size():
		return
	_picker_selected = index
	_picker_focus_cancel = false
	_render_picker()


func _on_picker_item_selected(index: int) -> void:
	_picker_select_index(index)


func _on_picker_item_clicked(index: int, _at_position: Vector2, _button: int) -> void:
	_picker_select_index(index)
	_picker_activate()


func _picker_activate() -> void:
	if _picker_focus_cancel or _picker_rows.is_empty():
		_close_picker()
		return
	var row: Dictionary = _picker_rows[_picker_selected]
	var target := int(row.get("id", 0))
	var action := _picker_action
	_close_picker(false)
	if action == "transfer":
		var record := _fresh_record(_selected_id)
		if not record.is_empty():
			_open_confirm_for("transfer", record, target)
		return
	_send_picker_target(action, target)


## Re-read the selected settlement before sending, then use the existing
## connected invite/transfer command and result path.
func _send_picker_target(action: String, target: int) -> void:
	if action != "invite" and action != "transfer":
		return
	var record := _mutation_record(action)
	if record.is_empty():
		return
	var revision := _revision(record)
	if not bool(record.get("owned", false)):
		_finish_action(action, _error("settlement.unowned"), revision)
		return
	if target <= 0:
		_finish_action(action, _error("no_recipient" if action == "transfer" else "no_invitee"), revision)
		return
	var result: Dictionary
	if action == "invite":
		result = _net.settlement_invite(_record_id(record), target, "member", revision)
	else:
		result = _net.settlement_transfer(_record_id(record), target, revision)
	_finish_action(action, result, revision)


func _render_picker() -> void:
	if _picker_title == null:
		return
	var key := (
		"base.ui.settlement_screen.roster.title_transfer"
		if _picker_action == "transfer"
		else "base.ui.settlement_screen.roster.title_invite"
	)
	_picker_title.text = _i18n.t(
		key,
		{
			"name": _picker_target_name,
			"id": _i18n.format_int(_picker_target_id),
		}
	)
	_picker_list.clear()
	for row in _picker_rows:
		_picker_list.add_item(_picker_row_text(row as Dictionary))
	if not _picker_focus_cancel and _picker_selected < _picker_list.item_count:
		_picker_list.select(_picker_selected)
	else:
		_picker_list.deselect_all()
	_picker_page_label.text = _i18n.t(
		"base.ui.settlement_screen.roster.count",
		{
			"count": _i18n.format_int(_picker_rows.size()),
			"total": _i18n.format_int(_player_names.size()),
		}
	)
	_picker_empty.visible = _picker_rows.is_empty()
	_picker_empty.text = (
		_i18n.t("base.ui.settlement_screen.roster.empty")
		if _picker_rows.is_empty()
		else ""
	)
	_picker_cancel.text = _i18n.t("base.ui.settlement_screen.roster.cancel")
	_picker_hint.text = _picker_hint_text()
	_sync_focus_ring()
	_refresh_accessibility()


func _picker_row_text(row: Dictionary) -> String:
	var id := int(row.get("id", 0))
	var name := str(row.get("name", ""))
	if name.is_empty():
		name = _i18n.t("base.ui.settlement_screen.person_unknown", {"id": str(id)})
	return _i18n.t(
		"base.ui.settlement_screen.roster.row",
		{"name": name, "id": str(id)}
	)


func _picker_hint_text() -> String:
	if _gamepad_active:
		return _i18n.t(
			"base.ui.settlement_screen.roster.hint_gamepad",
			{"bindings": _bindings_text(["ui_up", "ui_down", "ui_accept", "ui_cancel"])}
		)
	return _i18n.t("base.ui.settlement_screen.roster.hint")


func picker_snapshot() -> Dictionary:
	return {
		"open": _picker_open,
		"action": _picker_action,
		"target": _picker_target_id,
		"self": _picker_self_id,
		"owner": _picker_owner_id,
		"rows": _picker_rows.size(),
		"selected": _picker_selected,
		"focus": "cancel" if _picker_focus_cancel else "row",
		"focus_group": _focus_group,
	}


# --- Destructive confirmation modal ---------------------------------------

## Open the modal for release, transfer, or remove-member. The record is the
## candidate already read by the caller; confirm re-reads it before sending.
## Returns false when the action is unavailable or the modal is already open.
func _open_confirm_for(action: String, record: Dictionary, target: int) -> bool:
	if _confirm_open or record.is_empty():
		return false
	if action != "release" and action != "transfer" and action != "remove_member":
		return false
	var id := _record_id(record)
	_confirm_action = action
	_confirm_settlement_id = id
	_confirm_settlement_name = str(record.get("name", ""))
	_confirm_settlement_display = _display_name(record)
	_confirm_owner_text = _owner_text(record)
	_confirm_target_id = target
	if action == "transfer":
		_confirm_target_text = _person_text(target) if target > 0 else ""
	elif action == "remove_member":
		_confirm_target_text = _person_text(target) if target > 0 else ""
	else:
		_confirm_target_text = ""
	_confirm_revision = _revision(record)
	_confirm_opener_group = _focus_group
	_confirm_opener_action = action
	# Mirror the target in the existing pending ids so a refresh/reset clears
	# both views together.
	_pending_release_id = id if action == "release" else 0
	_pending_remove_id = id if action == "remove_member" else 0
	_pending_remove_player = target if action == "remove_member" else 0
	_confirm_focus = CONFIRM_FOCUS_CANCEL
	_confirm_open = true
	_confirm_overlay.visible = true
	_render_confirm()
	_render_footer()
	_sync_focus_ring()
	_refresh_accessibility()
	return true


## Update the visible record after a stale-revision re-read, staying open for an
## explicit second confirm. Never sends while doing this.
func _refresh_confirm_record(record: Dictionary) -> void:
	_confirm_settlement_name = str(record.get("name", ""))
	_confirm_settlement_display = _display_name(record)
	_confirm_owner_text = _owner_text(record)
	_confirm_revision = _revision(record)
	_render_confirm()


## Close the modal and restore the opener. `cancelled` writes the localized
## cancel status; an accepted or re-opened flow leaves the result status alone.
func _close_confirm(cancelled := true) -> void:
	if not _confirm_open:
		return
	var opener_group := _confirm_opener_group
	var opener_action := _confirm_opener_action
	_confirm_open = false
	_confirm_overlay.visible = false
	_confirm_action = ""
	_confirm_settlement_id = 0
	_confirm_settlement_name = ""
	_confirm_settlement_display = ""
	_confirm_owner_text = ""
	_confirm_target_id = 0
	_confirm_target_text = ""
	_confirm_revision = 0
	_confirm_focus = CONFIRM_FOCUS_CANCEL
	_pending_remove_id = 0
	_pending_remove_player = 0
	_pending_release_id = 0
	if cancelled:
		_status_error = false
		_status_text = _i18n.t("base.ui.settlement_screen.action.cancelled")
	_restore_focus_to(opener_group, opener_action)
	_render_footer()
	_render_detail()
	_refresh_accessibility()


## Confirm: re-read the record once, refuse a stale revision without sending,
## otherwise send exactly one existing bridge/server command and close.
func _activate_confirm() -> void:
	if not _confirm_open:
		return
	var action := _confirm_action
	var settlement_id := _confirm_settlement_id
	var target := _confirm_target_id
	var record := _fresh_record(settlement_id)
	if record.is_empty():
		_close_confirm(false)
		_finish_action(action, _error("settlement.unknown"), 0)
		return
	var revision := _revision(record)
	if revision != _confirm_revision:
		_refresh_confirm_record(record)
		_status_error = false
		_status_text = _i18n.t(
			"base.ui.settlement_screen.confirm.reconfirm",
			{"revision": _i18n.format_int(revision)}
		)
		_render_detail()
		return
	if not bool(record.get("owned", false)):
		_close_confirm(false)
		_finish_action(action, _error("settlement.unowned"), revision)
		return
	var owner_id = record.get("owner_id")
	if action == "release":
		var release_result: Dictionary
		if _connected_mode:
			release_result = _net.settlement_release(settlement_id, revision)
		else:
			release_result = _core.settlement_release(settlement_id, revision)
		_close_confirm(false)
		_finish_action("release", release_result, revision)
		return
	if action == "transfer":
		var transfer_target := _validated_confirm_target(action, record, target)
		if transfer_target <= 0:
			_close_confirm(false)
			_finish_action("transfer", _error("no_recipient"), revision)
			return
		var transfer_result: Dictionary
		if _connected_mode:
			transfer_result = _net.settlement_transfer(settlement_id, transfer_target, revision)
		else:
			transfer_result = _core.settlement_transfer(settlement_id, transfer_target, revision)
		_close_confirm(false)
		_finish_action("transfer", transfer_result, revision)
		return
	if action == "remove_member":
		var member_target := _validated_confirm_target(action, record, target)
		if member_target <= 0:
			_close_confirm(false)
			_finish_action("remove_member", _error("no_member"), revision)
			return
		if owner_id != null and int(owner_id) == member_target:
			_close_confirm(false)
			_finish_action("remove_member", _error("settlement.owner_required"), revision)
			return
		var remove_result: Dictionary
		if _connected_mode:
			remove_result = _net.settlement_remove_member(settlement_id, member_target, revision)
		else:
			remove_result = _core.settlement_remove_member(settlement_id, member_target, revision)
		_close_confirm(false)
		_finish_action("remove_member", remove_result, revision)


## A confirm target must still be valid on the freshly read record: transfer
## excludes the owner, remove must name a current non-owner member.
func _validated_confirm_target(action: String, record: Dictionary, target: int) -> int:
	if target <= 0:
		return 0
	var owner = record.get("owner_id")
	if owner != null and int(owner) == target:
		return 0
	if action == "transfer":
		for id in _registered_ids():
			if id == target:
				return target
		return 0
	if action == "remove_member":
		var members = record.get("members", [])
		if members is Array:
			for member in members:
				if member is Dictionary and int((member as Dictionary).get("player", 0)) == target:
					return target
	return 0


func _render_confirm() -> void:
	if _confirm_title == null or _confirm_action.is_empty():
		return
	var id_text: String = _i18n.format_int(_confirm_settlement_id)
	_confirm_title.text = _i18n.t(
		"base.ui.settlement_screen.confirm.title.%s" % _confirm_action,
		{"id": id_text}
	)
	var body_parts: Array[String] = [
		_i18n.t(
			"base.ui.settlement_screen.confirm.settlement",
			{"name": _confirm_settlement_display, "id": id_text}
		),
		_i18n.t(
			"base.ui.settlement_screen.confirm.owner",
			{"owner": _confirm_owner_text}
		),
	]
	if not _confirm_target_text.is_empty():
		var target_key := (
			"base.ui.settlement_screen.confirm.target"
			if _confirm_action == "transfer"
			else "base.ui.settlement_screen.confirm.member"
		)
		body_parts.append(_i18n.t(target_key, {"target": _confirm_target_text}))
	_confirm_body.text = "\n".join(body_parts)
	_confirm_consequence.text = _i18n.t(
		"base.ui.settlement_screen.confirm.consequence.%s" % _confirm_action
	)
	_confirm_cancel.text = _i18n.t("base.ui.settlement_screen.confirm.cancel")
	_confirm_accept.text = _i18n.t(
		"base.ui.settlement_screen.confirm.accept.%s" % _confirm_action
	)
	_confirm_hint.text = _confirm_hint_text()
	_sync_focus_ring()


func _confirm_hint_text() -> String:
	if _gamepad_active:
		return _i18n.t(
			"base.ui.settlement_screen.confirm.hint_gamepad",
			{"bindings": _bindings_text(["ui_accept", "ui_cancel"])}
		)
	return _i18n.t("base.ui.settlement_screen.confirm.hint")


func _handle_confirm_key(key: InputEventKey) -> bool:
	match key.keycode:
		KEY_ESCAPE:
			_close_confirm()
			return true
		KEY_TAB:
			_set_confirm_focus(
				_next_confirm_focus(-1 if key.shift_pressed else 1)
			)
			return true
		KEY_DOWN, KEY_RIGHT:
			_set_confirm_focus(_next_confirm_focus(1))
			return true
		KEY_UP, KEY_LEFT:
			_set_confirm_focus(_next_confirm_focus(-1))
			return true
		KEY_HOME:
			_set_confirm_focus(CONFIRM_FOCUS_CANCEL)
			return true
		KEY_END:
			_set_confirm_focus(CONFIRM_FOCUS_ACCEPT)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_confirm_focus()
			return true
	return false


func _dispatch_confirm_gamepad(action: String) -> bool:
	match action:
		"ui_up", "ui_down", "ui_left", "ui_right":
			_set_confirm_focus(_next_confirm_focus(-1 if action == "ui_up" or action == "ui_left" else 1))
		"ui_accept":
			_activate_confirm_focus()
		"ui_cancel":
			_close_confirm()
		_:
			return false
	return true


func _next_confirm_focus(direction: int) -> int:
	return CONFIRM_FOCUS_ACCEPT if _confirm_focus == CONFIRM_FOCUS_CANCEL else CONFIRM_FOCUS_CANCEL


func _set_confirm_focus(value: int) -> void:
	_confirm_focus = clampi(value, CONFIRM_FOCUS_CANCEL, CONFIRM_FOCUS_ACCEPT)
	_sync_focus_ring()


func _activate_confirm_focus() -> void:
	if _confirm_focus == CONFIRM_FOCUS_CANCEL:
		_close_confirm()
	else:
		_activate_confirm()


func confirm_snapshot() -> Dictionary:
	return {
		"open": _confirm_open,
		"action": _confirm_action,
		"settlement": _confirm_settlement_id,
		"name": _confirm_settlement_display,
		"owner": _confirm_owner_text,
		"target": _confirm_target_id,
		"target_text": _confirm_target_text,
		"focus": "cancel" if _confirm_focus == CONFIRM_FOCUS_CANCEL else "accept",
		"body": _confirm_body.text if _confirm_body != null else "",
		"consequence": _confirm_consequence.text if _confirm_consequence != null else "",
		"accept": _confirm_accept.text if _confirm_accept != null else "",
	}


# --- Screen-reader semantics -----------------------------------------------

## One control's semantic entry. Names and descriptions resolve through
## `WorldI18n`; live modes are stable strings and the role is derived from the
## control's job on this screen.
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


## Deterministic snapshot for the headless smoke: every labelled control plus
## counts, current row text, and the live-region roles. Read-only.
func accessibility_snapshot() -> Dictionary:
	var entries := {
		"title": _a11y_entry(_title_label, "heading"),
		"header": _a11y_entry(_authority_label, "status"),
		"list": _a11y_entry(_list, "list"),
		"paging_prev": _a11y_entry(_page_prev, "button"),
		"paging_next": _a11y_entry(_page_next, "button"),
		"page": _a11y_entry(_page_label, "status"),
		"detail": _a11y_entry(_detail_box, "group"),
		"status": _a11y_entry(_status_label, "status"),
		"footer": _a11y_entry(_footer_label, "label"),
		"rename_title": _a11y_entry(_rename_title, "heading"),
		"rename_edit": _a11y_entry(_rename_edit, "text_field"),
		"rename_count": _a11y_entry(_rename_count, "status"),
		"rename_error": _a11y_entry(_rename_error, "status"),
		"rename_cancel": _a11y_entry(_rename_cancel, "button"),
		"rename_save": _a11y_entry(_rename_save, "button"),
		"rename_hint": _a11y_entry(_rename_hint, "label"),
		"picker_title": _a11y_entry(_picker_title, "heading"),
		"picker_list": _a11y_entry(_picker_list, "list"),
		"picker_page": _a11y_entry(_picker_page_label, "status"),
		"picker_empty": _a11y_entry(_picker_empty, "status"),
		"picker_hint": _a11y_entry(_picker_hint, "label"),
		"picker_cancel": _a11y_entry(_picker_cancel, "button"),
		"confirm_title": _a11y_entry(_confirm_title, "heading"),
		"confirm_body": _a11y_entry(_confirm_body, "group"),
		"confirm_consequence": _a11y_entry(_confirm_consequence, "status"),
		"confirm_hint": _a11y_entry(_confirm_hint, "label"),
		"confirm_cancel": _a11y_entry(_confirm_cancel, "button"),
		"confirm_accept": _a11y_entry(_confirm_accept, "button"),
		"export_copy": _a11y_entry(_copy_button, "button"),
		"export_tsv": _a11y_entry(_export_button, "button"),
	}
	var actions := {}
	for entry in ACTION_ORDER:
		var action := str(entry[0])
		actions[action] = _a11y_entry(_action_buttons.get(action) as Control, "button")
	var member_rows: Array = []
	for button in _member_buttons:
		member_rows.append(_a11y_entry(button, "row"))
	var rows: Array = []
	for index in _list.item_count:
		rows.append(_list.get_item_text(index))
	var total := entries.size() + actions.size() + member_rows.size()
	var unlabelled: Array[String] = []
	for key in entries.keys():
		if not _a11y_labelled(entries[key]):
			unlabelled.append(str(key))
	for key in actions.keys():
		if not _a11y_labelled(actions[key]):
			unlabelled.append("action.%s" % str(key))
	for index in member_rows.size():
		if not _a11y_labelled(member_rows[index]):
			unlabelled.append("member.%d" % index)
	return {
		"locale": _i18n.locale(),
		"entries": entries,
		"actions": actions,
		"member_rows": member_rows,
		"rows": rows,
		"row_count": rows.size(),
		"live": {
			"list": str(entries["list"]["live"]),
			"detail": str(entries["detail"]["live"]),
			"status": str(entries["status"]["live"]),
			"rename_error": str(entries["rename_error"]["live"]),
			"picker_list": str(entries["picker_list"]["live"]),
			"picker_empty": str(entries["picker_empty"]["live"]),
			"confirm_consequence": str(entries["confirm_consequence"]["live"]),
		},
		"counts": {
			"total": total,
			"labelled": total - unlabelled.size(),
			"unlabelled": unlabelled,
		},
		"has_modal": _rename_open,
		"has_picker": _picker_open,
		"has_confirm": _confirm_open,
	}


func _a11y_labelled(entry: Dictionary) -> bool:
	return not str(entry.get("name", "")).is_empty() and not str(
		entry.get("description", "")
	).is_empty()


## Whether every localized name/description resolved (no `!base.ui.*!` fallback
## leaked from `WorldI18n`). Shared by the EN and DE smoke assertions.
func _a11y_no_leak(a11y: Dictionary) -> bool:
	for key in (a11y["entries"] as Dictionary).keys():
		var entry: Dictionary = (a11y["entries"] as Dictionary)[key]
		for field in ["name", "description"]:
			if str(entry[field]).contains("!base.ui."):
				return false
	for key in (a11y["actions"] as Dictionary).keys():
		var entry: Dictionary = (a11y["actions"] as Dictionary)[key]
		for field in ["name", "description"]:
			if str(entry[field]).contains("!base.ui."):
				return false
	for entry in a11y["member_rows"]:
		for field in ["name", "description"]:
			if str((entry as Dictionary)[field]).contains("!base.ui."):
				return false
	return true


## Localized screen-reader names, descriptions, and live modes for every part
## of the screen, including the closed modal/picker controls so a label is
## always present before either opens.
func _refresh_accessibility() -> void:
	if _title_label == null:
		return
	_title_label.accessibility_name = _i18n.t("base.ui.settlement_screen.title")
	_title_label.accessibility_description = _i18n.t(
		"base.ui.settlement_screen.a11y.title_description"
	)
	var header_parts: Array[String] = []
	if _authority_label != null and not _authority_label.text.is_empty():
		header_parts.append(_authority_label.text)
	if _world_checksum_label != null and not _world_checksum_label.text.is_empty():
		header_parts.append(_world_checksum_label.text)
	if _authority_label != null:
		_authority_label.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.header"
		)
		_authority_label.accessibility_description = (
			" ".join(header_parts)
			if not header_parts.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.header_idle")
		)
	if _list != null:
		_list.accessibility_name = _i18n.t("base.ui.settlement_screen.a11y.list")
		var record := _current_record()
		_list.accessibility_description = (
			_i18n.t(
				"base.ui.settlement_screen.a11y.list_selected",
				{"row": _row_text(record)}
			)
			if not record.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.list_description")
		)
		_list.accessibility_live = A11Y_LIVE_POLITE
	if _page_prev != null:
		_page_prev.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.paging_prev"
		)
		_page_prev.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.paging_prev_hint"
		)
	if _page_next != null:
		_page_next.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.paging_next"
		)
		_page_next.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.paging_next_hint"
		)
	if _page_label != null:
		_page_label.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.page"
		)
		_page_label.accessibility_description = (
			_page_label.text
			if not _page_label.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.page_idle")
		)
	if _detail_box != null:
		_detail_box.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.detail"
		)
		var detail := _detail_text()
		_detail_box.accessibility_description = (
			detail
			if not _current_record().is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.detail_empty")
		)
		_detail_box.accessibility_live = A11Y_LIVE_POLITE
	for button in _member_buttons:
		if button == null:
			continue
		button.accessibility_name = (button as Button).text.trim_prefix("▸ ").strip_edges()
		button.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.member_hint"
		)
	var reasons := _availability(_current_record())
	for entry in ACTION_ORDER:
		var action := str(entry[0])
		var button: Button = _action_buttons.get(action)
		if button == null:
			continue
		var reason := str(reasons.get(action, ""))
		button.accessibility_name = _action_label(action)
		button.accessibility_description = (
			_i18n.t(
				"base.ui.settlement_screen.a11y.action_hint",
				{"action": _action_label(action)}
			)
			if reason.is_empty()
			else _i18n.t(
				"base.ui.settlement_screen.a11y.action_disabled",
				{"action": _action_label(action), "reason": _reason_text(reason)}
			)
		)
	if _status_label != null:
		_status_label.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.status"
		)
		_status_label.accessibility_description = (
			_bounded(_status_label.text)
			if not _status_label.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.status_idle")
		)
		_status_label.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _status_error else A11Y_LIVE_POLITE
		)
	if _copy_button != null:
		_copy_button.accessibility_name = _bounded(
			_i18n.t("base.ui.settlement_screen.export.copy_a11y")
		)
		_copy_button.accessibility_description = _bounded(
			_i18n.t("base.ui.settlement_screen.export.copy_desc")
		)
	if _export_button != null:
		_export_button.accessibility_name = _bounded(
			_i18n.t("base.ui.settlement_screen.export.export_a11y")
		)
		_export_button.accessibility_description = _bounded(
			_i18n.t("base.ui.settlement_screen.export.export_desc")
		)
	if _export_bar != null:
		_export_bar.accessibility_name = _bounded(
			_i18n.t("base.ui.settlement_screen.export.group_a11y")
		)
		_export_bar.accessibility_description = _export_bar.accessibility_name
	if _footer_label != null:
		_footer_label.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.footer"
		)
		_footer_label.accessibility_description = (
			_footer_label.text
			if not _footer_label.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.footer_idle")
		)
	if _rename_title != null:
		_rename_title.accessibility_name = (
			_rename_title.text
			if not _rename_title.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.rename.dialog")
		)
		_rename_title.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.dialog_description"
		)
	if _rename_edit != null:
		_rename_edit.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.field"
		)
		_rename_edit.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.field_description"
		)
	if _rename_count != null:
		_rename_count.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.count"
		)
		_rename_count.accessibility_description = (
			_rename_count.text
			if not _rename_count.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.rename.count_idle")
		)
	if _rename_error != null:
		_rename_error.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.error"
		)
		_rename_error.accessibility_description = (
			_rename_error.text
			if not _rename_error.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.rename.no_error")
		)
		_rename_error.accessibility_live = A11Y_LIVE_ASSERTIVE
	if _rename_cancel != null:
		_rename_cancel.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.cancel"
		)
		_rename_cancel.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.cancel_hint"
		)
	if _rename_save != null:
		_rename_save.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.save"
		)
		_rename_save.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.save_hint"
		)
	if _rename_hint != null:
		_rename_hint.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.rename.hint"
		)
		_rename_hint.accessibility_description = (
			_rename_hint.text
			if not _rename_hint.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.rename.hint_idle")
		)
	if _picker_title != null:
		_picker_title.accessibility_name = (
			_picker_title.text
			if not _picker_title.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.roster.dialog")
		)
		_picker_title.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.roster.dialog_description"
		)
	if _picker_list != null:
		_picker_list.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.roster.list"
		)
		var picked: Dictionary = (
			_picker_rows[_picker_selected]
			if (
				not _picker_focus_cancel
				and _picker_selected >= 0
				and _picker_selected < _picker_rows.size()
			)
			else {}
		)
		_picker_list.accessibility_description = (
			_i18n.t(
				"base.ui.settlement_screen.a11y.roster.selected",
				{"row": _picker_row_text(picked)}
			)
			if not picked.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.roster.list_description")
		)
		_picker_list.accessibility_live = A11Y_LIVE_POLITE
	if _picker_page_label != null:
		_picker_page_label.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.roster.count"
		)
		_picker_page_label.accessibility_description = (
			_picker_page_label.text
			if not _picker_page_label.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.roster.count_idle")
		)
	if _picker_empty != null:
		_picker_empty.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.roster.empty"
		)
		_picker_empty.accessibility_description = (
			_picker_empty.text
			if not _picker_empty.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.roster.empty_idle")
		)
		_picker_empty.accessibility_live = A11Y_LIVE_POLITE
	if _picker_hint != null:
		_picker_hint.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.roster.hint"
		)
		_picker_hint.accessibility_description = (
			_picker_hint.text
			if not _picker_hint.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.roster.hint_idle")
		)
	if _picker_cancel != null:
		_picker_cancel.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.roster.cancel"
		)
		_picker_cancel.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.roster.cancel_hint"
		)
	if _confirm_title != null:
		_confirm_title.accessibility_name = (
			_confirm_title.text
			if not _confirm_title.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.confirm.dialog")
		)
		_confirm_title.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.dialog_description"
		)
	if _confirm_body != null:
		_confirm_body.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.body"
		)
		_confirm_body.accessibility_description = (
			_confirm_body.text
			if not _confirm_body.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.confirm.body_idle")
		)
	if _confirm_consequence != null:
		_confirm_consequence.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.consequence"
		)
		_confirm_consequence.accessibility_description = (
			_confirm_consequence.text
			if not _confirm_consequence.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.confirm.consequence_idle")
		)
		_confirm_consequence.accessibility_live = A11Y_LIVE_ASSERTIVE
	if _confirm_hint != null:
		_confirm_hint.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.hint"
		)
		_confirm_hint.accessibility_description = (
			_confirm_hint.text
			if not _confirm_hint.text.is_empty()
			else _i18n.t("base.ui.settlement_screen.a11y.confirm.hint_idle")
		)
	if _confirm_cancel != null:
		_confirm_cancel.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.cancel"
		)
		_confirm_cancel.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.cancel_hint"
		)
	if _confirm_accept != null:
		_confirm_accept.accessibility_name = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.accept"
		)
		_confirm_accept.accessibility_description = _i18n.t(
			"base.ui.settlement_screen.a11y.confirm.accept_hint"
		)


func _is_stale() -> bool:
	return _stale_id != 0


func _mark_stale(id: int, old_revision: int) -> void:
	var fresh: Dictionary = _fresh_record(id)
	_stale_id = id
	_stale_old_revision = old_revision
	_stale_fresh_revision = int(fresh.get("membership_revision", old_revision))
	_render_stale()
	_update_action_bar(_rows[_selected_index] if _selected_index >= 0 and _selected_index < _rows.size() else {})
	_refresh_accessibility()


func _clear_stale() -> void:
	_stale_id = 0
	_stale_old_revision = 0
	_stale_fresh_revision = 0
	if _stale_row != null:
		_stale_row.visible = false


func _retry_stale() -> void:
	_clear_stale()
	_load_page(_page_index)
	_render_detail()
	# Retry removes the stop; move focus back into the detail block instead of
	# leaving the model on an unavailable group.
	if _focus_group == "stale":
		if not _set_focus_group("detail"):
			if not _set_focus_group("rows"):
				_set_focus_group("header")


func _render_stale() -> void:
	if _stale_row == null:
		return
	var stale := (
		_is_stale()
		and _selected_index >= 0
		and _selected_index < _rows.size()
		and int(_rows[_selected_index].get("id", 0)) == _stale_id
	)
	_stale_row.visible = stale
	if not stale:
		return
	_stale_label.text = _i18n.t(
		"base.ui.settlement_screen.stale.badge",
		{
			"old": _i18n.format_int(_stale_old_revision),
			"fresh": _i18n.format_int(_stale_fresh_revision),
		}
	)
	_stale_label.accessibility_name = _stale_label.text
	_stale_label.accessibility_description = _i18n.t("base.ui.settlement_screen.stale.a11y")
	_stale_label.accessibility_live = A11Y_LIVE_ASSERTIVE
	_stale_retry.text = _i18n.t("base.ui.settlement_screen.stale.retry")
	_stale_retry.accessibility_name = _stale_retry.text
	_stale_retry.accessibility_description = _i18n.t("base.ui.settlement_screen.stale.hint")


func _sync_focus_ring() -> void:
	if _focus_ring != null:
		_focus_ring.queue_redraw()


func _focus_target() -> Control:
	if _picker_open:
		return _picker_cancel if _picker_focus_cancel else _picker_list
	if _rename_open:
		match _modal_focus:
			MODAL_CANCEL:
				return _rename_cancel
			MODAL_SAVE:
				return _rename_save
			_:
				return _rename_edit
	match _focus_group:
		"header":
			return _header
		"paging":
			return _page_prev if _focus_paging == 0 else _page_next
		"rows":
			return _list
		"detail":
			return _detail_box
		"stale":
			return _stale_retry
		"members":
			if _focus_member_index >= 0 and _focus_member_index < _member_buttons.size():
				return _member_buttons[_focus_member_index]
			return _members_box
		"tax":
			return _action_buttons.get("tax") as Control
		"actions":
			return _action_buttons.get(_focused_action_name()) as Control
		"export":
			return _copy_button if _focus_export == 0 else _export_button
	return null


func _draw_focus_ring() -> void:
	var target := _focus_target()
	if target == null or not is_instance_valid(target) or not target.is_visible_in_tree():
		return
	var rect := target.get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	var origin := _focus_ring.get_global_rect().position
	var local := Rect2(rect.position - origin, rect.size).grow(2.0)
	_focus_ring.draw_rect(local, FOCUS_COLOR, false, 2.0)
	_focus_ring.draw_rect(local.grow(1.0), FOCUS_HALO_COLOR, false, 1.0)


## Deterministic state for the headless smoke. `actions_enabled` means the
## action bar currently accepts a mutation (never while a modal owns input).
func _smoke_press(key: int, shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = true
	event.shift_pressed = shift
	_handle_key(event)


func focus_snapshot() -> Dictionary:
	var any_enabled := false
	if not _rename_open and not _picker_open and not _confirm_open:
		for button in _action_buttons.values():
			if button is Button and not (button as Button).disabled:
				any_enabled = true
				break
	var group := _focus_group
	if _picker_open:
		group = "picker"
	elif _confirm_open:
		group = "confirm"
	elif _rename_open:
		group = "modal"
	return {
		"focus": _focus_name(),
		"group": group,
		"selected_id": _selected_id,
		"page": _page_index + 1,
		"has_modal": _rename_open,
		"has_picker": _picker_open,
		"has_confirm": _confirm_open,
		"actions_enabled": any_enabled,
	}


func _focus_name() -> String:
	if _confirm_open:
		if _confirm_focus == CONFIRM_FOCUS_CANCEL:
			return "confirm.cancel"
		return "confirm.accept"
	if _picker_open:
		if _picker_focus_cancel:
			return "picker.cancel"
		if _picker_selected >= 0 and _picker_selected < _picker_rows.size():
			return "picker.row:%d" % int((_picker_rows[_picker_selected] as Dictionary).get("id", 0))
		return "picker.none"
	if _rename_open:
		match _modal_focus:
			MODAL_CANCEL:
				return "rename.cancel"
			MODAL_SAVE:
				return "rename.save"
			_:
				return "rename.edit"
	match _focus_group:
		"header":
			return "header:authority"
		"paging":
			return "paging:prev" if _focus_paging == 0 else "paging:next"
		"rows":
			return ("rows:%d" % _selected_id) if _selected_id > 0 else "rows:none"
		"detail":
			return ("detail:%d" % _selected_id) if _selected_id > 0 else "detail:none"
		"stale":
			return "stale.retry"
		"members":
			return ("members:%d" % _selected_member) if _selected_member > 0 else "members:none"
		"tax":
			return "tax"
		"actions":
			return "actions:%s" % _focused_action_name()
		"export":
			return "export:%s" % str(EXPORT_ACTION_ORDER[_focus_export])
	return _focus_group


# --- Actions ---------------------------------------------------------------

func _current_record() -> Dictionary:
	if _rows.is_empty() or _selected_index < 0 or _selected_index >= _rows.size():
		return {}
	var record = _rows[_selected_index]
	return record if record is Dictionary else {}


## Re-read the page that holds the selection and return the row by id.
## A mutation never uses the cached row for `membership_revision`.
func _fresh_record(id: int) -> Dictionary:
	if _connected_mode:
		return _fresh_connected_record(id)
	if _core == null or id <= 0:
		return {}
	var after := 0
	if _page_index >= 0 and _page_index < _cursor_stack.size():
		after = int(_cursor_stack[_page_index])
	var response: Dictionary = _core.settlements_page(after, PAGE_SIZE)
	if not bool(response.get("ok", false)):
		return {}
	var rows = response.get("settlements", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and int((row as Dictionary).get("id", 0)) == id:
				return row
	return {}


## Connected fresh read: current page only, no cache write. A failed read
## returns `{}` and the caller records the rejection; rows stay untouched.
func _fresh_connected_record(id: int) -> Dictionary:
	if _net == null or id <= 0:
		return {}
	var after := 0
	if _page_index >= 0 and _page_index < _cursor_stack.size():
		after = int(_cursor_stack[_page_index])
	var response: Dictionary = _net.request({
		"type": "settlement_list",
		"after_id": after,
		"limit": PAGE_SIZE,
	})
	if not bool(response.get("ok", false)):
		return {}
	var message: Dictionary = response.get("message", {})
	if str(message.get("type", "")) != "settlement_list":
		return {}
	var rows = message.get("settlements", [])
	if not (rows is Array):
		return {}
	for row in rows:
		if row is Dictionary and int((row as Dictionary).get("id", 0)) == id:
			return row
	return {}


func _fresh_selected_record() -> Dictionary:
	return _fresh_record(_selected_id)


func _revision(record: Dictionary) -> int:
	return int(record.get("membership_revision", 0))


func _record_id(record: Dictionary) -> int:
	return int(record.get("id", 0))


func _registered_ids() -> Array[int]:
	var ids: Array[int] = []
	for key in _player_names.keys():
		ids.append(int(key))
	ids.sort()
	return ids


## The local player registry assigns ascending ids at registration; the first
## id is the first registered player. Never a hardcoded actor.
func _first_player_id() -> int:
	var ids := _registered_ids()
	return ids[0] if not ids.is_empty() else 0


## Connected actor: the roster id whose name matches this session's player.
## Falls back to the selected record's owner for a just-founded record.
func _self_player_id() -> int:
	for id in _registered_ids():
		if str(_player_names.get(id, "")).to_lower() == _player_name.to_lower():
			return id
	return int(_current_record().get("owner_id", 0))


## Ascending registered player that is not the current owner.
func _transfer_target(settlement: Dictionary) -> int:
	var owner = settlement.get("owner_id")
	for id in _registered_ids():
		if owner == null or id != int(owner):
			return id
	return 0


## Ascending registered player that is neither the owner nor a member.
func _invite_target(settlement: Dictionary) -> int:
	var owner = settlement.get("owner_id")
	var member_ids: Dictionary = {}
	var members = settlement.get("members", [])
	if members is Array:
		for member in members:
			if member is Dictionary:
				member_ids[int((member as Dictionary).get("player", 0))] = true
	for id in _registered_ids():
		if owner != null and id == int(owner):
			continue
		if member_ids.has(id):
			continue
		return id
	return 0


## Connected picker eligibility: any registered player except this session and,
## for transfer, the current owner. Existing members stay selectable; the
## server owns the duplicate-member code.
func _picker_target_exists(action: String, settlement: Dictionary) -> bool:
	var self_id := _self_player_id()
	var owner = settlement.get("owner_id")
	for id in _registered_ids():
		if self_id > 0 and id == self_id:
			continue
		if action == "transfer" and owner != null and id == int(owner):
			continue
		return true
	return false


## Members that can be targets: the owner is an ownership state, not a member
## row, and can never be removed or demoted.
func _assignable_members(settlement: Dictionary) -> Array:
	var result: Array = []
	var owner = settlement.get("owner_id")
	var members = settlement.get("members", [])
	if not (members is Array):
		return result
	for member in members:
		if not (member is Dictionary):
			continue
		if owner != null and int((member as Dictionary).get("player", 0)) == int(owner):
			continue
		result.append(member)
	return result


func _selected_member_record(settlement: Dictionary) -> Dictionary:
	var members := _assignable_members(settlement)
	if members.is_empty():
		return {}
	if _selected_member != 0:
		for member in members:
			if int((member as Dictionary).get("player", 0)) == _selected_member:
				return member
	return members[0]


func _cycle_selected_member(delta: int) -> void:
	var record := _current_record()
	var members := _assignable_members(record)
	if members.is_empty():
		_status_error = true
		_status_text = _i18n.t(
			"base.ui.settlement_screen.action.result_failed",
			{
				"action": _action_label("cycle_role"),
				"code": "no_member",
				"revision": _i18n.format_int(_revision(record)),
			}
		)
		_focus_action_control("cycle_role")
		_render_detail()
		return
	var position := 0
	for index in members.size():
		if int((members[index] as Dictionary).get("player", 0)) == _selected_member:
			position = index
			break
	position = posmod(position + delta, members.size())
	_selected_member = int((members[position] as Dictionary).get("player", 0))
	_reset_pending()
	_render_detail()


func _next_role(role: String) -> String:
	var index := MEMBER_ROLE_CYCLE.find(role)
	if index < 0:
		return "member"
	return str(MEMBER_ROLE_CYCLE[(index + 1) % MEMBER_ROLE_CYCLE.size()])


func _next_tax_rate(rate: int) -> int:
	return (clampi(rate, 0, MAX_TAX_RATE) + TAX_STEP) % (MAX_TAX_RATE + 1)


func _error(code: String) -> Dictionary:
	return {"ok": false, "error_code": code}


func _action_label(action: String) -> String:
	return _i18n.t(str(ACTION_LABEL_KEYS.get(action, action)))


func _reason_text(code: String) -> String:
	if code.is_empty():
		return ""
	var key := "base.ui.settlement_screen.reason.%s" % code
	if _i18n.has_key(key, "en") or _i18n.has_key(key, "de"):
		return _i18n.t(key)
	return code


func _local_rename_text(code: String) -> String:
	return _rename_error_text(code)


## Every rename error shows a localized reason plus the stable code; a raw
## code is never the whole message.
func _rename_error_text(code: String) -> String:
	if code.is_empty():
		code = "error"
	var reason := ""
	var key := str(RENAME_ERROR_KEYS.get(code, ""))
	if not key.is_empty() and (_i18n.has_key(key, "en") or _i18n.has_key(key, "de")):
		reason = _i18n.t(key)
	else:
		reason = _reason_text(code)
		if reason == code:
			reason = _i18n.t("base.ui.settlement_screen.rename.rejected")
	return _i18n.t(
		"base.ui.settlement_screen.rename.error",
		{"reason": reason, "code": code}
	)


## Record one attempt, print the deterministic smoke line, and apply the result.
## Failures only rewrite the status line: rows, selection, and stored revisions
## stay exactly as they were.
func _finish_action(action: String, result: Dictionary, revision: int) -> Dictionary:
	var ok := bool(result.get("ok", false))
	var code := "" if ok else str(result.get("error_code", "error"))
	if code.is_empty() and not ok:
		code = "error"
	var shown_revision := revision
	var updated: Dictionary = {}
	var raw = result.get("settlement", {})
	if ok and raw is Dictionary:
		updated = raw
		shown_revision = int(updated.get("membership_revision", revision))
	_action_count += 1
	_status_error = not ok
	if ok:
		_accepted_count += 1
	else:
		_rejected_count += 1
	if smoke_mode:
		print(
			"SETTLEMENT_SCREEN_ACTION action=%s ok=%s code=%s revision=%d"
			% [action, "true" if ok else "false", code if not code.is_empty() else "-", shown_revision]
		)
	if ok:
		_status_text = _i18n.t(
			"base.ui.settlement_screen.action.result_ok",
			{
				"action": _action_label(action),
				"revision": _i18n.format_int(shown_revision),
			}
		)
		# Re-read the visible page in place; selection stays by id.
		_load_page(_page_index)
	else:
		if code == "settlement.revision_conflict":
			_mark_stale(_selected_id, revision)
		var code_text := code
		if action == "rename":
			code_text = _rename_error_text(code)
		_status_text = _i18n.t(
			"base.ui.settlement_screen.action.result_failed",
			{
				"action": _action_label(action),
				"code": code_text,
				"revision": _i18n.format_int(shown_revision),
			}
		)
		if _rename_open:
			_set_modal_focus(MODAL_EDIT)
		else:
			_focus_action_control(action)
		_render_detail()
	return result


## Re-read before every mutation. Returns {} after recording the failure.
func _mutation_record(action: String) -> Dictionary:
	if not _connected_mode and _core == null:
		_finish_action(action, _error("no_core"), 0)
		return {}
	var record := _fresh_selected_record()
	if record.is_empty():
		_finish_action(action, _error("settlement.unknown"), _revision(_current_record()))
		return {}
	return record


func _claim_selected() -> void:
	var record := _mutation_record("claim")
	if record.is_empty():
		return
	var revision := _revision(record)
	if bool(record.get("owned", false)):
		_finish_action("claim", _error("settlement.already_owned"), revision)
		return
	var actor := _self_player_id() if _connected_mode else _first_player_id()
	if actor <= 0:
		_finish_action("claim", _error("no_player"), revision)
		return
	var result: Dictionary
	if _connected_mode:
		result = _net.settlement_claim(_record_id(record), actor, revision)
	else:
		result = _core.settlement_claim(_record_id(record), actor, revision)
	_finish_action("claim", result, revision)


func _open_rename() -> void:
	if _rename_open:
		return
	var record := _fresh_selected_record()
	if record.is_empty():
		_finish_action("rename", _error("settlement.unknown"), 0)
		return
	if not bool(record.get("owned", false)):
		_finish_action("rename", _error("settlement.unowned"), _revision(record))
		return
	_modal_opener_group = _focus_group
	_modal_opener_action = "rename"
	_rename_target_id = _record_id(record)
	_rename_open = true
	_rename_title.text = _i18n.t(
		"base.ui.settlement_screen.rename.title",
		{"id": _i18n.format_int(_rename_target_id)}
	)
	_rename_edit.text = str(record.get("name", ""))
	_rename_edit.caret_column = _rename_edit.text.length()
	_rename_count.text = _i18n.t(
		"base.ui.settlement_screen.rename.count",
		{"count": _i18n.format_int(_rename_edit.text.length())}
	)
	_rename_error.text = ""
	_rename_cancel.text = _i18n.t("base.ui.settlement_screen.rename.cancel")
	_rename_save.text = _i18n.t("base.ui.settlement_screen.rename.save")
	_rename_overlay.visible = true
	_modal_focus = MODAL_EDIT
	_rename_edit.grab_focus()
	if _gamepad_active:
		_sync_virtual_keyboard(true)
	_render_footer()
	_sync_focus_ring()
	_refresh_accessibility()


func _hide_rename_modal() -> void:
	_rename_open = false
	_rename_overlay.visible = false
	_rename_target_id = 0
	_rename_edit.release_focus()
	_modal_focus = MODAL_EDIT
	_sync_virtual_keyboard(false)
	_restore_modal_opener()
	_render_footer()
	_refresh_accessibility()


func _close_rename() -> void:
	if not _rename_open:
		return
	_status_error = false
	_status_text = _i18n.t("base.ui.settlement_screen.action.cancelled")
	_hide_rename_modal()
	_render_detail()


func _save_rename() -> void:
	if not _rename_open:
		return
	# Fresh read again: the record may have changed while the field was open.
	var record := _fresh_record(_rename_target_id)
	if record.is_empty():
		_rename_error.text = _rename_error_text("settlement.unknown")
		_finish_action("rename", _error("settlement.unknown"), 0)
		return
	var revision := _revision(record)
	var name := _rename_edit.text.strip_edges()
	var local_code := _validate_rename(name, str(record.get("name", "")))
	if not local_code.is_empty():
		_rename_error.text = _rename_error_text(local_code)
		_finish_action("rename", _error(local_code), revision)
		return
	var result: Dictionary
	if _connected_mode:
		result = _connected_rename(_rename_target_id, name, revision)
	else:
		result = _core.settlement_rename(_rename_target_id, name, revision)
	if not bool(result.get("ok", false)):
		_rename_error.text = _rename_error_text(str(result.get("error_code", "error")))
		_finish_action("rename", result, revision)
		return
	_hide_rename_modal()
	_finish_action("rename", result, revision)


func _validate_rename(name: String, current_name: String) -> String:
	if name.is_empty():
		return "empty_name"
	if name.length() > NAME_MAX_CHARS:
		return "name_too_long"
	for index in name.length():
		var code := name.unicode_at(index)
		if code < 0x20 or code == 0x7f:
			return "invalid_name"
	if name == current_name:
		return "name_unchanged"
	return ""


func _on_rename_text_changed(_text: String) -> void:
	_rename_count.text = _i18n.t(
		"base.ui.settlement_screen.rename.count",
		{"count": _i18n.format_int(_rename_edit.text.length())}
	)
	_refresh_accessibility()


func _tax_selected() -> void:
	var record := _mutation_record("tax")
	if record.is_empty():
		return
	var revision := _revision(record)
	if not bool(record.get("owned", false)):
		_finish_action("tax", _error("settlement.unowned"), revision)
		return
	var rate := _next_tax_rate(int(record.get("tax_rate", 0)))
	var result: Dictionary
	if _connected_mode:
		result = _connected_set_tax(_record_id(record), rate)
	else:
		result = _core.settlement_set_tax(_record_id(record), rate)
	_finish_action("tax", result, revision)


## Connected mutations return the bridge-shaped `{ok, settlement}` result the
## page renderer already understands. A reject keeps the stable server code and
## never touches the page cache.
func _connected_update(request: Dictionary) -> Dictionary:
	if _net == null:
		return _error("no_core")
	var response: Dictionary = _net.mutation(request)
	if not bool(response.get("ok", false)):
		return _error(str(response.get("error_code", "error")))
	var record = response.get("settlement", {})
	if not (record is Dictionary):
		return _error("protocol.malformed")
	var world := str(response.get("world_checksum", ""))
	if _is_hex16(world):
		_world_checksum = world
	return {"ok": true, "settlement": record}


func _connected_rename(settlement_id: int, name: String, revision: int) -> Dictionary:
	return _connected_update({
		"type": "settlement_rename",
		"settlement_id": settlement_id,
		"name": name,
		"expected_revision": revision,
	})


func _connected_set_tax(settlement_id: int, rate: int) -> Dictionary:
	return _connected_update({
		"type": "settlement_set_tax",
		"settlement_id": settlement_id,
		"rate": rate,
	})


func _transfer_selected() -> void:
	if _confirm_open:
		if _confirm_action == "transfer":
			_activate_confirm()
		return
	var record := _fresh_record(_selected_id)
	if record.is_empty():
		return
	var revision := _revision(record)
	if not bool(record.get("owned", false)):
		_finish_action("transfer", _error("settlement.unowned"), revision)
		return
	var target := _transfer_target(record)
	if target <= 0:
		_finish_action("transfer", _error("no_recipient"), revision)
		return
	_open_confirm_for("transfer", record, target)
	return
	var result: Dictionary
	if _connected_mode:
		result = _net.settlement_transfer(_record_id(record), target, revision)
	else:
		result = _core.settlement_transfer(_record_id(record), target, revision)
	_finish_action("transfer", result, revision)


func _invite_selected() -> void:
	var record := _mutation_record("invite")
	if record.is_empty():
		return
	var revision := _revision(record)
	if not bool(record.get("owned", false)):
		_finish_action("invite", _error("settlement.unowned"), revision)
		return
	var target := _invite_target(record)
	if target <= 0:
		_finish_action("invite", _error("no_invitee"), revision)
		return
	var result: Dictionary
	if _connected_mode:
		result = _net.settlement_invite(_record_id(record), target, "member", revision)
	else:
		result = _core.settlement_invite(_record_id(record), target, "member", revision)
	_finish_action("invite", result, revision)


func _cycle_role() -> void:
	var record := _mutation_record("cycle_role")
	if record.is_empty():
		return
	var revision := _revision(record)
	if not bool(record.get("owned", false)):
		_finish_action("cycle_role", _error("settlement.unowned"), revision)
		return
	var member := _selected_member_record(record)
	if member.is_empty():
		_finish_action("cycle_role", _error("no_member"), revision)
		return
	var player := int(member.get("player", 0))
	_selected_member = player
	var role := _next_role(str(member.get("role", "")))
	var result: Dictionary
	if _connected_mode:
		result = _net.settlement_set_role(_record_id(record), player, role, revision)
	else:
		result = _core.settlement_set_role(_record_id(record), player, role, revision)
	_finish_action("cycle_role", result, revision)


func _remove_selected() -> void:
	if _confirm_open:
		if _confirm_action == "remove_member":
			_activate_confirm()
		return
	var fresh := _fresh_record(_selected_id)
	var fresh_member := _selected_member_record(fresh)
	if fresh_member.is_empty():
		_status_error = true
		_status_text = _i18n.t(
			"base.ui.settlement_screen.action.result_failed",
			{"action": _action_label("remove_member"), "code": "no_member",
			 "revision": _i18n.format_int(_revision(fresh))}
		)
		_focus_action_control("remove_member")
		_render_detail()
		return
	_open_confirm_for("remove_member", fresh, int(fresh_member.get("player", 0)))
	return
	var member := _selected_member_record(_current_record())
	if member.is_empty():
		_status_error = true
		_status_text = _i18n.t(
			"base.ui.settlement_screen.action.result_failed",
			{
				"action": _action_label("remove_member"),
				"code": "no_member",
				"revision": _i18n.format_int(_revision(_current_record())),
			}
		)
		_focus_action_control("remove_member")
		_render_detail()
		return
	var player := int(member.get("player", 0))
	# First press arms this exact member; the second press re-reads and removes.
	if _pending_remove_id != _selected_id or _pending_remove_player != player:
		_pending_remove_id = _selected_id
		_pending_remove_player = player
		_pending_release_id = 0
		_status_error = false
		_status_text = _i18n.t(
			"base.ui.settlement_screen.action.confirm_remove",
			{"person": _person_text(player)}
		)
		_render_detail()
		return
	_pending_remove_id = 0
	_pending_remove_player = 0
	var record := _mutation_record("remove_member")
	if record.is_empty():
		return
	_attempt_remove_member(record, player)


## Also the smoke hook for the owner-protection rejection. The bridge would
## reject the owner too; this mirrors its stable code without touching a row.
func _attempt_remove_member(record: Dictionary, player: int) -> Dictionary:
	var revision := _revision(record)
	if player <= 0:
		return _finish_action("remove_member", _error("invalid_player_id"), revision)
	if int(record.get("owner_id", -1)) == player:
		return _finish_action("remove_member", _error("settlement.owner_required"), revision)
	var result: Dictionary
	if _connected_mode:
		result = _net.settlement_remove_member(_record_id(record), player, revision)
	else:
		result = _core.settlement_remove_member(_record_id(record), player, revision)
	return _finish_action("remove_member", result, revision)


func _release_selected() -> void:
	if _selected_id <= 0:
		return
	if _confirm_open:
		if _confirm_action == "release":
			_activate_confirm()
		return
	var fresh := _fresh_record(_selected_id)
	if fresh.is_empty():
		return
	if not bool(fresh.get("owned", false)):
		_finish_action("release", _error("settlement.unowned"), _revision(fresh))
		return
	_open_confirm_for("release", fresh, 0)
	return
	if _pending_release_id != _selected_id:
		var cached := _current_record()
		if cached.is_empty() or not bool(cached.get("owned", false)):
			_status_error = true
			_status_text = _i18n.t(
				"base.ui.settlement_screen.action.result_failed",
				{
					"action": _action_label("release"),
					"code": "settlement.unowned",
					"revision": _i18n.format_int(_revision(cached)),
				}
			)
			_focus_action_control("release")
			_render_detail()
			return
		_pending_release_id = _selected_id
		_pending_remove_id = 0
		_pending_remove_player = 0
		_status_error = false
		_status_text = _i18n.t(
			"base.ui.settlement_screen.action.confirm_release",
			{
				"name": str(cached.get("name", "")),
				"id": _i18n.format_int(_record_id(cached)),
			}
		)
		_render_detail()
		return
	_pending_release_id = 0
	var record := _mutation_record("release")
	if record.is_empty():
		return
	var revision := _revision(record)
	if not bool(record.get("owned", false)):
		_finish_action("release", _error("settlement.unowned"), revision)
		return
	# Local/developer Admin override; connected mode asks the server and shows
	# its role rejection instead of bypassing it.
	var result: Dictionary
	if _connected_mode:
		result = _net.settlement_release(_record_id(record), revision)
	else:
		result = _core.settlement_release(_record_id(record), revision)
	_finish_action("release", result, revision)


func _on_action_pressed(action: String) -> void:
	_focus_action_control(action)
	match action:
		"claim":
			_claim_selected()
		"rename":
			_open_rename()
		"tax":
			_tax_selected()
		"transfer":
			if _connected_mode:
				_open_picker("transfer")
			else:
				_transfer_selected()
		"invite":
			if _connected_mode:
				_open_picker("invite")
			else:
				_invite_selected()
		"cycle_role":
			_cycle_role()
		"remove_member":
			_remove_selected()
		"release":
			_release_selected()


## One localized reason per action, empty when the action is enabled.
func _availability(settlement: Dictionary) -> Dictionary:
	var reasons: Dictionary = {}
	for entry in ACTION_ORDER:
		reasons[str(entry[0])] = ""
	if _is_stale():
		for entry in ACTION_ORDER:
			reasons[str(entry[0])] = "stale_revision"
		return reasons
	if _connected_mode:
		if _net == null:
			for entry in ACTION_ORDER:
				reasons[str(entry[0])] = "no_core"
			return reasons
		if settlement.is_empty():
			for entry in ACTION_ORDER:
				reasons[str(entry[0])] = "no_selection"
			return reasons
		var owned := bool(settlement.get("owned", false))
		var actor := _self_player_id()
		if owned:
			reasons["claim"] = "settlement.already_owned"
			reasons["rename"] = ""
			reasons["tax"] = ""
			reasons["release"] = ""
		else:
			reasons["claim"] = "" if actor > 0 else "no_player"
			for action in ["rename", "tax", "transfer", "invite", "cycle_role", "remove_member", "release"]:
				reasons[action] = "settlement.unowned"
			return reasons
		reasons["transfer"] = "" if _picker_target_exists("transfer", settlement) else "no_recipient"
		reasons["invite"] = "" if _picker_target_exists("invite", settlement) else "no_invitee"
		var member := _selected_member_record(settlement)
		var member_reason := "" if not member.is_empty() else "no_member"
		reasons["cycle_role"] = member_reason
		reasons["remove_member"] = member_reason
		return reasons
	if _core == null:
		for entry in ACTION_ORDER:
			reasons[str(entry[0])] = "no_core"
		return reasons
	if settlement.is_empty():
		for entry in ACTION_ORDER:
			reasons[str(entry[0])] = "no_selection"
		return reasons
	var owned := bool(settlement.get("owned", false))
	var ids := _registered_ids()
	if owned:
		reasons["claim"] = "settlement.already_owned"
	else:
		reasons["claim"] = "" if not ids.is_empty() else "no_player"
	if not owned:
		for action in ["rename", "tax", "transfer", "invite", "cycle_role", "remove_member", "release"]:
			reasons[action] = "settlement.unowned"
		return reasons
	reasons["rename"] = ""
	reasons["tax"] = ""
	reasons["release"] = ""
	reasons["transfer"] = "" if _transfer_target(settlement) > 0 else "no_recipient"
	reasons["invite"] = "" if _invite_target(settlement) > 0 else "no_invitee"
	var member := _selected_member_record(settlement)
	var member_reason := "" if not member.is_empty() else "no_member"
	reasons["cycle_role"] = member_reason
	reasons["remove_member"] = member_reason
	return reasons


func _update_action_bar(settlement: Dictionary) -> void:
	var reasons := _availability(settlement)
	for entry in ACTION_ORDER:
		var action := str(entry[0])
		var key := str(entry[1])
		var reason := str(reasons.get(action, ""))
		var label := _action_label(action)
		var button: Button = _action_buttons.get(action)
		if button == null:
			continue
		if reason.is_empty():
			button.text = _i18n.t(
				"base.ui.settlement_screen.action.button",
				{"key": key, "action": label}
			)
			button.disabled = false
			button.tooltip_text = ""
		else:
			var reason_text := _reason_text(reason)
			button.text = _i18n.t(
				"base.ui.settlement_screen.action.button_disabled",
				{"key": key, "action": label, "reason": reason_text}
			)
			button.disabled = true
			button.tooltip_text = reason_text


# --- Copy / Export TSV ------------------------------------------------------
#
# Read-only presentation over the FULL settlement store. Both actions walk the
# same cursor-paged read the screen already uses (`settlements_page` locally,
# `settlement_list` when connected) without touching the page cache, selection,
# or list. Export writes only its own `.tsv` file; no settlement, store, or save
# is mutated. The smoke (`--smoke-export`) pins the contract.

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


## The pair is offered only while the screen is interactive and the store has
## at least one settlement; a modal owns input instead of the ring underneath.
func _export_available() -> bool:
	if _rename_open or _picker_open or _confirm_open:
		return false
	if _shared and not is_visible_in_tree():
		return false
	return _error_code.is_empty() and _matched > 0


func _sync_export_bar() -> void:
	var available := _export_available()
	if _export_bar != null:
		_export_bar.visible = available
	for button in [_copy_button, _export_button]:
		if button == null:
			continue
		button.visible = available
		button.disabled = not available
	if not available and _focus_group == "export":
		if not _set_focus_group("actions"):
			if not _set_focus_group("rows"):
				_focus_group = "header"


func _render_export_bar() -> void:
	if _copy_button == null:
		return
	_copy_button.text = _i18n.t("base.ui.settlement_screen.export.copy")
	_export_button.text = _i18n.t("base.ui.settlement_screen.export.export")
	_copy_button.accessibility_name = _bounded(
		_i18n.t("base.ui.settlement_screen.export.copy_a11y")
	)
	_copy_button.accessibility_description = _bounded(
		_i18n.t("base.ui.settlement_screen.export.copy_desc")
	)
	_export_button.accessibility_name = _bounded(
		_i18n.t("base.ui.settlement_screen.export.export_a11y")
	)
	_export_button.accessibility_description = _bounded(
		_i18n.t("base.ui.settlement_screen.export.export_desc")
	)
	_export_bar.accessibility_name = _bounded(
		_i18n.t("base.ui.settlement_screen.export.group_a11y")
	)
	_export_bar.accessibility_description = _export_bar.accessibility_name


func focus_copy() -> bool:
	if not _export_available() or _copy_button == null or _copy_button.disabled:
		return false
	if not _set_focus_group("export"):
		return false
	_focus_export = 0
	_sync_focus_ring()
	return true


func focus_export() -> bool:
	if not _export_available() or _export_button == null or _export_button.disabled:
		return false
	if not _set_focus_group("export"):
		return false
	_focus_export = 1
	_sync_focus_ring()
	return true


func focused_export_action() -> String:
	if _focus_group != "export":
		return ""
	return str(EXPORT_ACTION_ORDER[_focus_export])


func _on_export_action_gui_input(event: InputEvent, action: String) -> void:
	if event is InputEventMouseButton and event.pressed:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_clear_gamepad_modality()
			_focus_group = "export"
			_focus_export = 0 if action == "copy" else 1
			_sync_focus_ring()


func _on_export_action_pressed(action: String) -> void:
	if not _export_available():
		return
	_focus_group = "export"
	_focus_export = 0 if action == "copy" else 1
	_sync_focus_ring()
	if action == "copy":
		copy_settlements()
	else:
		export_settlements()


## Localized header row. Column order is fixed; every label resolves from
## `base.ui.settlement_screen.export.column.*`.
func export_columns() -> Array:
	return [
		_i18n.t("base.ui.settlement_screen.export.column.id"),
		_i18n.t("base.ui.settlement_screen.export.column.name"),
		_i18n.t("base.ui.settlement_screen.export.column.owner"),
		_i18n.t("base.ui.settlement_screen.export.column.owner_id"),
		_i18n.t("base.ui.settlement_screen.export.column.owned"),
		_i18n.t("base.ui.settlement_screen.export.column.members"),
		_i18n.t("base.ui.settlement_screen.export.column.roles"),
		_i18n.t("base.ui.settlement_screen.export.column.tax_rate"),
		_i18n.t("base.ui.settlement_screen.export.column.revision"),
		_i18n.t("base.ui.settlement_screen.export.column.radius"),
		_i18n.t("base.ui.settlement_screen.export.column.center_x"),
		_i18n.t("base.ui.settlement_screen.export.column.center_z"),
		_i18n.t("base.ui.settlement_screen.export.column.checksum"),
		_i18n.t("base.ui.settlement_screen.export.column.missing"),
	]


## Every modeled settlement in the store in ascending id order, independent of
## the visible page, selection, or scroll. Local reads go through
## `settlements_page`; connected reads through `settlement_list`. Both are
## read-only and never update the screen cache. Collection stops one row past
## the export cap so an oversized store is refused without reading it all.
func _collect_settlement_records() -> Array:
	var records: Array = []
	var cap := _export_max_rows + 1
	var after := 0
	for _page in range(EXPORT_MAX_PAGES):
		var page_rows = []
		var has_more := false
		var next_after := 0
		var response: Dictionary = {}
		if _connected_mode:
			if _net == null:
				break
			response = _net.request({
				"type": "settlement_list",
				"after_id": after,
				"limit": EXPORT_PAGE_LIMIT,
			})
			if not bool(response.get("ok", false)):
				break
			var message: Dictionary = response.get("message", {})
			if str(message.get("type", "")) != "settlement_list":
				break
			page_rows = message.get("settlements", [])
			if not (page_rows is Array):
				break
			has_more = bool(message.get("has_more", false))
			next_after = int(message.get("next_after", 0))
		else:
			if _core == null:
				break
			response = _core.settlements_page(after, EXPORT_PAGE_LIMIT)
			if not bool(response.get("ok", false)):
				break
			page_rows = response.get("settlements", [])
			if not (page_rows is Array):
				break
			has_more = bool(response.get("has_more", false))
			next_after = int(response.get("next_after", 0))
		for record in page_rows:
			if record is Dictionary:
				records.append(record)
		if records.size() >= cap or not has_more:
			break
		if next_after <= after:
			break
		after = next_after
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
		owner_text = _person_text(int(owner_number))
	else:
		if has_owned and not owned:
			owner_text = _i18n.t("base.ui.settlement_screen.owner_unowned")
		else:
			var legacy := str(settlement.get("owner", "")).strip_edges()
			if not legacy.is_empty():
				owner_text = legacy
		_add_export_missing(missing, "owner_id")

	var owned_text := NOT_AVAILABLE
	if has_owned:
		owned_text = _i18n.t(
			"base.ui.settlement_screen.export.value.yes" if owned
			else "base.ui.settlement_screen.export.value.no"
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
			if int((member as Dictionary).get("player", 0)) <= 0:
				continue
			role_parts.append(_member_text(member as Dictionary))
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
		_i18n.t("base.ui.settlement_screen.export.reason.%s" % reason)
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
		"base.ui.settlement_screen.export.summary",
		{
			"title": _i18n.t("base.ui.settlement_screen.title"),
			"count": _i18n.format_int(rows.size()),
		}
	))
	return "# " + summary.replace("\n", " ") + "\n" + table + "\n"


func _export_missing_status() -> String:
	if not _error_code.is_empty():
		return "unavailable"
	if _connected_mode:
		if _net == null:
			return "unavailable"
	elif _core == null:
		return "unavailable"
	if _matched <= 0:
		return "empty"
	return ""


func _export_missing_message(status: String, kind: String) -> String:
	if status == "unavailable":
		return _i18n.t(
			"base.ui.settlement_screen.export.copy_unavailable" if kind == "copy"
			else "base.ui.settlement_screen.export.export_unavailable"
		)
	return _i18n.t(
		"base.ui.settlement_screen.export.copy_empty" if kind == "copy"
		else "base.ui.settlement_screen.export.export_empty"
	)


func _too_large_message() -> String:
	return _i18n.t(
		"base.ui.settlement_screen.export.too_large",
		{"max": _i18n.format_int(_export_max_rows)}
	)


func _set_export_status(text: String) -> void:
	_status_error = false
	_status_text = _clip_to(text, A11Y_STATUS_LIMIT)
	_last_announcement = _bounded(text)
	if _status_label != null:
		_status_label.text = _status_text
		_status_label.accessibility_live = A11Y_LIVE_POLITE
		_status_label.accessibility_name = _i18n.t("base.ui.settlement_screen.a11y.status")
		_status_label.accessibility_description = _bounded(_status_text)
		# Reduced motion applies the final state in the calling frame (no
		# Tween); otherwise a 150 ms cap fade runs through UiMotion.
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
		"base.ui.settlement_screen.export.copied" if result["status"] == "copied"
		else "base.ui.settlement_screen.export.copy_no_clipboard",
		{"rows": _i18n.format_int(rows.size())}
	))
	return result


## Export the full modeled settlement TSV atomically (`.tmp` sibling plus
## rename) to `path`, an injected directory target, or
## `user://exports/settlements.tsv`. Read-only: the export file is the only
## write. Refuses unavailable/empty/oversized stores before touching a file.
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
			"base.ui.settlement_screen.export.failed",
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
		"base.ui.settlement_screen.export.exported",
		{"rows": _i18n.format_int(rows.size()), "file": abs_path.get_file()}
	))
	return result


## Bound a11y text to the 120-character export limit; the status line keeps
## its own 160-character limit.
func _bounded(text: String) -> String:
	return _clip_to(text, A11Y_EXPORT_LIMIT)


func _clip_to(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > limit:
		return trimmed.substr(0, limit).strip_edges()
	return trimmed


# --- Rendering -------------------------------------------------------------

func _render_all() -> void:
	_title_label.text = _i18n.t("base.ui.settlement_screen.title")
	_render_authority()
	_help_label.text = _i18n.t(
		"base.ui.settlement_screen.help_connected" if _connected_mode else "base.ui.settlement_screen.help"
	)
	_rename_cancel.text = _i18n.t("base.ui.settlement_screen.rename.cancel")
	_rename_save.text = _i18n.t("base.ui.settlement_screen.rename.save")
	if _rename_open:
		_rename_title.text = _i18n.t(
			"base.ui.settlement_screen.rename.title",
			{"id": _i18n.format_int(_rename_target_id)}
		)
		_rename_count.text = _i18n.t(
			"base.ui.settlement_screen.rename.count",
			{"count": _i18n.format_int(_rename_edit.text.length())}
		)
	_render_list()
	_render_detail()
	_render_export_bar()
	_sync_export_bar()
	if _confirm_open:
		_render_confirm()
	_render_footer()
	if _picker_open:
		_render_picker()
	_refresh_accessibility()


## The authority mode is always visible. Connected also shows the server world
## checksum once a mutation response has carried one (`-` before that).
func _render_authority() -> void:
	if _connected_mode:
		_authority_label.text = _i18n.t(
			"base.ui.settlement_screen.authority",
			{"mode": _i18n.t("base.ui.settlement_screen.authority_connected")}
		)
		_world_checksum_label.text = _i18n.t(
			"base.ui.settlement_screen.world_checksum",
			{"checksum": _world_checksum if not _world_checksum.is_empty() else "-"}
		)
		return
	_authority_label.text = _i18n.t(
		"base.ui.settlement_screen.authority",
		{"mode": _i18n.t("base.ui.settlement_screen.authority_local")}
	)
	_world_checksum_label.text = ""


func _render_list() -> void:
	_syncing_list = true
	_list.clear()
	for row in _rows:
		_list.add_item(_row_text(row as Dictionary))
	if not _rows.is_empty() and _selected_index >= 0 and _selected_index < _rows.size():
		_list.select(_selected_index)
	else:
		_list.deselect_all()
	_syncing_list = false

	_page_prev.text = _i18n.t("base.ui.settlement_screen.paging.prev")
	_page_next.text = _i18n.t("base.ui.settlement_screen.paging.next")
	_page_prev.disabled = _page_index <= 0
	_page_next.disabled = not _has_more
	_page_label.text = _i18n.t(
		"base.ui.settlement_screen.page",
		{
			"page": _i18n.format_int(_page_index + 1),
			"pages": _i18n.format_int(_page_count()),
			"count": _i18n.format_int(_rows.size()),
			"total": _i18n.format_int(_matched),
		}
	)
	var remaining := maxi(0, _matched - mini(_matched, (_page_index + 1) * PAGE_SIZE))
	if remaining > 0:
		_more_label.text = _i18n.t(
			"base.ui.settlement_screen.footer_more",
			{"count": _i18n.format_int(remaining)}
		)
	else:
		_more_label.text = _i18n.t("base.ui.settlement_screen.footer_end")


func _render_detail() -> void:
	_clear_members()
	if _rows.is_empty() or _selected_index < 0 or _selected_index >= _rows.size():
		_detail_title.text = ""
		_detail_center.text = ""
		_detail_owner.text = ""
		_detail_tax.text = ""
		_detail_revision.text = ""
		_projection_label.text = ""
		_detail_police.text = ""
		_detail_crime.text = ""
		_clear_stale()
		_members_title.text = ""
		_detail_empty.text = _i18n.t("base.ui.settlement_screen.detail_empty")
		_detail_empty.visible = true
		if _focus_group == "detail" or _focus_group == "members":
			_focus_group = "rows" if not _rows.is_empty() else "header"
		if _error_code.is_empty() and _status_text.is_empty():
			_status_label.text = _i18n.t("base.ui.settlement_screen.empty")
		else:
			_status_label.text = _status_text
		_update_action_bar({})
		_sync_focus_ring()
		_refresh_accessibility()
		return
	_detail_empty.visible = false

	var settlement: Dictionary = _rows[_selected_index]
	var id := int(settlement.get("id", 0))
	var name := _display_name(settlement)
	var center := _center(settlement)
	var tax := clampi(int(settlement.get("tax_rate", 0)), 0, MAX_TAX_RATE)

	_detail_title.text = _i18n.t(
		"base.ui.settlement_screen.detail_title",
		{"name": name, "id": str(id)}
	)
	_detail_center.text = _i18n.t(
		"base.ui.settlement_screen.detail_center",
		{
			"x": _i18n.format_int(center[0]),
			"z": _i18n.format_int(center[1]),
			"radius": _i18n.format_int(int(settlement.get("radius_m", 0))),
		}
	)
	_detail_owner.text = _i18n.t(
		"base.ui.settlement_screen.owner_label",
		{"owner": _owner_text(settlement)}
	)
	_detail_tax.text = _i18n.t(
		"base.ui.settlement_screen.detail_tax",
		{"tax": _i18n.format_int(tax)}
	)
	_detail_revision.text = _i18n.t(
		"base.ui.settlement_screen.detail_revision",
		{"revision": _i18n.format_int(int(settlement.get("membership_revision", 0)))}
	)
	_projection_label.text = _projection_text(tax)
	_detail_police.text = _i18n.t(
		"base.ui.settlement_screen.crime.detail.police",
		{"value": _crime_police_value(id)}
	)
	_detail_crime.text = _i18n.t(
		"base.ui.settlement_screen.crime.detail.crime",
		{"value": _crime_crime_value(id)}
	)
	_render_stale()

	var members = settlement.get("members", [])
	var member_rows: Array = members if members is Array else []
	_members_title.text = _i18n.t(
		"base.ui.settlement_screen.detail_members",
		{"count": _i18n.format_int(_member_display_count(settlement, member_rows))}
	)
	var assignable := _assignable_members(settlement)
	var selection_valid := false
	for member in assignable:
		if int((member as Dictionary).get("player", 0)) == _selected_member:
			selection_valid = true
			break
	if not selection_valid:
		_selected_member = (
			int((assignable[0] as Dictionary).get("player", 0)) if not assignable.is_empty() else 0
		)
	var rendered := 0
	for member in assignable:
		var row: Dictionary = member
		var player := int(row.get("player", 0))
		var button := Button.new()
		button.flat = true
		button.focus_mode = Control.FOCUS_NONE
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var prefix := "▸ " if player == _selected_member else "  "
		button.text = prefix + _member_text(row)
		button.pressed.connect(_on_member_pressed.bind(player))
		_members_box.add_child(button)
		_member_buttons.append(button)
		rendered += 1
	if rendered == 0:
		var empty := Label.new()
		empty.text = _i18n.t("base.ui.settlement_screen.detail_no_members")
		empty.add_theme_color_override("font_color", MUTED_COLOR)
		_members_box.add_child(empty)
		if _focus_group == "members":
			_focus_group = "tax"
	else:
		_focus_member_index = _member_index_of(_selected_member, assignable)
	_update_action_bar(settlement)
	_status_label.text = _status_text
	_sync_focus_ring()
	_refresh_accessibility()


func _on_member_pressed(player: int) -> void:
	var members := _assignable_members(_current_record())
	_focus_group = "members"
	_focus_member_index = _member_index_of(player, members)
	_selected_member = player
	_reset_pending()
	_render_detail()
	_sync_focus_ring()


func _clear_members() -> void:
	_member_buttons.clear()
	for child in _members_box.get_children():
		_members_box.remove_child(child)
		child.free()


func _row_text(settlement: Dictionary) -> String:
	var members = settlement.get("members", [])
	var member_count := (members as Array).size() if members is Array else 0
	var text: String = _i18n.t(
		"base.ui.settlement_screen.row",
		{
			"name": _display_name(settlement),
			"id": str(int(settlement.get("id", 0))),
			"owner": _owner_text(settlement),
			"tax": _i18n.format_int(int(settlement.get("tax_rate", 0))),
			"revision": _i18n.format_int(int(settlement.get("membership_revision", 0))),
			"members": _i18n.format_int(member_count),
		}
	)
	var safety := _row_safety_text(int(settlement.get("id", 0)))
	if not safety.is_empty():
		text += "\n" + safety
	return text


func _display_name(settlement: Dictionary) -> String:
	var name := str(settlement.get("name", ""))
	if not name.is_empty():
		return name
	return _i18n.t(
		"base.ui.settlement.default_name",
		{"index": _i18n.format_int(int(settlement.get("id", 0)))}
	)


func _owner_text(settlement: Dictionary) -> String:
	if not bool(settlement.get("owned", false)):
		return _i18n.t("base.ui.settlement_screen.owner_unowned")
	var owner_id = settlement.get("owner_id")
	if owner_id == null:
		var legacy := str(settlement.get("owner", ""))
		if legacy.is_empty():
			return _i18n.t("base.ui.settlement_screen.owner_unowned")
		return legacy
	return _person_text(int(owner_id))


func _person_text(id: int) -> String:
	var name := str(_player_names.get(id, ""))
	if name.is_empty():
		return _i18n.t("base.ui.settlement_screen.person_unknown", {"id": str(id)})
	return _i18n.t("base.ui.settlement_screen.person", {"name": name, "id": str(id)})


func _member_text(member: Dictionary) -> String:
	var role := str(member.get("role", ""))
	return _i18n.t(
		"base.ui.settlement_screen.member",
		{
			"person": _person_text(int(member.get("player", 0))),
			"role": _role_text(role),
			"permissions": _permission_text(int(member.get("permissions", 0))),
		}
	)


func _role_text(role: String) -> String:
	if role.is_empty():
		return role
	var key := "base.ui.settlement_screen.role.%s" % role
	if _i18n.has_key(key, "en") or _i18n.has_key(key, "de"):
		return _i18n.t(key)
	return role


func _permission_text(bits: int) -> String:
	var tokens: Array[String] = []
	for entry in MEMBER_PERMISSION_KEYS:
		if (bits & int(entry[0])) != 0:
			tokens.append(_i18n.t(str(entry[1])))
	if tokens.is_empty():
		return _i18n.t("base.ui.settlement_screen.permissions_none")
	return ", ".join(tokens)


func _is_owner_row(settlement: Dictionary, member: Dictionary) -> bool:
	var owner_id = settlement.get("owner_id")
	return owner_id != null and int(member.get("player", 0)) == int(owner_id)


func _member_display_count(settlement: Dictionary, members: Array) -> int:
	var count := members.size()
	if _selected_has_owner_in_members(settlement, members):
		count -= 1
	return maxi(0, count)


func _selected_has_owner_in_members(settlement: Dictionary, members: Array) -> bool:
	for member in members:
		if member is Dictionary and _is_owner_row(settlement, member):
			return true
	return false


func _center(settlement: Dictionary) -> Array:
	var value = settlement.get("center", PackedInt32Array())
	if value is PackedInt32Array:
		if value.size() >= 2:
			return [value[0], value[1]]
		return [0, 0]
	if value is Array and value.size() >= 2:
		return [int(value[0]), int(value[1])]
	return [0, 0]


## D-039 preview. Stateless bridge helper; never mutates the store. Connected
## mode has no local editor state to preview from.
func _projection_text(rate: int) -> String:
	if _connected_mode:
		return _i18n.t("base.ui.settlement_screen.projection_connected")
	if _core == null:
		return _i18n.t(
			"base.ui.settlement_screen.projection_unavailable",
			{"code": "no_core"}
		)
	var result: Dictionary = _core.tax_projection(rate)
	if not bool(result.get("ok", false)):
		return _i18n.t(
			"base.ui.settlement_screen.projection_unavailable",
			{"code": str(result.get("error_code", "error"))}
		)
	return _i18n.t(
		"base.ui.settlement_screen.projection",
		{"multiplier": _i18n.format_float(float(result.get("combined_multiplier", 1.0)), 2)}
	)


func _show_unavailable(code: String) -> void:
	_error_code = code
	_status_error = true
	_status_text = ""
	_rows = []
	_matched = 0
	_selected_index = 0
	_selected_id = 0
	_reset_pending()
	_selected_member = 0
	_rename_open = false
	_rename_overlay.visible = false
	_rename_edit.release_focus()
	_modal_focus = MODAL_EDIT
	_picker_open = false
	_picker_overlay.visible = false
	_picker_rows = []
	_picker_focus_cancel = true
	_focus_group = "header"
	_list.clear()
	_page_label.text = ""
	_more_label.text = ""
	_help_label.text = ""
	_detail_title.text = ""
	_detail_center.text = ""
	_detail_owner.text = ""
	_detail_tax.text = ""
	_detail_revision.text = ""
	_projection_label.text = ""
	_members_title.text = ""
	_clear_members()
	_detail_empty.text = ""
	_detail_empty.visible = false
	_update_action_bar({})
	_status_label.text = _i18n.t(
		"base.ui.settlement_screen.unavailable",
		{"code": code}
	)
	_sync_export_bar()
	_sync_focus_ring()
	_refresh_accessibility()


# --- Smoke -----------------------------------------------------------------

func _run_smoke() -> void:
	var failures: Array[String] = []
	if _shared and _shared_core != null:
		_core = _shared_core
	else:
		_core = TownsmithCore.new()
	_seed = DEFAULT_SEED
	# Open a world layer first: the bridge player registry needs an open-store
	# seed before it will register names.
	_seed_fixture_settlements()
	_register_fixture_players()
	_refresh_player_names()
	_cursor_stack = [0]
	_page_index = 0
	_selected_id = 0
	_load_page(0)

	# Paging: 23 settlements at 8 per cursor page -> 8 / 8 / 7.
	_expect(_rows.size() == 8, "page1 size 8, got %d" % _rows.size(), failures)
	_expect(_page_count() == 3, "page count 3, got %d" % _page_count(), failures)
	_expect(_matched == 23, "matched 23, got %d" % _matched, failures)
	_expect(_has_more, "page1 has_more", failures)
	_page_down()
	_expect(_page_index == 1 and _rows.size() == 8, "page2 8 rows", failures)
	_page_down()
	_expect(_page_index == 2 and _rows.size() == 7, "page3 7 rows", failures)
	_expect(not _has_more, "page3 terminal", failures)
	_expect(int((_rows[0] as Dictionary).get("id", 0)) == 17, "page3 starts at 17", failures)
	_expect(int((_rows[6] as Dictionary).get("id", 0)) == 23, "page3 ends at 23", failures)

	# Page-local number selection: 7 on page 3 picks id 23; 8 is out of range.
	_select_page_number(7)
	_expect(_selected_id == 23, "number 7 selects id 23, got %d" % _selected_id, failures)
	_expect(_detail_title.text.contains("#23"), "detail shows #23", failures)
	_select_page_number(8)
	_expect(_selected_id == 23, "number 8 is a no-op on a 7-row page", failures)

	# Page-local selection resets to the first row of a fresh page.
	_page_up()
	_expect(_page_index == 1 and _selected_id == 9, "page up selects 9", failures)
	_page_up()
	_select_page_number(1)
	_expect(_page_index == 0 and _selected_id == 1, "page 1 row 1 is id 1", failures)

	# Owned detail: owner name/id, manager/builder/member roles, permission
	# tokens, and the unregistered member `#id` fallback.
	_select_page_number(2)
	_expect(_selected_id == 2, "row 2 selects settlement 2", failures)
	var en_detail := _detail_text()
	_expect(en_detail.contains("Mayor #7"), "owner name/id: %s" % en_detail, failures)
	_expect(en_detail.contains("Manager #11"), "manager name/id", failures)
	_expect(en_detail.contains("Builder #13"), "builder name/id", failures)
	_expect(en_detail.contains("Member #12"), "member name/id", failures)
	_expect(en_detail.contains("#9001"), "unregistered member id fallback", failures)
	_expect(en_detail.contains("build, manage, tax, members"), "permission tokens", failures)
	_expect(en_detail.contains("no permissions"), "no-permission token", failures)
	_expect(_projection_label.text.contains("x1.05"), "settlement 2 tax 5 projection", failures)

	# Owner fallback through a real claimed record with no registry name.
	_select_page_number(3)
	_expect(_selected_id == 3, "row 3 selects settlement 3", failures)
	_expect(_detail_owner.text.contains("#9002"), "unregistered owner fallback: %s" % _detail_owner.text, failures)

	# Unowned record on the last page.
	_page_down()
	_page_down()
	_select_page_number(7)
	_expect(_selected_id == 23, "unowned row is id 23", failures)
	_expect(_detail_owner.text.contains(_i18n.t("base.ui.settlement_screen.owner_unowned")), "unowned detail", failures)

	# D-039 preview values: 0%, 5%, 100%, invalid.
	var p0 := _projection_text(0)
	var p5 := _projection_text(5)
	var p100 := _projection_text(100)
	var pbad := _projection_text(MAX_TAX_RATE + 1)
	_expect(p0.contains("x1.00") and p0.contains("preview, D-039 proposed"), "projection 0: %s" % p0, failures)
	_expect(p5.contains("x1.05"), "projection 5: %s" % p5, failures)
	_expect(p100.contains("x2.00"), "projection 100: %s" % p100, failures)
	_expect(pbad.contains("tax.projection.rate_out_of_range"), "projection invalid: %s" % pbad, failures)

	# EN/DE key coverage with no `!base.ui.` leaks and localized role tokens.
	_load_page(0)
	_select_page_number(2)
	_expect(not _all_text().contains("!base.ui."), "EN key leak", failures)
	_switch_locale("de")
	var de_detail := _detail_text()
	_expect(not _all_text().contains("!base.ui."), "DE key leak", failures)
	_expect(_title_label.text == "Siedlungen", "DE title", failures)
	_expect(de_detail.contains("Eigentümer: Mayor #7"), "DE owner: %s" % de_detail, failures)
	_expect(de_detail.contains("Manager #11 · Verwalter"), "DE manager role", failures)
	_expect(de_detail.contains("bauen, verwalten, Steuern, Mitglieder"), "DE permissions", failures)
	_expect(de_detail.contains("Prognostizierter lokaler Multiplikator: x1,05"), "DE projection", failures)
	_switch_locale("en")

	# Focus model: fixed groups, Tab/Shift+Tab, arrows/Home/End, page keys,
	# Enter activation, modal trap and focus return.
	_focus_group = "header"
	_expect(focus_snapshot().get("group") == "header", "initial focus header", failures)
	_smoke_press(KEY_TAB)
	_expect(focus_snapshot().get("group") == "paging", "tab -> paging", failures)
	_smoke_press(KEY_TAB)
	_expect(focus_snapshot().get("group") == "rows", "tab -> rows", failures)
	_smoke_press(KEY_TAB, true)
	_expect(focus_snapshot().get("group") == "paging", "shift+tab -> paging", failures)
	_smoke_press(KEY_TAB)
	_select_page_number(1)
	_smoke_press(KEY_DOWN)
	_expect(_selected_id == 2, "arrow down selects 2, got %d" % _selected_id, failures)
	_smoke_press(KEY_END)
	_expect(_selected_id == 8, "end selects 8, got %d" % _selected_id, failures)
	_smoke_press(KEY_HOME)
	_expect(_selected_id == 1, "home selects 1, got %d" % _selected_id, failures)
	_smoke_press(KEY_PAGEDOWN)
	_expect(_page_index == 1 and _focus_group == "rows", "pagedown pages rows", failures)
	_smoke_press(KEY_ENTER)
	_expect(_focus_group == "detail", "enter row -> detail, got %s" % _focus_group, failures)
	_open_rename()
	_expect(bool(focus_snapshot().get("has_modal")), "rename opens modal", failures)
	_smoke_press(KEY_TAB)
	_expect(focus_snapshot().get("focus") == "rename.cancel", "modal tab -> cancel", failures)
	_smoke_press(KEY_ESCAPE)
	_expect(not bool(focus_snapshot().get("has_modal")), "esc closes modal", failures)
	_expect(_focus_group == "detail", "esc returns to opener, got %s" % _focus_group, failures)

	# Write surface: claim the unowned record, rename, tax, invite, role,
	# remove, transfer, release, then exercise two rejections.
	_load_page(0)
	_page_down()
	_page_down()
	_select_page_number(7)
	_claim_selected()
	_open_rename()
	_rename_edit.text = ""
	_save_rename()
	_rename_edit.text = "Harbour 23"
	_save_rename()
	_tax_selected()
	_invite_selected()
	_cycle_role()
	_remove_selected()
	_remove_selected()
	_transfer_selected()
	_transfer_selected()
	_release_selected()
	_release_selected()

	# Rejection paths: claim an owned record, then try to remove its owner.
	_load_page(0)
	_select_page_number(2)
	_claim_selected()
	var owner_record := _current_record()
	_attempt_remove_member(owner_record, int(owner_record.get("owner_id", 0)))

	# Gamepad navigation: same focus state as the keyboard, no store mutation.
	_load_page(0)
	_select_page_number(1)
	_focus_group = "rows"
	_clear_gamepad_modality()
	_expect_pad(_footer_label.visible, "footer stays visible in keyboard mode", failures)
	_expect_pad(_rename_hint.text.is_empty(), "modal hint is empty while closed", failures)
	_expect_pad(
		gamepad_footer() == _i18n.t("base.ui.settlement_screen.footer.keyboard"),
		"keyboard footer text: %s" % gamepad_footer(), failures
	)
	var pad := gamepad_action("ui_down")
	_expect_pad(_selected_id == 2, "gamepad down selects next row, got %d" % _selected_id, failures)
	_expect_pad(_focus_group == "rows", "gamepad down keeps row group", failures)
	_expect_pad(bool(pad.get("active", false)), "gamepad marks modality active", failures)
	_expect_pad(str(pad.get("last_action", "")) == "ui_down", "gamepad records last action", failures)
	_expect_pad(gamepad_footer() == _footer_label.text, "footer label drives the text", failures)
	_expect_pad(gamepad_footer().contains("ui_accept"), "footer shows ui_accept: %s" % gamepad_footer(), failures)
	_expect_pad(gamepad_footer().contains("ui_cancel"), "footer shows ui_cancel", failures)
	_expect_pad(
		gamepad_footer().contains("ui_accept=%s" % _action_glyph("ui_accept")),
		"footer shows the accept binding: %s" % gamepad_footer(), failures
	)
	pad = gamepad_action("ui_up")
	_expect_pad(_selected_id == 1, "gamepad up returns to the first row", failures)
	pad = gamepad_action("ui_up")
	_expect_pad(_focus_group == "paging", "gamepad up at the row edge enters paging", failures)
	pad = gamepad_action("ui_down")
	_expect_pad(_focus_group == "paging" and _focus_paging == 1, "gamepad down moves paging focus", failures)
	pad = gamepad_action("ui_down")
	_expect_pad(_focus_group == "rows", "gamepad down at the paging edge enters rows", failures)
	pad = gamepad_action("ui_accept")
	_expect_pad(_focus_group == "detail", "gamepad accept opens detail", failures)
	pad = gamepad_action("ui_accept")
	_expect_pad(_focus_group == "members" or _focus_group == "tax", "gamepad accept advances detail", failures)
	pad = gamepad_action("ui_cancel")
	_expect_pad(_focus_group == "rows", "gamepad cancel returns to rows", failures)
	pad = gamepad_action("ui_cancel")
	_expect_pad(_selected_id == 0, "gamepad cancel clears the selection", failures)
	_focus_group = "rows"
	_select_page_number(2)
	_open_rename()
	_expect_pad(_rename_open, "gamepad modal opens", failures)
	_expect_pad(_virtual_keyboard_requests > 0, "gamepad rename requests the virtual keyboard", failures)
	_expect_pad(_rename_hint.text == gamepad_footer(), "modal repeats the footer line", failures)
	_expect_pad(
		gamepad_footer() == _i18n.t(
			"base.ui.settlement_screen.footer.rename",
			{
				"bindings": _bindings_text(["ui_accept", "ui_cancel"]),
				"save": _i18n.t("base.ui.settlement_screen.rename.save"),
			}
		),
		"modal footer text: %s" % gamepad_footer(), failures
	)
	_expect_pad(
		gamepad_footer().contains(_i18n.t("base.ui.settlement_screen.rename.save")),
		"modal footer names the commit", failures
	)
	_expect_pad(
		gamepad_footer().to_lower().contains("virtual keyboard"),
		"modal footer names the virtual keyboard: %s" % gamepad_footer(), failures
	)
	pad = gamepad_action("ui_down")
	_expect_pad(_modal_focus == MODAL_CANCEL, "gamepad modal down moves to cancel", failures)
	pad = gamepad_action("ui_accept")
	_expect_pad(not _rename_open, "gamepad accept closes the modal", failures)
	_expect_pad(_virtual_keyboard_clears > 0, "gamepad modal clears the virtual keyboard", failures)
	_expect_pad(_rename_hint.text.is_empty(), "modal hint clears with the modal", failures)
	_expect_pad(
		gamepad_footer() == _i18n.t(
			"base.ui.settlement_screen.footer.gamepad",
			{"bindings": _bindings_text(GAMEPAD_ACTIONS)}
		),
		"footer returns to the gamepad line", failures
	)
	# A keyboard event clears the modality and the footer follows it back.
	_smoke_press(KEY_TAB)
	_expect_pad(not _gamepad_active, "keyboard clears the gamepad modality", failures)
	_expect_pad(
		gamepad_footer() == _i18n.t("base.ui.settlement_screen.footer.keyboard"),
		"footer reverts to the keyboard line", failures
	)
	_expect_pad(not gamepad_footer().contains("ui_accept"), "keyboard footer has no pad bindings", failures)
	_switch_locale("de")
	_expect_pad(_footer_label.visible, "footer stays visible after a locale switch", failures)
	_expect_pad(
		gamepad_footer() == _i18n.t("base.ui.settlement_screen.footer.keyboard"),
		"DE keyboard footer text", failures
	)
	_expect_pad(not gamepad_footer().contains("!base.ui."), "DE footer key leak", failures)
	_expect_pad(gamepad_footer().begins_with("Tastatur:"), "DE footer prefix: %s" % gamepad_footer(), failures)
	pad = gamepad_action("ui_cancel")
	_expect_pad(
		gamepad_footer().begins_with("Gamepad: ui_up=") and gamepad_footer().contains("ui_accept="),
		"DE gamepad footer text: %s" % gamepad_footer(), failures
	)
	_switch_locale("en")
	var last_action := str(gamepad_snapshot().get("last_action", ""))
	pad = gamepad_action("bogus")
	_expect_pad(str(pad.get("last_action", "")) == last_action, "unknown gamepad action is ignored", failures)

	_run_a11y_checks(failures, false)
	_run_confirm_checks(failures)
	_run_stale_checks(failures)
	print("SETTLEMENT_SCREEN_GAMEPAD status=ok checks=%d" % _gamepad_checks)
	print("SETTLEMENT_SCREEN_FOCUS group=rows tab=paging shift=ok arrows=ok modal=trap esc=detail")
	print("SETTLEMENT_SCREEN_PAGES sizes=8/8/7 selected_last=23")
	print("SETTLEMENT_SCREEN_NAMES owner=Mayor#7 manager=Manager#11 builder=Builder#13 member=Member#12 fallback=#9001 owner_fallback=#9002")
	print("SETTLEMENT_SCREEN_PROJECTION tax0=x1.00 tax5=x1.05 tax100=x2.00 invalid=tax.projection.rate_out_of_range")
	print("SETTLEMENT_SCREEN_LOCALE en=ok de=ok")

	if failures.is_empty():
		print(
			"SETTLEMENT_SCREEN status=ok pages=%d settlements=%d selected=%d actions=%d accepted=%d rejected=%d checksum=%s"
			% [_page_count(), _matched, _selected_id, _action_count, _accepted_count, _rejected_count, _checksum]
		)
		get_tree().quit(0)
	else:
		print("SETTLEMENT_SCREEN status=failed reason=%s" % failures[0])
		for failure in failures:
			print("SETTLEMENT_SCREEN_FAIL %s" % failure)
		get_tree().quit(1)


## Export smoke: the full modeled settlement set through the read-only
## Copy / Export TSV pair. Deterministic; every group maps to one marker flag.
func _run_export_smoke() -> void:
	_core = TownsmithCore.new()
	_seed = DEFAULT_SEED
	_seed_fixture_settlements()
	_register_fixture_players()
	_refresh_player_names()
	_cursor_stack = [0]
	_page_index = 0
	_selected_id = 0
	_load_page(0)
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
	var base := OS.get_user_data_dir().path_join("settlement_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	set_export_dir(base.path_join("default"))

	# --- full modeled set: ascending id, page/selection independent --------
	var rows := export_rows()
	_export_expect(
		"full", rows.size() == FIXTURE_SETTLEMENT_COUNT, "count=%d" % rows.size()
	)
	var ids: Array = []
	for row in rows:
		ids.append(str((row as Array)[0]))
	var expected_ids: Array = []
	for index in range(1, FIXTURE_SETTLEMENT_COUNT + 1):
		expected_ids.append(str(index))
	_export_expect("full", ids == expected_ids, "id_order")
	var full_text := export_text()
	_export_expect(
		"full",
		full_text.begins_with("# ") and full_text.ends_with("\n")
			and full_text.contains("\tMissing\n"),
		"text_shape"
	)
	_page_down()
	_page_down()
	_select_page_number(7)
	_export_expect(
		"full",
		JSON.stringify(export_rows()) == JSON.stringify(rows),
		"page_independent"
	)
	_clear_row_selection()
	_export_expect(
		"full",
		JSON.stringify(export_rows()) == JSON.stringify(rows),
		"selection_independent"
	)
	_load_page(0)
	var row2: Array = rows[1]
	_export_expect(
		"full",
		str(row2[0]) == "2" and str(row2[1]) == "Smoke 02"
			and str(row2[2]) == "Mayor #7" and str(row2[3]) == "7",
		"row2_identity"
	)
	_export_expect(
		"full",
		str(row2[4]) == _i18n.t("base.ui.settlement_screen.export.value.yes")
			and str(row2[5]) == "5"
			and str(row2[6]).contains("Manager #11")
			and str(row2[6]).contains("Builder #13")
			and str(row2[6]).contains("#9001"),
		"row2_members"
	)
	_export_expect(
		"full",
		str(row2[7]) == "5" and str(row2[8]) == "5" and str(row2[9]) == "272"
			and str(row2[10]) == "4,096" and str(row2[11]) == "0"
			and str(row2[12]).length() == 16,
		"row2_values"
	)

	# --- absent fields: `—` plus localized reasons --------------------------
	var row23: Array = rows[22]
	_export_expect(
		"absent",
		str(row23[2]) == _i18n.t("base.ui.settlement_screen.owner_unowned")
			and str(row23[3]) == NOT_AVAILABLE
			and str(row23[5]) == "0"
			and str(row23[6]) == NOT_AVAILABLE,
		"unowned_cells"
	)
	var missing23 := str(row23[13])
	_export_expect(
		"absent",
		missing23.contains(
			_i18n.t("base.ui.settlement_screen.export.reason.owner_id")
		)
			and missing23.contains(
				_i18n.t("base.ui.settlement_screen.export.reason.roles")
			),
		"unowned_reasons"
	)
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
		"id", "name", "owner_id", "owned", "members", "roles", "tax_rate",
		"revision", "radius", "center", "checksum",
	]:
		if not blank_missing.contains(
			_i18n.t("base.ui.settlement_screen.export.reason.%s" % reason)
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
		"id": 5, "name": "A\tB\"C\\D\nE", "owned": false, "members": [],
		"center": [1, 2], "tax_rate": 0, "radius_m": 1,
		"membership_revision": 0, "membership_checksum": "abc",
	})
	var special_table := format_tsv(export_columns(), [special_row])
	_export_expect(
		"escape",
		special_table.contains("\"A\tB\"\"C\\D") and special_table.ends_with("\n"),
		"formatted_cell"
	)

	# --- empty / unavailable refusals --------------------------------------
	var seeded_core = _core
	_core = TownsmithCore.new()
	_load_page(0)
	_export_expect(
		"empty",
		_matched == 0 and not _export_available() and not export_bar_visible(),
		"empty_state"
	)
	var empty_copy := copy_settlements()
	var empty_export := export_settlements(base.path_join("empty.tsv"))
	_export_expect(
		"empty",
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_export.get("status", "")) == "empty"
			and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty_refusal"
	)
	_core = seeded_core
	_load_page(0)
	_show_unavailable("no_core")
	_export_expect("empty", not _export_available(), "unavailable_state")
	var unavailable_copy := copy_settlements()
	var unavailable_export := export_settlements(base.path_join("unavailable.tsv"))
	_export_expect(
		"empty",
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"unavailable_refusal"
	)
	_error_code = ""
	_load_page(0)

	# --- copy: exact text, clipboard seam, non-mutating ---------------------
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
			and int(copied.get("rows", 0)) == FIXTURE_SETTLEMENT_COUNT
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
	var target := base.path_join("out").path_join("settlements.tsv")
	var export_before := export_requests()
	var exported := export_settlements(target)
	_export_expect(
		"export",
		bool(exported.get("ok", false))
			and bool(exported.get("written", false))
			and int(exported.get("rows", 0)) == FIXTURE_SETTLEMENT_COUNT
			and int(exported.get("bytes", 0)) == text_before.to_utf8_buffer().size()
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
			and str(dir_result.get("file", "")) == dir_target.path_join("settlements.tsv")
			and FileAccess.get_file_as_string(
				dir_target.path_join("settlements.tsv")
			) == text_before,
		"dir_target"
	)
	var default_path := base.path_join("default").path_join("settlements.tsv")
	var default_result := export_settlements()
	_export_expect(
		"export",
		bool(default_result.get("ok", false))
			and FileAccess.file_exists(default_path)
			and export_filename() == "settlements.tsv"
			and export_path() == base.path_join("default").path_join("settlements.tsv"),
		"default_path"
	)

	# --- bounds and IO failure never clobber the final file ----------------
	set_export_bounds(FIXTURE_SETTLEMENT_COUNT - 1, 0)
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
	var failure_target := blocked_parent.path_join("settlements.tsv")
	var failed := export_settlements(failure_target)
	_export_expect(
		"bounds",
		str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and not FileAccess.file_exists(failure_target),
		"io_failure"
	)
	_export_expect(
		"bounds", _status_text.length() <= A11Y_STATUS_LIMIT, "status_bounded"
	)

	# --- focus ring: Tab order, Enter/Space/A, click, pad -------------------
	_focus_group = "actions"
	_smoke_press(KEY_TAB)
	_export_expect(
		"focus",
		_focus_group == "export" and _focus_target() == _copy_button
			and _focus_name() == "export:copy",
		"tab_enters_pair"
	)
	_smoke_press(KEY_TAB)
	_export_expect("focus", _focus_group == "header", "tab_leaves_pair")
	_focus_group = "export"
	_focus_export = 0
	var enter_copy := copy_requests()
	_smoke_press(KEY_ENTER)
	_export_expect("focus", copy_requests() == enter_copy + 1, "enter_copy")
	var space_copy := copy_requests()
	_smoke_press(KEY_SPACE)
	_export_expect("focus", copy_requests() == space_copy + 1, "space_copy")
	var a_copy := copy_requests()
	_smoke_press(KEY_A)
	_export_expect("focus", copy_requests() == a_copy + 1, "a_copy")
	_smoke_press(KEY_RIGHT)
	_export_expect("focus", _focus_export == 1, "right_export")
	var enter_export := export_requests()
	_smoke_press(KEY_ENTER)
	_export_expect("focus", export_requests() == enter_export + 1, "enter_export")
	var click_copy := copy_requests()
	_copy_button.pressed.emit()
	_export_expect(
		"focus", copy_requests() == click_copy + 1, "click_copy"
	)
	_focus_group = "export"
	_focus_export = 0
	var pad_right := gamepad_action("ui_right")
	_export_expect(
		"pad",
		_focus_export == 1 and bool(pad_right.get("active", false)),
		"pad_right"
	)
	var pad_export := export_requests()
	gamepad_action("ui_accept")
	_export_expect("pad", export_requests() == pad_export + 1, "pad_accept_export")
	gamepad_action("ui_left")
	_export_expect("pad", _focus_export == 0, "pad_left")
	var pad_copy := copy_requests()
	gamepad_action("ui_accept")
	_export_expect("pad", copy_requests() == pad_copy + 1, "pad_accept_copy")

	# --- i18n: DE labels/columns/reasons and pseudo bounds -----------------
	var en_copy_label := _copy_button.text
	var en_export_label := _export_button.text
	var en_columns := export_columns()
	_switch_locale("de")
	var de_copy_label := _copy_button.text
	var de_export_label := _export_button.text
	var de_columns := export_columns()
	_export_expect(
		"i18n",
		de_copy_label == "Kopieren" and de_export_label == "TSV exportieren"
			and de_copy_label != en_copy_label
			and de_export_label != en_export_label
			and str(de_columns[1]) == "Name"
			and str(de_columns[7]) == "Steuersatz"
			and str(de_columns[13]) == "Fehlend"
			and de_columns != en_columns
			and not _all_text().contains("!base.ui."),
		"de_labels_columns"
	)
	var de_blank: Array = export_row({})
	var de_missing := str(de_blank[EXPORT_COLUMN_COUNT - 1])
	_export_expect(
		"i18n",
		de_missing.contains("Eigentümer-ID nicht verfügbar")
			and de_missing.contains("Zentrum nicht verfügbar")
			and not de_missing.contains("unavailable"),
		"de_reasons"
	)
	_switch_locale("en")
	var pseudo_table := {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.settlement_screen.export."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	_i18n.set_override_table(pseudo_table)
	_render_all()
	copy_settlements()
	var pseudo_names: Array = [
		_copy_button.accessibility_name,
		_copy_button.accessibility_description,
		_export_button.accessibility_name,
		_export_button.accessibility_description,
		_export_bar.accessibility_name,
		_export_bar.accessibility_description,
		_last_announcement,
	]
	var pseudo_bounded := true
	for text in pseudo_names:
		if str(text).length() > A11Y_EXPORT_LIMIT:
			pseudo_bounded = false
		if str(text).contains("!base.ui."):
			pseudo_bounded = false
	_export_expect("i18n", pseudo_bounded, "pseudo_bounds")
	_i18n.set_override_table({})
	_switch_locale("en")

	# --- read-only: no settlement, store, page, selection, or save write ---
	_load_page(0)
	var store_before := str(_core.settlements_page(0, 1).get("checksum", ""))
	var world_before := str(_core.world_placement_checksum())
	var rows_before := JSON.stringify(_rows)
	var stack_before := _cursor_stack.duplicate()
	var page_before := _page_index
	var selected_before := _selected_id
	copy_settlements()
	export_settlements(target)
	var store_after := str(_core.settlements_page(0, 1).get("checksum", ""))
	var world_after := str(_core.world_placement_checksum())
	_export_expect(
		"readonly",
		store_before == store_after and not store_before.is_empty()
			and world_before == world_after
			and JSON.stringify(_rows) == rows_before
			and _cursor_stack == stack_before
			and _page_index == page_before
			and _selected_id == selected_before,
		"unchanged_state"
	)

	# --- reduced motion: instant under the setting, capped tween otherwise -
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

	_remove_tree(base)
	_report_export()


func _export_expect(group: String, condition: bool, label: String) -> void:
	_export_checks += 1
	if condition:
		return
	_export_flags[group] = false
	_export_failures.append("%s.%s" % [group, label])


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
	print("SETTLEMENT_SCREEN_EXPORT status=%s checks=%d %s" % [
		"ok" if _export_failures.is_empty() else "failed",
		_export_checks,
		" ".join(parts),
	])
	if _export_failures.is_empty():
		get_tree().quit(0)
		return
	for failure in _export_failures:
		print("SETTLEMENT_SCREEN_EXPORT_FAIL %s" % failure)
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


## Connected smoke: one fresh server, one Mayor session. Founds the
## deterministic `Harbor` fixture, reads page 1 and `player_list`, renames,
## changes tax, proves a stale revision rejects without touching the cache, and
## proves a local-only action sends nothing. Prints one marker.
func _run_connected_smoke() -> void:
	var failures: Array[String] = []
	_net = SettlementScreenNet.new()
	var opened: Dictionary = _net.open(_host, _port, _player_name)
	if not bool(opened.get("ok", false)):
		failures.append("connect %s" % str(opened.get("error_code", "connect_failed")))
		_connected_smoke_fail(failures)
		return

	var found_response: Dictionary = _net.request({
		"type": "found_settlement",
		"name": CONNECTED_FOUND_NAME,
		"x": 0,
		"z": 0,
		"radius_m": CONNECTED_FOUND_RADIUS_M,
	})
	_expect(bool(found_response.get("ok", false)), "found accepted", failures)
	if not bool(found_response.get("ok", false)):
		_connected_smoke_fail(failures)
		return
	var found_message: Dictionary = found_response.get("message", {})
	_expect(str(found_message.get("type", "")) == "settlement_found", "found response", failures)
	var found_record = found_message.get("settlement", {})
	_expect(found_record is Dictionary, "found record", failures)
	if not (found_record is Dictionary):
		_connected_smoke_fail(failures)
		return
	var settlement_id := int((found_record as Dictionary).get("id", 0))
	_expect(settlement_id > 0, "found id", failures)
	_world_checksum = str(found_message.get("world_checksum", ""))
	_expect(_is_hex16(_world_checksum), "found world checksum %s" % _world_checksum, failures)

	_refresh_player_names()
	_load_page(0)
	_expect(_matched == 1, "matched 1, got %d" % _matched, failures)
	_expect(_rows.size() == 1, "page rows 1, got %d" % _rows.size(), failures)
	if _rows.is_empty():
		_connected_smoke_fail(failures)
		return
	var record := _current_record()
	_expect(_record_id(record) == settlement_id, "selected founded id", failures)
	_expect(str(record.get("name", "")) == CONNECTED_FOUND_NAME, "listed name", failures)
	_expect(_player_names.size() == 1, "players 1, got %d" % _player_names.size(), failures)
	var owner_id := int(record.get("owner_id", 0))
	_expect(_player_names.has(owner_id), "owner name cached", failures)
	var owner_name := str(_player_names.get(owner_id, ""))
	_expect(not owner_name.is_empty(), "owner name non-empty", failures)
	_expect(
		_detail_owner.text.contains(owner_name),
		"detail resolves owner name: %s" % _detail_owner.text,
		failures
	)
	_expect(
		_authority_label.text.contains(_i18n.t("base.ui.settlement_screen.authority_connected")),
		"authority Connected: %s" % _authority_label.text,
		failures
	)
	_expect(
		_world_checksum_label.text.contains(_world_checksum),
		"world checksum shown: %s" % _world_checksum_label.text,
		failures
	)
	_expect(_is_hex16(_checksum), "list checksum %s" % _checksum, failures)

	# Rename: the modal opens from the selected page record, Save re-reads and
	# sends that fresh revision. Success refreshes the page in place.
	_open_rename()
	_expect(_rename_open, "rename modal open", failures)
	if _rename_open:
		_rename_edit.text = CONNECTED_RENAMED_NAME
		_save_rename()
	var rename_ok := (
		not _rename_open
		and not _rows.is_empty()
		and str(_current_record().get("name", "")) == CONNECTED_RENAMED_NAME
	)
	_expect(rename_ok, "rename refreshed the page", failures)
	_expect(_detail_title.text.contains(CONNECTED_RENAMED_NAME), "detail renamed", failures)

	# Tax: fresh read, then `settlement_set_tax`; 0% steps to 5%.
	_tax_selected()
	var tax_ok := not _rows.is_empty() and int(_current_record().get("tax_rate", -1)) == 5
	_expect(tax_ok, "tax stepped to 5", failures)
	_expect(_detail_tax.text.contains("5"), "detail tax 5", failures)

	# Rejection: a deliberately stale revision returns the stable code, and
	# the cached row and world checksum stay exactly as they were.
	var before_name := str(_current_record().get("name", ""))
	var before_checksum := _world_checksum
	var before_list_checksum := _checksum
	var stale: Dictionary = _net.request({
		"type": "settlement_rename",
		"settlement_id": settlement_id,
		"name": "Stale Harbor",
		"expected_revision": _revision(_current_record()) + 1,
	})
	_expect(not bool(stale.get("ok", false)), "stale rename rejected", failures)
	_expect(
		str(stale.get("error_code", "")) == "settlement.revision_conflict",
		"stale code %s" % str(stale.get("error_code", "")),
		failures
	)
	_expect(str(_current_record().get("name", "")) == before_name, "cache unchanged after reject", failures)
	_expect(_world_checksum == before_checksum, "world checksum unchanged after reject", failures)
	_expect(_checksum == before_list_checksum, "list checksum unchanged after reject", failures)

	# Register a second player so invite/transfer targets resolve.
	var seed_net := SettlementScreenNet.new()
	var seed_open: Dictionary = seed_net.open(_host, _port, CONNECTED_SEED_PLAYER)
	_expect(bool(seed_open.get("ok", false)), "seed player open", failures)
	seed_net.close()
	_refresh_player_names()
	_expect(_player_names.size() == 2, "players 2, got %d" % _player_names.size(), failures)

	# Roster picker: open from the invite action, prove default focus is Cancel
	# and self is excluded, cancel with Esc, reopen and select the other player.
	_focus_action_control("invite")
	_on_action_pressed("invite")
	var pick := picker_snapshot()
	_expect_pick(bool(pick.get("open", false)), "picker opens from invite", failures)
	_expect_pick(str(pick.get("focus", "")) == "cancel", "picker defaults to Cancel", failures)
	_expect_pick(int(pick.get("rows", 0)) == 1, "picker excludes self, got %d rows" % int(pick.get("rows", 0)), failures)
	_expect_pick(_picker_rows.size() == 1, "picker row count", failures)
	if _picker_rows.size() == 1:
		_expect_pick(int((_picker_rows[0] as Dictionary).get("id", 0)) == 2, "picker row is player 2", failures)
	_picker_checks += 1
	_smoke_press(KEY_ESCAPE)
	_expect_pick(not _picker_open, "esc closes the picker", failures)
	_expect_pick(_focus_group == "actions" and _focus_name() == "actions:invite", "esc restores action focus", failures)

	_on_action_pressed("invite")
	_expect_pick(_picker_open and _picker_focus_cancel, "reopened picker defaults to Cancel", failures)
	_smoke_press(KEY_DOWN)
	_expect_pick(not _picker_focus_cancel, "down focuses a row", failures)
	var before_actions := _action_count
	_smoke_press(KEY_ENTER)
	_expect_pick(not _picker_open, "enter selects and closes the picker", failures)
	_expect(_action_count == before_actions + 1, "invite counted", failures)
	var member := _selected_member_record(_current_record())
	_expect(int(member.get("player", 0)) == 2, "member 2 invited", failures)
	var revision_after_invite := _revision(_current_record())

	_selected_member = 2
	_cycle_role()
	_expect(
		str(_selected_member_record(_current_record()).get("role", "")) == "builder",
		"role promoted to builder",
		failures
	)
	_cycle_role()
	_expect(
		str(_selected_member_record(_current_record()).get("role", "")) == "manager",
		"role promoted to manager",
		failures
	)

	_pending_remove_id = 0
	_pending_remove_player = 0
	_remove_selected()
	_remove_selected()
	_expect(
		_selected_member_record(_current_record()).is_empty(),
		"member 2 removed",
		failures
	)

	_on_action_pressed("invite")
	_expect_pick(_picker_open, "reinvite picker opens", failures)
	_smoke_press(KEY_DOWN)
	_smoke_press(KEY_ENTER)
	_expect(int(_selected_member_record(_current_record()).get("player", 0)) == 2, "member 2 re-invited", failures)

	var transfer_before := _action_count
	_on_action_pressed("transfer")
	var transfer_pick := picker_snapshot()
	_expect_pick(bool(transfer_pick.get("open", false)), "transfer picker opens", failures)
	_expect_pick(int(transfer_pick.get("rows", 0)) == 1, "transfer excludes self and owner", failures)
	_expect_pick(str(transfer_pick.get("focus", "")) == "cancel", "transfer defaults to Cancel", failures)
	if _picker_rows.size() == 1:
		_expect_pick(int((_picker_rows[0] as Dictionary).get("id", 0)) == 2, "transfer row is player 2", failures)
	_smoke_press(KEY_DOWN)
	_smoke_press(KEY_ENTER)
	_expect_pick(not _picker_open, "transfer selection closes the picker", failures)
	if _confirm_open:
		_transfer_selected()
	_expect(_action_count == transfer_before + 1, "transfer counted", failures)
	_expect(int(_current_record().get("owner_id", 0)) == 2, "ownership transferred to 2", failures)
	_expect(
		_revision(_current_record()) > revision_after_invite,
		"revision advanced through mutations",
		failures
	)

	# Mayor cannot release; the server rejection is surfaced, not bypassed.
	_pending_release_id = 0
	var rejected_before := _rejected_count
	_release_selected()
	_release_selected()
	_expect(_rejected_count > rejected_before, "Mayor release rejected", failures)
	_expect(not _all_text().contains("!base.ui."), "EN key leak", failures)

	_switch_locale("de")
	_expect(not _all_text().contains("!base.ui."), "DE key leak", failures)
	_expect(
		_authority_label.text.contains(_i18n.t("base.ui.settlement_screen.authority_connected")),
		"DE authority Connected",
		failures
	)
	_switch_locale("en")

	_run_a11y_checks(failures, true)
	_run_confirm_checks(failures)
	print("SETTLEMENT_SCREEN_CONNECTED_READ settles=%d players=%d owner=%s checksum=%s" % [
		_matched,
		_player_names.size(),
		owner_name,
		_checksum,
	])
	if not failures.is_empty():
		_connected_smoke_fail(failures)
		return
	print("SETTLEMENT_SCREEN_ROSTER status=ok checks=%d" % _picker_checks)
	print(
		"SETTLEMENT_SCREEN_CONNECTED status=ok settlements=%d players=%d rename=%d tax=%d actions=%d accepted=%d rejected=%d checksum=%s"
		% [
			_matched,
			_player_names.size(),
			1 if rename_ok else 0,
			1 if tax_ok else 0,
			_action_count,
			_accepted_count,
			_rejected_count,
			_world_checksum,
		]
	)
	_net.close()
	get_tree().quit(0)


## Re-read the current page and names after the host world changes.
func refresh() -> void:
	if _connected_mode:
		_load_page(_page_index)
		return
	if _core == null:
		return
	_refresh_player_names()
	_load_page(_page_index)


## Select a settlement by id when it is on the current page.
func focus_settlement(id: int) -> bool:
	if id <= 0:
		return false
	for index in _rows.size():
		if _record_id(_rows[index]) == id:
			_selected_index = index
			_selected_id = id
			_syncing_list = true
			_list.select(index)
			_syncing_list = false
			_sync_focus_ring()
			_render_detail()
			return true
	return false


## Host-visible state for the smoke and embedding tests.
func embed_snapshot() -> Dictionary:
	return {
		"ok": _core != null,
		"shared": _shared,
		"seed": _seed,
		"page": _page_index,
		"selected_id": _selected_id,
		"rows": _rows.size(),
		"matched": _matched,
		"checksum": _checksum,
	}


## Hide/reset the screen when the host closes the overlay.
func on_hidden() -> void:
	_reset_pending()
	_rename_open = false
	_picker_open = false
	_sync_virtual_keyboard(false)
	_gamepad_active = false
	if _rename_overlay != null:
		_rename_overlay.visible = false
	if _picker_overlay != null:
		_picker_overlay.visible = false
	_status_text = ""
	_focus_group = "header"
	_sync_focus_ring()


func _exit_tree() -> void:
	# Never free the host's core; only drop the local reference.
	_core = null
	_shared_core = null


func _connected_smoke_fail(failures: Array) -> void:
	if _net != null:
		_net.close()
	print(
		"SETTLEMENT_SCREEN_CONNECTED status=failed reason=%s"
		% (str(failures[0]) if not failures.is_empty() else "unknown")
	)
	for failure in failures:
		print("SETTLEMENT_SCREEN_FAIL %s" % failure)
	get_tree().quit(1)


func _is_hex16(value: String) -> bool:
	if value.length() != 16:
		return false
	for index in range(value.length()):
		var character := value[index]
		if not (
			(character >= "0" and character <= "9")
			or (character >= "a" and character <= "f")
		):
			return false
	return true


func _register_fixture_players() -> void:
	for id in range(1, FIXTURE_PLAYER_MAX_ID + 1):
		var name := str(FIXTURE_PLAYER_NAMES.get(id, "Player %d" % id))
		_core.players_register(name)


func _seed_fixture_settlements() -> void:
	for i in range(1, FIXTURE_SETTLEMENT_COUNT + 1):
		var owner := "player" if i < FIXTURE_SETTLEMENT_COUNT else FIXTURE_UNOWNED_OWNER
		var found: Dictionary = _core.settlement_found(
			_seed,
			"Smoke %02d" % i,
			owner,
			(i - 1) * 4096,
			0,
			256 + i * 8
		)
		if not bool(found.get("ok", false)):
			continue
		var id := int((found.get("settlement", {}) as Dictionary).get("id", 0))
		if i >= FIXTURE_SETTLEMENT_COUNT:
			continue
		var actor := FIXTURE_FALLBACK_OWNER_ID if i == 3 else 7
		var claimed: Dictionary = _core.settlement_claim(id, actor, 0)
		if not bool(claimed.get("ok", false)):
			continue
		var revision := int((claimed.get("settlement", {}) as Dictionary).get("membership_revision", 0))
		if i == 1:
			_core.settlement_set_tax(id, 0)
		elif i == 2:
			_core.settlement_set_tax(id, 5)
		elif i == 3:
			_core.settlement_set_tax(id, MAX_TAX_RATE)
		else:
			_core.settlement_set_tax(id, (i * 7) % (MAX_TAX_RATE + 1))
		if i == 2:
			var invites := [
				[11, "manager"],
				[13, "builder"],
				[12, "member"],
				[FIXTURE_FALLBACK_MEMBER_ID, "member"],
			]
			for invite in invites:
				var updated: Dictionary = _core.settlement_invite(
					id, int(invite[0]), str(invite[1]), revision
				)
				revision = int((updated.get("settlement", {}) as Dictionary).get("membership_revision", revision))


## Refresh the read-only per-settlement crime/police rows for the current page.
## The bridge query is deterministic and read-only; connected mode has no
## crime query on the protocol, so it reports a clear localized unavailable
## state instead of inventing values.
func _refresh_crime_state() -> void:
	_crime_rows = {}
	if _connected_mode:
		_crime_state = {"ok": false, "error_code": "connected_unavailable"}
		return
	if _core == null:
		_crime_state = {"ok": false, "error_code": "no_core"}
		return
	var result = _core.crime_settlements_state(_seed)
	if not (result is Dictionary):
		_crime_state = {"ok": false, "error_code": "invalid_state"}
		return
	_crime_state = result
	if not bool(_crime_state.get("ok", false)):
		return
	var rows = _crime_state.get("settlements", [])
	if not (rows is Array):
		return
	for row in rows:
		if row is Dictionary:
			_crime_rows[int(row.get("id", -1))] = row


func _crime_row(id: int) -> Dictionary:
	if id <= 0:
		return {}
	var row = _crime_rows.get(id, {})
	return row if row is Dictionary else {}


## Stable read-only accessors for smoke coverage.
func crime_row(id: int) -> Dictionary:
	return _crime_row(id).duplicate(true)


func crime_row_count() -> int:
	return _crime_rows.size()


func crime_state() -> Dictionary:
	return _crime_state.duplicate(true)


func detail_police_text() -> String:
	return _detail_police.text if _detail_police != null else ""


func detail_crime_text() -> String:
	return _detail_crime.text if _detail_crime != null else ""


func crime_breakdown_snapshot() -> Dictionary:
	var item_rows: Array = []
	for index in _list.item_count:
		item_rows.append(_list.get_item_text(index))
	return {
		"ok": bool(_crime_state.get("ok", false)),
		"state": _crime_state.duplicate(true),
		"row_count": _crime_rows.size(),
		"rows": _crime_rows.duplicate(true),
		"detail_police": detail_police_text(),
		"detail_crime": detail_crime_text(),
		"list_rows": item_rows,
		"read_only": true,
	}


func _crime_unavailable_reason() -> String:
	var code := str(_crime_state.get("error_code", "invalid_state"))
	var key := "base.ui.settlement_screen.crime.reason.%s" % code
	if _i18n.has_key(key, "en") or _i18n.has_key(key, "de"):
		return _i18n.t(key)
	return _i18n.t("base.ui.settlement_screen.crime.reason.no_core")


func _crime_percent(value: float) -> String:
	if not is_finite(value):
		return _i18n.format_int(0) + "%"
	var percent := clampf(value, 0.0, 1.0) * 100.0
	if absf(percent - roundf(percent)) <= 0.05:
		return _i18n.format_int(int(roundf(percent))) + "%"
	return _i18n.format_float(percent, 1) + "%"


func _crime_police_value(id: int) -> String:
	if not bool(_crime_state.get("ok", false)):
		return _i18n.t(
			"base.ui.settlement_screen.crime.police.unavailable",
			{"reason": _crime_unavailable_reason()}
		)
	var row := _crime_row(id)
	if row.is_empty():
		return _i18n.t("base.ui.settlement_screen.crime.police.missing_row")
	var reason := str(row.get("reason", ""))
	if not bool(row.get("police_available", false)) or reason == "services_closed":
		return _i18n.t("base.ui.settlement_screen.crime.police.services_closed")
	if int(row.get("population", 0)) <= 0 or reason == "zero_population":
		return _i18n.t("base.ui.settlement_screen.crime.police.zero_population")
	if not bool(row.get("has_police_coverage", false)) \
			or float(row.get("police_coverage", 0.0)) <= 0.0:
		return _i18n.t("base.ui.settlement_screen.crime.police.no_coverage")
	return _i18n.t(
		"base.ui.settlement_screen.crime.police.covered",
		{
			"percent": _i18n.format_int(int(row.get("police_coverage_percent", 0))),
			"sites": _i18n.format_int(int(row.get("police_sites", 0))),
			"covered": _i18n.format_int(int(row.get("covered_consumers", 0))),
			"consumers": _i18n.format_int(int(row.get("consumers", 0))),
			"served": _i18n.format_int(int(row.get("served_population", 0))),
			"population": _i18n.format_int(int(row.get("population", 0))),
		}
	)


func _crime_crime_value(id: int) -> String:
	if not bool(_crime_state.get("ok", false)):
		return _i18n.t(
			"base.ui.settlement_screen.crime.crime.unavailable",
			{"reason": _crime_unavailable_reason()}
		)
	var row := _crime_row(id)
	if row.is_empty():
		return _i18n.t("base.ui.settlement_screen.crime.crime.missing_row")
	if not bool(row.get("crime_available", false)):
		var reason := str(row.get("reason", ""))
		match reason:
			"zero_population":
				return _i18n.t("base.ui.settlement_screen.crime.crime.zero_population")
			"no_police_coverage":
				return _i18n.t("base.ui.settlement_screen.crime.crime.no_police_coverage")
			"services_closed":
				return _i18n.t("base.ui.settlement_screen.crime.crime.services_closed")
			"crime_closed":
				return _i18n.t("base.ui.settlement_screen.crime.crime.crime_closed")
			_:
				return _i18n.t("base.ui.settlement_screen.crime.crime.crime_pending")
	var rate := clampf(float(row.get("crime_rate", 0.0)), 0.0, 1.0)
	var safety := clampf(float(row.get("crime_safety", 0.0)), 0.0, 1.0)
	var tax := clampf(float(row.get("crime_tax_penalty", 1.0)), 0.0, 1.0)
	return _i18n.t(
		"base.ui.settlement_screen.crime.crime.tracked",
		{
			"crime": _crime_percent(rate),
			"safety": _crime_percent(safety),
			"tax": _crime_percent(tax),
			"incidents": _i18n.format_int(int(row.get("crime_incidents", 0))),
		}
	)


func _row_safety_text(id: int) -> String:
	if id <= 0:
		return ""
	var police_text := ""
	var crime_text := ""
	if not bool(_crime_state.get("ok", false)):
		police_text = _i18n.t("base.ui.settlement_screen.crime.row.police_missing")
		crime_text = _i18n.t("base.ui.settlement_screen.crime.row.crime_missing")
	else:
		var row := _crime_row(id)
		if row.is_empty():
			police_text = _i18n.t("base.ui.settlement_screen.crime.row.police_missing")
			crime_text = _i18n.t("base.ui.settlement_screen.crime.row.crime_missing")
		else:
			var reason := str(row.get("reason", ""))
			if not bool(row.get("police_available", false)) or reason == "services_closed":
				police_text = _i18n.t("base.ui.settlement_screen.crime.row.police_missing")
			elif int(row.get("population", 0)) <= 0 or reason == "zero_population":
				police_text = _i18n.t(
					"base.ui.settlement_screen.crime.row.police_zero_population"
				)
			elif not bool(row.get("has_police_coverage", false)) \
					or float(row.get("police_coverage", 0.0)) <= 0.0:
				police_text = _i18n.t("base.ui.settlement_screen.crime.row.police_none")
			else:
				police_text = _i18n.t(
					"base.ui.settlement_screen.crime.row.police_covered",
					{
						"percent": _i18n.format_int(int(row.get("police_coverage_percent", 0))),
						"sites": _i18n.format_int(int(row.get("police_sites", 0))),
					}
				)
			if bool(row.get("crime_available", false)):
				crime_text = _i18n.t(
					"base.ui.settlement_screen.crime.row.crime_tracked",
					{
						"crime": _crime_percent(float(row.get("crime_rate", 0.0))),
						"safety": _crime_percent(float(row.get("crime_safety", 0.0))),
					}
				)
			else:
				crime_text = _i18n.t("base.ui.settlement_screen.crime.row.crime_missing")
	return _i18n.t(
		"base.ui.settlement_screen.crime.row.safety",
		{"police": police_text, "crime": crime_text}
	)


func _switch_locale(locale: String) -> void:
	_i18n.set_locale(locale)
	_render_all()


func _detail_text() -> String:
	var parts: Array[String] = [
		_detail_title.text,
		_detail_center.text,
		_detail_owner.text,
		_detail_tax.text,
		_detail_revision.text,
		_projection_label.text,
		_detail_police.text,
		_detail_crime.text,
		_members_title.text,
	]
	for child in _members_box.get_children():
		if child is Label:
			parts.append((child as Label).text)
		elif child is Button:
			parts.append((child as Button).text)
	return "\n".join(parts)


func _all_text() -> String:
	var parts: Array[String] = [
		_title_label.text,
		_authority_label.text,
		_page_label.text,
		_more_label.text,
		_help_label.text,
		_footer_label.text,
		_rename_hint.text,
		_detail_empty.text,
		_status_label.text,
		_detail_text(),
	]
	for index in _list.item_count:
		parts.append(_list.get_item_text(index))
	return "\n".join(parts)


func _expect(condition: bool, label: String, failures: Array) -> void:
	if not condition:
		failures.append(label)


## Counted wrapper for the gamepad block; the marker prints the live total.
func _expect_pick(condition: bool, label: String, failures: Array) -> void:
	_picker_checks += 1
	_expect(condition, label, failures)


func _expect_pad(condition: bool, label: String, failures: Array) -> void:
	_gamepad_checks += 1
	_expect(condition, label, failures)


func _expect_a11y(condition: bool, label: String, failures: Array) -> void:
	_a11y_checks += 1
	_expect(condition, "a11y." + label, failures)


## Read-only screen-reader audit shared by the local and connected smokes.
## Opens and closes the modal/picker without issuing a mutation or changing
## selection, action counters, or checksums.
## Read-only confirmation-modal audit: open, inspect, cancel. Every open is
## closed without sending, so action counters and bridge state stay unchanged.
func _run_confirm_checks(failures: Array) -> void:
	var before_actions := _action_count
	var checks := 0
	_load_page(0)
	_select_page_number(2)
	var record := _fresh_record(_selected_id)
	if record.is_empty():
		_select_page_number(1)
		record = _fresh_record(_selected_id)
	var ok := true
	var failed := PackedStringArray()
	checks += 1
	if not _open_confirm_for("release", record, 0):
		ok = false
		failed.append("open")
	checks += 1
	if not _confirm_open or _confirm_focus != CONFIRM_FOCUS_CANCEL:
		ok = false
		failed.append("focus")
	checks += 1
	if not _confirm_title.text.contains("Release") or _confirm_body.text.is_empty():
		ok = false
		failed.append("title:" + _confirm_title.text + "|" + _confirm_body.text)
	checks += 1
	if _confirm_consequence.text.is_empty():
		ok = false
		failed.append("consequence")
	checks += 1
	if str(confirm_snapshot().get("focus", "")) != "cancel":
		ok = false
		failed.append("snapshot")
	checks += 1
	_close_confirm()
	if _confirm_open or _action_count != before_actions:
		ok = false
		failed.append("cancel")
	checks += 1
	if not _open_confirm_for("remove_member", record, 11):
		ok = false
		failed.append("remove_open")
	checks += 1
	if not _confirm_title.text.contains("Remove"):
		ok = false
		failed.append("remove_title")
	_close_confirm()
	checks += 1
	if _confirm_open:
		ok = false
		failed.append("remove_close")
	var confirm_line := "SETTLEMENT_SCREEN_CONFIRM status=%s checks=%d" % [
		"ok" if ok else "failed", checks,
	]
	if not failed.is_empty():
		confirm_line += " failed=" + ",".join(failed)
	print(confirm_line)
	if not ok:
		failures.append("confirm")


## Visible stale badge/retry audit. Uses the same state transition as a real
## `settlement.revision_conflict`; no mutation is sent and no checksum moves.
func _run_stale_checks(failures: Array) -> void:
	_load_page(0)
	var before_selected := _selected_id
	_select_page_number(2)
	if _current_record().is_empty():
		_select_page_number(1)
	var record := _current_record()
	var old := _revision(record) + 3
	_mark_stale(_selected_id, old)
	var checks := 0
	var ok := true
	checks += 1
	if not _stale_row.visible or _stale_id != _selected_id:
		ok = false
	checks += 1
	if not _stale_label.text.contains(str(old)) or _stale_label.text.is_empty():
		ok = false
	checks += 1
	if not _stale_retry.text.is_empty() and _stale_retry.text.length() < 2:
		ok = false
	var reasons := _availability(record)
	for entry in ACTION_ORDER:
		checks += 1
		if str(reasons.get(str(entry[0]), "")) != "stale_revision":
			ok = false
	# Retry is a keyboard/gamepad stop only while the badge is armed. Tab from
	# detail, and pad down from it, reach the single `stale` group; Enter or
	# accept retries. When the badge clears the group is skipped again.
	checks += 1
	_focus_group = "stale"
	if not _focus_group_available("stale") or _focus_target() != _stale_retry:
		ok = false
	checks += 1
	if _stale_retry.focus_mode != Control.FOCUS_ALL or not _stale_retry.is_visible_in_tree():
		ok = false
	_focus_group = "detail"
	_smoke_press(KEY_DOWN)
	checks += 1
	if _focus_group != "stale":
		ok = false
	_smoke_press(KEY_ENTER)
	checks += 1
	if _is_stale() or _stale_row.visible or _focus_group == "stale":
		ok = false
	# The button's own pressed signal uses the same retry path.
	_mark_stale(_selected_id, old)
	_stale_retry.pressed.emit()
	checks += 1
	if _is_stale() or _stale_row.visible:
		ok = false
	# Gamepad: down from detail enters the stale stop; accept retries.
	_mark_stale(_selected_id, old)
	_focus_group = "detail"
	gamepad_action("ui_down")
	checks += 1
	if _focus_group != "stale" or _focus_name() != "stale.retry":
		ok = false
	gamepad_action("ui_accept")
	checks += 1
	if _is_stale() or _focus_group == "stale":
		ok = false
	# Not stale: the group is unavailable and Tab skips it.
	_focus_group = "detail"
	_smoke_press(KEY_TAB)
	checks += 1
	if _focus_group == "stale" or _focus_group_available("stale"):
		ok = false
	_retry_stale()
	checks += 1
	if _is_stale() or _stale_row.visible:
		ok = false
	checks += 1
	if not _rows.is_empty() and _selected_id != before_selected:
		ok = false
	print("SETTLEMENT_SCREEN_STALE status=%s checks=%d" % ["ok" if ok else "failed", checks])
	if not ok:
		failures.append("stale")


func _run_a11y_checks(failures: Array, with_picker: bool) -> void:
	var before := failures.size()
	_refresh_accessibility()
	var snap := accessibility_snapshot()
	var counts: Dictionary = snap["counts"]
	_expect_a11y(int(counts["total"]) > 0, "counts.total", failures)
	_expect_a11y((counts["unlabelled"] as Array).is_empty(), "counts.unlabelled", failures)
	_expect_a11y(int(counts["labelled"]) == int(counts["total"]), "counts.labelled", failures)
	_expect_a11y(_a11y_no_leak(snap), "no_key_leak", failures)
	for key in ["title", "header", "list", "page", "detail", "status", "footer"]:
		var entry: Dictionary = (snap["entries"] as Dictionary)[key]
		_expect_a11y(
			not str(entry["name"]).is_empty() and not str(entry["description"]).is_empty(),
			"entry." + key,
			failures
		)
	var live: Dictionary = snap["live"]
	_expect_a11y(str(live["list"]) == "polite", "live.list", failures)
	_expect_a11y(str(live["detail"]) == "polite", "live.detail", failures)
	_expect_a11y(
		["polite", "assertive"].has(str(live["status"])),
		"live.status_valid",
		failures
	)
	_status_error = false
	_refresh_accessibility()
	_expect_a11y(
		str((accessibility_snapshot()["live"] as Dictionary)["status"]) == "polite",
		"live.status",
		failures
	)
	for item in ACTION_ORDER:
		var action := str(item[0])
		var entry: Dictionary = (snap["actions"] as Dictionary)[action]
		_expect_a11y(
			not str(entry["name"]).is_empty() and not str(entry["description"]).is_empty(),
			"action." + action,
			failures
		)
	_open_rename()
	_refresh_accessibility()
	snap = accessibility_snapshot()
	_expect_a11y(bool(snap["has_modal"]), "modal.open", failures)
	for key in ["rename_title", "rename_edit", "rename_count", "rename_error", "rename_cancel", "rename_save", "rename_hint"]:
		var entry: Dictionary = (snap["entries"] as Dictionary)[key]
		_expect_a11y(
			not str(entry["name"]).is_empty() and not str(entry["description"]).is_empty(),
			"entry." + key,
			failures
		)
	_expect_a11y(str((snap["live"] as Dictionary)["rename_error"]) == "assertive", "live.rename_error", failures)
	_status_error = true
	_refresh_accessibility()
	snap = accessibility_snapshot()
	_expect_a11y(str((snap["live"] as Dictionary)["status"]) == "assertive", "live.status_assertive", failures)
	_status_error = false
	_hide_rename_modal()
	if with_picker:
		_open_picker("invite")
		_refresh_accessibility()
		snap = accessibility_snapshot()
		_expect_a11y(bool(snap["has_picker"]), "picker.open", failures)
		for key in ["picker_title", "picker_list", "picker_page", "picker_empty", "picker_hint", "picker_cancel"]:
			var entry: Dictionary = (snap["entries"] as Dictionary)[key]
			_expect_a11y(
				not str(entry["name"]).is_empty() and not str(entry["description"]).is_empty(),
				"entry." + key,
				failures
			)
		_expect_a11y(str((snap["live"] as Dictionary)["picker_list"]) == "polite", "live.picker_list", failures)
		_expect_a11y(str((snap["live"] as Dictionary)["picker_empty"]) == "polite", "live.picker_empty", failures)
		_close_picker()
		_refresh_accessibility()
	var status := "ok" if failures.size() == before else "failed"
	print("SETTLEMENT_SCREEN_A11Y status=%s checks=%d" % [status, _a11y_checks])
