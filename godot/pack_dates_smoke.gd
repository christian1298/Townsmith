extends Node

## Headless contract for per-pack date/clock formats (docs/16 §11g).
##
## Covers:
## - built-in EN/DE date (`YYYY-MM-DD`), time (`HH:MM`), and datetime
##   (`YYYY-MM-DD HH:MM`) output, with zero padding and unchanged number
##   formatting;
## - the loader accepts valid `formats.date` / `formats.time` /
##   `formats.datetime` patterns and reports malformed declarations as
##   `formats_valid: false` with reasons while keeping the pack's strings;
## - an invalid declaration is ignored wholesale (fallback to the locale
##   default, no partial date/time apply);
## - the HUD day/time-control label uses the shared formatter with EN/DE
##   defaults and a synthetic pack override (save-slot dates intentionally stay
##   on their filesystem-mtime/wall-clock format);
## - RTL/pseudo compatibility keeps numeric runs ASCII/LTR and Wave 88 number
##   formatting intact;
## - startup discovery of a pack in `user://languages/` applies its formats on
##   the first `WorldI18n.new()`, and a pack's formats survive locale switches,
##   update on reload, and removal restores the EN fallback for formatting and
##   strings (the smoke requires the isolated XDG fixture written by
##   `scripts/smoke_pack_dates.sh`);
## - no save or pack writes happen during formatting.
##
## Run it via `scripts/smoke_pack_dates.sh`, which installs the startup
## discovery fixture under an isolated `XDG_DATA_HOME` and asserts the marker:
##   PACK_DATES status=ok checks=<n> default=1 override=1 reject=1 hud=1 rtl=1 i18n=1

const LanguagePacks = preload("res://language_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")
const TimeControlsScene = preload("res://time_controls.tscn")

const PACK_DIR := "pack_dates_smoke"
const DEFAULT_FORMATS := {
	"date": "{year}-{month}-{day}",
	"time": "{hour}:{minute}",
	"datetime": "{year}-{month}-{day} {hour}:{minute}",
}

