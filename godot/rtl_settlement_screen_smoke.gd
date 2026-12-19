extends Node

## Headless RTL contract for the connected-capable settlement screen
## (`godot/settlement_screen.tscn`; docs/16 §11c, docs/48).
##
## Runs the real scene at 1920x1080 with an isolated data directory and checks:
## - EN baseline: LTR root/controls, fixture values, geometry, and read-only
##   checksums;
## - DE switch: stays LTR, localized labels, grouped numbers, then EN restores
##   exact geometry/text and checksums;
## - RTL pack (`"direction": "rtl"`) with English fallback text: full-rect
##   root, columns, panels, rows, buttons, and rename/picker/confirm overlays
##   mirror exactly, while the rename field stays LTR;
## - pseudo-RTL table: bidi-safe localized text, raw settlement ids/names/
##   numbers/roles/tax values/bridge codes preserved, no key leaks;
## - keyboard/pad focus, modal open/close, picker open/close, and a bridge
##   rejection message stay functional without mutating the store;
## - explicit LTR pack override returns LTR, then RTL resumes;
## - switch back to DE/EN restores exact LTR geometry, labels, and checksums.
##
## Run with:
##   godot --headless --path godot res://rtl_settlement_screen_smoke.tscn \
##     -- --pseudo-rtl=/path/to/pseudo_rtl.json
##
## `scripts/smoke_rtl_settlement_screen.sh` builds the pseudo-RTL table with
## `scripts/check_pseudo_locale.py --rtl` and asserts:
##   RTL_SETTLEMENT_SCREEN status=ok checks=<n> rtl=1 en=1 pad=1 values=1 readonly=1 i18n=1

