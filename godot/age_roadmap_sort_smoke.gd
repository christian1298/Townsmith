extends Node

## Headless contract for deterministic sort modes in the F1 Age roadmap
## section (docs/57 §5.14, docs/102).
##
## Drives the real AgeRoadmapPanel, world scene, and bridge:
##   - Default preserves the exact chronological age row order, block order,
##     a11y labels, and Copy/Export bytes;
##   - Name (localized label, case-insensitive natural compare), Status
##     (Current, Next, Locked, Reached), and Threshold (numeric ascending)
##     reorder the five modeled age blocks;
##   - stable age-id tie-breakers keep equal keys deterministic and payload
##     order irrelevant;
##   - display, a11y order, focus traversal, and Copy/Export all consume the
##     same sorted order;
##   - empty/unavailable/closed states reset and refuse without crashing;
##   - Sort focus, pad/keyboard cycling, reveal reset, Reduced-motion instant
##     behavior, photo-mode hiding/refusal;
##   - EN/DE labels differ without raw keys and pseudo-expanded a11y stays
##     bounded (name <=120, description <=240, announcement <=120);
##   - read-only: sorting never mutates bridge stores, checksums, or saves.
##
## Run with `--headless`; prints exactly:
##   AGE_ROADMAP_SORT status=ok checks=<n> name=1 status=1 threshold=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const AgeRoadmapPanel = preload("res://age_roadmap_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const AGE_KEYS := ["wood", "masonry", "industrial", "modern", "information"]
const SORT_I18N_KEYS := [
	"base.ui.age_roadmap.sort.label",
	"base.ui.age_roadmap.sort.default",
	"base.ui.age_roadmap.sort.name",
	"base.ui.age_roadmap.sort.status",
	"base.ui.age_roadmap.sort.threshold",
	"base.ui.age_roadmap.sort.a11y_name",
	"base.ui.age_roadmap.sort.a11y_desc",
	"base.ui.age_roadmap.sort.announce",
	"base.ui.age_roadmap.sort.announce_empty",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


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
	var name_ok := true
	var status_ok := true
	var threshold_ok := true
	var tie_ok := true
	var default_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)

	var core = TownsmithCore.new()
	var i18n = WorldI18n.new("en")
	var panel = AgeRoadmapPanel.new()
	panel.name = "AgeRoadmapSortPanel"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame
	panel.set_export_dir(OS.get_user_data_dir().path_join("age_roadmap_sort_exports"))

	var progression: Dictionary = core.progression_state(SEED)
	var catalog: Dictionary = core.starter_library(SEED)
	panel.refresh(progression, catalog)

	# --- Default: exact legacy order, block order, and bytes ----------------
	var baseline_text: String = panel.export_text()
	var baseline_rows := JSON.stringify(panel.export_rows())
	var baseline_row_text := {}
	for age in AGE_KEYS:
		baseline_row_text[age] = panel.row_text(age)
	default_ok = _check(panel.sort_mode() == "default", "default.mode") and default_ok
	default_ok = _check(not panel.sort_active(), "default.inactive") and default_ok
	default_ok = _check(panel.sort_text() == "Sort: Default", "default.label") and default_ok
	default_ok = _check(panel.age_order() == AGE_KEYS, "default.order") and default_ok
	default_ok = _check(
		_export_age_order(panel) == AGE_KEYS, "default.export_order"
	) and default_ok
	default_ok = _check(
		_block_order(panel) == AGE_KEYS, "default.block_order"
	) and default_ok
	default_ok = _check(
		panel.sort_button() != null
			and panel.sort_button().focus_mode == Control.FOCUS_ALL
			and panel.sort_button().has_theme_stylebox_override("focus"),
		"default.focusable"
	) and default_ok
	default_ok = _check(
		panel.sort_a11y_name() == "Sort age rows: Default"
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length()
				<= A11Y_DESCRIPTION_LIMIT,
		"default.a11y"
	) and default_ok
	default_ok = _check(
		_a11y_bounded(panel.accessibility_snapshot()), "default.a11y_bounds"
	) and default_ok
	default_ok = _check(not panel.select_sort("bogus"), "default.reject_unknown") and default_ok
	default_ok = _check(panel.sort_mode() == "default", "default.unknown_unchanged") and default_ok

	# A reversed payload normalizes back to the same Default bytes/order.
	var reversed_progression: Dictionary = progression.duplicate(true)
	var reversed_ages: Array = reversed_progression["ages"].duplicate(true)
	reversed_ages.reverse()
	reversed_progression["ages"] = reversed_ages
	panel.refresh(reversed_progression, catalog)
	default_ok = _check(panel.age_order() == AGE_KEYS, "default.reversed_order") and default_ok
	default_ok = _check(
		panel.export_text() == baseline_text, "default.reversed_bytes"
	) and default_ok
	panel.refresh(progression, catalog)

	# --- Name: localized label, case-insensitive natural compare -----------
	var name_select := panel.select_sort("name")
	name_ok = _check(name_select, "name.select") and name_ok
	name_ok = _check(panel.sort_mode() == "name", "name.mode") and name_ok
	name_ok = _check(panel.sort_text() == "Sort: Name", "name.label") and name_ok
	name_ok = _check(
		panel.age_order() == ["industrial", "information", "masonry", "modern", "wood"],
		"name.order"
	) and name_ok
	name_ok = _check(
		_block_order(panel) == panel.age_order(), "name.block_order"
	) and name_ok
	panel.focus_sort()
	name_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "status",
		"name.accept_cycles"
	) and name_ok
	panel.select_sort("name", true)
	name_ok = _check(
		panel.last_announcement().contains("Name"), "name.announce_text"
	) and name_ok
	name_ok = _check(
		panel.last_announcement_kind() == "sort"
			and not panel.last_announcement().is_empty()
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"name.announce"
	) and name_ok
	name_ok = _check(
		_a11y_bounded(panel.accessibility_snapshot()), "name.a11y"
	) and name_ok
	name_ok = _check(
		_natural_compare(panel, "Age 2", "Age 10") < 0
			and _natural_compare(panel, "Age 10", "Age 2") > 0
			and _natural_compare(panel, "Age 2", "Age 2") == 0,
		"name.numeric_aware"
	) and name_ok

	# --- Status: current, next, locked, reached ----------------------------
	var reached: Dictionary = progression.duplicate(true)
	reached["population"] = 300
	reached["age"] = "masonry"
	reached["age_index"] = 1
	reached["next_age"] = "industrial"
	reached["next_threshold"] = 20000
	reached["progress"] = 0.0025252525
	var reached_states := ["reached", "current", "next", "locked", "locked"]
	for index in 5:
		reached["ages"][index]["state"] = reached_states[index]
	panel.refresh(reached, catalog)
	status_ok = _check(panel.select_sort("status"), "status.select") and status_ok
	status_ok = _check(panel.sort_text() == "Sort: Status", "status.label") and status_ok
	status_ok = _check(
		panel.age_order() == ["masonry", "industrial", "modern", "information", "wood"],
		"status.order"
	) and status_ok
	status_ok = _check(
		_export_age_order(panel) == panel.age_order(), "status.export_order"
	) and status_ok
	status_ok = _check(
		_block_order(panel) == panel.age_order(), "status.block_order"
	) and status_ok
	# Equal locked states tie-break by age id (modern before information).
	status_ok = _check(
		panel.age_order().find("modern") < panel.age_order().find("information"),
		"status.locked_tie"
	) and status_ok

	# --- Threshold: numeric ascending, missing last ------------------------
	var thresholds: Dictionary = progression.duplicate(true)
	var threshold_values := [100, 2, 10, 1000, 50]
	for index in 5:
		thresholds["ages"][index]["threshold"] = threshold_values[index]
	panel.refresh(thresholds, catalog)
	threshold_ok = _check(
		panel.select_sort("threshold"), "threshold.select"
	) and threshold_ok
	threshold_ok = _check(
		panel.sort_text() == "Sort: Threshold", "threshold.label"
	) and threshold_ok
	threshold_ok = _check(
		panel.age_order()
			== ["masonry", "industrial", "information", "wood", "modern"],
		"threshold.order"
	) and threshold_ok
	threshold_ok = _check(
		_export_age_order(panel) == panel.age_order(), "threshold.export_order"
	) and threshold_ok

	# --- Tie-breakers: equal keys keep the age id order --------------------
	var tied: Dictionary = progression.duplicate(true)
	for index in 5:
		tied["ages"][index]["threshold"] = 250
		tied["ages"][index]["state"] = "locked"
	panel.refresh(tied, catalog)
	panel.select_sort("threshold", false)
	tie_ok = _check(panel.age_order() == AGE_KEYS, "tie.threshold_age_id") and tie_ok
	panel.select_sort("status", false)
	tie_ok = _check(panel.age_order() == AGE_KEYS, "tie.status_age_id") and tie_ok
	panel.select_sort("name", false)
	var first_name_order: Array = panel.age_order()
	panel.refresh(tied, catalog)
	panel.select_sort("name", false)
	tie_ok = _check(panel.age_order() == first_name_order, "tie.repeat_stable") and tie_ok

	# --- Export: sorted order feeds Copy and the TSV file ------------------
	panel.refresh(progression, catalog)
	panel.select_sort("name", false)
	export_ok = _check(
		_export_age_order(panel) == panel.age_order(), "export.sorted_order"
	) and export_ok
	var copy_result: Dictionary = panel.copy_age_roadmap()
	export_ok = _check(
		str(copy_result.get("text", "")) == panel.export_text()
			and panel.last_copied_text() == panel.export_text(),
		"export.copy_sorted"
	) and export_ok
	var export_path: String = panel.export_path()
	var export_result: Dictionary = panel.export_age_roadmap()
	export_ok = _check(
		bool(export_result.get("ok", false))
			and FileAccess.get_file_as_string(export_path)
				== panel.export_text(),
		"export.file_sorted"
	) and export_ok
	# Default restore is byte-identical to the baseline.
	panel.select_sort("default", false)
	default_ok = _check(panel.age_order() == AGE_KEYS, "default.restored_order") and default_ok
	var restored_text := true
	for age in AGE_KEYS:
		restored_text = (
			panel.row_text(age) == str(baseline_row_text[age]) and restored_text
		)
	default_ok = _check(restored_text, "default.restored_rows") and default_ok
	default_ok = _check(
		panel.export_text() == baseline_text, "default.restored_text"
	) and default_ok
	default_ok = _check(
		JSON.stringify(panel.export_rows()) == baseline_rows,
		"default.restored_rows_json"
	) and default_ok

	# --- Empty/unavailable/closed states reset and refuse ------------------
	panel.select_sort("threshold", false)
	panel.refresh({}, {})
	default_ok = _check(panel.sort_mode() == "default", "empty.reset") and default_ok
	default_ok = _check(panel.age_order() == AGE_KEYS, "empty.order") and default_ok
	default_ok = _check(not panel.select_sort("name"), "empty.refuse_select") and default_ok
	default_ok = _check(not panel.cycle_sort(1), "empty.refuse_cycle") and default_ok
	panel.refresh({"ok": false, "reason": "closed"}, {})
	default_ok = _check(not panel.select_sort("name"), "empty.closed_refuse") and default_ok
	panel.refresh(progression, {})
	default_ok = _check(
		panel.is_available() and panel.select_sort("name"),
		"empty.selectable_missing_catalog"
	) and default_ok
	panel.refresh(progression, catalog)
	panel.select_sort("default", false)

	# --- Focus ring, pad, keyboard -----------------------------------------
	focus_ok = _check(panel.focus_sort(), "focus.grab") and focus_ok
	focus_ok = _check(
		panel.has_sort_focus() and panel.has_control_focus()
			and not panel.has_row_focus() and panel.focused_action() == "sort",
		"focus.state"
	) and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.neighbors") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "name",
		"pad.right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.sort_mode() == "default",
		"pad.left"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "name",
		"pad.accept"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.sort_mode() == "status"
			and panel.handle_key(KEY_LEFT) and panel.sort_mode() == "name",
		"pad.key_pair"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.sort_mode() == "status"
			and panel.handle_key(KEY_SPACE) and panel.sort_mode() == "threshold"
			and panel.handle_key(KEY_A) and panel.sort_mode() == "default",
		"pad.key_activate"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_action() == "copy",
		"pad.down_copy"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == 4,
		"pad.up_last_row"
	) and pad_ok
	pad_ok = _check(panel.focus_export(), "pad.focus_export") and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "sort",
		"pad.export_left_ring"
	) and pad_ok
	pad_ok = _check(
		panel.sort_button().focus_neighbor_top != NodePath()
			and panel.sort_button().focus_neighbor_bottom != NodePath()
			and panel.sort_button().focus_neighbor_left != NodePath()
			and panel.sort_button().focus_neighbor_right != NodePath(),
		"pad.sort_neighbors"
	) and pad_ok

	# Reveal is the section's open hook: it resets to Default and stays instant
	# under Reduced motion.
	panel.select_sort("threshold", false)
	panel.reveal()
	focus_ok = _check(panel.sort_mode() == "default", "focus.reveal_reset") and focus_ok
	focus_ok = _check(panel.last_reveal_instant(), "focus.reduced_instant") and focus_ok
	focus_ok = _check(not UiMotion.is_active(panel), "focus.no_tween") and focus_ok

	# --- EN/DE labels and pseudo-expanded bounds ---------------------------
	panel.select_sort("default", false)
	i18n_ok = _check(
		panel.sort_text() == "Sort: Default"
			and panel.sort_a11y_name() == "Sort age rows: Default",
		"i18n.en"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	i18n_ok = _check(panel.sort_text() == "Sortierung: Standard", "i18n.de_default") and i18n_ok
	panel.select_sort("status", true)
	i18n_ok = _check(panel.sort_text() == "Sortierung: Status", "i18n.de_status") and i18n_ok
	i18n_ok = _check(
		panel.last_announcement().contains("Sortiert nach")
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.de_announce"
	) and i18n_ok
	i18n.set_locale("en")
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var pseudo_table := {}
	var keys_ok := true
	for key in SORT_I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		keys_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and keys_ok
		pseudo_table[key] = _pseudo_text(raw_en)
	i18n_ok = keys_ok and i18n_ok
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	panel.select_sort("name", true)
	var pseudo_snap: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		panel.sort_text().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length() <= A11Y_NAME_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and str(pseudo_snap.get("sort", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snap.get("sort_desc", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snap.get("sort_text", "")).length() <= A11Y_NAME_LIMIT
			and not panel.sort_text().contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	panel.queue_free()
	await get_tree().process_frame

	# --- Real world wiring: pad/key, photo hiding, reopen reset, readonly --
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var road_added: Dictionary = world._add_road(180, 125, 200, 125)
	readonly_ok = _check(
		bool(road_added.get("ok", false)), "world.road_fixture"
	) and readonly_ok
	var checksums_before := _checksums(world.core)
	var save_dir := OS.get_user_data_dir().path_join("age_roadmap_sort_smoke_save")
	DirAccess.make_dir_recursive_absolute(save_dir)
	var save_path := save_dir.path_join("save.json")
	var save_before: Dictionary = world.core.world_save(save_path)
	readonly_ok = _check(bool(save_before.get("ok", false)), "world.save_before") and readonly_ok
	var bytes_before := FileAccess.get_file_as_bytes(save_path)
	if not world.dashboard_visible:
		world._toggle_dashboard()
	await get_tree().process_frame
	var world_panel = world.age_roadmap_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		pad_ok = _check(world_panel.sort_mode() == "default", "world.open_default") and pad_ok
		pad_ok = _check(world_panel.focus_sort(), "world.focus_sort") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world_panel.sort_mode() == "name",
			"world.pad_right"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.sort_mode() == "status",
			"world.pad_accept"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.sort_mode() == "threshold", "world.key_right") and pad_ok
		world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(world_panel.sort_mode() == "status", "world.key_left") and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		await get_tree().process_frame
		var photo_mode: String = world_panel.sort_mode()
		pad_ok = _check(
			world.photo_mode != null and world.photo_mode.is_active()
				and not world_panel.sort_button().is_visible_in_tree(),
			"world.photo_hidden"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.sort_mode() == photo_mode, "world.photo_key_refused") and pad_ok
		pad_ok = _check(
			not world._dispatch_gamepad("ui_right")
				and world_panel.sort_mode() == photo_mode,
			"world.photo_pad_refused"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.sort_button().is_visible_in_tree(), "world.photo_restored"
		) and pad_ok
		world_panel.select_sort("threshold", false)
		world._toggle_dashboard()
		world._toggle_dashboard()
		await get_tree().process_frame
		focus_ok = _check(
			world.dashboard_visible and world_panel.sort_mode() == "default",
			"focus.world_reopen_reset"
		) and focus_ok
		var checksums_after := _checksums(world.core)
		var save_after: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(
			checksums_before == checksums_after, "readonly.checksums"
		) and readonly_ok
		readonly_ok = _check(
			bool(save_after.get("ok", false))
				and FileAccess.get_file_as_bytes(save_path) == bytes_before,
			"readonly.save_bytes"
		) and readonly_ok
		readonly_ok = _check(
			not bytes_before.get_string_from_utf8().contains(
				"age_roadmap_sort"),
			"readonly.no_save_field"
		) and readonly_ok
	else:
		pad_ok = _check(false, "world.panel_present") and pad_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	var flags := {
		"name": name_ok, "status": status_ok, "threshold": threshold_ok,
		"tie": tie_ok, "default": default_ok, "export": export_ok,
		"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			(
				"AGE_ROADMAP_SORT status=ok checks=%d name=1 status=1 "
				+ "threshold=1 tie=1 default=1 export=1 focus=1 pad=1 "
				+ "i18n=1 readonly=1"
			) % _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("AGE_ROADMAP_SORT_FAIL %s" % failure)
	print(
		(
			"AGE_ROADMAP_SORT status=failed checks=%d name=%d status=%d "
			+ "threshold=%d tie=%d default=%d export=%d focus=%d pad=%d "
			+ "i18n=%d readonly=%d"
		) % [
			_checks, _flag(name_ok), _flag(status_ok), _flag(threshold_ok),
			_flag(tie_ok), _flag(default_ok), _flag(export_ok),
			_flag(focus_ok), _flag(pad_ok), _flag(i18n_ok),
			_flag(readonly_ok),
		]
	)
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _block_order(panel) -> Array:
	var order: Array = []
	for age in AGE_KEYS:
		var block = panel._block_by_age.get(age, null)
		if block == null:
			return []
		order.append({"age": age, "index": (block as Node).get_index()})
	order.sort_custom(func(a, b): return int(a["index"]) < int(b["index"]))
	var ids: Array = []
	for entry in order:
		ids.append(str(entry["age"]))
	return ids


func _export_age_order(panel) -> Array:
	var order: Array = []
	var section := str(panel._t("base.ui.age_roadmap.export.section.age", "Age"))
	var field := str(panel._t("base.ui.age_roadmap.export.field.age", "Age"))
	for raw in panel.export_rows():
		if not (raw is Array):
			continue
		var row: Array = raw
		if row.size() < 3 or str(row[0]) != section or str(row[2]) != field:
			continue
		var age := str(row[1])
		if not order.has(age):
			order.append(age)
	return order


func _natural_compare(panel, left: String, right: String) -> int:
	return int(panel._natural_compare(left, right))


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["sort", "sort_desc", "sort_text"]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_NAME_LIMIT or value.contains("!base."):
			return false
	var rows: Dictionary = snapshot.get("rows", {})
	for key in rows.keys():
		var entry: Dictionary = rows[key]
		if str(entry.get("name", "")).length() > A11Y_NAME_LIMIT:
			return false
		if str(entry.get("description", "")).length() > A11Y_DESCRIPTION_LIMIT:
			return false
	var live: Dictionary = snapshot.get("live", {})
	if str(live.get("text", "")).length() > A11Y_NAME_LIMIT:
		return false
	if str(live.get("name", "")).length() > A11Y_NAME_LIMIT:
		return false
	return true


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


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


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
