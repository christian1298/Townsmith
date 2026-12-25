extends Node

## Headless contract for the read-only Locate building search modal
## (Ctrl+F / Locate HUD button, docs/100 B-137, docs/101, docs/102).
##
## Boots the real `world_placement.tscn` and exercises both the panel directly
## with a deterministic synthetic fixture (40 placements, duplicate names,
## shuffled ids, all kinds, districts, settlements, rotations, overflow) and
## the real bridge/world flow:
##   - Ctrl+F and the focusable HUD button open the modal; an empty world and a
##     missing/closed placement store show honest localized empty reasons;
##   - normalized rows are unique placement ids sorted ascending, capped at 32
##     with an overflow count; duplicate names stay separate rows keyed by id;
##   - case-insensitive deterministic search matches name, blueprint id, kind,
##     district, settlement, and id (with or without `#`), plus EN/DE localized
##     starter names and kinds;
##   - Up/Down/PageUp/PageDown/Home/End, Enter/A/Space, mouse, pad D-pad/A/B,
##     Esc/B close/focus return, and search-focused text-key isolation work;
##   - jumping closes the modal, returns focus to the build strip, moves the
##     Mayor camera to the exact placement anchor through the shared fly-to
##     (instant under Reduced motion), and never selects/mutates the city;
##   - photo mode hides/closes the modal and refuses opening; EN/DE labels and
##     bounded 120-character a11y names/descriptions hold under pseudo text;
##   - placement, construction, population, economy, service, utility, and road
##     checksums and save absence stay unchanged.
##
## Run with `--headless`; prints exactly:
##   LOCATE_BUILDING status=ok checks=<n> open=1 search=1 filter=1 order=1 jump=1 empty=1 pad=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const LocatePanel = preload("res://locate_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_LIMIT := 120
const MAX_RESULTS := 32
const FIXTURE_BASES := [
	Vector2(160.0, 180.0),
	Vector2(169.0, 125.0),
	Vector2(183.0, 153.0),
	Vector2(205.0, 112.0),
]
const FIXTURE_STARTERS := ["base:cottage", "base:cottage", "base:workshop", "base:sawmill"]
const FIXTURE_ROTATIONS := [0.0, 90.0, 180.0, 270.0]
const LOCATE_KEYS := [
	"base.ui.locate.title",
	"base.ui.locate.close",
	"base.ui.locate.close_desc",
	"base.ui.locate.subtitle",
	"base.ui.locate.hint",
	"base.ui.locate.search.label",
	"base.ui.locate.search.placeholder",
	"base.ui.locate.search.a11y_name",
	"base.ui.locate.search.a11y_desc",
	"base.ui.locate.clear",
	"base.ui.locate.clear_desc",
	"base.ui.locate.showing",
	"base.ui.locate.more",
	"base.ui.locate.filter.announce",
	"base.ui.locate.filter.announce_empty",
	"base.ui.locate.filter.all",
	"base.ui.locate.filter.kind_label",
	"base.ui.locate.filter.kind_a11y_group",
	"base.ui.locate.filter.age_label",
	"base.ui.locate.filter.age_a11y_group",
	"base.ui.locate.filter.all_kinds",
	"base.ui.locate.filter.all_ages",
	"base.ui.locate.filter.kind_chip",
	"base.ui.locate.filter.age_chip",
	"base.ui.locate.filter.chip_desc",
	"base.ui.locate.empty_city",
	"base.ui.locate.no_matches",
	"base.ui.locate.no_matches_filters",
	"base.ui.locate.age.wood",
	"base.ui.locate.age.masonry",
	"base.ui.locate.age.industrial",
	"base.ui.locate.age.modern",
	"base.ui.locate.age.information",
	"base.ui.locate.age.other",
	"base.ui.locate.store_closed",
	"base.ui.locate.unavailable",
	"base.ui.locate.opened",
	"base.ui.locate.opened_empty",
	"base.ui.locate.closed",
	"base.ui.locate.jumped",
	"base.ui.locate.jump_failed",
	"base.ui.locate.row",
	"base.ui.locate.row_desc",
	"base.ui.locate.no_district",
	"base.ui.locate.outside_settlements",
	"base.ui.locate.settlement_fallback",
	"base.ui.locate.kind.other",
	"base.ui.locate.a11y.title",
	"base.ui.locate.a11y.description",
	"base.ui.locate.a11y.live",
	"base.ui.building_detail.kind.residential",
	"base.ui.building_detail.kind.industry",
	"base.ui.building_detail.kind.civic",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _fixture_ids: Array = []
var _fixture_centers: Array = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_run_synthetic_panel_checks()
	await _run_row_tooltip_checks()

	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()

	if not _check(_world.locate_panel != null, "setup.panel"):
		_finish()
		return
	var panel = _world.locate_panel
	if not _check(not panel.is_open(), "setup.closed"):
		_finish()
		return
	if not _check(_world.locate_button != null, "setup.button"):
		_finish()
		return
	_check(_world.locate_button.focus_mode == Control.FOCUS_ALL, "setup.button_focus")
	_check(
		_world.locate_button.mouse_filter == Control.MOUSE_FILTER_STOP,
		"setup.button_mouse"
	)
	_check(
		not str(_world.locate_button.accessibility_name).is_empty()
		and not str(_world.locate_button.accessibility_description).is_empty(),
		"setup.button_a11y"
	)

	# --- empty real world: honest empty reason, Close focus, Esc closes ------
	_smoke_key(KEY_F, true)
	_check(panel.is_open(), "empty.open")
	var empty_state: Dictionary = _world.locate_building_state()
	_check(panel.row_count() == 0 and panel.empty_visible(), "empty.no_rows")
	_check(not panel.rows_visible(), "empty.rows_hidden")
	if not bool(empty_state.get("ok", false)):
		_check(panel.empty_text().contains("Placements unavailable"), "empty.unavailable")
	elif not bool(empty_state.get("open", false)):
		_check(panel.empty_text() == "Placement store is not open.", "empty.store_closed")
	else:
		_check(panel.empty_text() == "No buildings placed yet.", "empty.city")
	_check(not panel.filter_bar_visible(), "empty.search_hidden")
	_check(panel.focused_kind() == "close", "empty.focus_close")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == panel.close_button(), "empty.close_focused")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "empty.esc_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "empty.no_pause")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "empty.focus_return")

	# --- real fixture: 4 placements with duplicate names, rotations, context --
	if not _build_real_fixture():
		_finish()
		return
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var roads_before := str(_world.core.road_checksum())
	var selected_before: int = _world.selected_id
	var settlement_before: int = _world.selected_settlement_id
	var paused_before: bool = _world.time_paused
	var mode_before: String = _world.mode

	# --- Ctrl+F opens the real modal, sorted rows, duplicate names -----------
	_smoke_key(KEY_F, true)
	_check(panel.is_open(), "open.ctrl_f")
	_check(panel.title_text() == "Locate building", "open.title")
	_check(panel.subtitle_text() == "4 buildings", "open.subtitle")
	_check(panel.row_count() == 4, "open.rows_4")
	_check(panel.total_count() == 4, "open.total_4")
	_check(panel.matched_count() == 4 and panel.hidden_count() == 0, "open.counts")
	_check(panel.result_ids() == _fixture_ids, "order.ids_ascending")
	_check(panel.focused_kind() == "search", "open.focus_search")
	_check(panel.focus_owner_path() != "", "open.search_focused")
	_check(panel.filter_bar_visible(), "open.filter_bar")
	var search: LineEdit = panel.search_node()
	_check(
		search != null and search.focus_mode == Control.FOCUS_ALL
		and search.placeholder_text == "Name, kind, id, district, or settlement",
		"open.search_field"
	)
	_check(panel.focus_ring_style_ok(), "open.focus_ring")
	_check(panel.last_reveal_instant(), "open.reduced_motion_instant")
	_check(is_equal_approx(panel.panel_node().modulate.a, 1.0), "open.reduced_motion_alpha")
	var live: Label = panel.live_region()
	_check(
		live != null and live.modulate.a == 0.0
		and live.custom_minimum_size == Vector2(1.0, 1.0)
		and live.focus_mode == Control.FOCUS_NONE
		and live.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and live.accessibility_live == 1,
		"open.live_polite"
	)
	_check(panel.last_announcement_kind() == "open", "open.announce_kind")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "open.a11y_bounds_en")

	var id_a: int = int(_fixture_ids[0])
	var id_b: int = int(_fixture_ids[1])
	var id_c: int = int(_fixture_ids[2])
	var id_d: int = int(_fixture_ids[3])
	var en_a: String = panel.row_text(id_a)
	var en_b: String = panel.row_text(id_b)
	var en_c: String = panel.row_text(id_c)
	var en_d: String = panel.row_text(id_d)
	_check(
		en_a.contains("Cottage") and en_b.contains("Cottage")
		and en_a.contains("#%d" % id_a) and en_b.contains("#%d" % id_b),
		"rows.duplicate_names_keyed_by_id"
	)
	_check(
		en_a.contains("Residential") and en_a.contains("base:cottage")
		and en_a.contains("Alpha District") and en_a.contains("Alpha Settlement")
		and en_a.contains("0°"),
		"rows.first_fields"
	)
	_check(
		en_b.contains("90°") and en_b.contains("Beta District")
		and en_b.contains("Beta Settlement"),
		"rows.second_fields"
	)
	_check(
		en_c.contains("Workshop") and en_c.contains("Industry")
		and en_c.contains("base:workshop") and en_c.contains("No district")
		and en_c.contains("Outside settlements") and en_c.contains("180°"),
		"rows.third_fields"
	)
	_check(
		en_d.contains("Sawmill") and en_d.contains("270°"),
		"rows.fourth_rotation"
	)

	# --- modal swallowing and search-focused text keys ------------------------
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	_smoke_key(KEY_F1)
	_smoke_key(KEY_P)
	_smoke_key(KEY_E, true)
	_check(_world.dashboard_visible == dashboard_before, "modal.swallow_f1")
	_check(_world.photo_mode.is_active() == photo_before, "modal.swallow_p")
	_check(not (_world.events_panel != null and _world.events_panel.is_open()), "modal.swallow_ctrl_e")
	_check(not get_tree().paused, "modal.no_pause")
	_check(not panel.handle_key(KEY_B), "search.b_unclaimed")
	_check(not panel.handle_key(KEY_SPACE), "search.space_unclaimed")
	_check(not panel.handle_key(KEY_A), "search.a_unclaimed")
	var search_events: int = panel.announce_count()
	_smoke_key(KEY_B)
	_smoke_key(KEY_P)
	_smoke_key(KEY_G)
	_smoke_key(KEY_F1)
	_check(panel.is_open() and panel.focused_kind() == "search", "search.keys_keep_focus")
	_check(_world.dashboard_visible == dashboard_before, "search.no_dashboard")
	_check(_world.photo_mode.is_active() == photo_before, "search.no_photo")
	_check(_world.selected_id == selected_before, "search.no_selection")
	_check(not get_tree().paused, "search.no_pause")
	_check(panel.announce_count() >= search_events, "search.count_stable")

	# Typing through the real LineEdit text_changed path plus field filters.
	search.text = "cottage"
	search.text_changed.emit("cottage")
	_check(panel.search_text() == "cottage", "search.text_changed_handler")
	_check(panel.result_ids() == [id_a, id_b], "search.duplicate_name_ids")
	_check(panel.row_count() == 2 and panel.matched_count() == 2, "search.count")
	_check(panel.focused_kind() == "search", "search.focus_stays")
	_check(panel.filter_status_text().contains("Showing 2 of 2 matches (4 buildings)"), "search.status")
	_check(panel.last_announcement_kind() == "filter", "search.announce_kind")
	_check(panel.last_announcement().contains("2 of 2"), "search.announce_count")
	panel.set_search_text("base:workshop")
	_check(panel.result_ids() == [id_c], "search.blueprint_id")
	panel.set_search_text("workshop")
	_check(panel.result_ids() == [id_c], "search.name_any_locale")
	panel.set_search_text("industry")
	_check(panel.result_ids() == [id_c, id_d], "search.kind_code")
	panel.set_search_text("gewerbe")
	_check(panel.result_ids() == [id_c, id_d], "search.kind_de")
	panel.set_search_text("residential")
	_check(panel.result_ids() == [id_a, id_b], "search.kind_residential")
	panel.set_search_text("wohngebäude")
	_check(panel.result_ids() == [id_a, id_b], "search.kind_de_residential")
	panel.set_search_text("alpha district")
	_check(panel.result_ids() == [id_a], "search.district")
	panel.set_search_text("beta settlement")
	_check(panel.result_ids() == [id_b], "search.settlement")
	panel.set_search_text("#%d" % id_d)
	_check(panel.result_ids() == [id_d], "search.id_hash")
	panel.set_search_text(str(id_c))
	_check(panel.result_ids().has(id_c), "search.id_digits")
	panel.set_search_text("  COTTAGE  ")
	_check(panel.result_ids() == [id_a, id_b], "search.trim_case")
	panel.set_search_text("zzz-no-such-building")
	_check(
		panel.row_count() == 0 and panel.empty_visible()
		and panel.empty_text().contains("No matches")
		and not panel.rows_visible(),
		"empty.no_matches"
	)
	_check(panel.last_announcement_kind() == "filter", "empty.no_matches_announce")
	_check(not panel.clear_button().disabled, "empty.clear_enabled")
	panel.clear_button().pressed.emit()
	_check(
		panel.search_text() == "" and panel.row_count() == 4
		and panel.matched_count() == 4 and panel.hidden_count() == 0
		and not panel.empty_visible() and panel.focused_kind() == "search",
		"empty.clear_restores"
	)

	# --- keyboard navigation: Down/PageDown/Home/End + Enter jump -------------
	_smoke_key(KEY_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == id_a, "key.down_first")
	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == id_b, "key.down_second_duplicate")
	_smoke_key(KEY_PAGEDOWN)
	_check(panel.focused_id() == id_d, "key.pagedown_last")
	_smoke_key(KEY_PAGEUP)
	_check(panel.focused_id() == id_a, "key.pageup_first")
	_smoke_key(KEY_END)
	_check(panel.focused_id() == id_d, "key.end")
	_smoke_key(KEY_HOME)
	_check(panel.focused_id() == id_a, "key.home")
	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == id_b, "key.focus_second")
	var center_b: Vector2 = _fixture_centers[1]
	_smoke_key(KEY_ENTER)
	_check(not panel.is_open(), "jump.closed")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "jump.no_pause")
	_check(not get_tree().paused, "jump.tree_running")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "jump.focus_build_pad")
	var jump: Dictionary = _world.last_locate_jump()
	_check(bool(jump.get("ok", false)), "jump.ok")
	_check(int(jump.get("placement_id", -1)) == id_b, "jump.id_second")
	_check(bool(jump.get("closed", false)), "jump.closed_flag")
	_check(bool(jump.get("instant", false)), "jump.instant_reduced_motion")
	_check(
		absf(float(jump.get("x", 0.0)) - center_b.x) < 0.05
		and absf(float(jump.get("z", 0.0)) - center_b.y) < 0.05,
		"jump.anchor_xy"
	)
	_check(float(jump.get("radius", 0.0)) > 0.0, "jump.radius")
	var cam_target: Vector3 = _world.mayor_camera.target
	_check(
		absf(cam_target.x - center_b.x) < 0.05
		and absf(cam_target.z - center_b.y) < 0.05,
		"jump.camera_target"
	)
	_check(panel.last_announcement_kind() == "jump", "jump.announce_kind")
	_check(panel.last_announcement().contains("Cottage"), "jump.announce_name")
	_check(_world.selected_id == selected_before, "jump.no_selection")
	_check(_world.selected_settlement_id == settlement_before, "jump.no_settlement_selection")
	_check(_world.time_paused == paused_before, "jump.no_time_change")
	_check(_world.mode == mode_before, "jump.mode_unchanged")

	# --- search-focused Enter jumps the first result; HUD button opens --------
	_world.locate_button.pressed.emit()
	_check(panel.is_open(), "hud.open")
	_check(panel.focused_kind() == "search", "hud.focus_search")
	panel.set_search_text("sawmill")
	_check(panel.result_ids() == [id_d], "hud.search_sawmill")
	_smoke_key(KEY_ENTER)
	_check(not panel.is_open(), "hud.search_enter_jump_closed")
	jump = _world.last_locate_jump()
	_check(
		bool(jump.get("ok", false)) and int(jump.get("placement_id", -1)) == id_d,
		"hud.search_enter_jump_id"
	)
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "hud.jump_focus")

	# --- pad: D-pad navigates rows, A jumps, B closes without pausing ---------
	_smoke_key(KEY_F, true)
	_check(panel.is_open(), "pad.open")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == id_a, "pad.down_first")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_id() == id_b, "pad.down_second")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_id() == id_a, "pad.up_first")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_pad(_world, JOY_BUTTON_A)
	_check(not panel.is_open(), "pad.a_jump_closed")
	jump = _world.last_locate_jump()
	_check(
		bool(jump.get("ok", false)) and int(jump.get("placement_id", -1)) == id_b,
		"pad.a_jump_id"
	)
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "pad.a_jump_focus")
	_smoke_key(KEY_F, true)
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "pad.b_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.b_no_pause")
	_check(not get_tree().paused, "pad.b_tree_running")
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "pad.b_focus")

	# --- Esc and B close, focus returns, no pause state corruption ------------
	_smoke_key(KEY_F, true)
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "esc.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "esc.no_pause")
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "esc.focus_return")
	_smoke_key(KEY_F, true)
	_smoke_key(KEY_DOWN)
	_smoke_key(KEY_B)
	_check(not panel.is_open(), "b.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "b.no_pause")
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "b.focus_return")
	# Toggle chord while open is ignored while the search field owns focus.
	_smoke_key(KEY_F, true)
	_check(panel.is_open(), "toggle.open")
	_smoke_key(KEY_F, true)
	_check(panel.is_open(), "toggle.search_focus_keeps_open")
	_check(panel.focused_kind() == "search", "toggle.search_focus_kept")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "toggle.close")
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "toggle.focus")

	# --- row click jump picks the exact duplicate id, not the first name ------
	_world.locate_button.pressed.emit()
	panel.set_search_text("cottage")
	var row_b = panel._row_button(id_b)
	_check(row_b != null, "click.row_exists")
	if row_b != null:
		row_b.pressed.emit()
	_check(not panel.is_open(), "click.closed")
	jump = _world.last_locate_jump()
	_check(
		bool(jump.get("ok", false)) and int(jump.get("placement_id", -1)) == id_b
		and absf(float(jump.get("x", 0.0)) - center_b.x) < 0.05,
		"click.duplicate_target"
	)

	# --- real-world kind/age filters, combined text, jump, focus restore ------
	_world.locate_button.pressed.emit()
	_check(panel.is_open() and panel.focused_kind() == "search", "realfilter.open")
	_check(panel.kind_filter() == "all" and panel.age_filter() == "all", "realfilter.default_all")
	var kind_industry: Button = panel.kind_chip_node("industry")
	_check(kind_industry != null and kind_industry.focus_mode == Control.FOCUS_ALL, "realfilter.kind_chip")
	if kind_industry != null:
		kind_industry.pressed.emit()
	_check(
		panel.kind_filter() == "industry" and panel.result_ids() == [id_c, id_d]
		and panel.matched_count() == 2 and panel.hidden_count() == 0
		and panel.filter_status_text().contains("2 of 2 matches (4 buildings)"),
		"realfilter.kind_industry"
	)
	_check(panel.focused_kind() == "kind_chip" and panel.focused_filter_code() == "industry", "realfilter.chip_focus")
	# All placed starters in the wood-age fixture report wood; a non-wood age is
	# an honest empty result, never a fake match.
	panel.age_chip_node("wood").pressed.emit()
	_check(panel.age_filter() == "wood" and panel.result_ids() == [id_c, id_d], "realfilter.age_wood")
	panel.age_chip_node("industrial").pressed.emit()
	_check(
		panel.age_filter() == "industrial" and panel.row_count() == 0
		and panel.empty_visible() and panel.empty_text().contains("Clear the filters")
		and panel.last_announcement_kind() == "filter",
		"realfilter.age_empty"
	)
	panel.clear_button().pressed.emit()
	_check(
		panel.kind_filter() == "all" and panel.age_filter() == "all"
		and panel.result_ids() == _fixture_ids and panel.search_text() == "",
		"realfilter.clear"
	)
	# Combined text + kind filter, pad acceptance, exact jump and focus return.
	panel.set_kind_filter("industry", false)
	_check(panel._focus_search(false), "realfilter.focus_search")
	panel.set_search_text("workshop", false)
	_check(panel.result_ids() == [id_c], "realfilter.combined_text")
	_check(panel.focused_kind() == "search", "realfilter.combined_focus_search")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == id_c, "realfilter.pad_row")
	_pad(_world, JOY_BUTTON_A)
	_check(not panel.is_open(), "realfilter.jump_closed")
	jump = _world.last_locate_jump()
	_check(
		bool(jump.get("ok", false)) and int(jump.get("placement_id", -1)) == id_c,
		"realfilter.jump_id"
	)
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "realfilter.jump_focus")
	# Reopen resets filters; refresh while open is read-only and keeps rows ----
	_world.locate_button.pressed.emit()
	_check(
		panel.is_open() and panel.kind_filter() == "all" and panel.age_filter() == "all"
		and panel.search_text() == "" and panel.row_count() == 4,
		"realfilter.reopen_resets"
	)
	var refreshed: int = panel.refresh(_world.locate_building_state())
	_check(refreshed == 4 and panel.is_open(), "refresh.rows")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "refresh.close")

	# --- EN/DE labels and pseudo bounds on the real panel ---------------------
	_smoke_key(KEY_F, true)
	var en_title: String = panel.title_text()
	var en_placeholder: String = search.placeholder_text
	var en_row: String = panel.row_text(id_a)
	var en_clear: String = panel.clear_button().text
	var en_kind_label: String = panel.kind_label_text()
	var en_age_label: String = panel.age_label_text()
	var en_kind_chip: String = panel.kind_chip_text("residential")
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_check(panel.title_text() == "Gebäude finden" and panel.title_text() != en_title, "i18n.title_de")
	_check(search.placeholder_text != en_placeholder and not search.placeholder_text.contains("!base."), "i18n.placeholder_de")
	_check(panel.clear_button().text != en_clear, "i18n.clear_de")
	_check(
		panel.kind_label_text() != en_kind_label and panel.kind_label_text() == "Art"
		and panel.age_label_text() != en_age_label and panel.age_label_text() == "Zeitalter"
		and panel.kind_chip_text("residential") != en_kind_chip
		and panel.kind_chip_text("residential") == "Wohngebäude"
		and panel.age_chip_text("wood") == "Holz"
		and panel.age_chip_text("other") == "Unbekannt",
		"i18n.filter_de"
	)
	_check(
		panel.row_text(id_a).contains("Kate") and panel.row_text(id_a).contains("Wohngebäude")
		and panel.row_text(id_a) != en_row,
		"i18n.row_de"
	)
	panel.set_search_text("keine-treffer")
	_check(panel.empty_visible() and panel.empty_text().contains("Keine Treffer"), "i18n.empty_de")
	_check(not panel.empty_text().contains("!base."), "i18n.empty_de_raw")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.a11y_de")
	# Search still finds places by German starter name while DE is active.
	panel.set_search_text("Kate")
	_check(panel.result_ids() == [id_a, id_b], "i18n.search_de_name")
	panel.clear_search(false)
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_check(panel.title_text() == en_title, "i18n.restore_en")

	# Pseudo-expanded strings are clipped to the 120-character a11y bound.
	_world.i18n.set_override_table(_pseudo_table())
	panel.configure(_world.i18n)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.a11y_pseudo_bounds")
	_world.i18n.set_override_table({})
	panel.configure(_world.i18n)
	_check(panel.title_text() == en_title, "i18n.pseudo_restore")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "i18n.close")

	# --- photo mode hides/closes the modal and blocks Ctrl+F ------------------
	_smoke_key(KEY_F, true)
	_check(panel.is_open(), "photo.open_before")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.is_open(), "photo.closed")
	_check(not panel.visible, "photo.hidden")
	_check(not _world.locate_button.visible, "photo.button_hidden")
	_smoke_key(KEY_F, true)
	_check(not panel.is_open(), "photo.ctrl_f_blocked")
	_check(_world._open_locate_panel() == false, "photo.open_refused")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(panel.visible, "photo.restored")
	_check(_world.locate_button.visible, "photo.button_restored")
	_check(not panel.is_open(), "photo.stays_closed")
	_check(_world._open_locate_panel(), "photo.open_after_exit")
	_smoke_key(KEY_ESCAPE)

	# --- read-only: no store/save checksum or selection/pause state changed ---
	var readonly_ok := true
	readonly_ok = _check(
		str(_world.core.world_placement_checksum()) == placement_before,
		"readonly.placements"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.construction_checksum()) == construction_before,
		"readonly.construction"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.population_checksum()) == population_before,
		"readonly.population"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.economy_checksum()) == economy_before,
		"readonly.economy"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.services_checksum()) == services_before,
		"readonly.services"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.utilities_checksum()) == utilities_before,
		"readonly.utilities"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.road_checksum()) == roads_before,
		"readonly.roads"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.file_exists(save_path) == save_existed_before,
		"readonly.no_save"
	) and readonly_ok
	readonly_ok = _check(
		_world.selected_id == selected_before, "readonly.selected_id"
	) and readonly_ok
	readonly_ok = _check(
		_world.selected_settlement_id == settlement_before, "readonly.selected_settlement"
	) and readonly_ok
	readonly_ok = _check(_world.time_paused == paused_before, "readonly.time_paused") and readonly_ok
	readonly_ok = _check(not get_tree().paused, "readonly.tree_not_paused") and readonly_ok
	_check(readonly_ok, "marker.readonly")
	_finish()


