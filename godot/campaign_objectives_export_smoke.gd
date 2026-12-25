extends Node

## Headless contract for the first-settlement objective panel Copy / Export TSV
## actions (docs/94, docs/102).
##
## Prints:
##   CAMPAIGN_OBJECTIVES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   CAMPAIGN_OBJECTIVES_EXPORT_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const CampaignPanel = preload("res://campaign_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Design = preload("res://ui_theme.gd")

const SEED := 2026
const EXPORT_DIR := "user://campaign_objectives_export_smoke"
const FAILURE_DIR := "user://campaign_objectives_export_smoke_fail"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const STATUS_LIMIT := 160
const LIVE_LIMIT := 120
const COL_ORDER := 0
const COL_ID := 1
const COL_TITLE := 2
const COL_STATE := 3
const COL_CURRENT := 4
const COL_HINT := 5
const COL_PROGRESS := 6
const COL_POPULATION := 7
const COL_FOUNDED := 8
const COL_FREE_PLAY := 9
const COL_FINALE := 10
const COL_MISSING := 11
const COL_REASON := 12
const COL_COUNT := 13
const EN_COLUMNS := "Order\tID\tTitle\tState\tCurrent\tHint\tProgress\tPopulation\tFounded\tFree play\tFinale\tMissing\tReason"
const DE_COLUMNS := "Reihenfolge\tID\tTitel\tStatus\tAktuell\tHinweis\tFortschritt\tBevölkerung\tGegründet\tFreies Spiel\tFinale\tFehlend\tGrund"
const PSEUDO := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _clipboard_capture: Array = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _record_clipboard(text: String) -> Dictionary:
	_clipboard_capture.append(text)
	return {"clipboard": true, "written": true, "reason": ""}


func _tutorial(completed: int, current: String, complete: bool) -> Dictionary:
	var steps: Array = []
	var done := 0
	for id in ["lumber_camp", "farm", "well", "house", "school"]:
		var is_done := done < completed
		steps.append({"id": id, "done": is_done, "current": id == current})
		if is_done:
			done += 1
	return {
		"ok": true,
		"completed": completed,
		"total": 5,
		"current": current,
		"complete": complete,
		"steps": steps,
	}


func _key(world, code: int, shift: bool = false, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _checksums(world) -> Dictionary:
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(world.core.construction_sites().get("checksum", "")),
		"population": str(world.core.population_state().get("checksum", "")),
		"economy": str(world.core.economy_checksum()),
		"roads": str(world.core.road_checksum()),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"industry": str(world.core.industry_state().get("checksum", "")),
		"settlements": str(world.core.settlements().get("checksum", "")),
		"policies": str(world.core.district_policies_state(SEED).get("checksum", "")),
		"zones": str(world.core.zone_state(SEED).get("checksum", "")),
		"land_value": str(world.core.land_value_state().get("checksum", "")),
	}


func _same_checksums(before: Dictionary, after: Dictionary) -> bool:
	for key in before.keys():
		if str(before.get(key, "")) != str(after.get(key, "")):
			return false
	return true


func _place_starter(world, kind: String, x: float, z: float) -> int:
	var index: int = world.starter_ids.find(kind)
	if index < 0:
		return -1
	if not world._select_starter(index, false):
		return -1
	var spot := _find_spot(world, x, z)
	world.target_x = spot.x
	world.target_z = spot.y
	world.rotation_deg = 0
	world._refresh_preview(true)
	if not world.preview_valid:
		return -1
	if not world._place_at_target():
		return -1
	var best := -1
	var state = world.core.world_placements()
	if state is Dictionary:
		for placement in (state as Dictionary).get("placements", []):
			if placement is Dictionary:
				best = maxi(best, int(placement.get("id", -1)))
	return best


