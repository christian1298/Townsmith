extends SceneTree

## Headless contract for per-pack number formats (docs/16 §11f, docs/100 B-127).
##
## Covers:
## - built-in EN (`1,234.5`) and DE (`1.234,5`) output, including negative
##   numbers, zero, large values, rounding, and NaN/unreadable fallbacks;
## - the loader accepts a valid `number_format` (`group` / `decimal` /
##   `group_size`, tokens, size 1..4) and reports malformed declarations as
##   `number_format_valid: false` with a reason while keeping the pack strings;
## - an invalid declaration is ignored wholesale (fallback to the locale
##   default, no partial group/decimal/size apply);
## - a pack's format survives locale switches, updates on reload, and removal
##   restores the EN fallback for formatting and strings;
## - localized templates interpolate the active pack's formatted numbers;
## - RTL/pseudo compatibility (direction and override table unchanged) and
##   no save/settings/pack writes.
##
## Run it with:
##   godot --headless --path godot --script res://pack_numbers_smoke.gd
##
## `scripts/smoke_pack_numbers.sh` asserts the marker:
##   PACK_NUMBERS status=ok checks=<n> default=1 custom=1 negative=1 invalid=1 fallback=1 remove=1 i18n=1 readonly=1

const LanguagePacks = preload("res://language_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")

const PACK_DIR := "pack_numbers_smoke"
const TEMPLATE_KEY := "base.ui.smoke.amount"