func _run_synthetic_panel_checks() -> void:
	var i18n = WorldI18n.new("en")
	var panel = LocatePanel.new()
	add_child(panel)
	panel.configure(i18n)
	var jumps: Array = []
	panel.jump_requested.connect(func(id: int) -> void: jumps.append(id))
	var state := _synthetic_state()

	# Empty query: unique ids sorted ascending, capped at 32 with overflow.
	_check(panel.open(state), "synth.open")
	_check(panel.title_text() == "Locate building", "synth.title")
	_check(panel.total_count() == 40 and panel.matched_count() == 40, "synth.total")
	_check(panel.row_count() == MAX_RESULTS and panel.hidden_count() == 8, "order.overflow")
	var ids: Array = panel.result_ids()
	var expected_ids: Array = []
	for id in range(1, 33):
		expected_ids.append(id)
	_check(ids == expected_ids, "order.sorted_ascending_cap")
	_check(panel.filter_status_text().contains("Showing 32 of 40 matches (40 buildings)"), "order.status")
	_check(panel.filter_status_text().contains("8 more"), "order.overflow_text")
	_check(panel.focused_kind() == "search", "synth.focus_search")
	var unique_ids := {}
	for id in ids:
		unique_ids[int(id)] = true
	_check(panel.row_count() == ids.size() and unique_ids.size() == ids.size(), "order.unique_ids")

	# Row display: localized names/kinds, districts, settlements, rotations.
	_check(
		panel.row_text(3).contains("Cottage #3")
		and panel.row_text(3).contains("Residential")
		and panel.row_text(3).contains("base:cottage")
		and panel.row_text(3).contains("Beta District")
		and panel.row_text(3).contains("Beta Settlement")
		and panel.row_text(3).contains("180°"),
		"rows.fields_a"
	)
	_check(panel.row_text(7).contains("Cottage #7") and panel.row_text(7).contains("90°"), "rows.fields_b")
	_check(
		panel.row_text(12).contains("Workshop #12")
		and panel.row_text(12).contains("Industry")
		and panel.row_text(12).contains("No district")
		and panel.row_text(12).contains("Outside settlements")
		and panel.row_text(12).contains("270°"),
		"rows.fields_c"
	)
	_check(
		panel.row_text(20).contains("Custom Hall #20")
		and panel.row_text(20).contains("Civic")
		and panel.row_text(20).contains("local:custom_hall")
		and panel.row_text(20).contains("Alpha Settlement"),
		"rows.fields_d"
	)
	_check(panel.row_text(35).contains("Mystery Shed #35") and panel.row_text(35).contains("Other"), "rows.kind_other")
	_check(
		not panel.row_text(3).contains("Mystery")
		and not panel.row_text(7).contains("Beta District"),
		"rows.distinct"
	)

	# Search by every documented field, deterministic and case-insensitive.
	panel.set_search_text("  cOtTaGe  ", true)
	_check(panel.matched_count() == 2 and panel.result_ids() == [3, 7], "search.name_duplicate")
	_check(panel.row_count() == 2 and panel.hidden_count() == 0, "search.duplicate_rows")
	_check(panel.filter_status_text() == "Showing 2 of 2 matches (40 buildings)", "search.status")
	_check(panel.last_announcement_kind() == "filter", "search.announce_kind")
	_check(panel.last_announcement().contains("2 of 2"), "search.announce_count")
	panel.set_search_text("base:workshop", true)
	_check(panel.result_ids() == [12], "search.blueprint_id")
	panel.set_search_text("workshop", true)
	_check(panel.result_ids() == [12], "search.raw_name")
	panel.set_search_text("civic", true)
	_check(panel.result_ids() == [20], "search.kind_code")
	panel.set_search_text("gemeinwesen", true)
	_check(panel.result_ids() == [20], "search.kind_de")
	panel.set_search_text("residential", true)
	_check(panel.result_ids().has(3) and panel.result_ids().has(7) and panel.result_ids().size() == 32, "search.kind_residential")
	panel.set_search_text("wohngebäude", true)
	_check(panel.result_ids().has(3) and panel.result_ids().has(7), "search.kind_de_residential")
	panel.set_search_text("alpha district", true)
	_check(panel.result_ids() == [7, 20, 35], "search.district")
	panel.set_search_text("beta settlement", true)
	_check(panel.result_ids() == [3], "search.settlement")
	panel.set_search_text("#20", true)
	_check(panel.result_ids() == [20], "search.id_hash")
	panel.set_search_text("12", true)
	_check(panel.result_ids() == [12], "search.id_digits")
	panel.set_search_text("Kate", true)
	_check(panel.result_ids() == [3, 7], "search.de_name_cross_locale")
	panel.set_search_text("sonstige", true)
	_check(panel.result_ids() == [35], "search.kind_other_de")
	panel.set_search_text("Filler", true)
	_check(panel.matched_count() == 35 and panel.row_count() == 32 and panel.hidden_count() == 3, "search.filter_overflow")
	_check(panel.filter_status_text().contains("32 of 35") and panel.filter_status_text().contains("3 more"), "search.overflow_status")

	# No matches: localized empty state, live announcement, Clear restores.
	panel.set_search_text("no-such-thing", true)
	_check(
		panel.row_count() == 0 and panel.empty_visible()
		and not panel.rows_visible()
		and panel.empty_text() == "No matches. Clear the search to show all buildings.",
		"filter.no_matches"
	)
	_check(panel.focused_kind() == "search", "filter.empty_focus_stays")
	_check(panel.last_announcement_kind() == "filter" and panel.last_announcement().contains("No matches"), "filter.empty_announce")
	_check(not panel.clear_button().disabled, "filter.clear_enabled")
	panel.clear_button().pressed.emit()
	_check(
		panel.search_text() == "" and panel.row_count() == MAX_RESULTS
		and panel.matched_count() == 40 and panel.hidden_count() == 8
		and not panel.empty_visible() and panel.focused_kind() == "search",
		"filter.clear_restores"
	)
	_check(panel.clear_button().disabled, "filter.clear_disabled_empty")

	# Search-focused typing keys stay with the field; Enter jumps first result.
	_check(not panel.handle_key(KEY_B), "search.b_unclaimed")
	_check(not panel.handle_key(KEY_SPACE), "search.space_unclaimed")
	_check(not panel.handle_key(KEY_A), "search.a_unclaimed")
	panel.set_search_text("cottage", false)
	jumps.clear()
	_check(panel.handle_key(KEY_ENTER) and jumps == [3], "search.enter_jumps_first")
	_check(panel.is_open(), "search.enter_panel_stays_open_until_world")
	_check(panel.handle_key(KEY_DOWN), "search.down_enters_rows")
	_check(panel.focused_kind() == "row" and panel.focused_id() == 3, "search.down_first_row")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_id() == 7, "key.down_next")
	_check(panel.handle_key(KEY_END) and panel.focused_id() == 7, "key.end")
	_check(panel.handle_key(KEY_HOME) and panel.focused_id() == 3, "key.home")
	_check(panel.handle_key(KEY_UP) and panel.focused_id() == 7, "key.up_wrap")
	_check(panel.handle_key(KEY_SPACE) and jumps == [3, 7], "key.space_jump")
	_check(panel.handle_key(KEY_PAGEDOWN), "key.page_down")
	_check(panel.focused_kind() == "row" and panel.focused_id() == 7, "key.page_stays_row")
	_check(panel.handle_key(KEY_SPACE) and jumps == [3, 7, 7], "key.space_duplicate_id")
	# A (pad accept) jumps the focused duplicate-name row by id.
	panel.set_search_text("cottage", false)
	panel.handle_key(KEY_HOME)
	panel.handle_key(KEY_DOWN)
	_check(panel.focused_id() == 7, "pad.focus_second")
	_check(panel.handle_pad("ui_accept") and jumps == [3, 7, 7, 7], "pad.a_jump_id")
	# Mouse row press on id 3 while the query is active.
	panel.set_search_text("cottage", false)
	var row3 = panel._row_button(3)
	_check(row3 != null, "click.row_exists")
	if row3 != null:
		row3.pressed.emit()
	_check(int(jumps[jumps.size() - 1]) == 3, "click.jump_id")
	_check(panel.focused_id() == 3 and panel.focused_kind() == "row", "click.focus_row")
	# Escape/B close; B only when a row owns focus (search field keeps typing B).
	_check(panel.handle_key(KEY_B) and not panel.is_open(), "key.b_close")
	# Reopen and test pad navigation + B cancel.
	_check(panel.open(state), "pad.reopen")
	_check(panel.handle_pad("ui_down") and panel.focused_id() == 1, "pad.down_first")
	_check(panel.handle_pad("ui_down") and panel.focused_id() == 2, "pad.down_second")
	_check(panel.handle_pad("ui_up") and panel.focused_id() == 1, "pad.up_first")
	_check(panel.handle_pad("ui_cancel") and not panel.is_open(), "pad.b_cancel")

	# EN/DE labels and search over localized names/kinds.
	_check(panel.open(state), "i18n.reopen")
	var en_title: String = panel.title_text()
	var en_placeholder: String = panel.search_node().placeholder_text
	var en_row: String = panel.row_text(3)
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.title_text() == "Gebäude finden" and panel.title_text() != en_title, "i18n.title_de")
	_check(panel.search_node().placeholder_text != en_placeholder, "i18n.placeholder_de")
	_check(
		panel.row_text(3).contains("Kate") and panel.row_text(3).contains("Wohngebäude")
		and panel.row_text(3) != en_row,
		"i18n.row_de"
	)
	_check(panel.row_text(3).contains("Kein Bezirk") == false, "i18n.row_has_district")
	_check(panel.row_text(12).contains("Kein Bezirk") and panel.row_text(12).contains("Außerhalb von Siedlungen"), "i18n.no_district_de")
	panel.set_search_text("holz", true)
	_check(panel.result_ids().is_empty(), "i18n.kind_not_age")
	panel.set_search_text("Kate", true)
	_check(panel.result_ids() == [3, 7], "i18n.search_de_name")
	panel.set_search_text("zzz", true)
	_check(panel.empty_visible() and panel.empty_text().contains("Keine Treffer"), "i18n.empty_de")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.a11y_de")
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "i18n.esc_close")
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(panel.title_text() == en_title, "i18n.restore_en")

	# Pseudo-expanded long strings stay within 120 chars in the snapshot.
	_check(panel.open(state), "pseudo.reopen")
	i18n.set_override_table(_pseudo_table())
	panel.configure(i18n)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.a11y_pseudo")
	i18n.set_override_table({})
	panel.configure(i18n)
	_check(panel.title_text() == en_title, "i18n.pseudo_restore")
	panel.close()

	# Empty/unavailable states.
	_check(panel.open({"ok": false, "error_code": "bridge_test", "placements": []}), "empty.open_error")
	_check(
		panel.row_count() == 0 and panel.empty_visible()
		and panel.empty_text() == "Placements unavailable: bridge_test"
		and panel.focused_kind() == "close",
		"empty.unavailable"
	)
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "empty.error_esc")
	_check(panel.open({"ok": true, "open": false, "placements": []}), "empty.open_store_closed")
	_check(
		panel.row_count() == 0 and panel.empty_text() == "Placement store is not open."
		and panel.focused_kind() == "close",
		"empty.store_closed"
	)
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "empty.store_esc")
	_check(panel.open({"ok": true, "open": true, "placements": []}), "empty.open_city")
	_check(
		panel.row_count() == 0 and panel.empty_text() == "No buildings placed yet."
		and panel.focused_kind() == "close",
		"empty.city"
	)
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.empty_text() == "Noch keine Gebäude platziert.", "empty.city_de")
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "empty.city_esc")

	# --- kind/category/age filters (deterministic with text search) ----------
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(panel.open(state), "filter.open")
	_check(
		panel.kind_filter() == "all" and panel.category_filter() == "all"
		and panel.age_filter() == "all",
		"filter.default_all"
	)
	var wood_ids := [1, 3, 6, 7, 11, 12, 16, 21, 26, 31, 36]
	var masonry_ids := [2, 17, 20, 22, 27, 32, 37]
	var industrial_ids := [8, 13, 18, 23, 28, 33, 38]
	var other_age_ids := [35, 39, 40]
	_check(
		panel.kind_chip_text("all") == "All"
		and panel.kind_chip_text("residential") == "Residential"
		and panel.kind_chip_text("industry") == "Industry"
		and panel.kind_chip_text("civic") == "Civic"
		and panel.kind_chip_text("other") == "Other"
		and panel.age_chip_text("all") == "All"
		and panel.age_chip_text("wood") == "Wood"
		and panel.age_chip_text("masonry") == "Masonry"
		and panel.age_chip_text("industrial") == "Industrial"
		and panel.age_chip_text("modern") == "Modern"
		and panel.age_chip_text("information") == "Information"
		and panel.age_chip_text("other") == "Unknown"
		and panel.kind_label_text() == "Kind"
		and panel.age_label_text() == "Age",
		"filter.controls_en"
	)
	_check(
		not panel.set_kind_filter("bogus") and not panel.set_age_filter("wooden")
		and panel.kind_filter() == "all" and panel.age_filter() == "all",
		"filter.reject_unknown"
	)
	# Kind/category filter + fallback for malformed/missing kind.
	_check(panel.set_kind_filter("industry") and panel.result_ids() == [12], "kind.industry")
	_check(panel.matched_count() == 1 and panel.filter_status_text().contains("1 of 1 matches (40 buildings)"), "kind.status")
	_check(panel.set_category_filter("civic") and panel.result_ids() == [20], "category.civic")
	_check(panel.set_category_filter("other") and panel.result_ids() == [35], "category.malformed_kind_other")
	_check(panel.kind_chip_node("other").button_pressed, "category.chip_selected")
	# Age filter + fallback for missing/malformed age (never fake-matches known).
	panel.clear_filters(false)
	_check(panel.set_age_filter("wood") and panel.result_ids() == wood_ids, "age.wood")
	_check(panel.matched_count() == 11 and panel.hidden_count() == 0, "age.wood_count")
	_check(panel.set_age_filter("masonry") and panel.result_ids() == masonry_ids, "age.masonry")
	_check(panel.set_age_filter("industrial") and panel.result_ids() == industrial_ids, "age.industrial")
	_check(not panel.result_ids().has(35) and not panel.result_ids().has(39) and not panel.result_ids().has(40), "age.no_fake_match")
	_check(panel.set_age_filter("other") and panel.result_ids() == other_age_ids, "age.missing_malformed_other")
	_check(panel.matched_count() == 3, "age.other_count")
	# Combined kind+age, filtered ordering/cap, and overflow count.
	panel.clear_filters(false)
	_check(panel.set_kind_filter("residential"), "filter.kind_residential")
	_check(panel.matched_count() == 37 and panel.row_count() == MAX_RESULTS and panel.hidden_count() == 5, "kind.cap_counts")
	var residential_ids: Array = panel.result_ids()
	var residential_sorted := true
	for idx in range(1, residential_ids.size()):
		if int(residential_ids[idx - 1]) >= int(residential_ids[idx]):
			residential_sorted = false
	var expected_residential_head: Array = []
	for id in range(1, 35):
		if id != 12 and id != 20:
			expected_residential_head.append(id)
	_check(
		residential_sorted and residential_ids == expected_residential_head.slice(0, MAX_RESULTS),
		"kind.order_cap"
	)
	_check(panel.filter_status_text().contains("32 of 37") and panel.filter_status_text().contains("5 more"), "kind.overflow_status")
	_check(panel.set_age_filter("wood") and panel.result_ids() == [1, 3, 6, 7, 11, 16, 21, 26, 31, 36], "combined.kind_age_order")
	_check(panel.matched_count() == 10 and panel.hidden_count() == 0, "combined.kind_age_count")
	# Combined with text: deterministic AND, honest empty state, Clear filters.
	panel.set_search_text("cottage")
	_check(panel.result_ids() == [3, 7], "combined.text_kind_age")
	panel.set_search_text("workshop")
	_check(
		panel.row_count() == 0 and panel.matched_count() == 0 and panel.empty_visible()
		and panel.empty_text() == "No matches. Clear the filters to show all buildings."
		and panel.last_announcement_kind() == "filter"
		and panel.last_announcement().contains("No matches"),
		"combined.empty_honest"
	)
	_check(not panel.clear_button().disabled, "clear.enabled_when_filtered")
	panel.clear_button().pressed.emit()
	_check(
		panel.search_text() == "" and panel.kind_filter() == "all" and panel.age_filter() == "all"
		and panel.row_count() == MAX_RESULTS and panel.matched_count() == 40
		and panel.hidden_count() == 8 and not panel.empty_visible(),
		"clear.reset_all"
	)
	_check(panel.clear_button().disabled, "clear.disabled_when_clean")
	# Zero-match kind+age combination (civic + wood) is honest.
	panel.clear_filters(false)
	panel.set_kind_filter("civic")
	panel.set_age_filter("wood")
	_check(
		panel.row_count() == 0 and panel.matched_count() == 0
		and panel.empty_text() == "No matches. Clear the filters to show all buildings.",
		"combined.kind_age_empty"
	)
	# Focus traversal: Tab/Left/Right across search -> chips -> rows; Enter/A
	# activates chips; filter changes keep chip focus and refresh preserves it.
	panel.clear_filters(false)
	_smoke_synthetic_focus_reset(panel)
	_check(panel.focused_kind() == "search", "focus.search")
	_check(panel.handle_key(KEY_TAB) and panel.focused_kind() == "kind_chip", "focus.tab_kind")
	_check(panel.focused_filter_code() == "all", "focus.first_kind_all")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_filter_code() == "residential", "focus.right_kind")
	_check(panel.handle_key(KEY_ENTER) and panel.kind_filter() == "residential", "focus.enter_kind")
	_check(panel.focused_kind() == "kind_chip" and panel.focused_filter_code() == "residential", "focus.kind_stays")
	_check(panel.focus_owner_path() != "", "focus.owner_present")
	var saw_age := false
	for _step in range(24):
		if panel.focused_kind() == "age_chip":
			saw_age = true
			break
		panel.handle_key(KEY_TAB)
	_check(saw_age and panel.focused_filter_code() == "all", "focus.tab_age_chip")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_filter_code() == "wood", "focus.right_age")
	_check(panel.handle_key(KEY_ENTER) and panel.age_filter() == "wood", "focus.enter_age")
	_check(panel.result_ids() == [1, 3, 6, 7, 11, 16, 21, 26, 31, 36], "focus.combined_result")
	# Pad: D-pad right/accept changes chips, refresh restores chip focus.
	_check(panel.handle_pad("ui_right") and panel.focused_filter_code() == "masonry", "pad.right_age")
	_check(panel.handle_pad("ui_accept") and panel.age_filter() == "masonry", "pad.accept_age")
	_check(panel.focused_kind() == "age_chip" and panel.focused_filter_code() == "masonry", "pad.focus_age_stays")
	_check(panel.refresh(state) == 6 and panel.kind_filter() == "residential" and panel.age_filter() == "masonry", "filter.refresh_preserves")
	_check(panel.focused_kind() == "age_chip" and panel.focused_filter_code() == "masonry", "filter.refresh_focus")
	# Mouse chip press selects and keeps focus on chip.
	panel.age_chip_node("industrial").pressed.emit()
	_check(panel.age_filter() == "industrial" and panel.focused_filter_code() == "industrial", "click.chip")
	# Focused row removed by filter falls back to search; refresh row focus holds.
	panel.clear_filters(false)
	panel.set_kind_filter("industry")
	panel.set_age_filter("wood")
	_check(panel.handle_pad("ui_down") and panel.focused_kind() == "row" and panel.focused_id() == 12, "filter.pad_down_row")
	_check(panel.refresh(state) == 1 and panel.focused_kind() == "row" and panel.focused_id() == 12, "filter.row_refresh_focus")
	_check(panel.set_age_filter("masonry") and panel.focused_kind() == "search", "filter.row_removed_focus_search")
	# Esc/B on chip close and reopen resets filters/search.
	panel._focus_filter_chip("age", "wood", false)
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "filter.esc_close_chip")
	_check(panel.open(state) and panel.kind_filter() == "all" and panel.age_filter() == "all" and panel.search_text() == "", "filter.reopen_resets")
	_check(panel.focused_kind() == "search", "filter.reopen_focus_search")
	_check(panel._focus_filter_chip("kind", "residential", false), "filter.focus_for_pad_close")
	_check(panel.handle_pad("ui_cancel") and not panel.is_open(), "filter.pad_b_close_chip")
	# DE labels + pseudo bounds on filter controls.
	_check(panel.open(state), "filter.i18n_open")
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(
		panel.kind_label_text() == "Art" and panel.age_label_text() == "Zeitalter"
		and panel.kind_chip_text("residential") == "Wohngebäude"
		and panel.age_chip_text("wood") == "Holz"
		and panel.age_chip_text("other") == "Unbekannt"
		and panel.clear_button().text == "Filter zurücksetzen",
		"filter.i18n_de"
	)
	_check(panel.set_age_filter("wood") and panel.result_ids() == wood_ids, "filter.i18n_de_filter")
	panel.set_age_filter("wood")
	panel.set_kind_filter("civic")
	_check(
		panel.age_filter() == "wood" and panel.kind_filter() == "civic"
		and panel.empty_visible() and panel.empty_text().contains("Filter zurücksetzen"),
		"filter.i18n_de_empty"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "filter.i18n_de_a11y")
	i18n.set_override_table(_pseudo_table())
	panel.configure(i18n)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "filter.i18n_pseudo_a11y")
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.close()
	panel.queue_free()


