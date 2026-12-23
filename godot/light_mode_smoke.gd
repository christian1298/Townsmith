extends Control

## Headless Light/Dark theme contract for the hand-styled UI surfaces
## (docs/13 §7.1/§7.2, docs/102 §4).
##
## Builds every surface the W102 capture matrix flagged while Dark is active,
## snapshots the colours it actually resolves, previews Light through the same
## `UiTheme.apply_mode()` the Settings row uses, and requires:
## - the main menu and its Settings overlay (background, panel, title, body,
##   hint/footer, OptionButton text, volume/status accent) to switch;
## - the Build catalog modal (panel, title, subtitle, search field, hint,
##   unselected row);
## - the District overview (background, panel, title, summary title, muted note);
## - the bottom-left Placement preview (panel, title, row label, row value);
## - the "First Settlement" campaign header (panel, title, progress, current
##   step, next footer);
## - the five F1 dashboard sub-panels (budget breakdown, happiness breakdown,
##   events summary, district budgets, construction queue): title, secondary
##   line, first row, and Copy action text/surface replay their roles;
## - the pause menu, controls help, and mod manager (panel/background + title),
##   plus a fresh pause menu opened while Light is already active (the captured
##   constants used to pair the light panel with dark title text at 1.05:1);
## - the same for a High contrast preview, and every fixed surface to change
##   value in each mode;
## - every audited pair to clear WCAG AA in all three modes, and switching back
##   to Dark to restore the opening colours.
##
## Run with:
##   godot --headless --fixed-fps 60 --path godot res://light_mode_smoke.tscn
##
## `scripts/smoke_light_mode.sh` runs it twice under isolated XDG directories
## and requires identical markers:
##   LIGHT_MODE status=ok checks=<n> menu=1 settings=1 catalog=1 district=1 \
##     placement=1 campaign=1 panels=1 pause=1 controls=1 mods=1 light_start=1 \
##     switch=1 hc=1 contrast=1 restore=1

