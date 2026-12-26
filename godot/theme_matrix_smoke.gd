extends Control

## Headless three-mode theme matrix for the key UI surfaces (docs/13 §7,
## docs/102 §4).
##
## Builds one instance of every key surface while Dark is active, then walks
## Dark / Light / High contrast through the same `UiTheme.apply_mode()` path the
## Settings Theme row previews. For each surface and mode it records the
## resolved surface fill and primary text colour, and checks:
## - every surface that follows the theme resolves to that mode's palette
##   tokens (surface + text) and differs from the other two modes;
## - a surface that does not follow the theme is only accepted as a pure
##   build-time capture: identical in all three modes and equal to the Dark
##   palette pair. Such captures are printed as `THEME_MATRIX_CAPTURED` lines
##   and reported as follow-ups, never silently counted as resolved;
## - a partially updating surface (some tokens follow, some stay captured) is a
##   failure;
## - every text/surface pair clears WCAG AA in every mode (the ratio is
##   printed per surface and mode).
##
## Surfaces: main menu, settings overlay, HUD, F1 dashboard shell, the sixteen
## F1 dashboard sub-panels (index, demand, budget breakdown, happiness
## breakdown, production, zone mix, zone growth, district budgets, events
## summary, construction queue, service staffing, age roadmap, season, loans,
## maintenance, advisor), build catalog, district overview, pause menu,
## controls help, mod manager, save picker.
##
## Run with:
##   godot --headless --fixed-fps 60 --path godot res://theme_matrix_smoke.tscn
##
## `scripts/smoke_theme_matrix.sh` runs it twice under isolated XDG
## directories and requires identical markers:
##   THEME_MATRIX status=ok modes=3 surfaces=30 checks=<n> contrast=1