## Long row text stays readable: the exact full text becomes the tooltip and a
## bounded screen-reader description, while fitting rows keep the row hint and
## no tooltip. Focus order over the rows is unchanged.
func _run_row_tooltip_checks() -> void:
	var i18n = WorldI18n.new("en")
	var panel = LocatePanel.new()
	panel.name = "LocateTooltipProbe"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	var long_name := (
		"Overlong Factory Of Extremely Specific Municipal Purpose ".repeat(4)
	).strip_edges()
	var state := {
		"ok": true,
		"open": true,
		"placements": [
			{
				"id": 1,
				"name": "Shed",
				"blueprint_id": "base:shed",
				"kind": "residential",
				"age": "wood",
				"district": "Alpha District",
				"settlement": "Alpha Settlement",
				"settlement_id": 1,
				"rotation_deg": 0.0,
				"center": [1.0, 0.0, 1.0],
			},
			{
				"id": 2,
				"name": long_name,
				"blueprint_id": "local:overlong_factory",
				"kind": "industry",
				"age": "wood",
				"district": "Alpha District",
				"settlement": "Alpha Settlement",
				"settlement_id": 1,
				"rotation_deg": 90.0,
				"center": [2.0, 0.0, 2.0],
			},
		],
	}
	_check(panel.open(state), "tooltip.open")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(panel.result_ids() == [1, 2], "tooltip.order")
	_check(
		not panel.row_truncated(1)
			and panel.row_tooltip(1).is_empty()
			and panel.row_a11y_description(1) == "Press Enter or A to move the camera to this building.",
		"tooltip.short_keeps_hint"
	)
	_check(
		panel.row_truncated(2)
			and panel.row_tooltip(2) == panel.row_text(2)
			and panel.row_a11y_description(2).length() <= 240
			and panel.row_text(2).begins_with(panel.row_a11y_description(2)),
		"tooltip.long_full_text"
	)
	_check(
		panel.handle_pad("ui_down")
			and panel.focused_kind() == "row"
			and panel.focused_id() == 1,
		"tooltip.focus_first"
	)
	_check(panel.handle_pad("ui_down") and panel.focused_id() == 2, "tooltip.focus_second")
	_check(panel.handle_pad("ui_down") and panel.focused_id() == 1, "tooltip.focus_wrap")
	panel.close()
	panel.queue_free()