var _status := "ok"
var _checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_user_data_dir().path_join(PACK_DIR)
	_remove_dir_tree(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	_write_pack(dir.path_join("fr.json"), {
		"code": "fr",
		"name": "Français",
		"number_format": {"group": " ", "decimal": ",", "group_size": 3},
		"keys": {
			"base.ui.menu.title": "Villeforge",
			TEMPLATE_KEY: "Total {amount} ({percent}%)",
		},
	})
	_write_pack(dir.path_join("gsw.json"), {
		"code": "gsw",
		"name": "Schwiizertüütsch",
		"number_format": {"group": "apostrophe", "decimal": ".", "group_size": 3},
		"keys": {"base.ui.menu.title": "Stadt"},
	})
	_write_pack(dir.path_join("hi.json"), {
		"code": "hi",
		"number_format": {"group": "_", "decimal": ".", "group_size": 4},
		"keys": {"base.ui.menu.title": "Nagar"},
	})
	_write_pack(dir.path_join("eo.json"), {
		"code": "eo",
		"number_format": {"group": "none", "decimal": ",", "group_size": 3},
		"keys": {"base.ui.menu.title": "Urbo"},
	})
	_write_pack(dir.path_join("ar.json"), {
		"code": "ar",
		"name": "العربية",
		"direction": "rtl",
		"number_format": {"group": ".", "decimal": ",", "group_size": 3},
		"keys": {
			"base.ui.menu.title": "مدينة",
			TEMPLATE_KEY: "المجموع {amount}",
		},
	})
	_write_pack(dir.path_join("zz.json"), {
		"code": "zz",
		"number_format": {"group": ".", "decimal": ".", "group_size": 3},
		"keys": {"base.ui.menu.title": "Broken separators"},
	})
	_write_pack(dir.path_join("yy.json"), {
		"code": "yy",
		"number_format": {
			"group": " ",
			"decimal": "",
			"group_size": 5,
			"extra": 1,
		},
		"keys": {"base.ui.menu.title": "Broken fields"},
	})
	_write_pack(dir.path_join("xx.json"), {
		"code": "xx",
		"number_format": "bad",
		"keys": {"base.ui.menu.title": "Broken type"},
	})
	_write_pack(dir.path_join("qq.json"), {
		"code": "qq",
		"number_format": {"group": "5", "decimal": "+", "group_size": 0},
		"keys": {"base.ui.menu.title": "Broken chars"},
	})
	_write_pack(dir.path_join("nn.json"), {
		"code": "nn",
		"number_format": {"group": "comma", "decimal": "none", "group_size": 3},
		"keys": {"base.ui.menu.title": "Broken token"},
	})

	WorldI18n.set_language_pack_dir(dir, true)

	_check_defaults()
	_check_loader(dir)
	_check_custom()
	_check_invalid()
	_check_template_and_rtl()
	_check_readonly(dir)
	_check_remove_and_reload(dir)

	WorldI18n.set_language_pack_dir("")
	_remove_dir_tree(dir)

	if _status == "ok":
		print(
			"PACK_NUMBERS status=ok checks=%d default=1 custom=1 negative=1 invalid=1 fallback=1 remove=1 i18n=1 readonly=1"
			% _checks
		)
		quit(0)
	else:
		push_error("Pack numbers smoke failed: %s" % _status)
		print("PACK_NUMBERS status=error checks=%d problem=%s" % [_checks, _status])
		quit(1)


func _check(condition: bool, problem: String) -> void:
	_checks += 1
	if not condition and _status == "ok":
		_status = problem


func _check_defaults() -> void:
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	# Built-in EN is exactly today's output.
	_check(en.number_format() == {"group": ",", "decimal": ".", "group_size": 3}, "en_format")
	_check(en.format_int(0) == "0", "en_zero")
	_check(en.format_int(1234567) == "1,234,567", "en_group")
	_check(en.format_int(-1234567) == "-1,234,567", "en_negative")
	_check(en.format_int(1234567890123) == "1,234,567,890,123", "en_large")
	_check(en.format_float(1234.5, 1) == "1,234.5", "en_float")
	_check(en.format_float(-1234.5, 1) == "-1,234.5", "en_negative_float")
	_check(en.format_float(1234.5, 0) == "1,234", "en_zero_decimals")
	_check(en.format_float(12.349, 2) == "12.35", "en_rounding")
	_check(en.format_float(-0.0001, 2) == "0.00", "en_negative_zero")
	_check(en.format_int(1234.6) == "1,235", "en_int_rounding")
	_check(en.format_int(NAN) == "—", "en_nan")
	_check(en.format_int("not-a-number") == "0", "en_unreadable")
	# Built-in DE is exactly today's output.
	_check(de.number_format() == {"group": ".", "decimal": ",", "group_size": 3}, "de_format")
	_check(de.format_int(0) == "0", "de_zero")
	_check(de.format_int(1234567) == "1.234.567", "de_group")
	_check(de.format_int(-1234567) == "-1.234.567", "de_negative")
	_check(de.format_int(1234567890123) == "1.234.567.890.123", "de_large")
	_check(de.format_float(1234.5, 1) == "1.234,5", "de_float")
	_check(de.format_float(-1234.5, 1) == "-1.234,5", "de_negative_float")
	_check(de.format_float(1234.5, 0) == "1.234", "de_zero_decimals")
	_check(de.format_float(12.349, 2) == "12,35", "de_rounding")
	_check(de.format_float(-0.0001, 2) == "0,00", "de_negative_zero")
	_check(de.format_int(1234.6) == "1.235", "de_int_rounding")
	_check(de.format_int(NAN) == "—", "de_nan")
	# Existing localized templates keep their DE strings with locale numbers.
	_check(
		de.t(
			"base.ui.time.clock",
			{"day": de.format_int(1234), "time": "09:05"},
		) == "Tag 1.234 · 09:05",
		"de_template_unchanged"
	)
	_check(
		en.t(
			"base.ui.time.clock",
			{"day": en.format_int(1234), "time": "09:05"},
		) == "Day 1,234 · 09:05",
		"en_template_unchanged"
	)


func _check_loader(dir: String) -> void:
	var loaded := LanguagePacks.load_all(dir)
	var packs: Array = loaded.get("packs", [])
	var skipped: Array = loaded.get("skipped", [])
	_check(packs.size() == 10, "pack_count=%d" % packs.size())
	_check(skipped.is_empty(), "skipped=%d" % skipped.size())
	var fr := _find_pack(packs, "fr")
	_check(
		not fr.is_empty()
		and bool(fr.get("number_format_valid", false))
		and (fr.get("number_format_errors", []) as Array).is_empty(),
		"fr_format_valid"
	)
	_check(
		(fr.get("number_format", {}) as Dictionary) == {
			"group": " ",
			"decimal": ",",
			"group_size": 3.0,
		}
		or (fr.get("number_format", {}) as Dictionary) == {
			"group": " ",
			"decimal": ",",
			"group_size": 3,
		},
		"fr_format_parsed"
	)
	_check(LanguagePacks.number_format("gsw", packs) == {
		"group": "'",
		"decimal": ".",
		"group_size": 3,
	}, "gsw_token")
	_check(LanguagePacks.number_format("eo", packs) == {
		"group": "",
		"decimal": ",",
		"group_size": 3,
	}, "eo_none")
	_check(LanguagePacks.number_format("hi", packs) == {
		"group": "_",
		"decimal": ".",
		"group_size": 4,
	}, "hi_size_four")
	_check(LanguagePacks.number_format("en", packs) == {
		"group": ",",
		"decimal": ".",
		"group_size": 3,
	}, "en_default_with_packs")
	_check(LanguagePacks.number_format("de", packs) == {
		"group": ".",
		"decimal": ",",
		"group_size": 3,
	}, "de_default_with_packs")
	_check(LanguagePacks.number_format("zz", packs) == {
		"group": ",",
		"decimal": ".",
		"group_size": 3,
	}, "zz_default_format")
	var zz := _find_pack(packs, "zz")
	var yy := _find_pack(packs, "yy")
	var xx := _find_pack(packs, "xx")
	var qq := _find_pack(packs, "qq")
	var nn := _find_pack(packs, "nn")
	_check(not zz.is_empty() and not bool(zz.get("number_format_valid", true)), "zz_valid_false")
	_check(
		(zz.get("number_format_errors", []) as Array).has("number_format.group:same_as_decimal"),
		"zz_reason"
	)
	_check((zz.get("number_format", {}) as Dictionary).is_empty(), "zz_no_partial")
	_check((zz.get("keys", {}) as Dictionary).has("base.ui.menu.title"), "zz_strings_kept")
	_check(not yy.is_empty() and not bool(yy.get("number_format_valid", true)), "yy_valid_false")
	var yy_errors: Array = yy.get("number_format_errors", [])
	_check(yy_errors.has("number_format.extra:unknown_field"), "yy_unknown_field")
	_check(yy_errors.has("number_format.decimal:empty"), "yy_empty_decimal")
	_check(yy_errors.has("number_format.group_size:out_of_range"), "yy_group_size_range")
	_check((yy.get("number_format", {}) as Dictionary).is_empty(), "yy_no_partial")
	_check(not xx.is_empty() and not bool(xx.get("number_format_valid", true)), "xx_valid_false")
	_check(
		(xx.get("number_format_errors", []) as Array).has("number_format:invalid_type"),
		"xx_reason"
	)
	_check((xx.get("number_format", {}) as Dictionary).is_empty(), "xx_no_partial")
	_check(not qq.is_empty() and not bool(qq.get("number_format_valid", true)), "qq_valid_false")
	var qq_errors: Array = qq.get("number_format_errors", [])
	_check(qq_errors.has("number_format.group:digit"), "qq_digit")
	_check(qq_errors.has("number_format.decimal:sign"), "qq_sign")
	_check(qq_errors.has("number_format.group_size:out_of_range"), "qq_size")
	_check((qq.get("number_format", {}) as Dictionary).is_empty(), "qq_no_partial")
	_check(not nn.is_empty() and not bool(nn.get("number_format_valid", true)), "nn_valid_false")
	_check(
		(nn.get("number_format_errors", []) as Array).has("number_format.decimal:none_not_allowed"),
		"nn_reason"
	)
	_check((nn.get("number_format", {}) as Dictionary).is_empty(), "nn_no_partial")


func _check_custom() -> void:
	var fr = WorldI18n.new("fr")
	_check(fr.number_format() == {"group": " ", "decimal": ",", "group_size": 3}, "fr_active_format")
	_check(fr.format_int(0) == "0", "fr_zero")
	_check(fr.format_int(1234567) == "1 234 567", "fr_group")
	_check(fr.format_int(-1234567) == "-1 234 567", "fr_negative")
	_check(fr.format_int(1234567890123) == "1 234 567 890 123", "fr_large")
	_check(fr.format_int(1234.6) == "1 235", "fr_int_rounding")
	_check(fr.format_float(1234.5, 1) == "1 234,5", "fr_float")
	_check(fr.format_float(-1234.5, 1) == "-1 234,5", "fr_negative_float")
	_check(fr.format_float(12.349, 2) == "12,35", "fr_rounding")
	_check(fr.format_float(-0.0001, 2) == "0,00", "fr_negative_zero")
	_check(fr.format_float(NAN, 1) == "—", "fr_nan")

	var gsw = WorldI18n.new("gsw")
	_check(gsw.format_int(1234567) == "1'234'567", "gsw_token_group")
	_check(gsw.format_float(1234.5, 1) == "1'234.5", "gsw_token_float")

	var hi = WorldI18n.new("hi")
	_check(hi.format_int(1234) == "1234", "hi_no_group_four_digits")
	_check(hi.format_int(12345) == "1_2345", "hi_group_four")
	_check(hi.format_int(123456789) == "1_2345_6789", "hi_group_large")
	_check(hi.format_int(-123456789) == "-1_2345_6789", "hi_group_negative")

	var eo = WorldI18n.new("eo")
	_check(eo.format_int(1234567) == "1234567", "eo_none_group")
	_check(eo.format_float(1234.5, 1) == "1234,5", "eo_none_decimal")


func _check_invalid() -> void:
	var zz = WorldI18n.new("zz")
	_check(zz.t("base.ui.menu.title") == "Broken separators", "zz_strings_active")
	_check(zz.format_int(1234567) == "1,234,567", "zz_fallback_int")
	_check(zz.format_float(1234.5, 1) == "1,234.5", "zz_fallback_float")
	var yy = WorldI18n.new("yy")
	_check(yy.t("base.ui.menu.title") == "Broken fields", "yy_strings_active")
	# A malformed declaration must not partially apply its valid `group: " "`.
	_check(yy.format_int(1234567) == "1,234,567", "yy_no_partial_group")
	_check(yy.format_float(1234.5, 1) == "1,234.5", "yy_fallback_float")
	var xx = WorldI18n.new("xx")
	_check(xx.t("base.ui.menu.title") == "Broken type", "xx_strings_active")
	_check(xx.format_int(1234567) == "1,234,567", "xx_fallback")
	var qq = WorldI18n.new("qq")
	_check(qq.format_int(1234567) == "1,234,567", "qq_fallback")
	var nn = WorldI18n.new("nn")
	_check(nn.format_int(1234567) == "1,234,567", "nn_fallback")


func _check_template_and_rtl() -> void:
	var fr = WorldI18n.new("fr")
	var amount: String = fr.format_int(1234567)
	var percent: String = fr.format_float(12.5, 1)
	_check(
		fr.t(TEMPLATE_KEY, {"amount": amount, "percent": percent}) == "Total 1 234 567 (12,5%)",
		"fr_template"
	)
	_check(fr.set_locale("de") == "de", "fr_to_de")
	_check(fr.format_int(1234567) == "1.234.567", "fr_to_de_format")
	_check(fr.set_locale("fr") == "fr", "fr_back")
	_check(fr.format_int(1234567) == "1 234 567", "fr_back_format")

	var ar = WorldI18n.new("ar")
	_check(ar.direction() == "rtl", "ar_direction_rtl")
	_check(WorldI18n.direction_for("he") == "rtl", "he_direction_rtl")
	_check(WorldI18n.direction_for("fr") == "ltr", "fr_direction_ltr")
	_check(ar.format_int(1234567) == "1.234.567", "ar_group")
	_check(ar.format_float(1234.5, 1) == "1.234,5", "ar_float")
	ar.set_override_table({TEMPLATE_KEY: "Préudo {amount}"})
	_check(ar.has_override_table(), "pseudo_override_active")
	_check(
		ar.t(TEMPLATE_KEY, {"amount": ar.format_int(1234)}) == "Préudo 1.234",
		"pseudo_override_template"
	)
	ar.set_override_table({})
	_check(not ar.has_override_table(), "pseudo_override_cleared")
	_check(ar.format_int(1234) == "1.234", "pseudo_override_format_kept")


func _check_readonly(dir: String) -> void:
	var before := _snapshot_dir(dir)
	var fr = WorldI18n.new("fr")
	for value in [0, -1, 1, 999, 1000, 1234567, -1234567, 1234567890123]:
		fr.format_int(value)
		fr.format_float(float(value) + 0.25, 2)
	var after := _snapshot_dir(dir)
	_check(before == after, "readonly_pack_dir")
	_check(not DirAccess.dir_exists_absolute("user://world_placement"), "readonly_no_save")
	_check(not FileAccess.file_exists("user://settings.cfg"), "readonly_no_settings")


func _check_remove_and_reload(dir: String) -> void:
	var fr_path := dir.path_join("fr.json")
	var fr = WorldI18n.new("fr")
	_check(fr.format_int(1234567) == "1 234 567", "reload_before")
	_write_pack(fr_path, {
		"code": "fr",
		"name": "Français",
		"number_format": {"group": "_", "decimal": ".", "group_size": 3},
		"keys": {
			"base.ui.menu.title": "Villeforge",
			TEMPLATE_KEY: "Total {amount}",
		},
	})
	WorldI18n.reload_language_packs()
	_check(WorldI18n.pack_count() == 10, "reload_count")
	_check(fr.format_int(1234567) == "1_234_567", "reload_changed_format")
	_check(fr.format_float(1234.5, 1) == "1_234.5", "reload_changed_float")
	_check(fr.number_format() == {"group": "_", "decimal": ".", "group_size": 3}, "reload_resolved")

	var global_path := ProjectSettings.globalize_path(fr_path)
	if FileAccess.file_exists(fr_path) and DirAccess.remove_absolute(global_path) != OK:
		_check(false, "remove_failed")
	WorldI18n.reload_language_packs()
	_check(WorldI18n.pack_count() == 9, "remove_count")
	_check(not WorldI18n.available_locales().has("fr"), "remove_locale_gone")
	_check(fr.set_locale("fr") == "en", "remove_set_locale_fallback")
	_check(fr.format_int(1234567) == "1,234,567", "remove_format_fallback")
	_check(fr.format_float(1234.5, 1) == "1,234.5", "remove_float_fallback")
	_check(fr.t(TEMPLATE_KEY) == "!%s!" % TEMPLATE_KEY, "remove_string_fallback")
	var de = WorldI18n.new("de")
	_check(de.format_int(1234567) == "1.234.567", "remove_de_unchanged")
	_check(de.format_float(1234.5, 1) == "1.234,5", "remove_de_float_unchanged")


func _find_pack(packs: Array, code: String) -> Dictionary:
	for pack in packs:
		if typeof(pack) == TYPE_DICTIONARY and str((pack as Dictionary).get("code", "")) == code:
			return pack
	return {}


func _write_pack(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_check(false, "write_" + path.get_file())
		return
	file.store_string(JSON.stringify(data))
	file.close()


func _snapshot_dir(path: String) -> Dictionary:
	var snapshot := {}
	var dir := DirAccess.open(path)
	if dir == null:
		return snapshot
	for file_name in dir.get_files():
		snapshot[str(file_name)] = FileAccess.get_file_as_string(path.path_join(str(file_name)))
	return snapshot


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