func _find_spot(world, x: float, z: float) -> Vector2:
	for ring in range(0, 13):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * 8.0, z + float(dz) * 8.0)
				var probe: Dictionary = world.core.world_validate_placement(
					SEED, world.blueprint_path, candidate.x, candidate.y, 0)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_tree(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	var dir := DirAccess.open(abs_path)
	if dir == null:
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := abs_path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _list_files(root: String, exclude: Array) -> PackedStringArray:
	var out := PackedStringArray()
	var abs_root := root if root.is_absolute_path() else ProjectSettings.globalize_path(root)
	var dir := DirAccess.open(abs_root)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := abs_root.path_join(entry)
			var skip := false
			for prefix in exclude:
				if child.begins_with(str(prefix)):
					skip = true
					break
			if not skip:
				if dir.current_is_dir():
					out.append_array(_list_files(child, exclude))
				else:
					out.append(child)
		entry = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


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
		body += str(PSEUDO.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _en_expected() -> String:
	return "\n".join(PackedStringArray([
		"# First Settlement — 5 steps · 2/5 · population 4",
		"# Rows: 5 · Missing: 0",
		EN_COLUMNS,
		"1\tlumber_camp\tLumber Camp\tDone\tNo\tSelect a job building and press I to add a lumberjack.\t2/5\t4\tNo\tNo\tNext: Well\tNo\t",
		"2\tfarm\tFarm\tDone\tNo\tSelect a job building and press I to add a farm.\t2/5\t4\tNo\tNo\tNext: Well\tNo\t",
		"3\twell\tWell\tNext\tYes\tSelect a completed job building and press U to add water.\t2/5\t4\tNo\tNo\tNext: Well\tNo\t",
		"4\thouse\tHouse\tPending\tNo\tPlace a starter home and wait for construction to finish.\t2/5\t4\tNo\tNo\tNext: Well\tNo\t",
		"5\tschool\tSchool\tPending\tNo\tSelect a completed job building and press K to add a school.\t2/5\t4\tNo\tNo\tNext: Well\tNo\t",
	])) + "\n"


func _de_expected() -> String:
	return "\n".join(PackedStringArray([
		"# Erste Siedlung — 5 Schritte · 2/5 · Bevölkerung 4",
		"# Zeilen: 5 · Fehlend: 0",
		DE_COLUMNS,
		"1\tlumber_camp\tHolzfällerlager\tErledigt\tNein\tWähle ein Arbeitsgebäude und drücke I für einen Holzfäller.\t2/5\t4\tNein\tNein\tNächster Schritt: Brunnen\tNein\t",
		"2\tfarm\tBauernhof\tErledigt\tNein\tWähle ein Arbeitsgebäude und drücke I für einen Bauernhof.\t2/5\t4\tNein\tNein\tNächster Schritt: Brunnen\tNein\t",
		"3\twell\tBrunnen\tNächster\tJa\tWähle ein fertiges Arbeitsgebäude und drücke U für Wasser.\t2/5\t4\tNein\tNein\tNächster Schritt: Brunnen\tNein\t",
		"4\thouse\tHaus\tAusstehend\tNein\tPlatziere ein Startwohnhaus und warte, bis der Bau fertig ist.\t2/5\t4\tNein\tNein\tNächster Schritt: Brunnen\tNein\t",
		"5\tschool\tSchule\tAusstehend\tNein\tWähle ein fertiges Arbeitsgebäude und drücke K für eine Schule.\t2/5\t4\tNein\tNein\tNächster Schritt: Brunnen\tNein\t",
	])) + "\n"


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	_remove_tree(EXPORT_DIR)
	_remove_tree(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EXPORT_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FAILURE_DIR))
	var host := Control.new()
	host.name = "CampaignObjectivesHost"
	add_child(host)
	var panel = CampaignPanel.new()
	panel.name = "CampaignPanelExportSmoke"
	host.add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())
	var full_tutorial := _tutorial(2, "well", false)

	# --- defaults and bare/unavailable refusals ------------------------------
	focus_ok = _check(
		panel.copy_button() != null and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and panel.copy_button().disabled and not panel.copy_button().visible
			and panel.export_button() != null and panel.export_button().focus_mode == Control.FOCUS_NONE
			and panel.export_button().disabled and not panel.export_button().visible
			and not panel.actions_visible() and not panel.focus_copy() and not panel.focus_export()
			and panel.focus_mode == Control.FOCUS_NONE
			and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"ui.hidden_before_model") and focus_ok
	export_ok = _check(
		panel.export_filename() == "campaign_objectives.tsv"
			and panel.export_path() == EXPORT_DIR.path_join("campaign_objectives.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576
			and panel.export_columns().size() == COL_COUNT,
		"path.defaults") and export_ok
	var bare_copy: Dictionary = panel.copy_campaign_objectives()
	var bare_copy_status: String = panel.status_text()
	var bare_export: Dictionary = panel.export_campaign_objectives()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "unavailable"
			and str(bare_copy.get("text", "x")).is_empty()
			and bare_copy_status == "Objective data unavailable; nothing to copy."
			and not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "unavailable"
			and panel.status_text() == "Objective data unavailable; nothing to export."
			and not FileAccess.file_exists(export_abs),
		"empty.bare_unavailable") and empty_ok

	# --- full modeled rows, deterministic order, complete/replayed states ----
	panel.refresh(full_tutorial, 4)
	await get_tree().process_frame
	focus_ok = _check(
		panel.actions_visible() and panel.copy_button().visible
			and panel.export_button().visible
			and not panel.copy_button().disabled and not panel.export_button().disabled
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button().focus_mode == Control.FOCUS_ALL,
		"ui.visible_enabled") and focus_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(
		rows.size() == 5 and panel.export_text() == _en_expected(),
		"full.exact_en") and full_ok
	for raw in rows:
		full_ok = _check((raw as Array).size() == COL_COUNT, "full.row_width") and full_ok
	var row_states: Array = []
	for raw in rows:
		var cells: Array = raw
		row_states.append(str(cells[COL_STATE]))
	full_ok = _check(
		row_states == ["Done", "Done", "Next", "Pending", "Pending"]
			and str((rows[2] as Array)[COL_CURRENT]) == "Yes"
			and str((rows[0] as Array)[COL_CURRENT]) == "No"
			and str((rows[0] as Array)[COL_ORDER]) == "1"
			and str((rows[4] as Array)[COL_ORDER]) == "5"
			and str((rows[0] as Array)[COL_ID]) == "lumber_camp"
			and str((rows[4] as Array)[COL_ID]) == "school",
		"full.states_order") and full_ok
	# Payload step order independence.
	var reversed := full_tutorial.duplicate(true)
	(reversed["steps"] as Array).reverse()
	panel.refresh(reversed, 4)
	full_ok = _check(panel.export_text() == _en_expected(), "full.payload_order") and full_ok
	# Complete/founded and complete-not-founded states keep all five rows.
	panel.refresh(_tutorial(5, "", true), 12)
	var founded_rows: Array = panel.export_rows()
	full_ok = _check(
		founded_rows.size() == 5
			and str((founded_rows[0] as Array)[COL_FOUNDED]) == "Yes"
			and str((founded_rows[0] as Array)[COL_FREE_PLAY]) == "Yes"
			and str((founded_rows[0] as Array)[COL_FINALE]) == "Settlement founded"
			and str((founded_rows[0] as Array)[COL_STATE]) == "Done"
			and str((founded_rows[0] as Array)[COL_CURRENT]) == "No",
		"full.founded") and full_ok
	panel.refresh(_tutorial(5, "", true), 9)
	full_ok = _check(
		str((panel.export_rows()[0] as Array)[COL_FOUNDED]) == "No"
			and str((panel.export_rows()[0] as Array)[COL_FREE_PLAY]) == "Yes"
			and panel.export_rows().size() == 5,
		"full.complete_not_founded") and full_ok
	# Replay/reveal/UI width/visibility independence of the row model.
	panel.refresh(full_tutorial, 4)
	var stable_text := panel.export_text()
	panel.hide_now()
	full_ok = _check(
		panel.export_rows().size() == 5 and panel.export_text() == stable_text,
		"full.hidden_rows_present") and full_ok
	panel.reveal()
	panel.custom_minimum_size = Vector2(1.0, 0.0)
	full_ok = _check(
		panel.export_rows().size() == 5 and panel.export_text() == stable_text,
		"full.narrow_rows_present") and full_ok
	panel.custom_minimum_size = Vector2(CampaignPanel.PANEL_WIDTH, 0.0)
	panel.refresh(full_tutorial, 4)

	# --- TSV escaping --------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("Quote \"q\"\ttab\nline") == "\"Quote \"\"q\"\"\ttab\nline\""
			and panel.tsv_escape("plain") == "plain"
			and panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
				== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.tsv") and escape_ok
	var tricky_hint := "Tricky \"Tab\"\tTitle\nLine\rEnd"
	i18n.set_override_table({"base.ui.campaign.hint.lumber_camp": tricky_hint})
	panel.refresh(full_tutorial, 4)
	var tricky_text: String = panel.export_text()
	escape_ok = _check(
		str((panel.export_rows()[0] as Array)[COL_HINT]) == tricky_hint
			and tricky_text.contains("\t" + panel.tsv_escape(tricky_hint) + "\t")
			and tricky_text.contains("\"Tricky \"\"Tab\"\"\tTitle\nLine\rEnd\"")
			and panel.export_rows().size() == 5,
		"escape.exported_field") and escape_ok
	i18n.set_override_table({})
	panel.refresh(full_tutorial, 4)

	# --- absent/partial model fields: `—` + explicit Missing reasons --------
	var partial := {
		"ok": true,
		"completed": 1,
		"total": 5,
		"current": "farm",
		"complete": false,
		"steps": [
			{"id": "lumber_camp", "done": true},
			{"id": "farm", "done": false},
		],
	}
	panel.refresh(partial, -1)
	var partial_rows: Array = panel.export_rows()
	absent_ok = _check(
		partial_rows.size() == 5,
		"absent.rows_present") and absent_ok
	absent_ok = _check(
		str((partial_rows[0] as Array)[COL_STATE]) == "Done"
			and str((partial_rows[0] as Array)[COL_CURRENT]) == "No"
			and str((partial_rows[1] as Array)[COL_STATE]) == "Next"
			and str((partial_rows[1] as Array)[COL_CURRENT]) == "Yes"
			and str((partial_rows[2] as Array)[COL_STATE]) == "—"
			and str((partial_rows[2] as Array)[COL_CURRENT]) == "No"
			and str((partial_rows[2] as Array)[COL_HINT]).contains("water")
			and str((partial_rows[0] as Array)[COL_PROGRESS]) == "1/5"
			and str((partial_rows[0] as Array)[COL_POPULATION]) == "—"
			and str((partial_rows[0] as Array)[COL_FOUNDED]) == "—"
			and str((partial_rows[0] as Array)[COL_FREE_PLAY]) == "No"
			and str((partial_rows[0] as Array)[COL_FINALE]) == "Next: Farm",
		"absent.partial_values") and absent_ok
	absent_ok = _check(
		str((partial_rows[2] as Array)[COL_MISSING]) == "Yes"
			and str((partial_rows[2] as Array)[COL_REASON]).contains("Step state unavailable.")
			and str((partial_rows[2] as Array)[COL_REASON]).contains("Population unavailable.")
			and str((partial_rows[0] as Array)[COL_MISSING]) == "Yes"
			and str((partial_rows[0] as Array)[COL_REASON]).contains("Population unavailable.")
			and str((partial_rows[0] as Array)[COL_REASON]).contains("Founded state unavailable.")
			and not panel.export_text().contains("!base.ui."),
		"absent.reasons") and absent_ok
	panel.refresh({"ok": true, "steps": []}, 0)
	var missing_all: Array = panel.export_rows()
	absent_ok = _check(
		missing_all.size() == 5
			and str((missing_all[0] as Array)[COL_STATE]) == "—"
			and str((missing_all[0] as Array)[COL_CURRENT]) == "—"
			and str((missing_all[0] as Array)[COL_PROGRESS]) == "—"
			and str((missing_all[0] as Array)[COL_FOUNDED]) == "—"
			and str((missing_all[0] as Array)[COL_FREE_PLAY]) == "—"
			and str((missing_all[0] as Array)[COL_FINALE]) == "—"
			and str((missing_all[0] as Array)[COL_MISSING]) == "Yes"
			and str((missing_all[0] as Array)[COL_REASON]).contains("Completion state unavailable.")
			and str((missing_all[0] as Array)[COL_REASON]).contains("Progress unavailable.")
			and str((missing_all[0] as Array)[COL_REASON]).contains("Current step unavailable."),
		"absent.all_missing") and absent_ok

	# --- empty / closed / hidden refusals ------------------------------------
	var empty_panel = CampaignPanel.new()
	empty_panel.name = "CampaignPanelEmptySmoke"
	add_child(empty_panel)
	await get_tree().process_frame
	empty_panel.configure(i18n)
	empty_panel.set_export_dir(EXPORT_DIR)
	empty_panel.refresh({}, 0)
	await get_tree().process_frame
	var empty_copy: Dictionary = empty_panel.copy_campaign_objectives()
	var empty_copy_status: String = empty_panel.status_text()
	var empty_export: Dictionary = empty_panel.export_campaign_objectives()
	empty_ok = _check(
		not empty_panel.actions_visible()
			and empty_panel.copy_button().disabled and empty_panel.export_button().disabled
			and empty_panel.copy_button().focus_mode == Control.FOCUS_NONE
			and empty_panel.export_rows().is_empty() and empty_panel.export_text().is_empty()
			and not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and empty_copy_status == "No objective data to copy."
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and empty_panel.status_text() == "No objective data to export."
			and not FileAccess.file_exists(export_abs),
		"empty.refusal") and empty_ok
	empty_panel.queue_free()

	panel.refresh(full_tutorial, 4)
	panel.visible = false
	var closed_copy: Dictionary = panel.copy_campaign_objectives()
	var closed_status: String = panel.status_text()
	var closed_export: Dictionary = panel.export_campaign_objectives()
	empty_ok = _check(
		not panel.actions_visible() and panel.copy_button().disabled
			and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "unavailable"
			and str(closed_copy.get("reason", "")) == "closed"
			and closed_status == "Objective panel closed; nothing to copy."
			and str(closed_export.get("status", "")) == "unavailable"
			and str(closed_export.get("error", "")) == "closed"
			and panel.status_text() == "Objective panel closed; nothing to export."
			and not FileAccess.file_exists(export_abs),
		"empty.closed_refusal") and empty_ok
	panel.visible = true
	await get_tree().process_frame
	host.visible = false
	var hidden_copy: Dictionary = panel.copy_campaign_objectives()
	var hidden_status: String = panel.status_text()
	var hidden_export: Dictionary = panel.export_campaign_objectives()
	empty_ok = _check(
		not panel.actions_visible() and panel.copy_button().disabled
			and not bool(hidden_copy.get("ok", true))
			and str(hidden_copy.get("reason", "")) == "hidden"
			and hidden_status == "Objective panel hidden; nothing to copy."
			and str(hidden_export.get("status", "")) == "unavailable"
			and str(hidden_export.get("error", "")) == "hidden"
			and panel.status_text() == "Objective panel hidden; nothing to export."
			and panel.export_rows().size() == 5
			and not FileAccess.file_exists(export_abs),
		"empty.hidden_refusal") and empty_ok
	host.visible = true
	await get_tree().process_frame
	empty_ok = _check(panel.actions_visible(), "empty.hidden_restore") and empty_ok

	# --- copy: headless fallback + injected recorded clipboard seam ----------
	var clean_text := panel.export_text()
	var copy_before: int = panel.copy_requests()
	var copied: Dictionary = panel.copy_campaign_objectives()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "unavailable"
			and str(copied.get("reason", "")) == "headless"
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and int(copied.get("rows", -1)) == 5
			and str(copied.get("text", "")) == clean_text
			and panel.last_copied_text() == clean_text
			and panel.clipboard_recorded_text() == clean_text
			and panel.last_copy_result() == copied
			and not FileAccess.file_exists(export_abs),
		"copy.headless_record") and copy_ok
	copy_ok = _check(
		panel.status_text() == "Clipboard unavailable; 5 objective rows recorded."
			and panel.status_visible() and panel.status_text().length() <= STATUS_LIMIT
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= LIVE_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.live_region().modulate.a == 0.0
			and not panel.status_text().contains("!base.ui."),
		"copy.status_live") and copy_ok
	_clipboard_capture.clear()
	panel.set_clipboard_writer(Callable(self, "_record_clipboard"))
	var seam_copy: Dictionary = panel.copy_campaign_objectives()
	copy_ok = _check(
		bool(seam_copy.get("ok", false))
			and str(seam_copy.get("status", "")) == "copied"
			and bool(seam_copy.get("clipboard", false))
			and bool(seam_copy.get("written", false))
			and _clipboard_capture.size() == 1
			and str(_clipboard_capture[0]) == clean_text
			and panel.clipboard_recorded_text() == clean_text
			and panel.status_text() == "Copied 5 objective rows."
			and panel.last_announcement_kind() == "copy"
			and not FileAccess.file_exists(export_abs),
		"copy.injected_clipboard") and copy_ok
	panel.clear_clipboard_writer()

	# --- export: atomic overwrite, directory/write refusals, bounds ----------
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_campaign_objectives()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 5
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == clean_text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == clean_text
			and panel.last_export_path() == export_abs
			and panel.last_exported_text() == clean_text
			and panel.last_export_result() == exported
			and panel.status_text() == "Exported 5 objective rows to campaign_objectives.tsv."
			and panel.last_announcement_kind() == "export",
		"export.result") and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp")
			and clean_text.ends_with("\n")
			and not clean_text.ends_with("\n\n")
			and clean_text.begins_with("# "),
		"export.file_atomic") and export_ok
	_write_text(export_abs, "OLD\n")
	var overwritten: Dictionary = panel.export_campaign_objectives()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite") and export_ok
	var dir_target: Dictionary = panel.export_campaign_objectives(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("campaign_objectives.tsv")
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"export.dir_target") and export_ok
	var dir_block := ProjectSettings.globalize_path(FAILURE_DIR).path_join("dir_block")
	DirAccess.make_dir_recursive_absolute(dir_block.path_join("campaign_objectives.tsv"))
	var dir_refused: Dictionary = panel.export_campaign_objectives(
		dir_block.path_join("campaign_objectives.tsv"))
	export_ok = _check(
		not bool(dir_refused.get("ok", true))
			and str(dir_refused.get("status", "")) == "failed"
			and str(dir_refused.get("error", "")) == "target_is_directory"
			and DirAccess.dir_exists_absolute(dir_block.path_join("campaign_objectives.tsv"))
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"export.directory_refused") and export_ok
	var blocker := ProjectSettings.globalize_path(FAILURE_DIR).path_join("blocker")
	_write_text(blocker, "sentinel")
	var blocked: Dictionary = panel.export_campaign_objectives(
		blocker.path_join("campaign_objectives.tsv"))
	export_ok = _check(
		not bool(blocked.get("ok", true))
			and str(blocked.get("status", "")) == "failed"
			and str(blocked.get("error", "")) in ["mkdir_failed", "open_failed"]
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= STATUS_LIMIT
			and FileAccess.get_file_as_string(blocker) == "sentinel"
			and not FileAccess.file_exists(blocker.path_join("campaign_objectives.tsv"))
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"export.failure_no_clobber") and export_ok
	var file_before_bounds := FileAccess.get_file_as_string(export_abs)
	panel.set_export_bounds(1, 0)
	var row_bounded: Dictionary = panel.export_campaign_objectives()
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_campaign_objectives()
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and panel.status_text() == "Objective data too large to export."
			and not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and str(byte_bounded.get("error", "")) == "too_large"
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576
			and FileAccess.get_file_as_string(export_abs) == file_before_bounds,
		"bounds.refusal_untouched") and bounds_ok
	panel.refresh(full_tutorial, 4)
	panel.set_export_dir("")
	var default_export: Dictionary = panel.export_campaign_objectives()
	var default_abs := ProjectSettings.globalize_path("user://exports/campaign_objectives.tsv")
	export_ok = _check(
		bool(default_export.get("ok", false))
			and str(default_export.get("path", "")) == default_abs
			and FileAccess.get_file_as_string(default_abs) == clean_text,
		"export.default_path") and export_ok
	if FileAccess.file_exists(default_abs):
		DirAccess.remove_absolute(default_abs)
	panel.set_export_dir(EXPORT_DIR)

	# --- focus / keyboard / pad / click --------------------------------------
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.neighbors_style") and focus_ok
	focus_ok = _check(panel.focus_copy() and panel.has_action_focus()
		and panel.has_control_focus() and panel.focused_action() == "copy",
		"focus.copy") and focus_ok
	pad_ok = _check(panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.right_export") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.left_copy") and pad_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copy") and focus_ok
	panel.focus_export()
	var export_req: int = panel.export_requests()
	pad_ok = _check(panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_export") and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(panel.handle_key(KEY_A) and panel.export_requests() == export_req + 1,
		"focus.a_export") and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.accept_export") and pad_ok
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1, "focus.click_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == copy_req + 1, "focus.ctrl_c") and focus_ok
	pad_ok = _check(panel.handle_pad("ui_cancel") and not panel.has_action_focus(),
		"pad.cancel_release") and pad_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(not panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == copy_req, "focus.unfocused_ctrl_c_noop") and focus_ok
	panel.focus_copy()
	focus_ok = _check(panel.handle_key(KEY_ESCAPE) and not panel.has_action_focus(),
		"focus.esc_release") and focus_ok
	panel.focus_export()
	focus_ok = _check(panel.handle_key(KEY_B) and not panel.has_action_focus(),
		"focus.b_release") and focus_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	focus_ok = _check(
		str(snap.get("copy", "")) == "Copy" and str(snap.get("export", "")) == "Export TSV"
			and not str(snap.get("copy_desc", "")).is_empty()
			and not str(snap.get("export_desc", "")).is_empty()
			and bool(snap.get("copy_visible", false)) and bool(snap.get("copy_enabled", false))
			and bool(snap.get("export_visible", false)) and bool(snap.get("export_enabled", false))
			and bool(snap.get("status_visible", false)),
		"focus.a11y_snapshot") and focus_ok

	# --- EN / DE and pseudo-expanded bounds ----------------------------------
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(full_tutorial, 4)
	await get_tree().process_frame
	i18n_ok = _check(
		Design.button_label(panel.copy_button()) == "Kopieren"
			and Design.button_label(panel.export_button()) == "TSV exportieren"
			and panel.export_text() == _de_expected()
			and panel.export_columns()[0] == "Reihenfolge",
		"i18n.de_export") and i18n_ok
	var en_status_before := panel.status_text()
	panel.copy_campaign_objectives()
	var de_status := panel.status_text()
	i18n_ok = _check(
		de_status != en_status_before
			and de_status == "Zwischenablage nicht verfügbar; 5 Zielzeilen gespeichert."
			and de_status.length() <= STATUS_LIMIT
			and panel.last_announcement().length() <= LIVE_LIMIT
			and not de_status.contains("!base.ui."),
		"i18n.de_status") and i18n_ok
	panel.set_export_dir("")
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(full_tutorial, 4)
	panel.set_export_dir(EXPORT_DIR)
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.campaign"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(full_tutorial, 4)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_copy: Dictionary = panel.copy_campaign_objectives()
	var pseudo_status: String = panel.status_text()
	var pseudo_export: Dictionary = panel.export_campaign_objectives()
	var pseudo_text: String = panel.export_text()
	i18n_ok = _check(
		Design.button_label(panel.copy_button()).contains("«") and Design.button_label(panel.export_button()).contains("«")
			and Design.button_label(panel.copy_button()).length() <= A11Y_NAME_LIMIT
			and Design.button_label(panel.export_button()).length() <= A11Y_NAME_LIMIT
			and pseudo_status.length() <= STATUS_LIMIT
			and panel.last_announcement().length() <= LIVE_LIMIT
			and panel.live_region().text.length() <= LIVE_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= STATUS_LIMIT
			and str(pseudo_snapshot.get("status_name", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("status_desc", "")).length() <= A11Y_DESC_LIMIT
			and not pseudo_status.contains("!base.ui.")
			and not str(pseudo_snapshot.get("copy_desc", "")).contains("!base.ui."),
		"i18n.pseudo_bounds") and i18n_ok
	i18n_ok = _check(
		bool(pseudo_copy.get("ok", false)) and bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == pseudo_text,
		"i18n.pseudo_export") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(full_tutorial, 4)
	await get_tree().process_frame

	# --- real world: focus/pad/keyboard/photo/readonly -----------------------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var wpanel = world.campaign_panel
	if not _check(wpanel != null, "world.panel"):
		_report()
		return
	world._refresh_starter_order()
	readonly_ok = _check(
		_place_starter(world, "base:cottage", 169.0, 125.0) >= 0, "world.place") and readonly_ok
	wpanel.set_export_dir(EXPORT_DIR)
	wpanel.reveal()
	wpanel.refresh(full_tutorial, 4)
	await get_tree().process_frame
	var world_export_abs := ProjectSettings.globalize_path(wpanel.export_path())
	var world_text: String = str(wpanel.export_text())
	focus_ok = _check(
		wpanel.visible and wpanel.actions_visible()
			and not wpanel.copy_button().disabled
			and world.focus_campaign_objectives("copy")
			and wpanel.has_action_focus() and wpanel.focused_action() == "copy",
		"world.focus_ready") and focus_ok
	_key(world, KEY_RIGHT)
	focus_ok = _check(wpanel.focused_action() == "export", "world.key_right_export") and focus_ok
	_key(world, KEY_LEFT)
	focus_ok = _check(wpanel.focused_action() == "copy", "world.key_left_copy") and focus_ok
	var wcopy_before: int = wpanel.copy_requests()
	_key(world, KEY_C, false, true)
	focus_ok = _check(
		wpanel.copy_requests() == wcopy_before + 1
			and wpanel.clipboard_recorded_text() == world_text
			and wpanel.has_action_focus(),
		"world.ctrl_c_copy") and focus_ok
	_key(world, KEY_ENTER)
	focus_ok = _check(wpanel.copy_requests() == wcopy_before + 2, "world.enter_copy") and focus_ok
	wpanel.focus_export()
	var wexport_before: int = wpanel.export_requests()
	var pause_before: bool = world.time_paused
	_key(world, KEY_SPACE)
	focus_ok = _check(
		wpanel.export_requests() == wexport_before + 1
			and world.time_paused == pause_before
			and FileAccess.get_file_as_string(world_export_abs) == world_text,
		"world.space_export_no_pause") and focus_ok
	wpanel.focus_copy()
	_key(world, KEY_A)
	focus_ok = _check(wpanel.copy_requests() == wcopy_before + 3, "world.a_copy") and focus_ok
	# Pad routing through the real input handler.
	pad_ok = _check(wpanel.focus_copy(), "pad.focus_copy") and pad_ok
	_pad(world, JOY_BUTTON_DPAD_RIGHT)
	pad_ok = _check(wpanel.focused_action() == "export", "pad.right_export_world") and pad_ok
	_pad(world, JOY_BUTTON_DPAD_LEFT)
	pad_ok = _check(wpanel.focused_action() == "copy", "pad.left_copy_world") and pad_ok
	var pad_copy_before: int = wpanel.copy_requests()
	_pad(world, JOY_BUTTON_A)
	pad_ok = _check(wpanel.copy_requests() == pad_copy_before + 1, "pad.a_copy_world") and pad_ok
	var pause_after_pad: bool = world.time_paused
	_pad(world, JOY_BUTTON_B)
	pad_ok = _check(
		not wpanel.has_action_focus()
			and world.time_paused == pause_after_pad
			and not world.pause_menu.is_open(),
		"pad.b_release_no_pause") and pad_ok
	# Unfocused action keys fall through to the panel's existing contract
	# (the world's own unfocused shortcuts stay unchanged).
	var unfocused_copy_before: int = wpanel.copy_requests()
	pad_ok = _check(
		not wpanel.handle_key(KEY_C, false, true)
			and not wpanel.handle_key(KEY_ENTER)
			and wpanel.copy_requests() == unfocused_copy_before
			and not wpanel.has_action_focus(),
		"world.unfocused_keys_noop") and pad_ok
	# Click activation still works and never mutates the model.
	var click_copy_before: int = wpanel.copy_requests()
	wpanel.copy_button().pressed.emit()
	pad_ok = _check(wpanel.copy_requests() == click_copy_before + 1, "world.click_copy") and pad_ok

	# Snapshot world/profile state before photo and refusal checks.
	var checksums_before := _checksums(world)
	var state_before: Dictionary = wpanel.last_state().duplicate(true)
	var rows_before: Array = wpanel.export_rows()
	var save_before_path := ProjectSettings.globalize_path(EXPORT_DIR).path_join("world_before.json")
	var save_after_path := ProjectSettings.globalize_path(EXPORT_DIR).path_join("world_after.json")
	var saved_before: Dictionary = world.core.world_save(save_before_path)
	var bytes_before := FileAccess.get_file_as_string(save_before_path)
	var profile_before := _list_files(OS.get_user_data_dir(), [
		ProjectSettings.globalize_path(EXPORT_DIR),
		ProjectSettings.globalize_path(FAILURE_DIR),
		ProjectSettings.globalize_path("user://exports"),
	])
	var photo_path := ProjectSettings.globalize_path(FAILURE_DIR).path_join("photo.tsv")
	readonly_ok = _check(world._enter_photo_mode(), "world.photo_enter") and readonly_ok
	var photo_ok: bool = _check(
		not wpanel.actions_visible() and wpanel.copy_button().disabled
			and wpanel.export_button().disabled
			and wpanel.copy_button().focus_mode == Control.FOCUS_NONE,
		"world.photo_hidden") and readonly_ok
	var photo_copy: Dictionary = wpanel.copy_campaign_objectives()
	var photo_export: Dictionary = wpanel.export_campaign_objectives(photo_path)
	photo_ok = _check(
		str(photo_copy.get("status", "")) == "unavailable"
			and str(photo_copy.get("reason", "")) == "closed"
			and str(photo_copy.get("text", "x")).is_empty()
			and str(photo_export.get("status", "")) == "unavailable"
			and str(photo_export.get("error", "")) == "closed"
			and not FileAccess.file_exists(photo_path),
		"world.photo_refuse") and readonly_ok and photo_ok
	var photo_exit: bool = bool(world._exit_photo_mode())
	readonly_ok = _check(
		photo_exit and wpanel.visible and wpanel.actions_visible()
			and not wpanel.copy_button().disabled,
		"world.photo_restore") and readonly_ok
	# Restore EN model after photo if needed, then compare unchanged state.
	var saved_after: Dictionary = world.core.world_save(save_after_path)
	var bytes_after := FileAccess.get_file_as_string(save_after_path)
	var checksums_after := _checksums(world)
	var profile_after := _list_files(OS.get_user_data_dir(), [
		ProjectSettings.globalize_path(EXPORT_DIR),
		ProjectSettings.globalize_path(FAILURE_DIR),
		ProjectSettings.globalize_path("user://exports"),
	])
	readonly_ok = _check(_same_checksums(checksums_before, checksums_after), "readonly.checksums") and readonly_ok
	readonly_ok = _check(
		bool(saved_before.get("ok", false)) and bool(saved_after.get("ok", false))
			and bytes_before == bytes_after and not bytes_before.is_empty(),
		"readonly.save_bytes") and readonly_ok
	readonly_ok = _check(profile_before == profile_after, "readonly.profile_files") and readonly_ok
	readonly_ok = _check(
		wpanel.last_state() == state_before and wpanel.export_rows() == rows_before
			and wpanel.export_text() == world_text,
		"readonly.panel_state") and readonly_ok
	world.queue_free()
	await get_tree().process_frame

	host.queue_free()
	_remove_tree(EXPORT_DIR)
	_remove_tree(FAILURE_DIR)

	var all_ok := _failures.is_empty() and copy_ok and export_ok and full_ok \
		and escape_ok and absent_ok and empty_ok and bounds_ok and focus_ok \
		and pad_ok and i18n_ok and readonly_ok
	if all_ok:
		print(
			"CAMPAIGN_OBJECTIVES_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("CAMPAIGN_OBJECTIVES_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	_report()


func _report() -> void:
	for failure in _failures:
		printerr("CAMPAIGN_OBJECTIVES_EXPORT_FAIL %s" % failure)
	push_error("Campaign objectives export smoke failed: " + ", ".join(_failures))
	print("CAMPAIGN_OBJECTIVES_EXPORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("CAMPAIGN_OBJECTIVES_EXPORT_SMOKE status=error")
	get_tree().quit(1)
