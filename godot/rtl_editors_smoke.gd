extends Node

## Headless RTL contract for the standalone settlement and district policy
## editors (docs/16 §11c, docs/101).
##
## Runs both real scenes at 1920x1080 with an isolated data directory, then
## checks:
## - EN baseline: LTR roots and layout order for both editors;
## - DE switch: both editors stay LTR, announce localized keys, and use DE
##   numbers; switching back restores EN;
## - RTL pack (`"direction": "rtl"`) plus a pseudo-RTL world table: both roots
##   and every panel/row/button/input mirror, row/column/grid order flips, and
##   pseudo text stays bidi-safe; numeric inputs, ids, records, form values,
##   and numbers stay readable and unchanged;
## - explicit LTR pack override returns LTR, then RTL resumes;
## - pad focus/modal opening/closing works in RTL: settlement release dialog
##   and policy saved-preset delete confirmation open/close with pad and Esc
##   while selection, presets, and bridge checksums stay read-only;
## - back to EN restores even geometry, EN labels/values, and bridge checksums.
##
## Run with:
##   godot --headless --path godot res://rtl_editors_smoke.tscn \
##     -- --pseudo-rtl=/path/to/pseudo_rtl.json
##
## `scripts/smoke_rtl_editors.sh` builds the pseudo-RTL table with
## `scripts/check_pseudo_locale.py --rtl` and asserts:
##   RTL_EDITORS status=ok checks=<n> policy=1 settlement=1 rtl=1 en=1 pad=1 i18n=1

const SettlementScene = preload("res://settlement_editor.tscn")
const PolicyScene = preload("res://policy_editor.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const PACK_DIR_NAME := "rtl_editors_packs"
const VIEWPORT := Vector2i(1920, 1080)
const SCREEN_W := 1920.0

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _pseudo: Dictionary = {}
var _settlement
var _policy
var _pack_dir := ""
var _settlement_baseline := {}
var _policy_baseline := {}
var _settlement_checksum := ""
var _policy_checksum := ""
var _en_settlement_row := ""
var _en_policy_row := ""
var _en_settlement_message := ""
var _expected_policy_income := ""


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
	var sample := str(_pseudo.get("base.ui.settlement_editor.title", ""))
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
	# RTL locale pack. The pseudo override table supplies text; the pack owns
	# direction and proves an explicit `direction` field wins over the table.
	_write_pack(_pack_dir.path_join("ar.json"), {
		"code": "ar",
		"name": "RTL editors smoke",
		"version": 1,
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "RTL editors smoke"},
	})
	# LTR pack proving an explicit direction can also opt out of the table.
	_write_pack(_pack_dir.path_join("fr.json"), {
		"code": "fr",
		"name": "LTR editors override",
		"version": 1,
		"direction": "ltr",
		"keys": {"base.ui.menu.title": "LTR editors smoke"},
	})
	WorldI18n.set_language_pack_dir(_pack_dir, true)


func _find_scroll(control: Control) -> Control:
	var node = control
	while node != null:
		if node is ScrollContainer:
			return node
		node = node.get_parent()
	return null


func _settlement_main_controls() -> Dictionary:
	return {
		"root": _settlement,
		"title": _settlement._title_label,
		"list_panel": _settlement._list.get_parent(),
		"columns": _settlement._form_title.get_parent().get_parent(),
		"detail_panel": _settlement._detail_title.get_parent(),
		"form_panel": _settlement._form_title.get_parent(),
		"form_grid": _settlement._name_edit.get_parent(),
		"toolbar": _settlement._toolbar_buttons["found"].get_parent(),
		"actions": _settlement._action_buttons["claim"].get_parent(),
		"found": _settlement._toolbar_buttons["found"],
		"new_session": _settlement._toolbar_buttons["new_session"],
		"claim": _settlement._action_buttons["claim"],
		"list": _settlement._list,
		"name_edit": _settlement._name_edit,
		"role_option": _settlement._role_option,
		"page_prev": _settlement._page_prev,
		"page_next": _settlement._page_next,
		"state_label": _settlement._state_label,
		"detail_label": _settlement._detail_label,
		"message": _settlement._message_label,
	}


func _settlement_numeric_controls() -> Array:
	return [
		_settlement._name_edit,
		_settlement._role_option,
		_settlement._x_spin,
		_settlement._z_spin,
		_settlement._radius_spin,
		_settlement._player_spin,
		_settlement._tax_spin,
	]


