extends Control

## Headless contract for F1 Service staffing Copy / Export TSV.
## Covers the full modeled payload independent of the per-kind site-line cap,
## sort/filter, and payload order; deterministic kind-then-placement-id site
## order; localized schema columns; TSV escaping; absent/non-finite fields
## with localized reasons; atomic export/overwrite/directory target; empty,
## closed, unavailable, oversized, and IO-failure refusals; focusable
## Copy/Export actions, focus restore, keyboard Ctrl+C/Enter/Space/A and
## Left/Right, pad routing; photo-mode hiding; EN/DE/pseudo labels and bounded
## a11y; and unchanged panel/world/save state.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const ServiceStaffingPanel = preload("res://service_staffing_panel.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.service_staffing.copy",
	"base.ui.service_staffing.copy_desc",
	"base.ui.service_staffing.export",
	"base.ui.service_staffing.export_desc",
	"base.ui.service_staffing.copied",
	"base.ui.service_staffing.copy_clipboard_unavailable",
	"base.ui.service_staffing.copy_empty",
	"base.ui.service_staffing.copy_unavailable",
	"base.ui.service_staffing.copy_closed",
	"base.ui.service_staffing.exported",
	"base.ui.service_staffing.export_empty",
	"base.ui.service_staffing.export_unavailable",
	"base.ui.service_staffing.export_closed",
	"base.ui.service_staffing.export_too_large",
	"base.ui.service_staffing.export_failed",
	"base.ui.service_staffing.export.summary",
	"base.ui.service_staffing.export.type.kind",
	"base.ui.service_staffing.export.type.site",
	"base.ui.service_staffing.export.yes",
	"base.ui.service_staffing.export.no",
	"base.ui.service_staffing.export.column.type",
	"base.ui.service_staffing.export.column.kind",
	"base.ui.service_staffing.export.column.status",
	"base.ui.service_staffing.export.column.required_staff",
	"base.ui.service_staffing.export.column.assigned_staff",
	"base.ui.service_staffing.export.column.supply",
	"base.ui.service_staffing.export.column.uncovered",
	"base.ui.service_staffing.export.column.placement_id",
	"base.ui.service_staffing.export.column.name",
	"base.ui.service_staffing.export.column.tier",
	"base.ui.service_staffing.export.column.operational",
	"base.ui.service_staffing.export.column.build_days",
	"base.ui.service_staffing.export.column.reason",
	"base.ui.service_staffing.export.column.missing",
	"base.ui.service_staffing.export.missing.kind",
	"base.ui.service_staffing.export.missing.status",
	"base.ui.service_staffing.export.missing.required_staff",
	"base.ui.service_staffing.export.missing.assigned_staff",
	"base.ui.service_staffing.export.missing.supply",
	"base.ui.service_staffing.export.missing.uncovered_buildings",
	"base.ui.service_staffing.export.missing.placement_id",
	"base.ui.service_staffing.export.missing.name",
	"base.ui.service_staffing.export.missing.tier",
	"base.ui.service_staffing.export.missing.operational",
	"base.ui.service_staffing.export.missing.build_days_remaining",
	"base.ui.service_staffing.export.missing.reason",
]

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _tricky_name() -> String:
	return "Tricky \"Tab\"\tSite\nLine\\Slash"


func _site(
	kind: String,
	placement_id: int,
	tier: String,
	operational: bool,
	required_staff,
	assigned_staff: int,
	status: String,
	reason: String,
	build_days_remaining,
	extra: Dictionary = {}
) -> Dictionary:
	var site := {
		"placement_id": placement_id,
		"kind": kind,
		"tier": tier,
		"operational": operational,
		"required_staff": required_staff,
		"assigned_staff": assigned_staff,
		"ratio": 0.0,
		"status": status,
		"reason": reason,
		"build_days_remaining": build_days_remaining,
	}
	for key in extra:
		site[key] = extra[key]
	return site