const ScreenScene = preload("res://settlement_screen.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const PACK_DIR_NAME := "rtl_settlement_screen_packs"
const VIEWPORT := Vector2i(1920, 1080)
const SCREEN_W := 1920.0
const MODAL_CANCEL := 1
const MODAL_SAVE := 2
const CONFIRM_FOCUS_CANCEL := 0
const CONFIRM_FOCUS_ACCEPT := 1
const ACTION_NAMES := [
	"claim",
	"rename",
	"tax",
	"transfer",
	"invite",
	"cycle_role",
	"remove_member",
	"release",
]
const MIRROR_KEYS := [
	"root",
	"title",
	"header",
	"authority",
	"checksum",
	"body",
	"list_column",
	"detail_column",
	"page_bar",
	"page_prev",
	"page_label",
	"page_next",
	"list",
	"more",
	"help",
	"detail_box",
	"detail_title",
	"detail_center",
	"detail_owner",
	"detail_tax",
	"detail_revision",
	"projection",
	"detail_police",
	"detail_crime",
	"members_title",
	"members_box",
	"action_bar",
	"footer",
	"status",
]
const TEXT_KEYS := [
	"title",
	"authority",
	"checksum",
	"page_label",
	"more",
	"help",
	"footer",
	"status",
	"detail_title",
	"detail_center",
	"detail_owner",
	"detail_tax",
	"detail_revision",
	"projection",
	"detail_police",
	"detail_crime",
	"members_title",
	"detail_empty",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _pseudo: Dictionary = {}
var _screen
var _pack_dir := ""
var _baseline: Dictionary = {}
var _baseline_actions: Dictionary = {}
var _baseline_texts: Dictionary = {}
var _baseline_rows: Array = []
var _baseline_member_rows: Array = []
var _settlement_checksum := ""
var _page_checksum := ""
var _en_rename_panel := Rect2()
var _en_rename_cancel := Rect2()
var _en_rename_save := Rect2()
var _en_confirm_panel := Rect2()
var _en_confirm_cancel := Rect2()
var _en_confirm_accept := Rect2()


func _ready() -> void:
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _arg_value(args: PackedStringArray, prefix: String) -> String:
	for arg in args:
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _mirrored_x(en: Rect2, ar: Rect2, tolerance := 0.75) -> bool:
	return absf(ar.position.x - (SCREEN_W - en.end.x)) <= tolerance \
		and absf(ar.size.x - en.size.x) <= tolerance


func _sym_x(rect: Rect2, tolerance := 0.75) -> bool:
	return absf(rect.position.x - (SCREEN_W - rect.end.x)) <= tolerance


func _inside_horizontal(rect: Rect2, tolerance := 1.0) -> bool:
	return rect.position.x >= -tolerance and rect.end.x <= SCREEN_W + tolerance


func _write_pack(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data))
	file.close()


func _remove_dir_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var child := path.path_join(name)
		if dir.current_is_dir():
			_remove_dir_tree(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _load_pseudo() -> void:
	var path := _arg_value(OS.get_cmdline_user_args(), "--pseudo-rtl=")
	_check(not path.is_empty(), "pseudo.path")
	if path.is_empty() or not FileAccess.file_exists(path):
		_check(false, "pseudo.file")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(parsed is Dictionary, "pseudo.parse")
	if not (parsed is Dictionary):
		return
	_pseudo = parsed
	_check(not _pseudo.is_empty(), "pseudo.nonempty")
	var sample := str(_pseudo.get("base.ui.settlement_screen.title", ""))
	_check(
		sample.begins_with("\u2067") and sample.ends_with("\u2069")
			and sample.contains("\u200f"),
		"pseudo.bidi"
	)
	_check(sample.contains("«") and sample.contains("»"), "pseudo.marker")


func _setup_pack_dir() -> void:
	_pack_dir = OS.get_user_data_dir().path_join(PACK_DIR_NAME)
	_remove_dir_tree(_pack_dir)
	DirAccess.make_dir_recursive_absolute(_pack_dir)
	# RTL pack. The pseudo override table supplies text; the pack owns direction
	# and proves an explicit `direction` field wins over the table.
	_write_pack(_pack_dir.path_join("ar.json"), {
		"code": "ar",
		"name": "RTL settlement screen smoke",
		"version": 1,
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "RTL settlement screen smoke"},
	})
	# LTR pack proving an explicit direction can also opt out of the table.
	_write_pack(_pack_dir.path_join("fr.json"), {
		"code": "fr",
		"name": "LTR settlement screen override",
		"version": 1,
		"direction": "ltr",
		"keys": {"base.ui.menu.title": "LTR settlement screen smoke"},
	})
	WorldI18n.set_language_pack_dir(_pack_dir, true)


func _main_controls() -> Dictionary:
	return {
		"root": _screen,
		"title": _screen._title_label,
		"header": _screen._header,
		"authority": _screen._authority_label,
		"checksum": _screen._world_checksum_label,
		"body": _screen._list.get_parent().get_parent(),
		"list_column": _screen._list.get_parent(),
		"detail_column": _screen._detail_box.get_parent(),
		"page_bar": _screen._page_bar,
		"page_prev": _screen._page_prev,
		"page_label": _screen._page_label,
		"page_next": _screen._page_next,
		"list": _screen._list,
		"more": _screen._more_label,
		"help": _screen._help_label,
		"detail_box": _screen._detail_box,
		"detail_title": _screen._detail_title,
		"detail_center": _screen._detail_center,
		"detail_owner": _screen._detail_owner,
		"detail_tax": _screen._detail_tax,
		"detail_revision": _screen._detail_revision,
		"projection": _screen._projection_label,
		"detail_police": _screen._detail_police,
		"detail_crime": _screen._detail_crime,
		"stale_row": _screen._stale_row,
		"members_title": _screen._members_title,
		"members_box": _screen._members_box,
		"detail_empty": _screen._detail_empty,
		"action_bar": _screen._action_bar,
		"footer": _screen._footer_label,
		"status": _screen._status_label,
	}


func _modal_controls() -> Dictionary:
	return {
		"rename_overlay": _screen._rename_overlay,
		"rename_panel": _screen._rename_title.get_parent().get_parent(),
		"rename_box": _screen._rename_title.get_parent(),
		"rename_title": _screen._rename_title,
		"rename_edit": _screen._rename_edit,
		"rename_count": _screen._rename_count,
		"rename_hint": _screen._rename_hint,
		"rename_error": _screen._rename_error,
		"rename_row": _screen._rename_cancel.get_parent(),
		"rename_cancel": _screen._rename_cancel,
		"rename_save": _screen._rename_save,
		"picker_overlay": _screen._picker_overlay,
		"picker_panel": _screen._picker_title.get_parent().get_parent(),
		"picker_box": _screen._picker_title.get_parent(),
		"picker_title": _screen._picker_title,
		"picker_page_label": _screen._picker_page_label,
		"picker_list": _screen._picker_list,
		"picker_empty": _screen._picker_empty,
		"picker_hint": _screen._picker_hint,
		"picker_cancel": _screen._picker_cancel,
		"confirm_overlay": _screen._confirm_overlay,
		"confirm_panel": _screen._confirm_title.get_parent().get_parent(),
		"confirm_box": _screen._confirm_title.get_parent(),
		"confirm_title": _screen._confirm_title,
		"confirm_body": _screen._confirm_body,
		"confirm_consequence": _screen._confirm_consequence,
		"confirm_hint": _screen._confirm_hint,
		"confirm_row": _screen._confirm_cancel.get_parent(),
		"confirm_cancel": _screen._confirm_cancel,
		"confirm_accept": _screen._confirm_accept,
	}


func _capture_rects() -> Dictionary:
	var rects := {}
	for key in MIRROR_KEYS:
		rects[key] = _rect((_main_controls() as Dictionary)[key])
	var actions := {}
	for action in ACTION_NAMES:
		actions[action] = _rect(_screen._action_buttons.get(action))
	return {"main": rects, "actions": actions}


func _capture_texts() -> Dictionary:
	var texts := {}
	var controls := _main_controls()
	for key in TEXT_KEYS:
		texts[key] = str((controls[key] as Control).text)
	var actions := {}
	for action in ACTION_NAMES:
		var button: Button = _screen._action_buttons.get(action)
		actions[action] = str(button.text) if button != null else ""
	texts["actions"] = actions
	return texts


func _capture_rows() -> Array:
	var rows: Array = []
	for index in _screen._list.item_count:
		rows.append(str(_screen._list.get_item_text(index)))
	return rows


func _capture_member_rows() -> Array:
	var rows: Array = []
	for button in _screen._member_buttons:
		rows.append(str((button as Button).text))
	return rows


func _check_direction(phase: String, expect_rtl: bool) -> void:
	var expected_layout := (
		Control.LAYOUT_DIRECTION_RTL if expect_rtl else Control.LAYOUT_DIRECTION_LTR
	)
	_check(
		_screen.layout_direction == expected_layout,
		"%s.root_layout" % phase
	)
	_check(_screen.is_layout_rtl() == expect_rtl, "%s.root_effective" % phase)
	_check(
		_screen.ui_direction() == ("rtl" if expect_rtl else "ltr"),
		"%s.ui_direction" % phase
	)
	for group in [_main_controls(), _modal_controls()]:
		for key in group:
			var control = group[key]
			if not (control is Control) or not is_instance_valid(control):
				_check(false, "%s.%s_missing" % [phase, str(key)])
				continue
			if str(key) == "rename_edit":
				_check(
					(control as Control).layout_direction == Control.LAYOUT_DIRECTION_LTR,
					"%s.rename_edit_layout_ltr" % phase
				)
				_check(
					(control as LineEdit).text_direction == Control.TEXT_DIRECTION_LTR,
					"%s.rename_edit_text_ltr" % phase
				)
				_check(not (control as Control).is_layout_rtl(), "%s.rename_edit_ltr" % phase)
			else:
				_check(
					(control as Control).is_layout_rtl() == expect_rtl,
					"%s.%s_dir" % [phase, str(key)]
				)
	for index in _screen._member_buttons.size():
		_check(
			(_screen._member_buttons[index] as Control).is_layout_rtl() == expect_rtl,
			"%s.member_%d_dir" % [phase, index]
		)


func _check_order(phase: String, expect_ltr: bool) -> void:
	var list_column: Control = _screen._list.get_parent()
	var detail_column: Control = _screen._detail_box.get_parent()
	var list_x := _rect(list_column).position.x
	var detail_x := _rect(detail_column).position.x
	var title_x := _rect(_screen._title_label).position.x
	var authority_x := _rect(_screen._authority_label).position.x
	var prev_x := _rect(_screen._page_prev).position.x
	var next_x := _rect(_screen._page_next).position.x
	var claim_x := _rect(_screen._action_buttons["claim"]).position.x
	var release_x := _rect(_screen._action_buttons["release"]).position.x
	if expect_ltr:
		_check(list_x < detail_x, "%s.columns_ltr" % phase)
		_check(title_x < authority_x, "%s.header_ltr" % phase)
		_check(prev_x < next_x, "%s.paging_ltr" % phase)
		_check(claim_x < release_x, "%s.actions_ltr" % phase)
	else:
		_check(list_x > detail_x, "%s.columns_rtl" % phase)
		_check(title_x > authority_x, "%s.header_rtl" % phase)
		_check(prev_x > next_x, "%s.paging_rtl" % phase)
		_check(claim_x > release_x, "%s.actions_rtl" % phase)


func _check_ltr_geometry(phase: String) -> void:
	for key in MIRROR_KEYS:
		var now := _rect((_main_controls() as Dictionary)[key])
		var en: Rect2 = (_baseline as Dictionary)[key]
		_check(now.size.x > 0.0, "%s.%s_visible" % [phase, str(key)])
		_check(
			absf(now.position.x - en.position.x) <= 0.75
				and absf(now.position.y - en.position.y) <= 0.75
				and absf(now.size.x - en.size.x) <= 0.75
				and absf(now.size.y - en.size.y) <= 0.75,
			"%s.%s_geometry" % [phase, str(key)]
		)
	for action in ACTION_NAMES:
		var now := _rect(_screen._action_buttons.get(action))
		var en: Rect2 = (_baseline_actions as Dictionary)[action]
		_check(
			absf(now.position.x - en.position.x) <= 0.75
				and absf(now.position.y - en.position.y) <= 0.75
				and absf(now.size.x - en.size.x) <= 0.75
				and absf(now.size.y - en.size.y) <= 0.75,
			"%s.action_%s_geometry" % [phase, action]
		)


func _check_mirrored_geometry(phase: String) -> void:
	var controls := _main_controls()
	for key in MIRROR_KEYS:
		var now := _rect(controls[key])
		var en: Rect2 = (_baseline as Dictionary)[key]
		_check(now.size.x > 0.0, "%s.%s_visible" % [phase, str(key)])
		_check(
			absf(now.position.y - en.position.y) <= 0.75
				and absf(now.size.y - en.size.y) <= 0.75,
			"%s.%s_height" % [phase, str(key)]
		)
		_check(
			_mirrored_x(en, now) and _inside_horizontal(now),
			"%s.%s_mirrored" % [phase, str(key)]
		)
	for action in ACTION_NAMES:
		var now := _rect(_screen._action_buttons.get(action))
		var en: Rect2 = (_baseline_actions as Dictionary)[action]
		_check(
			_mirrored_x(en, now) and _inside_horizontal(now),
			"%s.action_%s_mirrored" % [phase, action]
		)
	_check(_rect(_screen._title_label).position.x > SCREEN_W * 0.5, phase + ".title_right")
	_check(_rect(_screen._authority_label).position.x < SCREEN_W * 0.5, phase + ".authority_left")
	_check(_rect(_screen._list.get_parent()).position.x > SCREEN_W * 0.5, phase + ".list_right")
	_check(_rect(_screen._detail_box.get_parent()).position.x < SCREEN_W * 0.5, phase + ".detail_left")
	_check(_rect(_screen._page_prev).position.x > SCREEN_W * 0.5, phase + ".prev_right")
	_check(
		_rect(_screen._action_buttons["claim"]).position.x > SCREEN_W * 0.5,
		phase + ".claim_right"
	)


func _check_texts_restored(phase: String) -> void:
	var texts := _capture_texts()
	for key in TEXT_KEYS:
		_check(
			str(texts[key]) == str(_baseline_texts[key]),
			"%s.text_%s" % [phase, key]
		)
	for action in ACTION_NAMES:
		_check(
			str((texts["actions"] as Dictionary)[action])
				== str((_baseline_texts["actions"] as Dictionary)[action]),
			"%s.action_text_%s" % [phase, action]
		)
	_check(_capture_rows() == _baseline_rows, phase + ".rows_restored")
	_check(_capture_member_rows() == _baseline_member_rows, phase + ".members_restored")


func _check_modal_order(phase: String, expect_ltr: bool) -> void:
	if _screen._rename_open or _screen._rename_overlay.visible:
		var rename_cancel := _rect(_screen._rename_cancel)
		var rename_save := _rect(_screen._rename_save)
		if expect_ltr:
			_check(rename_cancel.position.x < rename_save.position.x,
				phase + ".rename_buttons_ltr")
		else:
			_check(rename_cancel.position.x > rename_save.position.x,
				phase + ".rename_buttons_rtl")
	if _screen._confirm_open or _screen._confirm_overlay.visible:
		var confirm_cancel := _rect(_screen._confirm_cancel)
		var confirm_accept := _rect(_screen._confirm_accept)
		if expect_ltr:
			_check(confirm_cancel.position.x < confirm_accept.position.x,
				phase + ".confirm_buttons_ltr")
		else:
			_check(confirm_cancel.position.x > confirm_accept.position.x,
				phase + ".confirm_buttons_rtl")


func _check_modal_inside(phase: String) -> void:
	if _screen._rename_overlay.visible:
		var rename_panel := _rect(_screen._rename_title.get_parent().get_parent())
		_check(_inside_horizontal(rename_panel), phase + ".rename_inside")
		_check(_sym_x(rename_panel), phase + ".rename_centered")
	if _screen._confirm_overlay.visible:
		var confirm_panel := _rect(_screen._confirm_title.get_parent().get_parent())
		_check(_inside_horizontal(confirm_panel), phase + ".confirm_inside")
		_check(_sym_x(confirm_panel), phase + ".confirm_centered")
	if _screen._picker_overlay.visible:
		var picker_panel := _rect(_screen._picker_title.get_parent().get_parent())
		_check(_inside_horizontal(picker_panel), phase + ".picker_inside")
		_check(_sym_x(picker_panel), phase + ".picker_centered")


func _clear_transient_status() -> void:
	_screen._clear_gamepad_modality()
	_screen._status_error = false
	_screen._status_text = ""
	_screen._render_all()


func _assert_readonly(phase: String) -> void:
	var checksum := str(_screen._core.settlements().get("checksum", ""))
	_check(checksum == _settlement_checksum, phase + ".settlement_checksum")
	_check(str(_screen._checksum) == _page_checksum, phase + ".page_checksum")


func _check_values(phase: String) -> void:
	_check(_screen._list.item_count == 8, phase + ".list_count")
	_check(_screen._selected_id == 2, phase + ".selected_id")
	var rows := _capture_rows()
	_check(rows.size() == 8, phase + ".rows_size")
	if rows.size() == 8:
		var row := str(rows[1])
		_check(
			row.contains("Smoke 02") and row.contains("#2")
				and row.contains("Mayor #7") and row.contains("5%")
				and row.contains("rev 5") and row.contains("5 members"),
			phase + ".row_values: %s" % row
		)
	_check(
		_screen._detail_title.text.contains("Smoke 02")
			and _screen._detail_title.text.contains("#2"),
		phase + ".detail_title_values"
	)
	_check(
		_screen._detail_owner.text.contains("Mayor #7"),
		phase + ".detail_owner_value: %s" % _screen._detail_owner.text
	)
	_check(
		_screen._detail_center.text.contains(_screen._i18n.format_int(4096))
			and _screen._detail_center.text.contains("272"),
		phase + ".detail_center_values: %s" % _screen._detail_center.text
	)
	_check(_screen._detail_tax.text.contains("5%"), phase + ".detail_tax_value")
	_check(_screen._detail_revision.text.contains("5"), phase + ".detail_revision_value")
	_check(_screen._projection_label.text.contains("x1.05"), phase + ".projection_value")
	var detail: String = str(_screen._detail_text())
	for needle in [
		"Manager #11",
		"Builder #13",
		"Member #12",
		"#9001",
		"build, manage, tax, members",
		"no permissions",
	]:
		_check(detail.contains(needle), "%s.detail_%s" % [phase, needle])


func _check_pseudo_values(phase: String) -> void:
	_check(
		_screen._title_label.text.contains("\u2067")
			and _screen._title_label.text.ends_with("\u2069"),
		phase + ".title_bidi"
	)
	_check(_screen._row_text(_screen._current_record()).contains("\u2067"), phase + ".row_bidi")
	var rows := _capture_rows()
	if rows.size() == 8:
		var row := str(rows[1])
		_check(
			row.contains("\u2067") and row.contains("«") and row.contains("\u2069"),
			phase + ".row_pseudo"
		)
		for token in ["Smoke 02", "#2", "Mayor", "#7", "5%"]:
			_check(row.contains(token), "%s.row_%s" % [phase, token])
		_check(not row.contains("{"), phase + ".row_no_placeholder")
	_check(
		_screen._detail_title.text.contains("\u2067")
			and _screen._detail_title.text.contains("Smoke 02")
			and _screen._detail_title.text.contains("#2"),
		phase + ".detail_title_pseudo"
	)
	_check(
		_screen._detail_owner.text.contains("\u2067")
			and _screen._detail_owner.text.contains("Mayor")
			and _screen._detail_owner.text.contains("#7"),
		phase + ".detail_owner_pseudo"
	)
	_check(
		_screen._detail_center.text.contains("\u2067")
			and _screen._detail_center.text.contains(_screen._i18n.format_int(4096))
			and _screen._detail_center.text.contains("272"),
		phase + ".detail_center_pseudo"
	)
	_check(
		_screen._detail_tax.text.contains("\u2067")
			and _screen._detail_tax.text.contains("5%"),
		phase + ".detail_tax_pseudo"
	)
	_check(
		_screen._detail_revision.text.contains("\u2067")
			and _screen._detail_revision.text.contains("5"),
		phase + ".detail_revision_pseudo"
	)
	_check(
		_screen._projection_label.text.contains("\u2067")
			and _screen._projection_label.text.contains("1.05"),
		phase + ".projection_pseudo"
	)
	_check(
		_screen._i18n.format_int(4096) == "4,096"
			and _screen._i18n.format_float(1234.5, 1) == "1,234.5",
		phase + ".numbers_ltr"
	)


func _check_a11y(phase: String) -> void:
	_screen._refresh_accessibility()
	var snap: Dictionary = _screen.accessibility_snapshot()
	var counts: Dictionary = snap["counts"]
	_check(int(counts["total"]) > 0, phase + ".a11y_total")
	_check(int(counts["labelled"]) == int(counts["total"]), phase + ".a11y_labelled")
	_check((counts["unlabelled"] as Array).is_empty(), phase + ".a11y_unlabelled")
	_check(_screen._a11y_no_leak(snap), phase + ".a11y_no_leak")
	var entries: Dictionary = snap["entries"]
	for key in ["title", "list", "detail", "status", "footer", "rename_title", "confirm_title"]:
		var entry: Dictionary = entries[key]
		_check(
			not str(entry["name"]).is_empty() and not str(entry["description"]).is_empty(),
			"%s.a11y_%s" % [phase, key]
		)


func _spawn_and_seed_screen() -> void:
	_screen = ScreenScene.instantiate()
	add_child(_screen)
	await _frames(3)
	_screen._i18n.set_override_table({})
	_screen._i18n.set_locale("en")
	_screen._seed_fixture_settlements()
	_screen._register_fixture_players()
	_screen._refresh_player_names()
	var stack: Array[int] = [0]
	_screen._cursor_stack = stack
	_screen._page_index = 0
	_screen._selected_id = 0
	_screen._selected_member = 0
	_screen._load_page(0)
	_screen._select_page_number(2)
	_screen._focus_group = "header"
	_screen._refresh_accessibility()
	await _frames(3)
	_settlement_checksum = str(_screen._core.settlements().get("checksum", ""))
	_page_checksum = str(_screen._checksum)


func _check_en_baseline() -> void:
	_check(_screen._i18n.locale() == "en", "en.locale")
	_check(_screen._i18n.direction() == "ltr", "en.direction")
	_check_direction("en", false)
	_check_order("en", true)
	_check_values("en")
	_check(_screen._title_label.text == "Settlements", "en.title")
	_check(not _screen._all_text().contains("!base.ui."), "en.no_key_leak")
	_check_a11y("en")
	_check(
		_screen._rename_edit.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and _screen._rename_edit.text_direction == Control.TEXT_DIRECTION_LTR,
		"en.rename_edit_ltr"
	)
	_baseline_texts = _capture_texts()
	_baseline_rows = _capture_rows()
	_baseline_member_rows = _capture_member_rows()
	var rects := _capture_rects()
	_baseline = rects["main"]
	_baseline_actions = rects["actions"]

	# Capture EN modal geometry and button order, then close and restore.
	_screen._open_rename()
	_check(_screen._rename_open, "en.rename_open")
	await _frames(1)
	_check(_screen._rename_edit.text == "Smoke 02", "en.rename_value")
	_check(_screen._rename_edit.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"en.rename_field_layout_ltr")
	_check(_screen._rename_edit.text_direction == Control.TEXT_DIRECTION_LTR,
		"en.rename_field_text_ltr")
	_check_modal_order("en", true)
	_en_rename_panel = _rect(_screen._rename_title.get_parent().get_parent())
	_en_rename_cancel = _rect(_screen._rename_cancel)
	_en_rename_save = _rect(_screen._rename_save)
	_check(_inside_horizontal(_en_rename_panel) and _sym_x(_en_rename_panel),
		"en.rename_panel_centered")
	_screen._close_rename()
	await _frames(1)
	_check(not _screen._rename_open, "en.rename_close")
	_clear_transient_status()
	await _frames(1)

	_screen._open_confirm_for("release", _screen._fresh_selected_record(), 0)
	_check(_screen._confirm_open, "en.confirm_open")
	await _frames(1)
	_check_modal_order("en", true)
	_en_confirm_panel = _rect(_screen._confirm_title.get_parent().get_parent())
	_en_confirm_cancel = _rect(_screen._confirm_cancel)
	_en_confirm_accept = _rect(_screen._confirm_accept)
	_check(_inside_horizontal(_en_confirm_panel) and _sym_x(_en_confirm_panel),
		"en.confirm_panel_centered")
	_screen._close_confirm()
	await _frames(1)
	_check(not _screen._confirm_open, "en.confirm_close")
	_clear_transient_status()
	await _frames(1)
	_check_texts_restored("en_after_modals")
	_assert_readonly("en")


func _check_de() -> void:
	_screen._switch_locale("de")
	await _frames(3)
	_check(_screen._i18n.locale() == "de", "de.locale")
	_check(_screen._i18n.direction() == "ltr", "de.direction")
	_check_direction("de", false)
	_check_order("de", true)
	_check(_screen._title_label.text == "Siedlungen", "de.title")
	_check(_screen._detail_owner.text.contains("Mayor #7"), "de.owner_value")
	_check(_screen._detail_center.text.contains("4.096"), "de.number_grouping")
	_check(_screen._detail_center.text.contains("272"), "de.number_radius")
	_check(_screen._detail_tax.text.contains("5%"), "de.tax_value")
	_check(_screen._detail_revision.text.contains("5"), "de.revision_value")
	_check(_screen._projection_label.text.contains("x1,05"), "de.projection_value")
	_check(not _screen._all_text().contains("!base.ui."), "de.no_key_leak")
	_check(_screen._a11y_no_leak(_screen.accessibility_snapshot()), "de.a11y_no_key_leak")
	_screen._switch_locale("en")
	await _frames(3)
	_check_direction("en_after_de", false)
	_check_order("en_after_de", true)
	_check_texts_restored("en_after_de")
	_check_ltr_geometry("en_after_de")
	_assert_readonly("de")


func _check_rtl_pack_mirror() -> void:
	_screen._i18n.set_override_table({})
	_screen._switch_locale("ar")
	await _frames(3)
	_check(
		_screen._i18n.locale() == "ar" and _screen._i18n.direction() == "rtl",
		"rtl.locale_direction"
	)
	_check_direction("rtl_pack", true)
	_check_order("rtl_pack", false)
	_check_mirrored_geometry("rtl_pack")
	# English fallback strings are unchanged by the direction pack.
	_check(_screen._title_label.text == "Settlements", "rtl_pack.fallback_title")
	_check(_screen._detail_owner.text.contains("Mayor #7"), "rtl_pack.owner_value")
	# Rename modal mirrors and stays inside the screen; the field stays LTR.
	_screen._select_page_number(2)
	_screen._open_rename()
	await _frames(1)
	_check(_screen._rename_open, "rtl_pack.rename_open")
	_check_modal_order("rtl_pack", false)
	var rename_panel := _rect(_screen._rename_title.get_parent().get_parent())
	_check(_mirrored_x(_en_rename_panel, rename_panel), "rtl_pack.rename_panel_mirrored")
	_check(_mirrored_x(_en_rename_cancel, _rect(_screen._rename_cancel)),
		"rtl_pack.rename_cancel_mirrored")
	_check(_mirrored_x(_en_rename_save, _rect(_screen._rename_save)),
		"rtl_pack.rename_save_mirrored")
	_screen._close_rename()
	await _frames(1)
	_clear_transient_status()
	await _frames(1)

	_screen._open_confirm_for("release", _screen._fresh_selected_record(), 0)
	await _frames(1)
	_check(_screen._confirm_open, "rtl_pack.confirm_open")
	_check_modal_order("rtl_pack", false)
	var confirm_panel := _rect(_screen._confirm_title.get_parent().get_parent())
	_check(_mirrored_x(_en_confirm_panel, confirm_panel), "rtl_pack.confirm_panel_mirrored")
	_check(_mirrored_x(_en_confirm_cancel, _rect(_screen._confirm_cancel)),
		"rtl_pack.confirm_cancel_mirrored")
	_check(_mirrored_x(_en_confirm_accept, _rect(_screen._confirm_accept)),
		"rtl_pack.confirm_accept_mirrored")
	_screen._close_confirm()
	await _frames(1)
	_clear_transient_status()
	await _frames(1)
	_check(_screen._picker_title.get_parent().get_parent().is_layout_rtl(),
		"rtl_pack.picker_panel_dir")
	_assert_readonly("rtl_pack")

	# Explicit LTR pack override returns LTR, then RTL resumes.
	_screen._switch_locale("fr")
	await _frames(3)
	_check(
		_screen._i18n.locale() == "fr" and _screen._i18n.direction() == "ltr",
		"pack.ltr_override_direction"
	)
	_check_direction("pack_ltr", false)
	_check_order("pack_ltr", true)
	_screen._switch_locale("ar")
	await _frames(3)
	_check(
		_screen._i18n.locale() == "ar" and _screen._i18n.direction() == "rtl",
		"pack.rtl_restored"
	)
	_check_direction("pack_rtl_restored", true)
	_check_order("pack_rtl_restored", false)


func _check_pseudo_rtl() -> void:
	_screen._i18n.set_override_table(_pseudo)
	_screen._switch_locale("ar")
	await _frames(3)
	_check(
		_screen._i18n.locale() == "ar" and _screen._i18n.direction() == "rtl",
		"pseudo.locale_direction"
	)
	_check_direction("pseudo", true)
	_check_pseudo_values("pseudo")
	_check(not _screen._all_text().contains("!base.ui."), "pseudo.no_key_leak")
	_check_a11y("pseudo")
	_check(_screen._i18n.format_int(1234) == "1,234", "pseudo.format_int")
	_check(_screen._i18n.format_float(1234.5, 1) == "1,234.5", "pseudo.format_float")

	# Keyboard + pad movement on mirrored controls, read-only selection only.
	_screen._select_page_number(1)
	_screen._focus_group = "rows"
	_screen._clear_gamepad_modality()
	var pad: Dictionary = _screen.gamepad_action("ui_down")
	_check(int(pad["selected"]) == 2, "pad.rows_down")
	pad = _screen.gamepad_action("ui_accept")
	_check(str(pad["group"]) == "detail", "pad.accept_detail")
	_check(int(pad["selected"]) == 2, "pad.selection_preserved")
	pad = _screen.gamepad_action("ui_cancel")
	_check(str(pad["group"]) == "rows", "pad.cancel_rows")
	_screen._smoke_press(KEY_TAB)
	_check(_screen._focus_group == "detail", "key.tab_detail")
	_screen._smoke_press(KEY_TAB, true)
	_check(_screen._focus_group == "rows", "key.shift_tab_rows")
	_screen._select_page_number(2)

	# Rename modal opened, navigated, and closed with pad/Esc.
	_screen._focus_group = "actions"
	_screen._focus_action = 1
	pad = _screen.gamepad_action("ui_accept")
	_check(_screen._rename_open and _screen._rename_overlay.visible, "pad.rename_open")
	_check(_screen._rename_title.text.contains("\u2067"), "pad.rename_title_bidi")
	_check(_screen._rename_edit.text == "Smoke 02", "pad.rename_value")
	_check(_screen._rename_edit.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"pad.rename_field_layout_ltr")
	_check(_screen._rename_edit.text_direction == Control.TEXT_DIRECTION_LTR,
		"pad.rename_field_text_ltr")
	_check_modal_order("rtl_rename", false)
	_check_modal_inside("rtl_rename")
	pad = _screen.gamepad_action("ui_down")
	_check(int(_screen._modal_focus) == MODAL_CANCEL, "pad.rename_down_cancel")
	pad = _screen.gamepad_action("ui_right")
	_check(int(_screen._modal_focus) == MODAL_SAVE, "pad.rename_right_save")
	pad = _screen.gamepad_action("ui_left")
	_check(int(_screen._modal_focus) == MODAL_CANCEL, "pad.rename_left_cancel")
	_screen._smoke_press(KEY_ESCAPE)
	_check(not _screen._rename_open and not _screen._rename_overlay.visible,
		"pad.rename_esc_close")
	_check(not _screen._gamepad_active, "pad.rename_keyboard_restores_modality")
	_check(
		_screen._focus_group == "actions" and _screen._focus_name() == "actions:rename",
		"pad.rename_focus_restored"
	)
	_check(_screen._selected_id == 2, "pad.rename_selection_preserved")
	_clear_transient_status()
	_assert_readonly("pseudo_rename")
	await _frames(1)

	# Picker overlay (connected roster) mirrors and opens/closes read-only.
	_screen._picker_action = "invite"
	_screen._picker_target_id = 2
	_screen._picker_target_name = "Smoke 02"
	_screen._picker_self_id = 7
	_screen._picker_owner_id = 7
	_screen._picker_focus_cancel = true
	_screen._picker_selected = 0
	_screen._picker_open = true
	_screen._picker_overlay.visible = true
	_screen._build_picker_rows()
	_screen._render_picker()
	await _frames(1)
	var pick: Dictionary = _screen.picker_snapshot()
	_check(bool(pick["open"]) and str(pick["focus"]) == "cancel", "picker.open_cancel")
	_check(int(pick["rows"]) == 12, "picker.rows_exclude_self")
	_check(_screen._picker_title.text.contains("\u2067"), "picker.title_bidi")
	_check(_screen._picker_list.is_layout_rtl(), "picker.list_rtl")
	_check_modal_inside("rtl_picker")
	_screen._smoke_press(KEY_DOWN)
	_check(not _screen._picker_focus_cancel, "picker.key_down_row")
	_screen._smoke_press(KEY_UP)
	_check(_screen._picker_focus_cancel, "picker.key_up_cancel")
	_screen._smoke_press(KEY_ESCAPE)
	_check(not _screen._picker_open and not _screen._picker_overlay.visible,
		"picker.esc_close")
	_check(_screen._focus_group == "actions" and _screen._focus_name() == "actions:invite",
		"picker.focus_restored")
	_check(_screen._selected_id == 2, "picker.selection_preserved")
	_clear_transient_status()
	_assert_readonly("pseudo_picker")
	await _frames(1)

	# Destructive confirmation mirrors; pad default stays Cancel and closes
	# without sending any mutation. Esc reopens/closes read-only.
	_screen._focus_group = "actions"
	_screen._focus_action = 6
	pad = _screen.gamepad_action("ui_accept")
	_check(_screen._confirm_open and _screen._confirm_overlay.visible, "pad.confirm_open")
	_check(_screen._confirm_focus == CONFIRM_FOCUS_CANCEL, "pad.confirm_default_cancel")
	_check(_screen._confirm_title.text.contains("\u2067"), "pad.confirm_title_bidi")
	_check(_screen._confirm_body.text.contains("\u2067"), "pad.confirm_body_bidi")
	_check(_screen._confirm_consequence.text.contains("\u2067"), "pad.confirm_consequence_bidi")
	_check(_screen._confirm_body.text.contains("#2"), "pad.confirm_body_id")
	_check_modal_order("rtl_confirm", false)
	_check_modal_inside("rtl_confirm")
	pad = _screen.gamepad_action("ui_right")
	_check(_screen._confirm_focus == CONFIRM_FOCUS_ACCEPT, "pad.confirm_right_accept")
	pad = _screen.gamepad_action("ui_left")
	_check(_screen._confirm_focus == CONFIRM_FOCUS_CANCEL, "pad.confirm_left_cancel")
	pad = _screen.gamepad_action("ui_cancel")
	_check(not _screen._confirm_open and not _screen._confirm_overlay.visible,
		"pad.confirm_cancel_close")
	_check(_screen._focus_group == "actions" and _screen._focus_name() == "actions:release",
		"pad.confirm_focus_restored")
	_clear_transient_status()
	_assert_readonly("pseudo_confirm_pad")
	await _frames(1)

	_screen._focus_group = "actions"
	_screen._focus_action = 6
	pad = _screen.gamepad_action("ui_accept")
	_check(_screen._confirm_open, "pad.confirm_reopen")
	_screen._smoke_press(KEY_ESCAPE)
	_check(not _screen._confirm_open and not _screen._confirm_overlay.visible,
		"pad.confirm_esc_close")
	_check(not _screen._gamepad_active, "pad.confirm_esc_modality")
	_clear_transient_status()
	_assert_readonly("pseudo_confirm_esc")
	await _frames(1)

	# Bridge rejection message stays LTR-readable inside mirrored RTL chrome.
	# Claiming owned settlement 2 is rejected by the bridge without mutation.
	_screen._select_page_number(2)
	var actions_before := int(_screen._action_count)
	_screen._claim_selected()
	_check(int(_screen._action_count) == actions_before + 1, "message.action_counted")
	_check(
		_screen._status_label.text.contains("settlement.already_owned"),
		"message.bridge_code: %s" % _screen._status_label.text
	)
	_check(_screen._status_label.text.contains("\u2067"), "message.pseudo_bidi")
	_check(_screen._status_label.is_layout_rtl(), "message.inherits_rtl")
	_check(_screen._status_error, "message.error_flag")
	_clear_transient_status()
	_check(_screen._selected_id == 2, "message.selection_preserved")
	_assert_readonly("pseudo_message")
	await _frames(1)


func _check_final_restore() -> void:
	_screen._i18n.set_override_table({})
	_screen._switch_locale("de")
	await _frames(3)
	_check(
		_screen._i18n.locale() == "de" and _screen._i18n.direction() == "ltr",
		"final_de.locale_direction"
	)
	_check_direction("final_de", false)
	_check(_screen._title_label.text == "Siedlungen", "final_de.title")
	_screen._switch_locale("en")
	await _frames(3)
	_check(
		_screen._i18n.locale() == "en" and _screen._i18n.direction() == "ltr",
		"restore.locale_direction"
	)
	_check_direction("restore", false)
	_check_order("restore", true)
	_screen._select_page_number(2)
	_screen._focus_group = "header"
	_screen._status_error = false
	_screen._status_text = ""
	_screen._clear_gamepad_modality()
	_screen._render_all()
	await _frames(2)
	_check_texts_restored("restore")
	_check_ltr_geometry("restore")
	_check(
		not _screen._rename_overlay.visible and not _screen._confirm_overlay.visible
			and not _screen._picker_overlay.visible,
		"restore.overlays_closed"
	)
	_check(not _screen._rename_open and not _screen._confirm_open and not _screen._picker_open,
		"restore.modals_closed")
	_check(
		not _screen._all_text().contains("\u2067")
			and not _screen._all_text().contains("!base.ui."),
		"restore.no_pseudo_or_leak"
	)
	_check_a11y("restore")
	_assert_readonly("restore")


func _run() -> void:
	_load_pseudo()
	if _failures.size() > 0:
		return _report()
	_setup_pack_dir()
	await _spawn_and_seed_screen()
	await _check_en_baseline()
	await _frames(2)
	await _check_de()
	await _frames(2)
	await _check_rtl_pack_mirror()
	await _frames(2)
	await _check_pseudo_rtl()
	await _frames(2)
	await _check_final_restore()
	_report()


func _report() -> void:
	if not _pack_dir.is_empty():
		_remove_dir_tree(_pack_dir)
	if _failures.is_empty():
		print(
			"RTL_SETTLEMENT_SCREEN status=ok checks=%d rtl=1 en=1 pad=1 values=1 readonly=1 i18n=1"
				% _checks
		)
		get_tree().quit(0)
		return
	push_error("RTL settlement screen smoke failed: " + ", ".join(_failures))
	print(
		"RTL_SETTLEMENT_SCREEN status=error checks=%d failures=%s"
			% [_checks, ",".join(_failures)]
	)
	get_tree().quit(1)
