extends Node

## Headless contract for the read-only F1 Age roadmap section
## (docs/101, docs/100 B-120).
##
## Covers the real bridge payload, the five ordered age rows, empty/unavailable
## states, EN/DE copy and pseudo a11y bounds, keyboard/D-pad navigation, photo
## hiding, the dashboard focus chain, and read-only checksums/save bytes:
##   rows     - all five ages in order with thresholds, states, materials,
##              and starter blueprints grouped from starter_library(SEED)
##   current  - the current age row and summary population/progress
##   next     - the next age row, threshold, and remaining residents
##   locked   - future ages are locked (and passed ages show reached)
##   empty    - missing/closed/invalid payloads and a missing catalog show
##              honest `—` plus a localized reason
##   readonly - checksums and save bytes are unchanged by refresh/open/photo
##   pad      - five focusable rows, shared focus ring, pad navigation/accept,
##              polite live region, Reduced-motion instant reveal, Esc/B close
##   i18n     - EN/DE labels differ, pseudo templates/a11y names stay <=120
##
## Prints exactly:
##   AGE_ROADMAP status=ok checks=<n> rows=5 current=1 next=1 locked=1 empty=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const AgeRoadmapPanel = preload("res://age_roadmap_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const AGE_KEYS := ["wood", "masonry", "industrial", "modern", "information"]
const I18N_KEYS := [
	"base.ui.age_roadmap.title",
	"base.ui.age_roadmap.a11y.title",
	"base.ui.age_roadmap.a11y.description",
	"base.ui.age_roadmap.a11y.live",
	"base.ui.age_roadmap.summary",
	"base.ui.age_roadmap.summary_final",
	"base.ui.age_roadmap.row",
	"base.ui.age_roadmap.row_unavailable",
	"base.ui.age_roadmap.materials",
	"base.ui.age_roadmap.blueprints",
	"base.ui.age_roadmap.blueprints_missing",
	"base.ui.age_roadmap.blueprints_none",
	"base.ui.age_roadmap.state.reached",
	"base.ui.age_roadmap.state.current",
	"base.ui.age_roadmap.state.next",
	"base.ui.age_roadmap.state.locked",
	"base.ui.age_roadmap.unavailable",
	"base.ui.age_roadmap.unavailable_reason",
	"base.ui.age_roadmap.catalog_unavailable",
	"base.ui.age_roadmap.reason.closed",
	"base.ui.age_roadmap.reason.invalid",
	"base.ui.age_roadmap.reason.unavailable",
	"base.ui.age_roadmap.reason.catalog_unavailable",
	"base.ui.age_roadmap.a11y.summary",
	"base.ui.age_roadmap.a11y.summary_final",
	"base.ui.age_roadmap.a11y.row",
	"base.ui.age_roadmap.a11y.row_unavailable",
	"base.ui.age_roadmap.age.wood",
	"base.ui.age_roadmap.age.masonry",
	"base.ui.age_roadmap.age.industrial",
	"base.ui.age_roadmap.age.modern",
	"base.ui.age_roadmap.age.information",
	"base.ui.age_roadmap.material.timber",
	"base.ui.age_roadmap.material.thatch",
	"base.ui.age_roadmap.material.stone",
	"base.ui.age_roadmap.material.clay",
	"base.ui.age_roadmap.material.lime",
	"base.ui.age_roadmap.material.glass",
	"base.ui.age_roadmap.material.brick",
	"base.ui.age_roadmap.material.mortar",
	"base.ui.age_roadmap.material.steel",
	"base.ui.age_roadmap.material.concrete",
	"base.ui.age_roadmap.material.coal",
	"base.ui.age_roadmap.material.iron",
	"base.ui.age_roadmap.material.reinforced_concrete",
	"base.ui.age_roadmap.material.aluminum",
	"base.ui.age_roadmap.material.composites",
	"base.ui.age_roadmap.material.electronics",
	"base.ui.age_roadmap.material.solar",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var rows_ok := true
	var current_ok := true
	var next_ok := true
	var locked_ok := true
	var empty_ok := true
	var readonly_ok := true
	var pad_ok := true
	var i18n_ok := true

	var core = TownsmithCore.new()
	var i18n = WorldI18n.new("en")
	var panel = AgeRoadmapPanel.new()
	panel.name = "AgeRoadmapSmoke"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	# 1. Real bridge fixture at population 0 (Wood): payload, five ordered rows,
	# thresholds, states, materials, and blueprints grouped from the catalog.
	var progression: Dictionary = core.progression_state(SEED)
	var catalog: Dictionary = core.starter_library(SEED)
	rows_ok = _check(bool(progression.get("ok", false)), "bridge.progression_ok") and rows_ok
	rows_ok = _check(bool(catalog.get("ok", false)), "bridge.catalog_ok") and rows_ok
	var payload_ages: Array = progression.get("ages", [])
	rows_ok = _check(payload_ages.size() == 5, "bridge.ages_count") and rows_ok
	var payload_states: Array = []
	var payload_thresholds: Array = []
	var payload_names: Array = []
	for raw in payload_ages:
		if raw is Dictionary:
			payload_names.append(str(raw.get("age", "")))
			payload_states.append(str(raw.get("state", "")))
			payload_thresholds.append(int(raw.get("threshold", -1)))
	rows_ok = _check(
		payload_names == AGE_KEYS
			and payload_states == ["current", "next", "locked", "locked", "locked"]
			and payload_thresholds == [0, 250, 20000, 150000, 750000],
		"bridge.ages_order_states_thresholds"
	) and rows_ok

	var state: Dictionary = panel.refresh(progression, catalog)
	rows_ok = _check(panel.row_count() == 5, "panel.rows_five") and rows_ok
	rows_ok = _check(panel.title_text() == "Age roadmap", "panel.title") and rows_ok
	rows_ok = _check(
		bool(state.get("available", false))
			and int(state.get("population", -1)) == 0
			and str(state.get("current_age", "")) == "wood"
			and str(state.get("next_age", "")) == "masonry"
			and int(state.get("next_threshold", -1)) == 250
			and int(state.get("remaining", -1)) == 250
			and bool(state.get("catalog_available", false)),
		"panel.state_snapshot"
	) and rows_ok
	rows_ok = _check(
		panel.summary_text().contains("Current: Wood")
			and panel.summary_text().contains("0 residents")
			and panel.summary_text().contains("0%")
			and panel.summary_text().contains("Masonry")
			and panel.summary_text().contains("250")
			and panel.summary_text().contains("250 remaining"),
		"panel.summary_wood"
	) and rows_ok
	rows_ok = _check(
		panel.row_text("wood").contains("Wood")
			and panel.row_text("wood").contains("0")
			and panel.row_detail_text("wood").contains("Materials: timber")
			and panel.row_detail_text("wood").contains("thatch")
			and panel.row_detail_text("wood").contains("Blueprints:")
			and panel.row_detail_text("wood").contains("Cottage")
			and panel.row_detail_text("wood").contains("Tent")
			and panel.row_detail_text("wood").contains("Sawmill"),
		"panel.wood_detail"
	) and rows_ok
	rows_ok = _check(
		panel.row_text("masonry").contains("Masonry")
			and panel.row_text("masonry").contains("250")
			and panel.row_detail_text("masonry").contains("brick")
			and panel.row_detail_text("masonry").contains("mortar")
			and panel.row_detail_text("masonry").contains("Stone House")
			and panel.row_detail_text("masonry").contains("Town Hall")
			and panel.row_detail_text("masonry").contains("School"),
		"panel.masonry_detail"
	) and rows_ok
	rows_ok = _check(
		panel.row_detail_text("industrial").contains("Factory")
			and panel.row_detail_text("industrial").contains("Tenement")
			and panel.row_detail_text("industrial").contains("coal")
			and panel.row_detail_text("modern").contains("Apartment Block")
			and panel.row_detail_text("modern").contains("Hospital")
			and panel.row_detail_text("modern").contains("reinforced concrete")
			and panel.row_detail_text("information").contains("Data Center")
			and panel.row_detail_text("information").contains("University")
			and panel.row_detail_text("information").contains("Tower")
			and panel.row_detail_text("information").contains("electronics"),
		"panel.future_details"
	) and rows_ok

	current_ok = _check(
		panel.row_text("wood").contains("Current")
			and str(state.get("current_age", "")) == "wood"
			and panel.summary_text().contains("Current: Wood"),
		"current.wood"
	) and current_ok
	next_ok = _check(
		panel.row_text("masonry").contains("Next")
			and panel.row_text("masonry").contains("250")
			and panel.summary_text().contains("Masonry")
			and panel.summary_text().contains("250 remaining"),
		"next.masonry"
	) and next_ok
	locked_ok = _check(
		panel.row_text("industrial").contains("Locked")
			and panel.row_text("modern").contains("Locked")
			and panel.row_text("information").contains("Locked")
			and panel.row_text("information").contains("750,000"),
		"locked.future_ages"
	) and locked_ok

	# Synthetic reached/current/next fixture (Masonry at 300 residents) and the
	# final Information age state.
	var reached: Dictionary = progression.duplicate(true)
	reached["population"] = 300
	reached["age"] = "masonry"
	reached["age_index"] = 1
	reached["next_age"] = "industrial"
	reached["next_threshold"] = 20000
	reached["progress"] = 0.0025252525
	reached["final_age"] = false
	var reached_ages: Array = reached["ages"]
	var reached_states := ["reached", "current", "next", "locked", "locked"]
	for index in reached_ages.size():
		reached_ages[index]["state"] = reached_states[index]
	panel.refresh(reached, catalog)
	locked_ok = _check(
		panel.row_text("wood").contains("Reached")
			and panel.row_text("masonry").contains("Current")
			and panel.row_text("industrial").contains("Next")
			and panel.row_text("modern").contains("Locked")
			and panel.summary_text().contains("300 residents")
			and panel.summary_text().contains("19,700 remaining"),
		"locked.reached_and_remaining"
	) and locked_ok
	var final_age: Dictionary = progression.duplicate(true)
	final_age["population"] = 1000000
	final_age["age"] = "information"
	final_age["age_index"] = 4
	final_age["next_age"] = ""
	final_age["next_threshold"] = 0
	final_age["progress"] = 1.0
	final_age["final_age"] = true
	var final_ages: Array = final_age["ages"]
	var final_states := ["reached", "reached", "reached", "reached", "current"]
	for index in final_ages.size():
		final_ages[index]["state"] = final_states[index]
	panel.refresh(final_age, catalog)
	locked_ok = _check(
		panel.row_text("wood").contains("Reached")
			and panel.row_text("information").contains("Current")
			and panel.summary_text().contains("final age")
			and panel.summary_text().contains("1,000,000 residents")
			and not panel.summary_text().contains("remaining"),
		"locked.final_age"
	) and locked_ok

	# 2. Empty/unavailable/invalid payloads and missing catalog render `—` with
	# localized reasons, never fabricated zeroes.
	panel.refresh({}, {})
	empty_ok = _check(
		not panel.is_available()
			and panel.reason_text().contains("unavailable")
			and panel.summary_text().contains("unavailable")
			and panel.row_count() == 5,
		"empty.missing_reason"
	) and empty_ok
	var all_dash := true
	for age in AGE_KEYS:
		if not panel.row_text(age).contains("—") or panel.row_detail_text(age) != "—":
			all_dash = false
	empty_ok = _check(all_dash, "empty.all_rows_dash") and empty_ok
	panel.refresh({"ok": false, "reason": "closed"}, {})
	empty_ok = _check(
		not panel.is_available()
			and panel.reason_text().contains("closed")
			and panel.row_text("wood").contains("—"),
		"empty.closed_reason"
	) and empty_ok
	var invalid: Dictionary = progression.duplicate(true)
	invalid["ages"] = []
	panel.refresh(invalid, catalog)
	empty_ok = _check(
		not panel.is_available()
			and panel.reason_text().contains("invalid")
			and panel.row_text("wood").contains("—"),
		"empty.invalid_reason"
	) and empty_ok
	panel.refresh(progression, {})
	empty_ok = _check(
		panel.is_available()
			and panel.reason_text().contains("Starter catalog")
			and panel.reason_text().contains("unavailable")
			and panel.row_text("wood").contains("Current")
			and panel.row_detail_text("wood").contains("—")
			and panel.row_detail_text("wood").contains("unavailable")
			and panel.row_detail_text("wood").contains("Materials: timber"),
		"empty.missing_catalog"
	) and empty_ok
	panel.refresh(progression, catalog)
	empty_ok = _check(
		panel.is_available() and panel.reason_text().is_empty(),
		"empty.catalog_recovered"
	) and empty_ok

	# 3. Node reuse and pad focus ring / polite live announcement / Reduced
	# motion instant reveal.
	panel.refresh(progression, catalog)
	var children_before := panel.get_child_count()
	for _index in 10:
		panel.refresh(progression, catalog)
	rows_ok = _check(
		panel.get_child_count() == children_before, "refresh.no_new_nodes"
	) and rows_ok
	pad_ok = _check(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _check(
		panel.focus_first() and panel.focused_index() == 0, "pad.focus_first"
	) and pad_ok
	var down_ok := true
	for index in range(1, panel.row_count()):
		down_ok = (
			panel.handle_pad("ui_down")
			and panel.focused_index() == index
			and down_ok
		)
	pad_ok = _check(down_ok and panel.row_count() == 5, "pad.down_all_rows") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.down_wrap"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_index() == 4,
		"pad.up_wrap"
	) and pad_ok
	pad_ok = _check(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _check(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	pad_ok = _check(
		(panel.rows()[0] as Button).focus_mode == Control.FOCUS_ALL,
		"pad.focus_mode"
	) and pad_ok
	pad_ok = _check(panel.focus_first(), "pad.focus_accept_setup") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and not panel.live_text().is_empty()
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"pad.accept_announces"
	) and pad_ok
	MenuSettings.apply_reduced_motion(true)
	panel.reveal()
	pad_ok = _check(panel.last_reveal_instant(), "pad.reduced_reveal_instant") and pad_ok
	MenuSettings.apply_reduced_motion(false)

	# 4. EN/DE labels and bounded pseudo a11y names/descriptions.
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	i18n_ok = _check(
		panel.title_text() == "Zeitalter-Fahrplan", "i18n.de_title"
	) and i18n_ok
	i18n_ok = _check(
		panel.summary_text().contains("Aktuell: Holz")
			and panel.summary_text().contains("Einwohner")
			and panel.summary_text().contains("Mauerwerk")
			and panel.row_text("wood").contains("Holz")
			and panel.row_text("wood").contains("Aktuell")
			and panel.row_text("masonry").contains("Mauerwerk")
			and panel.row_text("masonry").contains("Nächstes")
			and panel.row_detail_text("wood").contains("Materialien")
			and panel.row_detail_text("wood").contains("Baupläne")
			and panel.row_detail_text("wood").contains("Kate")
			and panel.row_detail_text("wood").contains("Zelt")
			and panel.row_detail_text("masonry").contains("Steinhaus"),
		"i18n.de_rows"
	) and i18n_ok
	var de_clean := true
	for age in AGE_KEYS:
		if panel.row_text(age).contains("!base.ui.") \
				or panel.row_detail_text(age).contains("!base.ui."):
			de_clean = false
	i18n_ok = _check(de_clean, "i18n.de_no_missing_keys") and i18n_ok

	i18n.set_locale("en")
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var pseudo_table := {}
	var keys_ok := true
	for key in I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		keys_ok = _check(
			not raw_en.is_empty()
				and not raw_de.is_empty()
				and not raw_en.begins_with("!")
				and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and keys_ok
		pseudo_table[key] = _pseudo_text(raw_en)
	i18n_ok = keys_ok and i18n_ok
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_ok := true
	pseudo_ok = _bounded_entry(
		snapshot.get("title", {}), "title", pseudo_ok
	)
	pseudo_ok = _bounded_entry(
		snapshot.get("summary", {}), "summary", pseudo_ok
	)
	pseudo_ok = _bounded_entry(
		snapshot.get("reason", {}), "reason", pseudo_ok, true
	)
	var rows_snapshot: Dictionary = snapshot.get("rows", {})
	for age in AGE_KEYS:
		pseudo_ok = _bounded_entry(
			rows_snapshot.get(age, {}), "row_%s" % age, pseudo_ok
		)
	var live_entry: Dictionary = snapshot.get("live", {})
	pseudo_ok = _bounded_entry(live_entry, "live", pseudo_ok, true)
	panel.focus_first()
	panel.handle_pad("ui_accept")
	pseudo_ok = _check(
		not panel.live_text().is_empty()
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"i18n.pseudo_live_bound"
	) and pseudo_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	i18n_ok = _check(pseudo_ok, "i18n.pseudo_a11y_bounds") and i18n_ok
	panel.queue_free()

	# 5. World scene integration: dashboard layout, existing age text, pad
	# chain after Service staffing, photo hiding, Reduced motion, cadence,
	# locale, and readonly checksums/save bytes.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel_node = _world.age_roadmap_panel
	var world_ok := _check(panel_node != null, "world.panel") \
		and _check(
			_world.demand_panel != null
				and _world.season_panel != null
				and _world.service_staffing_panel != null
				and _world.budget_panel != null,
			"world.existing_panels"
		)
	if panel_node == null:
		_report(
			rows_ok, current_ok, next_ok, locked_ok, empty_ok,
			readonly_ok, pad_ok, i18n_ok
		)
		return

	var spot := _find_spot(_world, 169.0, 125.0)
	var fixture_place: Dictionary = _world.core.world_place_blueprint(
		SEED, _world.blueprint_path, spot.x, spot.y, 0
	)
	world_ok = _check(
		bool(fixture_place.get("ok", false)), "world.fixture_place"
	) and world_ok

	var save_root := OS.get_user_data_dir().path_join("age_roadmap_smoke")
	DirAccess.make_dir_recursive_absolute(save_root)
	var save_path := save_root.path_join("save.json")
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)
	var saved_before: Dictionary = _world.core.world_save(save_path)
	world_ok = _check(
		bool(saved_before.get("ok", false)), "readonly.save_before"
	) and world_ok
	var bytes_before: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	var checks_before := _checksums(_world.core)
	world_ok = _check(checks_before != "", "readonly.checksums_nonempty") and world_ok

	world_ok = _check(_world._toggle_dashboard(), "world.dashboard_open") and world_ok
	world_ok = _check(
		_world.dashboard_panel.visible and panel_node.is_visible_in_tree(),
		"world.dashboard_panel_visible"
	) and world_ok
	world_ok = _check(
		_world.demand_panel.focused_index() == 0,
		"world.existing_focus_chain"
	) and world_ok
	world_ok = _check(
		panel_node.row_count() == 5
			and panel_node.row_text("wood").contains("Wood")
			and panel_node.row_text("wood").contains("Current")
			and panel_node.row_text("masonry").contains("Next")
			and panel_node.row_text("masonry").contains("250")
			and panel_node.row_detail_text("wood").contains("Cottage")
			and panel_node.summary_text().contains("Current: Wood")
			and panel_node.summary_text().contains("250 remaining"),
		"world.bridge_payload"
	) and world_ok

	# Existing HUD/dashboard age text is preserved unchanged.
	_world._update_hud()
	world_ok = _check(
		_world.status_label.text.contains("Age:")
			and _world.status_label.text.contains("next masonry at 250")
			and _world.dashboard_text.text.contains("Age")
			and _world.dashboard_text.text.contains("next masonry at 250"),
		"world.existing_age_text"
	) and world_ok

	# The section joins the pad chain after Service staffing (and before the
	# later City events/City queue sections); Up returns there and Down crosses
	# to the next section when this section's last row is focused.
	world_ok = _check(
		_world.service_staffing_panel.focus_last(), "world.pad_to_service_last"
	) and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_down")
			and _world.service_staffing_panel.has_filter_focus(),
		"world.pad_to_service_filter"
	) and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_down")
			and panel_node.has_row_focus()
			and panel_node.focused_index() == 0,
		"world.pad_to_age_roadmap"
	) and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_down") and panel_node.focused_index() == 1,
		"world.pad_age_down"
	) and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_up") and panel_node.focused_index() == 0,
		"world.pad_age_up"
	) and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_up")
			and _world.service_staffing_panel.has_row_focus()
			and not panel_node.has_row_focus(),
		"world.pad_up_to_service"
	) and world_ok
	world_ok = _check(panel_node.focus_first(), "world.panel_focus") and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and not panel_node.live_text().is_empty()
			and panel_node.live_region().accessibility_live == 1
			and panel_node.live_text().length() <= A11Y_NAME_LIMIT,
		"world.pad_accept_live"
	) and world_ok
	panel_node.focus_first()
	for _step in range(4):
		_world._dispatch_gamepad("ui_down")
	world_ok = _check(
		panel_node.focused_index() == 4, "world.pad_all_rows"
	) and world_ok

	# Photo mode hides the section with the dashboard and restores it on exit.
	world_ok = _check(_world._toggle_photo_mode(), "world.photo_enter") and world_ok
	world_ok = _check(
		_world.photo_mode != null and _world.photo_mode.is_active(),
		"world.photo_active"
	) and world_ok
	world_ok = _check(
		not _world.dashboard_panel.is_visible_in_tree()
			and not panel_node.is_visible_in_tree(),
		"world.photo_hidden"
	) and world_ok
	world_ok = _check(_world._toggle_photo_mode(), "world.photo_exit") and world_ok
	world_ok = _check(
		_world.dashboard_panel.visible and panel_node.is_visible_in_tree(),
		"world.photo_restored"
	) and world_ok

	# Reduced motion: dashboard reopen reveals instantly.
	MenuSettings.apply_reduced_motion(true)
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._toggle_dashboard()
	world_ok = _check(
		_world.dashboard_visible and panel_node.last_reveal_instant(),
		"world.reduced_reveal_instant"
	) and world_ok
	MenuSettings.apply_reduced_motion(false)

	# Locale change and 0.5 s dashboard cadence refresh.
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	world_ok = _check(
		panel_node.title_text() == "Zeitalter-Fahrplan"
			and panel_node.row_text("wood").contains("Holz")
			and panel_node.row_text("wood").contains("Aktuell")
			and panel_node.row_detail_text("wood").contains("Kate")
			and not panel_node.row_text("wood").contains("!base.ui."),
		"world.de_locale"
	) and world_ok
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	world_ok = _check(
		absf(float(_world.DASHBOARD_REFRESH_SECONDS) - 0.5) < 0.001,
		"world.cadence_0_5"
	) and world_ok
	for _refresh in range(3):
		_world._update_dashboard()
	world_ok = _check(
		panel_node.row_count() == 5
			and panel_node.row_text("wood").contains("Current")
			and panel_node.row_text("masonry").contains("Next"),
		"world.refresh_cadence"
	) and world_ok

	# Esc/B closes the dashboard through the existing chain.
	world_ok = _check(panel_node.focus_first(), "world.close_focus") and world_ok
	_world._dispatch_gamepad("ui_cancel")
	world_ok = _check(
		not _world.dashboard_visible, "world.pad_closes_dashboard"
	) and world_ok

	# Readonly: repeated rebuilds, pad accept, photo mode, and locale changes
	# keep every store checksum and save byte identical.
	var checks_after := _checksums(_world.core)
	var saved_after: Dictionary = _world.core.world_save(save_path)
	world_ok = _check(
		bool(saved_after.get("ok", false)), "readonly.save_after"
	) and world_ok
	var bytes_after: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	readonly_ok = _check(
		checks_before == checks_after, "readonly.checksums"
	) and readonly_ok
	readonly_ok = _check(
		bytes_before == bytes_after, "readonly.save_bytes"
	) and readonly_ok
	readonly_ok = _check(
		not bytes_before.get_string_from_utf8().contains("\"age_roadmap\""),
		"readonly.no_save_field"
	) and readonly_ok
	empty_ok = _check(world_ok, "world.integration") and empty_ok
	rows_ok = _check(
		panel_node.row_count() == 5, "rows.five_world"
	) and rows_ok

	_report(
		rows_ok, current_ok, next_ok, locked_ok, empty_ok,
		readonly_ok, pad_ok, i18n_ok
	)