const MainMenuScene = preload("res://main_menu.tscn")
const DistrictPanelScene = preload("res://district_panel.tscn")
const BuildCatalog = preload("res://build_catalog.gd")
const PlacementStats = preload("res://placement_stats.gd")
const CampaignPanel = preload("res://campaign_panel.gd")
const BudgetBreakdown = preload("res://budget_breakdown.gd")
const HappinessBreakdown = preload("res://happiness_breakdown_panel.gd")
const EventsSummary = preload("res://events_summary_panel.gd")
const DistrictBudget = preload("res://district_budget_panel.gd")
const ConstructionQueue = preload("res://construction_queue_panel.gd")
const PauseMenuScene = preload("res://pause_menu.tscn")
const ControlsHelpScene = preload("res://controls_help.tscn")
const ModManagerScene = preload("res://mod_manager.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const Design = preload("res://ui_theme.gd")

const VIEWPORT := Vector2i(1920, 1080)
const CURRENT_ROW := 3

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _menu
var _catalog
var _district
var _placement
var _campaign
var _budget
var _happiness
var _events
var _district_budget
var _construction
var _pause
var _controls
var _mods
var _dark: Dictionary = {}
var _light: Dictionary = {}
var _high_contrast: Dictionary = {}
var _restored: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _frames(count: int = 2) -> void:
	for index in count:
		await get_tree().process_frame


func _style_bg(node, item: String = "panel") -> Color:
	if node == null or not is_instance_valid(node):
		return Color.MAGENTA
	var style = node.get_theme_stylebox(item)
	if style is StyleBoxFlat:
		return (style as StyleBoxFlat).bg_color
	return Color.MAGENTA


func _style_box(node) -> StyleBox:
	if node == null or not is_instance_valid(node):
		return null
	return node.get_theme_stylebox("panel")


func _run() -> void:
	var ui_theme = get_node_or_null("/root/UiTheme")
	_check(ui_theme != null, "autoload.ui_theme")
	ui_theme.apply_mode(Design.MODE_DARK)
	var i18n := WorldI18n.new("en")

	# --- surfaces built while Dark is active ------------------------------
	_menu = MainMenuScene.instantiate()
	add_child(_menu)
	await _frames(2)
	_menu._apply_locale("en")
	_menu._open_settings()
	await _frames(2)

	_catalog = BuildCatalog.new()
	add_child(_catalog)
	_catalog.configure(i18n)
	_catalog.open({
		"ok": true,
		"age": "wood",
		"selected_id": "base:cottage",
		"items": [
			{"id": "base:cottage", "name": "Cottage", "category": "residential", "age": "wood", "available": true, "material_cost": 120.0},
			{"id": "base:lumber", "name": "Lumber camp", "category": "industry", "age": "wood", "available": true, "material_cost": 80.0},
			{"id": "base:school", "name": "School", "category": "civic", "age": "masonry", "available": false, "material_cost": 300.0},
		],
	})

	_district = DistrictPanelScene.instantiate()
	add_child(_district)
	await _frames(2)
	_district._load_fixture()
	await get_tree().process_frame

	_placement = PlacementStats.new()
	add_child(_placement)
	_placement.configure(i18n)
	_placement.refresh({
		"blueprint_id": "base:cottage", "name": "Cottage", "category": "residential",
		"age": "wood", "age_available": true, "footprint": [3.0, 3.0],
		"material_cost": 120.0, "first_payment": 12.0, "solid_voxels": 270,
		"resident_capacity": 1, "job_slots": 0,
	})
	_placement.set_shown(true)

	_campaign = CampaignPanel.new()
	add_child(_campaign)
	_campaign.configure(i18n)
	_campaign.refresh({
		"ok": true, "completed": 2, "total": 5, "current": "house", "complete": false,
		"steps": [
			{"id": "lumber_camp", "done": true}, {"id": "farm", "done": true},
			{"id": "well", "done": false}, {"id": "house", "done": false},
			{"id": "school", "done": false},
		],
	}, 4)

	_pause = PauseMenuScene.instantiate()
	add_child(_pause)
	await _frames(2)
	_pause.configure(i18n)
	_pause.open()

	_controls = ControlsHelpScene.instantiate()
	add_child(_controls)
	await _frames(2)
	_controls.configure(i18n)
	_controls.open()

	_mods = ModManagerScene.instantiate()
	_mods.configure(true)
	add_child(_mods)
	await _frames(2)

	# Dashboard sub-panels capture their colours at build time and replay the
	# recorded semantic roles on a theme switch (docs/13 §7.1). They are fed no
	# payload: the always-built title, hint, first row, and action button are
	# enough to prove the replay reaches text and surface overrides.
	_budget = BudgetBreakdown.new()
	add_child(_budget)
	_budget.configure(i18n)

	_happiness = HappinessBreakdown.new()
	add_child(_happiness)
	_happiness.configure(i18n)

	_events = EventsSummary.new()
	add_child(_events)
	_events.configure(i18n)

	_district_budget = DistrictBudget.new()
	add_child(_district_budget)
	_district_budget.configure(i18n)

	_construction = ConstructionQueue.new()
	add_child(_construction)
	_construction.configure(i18n)
	await _frames(2)

	# --- Dark baseline ----------------------------------------------------
	_check(Design.mode() == Design.MODE_DARK, "dark.mode")
	_dark = _snapshot()
	_check_expected("dark", _dark, _expected_dark())
	_check_contrast("dark", _dark)

	# --- Live preview to Light (the Settings Theme row path) --------------
	var applied: String = _menu._apply_theme_mode(Design.MODE_LIGHT)
	_check(applied == Design.MODE_LIGHT, "switch.mode=%s" % applied)
	await _frames(2)
	_light = _snapshot()
	_check_expected("light", _light, _expected_light())
	for key in _dark:
		var dark_entry: Dictionary = _dark[key]
		var light_entry: Dictionary = _light[key]
		for part in dark_entry:
			_check(
				light_entry.get(part) != dark_entry[part],
				"switch.%s.%s" % [key, part]
			)
	_check_contrast("light", _light)

	# --- Back to Dark restores every opening colour -----------------------
	_menu._apply_theme_mode(Design.MODE_DARK)
	await _frames(2)
	_restored = _snapshot()
	for key in _dark:
		var dark_entry: Dictionary = _dark[key]
		var restored_entry: Dictionary = _restored[key]
		for part in dark_entry:
			_check(
				restored_entry.get(part) == dark_entry[part],
				"restore.%s.%s" % [key, part]
			)

	# --- Live preview to High contrast (the same Settings Theme row) ------
	var applied_hc: String = _menu._apply_theme_mode(Design.MODE_HIGH_CONTRAST)
	_check(applied_hc == Design.MODE_HIGH_CONTRAST, "hc.mode=%s" % applied_hc)
	await _frames(2)
	_high_contrast = _snapshot()
	_check_expected("high_contrast", _high_contrast, _expected_high_contrast())
	for key in _dark:
		var dark_entry: Dictionary = _dark[key]
		var hc_entry: Dictionary = _high_contrast[key]
		for part in dark_entry:
			_check(
				hc_entry.get(part) != dark_entry[part],
				"hc.%s.%s" % [key, part]
			)
	_check_contrast("high_contrast", _high_contrast)

	# --- Back to Dark again restores the opening colours -------------------
	_menu._apply_theme_mode(Design.MODE_DARK)
	await _frames(2)
	_restored = _snapshot()
	for key in _dark:
		var dark_entry: Dictionary = _dark[key]
		var restored_entry: Dictionary = _restored[key]
		for part in dark_entry:
			_check(
				restored_entry.get(part) == dark_entry[part],
				"restore_hc.%s.%s" % [key, part]
			)

	# --- Start in Light, then open the pause menu --------------------------
	# Regression for the captured-constant bug: the panel resolved the light
	# surface while the title kept the dark text (1.05:1, unreadable). A fresh
	# instance opened while Light is already active must resolve both.
	var applied_again: String = _menu._apply_theme_mode(Design.MODE_LIGHT)
	_check(applied_again == Design.MODE_LIGHT, "light_start.mode=%s" % applied_again)
	await _frames(2)
	var pause_light = PauseMenuScene.instantiate()
	add_child(pause_light)
	await _frames(2)
	pause_light.configure(i18n)
	pause_light.open()
	await _frames(2)
	var light_panel: Color = _style_bg(pause_light._panel)
	var light_title: Color = pause_light._title.get_theme_color("font_color")
	var light_ratio := ContrastAudit.ratio(light_title, light_panel)
	_check(light_panel == Design.LIGHT_SURFACE_ALT, "light_start.panel=%s" % light_panel.to_html(true))
	_check(light_title == Design.LIGHT_TEXT, "light_start.title=%s" % light_title.to_html(true))
	_check(
		ContrastAudit.passes(light_ratio, false),
		"light_start.contrast=%.2f" % light_ratio
	)
	print(
		"LIGHT_MODE_PAUSE_START panel=%s title=%s ratio=%.2f"
		% [light_panel.to_html(false), light_title.to_html(false), light_ratio]
	)
	pause_light.queue_free()
	await _frames(2)
	_menu._apply_theme_mode(Design.MODE_DARK)
	await _frames(2)

	_report()


## One entry per fixed surface: `{fg, bg}` for text pairs or `{color}` for a
## fill that has no text sitting on it.
func _snapshot() -> Dictionary:
	var menu_panel = _menu.find_child("MenuPanel", true, false)
	var menu_bg := _style_bg(menu_panel)
	var settings_bg := _style_bg(_menu._settings_panel)
	var option_bg := _style_bg(_menu._settings_theme, "normal")
	var catalog_bg := _style_bg(_catalog._panel)
	var district_panel = _district._list.get_parent().get_parent()
	var district_bg := _style_bg(district_panel)
	var placement_bg := _style_bg(_placement)
	var campaign_bg := _style_bg(_campaign)
	var pause_bg := _style_bg(_pause._panel)
	var controls_bg := _style_bg(_controls._panel)
	var mods_background: ColorRect = null
	for child in _mods.get_children():
		if child is ColorRect:
			mods_background = child
			break
	var mods_bg: Color = mods_background.color if mods_background != null else Color.MAGENTA
	var menu_button: Button = _menu._buttons[1]
	var catalog_row: Button = _catalog._row_widgets["base:lumber"]["button"]
	var snap := {
		"menu.background": {"color": _menu._background_rect.color},
		"menu.panel": {"color": menu_bg},
		"menu.title": {"fg": _menu._title_label.get_theme_color("font_color"), "bg": menu_bg},
		"menu.subtitle": {"fg": _menu._subtitle_label.get_theme_color("font_color"), "bg": menu_bg},
		"menu.hint": {"fg": _menu._hint_label.get_theme_color("font_color"), "bg": menu_bg},
		"menu.footer": {"fg": _menu._footer_label.get_theme_color("font_color"), "bg": menu_bg},
		"menu.button": {
			"fg": menu_button.get_theme_color("font_color"),
			"bg": _style_bg(menu_button, "normal"),
		},
		"settings.panel": {"color": settings_bg},
		"settings.title": {"fg": _menu._settings_title.get_theme_color("font_color"), "bg": settings_bg},
		"settings.body": {"fg": _menu._settings_body.get_theme_color("font_color"), "bg": settings_bg},
		"settings.option": {
			"fg": _menu._settings_theme.get_theme_color("font_color"), "bg": option_bg,
		},
		"settings.option_on_panel": {
			"fg": _menu._settings_theme.get_theme_color("font_color"), "bg": settings_bg,
		},
		"settings.volume_value": {
			"fg": _menu._settings_volume_value.get_theme_color("font_color"),
			"bg": settings_bg,
		},
		"settings.row_label": {
			"fg": _menu._settings_volume_label.get_theme_color("font_color"),
			"bg": settings_bg,
		},
		"catalog.panel": {"color": catalog_bg},
		"catalog.title": {"fg": _catalog._title.get_theme_color("font_color"), "bg": catalog_bg},
		"catalog.subtitle": {
			"fg": _catalog._subtitle.get_theme_color("font_color"), "bg": catalog_bg,
		},
		"catalog.search": {
			"fg": _catalog._search_edit.get_theme_color("font_color"),
			"bg": _style_bg(_catalog._search_edit, "normal"),
		},
		"catalog.hint": {"fg": _catalog._hint.get_theme_color("font_color"), "bg": catalog_bg},
		"catalog.row_unselected": {
			"fg": catalog_row.get_theme_color("font_color"), "bg": catalog_bg,
		},
		"district.background": {"color": _district._background.color},
		"district.panel": {"color": district_bg},
		"district.title": {
			"fg": _district._title_label.get_theme_color("font_color"), "bg": district_bg,
		},
		"district.summary_title": {
			"fg": _district._summary_title.get_theme_color("font_color"),
			"bg": district_bg,
		},
		"district.zone_note": {
			"fg": _district._zone_mix_note.get_theme_color("font_color"),
			"bg": district_bg,
		},
		"placement.panel": {"color": placement_bg},
		"placement.title": {
			"fg": _placement._title.get_theme_color("font_color"), "bg": placement_bg,
		},
		"placement.label": {
			"fg": _placement._row_widgets["blueprint"]["label"].get_theme_color("font_color"),
			"bg": placement_bg,
		},
		"placement.value": {
			"fg": _placement._row_widgets["blueprint"]["value"].get_theme_color("font_color"),
			"bg": placement_bg,
		},
		"campaign.panel": {"color": campaign_bg},
		"campaign.title": {
			"fg": _campaign._title.get_theme_color("font_color"), "bg": campaign_bg,
		},
		"campaign.progress": {
			"fg": _campaign._progress.get_theme_color("font_color"), "bg": campaign_bg,
		},
		"campaign.current_step": {
			"fg": _campaign._rows[CURRENT_ROW].get_theme_color("font_color"),
			"bg": campaign_bg,
		},
		"campaign.footer": {
			"fg": _campaign._footer.get_theme_color("font_color"), "bg": campaign_bg,
		},
		"pause.panel": {"color": pause_bg},
		"pause.title": {
			"fg": _pause._title.get_theme_color("font_color"), "bg": pause_bg,
		},
		"controls.panel": {"color": controls_bg},
		"controls.title": {
			"fg": _controls._title.get_theme_color("font_color"), "bg": controls_bg,
		},
		"mods.background": {"color": mods_bg},
		"mods.title": {
			"fg": _mods._title_label.get_theme_color("font_color"), "bg": mods_bg,
		},
	}
	snap.merge(_panel_snapshot())
	return snap


## The five dashboard sub-panels that capture colours at build time: title,
## secondary line, first row, and the Copy action button (text + surface).
func _panel_snapshot() -> Dictionary:
	var snap: Dictionary = {}
	snap.merge(_panel_entries(
		"budget", _budget._title, _budget._hint, _budget._rows[0],
		_budget._copy_button))
	snap.merge(_panel_entries(
		"happiness", _happiness._title, _happiness._hint, _happiness._rows[0],
		_happiness._copy_button))
	snap.merge(_panel_entries(
		"events", _events._title, _events._overflow, _events._rows[0],
		_events._copy_button))
	snap.merge(_panel_entries(
		"district_budget", _district_budget._title, _district_budget._hint,
		_district_budget._pool[0]["button"], _district_budget._copy_button))
	snap.merge(_panel_entries(
		"construction", _construction._title, _construction._hint,
		_construction._rows[0], _construction._copy_button))
	return snap


func _panel_entries(
	prefix: String, title: Label, secondary: Label, row: Button, action: Button
) -> Dictionary:
	var surface := Design.surface()
	return {
		"%s.title" % prefix: {"fg": title.get_theme_color("font_color"), "bg": surface},
		"%s.secondary" % prefix: {"fg": secondary.get_theme_color("font_color"), "bg": surface},
		"%s.row" % prefix: {"fg": row.get_theme_color("font_color"), "bg": surface},
		"%s.action" % prefix: {
			"fg": action.get_theme_color("font_color"),
			"bg": _style_bg(action, "normal"),
		},
	}


func _expected_panels(mode: String) -> Dictionary:
	var title := Design.TEXT
	var muted := Design.TEXT_MUTED
	var action_bg := Design.SURFACE_ALT
	if mode == "light":
		title = Design.LIGHT_TEXT
		muted = Design.LIGHT_TEXT_MUTED
		action_bg = Design.LIGHT_SURFACE_ALT
	elif mode == "high_contrast":
		title = Design.HC_TEXT
		muted = Design.HC_TEXT_MUTED
		action_bg = Design.HC_SURFACE_ALT
	var expected: Dictionary = {}
	for prefix in ["budget", "happiness", "events", "district_budget", "construction"]:
		expected["%s.title" % prefix] = {"fg": title}
		expected["%s.secondary" % prefix] = {"fg": muted}
		expected["%s.row" % prefix] = {"fg": title}
		expected["%s.action" % prefix] = {"fg": title, "bg": action_bg}
	return expected


func _expected_dark() -> Dictionary:
	var expected := {
		"menu.background": {"color": Design.BG},
		"menu.panel": {"color": Design.SURFACE},
		"menu.title": {"fg": Design.TEXT},
		"menu.subtitle": {"fg": Design.TEXT_MUTED},
		"menu.hint": {"fg": Design.TEXT_MUTED},
		"menu.footer": {"fg": Design.TEXT_MUTED},
		"menu.button": {"fg": Design.ON_ACCENT, "bg": Design.ACCENT},
		"settings.panel": {"color": Design.SURFACE},
		"settings.title": {"fg": Design.TEXT},
		"settings.body": {"fg": Design.TEXT_MUTED},
		"settings.option": {"fg": Design.TEXT, "bg": Design.SURFACE_ALT},
		"settings.option_on_panel": {"fg": Design.TEXT},
		"settings.volume_value": {"fg": ContrastAudit.menu_accent("off", Design.MODE_DARK)},
		"settings.row_label": {"fg": Design.TEXT},
		"catalog.panel": {"color": Design.SURFACE_ALT},
		"catalog.title": {"fg": Design.TEXT},
		"catalog.subtitle": {"fg": Design.TEXT_MUTED},
		"catalog.search": {"fg": Design.TEXT, "bg": Design.SURFACE},
		"catalog.hint": {"fg": Design.TEXT_MUTED},
		"catalog.row_unselected": {"fg": Design.TEXT},
		"district.background": {"color": Design.BG},
		"district.panel": {"color": Design.SURFACE},
		"district.title": {"fg": Design.TEXT},
		"district.summary_title": {"fg": Design.TEXT},
		"district.zone_note": {"fg": Design.TEXT_MUTED},
		"placement.panel": {"color": Color(Design.SURFACE, 0.92)},
		"placement.title": {"fg": Design.INFO},
		"placement.label": {"fg": Design.TEXT_MUTED},
		"placement.value": {"fg": Design.TEXT},
		"campaign.panel": {"color": Design.SURFACE},
		"campaign.title": {"fg": Design.TEXT},
		"campaign.progress": {"fg": Design.TEXT_MUTED},
		"campaign.current_step": {"fg": Design.ACCENT},
		"campaign.footer": {"fg": Design.ACCENT},
		"pause.panel": {"color": Design.SURFACE_ALT},
		"pause.title": {"fg": Design.TEXT},
		"controls.panel": {"color": Design.SURFACE},
		"controls.title": {"fg": Design.TEXT},
		"mods.background": {"color": Design.BG},
		"mods.title": {"fg": Design.TEXT},
	}
	expected.merge(_expected_panels("dark"))
	return expected


func _expected_light() -> Dictionary:
	var expected := {
		"menu.background": {"color": Design.LIGHT_BG},
		"menu.panel": {"color": Design.LIGHT_SURFACE},
		"menu.title": {"fg": Design.LIGHT_TEXT},
		"menu.subtitle": {"fg": Design.LIGHT_TEXT_MUTED},
		"menu.hint": {"fg": Design.LIGHT_TEXT_MUTED},
		"menu.footer": {"fg": Design.LIGHT_TEXT_MUTED},
		"menu.button": {"fg": Design.LIGHT_ON_ACCENT, "bg": Design.LIGHT_ACCENT},
		"settings.panel": {"color": Design.LIGHT_SURFACE},
		"settings.title": {"fg": Design.LIGHT_TEXT},
		"settings.body": {"fg": Design.LIGHT_TEXT_MUTED},
		"settings.option": {"fg": Design.LIGHT_TEXT, "bg": Design.LIGHT_SURFACE_ALT},
		"settings.option_on_panel": {"fg": Design.LIGHT_TEXT},
		"settings.volume_value": {"fg": ContrastAudit.menu_accent("off", Design.MODE_LIGHT)},
		"settings.row_label": {"fg": Design.LIGHT_TEXT},
		"catalog.panel": {"color": Design.LIGHT_SURFACE_ALT},
		"catalog.title": {"fg": Design.LIGHT_TEXT},
		"catalog.subtitle": {"fg": Design.LIGHT_TEXT_MUTED},
		"catalog.search": {"fg": Design.LIGHT_TEXT, "bg": Design.LIGHT_SURFACE},
		"catalog.hint": {"fg": Design.LIGHT_TEXT_MUTED},
		"catalog.row_unselected": {"fg": Design.LIGHT_TEXT},
		"district.background": {"color": Design.LIGHT_BG},
		"district.panel": {"color": Design.LIGHT_SURFACE},
		"district.title": {"fg": Design.LIGHT_TEXT},
		"district.summary_title": {"fg": Design.LIGHT_TEXT},
		"district.zone_note": {"fg": Design.LIGHT_TEXT_MUTED},
		"placement.panel": {"color": Color(Design.LIGHT_SURFACE, 0.92)},
		"placement.title": {"fg": Design.LIGHT_INFO},
		"placement.label": {"fg": Design.LIGHT_TEXT_MUTED},
		"placement.value": {"fg": Design.LIGHT_TEXT},
		"campaign.panel": {"color": Design.LIGHT_SURFACE},
		"campaign.title": {"fg": Design.LIGHT_TEXT},
		"campaign.progress": {"fg": Design.LIGHT_TEXT_MUTED},
		"campaign.current_step": {"fg": Design.LIGHT_ACCENT},
		"campaign.footer": {"fg": Design.LIGHT_ACCENT},
		"pause.panel": {"color": Design.LIGHT_SURFACE_ALT},
		"pause.title": {"fg": Design.LIGHT_TEXT},
		"controls.panel": {"color": Design.LIGHT_SURFACE},
		"controls.title": {"fg": Design.LIGHT_TEXT},
		"mods.background": {"color": Design.LIGHT_BG},
		"mods.title": {"fg": Design.LIGHT_TEXT},
	}
	expected.merge(_expected_panels("light"))
	return expected


func _expected_high_contrast() -> Dictionary:
	var expected := {
		"menu.background": {"color": Design.HC_BG},
		"menu.panel": {"color": Design.HC_SURFACE},
		"menu.title": {"fg": Design.HC_TEXT},
		"menu.subtitle": {"fg": Design.HC_TEXT_MUTED},
		"menu.hint": {"fg": Design.HC_TEXT_MUTED},
		"menu.footer": {"fg": Design.HC_TEXT_MUTED},
		"menu.button": {"fg": Design.HC_ON_ACCENT, "bg": Design.HC_ACCENT},
		"settings.panel": {"color": Design.HC_SURFACE},
		"settings.title": {"fg": Design.HC_TEXT},
		"settings.body": {"fg": Design.HC_TEXT_MUTED},
		"settings.option": {"fg": Design.HC_TEXT, "bg": Design.HC_SURFACE_ALT},
		"settings.option_on_panel": {"fg": Design.HC_TEXT},
		"settings.volume_value": {"fg": ContrastAudit.menu_accent("off", Design.MODE_HIGH_CONTRAST)},
		"settings.row_label": {"fg": Design.HC_TEXT},
		"catalog.panel": {"color": Design.HC_SURFACE_ALT},
		"catalog.title": {"fg": Design.HC_TEXT},
		"catalog.subtitle": {"fg": Design.HC_TEXT_MUTED},
		"catalog.search": {"fg": Design.HC_TEXT, "bg": Design.HC_SURFACE},
		"catalog.hint": {"fg": Design.HC_TEXT_MUTED},
		"catalog.row_unselected": {"fg": Design.HC_TEXT},
		"district.background": {"color": Design.HC_BG},
		"district.panel": {"color": Design.HC_SURFACE},
		"district.title": {"fg": Design.HC_TEXT},
		"district.summary_title": {"fg": Design.HC_TEXT},
		"district.zone_note": {"fg": Design.HC_TEXT_MUTED},
		"placement.panel": {"color": Color(Design.HC_SURFACE, 0.92)},
		"placement.title": {"fg": Design.HC_INFO},
		"placement.label": {"fg": Design.HC_TEXT_MUTED},
		"placement.value": {"fg": Design.HC_TEXT},
		"campaign.panel": {"color": Design.HC_SURFACE},
		"campaign.title": {"fg": Design.HC_TEXT},
		"campaign.progress": {"fg": Design.HC_TEXT_MUTED},
		"campaign.current_step": {"fg": Design.HC_ACCENT},
		"campaign.footer": {"fg": Design.HC_ACCENT},
		"pause.panel": {"color": Design.HC_SURFACE_ALT},
		"pause.title": {"fg": Design.HC_TEXT},
		"controls.panel": {"color": Design.HC_SURFACE},
		"controls.title": {"fg": Design.HC_TEXT},
		"mods.background": {"color": Design.HC_BG},
		"mods.title": {"fg": Design.HC_TEXT},
	}
	expected.merge(_expected_panels("high_contrast"))
	return expected


func _check_expected(phase: String, actual: Dictionary, expected: Dictionary) -> void:
	for key in expected:
		var want: Dictionary = expected[key]
		for part in want:
			var value: Color = actual[key].get(part, Color.MAGENTA)
			_check(
				value == want[part],
				"%s.%s.%s=%s" % [phase, key, part, value.to_html(true)]
			)


func _check_contrast(phase: String, actual: Dictionary) -> void:
	for key in actual:
		var entry: Dictionary = actual[key]
		if not entry.has("fg") or not entry.has("bg"):
			continue
		var value := ContrastAudit.ratio(entry["fg"], entry["bg"])
		_check(
			ContrastAudit.passes(value, false),
			"%s.contrast.%s=%.2f" % [phase, key, value]
		)


func _report() -> void:
	if _failures.is_empty():
		print((
			"LIGHT_MODE status=ok checks=%d menu=1 settings=1 catalog=1 "
			+ "district=1 placement=1 campaign=1 panels=1 pause=1 controls=1 "
			+ "mods=1 light_start=1 switch=1 hc=1 contrast=1 restore=1"
		) % _checks)
		get_tree().quit(0)
		return
	push_error("Light mode smoke failed: " + ", ".join(_failures))
	print("LIGHT_MODE status=error checks=%d failures=%s" % [_checks, ",".join(_failures)])
	get_tree().quit(1)