func _settlement_modal_controls() -> Dictionary:
	return {
		"modal_dim": _settlement._modal_dim,
		"modal_title": _settlement._modal_title,
		"modal_body": _settlement._modal_body,
		"modal_error": _settlement._modal_error,
		"modal_cancel": _settlement._modal_cancel,
		"modal_confirm": _settlement._modal_confirm,
	}


func _policy_main_controls() -> Dictionary:
	var form_scroll: Control = _find_scroll(_policy._name_edit)
	return {
		"root": _policy,
		"title": _policy._title_label,
		"list_panel": _policy._list.get_parent().get_parent(),
		"columns": (_policy._list.get_parent().get_parent() as Control).get_parent(),
		"form_scroll": form_scroll,
		"form_grid": _policy._name_edit.get_parent(),
		"toolbar": _policy._seed_edit.get_parent(),
		"preset_row": _policy._preset_buttons["residential"].get_parent(),
		"apply_seed": _policy._apply_seed_button,
		"new_session": _policy._new_session_button,
		"list": _policy._list,
		"name_edit": _policy._name_edit,
		"allowlist_edit": _policy._allowlist_edit,
		"construction": _policy._construction,
		"preset_residential": _policy._preset_buttons["residential"],
		"preset_balanced": _policy._preset_buttons["balanced"],
		"preset_status": _policy._preset_status_label,
		"saved_list": _policy._saved_preset_list,
		"state_label": _policy._state_label,
		"message": _policy._message_label,
		"rate_projection": _policy._rate_projection_label,
	}


func _policy_numeric_controls() -> Array:
	var controls := [
		_policy._seed_edit,
		_policy._remove_id,
		_policy._name_edit,
		_policy._allowlist_edit,
		_policy._saved_preset_name_edit,
		_policy._center_x,
		_policy._center_z,
		_policy._radius,
		_policy._tax,
		_policy._funding,
	]
	for zone in ["residential", "commercial", "industrial"]:
		var row: Dictionary = _policy._rate_rows.get(zone, {})
		controls.append(row.get("spin", null))
	return controls


func _policy_saved_confirm_controls() -> Dictionary:
	return {
		"saved_confirm_row": _policy._saved_delete_confirm_row,
		"saved_prompt": _policy._saved_delete_prompt_label,
		"saved_cancel": _policy._saved_delete_cancel_button,
		"saved_confirm": _policy._saved_delete_confirm_button,
	}


func _capture_rects(controls: Dictionary) -> Dictionary:
	var rects := {}
	for key in controls:
		rects[key] = _rect(controls[key])
	return rects


func _check_direction_controls(
	controls: Dictionary, expect_rtl: bool, prefix: String, skip_keys: Array = []
) -> void:
	for key in controls:
		if skip_keys.has(key):
			continue
		var control = controls[key]
		if not (control is Control) or not is_instance_valid(control):
			continue
		_check(
			(control as Control).is_layout_rtl() == expect_rtl,
			"%s.%s_%s" % [prefix, str(key), "rtl" if expect_rtl else "ltr"]
		)


func _check_editor_direction(
	editor_name: String,
	root: Control,
	controls: Dictionary,
	expect_rtl: bool,
	numeric_controls: Array,
	prefix: String
) -> void:
	var expected_layout := (
		Control.LAYOUT_DIRECTION_RTL if expect_rtl else Control.LAYOUT_DIRECTION_LTR
	)
	_check(root.layout_direction == expected_layout, "%s.%s_root_layout" % [prefix, editor_name])
	_check(root.is_layout_rtl() == expect_rtl, "%s.%s_root_effective" % [prefix, editor_name])
	_check(
		str(root.ui_direction()) == ("rtl" if expect_rtl else "ltr"),
		"%s.%s_ui_direction" % [prefix, editor_name]
	)
	var skip: Array = ["root"]
	if editor_name == "settlement":
		skip.append("name_edit")
		skip.append("role_option")
	elif editor_name == "policy":
		skip.append("name_edit")
		skip.append("allowlist_edit")
	_check_direction_controls(controls, expect_rtl, "%s.%s" % [prefix, editor_name], skip)
	# Numeric inputs deliberately keep LTR so digits/seeds/coordinates/ids
	# never flip inside the mirrored form; they are still laid out by the
	# mirrored container grid.
	for control in numeric_controls:
		if control == null or not is_instance_valid(control):
			continue
		_check(not (control as Control).is_layout_rtl(), "%s.%s_numeric_ltr" % [prefix, editor_name])