const MainMenuScene = preload("res://main_menu.tscn")
const DistrictPanelScene = preload("res://district_panel.tscn")
const PauseMenuScene = preload("res://pause_menu.tscn")
const ControlsHelpScene = preload("res://controls_help.tscn")
const ModManagerScene = preload("res://mod_manager.tscn")
const ContentBrowserScene = preload("res://content_browser.tscn")
const RecipeUIPanel = preload("res://recipe_ui_panel.gd")
const RoadWidthUIPanel = preload("res://road_width_ui_panel.gd")
const MoveUIPanel = preload("res://mp_move_ui_panel.gd")
const WorldScene = preload("res://world_placement.tscn")
const BuildCatalog = preload("res://build_catalog.gd")
const WorldI18n = preload("res://world_i18n.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const Design = preload("res://ui_theme.gd")

const VIEWPORT := Vector2i(1920, 1080)
## WCAG 2.1 AA for normal-size text; every audited role is body-sized or
## smaller, so the stricter floor is used even for display headings.
const AA_NORMAL := 4.5

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _contrast_failures := 0
var _menu
var _world
var _catalog
var _district
var _pause
var _controls
var _mods
var _content_browser
var _recipe_panel
var _road_width_panel
var _move_panel
## One entry per surface: node/item pairs plus the palette tokens its
## surface fill and primary text are expected to resolve.
var _surfaces: Array = []
## id -> {mode -> {surface, text}} resolved pairs.
var _matrix: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var ui_theme = get_node_or_null("/root/UiTheme")
	if not _check(ui_theme != null, "autoload.ui_theme"):
		_report()
		return
	ui_theme.apply_mode(Design.MODE_DARK)
	await _build_surfaces()
	_register_surfaces()
	for theme_mode in Design.MODES:
		_apply_mode(theme_mode)
		await _frames(2)
		_capture(theme_mode)
	_evaluate()
	_report()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _frames(count: int = 2) -> void:
	for index in count:
		await get_tree().process_frame


# --- Surface construction ---------------------------------------------------

## Build every surface once in Dark. Live switches are then exercised on the
## same instances, which is what tells a re-resolving surface from one that
## captured its colours at build time.
func _build_surfaces() -> void:
	var i18n := WorldI18n.new("en")

	_menu = MainMenuScene.instantiate()
	add_child(_menu)
	await _frames(2)
	_menu._apply_locale("en")
	_menu._open_settings()
	_menu._open_slot_picker()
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
	await _frames(2)

	_district = DistrictPanelScene.instantiate()
	add_child(_district)
	await _frames(2)
	_district._load_fixture()
	await get_tree().process_frame

	_pause = PauseMenuScene.instantiate()
	add_child(_pause)
	await _frames(2)
	_pause.configure(i18n)
	_pause.open()
	await _frames(2)

	_controls = ControlsHelpScene.instantiate()
	add_child(_controls)
	await _frames(2)
	_controls.configure(i18n)
	_controls.open()
	await _frames(2)

	_mods = ModManagerScene.instantiate()
	_mods.configure(true)
	add_child(_mods)
	await _frames(2)

	# Wave 106 read-only content browser (base/no-live-pack state is still a
	# real themed surface: background + primary title token).
	_content_browser = ContentBrowserScene.instantiate()
	add_child(_content_browser)
	await _frames(2)
	_content_browser.set_locale("en")

	# Multiplayer debug panels mounted directly from their real scripts with
	# deterministic fixtures, matching the mp_world_client panel state.
	_recipe_panel = RecipeUIPanel.new()
	add_child(_recipe_panel)
	await _frames(1)
	_recipe_panel.set_locale("en")
	_recipe_panel.set_state(1, "Fixture workshop", "planks", "Planks", "clothing")
	_recipe_panel.set_status("refused", "clothing", "unknown_recipe", "Unknown workshop recipe.")
	_recipe_panel.open()

	_road_width_panel = RoadWidthUIPanel.new()
	add_child(_road_width_panel)
	await _frames(1)
	_road_width_panel.set_locale("en")
	_road_width_panel.set_state(7, "(0, 0)", "(4, 0)", 8, 10)
	_road_width_panel.set_status("refused", 8, "role.forbidden", "Mayor or admin role required.")
	_road_width_panel.open()

	_move_panel = MoveUIPanel.new()
	add_child(_move_panel)
	await _frames(1)
	_move_panel.set_locale("en")
	_move_panel.set_state(1, "Fixture cottage", Vector2(16.0, 16.0), 90, true, "", 18.0, 20.0, 90, 0, 2)
	_move_panel.set_status("refused", 1, 18.0, 20.0, 90, "MOVE_NOT_COMPLETED", "placement has an incomplete construction site")
	_move_panel.open()
	await _frames(2)

	_world = WorldScene.instantiate()
	add_child(_world)
	await _frames(3)
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_check(_world._toggle_dashboard(), "world.dashboard_open")
	_world._update_hud()
	await _frames(2)
	_refresh_wave106_surfaces()


## Switch the live theme through the main menu's Settings-row path, which
## applies the mode to the root and replays the menu's recorded roles. The
## catalog and district panel listen for the root theme change themselves; the
## HUD re-resolves on its next refresh.
func _apply_mode(theme_mode: String) -> void:
	if theme_mode == Design.mode():
		return
	_menu._apply_theme_mode(theme_mode)
	_world._update_hud()
	_refresh_wave106_surfaces()


func _refresh_wave106_surfaces() -> void:
	if _content_browser != null and is_instance_valid(_content_browser):
		_content_browser.apply_theme()
	for panel in [_recipe_panel, _road_width_panel, _move_panel]:
		if panel != null and is_instance_valid(panel):
			panel._refresh()


# --- Surface registry -------------------------------------------------------

## A surface backed by a stylebox fill and a theme-colour text role.
func _add_style_text(
	id: String,
	surface_node,
	surface_item: String,
	text_node,
	surface_token: String,
	text_token: String
) -> void:
	_surfaces.append({
		"id": id,
		"surface_node": surface_node,
		"surface_item": surface_item,
		"surface_kind": "style",
		"text_node": text_node,
		"text_item": "font_color",
		"surface_token": surface_token,
		"text_token": text_token,
	})


## F1 dashboard sub-panel: transparent section on the shared dashboard card,
## sampled by its primary title text.
func _add_dashboard_panel(id: String, panel) -> void:
	_add_style_text(
		id, _world.dashboard_panel, "panel", panel._title, "surface", "text"
	)


## A surface whose background is a ColorRect fill.
func _add_color_text(
	id: String,
	surface_node,
	text_node,
	surface_token: String,
	text_token: String
) -> void:
	_surfaces.append({
		"id": id,
		"surface_node": surface_node,
		"surface_item": "",
		"surface_kind": "color",
		"text_node": text_node,
		"text_item": "font_color",
		"surface_token": surface_token,
		"text_token": text_token,
	})


func _first_color_rect(root: Node) -> ColorRect:
	for child in root.get_children():
		if child is ColorRect:
			return child as ColorRect
	return null


func _ancestor_typed(node: Node, type_name: String) -> Node:
	var current := node
	while current != null:
		if current.is_class(type_name):
			return current
		current = current.get_parent()
	return null


func _register_surfaces() -> void:
	_add_style_text(
		"main_menu", _menu.find_child("MenuPanel", true, false), "panel",
		_menu._title_label, "surface", "text"
	)
	_add_style_text(
		"settings", _menu._settings_panel, "panel",
		_menu._settings_title, "surface", "text"
	)
	_add_style_text(
		"hud", _world.hud_panel, "panel",
		_world.hud, "surface", "text"
	)
	_add_style_text(
		"f1_dashboard", _world.dashboard_panel, "panel",
		_world.dashboard_title, "surface", "text"
	)
	# Sub-panels are transparent VBox sections hosted on the dashboard card.
	# Their primary text is the panel title; the surface token is the card fill
	# each section sits on, exactly as the shell check above resolves it.
	_add_dashboard_panel("f1_dashboard_index", _world.dashboard_index)
	_add_dashboard_panel("f1_demand", _world.demand_panel)
	_add_dashboard_panel("f1_budget_breakdown", _world.budget_panel)
	_add_dashboard_panel("f1_happiness_breakdown", _world.happiness_panel)
	_add_dashboard_panel("f1_production", _world.production_panel)
	_add_dashboard_panel("f1_zone_mix", _world.zone_mix_panel)
	_add_dashboard_panel("f1_zone_growth", _world.zone_growth_panel)
	_add_dashboard_panel("f1_district_budget", _world.district_budget_panel)
	_add_dashboard_panel("f1_events_summary", _world.events_summary_panel)
	_add_dashboard_panel("f1_construction_queue", _world.construction_queue_panel)
	_add_dashboard_panel("f1_service_staffing", _world.service_staffing_panel)
	_add_dashboard_panel("f1_age_roadmap", _world.age_roadmap_panel)
	_add_dashboard_panel("f1_season", _world.season_panel)
	_add_dashboard_panel("f1_loans", _world.loans_panel)
	_add_dashboard_panel("f1_maintenance", _world.maintenance_panel)
	_add_dashboard_panel("f1_advisor", _world.advisor_panel)
	_add_style_text(
		"build_catalog", _catalog._panel, "panel",
		_catalog._title, "surface_alt", "text"
	)
	_add_style_text(
		"district_overview", _district._list.get_parent().get_parent(), "panel",
		_district._title_label, "surface", "text"
	)
	_add_style_text(
		"pause_menu", _pause._panel, "panel",
		_pause._title, "surface_alt", "text"
	)
	_add_style_text(
		"controls_help", _controls._panel, "panel",
		_controls._title, "surface", "text"
	)
	_add_color_text(
		"mod_manager", _first_color_rect(_mods),
		_mods._title_label, "bg", "text"
	)
	_add_style_text(
		"save_picker", _ancestor_typed(_menu._slots_title, "PanelContainer"), "panel",
		_menu._slots_title, "surface", "text"
	)
	_add_color_text(
		"content_browser", _content_browser._background,
		_content_browser._title_label, "bg", "text"
	)
	_add_style_text(
		"mp_recipe_panel", _recipe_panel, "panel",
		_recipe_panel._title, "surface", "text"
	)
	_add_style_text(
		"mp_road_width_panel", _road_width_panel, "panel",
		_road_width_panel._title, "surface", "text"
	)
	_add_style_text(
		"mp_move_panel", _move_panel, "panel",
		_move_panel._title, "surface", "text"
	)


# --- Capture and evaluation -------------------------------------------------

func _resolve(entry: Dictionary) -> Dictionary:
	var surface := Color.MAGENTA
	var surface_node = entry["surface_node"]
	if surface_node != null and is_instance_valid(surface_node):
		if entry["surface_kind"] == "color":
			surface = surface_node.color
		else:
			var style: StyleBox = surface_node.get_theme_stylebox(entry["surface_item"])
			if style is StyleBoxFlat:
				surface = (style as StyleBoxFlat).bg_color
	var text := Color.MAGENTA
	var text_node = entry["text_node"]
	if text_node != null and is_instance_valid(text_node):
		text = text_node.get_theme_color(entry["text_item"])
	return {"surface": surface, "text": text}


func _capture(theme_mode: String) -> void:
	for entry in _surfaces:
		var id: String = entry["id"]
		if not _matrix.has(id):
			_matrix[id] = {}
		_matrix[id][theme_mode] = _resolve(entry)


func _expected(entry: Dictionary, theme_mode: String) -> Dictionary:
	var tokens := Design.palette_for(theme_mode)
	return {
		"surface": tokens[entry["surface_token"]],
		"text": tokens[entry["text_token"]],
	}


func _evaluate() -> void:
	for entry in _surfaces:
		var id: String = entry["id"]
		var rows: Dictionary = _matrix[id]
		var dark_pair: Dictionary = rows[Design.MODE_DARK]
		var follows := true
		var frozen := true
		var worst := INF
		for theme_mode in Design.MODES:
			var pair: Dictionary = rows[theme_mode]
			var expected := _expected(entry, theme_mode)
			var ratio := ContrastAudit.ratio(pair["text"], pair["surface"])
			worst = minf(worst, ratio)
			var contrast_ok := ratio >= AA_NORMAL
			if not contrast_ok:
				_contrast_failures += 1
			_check(
				contrast_ok,
				"%s.%s.contrast=%.2f" % [id, theme_mode, ratio]
			)
			print(
				"THEME_MATRIX_SURFACE id=%s mode=%s surface=%s text=%s ratio=%.2f"
				% [
					id, theme_mode,
					pair["surface"].to_html(false), pair["text"].to_html(false), ratio,
				]
			)
			if pair["surface"] != expected["surface"] or pair["text"] != expected["text"]:
				follows = false
			if pair["surface"] != dark_pair["surface"] or pair["text"] != dark_pair["text"]:
				frozen = false
		var dark_expected := _expected(entry, Design.MODE_DARK)
		var pure_capture: bool = (
			frozen
			and dark_pair["surface"] == dark_expected["surface"]
			and dark_pair["text"] == dark_expected["text"]
		)
		_check(follows or pure_capture, "%s.not_resolved_and_not_pure_capture" % id)
		if follows:
			for index in range(Design.MODES.size()):
				for other in range(index + 1, Design.MODES.size()):
					var first: Dictionary = rows[Design.MODES[index]]
					var second: Dictionary = rows[Design.MODES[other]]
					_check(
						first["surface"] != second["surface"]
							and first["text"] != second["text"],
						"%s.differs.%s.%s" % [id, Design.MODES[index], Design.MODES[other]]
					)
		elif pure_capture:
			print(
				"THEME_MATRIX_CAPTURED id=%s modes=3 surface=%s text=%s min_ratio=%.2f"
				% [
					id,
					dark_pair["surface"].to_html(false),
					dark_pair["text"].to_html(false),
					worst,
				]
			)


func _report() -> void:
	for failure in _failures:
		print("THEME_MATRIX_FAIL ", failure)
	var contrast := 0 if _contrast_failures > 0 else 1
	if not _failures.is_empty():
		print(
			"THEME_MATRIX status=error modes=%d surfaces=%d checks=%d contrast=%d"
			% [Design.MODES.size(), _surfaces.size(), _checks, contrast]
		)
		get_tree().quit(1)
		return
	print(
		"THEME_MATRIX status=ok modes=%d surfaces=%d checks=%d contrast=%d"
		% [Design.MODES.size(), _surfaces.size(), _checks, contrast]
	)
	get_tree().quit(0)