var _status := "ok"
var _checks := 0


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_user_data_dir().path_join(PACK_DIR)
	_remove_dir_tree(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	_write_pack(dir.path_join("fr.json"), {
		"code": "fr",
		"name": "Français",
		"number_format": {"group": " ", "decimal": ",", "group_size": 3},
		"formats": {
			"date": "{day}/{month}/{year}",
			"time": "{hour}h{minute}",
			"datetime": "{day}.{month}.{year} {hour}:{minute}:{second}",
		},
		"keys": {
			"base.ui.menu.title": "Villeforge",
			"base.ui.time.clock": "Jour {day} · {time}",
		},
	})
	_write_pack(dir.path_join("pt.json"), {
		"code": "pt",
		"name": "Português",
		"formats": {"time": "{hour} Uhr {minute}"},
		"keys": {"base.ui.menu.title": "Cidade"},
	})
	_write_pack(dir.path_join("ar.json"), {
		"code": "ar",
		"name": "العربية",
		"direction": "rtl",
		"number_format": {"group": ".", "decimal": ",", "group_size": 3},
		"formats": {
			"date": "{day}.{month}.{year}",
			"time": "{hour}:{minute}",
			"datetime": "{day}.{month}.{year} {hour}:{minute}",
		},
		"keys": {
			"base.ui.menu.title": "مدينة",
			"base.ui.time.clock": "اليوم {day} · {time}",
		},
	})
	# Unknown token (`bogus`) rejects the whole object.
	_write_pack(dir.path_join("zz.json"), {
		"code": "zz",
		"formats": {
			"date": "{year}-{month}-{day}",
			"time": "{hour}:{minute}:{bogus}",
		},
		"keys": {"base.ui.menu.title": "Broken token"},
	})
	# Unknown field, unclosed token, and literal-only datetime.
	_write_pack(dir.path_join("yy.json"), {
		"code": "yy",
		"formats": {
			"extra": 1,
			"date": "{year}-{month}",
			"time": "{hour}:{minute",
			"datetime": "literal only",
		},
		"keys": {"base.ui.menu.title": "Broken fields"},
	})
	# Wrong type at `formats` and wrong field types.
	_write_pack(dir.path_join("xx.json"), {
		"code": "xx",
		"formats": "bad",
		"keys": {"base.ui.menu.title": "Broken type"},
	})
	_write_pack(dir.path_join("qq.json"), {
		"code": "qq",
		"formats": {
			"date": 12,
			"time": "",
			"datetime": "{year}-{month}-{day} {hour}:{minute}",
		},
		"keys": {"base.ui.menu.title": "Broken field types"},
	})
	# Control character and over-long patterns.
	_write_pack(dir.path_join("nn.json"), {
		"code": "nn",
		"formats": {
			"date": "{year}-{month}-{day}",
			"time": "{hour}\n{minute}",
		},
		"keys": {"base.ui.menu.title": "Broken control"},
	})
	_write_pack(dir.path_join("mm.json"), {
		"code": "mm",
		"formats": {
			"date": "{year}-{month}-{day}" + "x".repeat(80),
		},
		"keys": {"base.ui.menu.title": "Broken long"},
	})
	# Stray closing brace.
	_write_pack(dir.path_join("oo.json"), {
		"code": "oo",
		"formats": {
			"date": "{year}-{month}-{day}}",
		},
		"keys": {"base.ui.menu.title": "Broken brace"},
	})

	_check_discovery()
	WorldI18n.set_language_pack_dir(dir, true)

	_check_defaults()
	_check_loader(dir)
	_check_override()
	_check_invalid()
	_check_template_and_rtl()
	await _check_hud()
	_check_readonly(dir)
	_check_remove_and_reload(dir)

	WorldI18n.set_language_pack_dir("")
	_remove_dir_tree(dir)

	if _status == "ok":
		print(
			"PACK_DATES status=ok checks=%d default=1 override=1 reject=1 hud=1 rtl=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		push_error("Pack dates smoke failed: %s" % _status)
		print("PACK_DATES status=error checks=%d problem=%s" % [_checks, _status])
		get_tree().quit(1)


func _check(condition: bool, problem: String) -> void:
	_checks += 1
	if not condition and _status == "ok":
		_status = problem


func _check_discovery() -> void:
	# The shell writes user://languages/fr.json before boot; the first
	# WorldI18n.new() must discover it without set_language_pack_dir().
	var discovered = WorldI18n.new()
	_check(WorldI18n.pack_count() == 1, "discovery_pack_count=%d" % WorldI18n.pack_count())
	_check(WorldI18n.available_locales().has("fr"), "discovery_locale")
	_check(discovered.set_locale("fr") == "fr", "discovery_set_locale")
	_check(discovered.t("base.ui.menu.title") == "Villeforge découverte", "discovery_string")
	_check(discovered.format_time(9, 5) == "09.05", "discovery_time_format")
	_check(discovered.format_date(2026, 12, 18) == "2026-12-18", "discovery_default_date")


func _check_defaults() -> void:
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	_check(en.formats() == DEFAULT_FORMATS, "en_formats")
	_check(de.formats() == DEFAULT_FORMATS, "de_formats")
	_check(LanguagePacks.formats("en") == DEFAULT_FORMATS, "en_loader_default")
	_check(LanguagePacks.formats("de") == DEFAULT_FORMATS, "de_loader_default")
	_check(en.format_date(2026, 12, 18) == "2026-12-18", "en_date")
	_check(en.format_date(2026, 1, 2) == "2026-01-02", "en_date_pad")
	_check(en.format_date(7, 2, 3) == "0007-02-03", "en_date_year_pad")
	_check(en.format_time(9, 5) == "09:05", "en_time")
	_check(en.format_time(0, 0) == "00:00", "en_time_zero")
	_check(en.format_time(23, 59) == "23:59", "en_time_end")
	_check(en.format_time(9, 5, 7) == "09:05", "en_time_extra_seconds_ignored")
	_check(
		en.format_datetime(2026, 12, 18, 9, 5) == "2026-12-18 09:05",
		"en_datetime"
	)
	_check(
		en.format_datetime(2026, 12, 18, 9, 5, 7) == "2026-12-18 09:05",
		"en_datetime_extra_seconds_ignored"
	)
	_check(de.format_date(2026, 12, 18) == "2026-12-18", "de_date")
	_check(de.format_time(9, 5) == "09:05", "de_time")
	_check(
		de.format_datetime(2026, 12, 18, 9, 5) == "2026-12-18 09:05",
		"de_datetime"
	)
	_check(
		en.t("base.ui.time.clock", {
			"day": en.format_int(1234),
			"time": en.format_time(9, 5),
		}) == "Day 1,234 · 09:05",
		"en_hud_template"
	)
	_check(
		de.t("base.ui.time.clock", {
			"day": de.format_int(1234),
			"time": de.format_time(9, 5),
		}) == "Tag 1.234 · 09:05",
		"de_hud_template"
	)
	# Bad numeric inputs are deterministic and never throw.
	_check(en.format_date("bad", NAN, null) == "0000-00-00", "bad_values")
	_check(en.format_time("7", 3.0) == "07:03", "string_numeric_values")


func _check_loader(dir: String) -> void:
	var loaded := LanguagePacks.load_all(dir)
	var packs: Array = loaded.get("packs", [])
	var skipped: Array = loaded.get("skipped", [])
	_check(packs.size() == 10, "pack_count=%d" % packs.size())
	_check(skipped.is_empty(), "skipped=%d" % skipped.size())
	var fr := _find_pack(packs, "fr")
	_check(
		not fr.is_empty()
		and bool(fr.get("formats_valid", false))
		and (fr.get("formats_errors", []) as Array).is_empty(),
		"fr_formats_valid"
	)
	_check(
		(fr.get("formats", {}) as Dictionary) == {
			"date": "{day}/{month}/{year}",
			"time": "{hour}h{minute}",
			"datetime": "{day}.{month}.{year} {hour}:{minute}:{second}",
		},
		"fr_formats_parsed"
	)
	_check(
		(fr.get("formats_errors", []) as Array).is_empty()
		and bool(fr.get("number_format_valid", false))
		and bool(fr.get("font_valid", false)),
		"fr_other_fields_valid"
	)
	var pt := _find_pack(packs, "pt")
	_check(
		not pt.is_empty() and bool(pt.get("formats_valid", false)),
		"pt_formats_valid"
	)
	_check(
		(pt.get("formats", {}) as Dictionary) == {
			"date": "{year}-{month}-{day}",
			"time": "{hour} Uhr {minute}",
			"datetime": "{year}-{month}-{day} {hour} Uhr {minute}",
		},
		"pt_partial_defaults"
	)
	_check(LanguagePacks.formats("fr", packs) == {
		"date": "{day}/{month}/{year}",
		"time": "{hour}h{minute}",
		"datetime": "{day}.{month}.{year} {hour}:{minute}:{second}",
	}, "fr_loader_formats")
	_check(LanguagePacks.formats("pt", packs) == {
		"date": "{year}-{month}-{day}",
		"time": "{hour} Uhr {minute}",
		"datetime": "{year}-{month}-{day} {hour} Uhr {minute}",
	}, "pt_loader_formats")
	_check(LanguagePacks.formats("fr_CA", packs) == {
		"date": "{day}/{month}/{year}",
		"time": "{hour}h{minute}",
		"datetime": "{day}.{month}.{year} {hour}:{minute}:{second}",
	}, "fr_region_language_match")
	_check(LanguagePacks.formats("en", packs) == DEFAULT_FORMATS, "en_default_with_packs")
	_check(LanguagePacks.formats("de", packs) == DEFAULT_FORMATS, "de_default_with_packs")
	_check(LanguagePacks.formats("ar", packs) == {
		"date": "{day}.{month}.{year}",
		"time": "{hour}:{minute}",
		"datetime": "{day}.{month}.{year} {hour}:{minute}",
	}, "ar_loader_formats")

	var zz := _find_pack(packs, "zz")
	var yy := _find_pack(packs, "yy")
	var xx := _find_pack(packs, "xx")
	var qq := _find_pack(packs, "qq")
	var nn := _find_pack(packs, "nn")
	var mm := _find_pack(packs, "mm")
	var oo := _find_pack(packs, "oo")
	_check(not zz.is_empty() and not bool(zz.get("formats_valid", true)), "zz_valid_false")
	_check(
		(zz.get("formats_errors", []) as Array).has("formats.time:unknown_token"),
		"zz_unknown_token"
	)
	_check((zz.get("formats", {}) as Dictionary).is_empty(), "zz_no_partial")
	_check((zz.get("keys", {}) as Dictionary).has("base.ui.menu.title"), "zz_strings_kept")
	_check(LanguagePacks.formats("zz", packs) == DEFAULT_FORMATS, "zz_fallback_loader")
	_check(not yy.is_empty() and not bool(yy.get("formats_valid", true)), "yy_valid_false")
	var yy_errors: Array = yy.get("formats_errors", [])
	_check(yy_errors.has("formats.extra:unknown_field"), "yy_unknown_field")
	_check(yy_errors.has("formats.time:unclosed_token"), "yy_unclosed_token")
	_check(yy_errors.has("formats.datetime:no_tokens"), "yy_no_tokens")
	_check((yy.get("formats", {}) as Dictionary).is_empty(), "yy_no_partial")
	_check(not xx.is_empty() and not bool(xx.get("formats_valid", true)), "xx_valid_false")
	_check(
		(xx.get("formats_errors", []) as Array).has("formats:invalid_type"),
		"xx_invalid_type"
	)
	_check((xx.get("formats", {}) as Dictionary).is_empty(), "xx_no_partial")
	var qq_errors: Array = qq.get("formats_errors", [])
	_check(not qq.is_empty() and not bool(qq.get("formats_valid", true)), "qq_valid_false")
	_check(qq_errors.has("formats.date:invalid_type"), "qq_date_type")
	_check(qq_errors.has("formats.time:empty"), "qq_time_empty")
	_check((qq.get("formats", {}) as Dictionary).is_empty(), "qq_no_partial")
	var nn_errors: Array = nn.get("formats_errors", [])
	_check(not nn.is_empty() and not bool(nn.get("formats_valid", true)), "nn_valid_false")
	_check(nn_errors.has("formats.time:control"), "nn_control")
	_check((nn.get("formats", {}) as Dictionary).is_empty(), "nn_no_partial")
	var mm_errors: Array = mm.get("formats_errors", [])
	_check(not mm.is_empty() and not bool(mm.get("formats_valid", true)), "mm_valid_false")
	_check(mm_errors.has("formats.date:too_long"), "mm_too_long")
	_check((mm.get("formats", {}) as Dictionary).is_empty(), "mm_no_partial")
	var oo_errors: Array = oo.get("formats_errors", [])
	_check(not oo.is_empty() and not bool(oo.get("formats_valid", true)), "oo_valid_false")
	_check(oo_errors.has("formats.date:malformed_token"), "oo_stray_brace")
	_check((oo.get("formats", {}) as Dictionary).is_empty(), "oo_no_partial")


func _check_override() -> void:
	var fr = WorldI18n.new("fr")
	_check(fr.formats() == {
		"date": "{day}/{month}/{year}",
		"time": "{hour}h{minute}",
		"datetime": "{day}.{month}.{year} {hour}:{minute}:{second}",
	}, "fr_active_formats")
	_check(fr.format_date(2026, 12, 18) == "18/12/2026", "fr_date")
	_check(fr.format_date(2026, 1, 2) == "02/01/2026", "fr_date_pad")
	_check(fr.format_time(9, 5) == "09h05", "fr_time")
	_check(fr.format_time(7, 3) == "07h03", "fr_time_pad")
	_check(
		fr.format_datetime(2026, 12, 18, 9, 5) == "18.12.2026 09:05:00",
		"fr_datetime_zero_second"
	)
	_check(
		fr.format_datetime(2026, 12, 18, 9, 5, 7) == "18.12.2026 09:05:07",
		"fr_datetime_second"
	)
	_check(
		fr.format_time(9, 5, 7) == "09h05",
		"fr_time_default_pattern_omits_second"
	)
	# Wave 88 number formatting still applies alongside the date formats.
	_check(fr.format_int(1234567) == "1 234 567", "fr_number_format_kept")
	_check(fr.format_float(1234.5, 1) == "1 234,5", "fr_float_format_kept")
	_check(
		fr.t("base.ui.time.clock", {
			"day": fr.format_int(1234),
			"time": fr.format_time(9, 5),
		}) == "Jour 1 234 · 09h05",
		"fr_hud_template"
	)

	var pt = WorldI18n.new("pt")
	_check(pt.formats() == {
		"date": "{year}-{month}-{day}",
		"time": "{hour} Uhr {minute}",
		"datetime": "{year}-{month}-{day} {hour} Uhr {minute}",
	}, "pt_active_formats")
	_check(pt.format_date(2026, 12, 18) == "2026-12-18", "pt_default_date")
	_check(pt.format_time(9, 5) == "09 Uhr 05", "pt_time_override")
	_check(
		pt.format_datetime(2026, 12, 18, 9, 5) == "2026-12-18 09 Uhr 05",
		"pt_datetime_composed"
	)


func _check_invalid() -> void:
	for code in ["zz", "yy", "xx", "qq", "nn", "mm", "oo"]:
		var i18n = WorldI18n.new(code)
		_check(i18n.t("base.ui.menu.title").begins_with("Broken"), code + "_strings_active")
		_check(i18n.formats() == DEFAULT_FORMATS, code + "_formats_fallback")
		_check(i18n.format_date(2026, 12, 18) == "2026-12-18", code + "_date_fallback")
		_check(i18n.format_time(9, 5) == "09:05", code + "_time_fallback")
		_check(
			i18n.format_datetime(2026, 12, 18, 9, 5) == "2026-12-18 09:05",
			code + "_datetime_fallback"
		)


func _check_template_and_rtl() -> void:
	var ar = WorldI18n.new("ar")
	_check(ar.direction() == "rtl", "ar_direction_rtl")
	_check(ar.format_int(1234567) == "1.234.567", "ar_number_format")
	_check(ar.format_date(2026, 12, 18) == "18.12.2026", "ar_date")
	_check(ar.format_time(9, 5) == "09:05", "ar_time")
	_check(ar.format_time(9, 5, 7) == "09:05", "ar_time_extra_seconds_ignored")
	var line: String = ar.t("base.ui.time.clock", {
		"day": ar.format_int(1234),
		"time": ar.format_time(9, 5),
	})
	_check(line == "اليوم 1.234 · 09:05", "ar_hud_template")
	_check(line.contains("09:05") and line.contains("1.234"), "ar_numeric_runs_intact")
	ar.set_override_table({"base.ui.time.clock": "\u2067Préudo {day} {time}\u2069"})
	_check(ar.has_override_table(), "pseudo_override_active")
	var pseudo: String = ar.t("base.ui.time.clock", {
		"day": ar.format_int(1234),
		"time": ar.format_time(9, 5),
	})
	_check(
		pseudo == "\u2067Préudo 1.234 09:05\u2069",
		"pseudo_override_formats_kept"
	)
	ar.set_override_table({})
	_check(not ar.has_override_table(), "pseudo_override_cleared")
	_check(ar.format_date(2026, 12, 18) == "18.12.2026", "pseudo_override_cleared_format")

	var fr = WorldI18n.new("fr")
	_check(fr.format_time(9, 5) == "09h05", "fr_before_switch")
	_check(fr.set_locale("de") == "de", "fr_to_de")
	_check(fr.formats() == DEFAULT_FORMATS, "fr_to_de_formats")
	_check(fr.format_time(9, 5) == "09:05", "fr_to_de_time")
	_check(fr.format_date(2026, 12, 18) == "2026-12-18", "fr_to_de_date")
	_check(fr.set_locale("fr") == "fr", "fr_back")
	_check(fr.format_time(9, 5) == "09h05", "fr_back_time")
	_check(fr.format_date(2026, 12, 18) == "18/12/2026", "fr_back_date")


func _check_hud() -> void:
	var controls = TimeControlsScene.instantiate()
	add_child(controls)
	await get_tree().process_frame

	var en = WorldI18n.new("en")
	controls.configure(en)
	controls.set_clock(1, en.format_time(9, 5))
	_check(controls.snapshot().get("clock_text") == "Day 1 · 09:05", "hud_en_default")
	_check(
		str(controls.accessibility_snapshot().get("clock", {}).get("description"))
		== "Day 1 · 09:05",
		"hud_en_a11y"
	)

	var de = WorldI18n.new("de")
	controls.configure(de)
	controls.set_clock(3, de.format_time(9, 5))
	_check(controls.snapshot().get("clock_text") == "Tag 3 · 09:05", "hud_de_default")

	var fr = WorldI18n.new("fr")
	controls.configure(fr)
	controls.set_clock(1234, fr.format_time(9, 5))
	_check(
		controls.snapshot().get("clock_text") == "Jour 1 234 · 09h05",
		"hud_fr_override"
	)
	_check(controls.snapshot().get("time") == "09h05", "hud_fr_time_field")
	controls.set_clock(0, fr.format_time(0, 0))
	_check(controls.snapshot().get("clock_text") == "Jour 0 · 00h00", "hud_fr_zero")

	var ar = WorldI18n.new("ar")
	controls.configure(ar)
	controls.set_clock(1234, ar.format_time(9, 5))
	_check(
		controls.snapshot().get("clock_text") == "اليوم 1.234 · 09:05",
		"hud_ar_rtl"
	)
	_check(
		str(controls.accessibility_snapshot().get("clock", {}).get("description"))
		== "اليوم 1.234 · 09:05",
		"hud_ar_a11y"
	)

	controls.queue_free()
	await get_tree().process_frame


func _check_readonly(dir: String) -> void:
	var before := _snapshot_dir(dir)
	var fr = WorldI18n.new("fr")
	for value in [0, 1, 9, 23]:
		fr.format_time(value, 5)
		fr.format_date(2026, 12, value + 1)
		fr.format_datetime(2026, 12, value + 1, value, 5)
	var after := _snapshot_dir(dir)
	_check(before == after, "readonly_pack_dir")
	_check(not DirAccess.dir_exists_absolute("user://world_placement"), "readonly_no_save")
	_check(not FileAccess.file_exists("user://settings.cfg"), "readonly_no_settings")


func _check_remove_and_reload(dir: String) -> void:
	var fr_path := dir.path_join("fr.json")
	var fr = WorldI18n.new("fr")
	_check(fr.format_date(2026, 12, 18) == "18/12/2026", "reload_before_date")
	_check(fr.format_time(9, 5) == "09h05", "reload_before_time")
	_write_pack(fr_path, {
		"code": "fr",
		"name": "Français",
		"formats": {
			"date": "{year}.{month}.{day}",
			"time": "{hour}-{minute}",
		},
		"keys": {
			"base.ui.menu.title": "Villeforge",
			"base.ui.time.clock": "Jour {day} · {time}",
		},
	})
	WorldI18n.reload_language_packs()
	_check(WorldI18n.pack_count() == 10, "reload_count")
	_check(fr.format_date(2026, 12, 18) == "2026.12.18", "reload_changed_date")
	_check(fr.format_time(9, 5) == "09-05", "reload_changed_time")
	_check(
		fr.format_datetime(2026, 12, 18, 9, 5) == "2026.12.18 09-05",
		"reload_changed_datetime"
	)
	_check(fr.formats() == {
		"date": "{year}.{month}.{day}",
		"time": "{hour}-{minute}",
		"datetime": "{year}.{month}.{day} {hour}-{minute}",
	}, "reload_resolved_formats")

	var global_path := ProjectSettings.globalize_path(fr_path)
	if FileAccess.file_exists(fr_path) and DirAccess.remove_absolute(global_path) != OK:
		_check(false, "remove_failed")
	WorldI18n.reload_language_packs()
	_check(WorldI18n.pack_count() == 9, "remove_count")
	_check(not WorldI18n.available_locales().has("fr"), "remove_locale_gone")
	_check(fr.set_locale("fr") == "en", "remove_set_locale_fallback")
	_check(fr.formats() == DEFAULT_FORMATS, "remove_formats_fallback")
	_check(fr.format_date(2026, 12, 18) == "2026-12-18", "remove_date_fallback")
	_check(fr.format_time(9, 5) == "09:05", "remove_time_fallback")
	_check(
		fr.t("base.ui.time.clock", {"day": 1, "time": fr.format_time(9, 5)})
		== "Day 1 · 09:05",
		"remove_template_fallback"
	)
	_check(fr.t("base.ui.menu.title") == "Townsmith", "remove_string_fallback")
	_check(fr.t("base.ui.smoke.missing") == "!base.ui.smoke.missing!", "remove_key_fallback")
	var de = WorldI18n.new("de")
	_check(de.format_date(2026, 12, 18) == "2026-12-18", "remove_de_unchanged")
	_check(de.format_time(9, 5) == "09:05", "remove_de_time_unchanged")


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
