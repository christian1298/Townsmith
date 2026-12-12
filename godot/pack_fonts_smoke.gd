extends SceneTree

## Headless contract for per-pack fonts (docs/16 §11, docs/100, docs/102).
##
## Covers:
## - the loader accepts `font`, `fonts.body` / `fonts.display`, and
##   `fallbacks`, and reports an invalid path with `font_valid: false` while
##   still loading the pack's strings;
## - a pack with a font applies to the menu title (display role), menu
##   buttons, the world HUD, and the editor through the shared root theme;
## - a pack without a font restores the exact default theme/font and label
##   metrics;
## - a missing glyph falls through to the captured default font;
## - an RTL pack keeps its font, mirrors anchored surfaces, keeps numeric runs
##   LTR, and lets Latin glyphs use the fallback font;
## - an invalid font path warns, reports the flag, and keeps the default.
##
## Run it with:
##   godot --headless --path godot --script res://pack_fonts_smoke.gd
##
## `scripts/smoke_pack_fonts.sh` asserts the marker:
##   PACK_FONTS status=ok checks=N apply=1 fallback=1 invalid=1 rtl=1 default=1

const LanguagePacks = preload("res://language_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")
const PackFonts = preload("res://pack_fonts.gd")
const UiDirection = preload("res://ui_direction.gd")

const PACK_DIR := "pack_fonts_smoke"
const BODY_FONT := "res://tests/fonts/pack_test_body.ttf"
const DISPLAY_FONT := "res://tests/fonts/pack_test_display.ttf"
const VIEWPORT := Vector2i(1280, 720)
const SAMPLE_TEXT := "Townsmith 1234"