func _check_de_or_en_order(prefix: String, expect_ltr: bool) -> void:
	var settlement_detail_x := _rect(_settlement._detail_title.get_parent()).position.x
	var settlement_form_x := _rect(_settlement._form_title.get_parent()).position.x
	var settlement_found_x := _rect(_settlement._toolbar_buttons["found"]).position.x
	var settlement_new_x := _rect(_settlement._toolbar_buttons["new_session"]).position.x
	var settlement_label_x := _rect(_settlement._name_edit.get_parent().get_child(0)).position.x
	var settlement_name_x := _rect(_settlement._name_edit).position.x
	var policy_list_x := _rect(_policy._list.get_parent().get_parent()).position.x
	var policy_form_x := _rect(_find_scroll(_policy._name_edit)).position.x
	var policy_seed_x := _rect(_policy._seed_edit).position.x
	var policy_new_x := _rect(_policy._new_session_button).position.x
	var policy_res_x := _rect(_policy._preset_buttons["residential"]).position.x
	var policy_balanced_x := _rect(_policy._preset_buttons["balanced"]).position.x
	if expect_ltr:
		_check(settlement_detail_x < settlement_form_x, prefix + ".settlement_columns")
		_check(settlement_found_x < settlement_new_x, prefix + ".settlement_toolbar")
		_check(settlement_label_x < settlement_name_x, prefix + ".settlement_grid")
		_check(policy_list_x < policy_form_x, prefix + ".policy_columns")
		_check(policy_seed_x < policy_new_x, prefix + ".policy_toolbar")
		_check(policy_res_x < policy_balanced_x, prefix + ".policy_presets")
	else:
		_check(settlement_detail_x > settlement_form_x, prefix + ".settlement_columns_flipped")
		_check(settlement_found_x > settlement_new_x, prefix + ".settlement_toolbar_flipped")
		_check(settlement_label_x > settlement_name_x, prefix + ".settlement_grid_flipped")
		_check(policy_list_x > policy_form_x, prefix + ".policy_columns_flipped")
		_check(policy_seed_x > policy_new_x, prefix + ".policy_toolbar_flipped")
		_check(policy_res_x > policy_balanced_x, prefix + ".policy_presets_flipped")


func _check_rects_x_match(baseline: Dictionary, current: Dictionary, prefix: String) -> void:
	for key in baseline:
		if not current.has(key):
			_check(false, "%s.%s_missing" % [prefix, str(key)])
			continue
		var before: Rect2 = baseline[key]
		var after: Rect2 = current[key]
		_check(
			absf(before.position.x - after.position.x) <= 0.5
				and absf(before.size.x - after.size.x) <= 0.5,
			"%s.%s_x" % [prefix, str(key)]
		)


func _spawn_and_seed_editors() -> void:
	_settlement = SettlementScene.instantiate()
	add_child(_settlement)
	_policy = PolicyScene.instantiate()
	add_child(_policy)
	await _frames(3)

	# Force EN at deterministic C locale start, then seed each editor through
	# its own local bridge only (no save/load, no schema change).
	_settlement._i18n.set_locale("en")
	_policy._i18n.set_locale("en")
	_settlement._reset_session(false)
	_policy._reset_session(false)

	var found_commons: Dictionary = _settlement._found("RTL Commons", 0, 0, 256)
	var found_keep: Dictionary = _settlement._found("RTL Keep", 1024, 0, 256)
	var claimed: Dictionary = _settlement._claim(2, 7)
	var invited: Dictionary = _settlement._invite(2, 9, "manager")
	var taxed: Dictionary = _settlement._set_tax(2, 12)
	_check(
		bool(found_commons.get("ok", false))
			and bool(found_keep.get("ok", false))
			and bool(claimed.get("ok", false))
			and bool(invited.get("ok", false))
			and bool(taxed.get("ok", false)),
		"setup.settlement_bridge"
	)
	_settlement._select(2)
	_settlement._x_spin.set_value_no_signal(1234.0)
	_settlement._z_spin.set_value_no_signal(-567.0)
	_settlement._radius_spin.set_value_no_signal(512.0)
	_settlement._refresh()

	_policy._set_form(
		"RTL Riverside", 0.0, 0.0, 64.0, 1.25, 75.0, true, "base:workshop"
	)
	var created_first: Dictionary = _policy._create_from_form()
	_policy._set_form("RTL Harbour", 96.0, 0.0, 32.0, 2.0, 150.0, false, "")
	var created_second: Dictionary = _policy._create_from_form()
	_check(
		bool(created_first.get("ok", false)) and bool(created_second.get("ok", false)),
		"setup.policy_bridge"
	)
	_policy._select_policy(1)
	_policy._refresh_rate_rows()
	await _frames(3)

	_settlement_checksum = str(_settlement._core.settlements().get("checksum", ""))
	_policy_checksum = str(
		_policy._core.district_policies_state(_policy._seed).get("checksum", "")
	)
	var projection: Dictionary = _policy._rate_projection()
	_expected_policy_income = _policy._i18n.format_float(
		float(projection.get("monthly_income", 0.0)), 0
	)


