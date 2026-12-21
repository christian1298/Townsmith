extends Control

## Headless contract for Mayor Build Catalog Copy / Export TSV.
##
## Covers the full modeled catalog in deterministic ascending-id order
## independent of category filter, search, sort, selection, UI cap, and payload
## order; localized summary/header/columns; exact EN/DE TSV; TSV escaping;
## absent/wrong-type/non-finite/negative fields with `—` + explicit Missing
## reasons; closed/hidden/unavailable/empty/photo refusals; atomic export,
## overwrite, directory targets, write-failure cleanup, 1,024-row/1 MiB bounds;
## focusable Copy/Export actions with Enter/Space/A/click, Left/Right pair,
## Ctrl+C, preserved filter/search/sort/rows/Close Tab ring, and search-field
## text isolation; pad/world wiring; bounded EN/DE/pseudo a11y; and unchanged
## selection, stores, checksums, and save bytes.

const WorldScene = preload("res://world_placement.tscn")
const BuildCatalog = preload("res://build_catalog.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 160
const COL_ID := 0
const COL_NAME := 1
const COL_CATEGORY := 2
const COL_AGE := 3
const COL_STATUS := 4
const COL_REASON := 5
const COL_COST := 6
const COL_FOOTPRINT := 7
const COL_STORIES := 8
const COL_STRUCTURE := 9
const COL_RESIDENTS := 10
const COL_JOBS := 11
const COL_DESCRIPTION := 12
const COL_MISSING := 13
const COL_COUNT := 14
const EN_COLUMNS := [
	"ID", "Name", "Category", "Age", "Status", "Lock / unlock reason",
	"Cost", "Footprint", "Stories", "Structure", "Resident capacity",
	"Job slots", "Description", "Missing",
]
const DE_COLUMNS := [
	"ID", "Name", "Kategorie", "Zeitalter", "Status",
	"Sperr-/Freigabegrund", "Kosten", "Grundfläche", "Geschosse",
	"Tragwerk", "Bewohnerkapazität", "Arbeitsplätze", "Beschreibung",
	"Fehlend",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.build_catalog.copy_button",
	"base.ui.build_catalog.copy_desc",
	"base.ui.build_catalog.export_button",
	"base.ui.build_catalog.export_desc",
	"base.ui.build_catalog.copy_empty",
	"base.ui.build_catalog.copy_unavailable",
	"base.ui.build_catalog.copy_closed",
	"base.ui.build_catalog.copy_hidden",
	"base.ui.build_catalog.export_empty",
	"base.ui.build_catalog.export_unavailable",
	"base.ui.build_catalog.export_closed",
	"base.ui.build_catalog.export_hidden",
	"base.ui.build_catalog.copied",
	"base.ui.build_catalog.copy_clipboard_unavailable",
	"base.ui.build_catalog.exported",
	"base.ui.build_catalog.export_failed",
	"base.ui.build_catalog.export_too_large",
	"base.ui.build_catalog.export.summary",
	"base.ui.build_catalog.export.state.available",
	"base.ui.build_catalog.export.state.locked",
	"base.ui.build_catalog.export.reason.unlocked",
	"base.ui.build_catalog.export.reason.locked",
	"base.ui.build_catalog.export.footprint",
	"base.ui.build_catalog.export.column.id",
	"base.ui.build_catalog.export.column.name",
	"base.ui.build_catalog.export.column.category",
	"base.ui.build_catalog.export.column.age",
	"base.ui.build_catalog.export.column.status",
	"base.ui.build_catalog.export.column.reason",
	"base.ui.build_catalog.export.column.cost",
	"base.ui.build_catalog.export.column.footprint",
	"base.ui.build_catalog.export.column.stories",
	"base.ui.build_catalog.export.column.structure",
	"base.ui.build_catalog.export.column.resident_capacity",
	"base.ui.build_catalog.export.column.job_slots",
	"base.ui.build_catalog.export.column.description",
	"base.ui.build_catalog.export.column.missing",
	"base.ui.build_catalog.export.missing.name",
	"base.ui.build_catalog.export.missing.category",
	"base.ui.build_catalog.export.missing.age",
	"base.ui.build_catalog.export.missing.availability",
	"base.ui.build_catalog.export.missing.reason",
	"base.ui.build_catalog.export.missing.cost",
	"base.ui.build_catalog.export.missing.footprint",
	"base.ui.build_catalog.export.missing.stories",
	"base.ui.build_catalog.export.missing.structure",
	"base.ui.build_catalog.export.missing.resident_capacity",
	"base.ui.build_catalog.export.missing.job_slots",
	"base.ui.build_catalog.export.missing.description",
	"base.ui.build_catalog.export.system.unchecked",
]
const EN_EXPECTED := [
	"# Build catalog — 20 blueprints · 7 available · 13 locked",
	"ID\tName\tCategory\tAge\tStatus\tLock / unlock reason\tCost\tFootprint\tStories\tStructure\tResident capacity\tJob slots\tDescription\tMissing",
	"base:apartment\tApartment Block\tResidential\tModern\tLocked\tRequires the Modern age\t110,000\t12.8 × 9.6 m\t4\tReinforced concrete\t24\t0\t—\tdescription unavailable",
	"base:bakery\tBakery\tIndustry\tMasonry\tLocked\tRequires the Masonry age\t20,000\t6.4 × 6.4 m\t1\tLoad-bearing brick\t0\t4\t—\tdescription unavailable",
	"base:clinic\tClinic\tCivic\tMasonry\tLocked\tRequires the Masonry age\t30,000\t9.6 × 6.4 m\t2\tLoad-bearing stone\t0\t4\t—\tdescription unavailable",
	"base:cottage\tCottage\tResidential\tWood\tAvailable\tAvailable in the Wood age\t12,000\t6.4 × 6.4 m\t1\tTimber frame\t4\t0\t—\tdescription unavailable",
	"base:data_center\tData Center\tIndustry\tInformation\tLocked\tRequires the Information age\t160,000\t12.8 × 9.6 m\t2\tSteel frame\t0\t12\t—\tdescription unavailable",
	"base:factory\tFactory\tIndustry\tIndustrial\tLocked\tRequires the Industrial age\t72,000\t12.8 × 12.8 m\t2\tReinforced concrete\t0\t12\t—\tdescription unavailable",
	"base:farmhouse\tFarmhouse\tIndustry\tWood\tAvailable\tAvailable in the Wood age\t18,000\t9.6 × 9.6 m\t1\tTimber frame\t2\t4\t—\tdescription unavailable",
	"base:hospital\tHospital\tCivic\tModern\tLocked\tRequires the Modern age\t130,000\t12.8 × 12.8 m\t3\tReinforced concrete\t0\t8\t—\tdescription unavailable",
	"base:longhouse\tLonghouse\tResidential\tWood\tAvailable\tAvailable in the Wood age\t22,000\t9.6 × 6.4 m\t2\tTimber frame\t6\t0\t—\tdescription unavailable",
	"base:market\tMarket\tIndustry\tWood\tAvailable\tAvailable in the Wood age\t16,000\t9.6 × 6.4 m\t1\tTimber frame\t0\t6\t—\tdescription unavailable",
	"base:office\tOffice\tIndustry\tModern\tLocked\tRequires the Modern age\t120,000\t12.8 × 12.8 m\t4\tSteel frame\t0\t16\t—\tdescription unavailable",
	"base:sawmill\tSawmill\tIndustry\tWood\tAvailable\tAvailable in the Wood age\t24,000\t12.8 × 9.6 m\t1\tTimber frame\t0\t6\t—\tdescription unavailable",
	"base:school\tSchool\tCivic\tMasonry\tLocked\tRequires the Masonry age\t36,000\t9.6 × 9.6 m\t2\tLoad-bearing stone\t0\t4\t—\tdescription unavailable",
	"base:stone_house\tStone House\tResidential\tMasonry\tLocked\tRequires the Masonry age\t32,000\t6.4 × 6.4 m\t2\tLoad-bearing stone\t8\t0\t—\tdescription unavailable",
	"base:tenement\tTenement\tResidential\tIndustrial\tLocked\tRequires the Industrial age\t60,000\t9.6 × 9.6 m\t3\tLoad-bearing brick\t16\t0\t—\tdescription unavailable",
	"base:tent\tTent\tResidential\tWood\tAvailable\tAvailable in the Wood age\t1,500\t3.2 × 3.2 m\t1\tUnchecked\t1\t0\t—\tdescription unavailable",
	"base:tower\tTower\tResidential\tInformation\tLocked\tRequires the Information age\t240,000\t12.8 × 12.8 m\t8\tComposite core\t32\t0\t—\tdescription unavailable",
	"base:town_hall\tTown Hall\tCivic\tMasonry\tLocked\tRequires the Masonry age\t48,000\t12.8 × 9.6 m\t2\tLoad-bearing stone\t0\t8\t—\tdescription unavailable",
	"base:university\tUniversity\tCivic\tInformation\tLocked\tRequires the Information age\t180,000\t12.8 × 12.8 m\t4\tSteel frame\t0\t12\t—\tdescription unavailable",
	"base:workshop\tWorkshop\tIndustry\tWood\tAvailable\tAvailable in the Wood age\t14,000\t6.4 × 6.4 m\t1\tTimber frame\t0\t4\t—\tdescription unavailable",
]
const DE_EXPECTED := [
	"# Baukatalog — 20 Baupläne · 7 verfügbar · 13 gesperrt",
	"ID\tName\tKategorie\tZeitalter\tStatus\tSperr-/Freigabegrund\tKosten\tGrundfläche\tGeschosse\tTragwerk\tBewohnerkapazität\tArbeitsplätze\tBeschreibung\tFehlend",
	"base:apartment\tWohnblock\tWohngebäude\tModerne\tGesperrt\tErfordert das Zeitalter Moderne\t110.000\t12,8 × 9,6 m\t4\tStahlbeton\t24\t0\t—\tBeschreibung nicht verfügbar",
	"base:bakery\tBäckerei\tGewerbe\tMauerwerk\tGesperrt\tErfordert das Zeitalter Mauerwerk\t20.000\t6,4 × 6,4 m\t1\tTragendes Ziegelmauerwerk\t0\t4\t—\tBeschreibung nicht verfügbar",
	"base:clinic\tKlinik\tGemeinwesen\tMauerwerk\tGesperrt\tErfordert das Zeitalter Mauerwerk\t30.000\t9,6 × 6,4 m\t2\tTragender Steinbau\t0\t4\t—\tBeschreibung nicht verfügbar",
	"base:cottage\tKate\tWohngebäude\tHolz\tVerfügbar\tVerfügbar im Zeitalter Holz\t12.000\t6,4 × 6,4 m\t1\tFachwerk\t4\t0\t—\tBeschreibung nicht verfügbar",
	"base:data_center\tRechenzentrum\tGewerbe\tInformation\tGesperrt\tErfordert das Zeitalter Information\t160.000\t12,8 × 9,6 m\t2\tStahlrahmen\t0\t12\t—\tBeschreibung nicht verfügbar",
	"base:factory\tFabrik\tGewerbe\tIndustrie\tGesperrt\tErfordert das Zeitalter Industrie\t72.000\t12,8 × 12,8 m\t2\tStahlbeton\t0\t12\t—\tBeschreibung nicht verfügbar",
	"base:farmhouse\tBauernhaus\tGewerbe\tHolz\tVerfügbar\tVerfügbar im Zeitalter Holz\t18.000\t9,6 × 9,6 m\t1\tFachwerk\t2\t4\t—\tBeschreibung nicht verfügbar",
	"base:hospital\tKrankenhaus\tGemeinwesen\tModerne\tGesperrt\tErfordert das Zeitalter Moderne\t130.000\t12,8 × 12,8 m\t3\tStahlbeton\t0\t8\t—\tBeschreibung nicht verfügbar",
	"base:longhouse\tLanghaus\tWohngebäude\tHolz\tVerfügbar\tVerfügbar im Zeitalter Holz\t22.000\t9,6 × 6,4 m\t2\tFachwerk\t6\t0\t—\tBeschreibung nicht verfügbar",
	"base:market\tMarkt\tGewerbe\tHolz\tVerfügbar\tVerfügbar im Zeitalter Holz\t16.000\t9,6 × 6,4 m\t1\tFachwerk\t0\t6\t—\tBeschreibung nicht verfügbar",
	"base:office\tBüro\tGewerbe\tModerne\tGesperrt\tErfordert das Zeitalter Moderne\t120.000\t12,8 × 12,8 m\t4\tStahlrahmen\t0\t16\t—\tBeschreibung nicht verfügbar",
	"base:sawmill\tSägewerk\tGewerbe\tHolz\tVerfügbar\tVerfügbar im Zeitalter Holz\t24.000\t12,8 × 9,6 m\t1\tFachwerk\t0\t6\t—\tBeschreibung nicht verfügbar",
	"base:school\tSchule\tGemeinwesen\tMauerwerk\tGesperrt\tErfordert das Zeitalter Mauerwerk\t36.000\t9,6 × 9,6 m\t2\tTragender Steinbau\t0\t4\t—\tBeschreibung nicht verfügbar",
	"base:stone_house\tSteinhaus\tWohngebäude\tMauerwerk\tGesperrt\tErfordert das Zeitalter Mauerwerk\t32.000\t6,4 × 6,4 m\t2\tTragender Steinbau\t8\t0\t—\tBeschreibung nicht verfügbar",
	"base:tenement\tMietshaus\tWohngebäude\tIndustrie\tGesperrt\tErfordert das Zeitalter Industrie\t60.000\t9,6 × 9,6 m\t3\tTragendes Ziegelmauerwerk\t16\t0\t—\tBeschreibung nicht verfügbar",
	"base:tent\tZelt\tWohngebäude\tHolz\tVerfügbar\tVerfügbar im Zeitalter Holz\t1.500\t3,2 × 3,2 m\t1\tUngeprüft\t1\t0\t—\tBeschreibung nicht verfügbar",
	"base:tower\tTurm\tWohngebäude\tInformation\tGesperrt\tErfordert das Zeitalter Information\t240.000\t12,8 × 12,8 m\t8\tVerbundkern\t32\t0\t—\tBeschreibung nicht verfügbar",
	"base:town_hall\tRathaus\tGemeinwesen\tMauerwerk\tGesperrt\tErfordert das Zeitalter Mauerwerk\t48.000\t12,8 × 9,6 m\t2\tTragender Steinbau\t0\t8\t—\tBeschreibung nicht verfügbar",
	"base:university\tUniversität\tGemeinwesen\tInformation\tGesperrt\tErfordert das Zeitalter Information\t180.000\t12,8 × 12,8 m\t4\tStahlrahmen\t0\t12\t—\tBeschreibung nicht verfügbar",
	"base:workshop\tWerkstatt\tGewerbe\tHolz\tVerfügbar\tVerfügbar im Zeitalter Holz\t14.000\t6,4 × 6,4 m\t1\tFachwerk\t0\t4\t—\tBeschreibung nicht verfügbar",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _row_dict(row: Array) -> Dictionary:
	var out := {}
	for col in COL_COUNT:
		out[col] = str(row[col])
	return out


func _rows_by_id(rows: Array) -> Dictionary:
	var out := {}
	for row in rows:
		out[str((row as Array)[COL_ID])] = row
	return out


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		var start := match.get_start()
		var raw := text.substr(cursor, start - cursor)
		for ch in raw:
			body += str(PSEUDO_ACCENTS.get(ch, ch))
		body += match.get_string()
		cursor = match.get_end()
	var tail := text.substr(cursor)
	for ch in tail:
		body += str(PSEUDO_ACCENTS.get(ch, ch))
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _a11y_bounded(snapshot: Dictionary, check_new: bool = true) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "filter_status", "sort_label",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_NAME_LIMIT or value.contains("!base."):
			return false
	if check_new:
		for field in ["copy", "export"]:
			var value := str(snapshot.get(field, ""))
			if value.length() > A11Y_NAME_LIMIT or value.contains("!base.") \
					or value.is_empty():
				return false
		for field in ["copy_desc", "export_desc"]:
			var value := str(snapshot.get(field, ""))
			if value.length() > A11Y_DESC_LIMIT or value.contains("!base.") \
					or value.is_empty():
				return false
	return true


func _world_checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.services_checksum()),
		str(core.utilities_checksum()),
		str(core.research_checksum()),
	]


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var filter_ok := true
	var sort_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	MenuSettings.apply_reduced_motion(true)
	var base := OS.get_user_data_dir().path_join("build_catalog_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var i18n = WorldI18n.new("en")
	var panel = BuildCatalog.new()
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	var default_dir := base.path_join("default")
	panel.set_export_dir(default_dir)
	var default_abs := ProjectSettings.globalize_path(
		default_dir.path_join("build_catalog.tsv"))
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and not panel.copy_button().visible
			and panel.copy_button().disabled
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.export_button().visible
			and panel.export_button().disabled,
		"ui.hidden_before_open"
	) and full_ok
	full_ok = _check(
		panel.export_filename() == "build_catalog.tsv"
			and panel.export_path() == default_dir.path_join("build_catalog.tsv")
			and panel.export_limits() == {"rows": 1024, "bytes": 1048576},
		"export.defaults"
	) and full_ok

	# --- closed refusals ----------------------------------------------------
	var closed_copy: Dictionary = panel.copy_catalog()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and panel.status_text() == "Catalog closed; nothing to copy."
			and panel.last_announcement_kind() == "copy",
		"empty.closed_copy"
	) and empty_ok
	var closed_export: Dictionary = panel.export_catalog(
		base.path_join("closed.tsv"))
	empty_ok = _check(
		not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text() == "Catalog closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv")),
		"empty.closed_export"
	) and empty_ok

	# --- fixture from real bridge state -------------------------------------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	MenuSettings.apply_reduced_motion(true)
	_world._add_road(180, 125, 200, 125)
	if not _check(_world._refresh_starter_order(), "world.fixture_order"):
		pass
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if cottage_index >= 0:
		_world._select_starter(cottage_index, false)
	var state: Dictionary = _world._build_catalog_state()
	var save_path: String = _world.save_path
	var save_existed := FileAccess.file_exists(save_path)
	var checks_before := _world_checksums(_world.core)
	var selected_before: String = str(_world.blueprint_info.get("id", ""))
	var path_before: String = str(_world.blueprint_path)
	var starter_index_before: int = _world.starter_index
	full_ok = _check(
		bool(state.get("ok", false))
			and (state.get("items", []) as Array).size() == 20
			and panel.open(state),
		"full.fixture_20"
	) and full_ok
	await get_tree().process_frame
	full_ok = _check(
		panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled
			and panel.focus_ring_style_ok(),
		"full.actions_visible"
	) and full_ok
	full_ok = _check(panel.export_columns() == EN_COLUMNS, "full.en_columns") and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 20, "full.row_count") and full_ok
	var export_ids: Array = []
	for row in rows:
		export_ids.append(str((row as Array)[COL_ID]))
	var sorted_ids: Array = export_ids.duplicate()
	sorted_ids.sort()
	full_ok = _check(export_ids == sorted_ids, "full.sorted_ids") and full_ok
	full_ok = _check(
		export_ids[0] == "base:apartment" and export_ids[19] == "base:workshop",
		"full.order_edges"
	) and full_ok
	var by_id := _rows_by_id(rows)
	var cottage_row: Array = by_id.get("base:cottage", [])
	full_ok = _check(
		cottage_row.size() == COL_COUNT
			and str(cottage_row[COL_NAME]) == "Cottage"
			and str(cottage_row[COL_CATEGORY]) == "Residential"
			and str(cottage_row[COL_AGE]) == "Wood"
			and str(cottage_row[COL_STATUS]) == "Available"
			and str(cottage_row[COL_REASON]) == "Available in the Wood age"
			and str(cottage_row[COL_COST]) == "12,000"
			and str(cottage_row[COL_FOOTPRINT]) == "6.4 × 6.4 m"
			and str(cottage_row[COL_STORIES]) == "1"
			and str(cottage_row[COL_STRUCTURE]) == "Timber frame"
			and str(cottage_row[COL_RESIDENTS]) == "4"
			and str(cottage_row[COL_JOBS]) == "0"
			and str(cottage_row[COL_DESCRIPTION]) == "—"
			and str(cottage_row[COL_MISSING]) == "description unavailable",
		"full.cottage_row"
	) and full_ok
	var stone_row: Array = by_id.get("base:stone_house", [])
	full_ok = _check(
		stone_row.size() == COL_COUNT
			and str(stone_row[COL_STATUS]) == "Locked"
			and str(stone_row[COL_REASON]) == "Requires the Masonry age"
			and str(stone_row[COL_COST]) == "32,000"
			and str(stone_row[COL_STRUCTURE]) == "Load-bearing stone",
		"full.stone_row"
	) and full_ok
	var tent_row: Array = by_id.get("base:tent", [])
	full_ok = _check(
		tent_row.size() == COL_COUNT
			and str(tent_row[COL_STRUCTURE]) == "Unchecked"
			and str(tent_row[COL_JOBS]) == "0"
			and str(tent_row[COL_MISSING]) == "description unavailable",
		"full.tent_row"
	) and full_ok
	var text_en: String = panel.export_text()
	var expected_en := "\n".join(EN_EXPECTED) + "\n"
	full_ok = _check(text_en == expected_en, "full.exact_en_tsv") and full_ok
	full_ok = _check(
		text_en.ends_with("\n") and not text_en.ends_with("\n\n")
			and not text_en.contains("\r")
			and text_en.count("\n") == 22,
		"full.lines_lf"
	) and full_ok

	# --- filter / search / sort / selection independence --------------------
	var copy_req: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_catalog()
	copy_ok = _check(panel.copy_requests() == copy_req + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and int(copy_result.get("rows", -1)) == 20
			and str(copy_result.get("text", "")) == text_en
			and not bool(copy_result.get("filtered", true))
			and panel.last_copied_text() == text_en
			and panel.last_copy_result().get("text", "") == text_en,
		"copy.exact"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless",
		"copy.headless"
	) and copy_ok
	copy_ok = _check(
		panel.status_text() == "Clipboard unavailable; 20 blueprints recorded."
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.live_region().modulate.a == 0.0
			and not FileAccess.file_exists(default_abs),
		"copy.status_live"
	) and copy_ok
	panel.set_category("residential", false)
	panel.set_search_text("cottage", false)
	panel.set_sort_mode("cost", false)
	filter_ok = _check(
		panel.row_count() < 20
			and panel.category_filter() == "residential"
			and panel.search_text() == "cottage"
			and panel.sort_mode() == "cost",
		"filter.applied"
	) and filter_ok
	filter_ok = _check(
		panel.export_rows() == rows and panel.export_text() == text_en,
		"filter.rows_independent"
	) and filter_ok
	var filtered_copy: Dictionary = panel.copy_catalog()
	filter_ok = _check(
		bool(filtered_copy.get("ok", false))
			and str(filtered_copy.get("text", "")) == text_en
			and int(filtered_copy.get("rows", -1)) == 20
			and panel.selected_id() == "base:cottage",
		"filter.copy_full"
	) and filter_ok
	panel.set_sort_mode("name", false)
	sort_ok = _check(
		panel.sort_mode() == "name" and panel.export_text() == text_en
			and panel.export_rows() == rows,
		"sort.name_independent"
	) and sort_ok
	panel.set_sort_mode("age", false)
	sort_ok = _check(
		panel.sort_mode() == "age" and panel.export_text() == text_en,
		"sort.age_independent"
	) and sort_ok
	panel.set_sort_mode("default", false)
	panel.clear_filters(false)
	sort_ok = _check(
		panel.row_count() == 20 and panel.export_text() == text_en
			and panel.selected_id() == "base:cottage",
		"sort.restored"
	) and sort_ok
	# Payload order independence.
	var reversed_state: Dictionary = state.duplicate(true)
	(reversed_state["items"] as Array).reverse()
	reversed_state["selected_id"] = "base:tent"
	panel.close()
	panel.open(reversed_state)
	await get_tree().process_frame
	sort_ok = _check(
		panel.export_text() == text_en and panel.export_rows() == rows
			and panel.selected_id() == "base:tent",
		"sort.payload_order"
	) and sort_ok
	panel.close()
	panel.open(state)
	await get_tree().process_frame

	# --- export atomic, overwrite, dir targets, default, failure ------------
	var target := base.path_join("out").path_join("build_catalog.tsv")
	var export_req: int = panel.export_requests()
	var exported: Dictionary = panel.export_catalog(target)
	export_ok = _check(panel.export_requests() == export_req + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 20
			and int(exported.get("bytes", -1)) == text_en.to_utf8_buffer().size()
			and str(exported.get("path", "")) == ProjectSettings.globalize_path(target)
			and str(exported.get("text", "")) == text_en
			and panel.last_exported_text() == text_en
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.last_export_result().get("text", "") == text_en,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp")
			and panel.status_text() == "Exported 20 blueprints to build_catalog.tsv."
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement() == panel.status_text(),
		"export.file_status"
	) and export_ok
	_write_text(target, "OLD CONTENT\n")
	var overwritten: Dictionary = panel.export_catalog(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_catalog(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", "")) == dir_target.path_join("build_catalog.tsv")
			and FileAccess.get_file_as_string(dir_target.path_join("build_catalog.tsv")) == text_en,
		"export.dir_target"
	) and export_ok
	var slash_result: Dictionary = panel.export_catalog(dir_target + "/")
	export_ok = _check(
		bool(slash_result.get("ok", false))
			and str(slash_result.get("file", "")) == dir_target.path_join("build_catalog.tsv"),
		"export.dir_slash"
	) and export_ok
	var default_result: Dictionary = panel.export_catalog()
	export_ok = _check(
		bool(default_result.get("ok", false))
			and FileAccess.file_exists(default_abs)
			and FileAccess.get_file_as_string(default_abs) == text_en
			and str(default_result.get("file", "")) == default_dir.path_join("build_catalog.tsv"),
		"export.default_path"
	) and export_ok
	var blocker := base.path_join("blocker")
	_write_text(blocker, "x")
	var fail_target := blocker.path_join("build_catalog.tsv")
	var failed: Dictionary = panel.export_catalog(fail_target)
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(fail_target)
			and not FileAccess.file_exists(fail_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_en,
		"export.failure_cleanup"
	) and export_ok
	var invalid_target := blocker.path_join("nested").path_join("build_catalog.tsv")
	var invalid: Dictionary = panel.export_catalog(invalid_target)
	export_ok = _check(
		str(invalid.get("status", "")) == "failed"
			and str(invalid.get("error", "")) == "mkdir_failed"
			and not FileAccess.file_exists(invalid_target)
			and not FileAccess.file_exists(invalid_target + ".tmp"),
		"export.invalid_dir"
	) and export_ok

	# --- escaping -----------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("Quote \"q\"\ttab\nline")
				== "\"Quote \"\"q\"\"\ttab\nline\""
			and panel.tsv_escape("a\rb") == "\"a\rb\"",
		"escape.fields"
	) and escape_ok
	escape_ok = _check(
		panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
			== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.table"
	) and escape_ok
	var escape_state := {
		"ok": true, "age": "wood", "selected_id": "",
		"items": [{
			"id": "test:escape",
			"name": "A\tB \"q\"\r\nC",
			"category": "residential",
			"age": "wood",
			"available": true,
			"material_cost": 10.0,
			"footprint": [3.2, 4.8],
			"stories": 1,
			"system": "timber_frame",
			"resident_capacity": 2,
			"job_slots": 1,
			"description": "Line1\nLine2\t\"quoted\"\rEnd",
		}],
	}
	panel.close()
	panel.open(escape_state)
	await get_tree().process_frame
	var escape_text: String = panel.export_text()
	var escaped_name: String = panel.tsv_escape("A\tB \"q\"\r\nC")
	var escaped_desc: String = panel.tsv_escape("Line1\nLine2\t\"quoted\"\rEnd")
	escape_ok = _check(
		escaped_name.contains("\"\"") and escaped_name.contains("\t")
			and escape_text.contains("\t%s\t" % escaped_name)
			and escape_text.contains("\t%s\t" % escaped_desc)
			and not escape_text.contains("!base."),
		"escape.roundtrip"
	) and escape_ok
	panel.close()

	# --- absent / invalid / non-finite / negative fields --------------------
	var absent_state := {
		"ok": true, "age": "wood", "selected_id": "",
		"items": [
			{"id": "test:missing"},
			{
				"id": "test:bad",
				"name": 123, "category": "", "age": 5, "available": "yes",
				"material_cost": -5, "footprint": [1.0], "stories": -1,
				"system": true, "resident_capacity": 4.5, "job_slots": "4",
				"description": "   ",
			},
			{
				"id": "test:nonfinite", "name": "NonFinite", "category": "industry",
				"age": "wood", "available": false, "material_cost": INF,
				"footprint": [NAN, 2.0], "stories": 2, "system": "steel_frame",
				"resident_capacity": NAN, "job_slots": -2, "description": "ok",
			},
			{
				"id": "test:zero", "name": "Zero", "category": "industry",
				"age": "wood", "available": true, "material_cost": 0.0,
				"footprint": [0.0, 0.0], "stories": 0, "system": "unchecked",
				"resident_capacity": 0, "job_slots": 0,
			},
			"not-a-record",
			{"id": ""},
			{"id": 42, "name": "Bad Id"},
			{"name": "No Id"},
		],
	}
	panel.open(absent_state)
	await get_tree().process_frame
	var absent_rows: Array = panel.export_rows()
	absent_ok = _check(absent_rows.size() == 4, "absent.row_count_skips_junk") and absent_ok
	var absent_by_id := _rows_by_id(absent_rows)
	if absent_ok and absent_rows.size() == 4:
		var missing_row: Array = absent_by_id["test:missing"]
		absent_ok = _check(
			str(missing_row[COL_NAME]) == "—"
				and str(missing_row[COL_CATEGORY]) == "—"
				and str(missing_row[COL_AGE]) == "—"
				and str(missing_row[COL_STATUS]) == "—"
				and str(missing_row[COL_REASON]) == "—"
				and str(missing_row[COL_COST]) == "—"
				and str(missing_row[COL_FOOTPRINT]) == "—"
				and str(missing_row[COL_STORIES]) == "—"
				and str(missing_row[COL_STRUCTURE]) == "—"
				and str(missing_row[COL_RESIDENTS]) == "—"
				and str(missing_row[COL_JOBS]) == "—"
				and str(missing_row[COL_DESCRIPTION]) == "—"
				and str(missing_row[COL_MISSING]).contains("name unavailable")
				and str(missing_row[COL_MISSING]).contains("category unavailable")
				and str(missing_row[COL_MISSING]).contains("age unavailable")
				and str(missing_row[COL_MISSING]).contains("availability unavailable")
				and str(missing_row[COL_MISSING]).contains("cost unavailable")
				and str(missing_row[COL_MISSING]).contains("footprint unavailable")
				and str(missing_row[COL_MISSING]).contains("stories unavailable")
				and str(missing_row[COL_MISSING]).contains("structure unavailable")
				and str(missing_row[COL_MISSING]).contains("resident capacity unavailable")
				and str(missing_row[COL_MISSING]).contains("job slots unavailable")
				and str(missing_row[COL_MISSING]).contains("description unavailable"),
			"absent.all_dash_reasons"
		) and absent_ok
		var bad_row: Array = absent_by_id["test:bad"]
		absent_ok = _check(
			str(bad_row[COL_NAME]) == "—"
				and str(bad_row[COL_CATEGORY]) == "—"
				and str(bad_row[COL_AGE]) == "—"
				and str(bad_row[COL_STATUS]) == "—"
				and str(bad_row[COL_COST]) == "—"
				and str(bad_row[COL_FOOTPRINT]) == "—"
				and str(bad_row[COL_STORIES]) == "—"
				and str(bad_row[COL_STRUCTURE]) == "—"
				and str(bad_row[COL_RESIDENTS]) == "—"
				and str(bad_row[COL_JOBS]) == "—"
				and str(bad_row[COL_DESCRIPTION]) == "—"
				and str(bad_row[COL_MISSING]).contains("name unavailable")
				and str(bad_row[COL_MISSING]).contains("job slots unavailable")
				and not str(bad_row).contains("\t0\t"),
			"absent.wrong_type_negative"
		) and absent_ok
		var nf_row: Array = absent_by_id["test:nonfinite"]
		absent_ok = _check(
			str(nf_row[COL_COST]) == "—"
				and str(nf_row[COL_FOOTPRINT]) == "—"
				and str(nf_row[COL_RESIDENTS]) == "—"
				and str(nf_row[COL_JOBS]) == "—"
				and str(nf_row[COL_MISSING]).contains("cost unavailable")
				and str(nf_row[COL_MISSING]).contains("footprint unavailable")
				and str(nf_row[COL_MISSING]).contains("resident capacity unavailable"),
			"absent.nonfinite_negative"
		) and absent_ok
		var zero_row: Array = absent_by_id["test:zero"]
		absent_ok = _check(
			str(zero_row[COL_COST]) == "0"
				and str(zero_row[COL_FOOTPRINT]) == "0 × 0 m"
				and str(zero_row[COL_STORIES]) == "0"
				and str(zero_row[COL_RESIDENTS]) == "0"
				and str(zero_row[COL_JOBS]) == "0"
				and str(zero_row[COL_DESCRIPTION]) == "—"
				and str(zero_row[COL_MISSING]) == "description unavailable",
			"absent.genuine_zero_kept"
		) and absent_ok
	panel.close()
	panel.open({"ok": true, "items": [{"id": ""}, {"name": "No Id"}, "junk"]})
	await get_tree().process_frame
	absent_ok = _check(
		panel.export_rows().is_empty() and panel.export_text() == ""
			and not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"absent.no_fabricated_rows"
	) and absent_ok
	panel.close()

	# --- empty / unavailable / hidden refusals ------------------------------
	panel.open(state)
	await get_tree().process_frame
	panel.export_catalog(target)
	panel.close()
	panel.open({"ok": false, "error_code": "bridge_test"})
	await get_tree().process_frame
	empty_ok = _check(
		not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled
			and panel.export_rows().is_empty() and panel.export_text() == "",
		"empty.unavailable_buttons_hidden"
	) and empty_ok
	var unavailable_copy: Dictionary = panel.copy_catalog()
	empty_ok = _check(
		not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "bridge_test"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and panel.status_text() == "Catalog unavailable; nothing to copy.",
		"empty.unavailable_copy"
	) and empty_ok
	var unavailable_export: Dictionary = panel.export_catalog(base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "bridge_test"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text() == "Catalog unavailable; nothing to export."
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"empty.unavailable_export"
	) and empty_ok
	panel.close()
	panel.open({"ok": true, "items": [], "age": "wood", "selected_id": ""})
	await get_tree().process_frame
	var empty_copy: Dictionary = panel.copy_catalog()
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and panel.status_text() == "No blueprints to copy."
			and not panel.focus_copy(),
		"empty.open_copy"
	) and empty_ok
	var empty_export: Dictionary = panel.export_catalog(base.path_join("empty.tsv"))
	empty_ok = _check(
		not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text() == "No blueprints to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty.open_export"
	) and empty_ok
	panel.close()
	panel.open(state)
	await get_tree().process_frame
	panel.visible = false
	var hidden_copy: Dictionary = panel.copy_catalog()
	var hidden_export: Dictionary = panel.export_catalog(base.path_join("hidden.tsv"))
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_copy.get("text", "x")).is_empty()
			and str(hidden_export.get("status", "")) == "hidden"
			and not FileAccess.file_exists(base.path_join("hidden.tsv"))
			and panel.status_text() == "Catalog hidden; nothing to export.",
		"empty.hidden_refusal"
	) and empty_ok
	panel.visible = true
	await get_tree().process_frame

	# --- bounds -------------------------------------------------------------
	panel.set_export_bounds(5, 0)
	var row_bounded: Dictionary = panel.export_catalog(target)
	bounds_ok = _check(
		str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and panel.status_text() == "Catalog too large to export."
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.rows_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_catalog(target)
	bounds_ok = _check(
		str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.bytes_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits() == {"rows": 1024, "bytes": 1048576}
			and panel.export_within_bounds(),
		"bounds.restore"
	) and bounds_ok
	var many_items: Array = []
	for index in 1025:
		many_items.append({
			"id": "local:%04d" % index,
			"name": "Item %d" % index,
			"category": "residential",
			"age": "wood",
			"available": true,
			"material_cost": 10.0,
			"footprint": [3.2, 3.2],
			"stories": 1,
			"system": "timber_frame",
			"resident_capacity": 1,
			"job_slots": 0,
		})
	panel.close()
	panel.open({"ok": true, "age": "wood", "selected_id": "", "items": many_items})
	await get_tree().process_frame
	var many_export: Dictionary = panel.export_catalog(base.path_join("many.tsv"))
	bounds_ok = _check(
		str(many_export.get("status", "")) == "too_large"
			and int(many_export.get("rows", -1)) == 1025
			and not FileAccess.file_exists(base.path_join("many.tsv")),
		"bounds.default_1024_rows"
	) and bounds_ok
	panel.close()
	var huge_state := {
		"ok": true, "age": "wood", "selected_id": "",
		"items": [{
			"id": "big:item", "name": "x".repeat(1100000),
			"category": "residential", "age": "wood", "available": true,
			"material_cost": 10.0, "footprint": [3.2, 3.2], "stories": 1,
			"system": "timber_frame", "resident_capacity": 1, "job_slots": 0,
		}],
	}
	panel.open(huge_state)
	await get_tree().process_frame
	var huge_export: Dictionary = panel.export_catalog(base.path_join("huge.tsv"))
	bounds_ok = _check(
		str(huge_export.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("huge.tsv")),
		"bounds.default_1mib"
	) and bounds_ok
	panel.close()
	panel.open(state)
	await get_tree().process_frame

	# --- focus / keyboard / click / Ctrl+C / ring ---------------------------
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy"
		and panel.has_action_focus() and panel.focus_owner_path() != "",
		"focus.copy") and focus_ok
	var snap_en: Dictionary = panel.accessibility_snapshot()
	focus_ok = _check(
		str(snap_en.get("copy", "")) == "Copy"
			and str(snap_en.get("export", "")) == "Export TSV"
			and not str(snap_en.get("copy_desc", "")).is_empty()
			and not str(snap_en.get("export_desc", "")).is_empty()
			and bool(snap_en.get("copy_visible", false))
			and bool(snap_en.get("export_visible", false))
			and bool(snap_en.get("copy_enabled", false))
			and bool(snap_en.get("export_enabled", false))
			and _a11y_bounded(snap_en),
		"focus.a11y_snapshot"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_pair"
	) and pad_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.arrows_pair"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copy"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"focus.space_copy"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"focus.a_copy"
	) and focus_ok
	focus_ok = _check(panel.focus_export() and panel.focused_action() == "export",
		"focus.export") and focus_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1,
		"focus.enter_export"
	) and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_export"
	) and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.export_requests() == export_req + 1,
		"focus.a_export"
	) and focus_ok
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(panel.export_requests() == export_req + 1, "focus.click_export") and focus_ok
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1, "focus.click_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c_action"
	) and focus_ok
	# Typed text in the search field never triggers actions; Ctrl+C still copies.
	focus_ok = _check(panel._focus_search(false), "focus.search") and focus_ok
	copy_req = panel.copy_requests()
	export_req = panel.export_requests()
	focus_ok = _check(
		not panel.handle_key(KEY_C)
			and not panel.handle_key(KEY_A)
			and not panel.handle_key(KEY_SPACE)
			and not panel.handle_key(KEY_B)
			and panel.copy_requests() == copy_req
			and panel.export_requests() == export_req
			and panel.focused_kind() == "search",
		"focus.search_typed_no_action"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"focus.search_ctrl_c_copies"
	) and focus_ok
	# Preserve filter/search/sort/rows/Close Tab ring and add actions at Close.
	panel.clear_filters(false)
	panel._focus_row("base:cottage", false)
	focus_ok = _check(panel.handle_key(KEY_END) and panel.focused_kind() == "row",
		"focus.end") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_TAB) and panel.focused_kind() == "close",
		"focus.tab_close") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_TAB) and panel.focused_kind() == "search",
		"focus.tab_search_preserved") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_TAB, true, false) and panel.focused_kind() == "close",
		"focus.shift_tab_close") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_LEFT) and panel.focused_action() == "export",
		"focus.close_left_export") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.export_left_copy") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export",
		"focus.copy_right_export") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_RIGHT) and panel.focused_kind() == "close",
		"focus.export_right_close") and focus_ok
	focus_ok = _check(
		panel._focus_export(false) and panel.handle_pad("ui_up")
			and panel.focused_kind() == "row"
			and panel.focused_id() == "base:university",
		"focus.action_up_last_row"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_kind() == "row"
			and panel.focused_id() == "base:cottage",
		"focus.action_down_first_row"
	) and focus_ok
	focus_ok = _check(
		panel._focus_row("base:cottage", false)
			and panel.handle_key(KEY_C, false, true) and panel.focused_kind() == "row"
			and panel.focused_id() == "base:cottage",
		"focus.row_ctrl_c_copy"
	) and focus_ok
	focus_ok = _check(
		panel.selected_id() == "base:cottage" and panel.row_selected("base:cottage"),
		"focus.selection_unchanged"
	) and focus_ok

	# --- pad through real world + photo hide/refusal ------------------------
	var world_panel = _world.build_catalog
	pad_ok = _check(world_panel != null, "world.panel") and pad_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var world_target := base.path_join("world").path_join("build_catalog.tsv")
		_world._build_pad.grab_focus()
		_world._unhandled_input(_key(KEY_B, true))
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.is_open()
				and world_panel.copy_button().visible
				and not world_panel.copy_button().disabled
				and world_panel.export_button().visible
				and not world_panel.export_button().disabled,
			"world.open_actions"
		) and pad_ok
		pad_ok = _check(world_panel.focus_copy(), "world.focus_copy") and pad_ok
		var wcopy: int = world_panel.copy_requests()
		_world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == wcopy + 1
				and world_panel.last_copied_text() == text_en
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		_world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.focused_action() == "export",
			"world.key_right_export") and pad_ok
		var wexport: int = world_panel.export_requests()
		_world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(
			world_panel.export_requests() == wexport + 1
				and FileAccess.get_file_as_string(world_target) == world_panel.export_text(),
			"world.enter_export"
		) and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_left_copy"
		) and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "export",
			"world.pad_right_export"
		) and pad_ok
		wcopy = world_panel.copy_requests()
		pad_ok = _check(
			_world._dispatch_gamepad("ui_left")
				and _world._dispatch_gamepad("ui_accept")
				and world_panel.copy_requests() == wcopy + 1,
			"world.pad_accept_copy"
		) and pad_ok
		pad_ok = _check(
			_world._dispatch_gamepad("ui_up")
				and world_panel.focused_kind() == "row",
			"world.pad_up_to_row"
		) and pad_ok
		# Photo mode closes/hides and direct API refuses.
		world_panel.focus_copy()
		pad_ok = _check(
			_world._enter_photo_mode()
				and not world_panel.is_open()
				and not world_panel.is_visible_in_tree(),
			"world.photo_hidden"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_catalog()
		var photo_export: Dictionary = world_panel.export_catalog(
			base.path_join("photo.tsv"))
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty()
				and str(photo_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(base.path_join("photo.tsv")),
			"world.photo_refuses"
		) and pad_ok
		pad_ok = _check(
			_world._exit_photo_mode() and world_panel.visible
				and not world_panel.is_open(),
			"world.photo_restored"
		) and pad_ok
		_world._unhandled_input(_key(KEY_B, true))
		await get_tree().process_frame
		pad_ok = _check(world_panel.is_open(), "world.reopen") and pad_ok
		pad_ok = _check(
			world_panel.handle_key(KEY_ESCAPE) and not world_panel.is_open()
				and not world_panel.copy_button().is_visible_in_tree(),
			"world.esc_close_hides"
		) and pad_ok

	# --- EN/DE exact output, labels, status, a11y, keys ---------------------
	panel.close()
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.open(state)
	await get_tree().process_frame
	var en_copy_status := ""
	panel.copy_catalog()
	en_copy_status = panel.status_text()
	panel.export_catalog(target)
	var en_export_status := panel.status_text()
	i18n_ok = _check(
		panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV"
			and panel.export_columns() == EN_COLUMNS
			and panel.export_text() == "\n".join(EN_EXPECTED) + "\n"
			and en_copy_status.contains("Clipboard unavailable")
			and en_export_status.contains("Exported 20 blueprints"),
		"i18n.en"
	) and i18n_ok
	panel.close()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.open(state)
	await get_tree().process_frame
	var de_columns: Array = panel.export_columns()
	var de_text: String = panel.export_text()
	var de_expected := "\n".join(DE_EXPECTED) + "\n"
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and de_columns == DE_COLUMNS
			and de_columns != EN_COLUMNS
			and de_text == de_expected
			and de_text.contains("Baukatalog — 20 Baupläne · 7 verfügbar · 13 gesperrt")
			and de_text.contains("Sperr-/Freigabegrund")
			and de_text.contains("Beschreibung nicht verfügbar")
			and not de_text.contains("!base."),
		"i18n.de_exact_tsv"
	) and i18n_ok
	panel.copy_catalog()
	var de_copy_status: String = panel.status_text()
	panel.export_catalog(target)
	var de_export_status: String = panel.status_text()
	var snap_de: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Baupläne")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base."),
		"i18n.de_status"
	) and i18n_ok
	i18n_ok = _check(
		str(snap_de.get("copy", "")) == "Kopieren"
			and str(snap_de.get("export", "")) == "TSV exportieren"
			and str(snap_de.get("copy_desc", "")) != str(snap_en.get("copy_desc", ""))
			and str(snap_de.get("export_desc", "")) != str(snap_en.get("export_desc", ""))
			and _a11y_bounded(snap_de)
			and de_copy_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"i18n.de_a11y"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in EXPORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!")
				and _placeholders(raw_en) == _placeholders(raw_de),
			"i18n.key_%s" % key
		) and i18n_ok
	for key in [
		"base.ui.build_catalog.copy_button",
		"base.ui.build_catalog.export_button",
		"base.ui.build_catalog.export.summary",
		"base.ui.build_catalog.export.column.reason",
		"base.ui.build_catalog.copy_clipboard_unavailable",
		"base.ui.build_catalog.exported",
	]:
		i18n_ok = _check(
			str(en_table.raw(key, "en")) != str(de_table.raw(key, "de")),
			"i18n.differs_%s" % key
		) and i18n_ok
	# Pseudo-expanded bounds.
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.build_catalog."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.close()
	panel.open(state)
	await get_tree().process_frame
	var snap_pseudo: Dictionary = panel.accessibility_snapshot()
	panel.copy_catalog()
	var pseudo_status: String = panel.status_text()
	panel.export_catalog(target)
	var pseudo_text: String = panel.export_text()
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and not panel.copy_button().text.contains("!base."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		_a11y_bounded(snap_pseudo)
			and pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and str(snap_pseudo.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(snap_pseudo.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(snap_pseudo.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(snap_pseudo.get("export_desc", "")).length() <= A11Y_DESC_LIMIT
			and not pseudo_status.contains("!base.")
			and not pseudo_text.contains("!base."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		FileAccess.get_file_as_string(target) == pseudo_text
			and panel.last_copied_text() == pseudo_text,
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.close()

	# --- readonly: selection, checksums, save, determinism ------------------
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	var checks_after := _world_checksums(_world.core)
	readonly_ok = _check(
		checks_after == checks_before
			and str(_world.blueprint_info.get("id", "")) == selected_before
			and str(_world.blueprint_path) == path_before
			and _world.starter_index == starter_index_before
			and FileAccess.file_exists(save_path) == save_existed,
		"readonly.world_selection_checksums"
	) and readonly_ok
	var save_dir := base.path_join("save")
	DirAccess.make_dir_recursive_absolute(save_dir)
	var save_one := save_dir.path_join("before.json")
	var save_two := save_dir.path_join("after.json")
	var saved_one: Dictionary = _world.core.world_save(save_one)
	readonly_ok = _check(bool(saved_one.get("ok", false)), "readonly.save_before") and readonly_ok
	var bytes_one := FileAccess.get_file_as_string(save_one)
	var saved_two: Dictionary = _world.core.world_save(save_two)
	readonly_ok = _check(
		bool(saved_two.get("ok", false))
			and bytes_one == FileAccess.get_file_as_string(save_two)
			and _world_checksums(_world.core) == checks_before,
		"readonly.save_bytes"
	) and readonly_ok
	panel.open(state)
	await get_tree().process_frame
	var text_before_repeat := panel.export_text()
	for _index in 4:
		panel.copy_catalog()
		panel.export_catalog(target)
	readonly_ok = _check(
		panel.export_text() == text_before_repeat
			and FileAccess.get_file_as_string(target) == text_before_repeat
			and panel.selected_id() == "base:cottage"
			and panel.select_requests() == 0
			and _world_checksums(_world.core) == checks_before,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	_world.queue_free()
	await get_tree().process_frame
	_remove_tree(base)
	_report({
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"filter": filter_ok, "sort": sort_ok, "escape": escape_ok,
		"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok,
		"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
		"readonly": readonly_ok,
	})


func _placeholders(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var found: Array = []
	for match in re.search_all(text):
		found.append(match.get_string())
	found.sort()
	return ",".join(found)


func _report(flags: Dictionary) -> void:
	if _failures.is_empty():
		var all_ok := true
		for key in flags.keys():
			if not bool(flags[key]):
				all_ok = false
		if all_ok:
			print(
				"BUILD_CATALOG_EXPORT status=ok checks=%d copy=1 export=1 full=1 filter=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
				% _checks
			)
			get_tree().quit(0)
			return
		_failures.append("flag_false")
	for failure in _failures:
		printerr("BUILD_CATALOG_EXPORT_FAIL %s" % failure)
	print("BUILD_CATALOG_EXPORT status=failed checks=%d" % _checks)
	get_tree().quit(1)