func _smoke_synthetic_focus_reset(panel) -> void:
	# Close/reopen to put focus back in the search field with clean filters.
	panel.close()
	panel.open(_synthetic_state())


func _synthetic_state() -> Dictionary:
	var placements: Array = []
	var ages := ["wood", "masonry", "industrial", "modern", "information"]
	for id in range(40, 0, -1):
		var item := {
			"id": id,
			"name": "Tent",
			"blueprint_id": "base:tent",
			"kind": "residential",
			"age": ages[(id - 1) % ages.size()],
			"district": "Filler District",
			"settlement": "Filler Settlement",
			"settlement_id": 9,
			"rotation_deg": 0.0,
			"center": [float(id), 0.0, float(id)],
		}
		if id == 3:
			item["name"] = "Cottage"
			item["blueprint_id"] = "base:cottage"
			item["kind"] = "residential"
			item["age"] = "wood"
			item["district"] = "Beta District"
			item["settlement"] = "Beta Settlement"
			item["settlement_id"] = 2
			item["rotation_deg"] = 180.0
		elif id == 7:
			item["name"] = "Cottage"
			item["blueprint_id"] = "base:cottage"
			item["kind"] = "residential"
			item["age"] = "wood"
			item["district"] = "Alpha District"
			item["settlement"] = "Alpha Settlement"
			item["settlement_id"] = 1
			item["rotation_deg"] = 90.0
		elif id == 12:
			item["name"] = "Workshop"
			item["blueprint_id"] = "base:workshop"
			item["kind"] = "industry"
			item["age"] = "wood"
			item["district"] = ""
			item["settlement"] = ""
			item["settlement_id"] = -1
			item["rotation_deg"] = 270.0
		elif id == 20:
			item["name"] = "Custom Hall"
			item["blueprint_id"] = "local:custom_hall"
			item["kind"] = "civic"
			item["age"] = "masonry"
			item["district"] = "Alpha District"
			item["settlement"] = "Alpha Settlement"
			item["settlement_id"] = 1
			item["rotation_deg"] = 0.0
		elif id == 35:
			item["name"] = "Mystery Shed"
			item["blueprint_id"] = "local:mystery"
			item["kind"] = "mystery_kind"
			item.erase("age")
			item["district"] = "Alpha District"
			item["settlement"] = ""
			item["settlement_id"] = -1
			item["rotation_deg"] = 0.0
		elif id == 39:
			item["age"] = 17
		elif id == 40:
			item["age"] = "bogus_age"
		placements.append(item)
	placements.append("malformed-row")
	return {"ok": true, "open": true, "placements": placements}