func _check_en_baseline() -> void:
	_check(_settlement._i18n.locale() == "en", "en.settlement_locale")
	_check(_policy._i18n.locale() == "en", "en.policy_locale")
	_check_editor_direction(
		"settlement", _settlement, _settlement_main_controls(), false,
		_settlement_numeric_controls(), "en"
	)
	_check_editor_direction(
		"policy", _policy, _policy_main_controls(), false,
		_policy_numeric_controls(), "en"
	)
	_check_de_or_en_order("en", true)

	_check(_settlement._title_label.text == _settlement._i18n.t(
		"base.ui.settlement_editor.title"
	), "en.settlement_title")
	_check(_settlement._list.item_count == 2, "en.settlement_list_count")
	var settlement_row: String = _settlement._list.get_item_text(1)
	_check(
		settlement_row.contains("#2") and settlement_row.contains("RTL Keep")
			and settlement_row.contains("12%") and settlement_row.contains("7:owner"),
		"en.settlement_row_values"
	)
	_check(
		_settlement._name_edit.text == "RTL Keep"
			and int(_settlement._x_spin.value) == 1234
			and int(_settlement._z_spin.value) == -567
			and int(_settlement._radius_spin.value) == 512
			and int(_settlement._tax_spin.value) == 12
			and int(_settlement._player_spin.value) == 1,
		"en.settlement_input_values"
	)
	_check(
		int(_settlement._list.get_item_metadata(0)) == 1
			and int(_settlement._list.get_item_metadata(1)) == 2,
		"en.settlement_ids"
	)
	_check(_settlement._detail_label.text.contains("RTL Keep"), "en.settlement_detail")
	_en_settlement_row = settlement_row
	_en_settlement_message = _settlement._message_label.text
	_settlement_baseline = _capture_rects(_settlement_main_controls())

	_check(_policy._title_label.text == "District policy editor", "en.policy_title")
	_check(_policy._list.item_count == 2, "en.policy_list_count")
	var policy_row: String = _policy._list.get_item_text(0)
	_check(
		policy_row.contains("#1") and policy_row.contains("RTL Riverside")
			and policy_row.contains("allowlist 1"),
		"en.policy_row_values"
	)
	_check(
		_policy._name_edit.text == "RTL Riverside"
			and _policy._allowlist_edit.text == "base:workshop"
			and absf(_policy._tax.value - 1.25) < 0.0001
			and absf(_policy._funding.value - 75.0) < 0.0001
			and _policy._construction.button_pressed,
		"en.policy_form_values"
	)
	_check(
		int(_policy._list.get_item_metadata(0)) == 1
			and int(_policy._list.get_item_metadata(1)) == 2,
		"en.policy_ids"
	)
	_check(
		_policy._preset_buttons["residential"].text == _policy._i18n.t(
			"base.ui.policy_presets.residential"
		),
		"en.policy_preset_label"
	)
	_en_policy_row = policy_row
	_policy_baseline = _capture_rects(_policy_main_controls())


func _refresh_editors() -> void:
	_settlement._refresh()
	_settlement._refresh_accessibility()
	_policy._refresh_preset_labels()
	_policy._refresh_rate_rows()
	_policy._refresh()


