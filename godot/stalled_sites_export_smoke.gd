extends Node3D

## Headless contract for the stalled-sites Copy / Export TSV actions
## (docs/45, docs/100, docs/102).
##
## Model contract over the real `StalledSites` tracker:
##   copy    - injectable clipboard seam records the exact full TSV; an
##             unavailable clipboard is reported honestly and still records it
##   export  - deterministic atomic `user://exports/stalled_sites.tsv`
##             (injectable dir), overwrite, directory target, IO failure
##   order   - every stalled row in ascending site id order, independent of
##             insertion order, cycle cursor, focus, or locale UI state
##   escape  - tabs, newlines, carriage returns, and backslashes escape; LF
##             endings and one trailing newline
##   absent  - a missing field renders `—` with a localized Missing reason
##   empty   - a zero-site model returns no text, fails the bounds check, and
##             refuses copy/export without creating the file
##   bounds  - 1,024-row / 1 MiB caps plus tightened test hooks refuse safely
##   i18n    - EN/DE headers differ, every new key exists, pseudo-expanded
##             bounded copy stays within 120 characters
##
## World contract over the real HUD chip:
##   focus   - Copy/Export join the chip beside Inspect, are focusable, hide in
##             photo mode, and refuse there without touching construction
##   pad     - focused A activates the action and B returns to the build strip
##   readonly- copy/export never move a placement, construction, or economy
##             checksum
##
## Prints one stable line plus the smoke marker.

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const StalledSites = preload("res://stalled_sites.gd")
const WorldI18n = preload("res://world_i18n.gd")
const ToastA11y = preload("res://toast_a11y.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const SECOND_X := 193.0
const SECOND_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const EXPORT_DIR := "user://stalled_sites_export_smoke_exports"
const A11Y_LIMIT := 120
const PSEUDO := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EN_COLUMNS := [
	"ID", "Building", "Blueprint", "District", "Phase",
	"Progress", "Stalled", "Stall reason", "Missing",
]
const DE_COLUMNS := [
	"ID", "Gebäude", "Bauplan", "Bezirk", "Phase",
	"Fortschritt", "Stockt", "Stockgrund", "Fehlend",
]
const EXPORT_I18N_KEYS := [
	"base.ui.stalled.copy",
	"base.ui.stalled.export",
	"base.ui.stalled.copy_a11y",
	"base.ui.stalled.export_a11y",
	"base.ui.stalled.copy_desc",
	"base.ui.stalled.export_desc",
	"base.ui.stalled.copied",
	"base.ui.stalled.copy_clipboard_unavailable",
	"base.ui.stalled.copy_empty",
	"base.ui.stalled.copy_hidden",
	"base.ui.stalled.exported",
	"base.ui.stalled.export_empty",
	"base.ui.stalled.export_hidden",
	"base.ui.stalled.export_too_large",
	"base.ui.stalled.export_failed",
	"base.ui.stalled.export.summary",
	"base.ui.stalled.export.column.id",
	"base.ui.stalled.export.column.building",
	"base.ui.stalled.export.column.blueprint",
	"base.ui.stalled.export.column.district",
	"base.ui.stalled.export.column.phase",
	"base.ui.stalled.export.column.progress",
	"base.ui.stalled.export.column.stalled",
	"base.ui.stalled.export.column.reason",
	"base.ui.stalled.export.column.missing",
	"base.ui.stalled.export.seconds",
	"base.ui.stalled.export.missing.name",
	"base.ui.stalled.export.missing.blueprint",
	"base.ui.stalled.export.missing.district",
	"base.ui.stalled.export.missing.phase",
	"base.ui.stalled.export.missing.progress",
	"base.ui.stalled.export.missing.seconds",
	"base.ui.stalled.export.missing.funds",
	"base.ui.stalled.export.missing.workers",
	"base.ui.stalled.export.missing.workers_unknown",
	"base.ui.stalled.export.missing.material",
	"base.ui.stalled.export.missing.materials_unknown",
	"base.ui.stalled.export.missing.unknown",
]

var _world
var _i18n
var _blueprint_path := ""
var _checks := 0
var _failures: PackedStringArray = []
var _clipboard: Array[String] = []
var _flags := {
	"copy": false,
	"export": false,
	"order": false,
	"escape": false,
	"absent": false,
	"empty": false,
	"bounds": false,
	"focus": false,
	"pad": false,
	"i18n": false,
	"readonly": false,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_i18n = WorldI18n.new()
	_i18n.set_locale("en")
	_remove_dir(EXPORT_DIR)
	var model_ok := _run_model_contract()
	await _run_world_contract()
	var all_ok := model_ok and _flags_ok()
	_report("" if all_ok else ",".join(_failures))


# --- model contract ---------------------------------------------------------


func _model_sites() -> Array:
	return [
		{
			"id": 7, "phase": "structure", "progress": 0.42,
			"materials_required": 400, "materials_delivered": 150,
			"crew_required": 2, "crew_assigned": 2,
			"stall_reason": "materials",
		},
		{
			"id": 3, "phase": "survey", "progress": 0.1,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 4, "crew_assigned": 1,
			"stall_reason": "crew",
		},
		{
			"id": 5, "phase": "finish", "progress": NAN,
			"materials_required": 200, "materials_delivered": 200,
			"crew_required": 1, "crew_assigned": 1,
			"stall_reason": "payment", "payment_stalled": true,
			"cost_total": 900.0, "cost_paid": 300.0,
		},
	]


func _model_context(now: float = 100.0, reversed: bool = false) -> Dictionary:
	var placements := {
		3: {"id": 3, "name": "Cottage", "blueprint_id": "base:cottage"},
		5: {"id": 5, "name": "Workshop", "blueprint_id": "base:workshop"},
		7: {
			"id": 7,
			"name": "Tricky \"Tab\"\tSite\nLine\\Path",
			"blueprint_id": "mod:tricky",
		},
	}
	var districts := {3: "Old Town", 7: "Harbor"}
	if reversed:
		placements = {7: placements[7], 5: placements[5], 3: placements[3]}
		districts = {7: "Harbor", 3: "Old Town"}
	return {"placements": placements, "district_names": districts, "now": now}


func _run_model_contract() -> bool:
	var tracker = StalledSites.new()
	var model_ok := _check(
		tracker.export_columns(_i18n) == EN_COLUMNS, "schema.en"
	)
	_i18n.set_locale("de")
	model_ok = _check(
		tracker.export_columns(_i18n) == DE_COLUMNS, "schema.de"
	) and model_ok
	_i18n.set_locale("en")
	model_ok = _check(
		tracker.export_filename() == "stalled_sites.tsv"
		and tracker.export_limits() == {"rows": 1024, "bytes": 1048576},
		"schema.defaults"
	) and model_ok
	model_ok = _check(
		tracker.export_text(_model_context(), _i18n).is_empty() \
			and not tracker.export_within_bounds(_model_context(), _i18n),
		"empty.no_text"
	) and model_ok

	# Observe in a deliberately non-sorted order; export must sort by id.
	tracker.observe(0.0, _model_sites())
	tracker.observe(100.0, _model_sites())
	var context := _model_context()
	model_ok = _check(tracker.count() == 3, "model.count") and model_ok
	model_ok = _check(tracker.ordered_ids() == [3, 5, 7], "order.ids") and model_ok
	var rows: Array = tracker.export_rows(context, _i18n)
	model_ok = _check(rows.size() == 3, "order.rows") and model_ok
	model_ok = _check(
		str(rows[0][0]) == "3" and str(rows[1][0]) == "5" and str(rows[2][0]) == "7",
		"order.ascending"
	) and model_ok
	var text_en := tracker.export_text(context, _i18n)
	var text_reversed := tracker.export_text(_model_context(100.0, true), _i18n)
	model_ok = _check(
		text_en == text_reversed and text_en.ends_with("\n")
		and not text_en.ends_with("\n\n"),
		"order.deterministic"
	) and model_ok
	var lines := text_en.split("\n")
	lines.remove_at(lines.size() - 1)
	model_ok = _check(
		lines.size() == 5 and lines[0].begins_with("# ")
		and lines[1] == "\t".join(EN_COLUMNS),
		"order.header"
	) and model_ok
	var shape_ok := true
	for index in range(1, lines.size()):
		shape_ok = shape_ok and lines[index].split("\t").size() == EN_COLUMNS.size()
	model_ok = _check(shape_ok, "escape.shape") and model_ok
	var tricky_cells: PackedStringArray = str(lines[4]).split("\t")
	var tricky := str(tricky_cells[1]) if tricky_cells.size() > 1 else ""
	model_ok = _check(
		tricky.contains("\\t") and tricky.contains("\\n") and tricky.contains("\\\\")
		and not tricky.contains("\t") and not tricky.contains("\n"),
		"escape.tricky"
	) and model_ok
	model_ok = _check(
		tracker.tsv_escape("a\tb\nc\rd\\e") == "a\\tb\\nc\\rd\\\\e",
		"escape.direct"
	) and model_ok

	# Missing building name and district on id 5, plus its non-finite progress,
	# keep `—` with the localized reason in the Missing cell.
	var absent_context := _model_context()
	(absent_context["placements"] as Dictionary)[5]["name"] = ""
	var absent_row: Array = tracker.export_rows(absent_context, _i18n)[1]
	model_ok = _check(
		str(absent_row[1]) == "—" and str(absent_row[3]) == "—"
		and str(absent_row[5]) == "—",
		"absent.dash"
	) and model_ok
	var absent_missing := str(absent_row[8])
	model_ok = _check(
		absent_missing.contains(str(_i18n.t("base.ui.stalled.export.missing.name")))
		and absent_missing.contains(str(_i18n.t("base.ui.stalled.export.missing.district")))
		and absent_missing.contains(str(_i18n.t("base.ui.stalled.export.missing.progress"))),
		"absent.reasons"
	) and model_ok

	# Clipboard seam: exact text even when the clipboard is unavailable.
	_clipboard.clear()
	tracker.set_clipboard_writer(_record_clipboard)
	var copied: Dictionary = tracker.copy_export(context, _i18n)
	model_ok = _check(
		bool(copied.get("ok", false))
		and str(copied.get("status", "")) == "copied"
		and _clipboard.size() == 1 and _clipboard[0] == text_en,
		"copy.seam"
	) and model_ok
	tracker.set_clipboard_writer(_refuse_clipboard)
	var refused_copy: Dictionary = tracker.copy_export(context, _i18n)
	model_ok = _check(
		str(refused_copy.get("status", "")) == "unavailable"
		and str(refused_copy.get("text", "")) == text_en,
		"copy.unavailable"
	) and model_ok
	tracker.clear_clipboard_writer()
	_flags["copy"] = model_ok

	# Bounds: tightened caps refuse before any filesystem write.
	tracker.set_export_dir(EXPORT_DIR)
	tracker.set_export_bounds(2, 0)
	var rows_cap: Dictionary = tracker.write_export(context, _i18n)
	model_ok = _check(
		not bool(rows_cap.get("ok", true))
		and str(rows_cap.get("status", "")) == "too_large"
		and not FileAccess.file_exists(tracker.export_path()),
		"bounds.rows"
	) and model_ok
	tracker.set_export_bounds(0, 10)
	var bytes_cap: Dictionary = tracker.write_export(context, _i18n)
	model_ok = _check(
		not bool(bytes_cap.get("ok", true))
		and str(bytes_cap.get("error", "")) == "bytes_cap",
		"bounds.bytes"
	) and model_ok
	tracker.set_export_bounds(0, 0)
	_flags["bounds"] = model_ok

	# Atomic export, overwrite, directory target, and blocked-directory failure.
	var exported: Dictionary = tracker.write_export(context, _i18n)
	var abs_path := str(exported.get("path", ""))
	model_ok = _check(
		bool(exported.get("ok", false))
		and str(exported.get("status", "")) == "exported"
		and FileAccess.file_exists(abs_path)
		and FileAccess.get_file_as_string(abs_path) == text_en
		and not FileAccess.file_exists(abs_path + ".tmp"),
		"export.atomic"
	) and model_ok
	_i18n.set_locale("de")
	var text_de := tracker.export_text(context, _i18n)
	var overwritten: Dictionary = tracker.write_export(context, _i18n)
	model_ok = _check(
		bool(overwritten.get("ok", false))
		and FileAccess.get_file_as_string(abs_path) == text_de
		and text_de != text_en,
		"export.overwrite"
	) and model_ok
	_i18n.set_locale("en")
	var dir_target: Dictionary = tracker.write_export(context, _i18n, EXPORT_DIR + "/")
	model_ok = _check(
		bool(dir_target.get("ok", false))
		and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("stalled_sites.tsv"),
		"export.directory_target"
	) and model_ok
	var blocker := FileAccess.open(EXPORT_DIR.path_join("blocked"), FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("x")
		blocker.close()
	var failed: Dictionary = tracker.write_export(
		context, _i18n, EXPORT_DIR.path_join("blocked").path_join("out.tsv")
	)
	model_ok = _check(
		not bool(failed.get("ok", true))
		and str(failed.get("status", "")) == "failed"
		and ["mkdir_failed", "open_failed"].has(str(failed.get("error", ""))),
		"export.io_failure"
	) and model_ok
	_flags["export"] = model_ok

	# Empty model refuses both actions and leaves no file.
	tracker.reset()
	var empty_copy: Dictionary = tracker.copy_export(context, _i18n)
	var empty_export: Dictionary = tracker.write_export(context, _i18n)
	model_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
		and str(empty_export.get("status", "")) == "empty"
		and not tracker.export_within_bounds(context, _i18n),
		"empty.refusal"
	) and model_ok
	_flags["empty"] = model_ok

	_flags["order"] = model_ok
	_flags["escape"] = model_ok
	_flags["absent"] = model_ok
	_flags["i18n"] = _model_i18n_ok()
	_remove_dir(EXPORT_DIR)
	return model_ok


func _model_i18n_ok() -> bool:
	var ok := true
	for key in EXPORT_I18N_KEYS:
		var en := str(WorldI18n.TABLES["en"].get(key, ""))
		var de := str(WorldI18n.TABLES["de"].get(key, ""))
		var pseudo_len := maxi(en.length() + 2, ceili(float(en.length()) * 1.3))
		ok = _check(
			not en.is_empty() and not de.is_empty()
			and pseudo_len <= A11Y_LIMIT and not en.begins_with("!base.ui."),
			"i18n.%s" % key
		) and ok
	return ok


func _record_clipboard(text: String) -> bool:
	_clipboard.append(text)
	return true


func _refuse_clipboard(_text: String) -> Dictionary:
	return {"clipboard": false, "written": false, "reason": "refused"}


# --- world contract ---------------------------------------------------------


func _run_world_contract() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()
	_world._reset_stalled_sites()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_check(false, "world.blueprint")
		return
	var first_id := _place_one(FIXTURE_X, FIXTURE_Z)
	var second_id := _place_one(SECOND_X, SECOND_Z)
	_world.core.construction_add_materials(1000000)
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	var focus_ok := _check(
		first_id >= 0 and second_id >= 0
		and _world.stalled_sites.count() == 2,
		"focus.two_stalled"
	)
	focus_ok = _check(
		_world.stalled_chip.visible
		and _world.stalled_copy_button != null
		and _world.stalled_copy_button.is_visible_in_tree()
		and _world.stalled_copy_button.focus_mode == Control.FOCUS_ALL
		and _world.stalled_export_button != null
		and _world.stalled_export_button.is_visible_in_tree()
		and _world.stalled_export_button.focus_mode == Control.FOCUS_ALL,
		"focus.actions"
	) and focus_ok
	focus_ok = _check(
		_world._photo_hud_items().has(_world.stalled_copy_button)
		and _world._photo_hud_items().has(_world.stalled_export_button),
		"focus.photo_items"
	) and focus_ok
	_world.set_stalled_export_dir(EXPORT_DIR)
	_world.set_stalled_clipboard_writer(_record_clipboard)

	var placement_checksum := str(_world.core.world_placement_checksum())
	var construction_checksum := str(_world.core.construction_checksum())
	var economy_checksum := str(_world.core.economy_checksum())

	# Cursor changes never change the exported text.
	var context: Dictionary = _world._stalled_export_context()
	var text_before: String = _world.stalled_sites.export_text(context, _world.i18n)
	_world.stalled_action_button.pressed.emit()
	var text_after: String = _world.stalled_sites.export_text(
		_world._stalled_export_context(), _world.i18n
	)
	var order_ok := _check(
		text_before == text_after and not text_before.is_empty(),
		"order.cursor_independent"
	)
	var lines := text_before.split("\n")
	order_ok = _check(
		lines.size() >= 4 and str(lines[1]).split("\t")[0] == "ID",
		"order.world_header"
	) and order_ok
	var id_cells: Array = []
	for index in range(2, lines.size() - 1):
		id_cells.append(int(str(lines[index]).split("\t")[0]))
	order_ok = _check(
		id_cells.size() == 2 and int(id_cells[0]) < int(id_cells[1]),
		"order.world_rows"
	) and order_ok
	_flags["order"] = order_ok

	_clipboard.clear()
	_world.stalled_copy_button.pressed.emit()
	var copied: Dictionary = _world.last_stalled_copy_result()
	var copy_ok := _check(
		bool(copied.get("ok", false))
		and _clipboard.size() == 1
		and _clipboard[0] == _world.stalled_sites.last_copied_text()
		and not str(_world.stalled_export_status()).is_empty()
		and str(_world.stalled_export_status()).length() <= A11Y_LIMIT,
		"copy.world"
	)
	var a11y_copy: Label = _world.stalled_chip_a11y
	copy_ok = _check(
		a11y_copy.text == str(_world.stalled_export_status())
		and a11y_copy.accessibility_live == ToastA11y.A11Y_LIVE_POLITE,
		"copy.world_live"
	) and copy_ok
	_flags["copy"] = bool(_flags["copy"]) and copy_ok

	_world.stalled_export_button.pressed.emit()
	var exported: Dictionary = _world.last_stalled_export_result()
	var export_path := str(exported.get("path", ""))
	var export_ok := _check(
		bool(exported.get("ok", false))
		and export_path == ProjectSettings.globalize_path(
			EXPORT_DIR.path_join("stalled_sites.tsv"))
		and FileAccess.file_exists(export_path)
		and FileAccess.get_file_as_string(export_path)
			== _world.stalled_sites.last_exported_text(),
		"export.world"
	)
	var dir_target: Dictionary = _world.export_stalled_sites(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
		and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("stalled_sites.tsv"),
		"export.world_directory_target"
	) and export_ok
	_flags["export"] = bool(_flags["export"]) and export_ok

	# Photo mode hides and refuses the pair without reading or writing.
	_world._enter_photo_mode()
	var photo_ok := _check(
		not _world.stalled_copy_button.visible
		and not _world.stalled_export_button.visible
		and not _world.stalled_copy_button.is_visible_in_tree(),
		"focus.photo_hidden"
	)
	var hidden_copy: Dictionary = _world.copy_stalled_sites()
	photo_ok = _check(
		str(hidden_copy.get("status", "")) == "hidden"
		and str(hidden_copy.get("reason", "")) == "hidden",
		"focus.photo_refused"
	) and photo_ok
	_world._exit_photo_mode()
	_world._refresh_stalled_chip()
	photo_ok = _check(
		_world.stalled_copy_button.is_visible_in_tree()
		and _world.stalled_export_button.is_visible_in_tree()
		and not _world.stalled_copy_button.disabled,
		"focus.photo_restored"
	) and photo_ok
	_flags["focus"] = focus_ok and photo_ok

	# Pad: focused A activates, B returns focus to the build strip.
	_world._ensure_focus_owner()
	_world.stalled_copy_button.grab_focus()
	var clip_before := _clipboard.size()
	var pad_ok := _check(
		get_viewport().gui_get_focus_owner() == _world.stalled_copy_button,
		"pad.focus"
	)
	pad_ok = _check(
		_world._dispatch_gamepad("ui_accept") and _clipboard.size() == clip_before + 1,
		"pad.accept"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_cancel")
		and get_viewport().gui_get_focus_owner() == _world._build_pad,
		"pad.cancel"
	) and pad_ok
	_flags["pad"] = pad_ok

	# i18n: DE button copy differs and stays bounded.
	_world.i18n.set_locale("de")
	_world._refresh_stalled_chip()
	var i18n_ok := _check(
		_world.stalled_copy_button.text == _world.i18n.t("base.ui.stalled.copy")
		and _world.stalled_copy_button.text != "Copy"
		and _world.stalled_export_button.text == _world.i18n.t("base.ui.stalled.export")
		and _world.stalled_export_button.text != "Export TSV"
		and _world.stalled_copy_button.accessibility_name.length() <= A11Y_LIMIT
		and _world.stalled_export_button.accessibility_description.length() <= A11Y_LIMIT,
		"i18n.de_buttons"
	)
	_world.i18n.set_locale("en")
	_world._refresh_stalled_chip()
	i18n_ok = _check(
		_world.stalled_copy_button.text == "Copy"
		and _world.stalled_export_button.text == "Export TSV",
		"i18n.en_restored"
	) and i18n_ok
	_flags["i18n"] = bool(_flags["i18n"]) and i18n_ok

	_flags["readonly"] = _check(
		str(_world.core.world_placement_checksum()) == placement_checksum
		and str(_world.core.construction_checksum()) == construction_checksum
		and str(_world.core.economy_checksum()) == economy_checksum,
		"readonly.checksums"
	)
	_world.set_stalled_export_dir("")
	_world.clear_stalled_clipboard_writer()
	_remove_dir(EXPORT_DIR)


# --- shared helpers ---------------------------------------------------------


func _flags_ok() -> bool:
	for key in _flags:
		if not bool(_flags[key]):
			return false
	return true


func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty() and _flags_ok():
		print(
			"STALLED_EXPORT status=ok checks=%d copy=1 export=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("STALLED_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("STALLED_EXPORT status=failed checks=%d reason=%s" % [_checks, detail])
	print(
		"STALLED_EXPORT_SMOKE status=failed copy=%d export=%d order=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			1 if bool(_flags["copy"]) else 0,
			1 if bool(_flags["export"]) else 0,
			1 if bool(_flags["order"]) else 0,
			1 if bool(_flags["escape"]) else 0,
			1 if bool(_flags["absent"]) else 0,
			1 if bool(_flags["empty"]) else 0,
			1 if bool(_flags["bounds"]) else 0,
			1 if bool(_flags["focus"]) else 0,
			1 if bool(_flags["pad"]) else 0,
			1 if bool(_flags["i18n"]) else 0,
			1 if bool(_flags["readonly"]) else 0,
		]
	)
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _remove_dir(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var entry := dir.get_next()
		while entry != "":
			if entry != "." and entry != "..":
				var child := abs_path.path_join(entry)
				if dir.current_is_dir():
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			entry = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


## Deterministic acceptance-house fixture under the smoke's own user dir.
func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("stalled_sites_export_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	var path := root.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not _world.core.create_editor_volume(0, 0, 0):
		return ""
	if not _world.core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = _world.core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME
	)
	if not bool(saved.get("ok", false)):
		return ""
	return path


## First free, flat, dry spot near `(x, z)` using the player placement check.
func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


## Place one fixture house near `(x, z)` and return its placement id, or -1.
func _place_one(x: float, z: float) -> int:
	var spot := _find_spot(x, z)
	var result: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0.0
	)
	if not bool(result.get("ok", false)):
		_check(
			false,
			"place:%s" % str(result.get("error_code", result.get("error", "unknown")))
		)
		return -1
	var placement = result.get("placement", {})
	if not (placement is Dictionary):
		return -1
	return int((placement as Dictionary).get("id", -1))