func _build_real_fixture() -> bool:
	var fails_before := _failures.size()
	if not _check(_world._refresh_starter_order(), "fixture.starter_order"):
		return false
	for index in FIXTURE_STARTERS.size():
		var starter_id: String = str(FIXTURE_STARTERS[index])
		var blueprint: Dictionary = _world.core.starter_blueprint(SEED, starter_id)
		if not _check(bool(blueprint.get("ok", false)), "fixture.blueprint_%s" % starter_id):
			return false
		var path := str(blueprint.get("path", ""))
		var rotation := float(FIXTURE_ROTATIONS[index])
		var spot := _find_spot(path, FIXTURE_BASES[index], rotation)
		if not _check(not is_nan(spot.x), "fixture.spot_%d" % index):
			return false
		var placed: Dictionary = _world.core.world_place_blueprint(
			SEED, path, spot.x, spot.y, rotation
		)
		if not _check(
			bool(placed.get("ok", false)),
			"fixture.place_%d:%s" % [index, str(placed.get("error_code", ""))]
		):
			return false
		var placement: Dictionary = placed.get("placement", {})
		var id := int((placement as Dictionary).get("id", -1))
		if not _check(id >= 0, "fixture.id_%d" % index):
			return false
		_fixture_ids.append(id)
		_fixture_centers.append(_placement_center(id))
	# Rows are ordered by id ascending; fixture ids are created sequentially.
	var sorted_ids: Array = _fixture_ids.duplicate()
	sorted_ids.sort()
	if not _check(sorted_ids == _fixture_ids, "fixture.ids_ascending"):
		return false
	if not _check(_world.core.construction_add_materials(100000), "fixture.materials"):
		return false
	for _step in range(6):
		_world.core.construction_tick(3600.0)
	var c_a: Vector2 = _fixture_centers[0]
	var c_b: Vector2 = _fixture_centers[1]
	var found_a: Dictionary = _world.core.settlement_found(
		SEED, "Alpha Settlement", "player", roundi(c_a.x), roundi(c_a.y), 16
	)
	var found_b: Dictionary = _world.core.settlement_found(
		SEED, "Beta Settlement", "player", roundi(c_b.x), roundi(c_b.y), 16
	)
	if not _check(bool(found_a.get("ok", false)), "fixture.settlement_a"):
		return false
	if not _check(bool(found_b.get("ok", false)), "fixture.settlement_b"):
		return false
	var policy_a: Dictionary = _world.core.district_policy_create(
		SEED, "Alpha District", c_a.x, c_a.y, 16.0, 1.0, 1.0, true, PackedStringArray()
	)
	var policy_b: Dictionary = _world.core.district_policy_create(
		SEED, "Beta District", c_b.x, c_b.y, 16.0, 1.0, 1.0, true, PackedStringArray()
	)
	if not _check(bool(policy_a.get("ok", false)), "fixture.policy_a"):
		return false
	if not _check(bool(policy_b.get("ok", false)), "fixture.policy_b"):
		return false
	var state: Dictionary = _world.locate_building_state()
	var rows: Array = state.get("placements", [])
	if not _check(rows.size() == 4, "fixture.rows"):
		return false
	var rows_by_id := {}
	for row in rows:
		rows_by_id[int((row as Dictionary).get("id", -1))] = row
	var row_a: Dictionary = rows_by_id.get(int(_fixture_ids[0]), {})
	var row_b: Dictionary = rows_by_id.get(int(_fixture_ids[1]), {})
	var row_c: Dictionary = rows_by_id.get(int(_fixture_ids[2]), {})
	var row_d: Dictionary = rows_by_id.get(int(_fixture_ids[3]), {})
	_check(
		str(row_a.get("district", "")) == "Alpha District"
		and str(row_a.get("settlement", "")) == "Alpha Settlement"
		and str(row_a.get("kind", "")) == "residential"
		and str(row_a.get("age", "")) == "wood"
		and absf(float(row_a.get("rotation_deg", -1.0)) - 0.0) < 0.01,
		"fixture.attr_a"
	)
	_check(
		str(row_b.get("district", "")) == "Beta District"
		and str(row_b.get("settlement", "")) == "Beta Settlement"
		and str(row_b.get("kind", "")) == "residential"
		and str(row_b.get("age", "")) == "wood"
		and absf(float(row_b.get("rotation_deg", -1.0)) - 90.0) < 0.01,
		"fixture.attr_b"
	)
	_check(
		str(row_c.get("district", "")) == ""
		and str(row_c.get("settlement", "")) == ""
		and str(row_c.get("kind", "")) == "industry"
		and str(row_c.get("age", "")) == "wood"
		and absf(float(row_c.get("rotation_deg", -1.0)) - 180.0) < 0.01,
		"fixture.attr_c"
	)
	_check(
		str(row_d.get("district", "")) == ""
		and str(row_d.get("settlement", "")) == ""
		and str(row_d.get("kind", "")) == "industry"
		and str(row_d.get("age", "")) == "wood"
		and absf(float(row_d.get("rotation_deg", -1.0)) - 270.0) < 0.01,
		"fixture.attr_d"
	)
	return _failures.size() == fails_before