func _check_de_unaffected() -> void:
	_settlement._i18n.set_locale("de")
	_policy._i18n.set_locale("de")
	_refresh_editors()
	await _frames(3)
	_check(_settlement._i18n.locale() == "de", "de.settlement_locale")
	_check(_policy._i18n.locale() == "de", "de.policy_locale")
	_check_editor_direction(
		"settlement", _settlement, _settlement_main_controls(), false,
		_settlement_numeric_controls(), "de"
	)
	_check_editor_direction(
		"policy", _policy, _policy_main_controls(), false,
		_policy_numeric_controls(), "de"
	)
	_check_de_or_en_order("de", true)
	_check(_settlement._i18n.t("base.ui.settlement_editor.title")
		!= "Settlement ownership editor", "de.settlement_title")
	_check(_settlement._state_label.text.contains("2.026"), "de.settlement_number")
	_check(_policy._i18n.t("base.ui.policy_presets.residential")
		!= "Residential", "de.policy_preset_title")
	_check(
		_policy._preset_buttons["residential"].text == _policy._i18n.t(
			"base.ui.policy_presets.residential"
		),
		"de.policy_preset_label"
	)
	_check(_policy._state_label.text.contains("2.026"), "de.policy_number")

	# DE must not leave any mirroring or geometry drift behind.
	_settlement._i18n.set_locale("en")
	_policy._i18n.set_locale("en")
	_refresh_editors()
	await _frames(3)
	_check_editor_direction(
		"settlement", _settlement, _settlement_main_controls(), false,
		_settlement_numeric_controls(), "en_after_de"
	)
	_check_editor_direction(
		"policy", _policy, _policy_main_controls(), false,
		_policy_numeric_controls(), "en_after_de"
	)
	_check_de_or_en_order("en_after_de", true)
	_check_rects_x_match(
		_settlement_baseline, _capture_rects(_settlement_main_controls()),
		"en_after_de.settlement"
	)
	_check_rects_x_match(
		_policy_baseline, _capture_rects(_policy_main_controls()),
		"en_after_de.policy"
	)


func _enter_pseudo_rtl() -> void:
	_settlement._i18n.set_override_table(_pseudo)
	_policy._i18n.set_override_table(_pseudo)
	_settlement._i18n.set_locale("ar")
	_policy._i18n.set_locale("ar")
	_settlement._refresh()
	_settlement._set_message(
		_settlement._i18n.t("base.ui.settlement_editor.ready"), false
	)
	_policy._refresh_preset_labels()
	_policy._refresh_rate_rows()
	_policy._refresh()
	await _frames(3)


func _check_rtl_mirror_and_pseudo() -> void:
	await _enter_pseudo_rtl()
	_check(
		_settlement._i18n.locale() == "ar" and _settlement._i18n.direction() == "rtl",
		"rtl.settlement_locale"
	)
	_check(
		_policy._i18n.locale() == "ar" and _policy._i18n.direction() == "rtl",
		"rtl.policy_locale"
	)
	_check_editor_direction(
		"settlement", _settlement, _settlement_main_controls(), true,
		_settlement_numeric_controls(), "rtl"
	)
	_check_editor_direction(
		"policy", _policy, _policy_main_controls(), true,
		_policy_numeric_controls(), "rtl"
	)
	_check_de_or_en_order("rtl", false)

	# Pseudo-RTL continues through localized settlement/preset/rate strings.
	var settlement_row: String = _settlement._list.get_item_text(1)
	_check(
		settlement_row.contains("\u2067") and settlement_row.contains("«")
			and settlement_row.contains("\u2069") and settlement_row.contains("\u200f"),
		"rtl.settlement_row_bidi"
	)
	_check(
		settlement_row.contains("RTL Keep") and settlement_row.contains("#2")
			and settlement_row.contains("12%") and settlement_row.contains("7:owner")
			and settlement_row.contains("9:manager"),
		"rtl.settlement_row_values"
	)
	_check(
		_settlement._detail_label.text.contains("\u2067")
			and _settlement._detail_label.text.contains("RTL Keep")
			and _settlement._detail_label.text.contains("12"),
		"rtl.settlement_detail_pseudo"
	)
	_check(
		_settlement._state_label.text.contains("\u2067")
			and _settlement._state_label.text.contains("2,026"),
		"rtl.settlement_state_pseudo"
	)
	_check(
		_settlement._message_label.text.contains("\u2067"),
		"rtl.settlement_message_pseudo"
	)
	_check(
		_settlement._name_edit.text == "RTL Keep"
			and int(_settlement._x_spin.value) == 1234
			and int(_settlement._z_spin.value) == -567
			and int(_settlement._radius_spin.value) == 512
			and int(_settlement._tax_spin.value) == 12,
		"rtl.settlement_values_unchanged"
	)
	_check(
		int(_settlement._list.get_item_metadata(0)) == 1
			and int(_settlement._list.get_item_metadata(1)) == 2,
		"rtl.settlement_ids_unchanged"
	)
	_check(
		_settlement._i18n.format_int(1234) == "1,234"
			and _settlement._i18n.format_float(1234.5, 1) == "1,234.5",
		"rtl.settlement_numbers_ltr"
	)
	_check(
		_settlement._a11y_no_leak(_settlement.accessibility_snapshot())
			and (_settlement.accessibility_snapshot()["counts"] as Dictionary)["unlabelled"].is_empty(),
		"rtl.settlement_a11y"
	)

	_check(
		_policy._preset_buttons["residential"].text.contains("\u2067")
			and _policy._preset_buttons["residential"].text.contains("«"),
		"rtl.policy_preset_bidi"
	)
	_check(
		_policy._preset_status_label.text.contains("\u2067"),
		"rtl.policy_status_bidi"
	)
	_check(
		_policy._rate_projection_label.text.contains("\u2067")
			and _policy._rate_projection_label.text.contains(_expected_policy_income),
		"rtl.policy_projection_pseudo"
	)
	_check(
		_policy._name_edit.text == "RTL Riverside"
			and _policy._allowlist_edit.text == "base:workshop"
			and absf(_policy._tax.value - 1.25) < 0.0001
			and absf(_policy._funding.value - 75.0) < 0.0001
			and _policy._construction.button_pressed,
		"rtl.policy_values_unchanged"
	)
	_check(
		int(_policy._list.get_item_metadata(0)) == 1
			and int(_policy._list.get_item_metadata(1)) == 2
			and _policy._list.get_item_text(0).contains("RTL Riverside")
			and _policy._list.get_item_text(0).contains("#1"),
		"rtl.policy_ids_values_unchanged"
	)
	_check(
		_policy._i18n.format_int(1234) == "1,234"
			and _policy._i18n.format_float(1234.5, 1) == "1,234.5",
		"rtl.policy_numbers_ltr"
	)
	_check(
		_policy._a11y_no_leak(_policy.accessibility_snapshot())
			and (_policy.accessibility_snapshot()["counts"] as Dictionary)["unlabelled"].is_empty(),
		"rtl.policy_a11y"
	)

	# An explicit LTR pack override keeps both layouts LTR, then RTL resumes.
	_settlement._i18n.set_locale("fr")
	_policy._i18n.set_locale("fr")
	await _frames(3)
	_check(
		_settlement._i18n.direction() == "ltr" and _policy._i18n.direction() == "ltr",
		"pack.ltr_override_direction"
	)
	_check(
		_settlement.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and _policy.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and not _settlement._detail_label.is_layout_rtl()
			and not _policy._title_label.is_layout_rtl(),
		"pack.ltr_override_layout"
	)
	_settlement._i18n.set_locale("ar")
	_policy._i18n.set_locale("ar")
	await _frames(3)
	_check(
		_settlement.layout_direction == Control.LAYOUT_DIRECTION_RTL
			and _policy.layout_direction == Control.LAYOUT_DIRECTION_RTL
			and _settlement._detail_label.is_layout_rtl()
			and _policy._title_label.is_layout_rtl(),
		"pack.rtl_restored"
	)