var _status := "ok"
var _checks := 0
var _default_font: Font
var _default_theme_font: Font
var _default_root_theme: Theme
var _sample: Label
var _sample_size := Vector2.ZERO
var _rtl_root: Control
var _rtl_panel: Control
var _rtl_status: Label


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := OS.get_user_data_dir().path_join(PACK_DIR)
	_remove_dir_tree(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	_write_pack(dir.path_join("fr.json"), {
		"code": "fr",
		"name": "Français",
		"fonts": {"body": BODY_FONT, "display": DISPLAY_FONT},
		"fallbacks": [DISPLAY_FONT],
		"keys": {
			"base.ui.menu.title": "Villeforge",
			"base.ui.menu.settings.language": "Langue",
		},
	})
	_write_pack(dir.path_join("es.json"), {
		"code": "es",
		"name": "Español",
		"keys": {"base.ui.menu.title": "Villaforge"},
	})
	_write_pack(dir.path_join("zz.json"), {
		"code": "zz",
		"font": "res://missing/pack_font.ttf",
		"keys": {"base.ui.menu.title": "Broken"},
	})
	_write_pack(dir.path_join("ar.json"), {
		"code": "ar",
		"name": "العربية",
		"direction": "rtl",
		"font": BODY_FONT,
		"keys": {"base.ui.menu.title": "مدينة"},
	})

	_default_font = ThemeDB.fallback_font
	_default_theme_font = ThemeDB.get_default_theme().default_font
	_default_root_theme = root.theme
	_sample = Label.new()
	_sample.text = SAMPLE_TEXT
	root.add_child(_sample)
	await process_frame
	_sample_size = _sample.get_combined_minimum_size()

	_check_loader(dir)
	WorldI18n.set_language_pack_dir(dir, true)
	_check_apply()
	await _check_menu()
	await _check_world_and_editor()
	await _check_default()
	_check_fallback()
	await _check_rtl()
	_check_invalid()

	WorldI18n.set_language_pack_dir("")
	_i18n_reset()
	if _sample != null and is_instance_valid(_sample):
		_sample.queue_free()
	_remove_dir_tree(dir)
	await process_frame

	if _status == "ok":
		print(
			"PACK_FONTS status=ok checks=%d apply=1 fallback=1 invalid=1 rtl=1 default=1"
			% _checks
		)
		quit(0)
	else:
		push_error("Pack font smoke failed: %s" % _status)
		print("PACK_FONTS status=error checks=%d problem=%s" % [_checks, _status])
		quit(1)


func _check(condition: bool, problem: String) -> void:
	_checks += 1
	if not condition and _status == "ok":
		_status = problem


func _i18n_reset() -> void:
	PackFonts.reset()


func _check_loader(dir: String) -> void:
	var loaded := LanguagePacks.load_all(dir)
	var packs: Array = loaded.get("packs", [])
	var skipped: Array = loaded.get("skipped", [])
	_check(packs.size() == 4, "pack_count")
	_check(skipped.is_empty(), "pack_skipped")
	var fr := _find_pack(packs, "fr")
	var es := _find_pack(packs, "es")
	var zz := _find_pack(packs, "zz")
	var ar := _find_pack(packs, "ar")
	_check(not fr.is_empty() and bool(fr.get("font_valid", false)), "fr_valid")
	_check(not zz.is_empty() and not bool(zz.get("font_valid", true)), "zz_invalid_flag")
	_check(not zz.is_empty() and not (zz.get("font_errors", []) as Array).is_empty(), "zz_error")
	_check(not es.is_empty() and bool(es.get("font_valid", false)), "es_valid")
	var es_font: Dictionary = es.get("font", {})
	_check(
		not es.is_empty()
		and str(es_font.get("body", "")).is_empty()
		and str(es_font.get("display", "")).is_empty(),
		"es_no_font"
	)
	_check(str((fr.get("font", {}) as Dictionary).get("body", "")) == BODY_FONT, "fr_body")
	_check(str((fr.get("font", {}) as Dictionary).get("display", "")) == DISPLAY_FONT, "fr_display")
	_check((fr.get("fallbacks", []) as Array).has(DISPLAY_FONT), "fr_fallbacks")
	_check(not ar.is_empty() and str(ar.get("direction", "")) == "rtl", "ar_direction")
	_check(not zz.is_empty() and (zz.get("keys", {}) as Dictionary).has("base.ui.menu.title"), "zz_keys_kept")


func _check_apply() -> void:
	var i18n = WorldI18n.new("fr")
	_check(PackFonts.has_active_font(), "apply_active")
	_check(PackFonts.active_code() == "fr", "apply_code")
	_check(PackFonts.body_font() == ThemeDB.fallback_font, "apply_theme_fallback")
	_check(PackFonts.body_font() == ThemeDB.get_default_theme().default_font, "apply_default_theme")
	_check(root.theme != null and root.theme.default_font == PackFonts.body_font(), "apply_root")
	_check(PackFonts.display_font() != null and PackFonts.display_font() != PackFonts.body_font(), "apply_display_role")
	_check(PackFonts.active_fallbacks().size() >= 1, "apply_chain")
	_check(PackFonts.active_fallbacks().has(_default_font), "apply_default_in_chain")
	_check(i18n.t("base.ui.menu.title") == "Villeforge", "apply_strings")
	_check(_sample.get_theme_font("font") == PackFonts.body_font(), "apply_sample")

func _check_menu() -> void:
	var menu = load("res://main_menu.tscn").instantiate()
	root.add_child(menu)
	await process_frame
	await process_frame
	menu._apply_locale("fr")
	await process_frame
	var title := menu.find_child("Title", true, false) as Control
	var button := menu.find_child("Item_new_city", true, false) as Control
	var hint := menu.find_child("Hint", true, false) as Control
	_check(title != null and title.get_theme_font("font") == PackFonts.display_font(), "menu_title_display")
	_check(button != null and button.get_theme_font("font") == PackFonts.body_font(), "menu_button_body")
	_check(hint != null and hint.get_theme_font("font") == PackFonts.body_font(), "menu_hint_body")
	# Default check runs before the menu is freed: switching to a no-font pack
	# must drop the display override and restore the engine defaults.
	menu._apply_locale("es")
	await process_frame
	_check(not title.has_theme_font_override("font"), "menu_default_override_removed")
	_check(not PackFonts.has_active_font(), "menu_default_inactive")
	_check(ThemeDB.fallback_font == _default_font, "menu_default_fallback")
	_check(ThemeDB.get_default_theme().default_font == _default_theme_font, "menu_default_theme")
	_check(root.theme == _default_root_theme, "menu_default_root")
	menu.queue_free()
	await process_frame


func _check_world_and_editor() -> void:
	var world = load("res://world_placement.tscn").instantiate()
	root.add_child(world)
	await process_frame
	await process_frame
	world.i18n.set_locale("fr")
	await process_frame
	_check(
		world.hud != null and world.hud.get_theme_font("font") == PackFonts.body_font(),
		"world_hud_body"
	)
	world.queue_free()
	await process_frame

	var editor = load("res://editor.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	await process_frame
	var label := _first_label(editor)
	_check(
		label != null and label.get_theme_font("font") == PackFonts.body_font(),
		"editor_body"
	)
	editor.queue_free()
	await process_frame


func _check_default() -> void:
	var i18n = WorldI18n.new("fr")
	_check(PackFonts.has_active_font(), "default_setup")
	i18n.set_locale("es")
	await process_frame
	_check(not PackFonts.has_active_font(), "default_inactive")
	_check(ThemeDB.fallback_font == _default_font, "default_fallback")
	_check(ThemeDB.get_default_theme().default_font == _default_theme_font, "default_theme")
	_check(root.theme == _default_root_theme, "default_root")
	_check(_sample.get_theme_font("font") == _default_theme_font, "default_sample_font")
	_check(
		_sample.get_combined_minimum_size().distance_to(_sample_size) < 0.01,
		"default_sample_size"
	)


func _check_fallback() -> void:
	var i18n = WorldI18n.new("fr")
	_check(PackFonts.has_active_font(), "fallback_setup")
	var body: Font = PackFonts.body_font()
	_check(body.fallbacks.has(_default_font), "fallback_default_font")
	# `B` is absent from the synthetic body font but present in the captured
	# default. Shape the mixed string and prove the glyph came from a fallback
	# font, not the pack body.
	var glyphs := _shape("1234 ABC", body, TextServer.DIRECTION_LTR)
	_check(glyphs.size() == 8, "fallback_glyphs")
	var body_rids: Array[RID] = body.base_font.get_rids()
	var fallback_glyph := _glyph_for_start(glyphs, 6)
	_check(not fallback_glyph.is_empty(), "fallback_glyph")
	_check(
		not fallback_glyph.is_empty() and not body_rids.has(fallback_glyph["font_rid"]),
		"fallback_rid"
	)
	_check(body.get_char_size(0x42, 16).x > 0.0, "fallback_measure")


func _check_rtl() -> void:
	var i18n = WorldI18n.new("ar")
	_check(i18n.direction() == "rtl", "rtl_direction")
	_check(LanguagePacks.direction("ar") == "rtl", "rtl_table")
	_check(PackFonts.has_active_font(), "rtl_font")
	_check(PackFonts.body_font() == PackFonts.display_font(), "rtl_single_font")
	root.size = VIEWPORT
	_rtl_root = Control.new()
	_rtl_root.name = "PackRtlRoot"
	root.add_child(_rtl_root)
	_rtl_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rtl_panel = PanelContainer.new()
	_rtl_panel.name = "PackRtlPanel"
	_rtl_panel.anchor_left = 0.0
	_rtl_panel.anchor_right = 0.0
	_rtl_panel.offset_left = 16.0
	_rtl_panel.offset_right = 236.0
	_rtl_panel.offset_top = 16.0
	_rtl_panel.offset_bottom = 72.0
	_rtl_root.add_child(_rtl_panel)
	var label := Label.new()
	label.text = "1234 ABC"
	label.name = "PackRtlLabel"
	_rtl_panel.add_child(label)
	_rtl_status = Label.new()
	_rtl_status.name = "PackRtlStatus"
	_rtl_status.anchor_left = 1.0
	_rtl_status.anchor_right = 1.0
	_rtl_status.anchor_top = 1.0
	_rtl_status.anchor_bottom = 1.0
	_rtl_status.offset_left = -236.0
	_rtl_status.offset_right = -16.0
	_rtl_status.offset_top = -44.0
	_rtl_status.offset_bottom = -16.0
	_rtl_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_rtl_status.text = "1234 ABC"
	_rtl_root.add_child(_rtl_status)
	UiDirection.apply_root(_rtl_root, i18n.direction())
	await process_frame
	await process_frame
	_check(_rtl_root.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl_layout")
	var width := _rtl_root.size.x
	var panel_rect := _rtl_panel.get_global_rect()
	var status_rect := _rtl_status.get_global_rect()
	_check(panel_rect.position.x > width * 0.5, "rtl_panel_mirrored")
	_check(status_rect.end.x < width * 0.5, "rtl_status_mirrored")
	_check(label.get_theme_font("font") == PackFonts.body_font(), "rtl_label_font")

	# Numeric runs stay LTR inside the RTL paragraph; Latin 'B' resolves
	# through the fallback font.
	var glyphs := _shape("1234 ABC", PackFonts.body_font(), TextServer.DIRECTION_RTL)
	var digit_starts: Array = []
	for glyph in glyphs:
		var start := int(glyph["start"])
		if start >= 0 and start <= 3:
			digit_starts.append(start)
	_check(digit_starts == [0, 1, 2, 3], "rtl_numeric_ltr")
	var body_rids: Array[RID] = PackFonts.body_font().base_font.get_rids()
	var latin_glyph := _glyph_for_start(glyphs, 6)
	_check(
		not latin_glyph.is_empty() and not body_rids.has(latin_glyph["font_rid"]),
		"rtl_latin_fallback"
	)
	_rtl_root.queue_free()
	_rtl_root = null
	await process_frame


func _check_invalid() -> void:
	var i18n = WorldI18n.new("zz")
	var spec: Dictionary = i18n.pack_font_spec("zz")
	_check(not bool(spec.get("font_valid", true)), "invalid_flag")
	_check(not (spec.get("errors", PackedStringArray()) as PackedStringArray).is_empty(), "invalid_error")
	_check(not PackFonts.has_active_font(), "invalid_inactive")
	_check(ThemeDB.fallback_font == _default_font, "invalid_default")
	_check(i18n.t("base.ui.menu.title") == "Broken", "invalid_strings")


func _find_pack(packs: Array, code: String) -> Dictionary:
	for pack in packs:
		if typeof(pack) == TYPE_DICTIONARY and str((pack as Dictionary).get("code", "")) == code:
			return pack
	return {}


func _first_label(node: Node) -> Label:
	if node is Label:
		return node
	for child in node.get_children():
		var found := _first_label(child)
		if found != null:
			return found
	return null


func _shape(text: String, font: Font, direction: int) -> Array:
	var server := TextServerManager.get_primary_interface()
	var shaped := server.create_shaped_text()
	server.shaped_text_add_string(shaped, text, font.get_rids(), 16)
	server.shaped_text_set_direction(shaped, direction)
	server.shaped_text_shape(shaped)
	var glyphs := server.shaped_text_get_glyphs(shaped)
	server.free_rid(shaped)
	return glyphs


func _glyph_for_start(glyphs: Array, start: int) -> Dictionary:
	for glyph in glyphs:
		if int(glyph["start"]) == start:
			return glyph
	return {}


func _write_pack(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_check(false, "write_" + path.get_file())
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
