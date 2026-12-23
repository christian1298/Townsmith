extends Node

## Headless contract for the F1 dashboard Sections quick-jump index
## (docs/100 B-122, docs/57 §5.15, docs/102).
##
## Boots the real world scene, opens the F1 dashboard, and drives:
##   open     - title/order, top placement, initial demand focus preserved
##   jump     - first/middle/last visible sections via Enter/Space/A and policy
##   wrap     - Up/Down wrap inside the index, Home/Up reach routes, Esc/B cancel
##   missing  - disabled/empty sections stay listed with reasons and refuse;
##              hidden panels are omitted and stale jumps fail closed
##   pad      - D-pad Up from Demand reaches index; pad wrap/A/B work
##   readonly - focus/jumps/refresh/photo leave stores, save bytes untouched
##   i18n     - EN/DE labels differ; pseudo a11y names/descriptions bounded
##
## Prints exactly:
##   DASHBOARD_INDEX status=ok checks=<n> open=1 jump=1 wrap=1 missing=1 pad=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 18
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const EXPECTED_ORDER := [
	"demand", "production", "zone_mix", "district_budget", "policy",
	"budget", "happiness", "zone_growth", "maintenance", "advisor",
	"loans", "season", "service_staffing", "age_roadmap", "events_summary",
	"construction_queue",
]
const I18N_KEYS := [
	"base.ui.dashboard.index.title",
	"base.ui.dashboard.index.hint",
	"base.ui.dashboard.index.a11y.title",
	"base.ui.dashboard.index.a11y.description",
	"base.ui.dashboard.index.a11y.live",
	"base.ui.dashboard.index.disabled",
	"base.ui.dashboard.index.row_a11y",
	"base.ui.dashboard.index.state.ready",
	"base.ui.dashboard.index.a11y.ready",
	"base.ui.dashboard.index.a11y.disabled",
	"base.ui.dashboard.index.jumped",
	"base.ui.dashboard.index.refused",
	"base.ui.dashboard.index.unavailable",
]
const PSEUDO_PREFIXES := [
	"base.ui.dashboard.",
	"base.ui.demand.title",
	"base.ui.production.title",
	"base.ui.zone_mix.",
	"base.ui.district_budget.",
	"base.ui.district_policy.row_title",
	"base.ui.budget.title",
	"base.ui.happiness.title",
	"base.ui.zone_growth.",
	"base.ui.maintenance.",
	"base.ui.advisor.title",
	"base.ui.debt.",
	"base.ui.season.title",
	"base.ui.service_staffing.",
	"base.ui.age_roadmap.",
	"base.ui.events_summary.",
	"base.ui.construction_queue.",
]
const TOOLTIP_LONG_LABEL := (
	"Resources & production · unavailable · This deliberately long section "
	+ "label keeps going so the pinned dashboard column must truncate it "
	+ "instead of silently hiding the rest"
)
const TOOLTIP_LONG_REASON := (
	"This deliberately long disabled reason also overflows the pinned "
	+ "dashboard column so its combined row text needs a tooltip too"
)