func _check_settlement_pad_rtl() -> void:
	# Start on the first row so Up crosses to the toolbar, matching the
	# deterministic focus model; then select the owned id 2 for the modal.
	_settlement._select(1)
	_settlement._focus_group = "rows"
	_settlement._focus_toolbar = 0
	_settlement._focus_action = 0
	_settlement._gamepad_active = false
	var pad: Dictionary = _settlement.gamepad_action("ui_up")
	_check(
		str(pad["group"]) == "toolbar" and int(pad["toolbar"]) == 0,
		"pad.settlement_rows_to_toolbar"
	)
	pad = _settlement.gamepad_action("ui_right")
	_check(int(pad["toolbar"]) == 1, "pad.settlement_toolbar_right")
	pad = _settlement.gamepad_action("ui_left")
	_check(int(pad["toolbar"]) == 0, "pad.settlement_toolbar_left")

	# Open the release confirmation with the pad, mirror its buttons, cycle
	# Cancel/Confirm focus, then close with Cancel.
	_settlement._select(2)
	var selected_before: int = _settlement._selected_id
	_settlement._focus_group = "actions"
	_settlement._focus_action = 7
	pad = _settlement.gamepad_action("ui_accept")
	_check(
		_settlement._modal_open and bool(pad["modal"])
			and _settlement._modal_dim.visible,
		"pad.settlement_modal_open"
	)
	_check(
		_settlement._modal_title.text.contains("\u2067")
			and _settlement._modal_title.text.contains("2"),
		"rtl.settlement_modal_pseudo"
	)
	_check_direction_controls(
		_settlement_modal_controls(), true, "rtl.settlement_modal"
	)
	await _frames(1)
	var modal_panel: Control = _settlement._modal_cancel.get_parent().get_parent().get_parent()
	var modal_rect := _rect(modal_panel)
	_check(
		modal_rect.position.x >= -0.5 and modal_rect.end.x <= SCREEN_W + 0.5,
		"rtl.settlement_modal_inside"
	)
	_check(
		_rect(_settlement._modal_cancel).position.x
			> _rect(_settlement._modal_confirm).position.x,
		"rtl.settlement_modal_buttons_flipped"
	)
	pad = _settlement.gamepad_action("ui_right")
	_check(int(pad["modal_focus"]) == 1, "pad.settlement_modal_right")
	pad = _settlement.gamepad_action("ui_left")
	_check(int(pad["modal_focus"]) == 0, "pad.settlement_modal_left")
	pad = _settlement.gamepad_action("ui_cancel")
	_check(
		not _settlement._modal_open and not bool(pad["modal"])
			and not _settlement._modal_dim.visible,
		"pad.settlement_modal_close"
	)
	_check(_settlement._selected_id == selected_before, "pad.settlement_selection_preserved")

	# Reopen and close with Esc; keyboard clears pad modality without mutating.
	_settlement._focus_group = "actions"
	_settlement._focus_action = 7
	_settlement.gamepad_action("ui_accept")
	_check(_settlement._modal_open, "pad.settlement_modal_reopen")
	_settlement._press_editor_key(KEY_ESCAPE)
	_check(
		not _settlement._modal_open and not _settlement._gamepad_active,
		"pad.settlement_modal_esc_close"
	)
	_check(
		str(_settlement._core.settlements().get("checksum", "")) == _settlement_checksum,
		"pad.settlement_readonly"
	)