func _find_spot(world, x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = world.core.world_validate_placement(
					SEED, world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _bounded_entry(
	entry: Dictionary,
	label: String,
	current_ok: bool,
	allow_empty_name := false
) -> bool:
	var name := str(entry.get("name", ""))
	var description := str(entry.get("description", ""))
	var ok := current_ok
	if not allow_empty_name:
		ok = _check(
			not name.is_empty() and not name.contains("!base.ui."),
			"pseudo.%s_name" % label
		) and ok
	ok = _check(
		name.length() <= A11Y_NAME_LIMIT,
		"pseudo.%s_name_bound" % label
	) and ok
	ok = _check(
		description.length() <= A11Y_DESCRIPTION_LIMIT,
		"pseudo.%s_desc_bound" % label
	) and ok
	return ok


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.road_checksum()),
		str(core.settlement_checksum()),
		str(core.terrain_delta_checksum()),
		str(core.services_checksum()),
		str(core.utilities_checksum()),
		str(core.industry_checksum()),
		str(core.lot_checksum()),
	]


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
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _report(
	rows_ok: bool,
	current_ok: bool,
	next_ok: bool,
	locked_ok: bool,
	empty_ok: bool,
	readonly_ok: bool,
	pad_ok: bool,
	i18n_ok: bool
) -> void:
	var flags := [
		rows_ok, current_ok, next_ok, locked_ok, empty_ok,
		readonly_ok, pad_ok, i18n_ok,
	]
	if _failures.is_empty() and flags.all(func(value): return value):
		print(
			(
				"AGE_ROADMAP status=ok checks=%d rows=5 current=1 next=1 "
				+ "locked=1 empty=1 readonly=1 pad=1 i18n=1"
			) % _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("AGE_ROADMAP_FAIL %s" % failure)
	print(
		(
			"AGE_ROADMAP status=failed checks=%d rows=%d current=%d next=%d "
			+ "locked=%d empty=%d readonly=%d pad=%d i18n=%d"
		) % [
			_checks,
			5 if rows_ok else 0,
			1 if current_ok else 0,
			1 if next_ok else 0,
			1 if locked_ok else 0,
			1 if empty_ok else 0,
			1 if readonly_ok else 0,
			1 if pad_ok else 0,
			1 if i18n_ok else 0,
		]
	)
	get_tree().quit(1)