func _payload(reversed: bool = false) -> Dictionary:
	var kinds: Array = [
		{
			"kind": "school", "available": true, "sites": 20, "operational": 19,
			"incomplete": 1, "required_staff": 38, "assigned_staff": 38,
			"ratio": 1.0, "status": "staffed", "reason": "",
			"supply": 1.0, "coverage": 1.0, "demand": 20.0,
			"capacity": 240.0, "covered_buildings": 19,
			"uncovered_buildings": 1,
		},
		{
			"kind": "clinic", "available": true, "sites": 2, "operational": 2,
			"incomplete": 0, "required_staff": 6, "assigned_staff": 2,
			"ratio": 1.0 / 3.0, "status": "short", "reason": "understaffed",
			"supply": 0.5, "coverage": 0.4, "demand": 5.0,
			"capacity": 120.0, "covered_buildings": 1,
			"uncovered_buildings": 2,
		},
		{
			"kind": "fire", "available": true, "sites": 1, "operational": 0,
			"incomplete": 1, "required_staff": 0, "assigned_staff": 0,
			"ratio": 0.0, "status": "incomplete", "reason": "site_building",
			"supply": 0.0, "coverage": 0.0, "demand": 1.0,
			"capacity": 0.0, "covered_buildings": 0,
			"uncovered_buildings": 0,
		},
		{
			"kind": "police", "available": true, "sites": 1, "operational": 1,
			"incomplete": 0, "assigned_staff": 0, "ratio": 0.0,
			"status": "empty", "reason": "no_workers",
			"coverage": 0.0, "demand": 2.0, "capacity": 20.0,
			"covered_buildings": 0, "uncovered_buildings": 3,
		},
	]
	var sites: Array = []
	for offset in 20:
		var placement_id := 100 + offset
		var staffed := offset % 2 == 0
		var incomplete := offset == 19
		var school_site := _site(
			"school", placement_id,
			"advanced" if incomplete else ("basic" if staffed else "improved"),
			not incomplete,
			4 if incomplete else 2,
			0 if incomplete else (2 if staffed else 1),
			"incomplete" if incomplete else ("staffed" if staffed else "short"),
			"site_building" if incomplete
				else ("" if staffed else "understaffed"),
			1.5 if incomplete else 0.0
		)
		sites.append(school_site)
	sites.append(_site(
		"clinic", 7, "", true, NAN, 1, "short", "understaffed", NAN))
	sites.append(_site(
		"clinic", 3, "improved", true, 3, 1, "short", "understaffed", 0.0,
		{"name": _tricky_name()}))
	sites.append(_site(
		"fire", 42, "basic", false, 4, 0, "incomplete", "site_building", 2.5))
	sites.append(_site(
		"police", 5, "basic", true, 2, 0, "empty", "no_workers", 0.0))
	if reversed:
		kinds.reverse()
		sites.reverse()
	return {
		"ok": true,
		"seed": SEED,
		"open": true,
		"workers_available": true,
		"available": true,
		"reason": "ok",
		"population": 12,
		"city_workers": 5,
		"counts": {
			"sites": 24,
			"operational": 22,
			"incomplete": 1,
			"required_staff": 49,
			"assigned_staff": 41,
			"staffed_kinds": 1,
			"short_kinds": 1,
			"empty_kinds": 1,
			"uncovered_buildings": 6,
			"shortage_kinds": ["clinic", "police"],
		},
		"kinds": kinds,
		"sites": sites,
		"checksum": "0000000000000000",
	}


func _kind_rows(rows: Array) -> Array:
	var result: Array = []
	for row in rows:
		var cells: Array = row
		if str(cells[0]) == "Kind":
			result.append(cells)
	return result


func _site_rows(rows: Array) -> Array:
	var result: Array = []
	for row in rows:
		var cells: Array = row
		if str(cells[0]) == "Site":
			result.append(cells)
	return result


func _site_row(rows: Array, placement_id: String) -> Array:
	for row in _site_rows(rows):
		var cells: Array = row
		if str(cells[7]) == placement_id:
			return cells
	return []