func _check_policy_pad_rtl() -> void:
	_policy._gamepad_focus = "list"
	_policy._gamepad_active = false
	var pad: Dictionary = _policy.gamepad_action("ui_right")
	_check(str(pad["focus"]) == "apply_seed", "pad.policy_focus_right")
	pad = _policy.gamepad_action("ui_left")
	_check(str(pad["focus"]) == "list", "pad.policy_focus_left")

	# Save the pending form as a profile preset (isolated temp user dir only),
	# open its inline delete confirmation with pad Accept, and close with pad
	# Cancel without changing the preset or the bridge registry.
	var saved: Dictionary = _policy.save_current_form_as_preset("RTL Preset")
	_check(
		bool(saved.get("ok", false)) and _policy.saved_preset_count() == 1
			and _policy._saved_preset_list.item_count == 1
			and _policy._selected_saved_index() == 0,
		"pad.policy_preset_saved"
	)
	_check(
		_policy._saved_preset_list.get_item_text(0).contains("\u2067")
			and _policy._saved_preset_list.get_item_text(0).contains("RTL Preset"),
		"rtl.policy_saved_row_pseudo"
	)
	_policy._gamepad_focus = "saved_delete"
	pad = _policy.gamepad_action("ui_accept")
	_check(
		_policy._saved_delete_name == "RTL Preset"
			and _policy._saved_delete_confirm_row.visible,
		"pad.policy_confirm_open"
	)
	_check(
		_policy._saved_delete_prompt_label.text.contains("\u2067")
			and _policy._saved_delete_prompt_label.text.contains("RTL Preset"),
		"rtl.policy_confirm_pseudo"
	)
	_check_direction_controls(
		_policy_saved_confirm_controls(), true, "rtl.policy_confirm"
	)
	await _frames(1)
	_check(
		_policy._saved_delete_cancel_button.is_visible_in_tree()
			and _policy._saved_delete_confirm_button.is_visible_in_tree(),
		"rtl.policy_confirm_visible"
	)
	_check(
		_rect(_policy._saved_delete_cancel_button).position.x
			> _rect(_policy._saved_delete_confirm_button).position.x,
		"rtl.policy_confirm_buttons_flipped"
	)
	_check(
		str(_policy._gamepad_focus) == "saved_delete_cancel",
		"pad.policy_confirm_cancel_default"
	)
	pad = _policy.gamepad_action("ui_right")
	_check(str(pad["focus"]) == "saved_delete_confirm", "pad.policy_confirm_right")
	pad = _policy.gamepad_action("ui_left")
	_check(str(pad["focus"]) == "saved_delete_cancel", "pad.policy_confirm_left")
	pad = _policy.gamepad_action("ui_cancel")
	_check(
		_policy._saved_delete_name.is_empty()
			and not _policy._saved_delete_confirm_row.visible
			and _policy.saved_preset_count() == 1,
		"pad.policy_confirm_cancel_close"
	)

	# Reopen via pad and cancel with keyboard Esc; focus returns to Delete.
	_policy._gamepad_focus = "saved_delete"
	_policy.gamepad_action("ui_accept")
	_check(
		not _policy._saved_delete_name.is_empty()
			and _policy._saved_delete_confirm_row.visible,
		"pad.policy_confirm_reopen"
	)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	_policy._unhandled_input(esc)
	_check(
		_policy._saved_delete_name.is_empty()
			and not _policy._saved_delete_confirm_row.visible
			and _policy.saved_preset_count() == 1,
		"pad.policy_confirm_esc_close"
	)
	_check(
		str(_policy._core.district_policies_state(_policy._seed).get("checksum", ""))
			== _policy_checksum,
		"pad.policy_readonly"
	)

	# Remove the throwaway preset through the normal confirm path so the
	# isolated profile file ends clean; the bridge registry stays untouched.
	_policy.request_delete_saved_preset("RTL Preset")
	_policy.confirm_delete_saved_preset()
	_check(
		_policy.saved_preset_count() == 0
			and str(_policy._core.district_policies_state(_policy._seed).get("checksum", ""))
				== _policy_checksum,
		"pad.policy_preset_cleanup"
	)