func _find_spot(path: String, base: Vector2, rotation: float) -> Vector2:
	for ring in range(0, 17):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(base.x + float(dx) * 4.0, base.y + float(dz) * 4.0)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, path, candidate.x, candidate.y, rotation
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(NAN, NAN)


func _placement_center(id: int) -> Vector2:
	var state: Dictionary = _world.core.world_placements()
	for raw in state.get("placements", []):
		if not (raw is Dictionary):
			continue
		var placement: Dictionary = raw
		if int(placement.get("id", -1)) != id:
			continue
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() >= 3:
			return Vector2(float(center[0]), float(center[2]))
	return Vector2(NAN, NAN)


func _pseudo_table() -> Dictionary:
	var long_text := "«" + "Long pseudo expanded locate building text ".repeat(5) + "»"
	var table := {}
	for key in LOCATE_KEYS:
		table[str(key)] = long_text
	return table


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "filter_status",
		"kind_label", "age_label",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("title", "")).is_empty() \
			or str(snapshot.get("panel", "")).is_empty() \
			or str(snapshot.get("description", "")).is_empty() \
			or str(snapshot.get("hint", "")).is_empty() \
			or str(snapshot.get("close", "")).is_empty() \
			or str(snapshot.get("search", "")).is_empty() \
			or str(snapshot.get("search_placeholder", "")).is_empty() \
			or str(snapshot.get("search_desc", "")).is_empty() \
			or str(snapshot.get("clear", "")).is_empty() \
			or str(snapshot.get("clear_desc", "")).is_empty() \
			or str(snapshot.get("kind_label", "")).is_empty() \
			or str(snapshot.get("age_label", "")).is_empty():
		return false
	for group in ["kind_chips", "age_chips"]:
		var chips: Array = snapshot.get(group, [])
		if not (chips is Array) or chips.is_empty():
			return false
		for raw_chip in chips:
			var chip: Dictionary = raw_chip
			for field in ["text", "name", "description"]:
				var value := str(chip.get(field, ""))
				if value.length() > A11Y_LIMIT or value.contains("!base."):
					return false
			if str(chip.get("text", "")).is_empty() \
					or str(chip.get("name", "")).is_empty() \
					or str(chip.get("description", "")).is_empty():
				return false
	for raw in snapshot.get("rows", []):
		var entry: Dictionary = raw
		for field in ["name", "description", "text"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty():
			return false
	return true


func _smoke_key(code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _finish() -> void:
	MenuSettings.apply_reduced_motion(false)
	if _failures.is_empty():
		print(
			"LOCATE_BUILDING status=ok checks=%d open=1 search=1 filter=1 order=1 jump=1 empty=1 pad=1 readonly=1 i18n=1"
			% _checks
		)
		print(
			"LOCATE_FILTER status=ok checks=%d kind=1 category=1 age=1 combined=1 empty=1 clear=1 focus=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Locate building smoke failed: " + ", ".join(_failures))
	print("LOCATE_BUILDING status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
