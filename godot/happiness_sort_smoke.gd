extends Control

## Headless contract for the F1 Happiness breakdown Sort control
## (docs/57 §5.14, docs/102).
##
## Covers Default model order/bytes, Contribution (absolute descending, top
## driver leads), Weight (descending), Name (localized, numeric-aware), Status
## (attention-first), stable factor-id tie-breakers, unchanged top-driver
## summary and reconciliation, sorted display/a11y/expansion/Copy/Export
## agreement, EN/DE/pseudo bounded a11y, focus/pad/keyboard/world routing,
## photo-mode refusal, open reset, Reduced motion, and readonly no-write.
##
## Prints exactly:
##   HAPPINESS_SORT status=ok checks=<n> default=1 contribution=1 weight=1 name=1 status=1 tie=1 summary=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const HappinessBreakdownPanel = preload("res://happiness_breakdown_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const FACTOR_IDS := [
	"budget", "clinic", "commute", "condition", "employment", "fire", "food",
	"health", "housing", "land_value", "police", "power_service", "rest",
	"safety", "school", "taxes", "water", "water_service",
]
const EXACT_IDS := ["food", "water", "rest", "employment", "commute"]
const CONTRIBUTION_ORDER := [
	"employment", "food", "commute", "rest", "water",
	"budget", "condition", "fire", "health", "housing", "land_value",
	"police", "power_service", "safety", "school", "taxes",
	"clinic", "water_service",
]
const WEIGHT_ORDER := [
	"employment", "food", "rest", "water", "commute",
	"budget", "clinic", "condition", "fire", "health", "housing",
	"land_value", "police", "power_service", "safety", "school", "taxes",
	"water_service",
]
const NAME_ORDER := [
	"budget", "condition", "clinic", "commute", "safety", "employment",
	"fire", "food", "housing", "land_value", "police", "power_service",
	"taxes", "rest", "school", "health", "water", "water_service",
]
const STATUS_ORDER := [
	"water", "rest",
	"commute", "condition", "police", "taxes",
	"budget", "employment", "fire", "food", "health", "housing",
	"land_value", "power_service", "safety", "school",
	"clinic", "water_service",
]
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world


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
	var default_ok := true
	var contribution_ok := true
	var weight_ok := true
	var name_ok := true
	var status_ok := true
	var tie_ok := true
	var summary_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	MenuSettings.apply_reduced_motion(true)
	var i18n = WorldI18n.new("en")
	var host := Control.new()
	host.name = "HappinessSortHost"
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	var panel = HappinessBreakdownPanel.new()
	panel.name = "HappinessSortPanel"
	panel.size = Vector2(520.0, 900.0)
	host.add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	var payload := _fixture()
	panel.refresh(payload)
	var baseline_export: String = panel.export_text()
	var baseline_rows_json := JSON.stringify(panel.export_rows())
	var baseline_top: String = panel.top_driver_text()
	var baseline_overall: String = panel.overall_text()
	var baseline_counts: String = panel.counts_text()

	# --- Default: exact model order and bytes --------------------------------
	default_ok = _check(panel.sort_mode() == "default", "default.mode") and default_ok
	default_ok = _check(panel.displayed_factor_ids() == FACTOR_IDS, "default.order") and default_ok
	default_ok = _check(panel.factor_ids() == FACTOR_IDS, "default.model_ids") and default_ok
	default_ok = _check(panel.sort_text() == "Sort: Default", "default.label") and default_ok
	default_ok = _check(panel.sort_button().focus_mode == Control.FOCUS_ALL, "default.focusable") and default_ok
	default_ok = _check(panel.export_rows().size() == 18, "default.export_rows") and default_ok
	default_ok = _check(panel.export_text() == baseline_export, "default.export_bytes") and default_ok

	# --- Contribution: absolute descending, top driver leads, missing last --
	contribution_ok = _check(panel.select_sort("contribution"), "contribution.select") and contribution_ok
	contribution_ok = _check(panel.sort_mode() == "contribution", "contribution.mode") and contribution_ok
	contribution_ok = _check(panel.displayed_factor_ids() == CONTRIBUTION_ORDER, "contribution.order") and contribution_ok
	contribution_ok = _check(panel.sort_text() == "Sort: Contribution", "contribution.label") and contribution_ok
	contribution_ok = _check(
		panel.last_announcement() == "Sorted by Contribution. 18 factors."
			and panel.last_announcement_kind() == "sort"
			and panel.live_label().accessibility_live == 1
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"contribution.announce"
	) and contribution_ok
	contribution_ok = _check(
		str(panel.displayed_factor_ids()[0]) == str(panel.state().get("top_driver_id", "")),
		"contribution.top_first"
	) and contribution_ok
	contribution_ok = _check(
		int(panel.displayed_factor_ids().find("clinic"))
			> int(panel.displayed_factor_ids().find("taxes")),
		"contribution.unavailable_last"
	) and contribution_ok

	# --- Weight: descending, equal weights by id ----------------------------
	weight_ok = _check(panel.select_sort("weight"), "weight.select") and weight_ok
	weight_ok = _check(panel.displayed_factor_ids() == WEIGHT_ORDER, "weight.order") and weight_ok
	weight_ok = _check(panel.sort_text() == "Sort: Weight", "weight.label") and weight_ok
	weight_ok = _check(
		panel.last_announcement() == "Sorted by Weight. 18 factors.",
		"weight.announce"
	) and weight_ok

	# --- Name: localized ascending, numeric-aware, id tie --------------
	name_ok = _check(panel.select_sort("name"), "name.select") and name_ok
	name_ok = _check(panel.displayed_factor_ids() == NAME_ORDER, "name.en_order") and name_ok
	name_ok = _check(panel.sort_text() == "Sort: Name", "name.label") and name_ok
	i18n.set_override_table({
		"base.ui.happiness.factor.food": "Zone 10",
		"base.ui.happiness.factor.water": "Zone 2",
		"base.ui.happiness.factor.rest": "Zone 2",
	})
	panel.configure(i18n)
	name_ok = _check(panel.sort_mode() == "name", "name.configure_preserves") and name_ok
	var natural: Array = panel.displayed_factor_ids()
	tie_ok = _check(
		int(natural.find("water")) < int(natural.find("food")),
		"tie.natural_numeric"
	) and tie_ok
	tie_ok = _check(
		int(natural.find("rest")) < int(natural.find("water")),
		"tie.name_id"
	) and tie_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	name_ok = _check(panel.displayed_factor_ids() == NAME_ORDER, "name.override_restored") and name_ok

	# --- Status: attention-first ranks, id tie ------------------------------
	status_ok = _check(panel.select_sort("status"), "status.select") and status_ok
	status_ok = _check(panel.displayed_factor_ids() == STATUS_ORDER, "status.order") and status_ok
	status_ok = _check(panel.sort_text() == "Sort: Status", "status.label") and status_ok
	status_ok = _check(
		panel.last_announcement() == "Sorted by Status. 18 factors.",
		"status.announce"
	) and status_ok
	tie_ok = _check(
		int(panel.displayed_factor_ids().find("commute"))
				< int(panel.displayed_factor_ids().find("condition"))
			and int(panel.displayed_factor_ids().find("condition"))
				< int(panel.displayed_factor_ids().find("police")),
		"tie.status_id"
	) and tie_ok
	tie_ok = _check(
		int(panel.displayed_factor_ids().find("clinic"))
			< int(panel.displayed_factor_ids().find("water_service")),
		"tie.status_unavailable_id"
	) and tie_ok

	# --- Summary/top driver and reconciliation never follow the display sort -
	for mode in panel.sort_modes():
		panel.select_sort(str(mode), false)
		summary_ok = _check(
			panel.top_driver_text() == baseline_top
				and panel.overall_text() == baseline_overall
				and panel.counts_text() == baseline_counts,
			"summary.%s_unchanged" % str(mode)
		) and summary_ok
		summary_ok = _check(
			str(panel.state().get("top_driver_id", "")) == "employment"
				and bool(panel.state().get("reconcile", false)),
			"summary.%s_state" % str(mode)
		) and summary_ok
		var exact_sum := 0.0
		for row in panel.export_rows():
			var cells: Array = row
			if EXACT_IDS.has(str(cells[1])) and str(cells[8]) != "—":
				exact_sum += float(str(cells[8]).replace("+", "")) / 100.0
		summary_ok = _check(
			absf(exact_sum - 0.45) <= 0.0001,
			"summary.%s_reconciles" % str(mode)
		) and summary_ok

	# --- Export/Copy agree with the display order ----------------------------
	panel.select_sort("default", false)
	var baseline_by_id := _rows_by_id(panel.export_rows())
	export_ok = _check(panel.export_text() == baseline_export, "export.default_bytes") and export_ok
	for mode in panel.sort_modes():
		panel.select_sort(str(mode), false)
		var ordered: Array = panel.displayed_factor_ids()
		var ids: Array = _ids_of(panel.export_rows())
		export_ok = _check(ids == ordered, "export.%s_order" % str(mode)) and export_ok
		export_ok = _check(
			_json_map(_rows_by_id(panel.export_rows())) == _json_map(baseline_by_id),
			"export.%s_rows_unchanged" % str(mode)
		) and export_ok
	panel.select_sort("name", false)
	var copy_result: Dictionary = panel.copy_happiness()
	export_ok = _check(
		str(copy_result.get("text", "")) == panel.export_text()
			and panel.last_copied_text() == panel.export_text(),
		"export.copy_agrees"
	) and export_ok
	panel.select_sort("default", false)
	export_ok = _check(
		panel.export_text() == baseline_export
			and JSON.stringify(panel.export_rows()) == baseline_rows_json,
		"export.default_restored"
	) and export_ok

	# --- Focus: sort ring, row/expansion survival across reorders ------------
	for row in panel.rows():
		row.release_focus()
	focus_ok = _check(panel.focus_sort(), "focus.sort_grab") and focus_ok
	focus_ok = _check(
		panel.has_sort_focus() and panel.has_control_focus()
			and not panel.has_row_focus() and not panel.has_action_focus(),
		"focus.sort_state"
	) and focus_ok
	focus_ok = _check(
		panel.sort_a11y_name() == "Sort happiness factors: Default"
			and panel.sort_a11y_description().contains("Left, or Right")
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length() <= A11Y_DESCRIPTION_LIMIT,
		"focus.sort_a11y"
	) and focus_ok
	focus_ok = _check(
		not panel.sort_button().focus_neighbor_top.is_empty()
			and not panel.sort_button().focus_neighbor_bottom.is_empty(),
		"focus.sort_neighbors"
	) and focus_ok
	focus_ok = _check(panel.focus_first() and panel.toggle("water"), "focus.expand_water") and focus_ok
	(panel._row_blocks["water"]["button"] as Button).grab_focus()
	focus_ok = _check(panel.has_row_focus(), "focus.water_row") and focus_ok
	panel.select_sort("contribution", false)
	focus_ok = _check(
		panel.has_row_focus()
			and panel.focused_index() == CONTRIBUTION_ORDER.find("water"),
		"focus.contribution_row_preserved"
	) and focus_ok
	panel.select_sort("status", false)
	focus_ok = _check(
		panel.focused_index() == STATUS_ORDER.find("water")
			and panel.is_expanded("water")
			and panel.detail_text("water").contains("Weight"),
		"focus.status_row_and_detail_preserved"
	) and focus_ok
	panel.toggle("water")
	panel.select_sort("default", false)
	focus_ok = _check(
		panel.focused_index() == FACTOR_IDS.find("water"),
		"focus.default_row_restored"
	) and focus_ok

	# Empty/unavailable refuses and resets; reveal resets; Reduced motion.
	panel.select_sort("name", false)
	panel.refresh({})
	focus_ok = _check(
		panel.sort_mode() == "default" and not panel.sort_available()
			and panel.sort_button().disabled and not panel.cycle_sort(1),
		"focus.empty_refuses"
	) and focus_ok
	panel.refresh(payload)
	focus_ok = _check(panel.sort_available() and panel.sort_mode() == "default",
		"focus.reopen_default") and focus_ok
	panel.select_sort("weight", false)
	panel.reveal()
	focus_ok = _check(
		panel.sort_mode() == "default"
			and panel.last_reveal_instant()
			and not UiMotion.is_active(panel),
		"focus.reveal_resets_reduced"
	) and focus_ok
	panel.refresh(payload)

	# --- Pad/keyboard on the standalone panel --------------------------------
	pad_ok = _check(panel.focus_sort(), "pad.sort_focus") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "contribution"
			and panel.has_sort_focus(),
		"pad.right_contribution"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "weight",
		"pad.right_weight"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.sort_mode() == "contribution",
		"pad.left_contribution"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "weight",
		"pad.accept_cycles"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.sort_mode() == "name"
			and panel.handle_key(KEY_LEFT) and panel.sort_mode() == "weight",
		"pad.key_left_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.sort_mode() == "name",
		"pad.key_enter"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.sort_mode() == "status",
		"pad.key_space"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_A) and panel.sort_mode() == "default",
		"pad.key_a"
	) and pad_ok
	var sort_copy_before: int = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == sort_copy_before + 1,
		"pad.ctrl_c_from_sort"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == panel.rows().size() - 1,
		"pad.sort_up_last_row"
	) and pad_ok
	pad_ok = _check(panel.focus_sort() and panel.handle_pad("ui_down")
		and panel.focused_action() == "copy", "pad.sort_down_copy") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_left") and panel.has_sort_focus(),
		"pad.copy_left_sort") and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok

	# --- EN/DE and pseudo bounds --------------------------------------------
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload)
	panel.select_sort("default", false)
	i18n_ok = _check(
		panel.sort_text() == "Sort: Default"
			and panel.sort_a11y_name() == "Sort happiness factors: Default",
		"i18n.en_sort"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload)
	i18n_ok = _check(
		panel.sort_text() == "Sortierung: Standard"
			and panel.sort_a11y_name() == "Zufriedenheitsfaktoren sortieren: Standard"
			and not panel.sort_text().contains("!base.ui."),
		"i18n.de_sort"
	) and i18n_ok
	panel.select_sort("name", false)
	i18n_ok = _check(panel.sort_text() == "Sortierung: Name", "i18n.de_name") and i18n_ok
	panel.cycle_sort(1)
	i18n_ok = _check(
		panel.sort_mode() == "status"
			and panel.last_announcement() == "Sortiert nach Status. 18 Faktoren."
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.de_announce"
	) and i18n_ok
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.happiness."):
			pseudo_table[str(key)] = _pseudo_text(str(en_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload)
	panel.select_sort("contribution", true)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		str(pseudo_snapshot.get("sort", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("sort_desc", "")).length() <= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("sort_text", "")).length() <= A11Y_NAME_LIMIT
			and not str(pseudo_snapshot.get("sort", "")).contains("!base.ui."),
		"i18n.pseudo_sort_bounds"
	) and i18n_ok
	i18n_ok = _check(
		panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_label().text.length() <= A11Y_LIVE_LIMIT,
		"i18n.pseudo_live_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(payload)
	panel.select_sort("default", false)

	# --- Real F1 dashboard: routing, photo refusal, open reset, readonly ----
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	pad_ok = _check(
		bool(_world._add_road(180, 125, 200, 125).get("ok", false)),
		"world.road_fixture"
	) and pad_ok
	_world._refresh_starter_order()
	var home_index: int = _world.starter_ids.find("base:cottage")
	_world._select_starter(home_index, false)
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	pad_ok = _check(_world.preview_valid and _world._place_at_target(), "world.cottage") and pad_ok
	var workshop_index: int = _world.starter_ids.find("base:workshop")
	_world._select_starter(workshop_index, false)
	var placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			placed = true
			break
	pad_ok = _check(placed, "world.workshop") and pad_ok
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	_world._refresh_first_hour_guide()
	_world.core.settlement_found(SEED, "Sort Hamlet", "player", 169, 125, 90)
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()
	await get_tree().process_frame
	var world_panel = _world.happiness_panel
	pad_ok = _check(world_panel != null and world_panel.sort_available(), "world.panel_sort") and pad_ok
	if world_panel != null:
		var real_payload: Dictionary = _world.core.happiness_breakdown(SEED)
		var city_summary: Dictionary = _world.core.city_summary()
		world_panel.refresh(real_payload)
		summary_ok = _check(
			absf(float(real_payload.get("happiness", -1.0))
				- float(city_summary.get("happiness", -2.0))) <= 0.00001,
			"summary.city_summary_happiness"
		) and summary_ok
		var real_top: String = world_panel.top_driver_text()
		for mode in world_panel.sort_modes():
			world_panel.select_sort(str(mode), false)
			summary_ok = _check(
				world_panel.top_driver_text() == real_top
					and world_panel.displayed_factor_ids().size() == 18
					and _ids_of(world_panel.export_rows())
						== world_panel.displayed_factor_ids(),
				"summary.world_%s" % str(mode)
			) and summary_ok
		world_panel.select_sort("default", false)
		var before_checks: Dictionary = _checksums(_world)
		var save_base := ProjectSettings.globalize_path(
			"user://happiness_sort_smoke_save")
		DirAccess.make_dir_recursive_absolute(save_base)
		var save_before_path := save_base.path_join("before.json")
		var saved_before: Dictionary = _world.core.world_save(save_before_path)
		pad_ok = _check(bool(saved_before.get("ok", false)), "world.save_before") and pad_ok
		var before_bytes := FileAccess.get_file_as_string(save_before_path)
		pad_ok = _check(world_panel.focus_sort(), "world.focus_sort") and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_right")
				and world_panel.sort_mode() == "contribution",
			"world.pad_right"
		) and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_accept")
				and world_panel.sort_mode() == "weight",
			"world.pad_accept"
		) and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_down")
				and world_panel.focused_action() == "copy",
			"world.pad_down_copy"
		) and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_left") and world_panel.has_sort_focus(),
			"world.pad_action_left_sort"
		) and pad_ok
		_world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.sort_mode() == "name", "world.key_right") and pad_ok
		_world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(world_panel.sort_mode() == "weight", "world.key_left") and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_up") and world_panel.has_row_focus(),
			"world.pad_up_row"
		) and pad_ok
		# Photo mode hides the panel and refuses sort input without mutation.
		world_panel.select_sort("status", false)
		pad_ok = _check(_world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		pad_ok = _check(
			not world_panel.is_visible_in_tree()
				and not world_panel.sort_available()
				and not world_panel.cycle_sort(1)
				and world_panel.sort_mode() == "status",
			"world.photo_refuses"
		) and pad_ok
		pad_ok = _check(_world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		pad_ok = _check(world_panel.is_visible_in_tree(), "world.photo_restored") and pad_ok
		# Closing and reopening the dashboard resets the session sort.
		pad_ok = _check(world_panel.focus_sort(), "world.focus_sort_cancel") and pad_ok
		_world._dispatch_gamepad("ui_cancel")
		pad_ok = _check(not _world.dashboard_visible, "world.pad_cancel_closes") and pad_ok
		_world._toggle_dashboard()
		await get_tree().process_frame
		pad_ok = _check(
			_world.dashboard_visible and world_panel.sort_mode() == "default",
			"world.reopen_default"
		) and pad_ok
		world_panel.refresh(real_payload)
		var after_checks: Dictionary = _checksums(_world)
		var save_after_path := save_base.path_join("after.json")
		var saved_after: Dictionary = _world.core.world_save(save_after_path)
		readonly_ok = _check(
			before_checks == after_checks
				and bool(saved_after.get("ok", false))
				and before_bytes == FileAccess.get_file_as_string(save_after_path),
			"readonly.world_unchanged"
		) and readonly_ok
		_world._toggle_dashboard()
	_world.queue_free()
	await get_tree().process_frame

	# Panel sorting/copy/export is deterministic and leaves no state behind.
	panel.refresh(payload)
	panel.select_sort("default", false)
	var rows_snapshot := JSON.stringify(panel.export_rows())
	var state_snapshot := JSON.stringify(panel.state())
	for mode in ["contribution", "weight", "name", "status", "default"]:
		panel.select_sort(mode, false)
		panel.copy_happiness()
		panel.export_happiness()
	readonly_ok = _check(
		JSON.stringify(panel.export_rows()) == rows_snapshot
			and JSON.stringify(panel.state()) == state_snapshot,
		"readonly.panel_deterministic"
	) and readonly_ok
	panel.queue_free()
	host.queue_free()
	MenuSettings.apply_reduced_motion(false)

	var flags := {
		"default": default_ok,
		"contribution": contribution_ok,
		"weight": weight_ok,
		"name": name_ok,
		"status": status_ok,
		"tie": tie_ok,
		"summary": summary_ok,
		"export": export_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"HAPPINESS_SORT status=ok checks=%d default=1 contribution=1 weight=1 name=1 status=1 tie=1 summary=1 export=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("HAPPINESS_SORT_FAIL %s" % failure)
		print(
			"HAPPINESS_SORT status=failed checks=%d default=%d contribution=%d weight=%d name=%d status=%d tie=%d summary=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(default_ok), _flag(contribution_ok), _flag(weight_ok),
				_flag(name_ok), _flag(status_ok), _flag(tie_ok),
				_flag(summary_ok), _flag(export_ok), _flag(focus_ok),
				_flag(pad_ok), _flag(i18n_ok), _flag(readonly_ok),
			]
		)
		get_tree().quit(1)


## Synthetic full payload with deliberate ties and one unavailable early id:
## exact contributions sum to 0.45 (the reported happiness); statuses cover
## every rank; clinic/water_service are unavailable.
func _fixture() -> Dictionary:
	return {
		"ok": true,
		"seed": SEED,
		"available": true,
		"empty": false,
		"population": 100,
		"households": 40,
		"happiness": 0.45,
		"contribution_sum": 0.45,
		"reconcile_delta": 0.0,
		"reconcile": true,
		"reconcile_tolerance": 0.0001,
		"factor_count": 18,
		"exact_count": 5,
		"diagnostic_count": 13,
		"top_driver_id": "employment",
		"top_driver": _factor(
			"employment", "work", true, true, "Employment", "share",
			0.9, 0.25, 0.225, "good", "", "", "", "", "", "city.unemployment"
		),
		"factors": [
			_factor("budget", "finance", false, true, "Budget", "currency_per_day",
				120.0, 0.0, 0.0, "good"),
			_factor("clinic", "services", false, false, "Clinic coverage", "share",
				null, 0.0, null, "unavailable", "services_closed",
				"base.ui.happiness.reason.services_closed", "Services unavailable."),
			_factor("commute", "work", true, true, "Commute", "m",
				120.0, 0.15, 0.125, "neutral"),
			_factor("condition", "condition", false, true, "Building condition", "share",
				0.75, 0.0, 0.0, "neutral"),
			_factor("employment", "work", true, true, "Employment", "share",
				0.9, 0.25, 0.225, "good"),
			_factor("fire", "services", false, true, "Fire coverage", "share",
				0.8, 0.0, 0.0, "good"),
			_factor("food", "needs", true, true, "Food", "share",
				0.8, 0.2, 0.16, "good"),
			_factor("health", "health", false, true, "Sick share", "share",
				0.05, 0.0, 0.0, "good"),
			_factor("housing", "housing", false, true, "Housing occupancy", "share",
				0.95, 0.0, 0.0, "good"),
			_factor("land_value", "land", false, true, "Land value", "multiplier",
				1.5, 0.0, 0.0, "good"),
			_factor("police", "services", false, true, "Police coverage", "share",
				0.7, 0.0, 0.0, "neutral"),
			_factor("power_service", "utilities", false, true, "Power coverage", "share",
				0.9, 0.0, 0.0, "good"),
			_factor("rest", "needs", true, true, "Rest", "share",
				0.5, 0.2, -0.10, "warn"),
			_factor("safety", "safety", false, true, "Crime safety", "share",
				0.9, 0.0, 0.0, "good"),
			_factor("school", "services", false, true, "School coverage", "share",
				0.8, 0.0, 0.0, "good"),
			_factor("taxes", "finance", false, true, "Resident tax", "currency_per_day",
				-4.0, 0.0, 0.0, "neutral"),
			_factor("water", "needs", true, true, "Water", "share",
				0.2, 0.2, 0.04, "bad", "", "", "",
				"base.ui.happiness.action.water", "Build water sites",
				"city.water_shortage"),
			_factor("water_service", "utilities", false, false, "Water coverage", "share",
				null, 0.0, null, "unavailable", "utilities_closed",
				"base.ui.happiness.reason.utilities_closed",
				"Utilities unavailable."),
		],
	}


func _factor(
	id: String, group: String, exact: bool, available: bool, label: String,
	unit: String, value, weight, contribution, status: String,
	reason: String = "", reason_key: String = "", reason_label: String = "",
	remediation_key: String = "", remediation: String = "",
	advisor_code: String = ""
) -> Dictionary:
	var row := {
		"id": id,
		"group": group,
		"exact": exact,
		"available": available,
		"label_key": "base.ui.happiness.factor.%s" % id,
		"label": label,
		"unit": unit,
		"weight": weight,
		"status": status,
		"advisor_code": advisor_code,
	}
	if value != null:
		row["value"] = value
	if contribution != null:
		row["contribution"] = contribution
	if not reason.is_empty():
		row["reason"] = reason
	if not reason_key.is_empty():
		row["reason_key"] = reason_key
	if not reason_label.is_empty():
		row["reason_label"] = reason_label
	if not remediation_key.is_empty():
		row["remediation_key"] = remediation_key
	if not remediation.is_empty():
		row["remediation"] = remediation
	return row


func _ids_of(rows: Array) -> Array:
	var ids: Array = []
	for row in rows:
		ids.append(str((row as Array)[1]))
	return ids


func _rows_by_id(rows: Array) -> Dictionary:
	var by_id: Dictionary = {}
	for row in rows:
		var cells: Array = row
		by_id[str(cells[1])] = cells
	return by_id


func _json_map(by_id: Dictionary) -> String:
	var keys: Array = by_id.keys()
	keys.sort()
	var parts: PackedStringArray = PackedStringArray()
	for key in keys:
		parts.append("%s=%s" % [str(key), JSON.stringify(by_id[key])])
	return "|".join(parts)


func _checksums(world) -> Dictionary:
	var population: Dictionary = world.core.population_state()
	var economy: Dictionary = world.core.economy_state()
	var construction: Dictionary = world.core.construction_sites()
	var health: Dictionary = world.core.health_state()
	var crime: Dictionary = world.core.crime_state()
	var land: Dictionary = world.core.land_value_state()
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"health": str(health.get("checksum", "")),
		"crime": str(crime.get("checksum", "")),
		"land": str(land.get("checksum", "")),
	}


func _key(code: Key, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _pseudo_text(text: String) -> String:
	var body := ""
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(PSEUDO_ACCENTS.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _flag(value: bool) -> int:
	return 1 if value else 0