func _check_en_restore() -> void:
	_settlement._i18n.set_override_table({})
	_policy._i18n.set_override_table({})
	_settlement._i18n.set_locale("en")
	_policy._i18n.set_locale("en")
	_refresh_editors()
	_settlement._set_message(_en_settlement_message, false)
	await _frames(3)
	_check(
		_settlement._i18n.locale() == "en" and _policy._i18n.locale() == "en"
			and _settlement._i18n.direction() == "ltr"
			and _policy._i18n.direction() == "ltr",
		"switch.en_direction"
	)
	_check_editor_direction(
		"settlement", _settlement, _settlement_main_controls(), false,
		_settlement_numeric_controls(), "en_restored"
	)
	_check_editor_direction(
		"policy", _policy, _policy_main_controls(), false,
		_policy_numeric_controls(), "en_restored"
	)
	_check_de_or_en_order("en_restored", true)
	_check_rects_x_match(
		_settlement_baseline, _capture_rects(_settlement_main_controls()),
		"en_restored.settlement"
	)
	_check_rects_x_match(
		_policy_baseline, _capture_rects(_policy_main_controls()),
		"en_restored.policy"
	)
	var settlement_row: String = _settlement._list.get_item_text(1)
	_check(
		not settlement_row.contains("\u2067") and settlement_row == _en_settlement_row,
		"switch.settlement_row_restored"
	)
	_check(
		_settlement._name_edit.text == "RTL Keep"
			and int(_settlement._x_spin.value) == 1234
			and int(_settlement._z_spin.value) == -567
			and int(_settlement._radius_spin.value) == 512
			and int(_settlement._tax_spin.value) == 12,
		"switch.settlement_values_restored"
	)
	var policy_row: String = _policy._list.get_item_text(0)
	_check(
		not _policy._preset_buttons["residential"].text.contains("\u2067")
			and _policy._preset_buttons["residential"].text == _policy._i18n.t(
				"base.ui.policy_presets.residential"
			)
			and policy_row == _en_policy_row,
		"switch.policy_labels_restored"
	)
	_check(
		_policy._name_edit.text == "RTL Riverside"
			and _policy._allowlist_edit.text == "base:workshop"
			and absf(_policy._tax.value - 1.25) < 0.0001
			and absf(_policy._funding.value - 75.0) < 0.0001,
		"switch.policy_values_restored"
	)
	_check(
		str(_settlement._core.settlements().get("checksum", "")) == _settlement_checksum,
		"readonly.settlement_checksum"
	)
	_check(
		str(_policy._core.district_policies_state(_policy._seed).get("checksum", ""))
			== _policy_checksum,
		"readonly.policy_checksum"
	)


func _run() -> void:
	_load_pseudo()
	if _failures.size() > 0:
		return _report()
	_setup_pack_dir()
	await _spawn_and_seed_editors()
	_check_en_baseline()
	await _check_de_unaffected()
	await _check_rtl_mirror_and_pseudo()
	await _check_settlement_pad_rtl()
	await _check_policy_pad_rtl()
	await _check_en_restore()
	_report()


func _report() -> void:
	if not _pack_dir.is_empty():
		_remove_dir_tree(_pack_dir)
	if _failures.is_empty():
		print(
			"RTL_EDITORS status=ok checks=%d policy=1 settlement=1 rtl=1 en=1 pad=1 i18n=1"
				% _checks
		)
		get_tree().quit(0)
		return
	push_error("RTL editors smoke failed: " + ", ".join(_failures))
	print(
		"RTL_EDITORS status=error checks=%d failures=%s"
			% [_checks, ",".join(_failures)]
	)
	get_tree().quit(1)