var _world
var _checks := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var open_ok := true
	var jump_ok := true
	var wrap_ok := true
	var missing_ok := true
	var pad_ok := true
	var tooltip_ok := true
	var readonly_ok := true
	var i18n_ok := true

	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return
	var spot := _find_spot(FIXTURE_X, FIXTURE_Z)
	var placed: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0
	)
	if not _check(bool(placed.get("ok", false)), "place_fixture"):
		_report("place:%s" % str(placed.get("error_code", "?")))
		return

	var index = _world.dashboard_index
	if not _check(index != null, "index_present"):
		_report("index")
		return
	var save_bytes := _write_save("dashboard_index.json")
	if not _check(not save_bytes.is_empty(), "save_written"):
		_report("save")
		return
	var checksums_before := _checksums(_world.core)

	# --- open/order/initial focus ------------------------------------------
	open_ok = _check(index.get_index() < _world.demand_panel.get_index(), "index_above_demand") and open_ok
	open_ok = _check(_world._toggle_dashboard(), "dashboard_opens") and open_ok
	open_ok = _check(_world.dashboard_visible and _world.dashboard_panel.visible, "dashboard_visible") and open_ok
	open_ok = _check(index.is_visible_in_tree(), "index_visible") and open_ok
	open_ok = _check(
		_world.demand_panel.has_row_focus() and _world.demand_panel.focused_index() == 0,
		"open_keeps_demand_focus"
	) and open_ok
	open_ok = _check(index.title_text() == "Sections", "title_copy") and open_ok
	open_ok = _check(index.hint_text().contains("Home"), "hint_names_home") and open_ok
	open_ok = _check(index.section_ids() == EXPECTED_ORDER, "order_matches_stack") and open_ok
	open_ok = _check(index.visible_count() == EXPECTED_ORDER.size(), "visible_count") and open_ok
	open_ok = _check(index.focus_style_present(), "focus_ring_present") and open_ok
	open_ok = _check(index.focus_neighbors_ok(), "focus_neighbors_wired") and open_ok
	for section_id in EXPECTED_ORDER:
		open_ok = _check(
			not index.row_text(str(section_id)).is_empty()
				and not index.row_text(str(section_id)).contains("!base.ui."),
			"row_text_%s" % str(section_id)
		) and open_ok
		open_ok = _check(
			not index.row_a11y_name(str(section_id)).is_empty()
				and index.row_a11y_name(str(section_id)).length() <= A11Y_NAME_LIMIT
				and index.row_a11y_description(str(section_id)).length() <= A11Y_DESC_LIMIT,
			"row_a11y_%s" % str(section_id)
		) and open_ok
	for section_id in [
		"demand", "production", "zone_mix", "policy", "budget", "happiness",
		"season", "service_staffing", "age_roadmap",
	]:
		open_ok = _check(index.is_enabled(str(section_id)), "enabled_%s" % str(section_id)) and open_ok
	open_ok = _check(
		not index.is_enabled("zone_growth")
			and not index.reason_for("zone_growth").is_empty()
			and index.row_text("zone_growth").contains(index.reason_for("zone_growth")),
		"disabled_zone_growth_reason"
	) and open_ok
	# The new tail sections are truthful to their live panels in this fixture
	# (the placed site gives the construction queue a row; events may be empty).
	open_ok = _check(
		index.is_enabled("construction_queue")
			== (_world.construction_queue_panel.visible_count() > 0)
			and index.is_enabled("events_summary")
				== (_world.events_summary_panel.row_count() > 0),
		"tail_sections_truthful"
	) and open_ok
	open_ok = _check(
		index.is_enabled("loans")
			and _world.loans_panel.borrow_button_enabled()
			and index.reason_for("loans").is_empty(),
		"enabled_loans_borrow_action"
	) and open_ok
	open_ok = _check(
		not index.is_enabled("maintenance")
			and not index.reason_for("maintenance").is_empty()
			and index.row_text("maintenance").contains(index.reason_for("maintenance")),
		"disabled_maintenance_reason"
	) and open_ok

	# --- keyboard Home route, wrap, Enter/Space jumps ----------------------
	_world._unhandled_input(_key(KEY_HOME))
	wrap_ok = _check(
		index.has_row_focus() and index.focused_index() == 0 and index.focused_id() == "demand",
		"home_focuses_index"
	) and wrap_ok
	_world._unhandled_input(_key(KEY_UP))
	wrap_ok = _check(index.focused_index() == EXPECTED_ORDER.size() - 1, "keyboard_up_wrap") and wrap_ok
	_world._unhandled_input(_key(KEY_UP))
	wrap_ok = _check(index.focused_index() == EXPECTED_ORDER.size() - 2, "keyboard_up_step") and wrap_ok
	_world._unhandled_input(_key(KEY_DOWN))
	wrap_ok = _check(index.focused_index() == EXPECTED_ORDER.size() - 1, "keyboard_down_step") and wrap_ok
	_world._unhandled_input(_key(KEY_DOWN))
	wrap_ok = _check(index.focused_index() == 0 and index.focused_id() == "demand", "keyboard_down_wrap") and wrap_ok

	_world._unhandled_input(_key(KEY_ENTER))
	jump_ok = _check(
		_world.demand_panel.has_row_focus() and _world.demand_panel.focused_index() == 0,
		"enter_jumps_first"
	) and jump_ok
	jump_ok = _check(
		str(index.state().get("last_jump_id", "")) == "demand"
			and bool(index.state().get("last_jump_ok", false))
			and int(index.state().get("jump_count", 0)) == 1,
		"enter_jump_state"
	) and jump_ok
	jump_ok = _check(
		index.live_text().contains("Demand")
			and index.live_level() == 1
			and index.live_text().length() <= A11Y_NAME_LIMIT,
		"jump_live_polite"
	) and jump_ok

	_world._unhandled_input(_key(KEY_HOME))
	wrap_ok = _check(index.focus_section("budget"), "focus_budget") and wrap_ok
	_world._unhandled_input(_key(KEY_SPACE))
	jump_ok = _check(
		_world.budget_panel.has_row_focus() and _world.budget_panel.focused_index() == 0,
		"space_jumps_middle"
	) and jump_ok
	jump_ok = _check(
		str(index.state().get("last_jump_id", "")) == "budget"
			and int(index.state().get("jump_count", 0)) == 2
			and index.live_text().contains("Budget"),
		"space_jump_state"
	) and jump_ok

	# Policy row uses the dedicated policy button route.
	_world._unhandled_input(_key(KEY_HOME))
	index.focus_section("policy")
	_world._unhandled_input(_key(KEY_ENTER))
	jump_ok = _check(
		_world.dashboard_policy_button.has_focus()
			and str(index.state().get("last_jump_id", "")) == "policy",
		"enter_jumps_policy"
	) and jump_ok

	# --- pad: Demand Up reaches index, pad wrap/A jumps last ----------------
	_world.demand_panel.focus_first()
	pad_ok = _check(_world._dispatch_gamepad("ui_up"), "pad_up_dispatch") and pad_ok
	pad_ok = _check(index.has_row_focus() and index.focused_index() == 0, "pad_up_reaches_index") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_up"), "pad_wrap_dispatch") and pad_ok
	pad_ok = _check(index.focused_index() == EXPECTED_ORDER.size() - 1, "pad_up_wrap") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_down"), "pad_down_dispatch") and pad_ok
	pad_ok = _check(index.focused_index() == 0, "pad_down_wrap") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_up"), "pad_last_dispatch") and pad_ok
	pad_ok = _check(
		index.focused_id() == "construction_queue",
		"pad_last_focus"
	) and pad_ok
	index.focus_section("service_staffing")
	pad_ok = _check(_world._dispatch_gamepad("ui_accept"), "pad_accept_dispatch") and pad_ok
	jump_ok = _check(
		_world.service_staffing_panel.has_row_focus()
			and _world.service_staffing_panel.focused_index() == 0,
		"pad_jumps_last"
	) and jump_ok
	jump_ok = _check(
		str(index.state().get("last_jump_id", "")) == "service_staffing"
			and index.live_text().contains("Service staffing")
			and index.live_level() == 1,
		"pad_jump_state"
	) and jump_ok
	pad_ok = _check(
		_world.service_staffing_panel.has_row_focus() and not index.has_row_focus(),
		"pad_jump_moves_focus"
	) and pad_ok

	# --- missing/empty fallback --------------------------------------------
	_world._unhandled_input(_key(KEY_HOME))
	index.focus_section("maintenance")
	var jumps_before_disabled := int(index.state().get("jump_count", 0))
	var refusals_before_disabled := int(index.state().get("refusal_count", 0))
	_world._unhandled_input(_key(KEY_ENTER))
	missing_ok = _check(
		index.has_row_focus() and index.focused_id() == "maintenance",
		"disabled_keeps_index_focus"
	) and missing_ok
	missing_ok = _check(
		int(index.state().get("jump_count", 0)) == jumps_before_disabled
			and int(index.state().get("refusal_count", 0)) == refusals_before_disabled + 1
			and not bool(index.state().get("last_jump_ok", true))
			and str(index.state().get("last_jump_id", "")) == "maintenance",
		"disabled_refuses"
	) and missing_ok
	var maintenance_focusable: bool = _world.maintenance_panel.focus_first()
	missing_ok = _check(
		not maintenance_focusable
			and not _world.maintenance_panel.has_control_focus(),
		"disabled_no_target_focus"
	) and missing_ok
	missing_ok = _check(
		index.live_text().contains(index.reason_for("maintenance"))
			and index.live_text().length() <= A11Y_NAME_LIMIT
			and index.live_level() == 1,
		"disabled_live_reason"
	) and missing_ok

	# Hidden panel is omitted from order; stale jump refuses without focusing.
	_world.zone_mix_panel.visible = false
	_world._update_dashboard()
	missing_ok = _check(
		not index.section_ids().has("zone_mix")
			and index.section_ids().size() == EXPECTED_ORDER.size() - 1,
		"hidden_panel_omitted"
	) and missing_ok
	index.focus_first()
	var jumps_before_hidden := int(index.state().get("jump_count", 0))
	var refusals_before_hidden := int(index.state().get("refusal_count", 0))
	missing_ok = _check(
		not _world._jump_to_dashboard_section("zone_mix"),
		"hidden_jump_refused"
	) and missing_ok
	_world._on_dashboard_index_jump_requested("zone_mix")
	missing_ok = _check(
		int(index.state().get("jump_count", 0)) == jumps_before_hidden
			and int(index.state().get("refusal_count", 0)) == refusals_before_hidden + 1
			and index.has_row_focus()
			and not _world.zone_mix_panel.has_row_focus(),
		"hidden_no_focus_or_count"
	) and missing_ok
	missing_ok = _check(
		index.live_text().length() <= A11Y_NAME_LIMIT and index.live_level() == 1,
		"hidden_live_bound"
	) and missing_ok
	_world.zone_mix_panel.visible = true
	_world._update_dashboard()
	missing_ok = _check(index.section_ids() == EXPECTED_ORDER, "hidden_panel_restored") and missing_ok

	# --- cancellation: Esc, B, pad B close dashboard as usual ---------------
	_world._unhandled_input(_key(KEY_HOME))
	_world._unhandled_input(_key(KEY_ESCAPE))
	missing_ok = _check(not _world.dashboard_visible, "esc_closes_dashboard") and missing_ok
	_world._toggle_dashboard()
	_world._unhandled_input(_key(KEY_HOME))
	_world._unhandled_input(_key(KEY_B))
	missing_ok = _check(not _world.dashboard_visible, "b_closes_dashboard") and missing_ok
	_world._toggle_dashboard()
	_world._unhandled_input(_key(KEY_HOME))
	pad_ok = _check(_world._dispatch_gamepad("ui_cancel"), "pad_cancel_dispatch") and pad_ok
	pad_ok = _check(not _world.dashboard_visible, "pad_cancel_closes_dashboard") and pad_ok

	# --- Reduced motion, photo mode hide/restore ----------------------------
	_world._toggle_dashboard()
	_world._unhandled_input(_key(KEY_HOME))
	MenuSettings.apply_reduced_motion(true)
	jump_ok = _check(not index.uses_motion() and index.last_reveal_instant(), "reduced_instant") and jump_ok
	index.focus_section("season")
	_world._dispatch_gamepad("ui_accept")
	jump_ok = _check(
		_world.season_panel.has_row_focus()
			and str(index.state().get("last_jump_id", "")) == "season",
		"reduced_jump_immediate"
	) and jump_ok
	MenuSettings.apply_reduced_motion(false)

	_world._unhandled_input(_key(KEY_HOME))
	open_ok = _check(index.has_row_focus(), "home_before_photo") and open_ok
	open_ok = _check(_world._toggle_photo_mode(), "photo_enter") and open_ok
	open_ok = _check(
		_world.photo_mode != null and _world.photo_mode.is_active()
			and not _world.dashboard_panel.is_visible_in_tree()
			and not index.is_visible_in_tree(),
		"photo_hides_index"
	) and open_ok
	var photo_jumps := int(index.state().get("jump_count", 0))
	open_ok = _check(not _world._jump_to_dashboard_section("demand"), "photo_blocks_jump") and open_ok
	open_ok = _check(not _world._dispatch_gamepad("ui_accept"), "photo_blocks_pad") and open_ok
	open_ok = _check(int(index.state().get("jump_count", 0)) == photo_jumps, "photo_no_jump_count") and open_ok
	open_ok = _check(_world._toggle_photo_mode(), "photo_exit") and open_ok
	open_ok = _check(
		_world.dashboard_panel.is_visible_in_tree() and index.is_visible_in_tree(),
		"photo_restores_index"
	) and open_ok
	_world._update_dashboard()
	open_ok = _check(index.section_ids() == EXPECTED_ORDER, "photo_restores_order") and open_ok
	_world._unhandled_input(_key(KEY_HOME))
	_world._unhandled_input(_key(KEY_ENTER))
	open_ok = _check(
		_world.demand_panel.has_row_focus()
			and str(index.state().get("last_jump_id", "")) == "demand",
		"jump_after_photo"
	) and open_ok

	# --- truncation tooltips: full text on clipped rows, none when it fits --
	_world._unhandled_input(_key(KEY_HOME))
	index.focus_section("budget")
	var focus_before_tooltip: String = index.focused_id()
	index.refresh([
		{
			"id": "tip_long", "label": TOOLTIP_LONG_LABEL, "enabled": true,
			"target": "Tip/Long",
		},
		{
			"id": "tip_short", "label": "Budget", "enabled": true,
			"target": "Tip/Short",
		},
		{
			"id": "tip_disabled", "label": "Maintenance", "enabled": false,
			"reason": TOOLTIP_LONG_REASON,
		},
	])
	await get_tree().process_frame
	await get_tree().process_frame
	tooltip_ok = _check(index.visible_count() == 3, "tooltip_row_count") and tooltip_ok
	tooltip_ok = _check(
		index.row_text("tip_long") == TOOLTIP_LONG_LABEL
			and index.row_truncated("tip_long")
			and index.row_tooltip("tip_long") == TOOLTIP_LONG_LABEL,
		"tooltip_long_full_text"
	) and tooltip_ok
	tooltip_ok = _check(
		index.row_a11y_description("tip_long") == TOOLTIP_LONG_LABEL,
		"tooltip_long_a11y_description"
	) and tooltip_ok
	tooltip_ok = _check(
		not index.row_truncated("tip_short")
			and index.row_tooltip("tip_short").is_empty(),
		"tooltip_short_not_redundant"
	) and tooltip_ok
	tooltip_ok = _check(
		index.row_truncated("tip_disabled")
			and index.row_tooltip("tip_disabled") == index.row_text("tip_disabled")
			and index.row_text("tip_disabled").contains(TOOLTIP_LONG_REASON),
		"tooltip_disabled_full_text"
	) and tooltip_ok
	tooltip_ok = _check(
		index.focus_section("tip_short") and index.focused_id() == "tip_short",
		"tooltip_focus_short"
	) and tooltip_ok
	tooltip_ok = _check(
		index.move_focus(1) == 2 and index.focused_id() == "tip_disabled",
		"tooltip_focus_step"
	) and tooltip_ok
	tooltip_ok = _check(
		index.move_focus(1) == 0 and index.focused_id() == "tip_long",
		"tooltip_focus_wrap"
	) and tooltip_ok
	_world._update_dashboard()
	await get_tree().process_frame
	tooltip_ok = _check(
		index.section_ids() == EXPECTED_ORDER, "tooltip_restores_order"
	) and tooltip_ok
	tooltip_ok = _check(
		index.focus_section(focus_before_tooltip)
			and index.focused_id() == focus_before_tooltip,
		"tooltip_restores_focus"
	) and tooltip_ok
	for section_id in EXPECTED_ORDER:
		var tip: String = index.row_tooltip(str(section_id))
		tooltip_ok = _check(
			tip.is_empty() or tip == index.row_text(str(section_id)),
			"tooltip_row_consistent_%s" % str(section_id)
		) and tooltip_ok

	# --- readonly: no store/checksum/save mutation across every flow --------
	for _step in 4:
		_world._update_dashboard()
	_world._unhandled_input(_key(KEY_HOME))
	index.focus_first()
	readonly_ok = _check(_checksums(_world.core) == checksums_before, "readonly_checksums") and readonly_ok
	var bytes_after := _read_bytes("dashboard_index.json")
	readonly_ok = _check(bytes_after == save_bytes, "readonly_save_bytes") and readonly_ok
	var raw_save := FileAccess.get_file_as_string(_smoke_dir().path_join("dashboard_index.json"))
	readonly_ok = _check(not raw_save.contains("\"dashboard_index\""), "readonly_no_save_field") and readonly_ok

	# --- i18n: EN/DE labels and pseudo a11y bounds --------------------------
	i18n_ok = _check_en_bounds(index) and i18n_ok
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	for key in I18N_KEYS:
		var en_text := str(en.raw(str(key), "en"))
		var de_text := str(de.raw(str(key), "de"))
		i18n_ok = _check(not en_text.is_empty() and not de_text.is_empty(), "i18n_key_%s" % str(key)) and i18n_ok
		i18n_ok = _check(_pseudo_text(en_text).length() <= A11Y_NAME_LIMIT, "i18n_pseudo_%s" % str(key)) and i18n_ok
	for key in [
		"base.ui.dashboard.index.title",
		"base.ui.dashboard.index.hint",
		"base.ui.dashboard.index.disabled",
		"base.ui.dashboard.index.jumped",
		"base.ui.controls.row.dashboard_index",
		"base.ui.menu.settings.actions.dashboard_index",
	]:
		i18n_ok = _check(
			str(en.raw(str(key), "en")) != str(de.raw(str(key), "de")),
			"i18n_differs_%s" % str(key)
		) and i18n_ok

	_world.i18n.set_locale("de")
	_world._update_dashboard()
	i18n_ok = _check(index.title_text() == "Bereiche", "i18n_de_title") and i18n_ok
	i18n_ok = _check(index.hint_text().contains("Home"), "i18n_de_hint") and i18n_ok
	i18n_ok = _check(
		index.row_text("demand") == "Nachfrage & Kapazität",
		"i18n_de_row_label"
	) and i18n_ok
	i18n_ok = _check(index.section_ids() == EXPECTED_ORDER, "i18n_de_order") and i18n_ok
	for section_id in EXPECTED_ORDER:
		i18n_ok = _check(
			not index.row_text(str(section_id)).contains("!base.ui.")
				and not index.row_a11y_name(str(section_id)).contains("!base.ui."),
			"i18n_de_no_missing_%s" % str(section_id)
		) and i18n_ok
	_world.i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	for key in en.keys("en"):
		var key_text := str(key)
		for prefix in PSEUDO_PREFIXES:
			if key_text.begins_with(str(prefix)):
				var raw := str(en.raw(key_text, "en"))
				if not raw.is_empty():
					pseudo_table[key_text] = _pseudo_text(raw)
				break
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	_world._update_dashboard()
	i18n_ok = _check(
		index.title_text().contains("«")
			and index.visible_count() == EXPECTED_ORDER.size(),
		"pseudo_applied"
	) and i18n_ok
	i18n_ok = _check_pseudo_bounds(index) and i18n_ok
	index.focus_first()
	_world._unhandled_input(_key(KEY_ENTER))
	i18n_ok = _check(
		_world.demand_panel.has_row_focus()
			and index.live_text().length() <= A11Y_NAME_LIMIT
			and index.live_level() == 1,
		"pseudo_live_bound"
	) and i18n_ok
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_world._update_dashboard()

	_report(
		"", open_ok, jump_ok, wrap_ok, missing_ok, pad_ok, tooltip_ok,
		readonly_ok, i18n_ok
	)