func _site_ids(rows: Array) -> Array:
	var ids: Array = []
	for row in _site_rows(rows):
		ids.append(str((row as Array)[7]))
	return ids


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var order_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	var panel = ServiceStaffingPanel.new()
	panel.name = "ServiceStaffingExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join(
		"service_staffing_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- UI defaults / bare refusal before any payload ----------------------
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.actions_visible(),
		"ui.actions_built"
	) and full_ok
	export_ok = _check(
		panel.export_filename() == "service_staffing.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("service_staffing.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var bare = ServiceStaffingPanel.new()
	bare.configure(i18n)
	bare.set_export_dir(base.path_join("bare"))
	var bare_copy: Dictionary = bare.copy_staffing()
	var bare_export: Dictionary = bare.export_staffing()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "unavailable"
			and str(bare_copy.get("text", "x")).is_empty()
			and not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "unavailable"
			and not bool(bare_export.get("written", true))
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(base.path_join("bare"))),
		"empty.bare_unavailable"
	) and empty_ok
	bare.free()

	# --- full modeled fixture: schema, order, escaping, absent fields --------
	var payload := _payload()
	var state_before := JSON.stringify(panel.refresh(payload))
	full_ok = _check(panel.actions_visible(), "actions.visible") and full_ok
	full_ok = _check(
		not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"actions.enabled_labels"
	) and full_ok
	var expected_columns := [
		"Type", "Kind", "Status", "Required staff", "Assigned staff",
		"Supply %", "Uncovered buildings", "Placement ID", "Name", "Tier",
		"Operational", "Build days remaining", "Reason", "Missing",
	]
	full_ok = _check(panel.export_columns() == expected_columns,
		"schema.columns") and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 28, "schema.total_rows") and full_ok
	full_ok = _check(_kind_rows(rows).size() == 4
		and _site_rows(rows).size() == 24, "schema.kind_site_rows") and full_ok
	full_ok = _check(
		panel.row_detail_text("school").contains("+4 more sites")
			and panel.export_rows().size() == 28,
		"full.display_cap_independent"
	) and full_ok
	var kind_rows := _kind_rows(rows)
	full_ok = _check(
		str(kind_rows[0][1]) == "School"
			and str(kind_rows[1][1]) == "Clinic"
			and str(kind_rows[2][1]) == "Fire station"
			and str(kind_rows[3][1]) == "Police station",
		"order.kinds_fixed"
	) and full_ok
	var expected_ids: Array = []
	for offset in 20:
		expected_ids.append(str(100 + offset))
	expected_ids.append_array(["3", "7", "42", "5"])
	full_ok = _check(_site_ids(rows) == expected_ids,
		"order.sites_kind_then_id") and full_ok
	var school_kind: Array = kind_rows[0]
	var clinic_kind: Array = kind_rows[1]
	var fire_kind: Array = kind_rows[2]
	var police_kind: Array = kind_rows[3]
	full_ok = _check(
		str(school_kind[0]) == "Kind"
			and str(school_kind[2]) == "Staffed"
			and str(school_kind[3]) == "38"
			and str(school_kind[4]) == "38"
			and str(school_kind[5]) == "100%"
			and str(school_kind[6]) == "1"
			and str(school_kind[7]) == "—"
			and str(school_kind[12]) == "—"
			and str(school_kind[13]) == "—",
		"full.kind_school"
	) and full_ok
	full_ok = _check(
		str(clinic_kind[2]) == "Short"
			and str(clinic_kind[3]) == "6"
			and str(clinic_kind[4]) == "2"
			and str(clinic_kind[5]) == "50%"
			and str(clinic_kind[6]) == "2"
			and str(clinic_kind[12]) == "Below required staffing.",
		"full.kind_clinic"
	) and full_ok
	full_ok = _check(
		str(fire_kind[2]) == "Building"
			and str(fire_kind[5]) == "0%"
			and str(fire_kind[12]) == "Site is still under construction.",
		"full.kind_fire"
	) and full_ok
	absent_ok = _check(
		str(police_kind[2]) == "Empty"
			and str(police_kind[3]) == "—"
			and str(police_kind[4]) == "0"
			and str(police_kind[5]) == "—"
			and str(police_kind[6]) == "3"
			and str(police_kind[12]) == "No workers assigned."
			and str(police_kind[13])
				== "Required staff unavailable. Supply unavailable.",
		"absent.kind_fields"
	) and absent_ok
	var site100 := _site_row(rows, "100")
	var site119 := _site_row(rows, "119")
	var site3 := _site_row(rows, "3")
	var site7 := _site_row(rows, "7")
	var site42 := _site_row(rows, "42")
	var site5 := _site_row(rows, "5")
	full_ok = _check(
		str(site100[0]) == "Site"
			and str(site100[1]) == "School"
			and str(site100[2]) == "Staffed"
			and str(site100[3]) == "2"
			and str(site100[4]) == "2"
			and str(site100[5]) == "—"
			and str(site100[6]) == "—"
			and str(site100[7]) == "100"
			and str(site100[8]) == "School #100"
			and str(site100[9]) == "Basic"
			and str(site100[10]) == "Yes"
			and str(site100[11]) == "0.0"
			and str(site100[12]) == "—"
			and str(site100[13]) == "—",
		"full.site_school"
	) and full_ok
	full_ok = _check(
		str(site119[2]) == "Building"
			and str(site119[7]) == "119"
			and str(site119[9]) == "Advanced"
			and str(site119[10]) == "No"
			and str(site119[11]) == "1.5"
			and str(site119[12]) == "Site is still under construction.",
		"full.site_building"
	) and full_ok
	full_ok = _check(
		str(site42[2]) == "Building"
			and str(site42[8]) == "Fire station #42"
			and str(site42[10]) == "No"
			and str(site42[11]) == "2.5",
		"full.site_derived_name"
	) and full_ok
	full_ok = _check(
		str(site5[2]) == "Empty"
			and str(site5[8]) == "Police station #5"
			and str(site5[12]) == "No workers assigned.",
		"full.site_police"
	) and full_ok
	absent_ok = _check(
		str(site7[2]) == "Short"
			and str(site7[3]) == "—"
			and str(site7[4]) == "1"
			and str(site7[8]) == "Clinic #7"
			and str(site7[9]) == "—"
			and str(site7[10]) == "Yes"
			and str(site7[11]) == "—"
			and str(site7[13])
				== "Required staff unavailable. Tier unavailable. Build days remaining unavailable.",
		"absent.site_fields"
	) and absent_ok
	escape_ok = _check(
		str(site3[8]) == _tricky_name()
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.tsv_escape("a\\b") == "a\\b"
			and panel.tsv_escape("plain") == "plain",
		"escape.cells_and_helper"
	) and escape_ok
	var text_before: String = panel.export_text()
	escape_ok = _check(
		text_before.begins_with(
			"# Service staffing — 22 operational · 1 building · 1 short · 1 empty\n"
			+ "Type\tKind\tStatus\tRequired staff\tAssigned staff\tSupply %\t"
			+ "Uncovered buildings\tPlacement ID\tName\tTier\tOperational\t"
			+ "Build days remaining\tReason\tMissing\n"
		)
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.contains(
				"\"Tricky \"\"Tab\"\"\tSite\nLine\\Slash\""),
		"escape.export_text"
	) and escape_ok
	for row in rows:
		var cells: Array = row
		full_ok = _check(cells.size() == 14, "schema.row_width") and full_ok

	# --- order independence: reversed payload and filtered/no-match view -----
	var reversed_state: Dictionary = panel.refresh(_payload(true))
	order_ok = _check(
		panel.export_text() == text_before
			and _site_ids(panel.export_rows()) == expected_ids,
		"order.input_order_independent"
	) and order_ok
	panel.select_filter("staffed")
	order_ok = _check(
		panel.filter_mode() == "staffed"
			and panel.visible_kinds() == ["school"]
			and panel.export_text() == text_before
			and panel.export_rows().size() == 28,
		"order.filter_independent"
	) and order_ok
	panel.select_filter("all")
	panel.refresh(payload)
	order_ok = _check(panel.export_text() == text_before,
		"order.restored") and order_ok

	# --- copy: headless clipboard fallback and non-mutation ------------------
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_staffing()
	copy_ok = _check(panel.copy_requests() == copy_before + 1,
		"copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 28,
		"copy.headless_counts"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before
			and panel.status_text()
				== "Clipboard unavailable; 28 service staffing rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"copy.text_status_announce"
	) and copy_ok
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(panel.export_path())),
		"readonly.copy_no_mutation"
	) and readonly_ok

	# --- export: atomic write, overwrite, directory target, failure ----------
	var target := base.path_join("out").path_join("service_staffing.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_staffing(target)
	export_ok = _check(panel.export_requests() == export_before + 1,
		"export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 28
			and int(exported.get("bytes", -1))
				== text_before.to_utf8_buffer().size()
			and str(exported.get("path", ""))
				== ProjectSettings.globalize_path(target),
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and panel.last_exported_text() == text_before
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.status_text()
				== "Exported 28 service staffing rows to service_staffing.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"export.file_status"
	) and export_ok
	var sentinel_file := FileAccess.open(target, FileAccess.WRITE)
	if sentinel_file != null:
		sentinel_file.store_string("SENTINEL\n")
		sentinel_file.close()
	var overwritten: Dictionary = panel.export_staffing(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_staffing(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("service_staffing.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("service_staffing.tsv")),
		"export.directory_target"
	) and export_ok
	var default_export: Dictionary = panel.export_staffing()
	export_ok = _check(
		bool(default_export.get("ok", false))
			and FileAccess.file_exists(
				base.path_join("default").path_join("service_staffing.tsv"))
			and FileAccess.get_file_as_string(
				base.path_join("default").path_join("service_staffing.tsv"))
				== text_before,
		"export.default_path"
	) and export_ok

	# --- bounds + IO failure before touching existing files ------------------
	panel.set_export_bounds(27, 0)
	var too_many: Dictionary = panel.export_staffing(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text() == "Service staffing too large to export."
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_staffing(base.path_join("too_big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("too_big.tsv"))
			and not FileAccess.file_exists(base.path_join("too_big.tsv.tmp")),
		"bounds.bytes"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("service_staffing.tsv")
	var failed: Dictionary = panel.export_staffing(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"bounds.io_failure"
	) and bounds_ok

	# --- closed/empty/unavailable refusals preserve existing export ----------
	panel.refresh(payload)
	await get_tree().process_frame
	panel.visible = false
	await get_tree().process_frame
	var closed_copy: Dictionary = panel.copy_staffing()
	var closed_export: Dictionary = panel.export_staffing(base.path_join("closed.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text()
				== "Service staffing closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.closed"
	) and empty_ok
	panel.visible = true
	await get_tree().process_frame
	empty_ok = _check(panel.actions_visible()
		and not panel.copy_button().disabled
		and not panel.export_button().disabled, "empty.reopen_actions") and empty_ok
	panel.refresh({
		"ok": true, "available": true, "open": true,
		"workers_available": true, "reason": "ok",
		"counts": {"sites": 0},
		"kinds": [],
		"sites": [],
	})
	var empty_copy: Dictionary = panel.copy_staffing()
	var empty_export: Dictionary = panel.export_staffing(base.path_join("empty.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text()
				== "No service staffing data to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.true_empty"
	) and empty_ok
	panel.refresh({"ok": false, "error_code": "seed_mismatch"})
	var unavailable_copy: Dictionary = panel.copy_staffing()
	var unavailable_export: Dictionary = panel.export_staffing(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text()
				== "Service staffing unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"empty.unavailable"
	) and empty_ok

	# --- focus / pad / keyboard / Ctrl+C / focus restore ---------------------
	panel.refresh(payload)
	await get_tree().process_frame
	panel.focus_first()
	focus_ok = _check(
		panel.has_row_focus() and panel.focused_index() == 0,
		"focus.existing_row_ring"
	) and focus_ok
	panel.focus_copy()
	focus_ok = _check(
		panel.focused_action() == "copy"
			and panel.has_action_focus()
			and panel.has_control_focus()
			and not panel.has_row_focus(),
		"focus.copy_state"
	) and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(),
		"focus.action_neighbors") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"key.action_left_right"
	) and pad_ok
	var copy_req: int = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"key.enter_copy"
	) and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"key.space_copy"
	) and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"key.a_copy"
	) and pad_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_action() == "export",
		"focus.export"
	) and focus_ok
	var export_req: int = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1,
		"key.enter_export"
	) and pad_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_action_focus"
	) and focus_ok
	panel.focus_first()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.has_row_focus()
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_row_focus"
	) and focus_ok
	focus_ok = _check(
		not panel.handle_key(KEY_ESCAPE) and not panel.handle_key(KEY_B),
		"key.esc_b_unchanged"
	) and focus_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1,
		"focus.click_copy") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == panel.visible_count() - 1,
		"pad.up_to_last_row"
	) and pad_ok
	panel.focus_copy()
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.has_filter_focus(),
		"pad.action_down_to_filter"
	) and pad_ok
	panel.focus_first()
	focus_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_index() == 1,
		"focus.row_navigation_unchanged"
	) and focus_ok
	panel.focus_copy()
	panel.refresh(payload)
	focus_ok = _check(
		panel.has_action_focus() and panel.focused_action() == "copy",
		"focus.action_survives_refresh"
	) and focus_ok
	panel.refresh({
		"ok": true, "available": true, "counts": {"sites": 0},
		"kinds": [], "sites": [],
	})
	focus_ok = _check(
		not panel.has_action_focus() and not panel.focus_copy()
			and not panel.actions_visible(),
		"focus.action_released_when_empty"
	) and focus_ok
	panel.refresh(payload)

	# --- EN/DE/pseudo labels, headers, status and bounded a11y ---------------
	panel.refresh(payload)
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	panel.copy_staffing()
	var en_copy_status := panel.status_text()
	panel.export_staffing(target)
	var en_export_status := panel.status_text()
	i18n_ok = _check(
		FileAccess.get_file_as_string(target) == text_before
			and en_copy_status
				== "Clipboard unavailable; 28 service staffing rows recorded."
			and en_export_status
				== "Exported 28 service staffing rows to service_staffing.tsv.",
		"i18n.en_baseline"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload)
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_staffing()
	var de_copy_status := panel.status_text()
	var de_copy_text: String = panel.last_copied_text()
	panel.export_staffing(target)
	var de_export_status := panel.status_text()
	var de_text := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label,
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		panel.export_columns() != en_columns
			and panel.export_columns()[0] == "Typ"
			and panel.export_columns()[1] == "Dienstart"
			and panel.export_columns()[6] == "Unversorgte Gebäude"
			and panel.export_columns()[9] == "Stufe"
			and panel.export_columns()[13] == "Fehlend",
		"i18n.de_columns"
	) and i18n_ok
	i18n_ok = _check(
		de_text == de_copy_text
			and de_text.begins_with(
				"# Dienstpersonal — 22 im Betrieb · 1 im Bau · 1 knapp · 1 leer\n")
			and de_text.contains("\tStandort\t") == false
			and de_text.contains("\tDienstart\tStatus\tErforderliches Personal\t")
			and de_text.contains("\tJa\t")
			and de_text.contains("\tNein\t")
			and de_text.contains(
				"Erforderliches Personal nicht verfügbar.")
			and de_text.contains("Versorgung nicht verfügbar.")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Dienstpersonal-Zeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status"
	) and i18n_ok
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy_desc", ""))
				!= str(en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", ""))
				!= str(en_snapshot.get("export_desc", ""))
			and not str(de_snapshot.get("status", "")).is_empty()
			and not str(de_snapshot.get("status", "")).contains("!base.ui."),
		"i18n.de_a11y"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in EXPORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows_table.keys():
		if str(key).begins_with("base.ui.service_staffing."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_staffing()
	var pseudo_status := panel.status_text()
	panel.export_staffing(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and panel.copy_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= 160
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length()
				<= A11Y_NAME_LIMIT
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_file == panel.export_text()
			and pseudo_file == panel.last_copied_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload)

	# --- real world wiring: Ctrl+C, keyboard actions, pad, photo, readonly ---
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.service_staffing_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var init_edit: Dictionary = world.core.terrain_edit_height(SEED, 1000, 1000, 30)
		readonly_ok = _check(bool(init_edit.get("ok", false)),
			"world.init_store") and readonly_ok
		var init_edit2: Dictionary = world.core.terrain_edit_height(SEED, 1008, 1008, 30)
		readonly_ok = _check(bool(init_edit2.get("ok", false)),
			"world.init_store2") and readonly_ok
		var before_checks := _world_checksums(world.core)
		var before_selected: int = world.selected_id
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		var save_path := base.path_join("world.json")
		var save_before: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(bool(save_before.get("ok", false)),
			"world.save_before") and readonly_ok
		var save_bytes_before := FileAccess.get_file_as_string(save_path)
		var real_state: Dictionary = world.core.service_staffing_state(SEED)
		readonly_ok = _check(
			bool(real_state.get("ok", false))
				and not bool(real_state.get("available", true))
				and str(real_state.get("reason", "")) == "no_service_store",
			"world.real_bridge_unavailable"
		) and readonly_ok
		readonly_ok = _check(world._toggle_dashboard(), "world.open_dashboard") and readonly_ok
		await get_tree().process_frame
		readonly_ok = _check(
			not world_panel.actions_visible()
				and world_panel.copy_button().disabled
				and world_panel.export_button().disabled,
			"world.real_actions_hidden"
		) and readonly_ok
		var real_copy: Dictionary = world_panel.copy_staffing()
		readonly_ok = _check(
			str(real_copy.get("status", "")) == "unavailable"
				and str(real_copy.get("text", "x")).is_empty(),
			"world.real_copy_refused"
		) and readonly_ok
		world_panel.refresh(payload)
		pad_ok = _check(world_panel.actions_visible()
			and not world_panel.copy_button().disabled,
			"world.synthetic_actions") and pad_ok
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == text_before
				and world_panel.has_action_focus()
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.has_action_focus(),
			"world.a_copy"
		) and pad_ok
		world_panel.focus_export()
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join(
							"service_staffing.tsv")))
				and not world.time_paused,
			"world.space_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_left_action"
		) and pad_ok
		world_export_req = world_panel.export_requests()
		world_panel.focus_export()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
		) and pad_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1,
			"world.enter_copy"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_panel.has_row_focus()
				and world_panel.focused_index()
					== world_panel.visible_count() - 1,
			"world.action_up_to_row"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			not world_panel.actions_visible()
				and world_panel.copy_button().disabled
				and world_panel.export_button().disabled,
			"world.photo_hides_actions"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_staffing()
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty(),
			"world.photo_refuses_copy"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.actions_visible()
				and not world_panel.copy_button().disabled,
			"world.photo_restores_actions"
		) and pad_ok
		world_panel.focus_copy()
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_close") and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_staffing()
		pad_ok = _check(
			str(closed_world_copy.get("status", "")) == "closed"
				and str(closed_world_copy.get("text", "x")).is_empty(),
			"world.closed_refuses_copy"
		) and pad_ok
		readonly_ok = _check(
			_world_checksums(world.core) == before_checks
				and world.selected_id == before_selected
				and world.time_paused == before_paused
				and world.time_rate == before_rate,
			"world.readonly_checksums"
		) and readonly_ok
		var save_after: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(
			bool(save_after.get("ok", false))
				and FileAccess.get_file_as_string(save_path) == save_bytes_before
				and not save_bytes_before.contains("\"service_staffing\""),
			"world.readonly_save_bytes"
		) and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	# Repeated copy/export remains deterministic and changes no model state.
	panel.refresh(payload)
	var state_after := JSON.stringify(panel.state())
	for _index in 4:
		panel.copy_staffing()
		panel.export_staffing(target)
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_after
			and panel.export_text() == text_before
			and FileAccess.get_file_as_string(target) == text_before
			and panel.last_copy_result().get("rows", -1) == 28,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	_remove_tree(base)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"full": full_ok,
		"order": order_ok,
		"escape": escape_ok,
		"absent": absent_ok,
		"empty": empty_ok,
		"bounds": bounds_ok,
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
			"SERVICE_STAFFING_EXPORT status=ok checks=%d copy=%d export=%d full=%d order=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["full"]),
				_flag(flags["order"]),
				_flag(flags["escape"]),
				_flag(flags["absent"]),
				_flag(flags["empty"]),
				_flag(flags["bounds"]),
				_flag(flags["focus"]),
				_flag(flags["pad"]),
				_flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		print("SERVICE_STAFFING_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("SERVICE_STAFFING_EXPORT_FAIL %s" % failure)
	print(
		"SERVICE_STAFFING_EXPORT status=failed checks=%d copy=%d export=%d full=%d order=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]),
			_flag(flags["export"]),
			_flag(flags["full"]),
			_flag(flags["order"]),
			_flag(flags["escape"]),
			_flag(flags["absent"]),
			_flag(flags["empty"]),
			_flag(flags["bounds"]),
			_flag(flags["focus"]),
			_flag(flags["pad"]),
			_flag(flags["i18n"]),
			_flag(flags["readonly"]),
		]
	)
	print("SERVICE_STAFFING_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _world_checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
	}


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