func _check_en_bounds(index) -> bool:
	var ok := true
	var snapshot: Dictionary = index.accessibility_snapshot()
	var title: Dictionary = snapshot.get("title", {})
	var hint: Dictionary = snapshot.get("hint", {})
	var live: Dictionary = snapshot.get("live", {})
	ok = _check(
		index.title_text() == "Sections"
			and index.hint_text().contains("Enter/A/Space")
			and str(title.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(title.get("description", "")).length() <= A11Y_DESC_LIMIT,
		"en_bounds_title"
	) and ok
	ok = _check(
		str(hint.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(hint.get("description", "")).length() <= A11Y_DESC_LIMIT
			and int(live.get("level", 0)) == 1,
		"en_bounds_hint"
	) and ok
	ok = _check(
		index.live_region().accessibility_live == 1,
		"live_region_polite"
	) and ok
	return ok


func _check_pseudo_bounds(index) -> bool:
	var ok := true
	var snapshot: Dictionary = index.accessibility_snapshot()
	var live: Dictionary = snapshot.get("live", {})
	for part in ["title", "hint", "live"]:
		var entry: Dictionary = snapshot.get(part, {})
		ok = _check(
			not str(entry.get("name", "")).is_empty()
				and str(entry.get("name", "")).length() <= A11Y_NAME_LIMIT
				and str(entry.get("description", "")).length() <= A11Y_DESC_LIMIT
				and not str(entry.get("name", "")).contains("!base.ui."),
			"pseudo_%s_bound" % part
		) and ok
	var rows: Dictionary = snapshot.get("rows", {})
	ok = _check(rows.size() == EXPECTED_ORDER.size(), "pseudo_rows_count") and ok
	for key in rows.keys():
		var entry: Dictionary = rows[key]
		ok = _check(
			not str(entry.get("name", "")).is_empty()
				and str(entry.get("name", "")).length() <= A11Y_NAME_LIMIT
				and str(entry.get("description", "")).length() <= A11Y_DESC_LIMIT
				and not str(entry.get("name", "")).contains("!base.ui."),
			"pseudo_row_%s_bound" % str(key)
		) and ok
	ok = _check(
		int(live.get("level", 0)) == 1
			and not str(live.get("text", "")).is_empty()
			and str(live.get("text", "")).length() <= A11Y_NAME_LIMIT,
		"pseudo_live_bound_snapshot"
	) and ok
	return ok


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_sites().get("checksum", "")),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.road_checksum()),
		str(core.settlement_checksum()),
		str(core.terrain_delta_checksum()),
	]


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _key(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	return event


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("dashboard_index_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _write_save(name: String) -> PackedByteArray:
	var path := _smoke_dir().path_join(name)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var saved: Dictionary = _world.core.world_save(path)
	if not bool(saved.get("ok", false)):
		return PackedByteArray()
	return _read_bytes(name)


func _read_bytes(name: String) -> PackedByteArray:
	var path := _smoke_dir().path_join(name)
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _ensure_blueprint() -> String:
	var path := _smoke_dir().path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not _world.core.create_editor_volume(0, 0, 0):
		return ""
	if not _world.core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = _world.core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME
	)
	return path if bool(saved.get("ok", false)) else ""


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var spot := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var result: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, spot.x, spot.y, 0
				)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(x, z)


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var out := ""
	for position in text.length():
		var character := text.substr(position, 1)
		out += str(accents.get(character, character))
	return out


func _report(
	reason: String,
	open_ok := true,
	jump_ok := true,
	wrap_ok := true,
	missing_ok := true,
	pad_ok := true,
	tooltip_ok := true,
	readonly_ok := true,
	i18n_ok := true
) -> void:
	var flags_ok := open_ok and jump_ok and wrap_ok and missing_ok \
		and pad_ok and tooltip_ok and readonly_ok and i18n_ok
	if reason == "" and _failures.is_empty() and flags_ok:
		print(
			"DASHBOARD_INDEX status=ok checks=%d open=1 jump=1 wrap=1 missing=1 pad=1 tooltip=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	if detail == "":
		detail = "flag"
	print("DASHBOARD_INDEX status=failed checks=%d reason=%s" % [_checks, detail])
	get_tree().quit(1)
