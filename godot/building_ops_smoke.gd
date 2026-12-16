extends RefCounted

## Headless contract for the read-only Operations section in the
## selected-building details card (docs/100 B-100, docs/101).
##
## Drives the real `world_placement.tscn`: completes a home, a staffed
## workplace, a civic-service host, and a water/power host; reads the card
## through role changes; proves missing fields render `—` with a localized
## reason; changes real bridge state while the card stays open and refreshes;
## checks the section hides during construction and in photo mode; checks all
## store checksums stay stable across refreshes; then exercises keyboard/pad
## focus/close, EN/DE copy, pseudo-expanded a11y bounds, and Reduced motion.
##
## Prints exactly:
##   BUILDING_OPS status=ok checks=<n> work=1 home=1 civic=1 utility=1 missing=1 live=1 readonly=1 pad=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 200
const OPS_I18N_KEYS := [
	"base.ui.building_detail.ops.title",
	"base.ui.building_detail.ops.a11y.title",
	"base.ui.building_detail.ops.a11y.description",
	"base.ui.building_detail.ops.row.residents",
	"base.ui.building_detail.ops.row.needs",
	"base.ui.building_detail.ops.row.home_commute",
	"base.ui.building_detail.ops.row.workforce",
	"base.ui.building_detail.ops.row.workplace_commute",
	"base.ui.building_detail.ops.row.production",
	"base.ui.building_detail.ops.row.service_site",
	"base.ui.building_detail.ops.row.service_load",
	"base.ui.building_detail.ops.row.utility_site",
	"base.ui.building_detail.ops.row.utility_load",
	"base.ui.building_detail.ops.home_occupancy",
	"base.ui.building_detail.ops.home_needs",
	"base.ui.building_detail.ops.home_commute",
	"base.ui.building_detail.ops.workforce",
	"base.ui.building_detail.ops.workplace_commute",
	"base.ui.building_detail.ops.production.lumberjack",
	"base.ui.building_detail.ops.production.farm",
	"base.ui.building_detail.ops.production.hunt",
	"base.ui.building_detail.ops.site_entry",
	"base.ui.building_detail.ops.service_load",
	"base.ui.building_detail.ops.utility_entry",
	"base.ui.building_detail.ops.missing.no_household",
	"base.ui.building_detail.ops.missing.no_employed",
	"base.ui.building_detail.ops.missing.no_industry_site",
	"base.ui.building_detail.ops.missing.no_commuters",
	"base.ui.building_detail.ops.missing.no_service_site",
	"base.ui.building_detail.ops.missing.no_utility_site",
]

var _checks := 0
var _failure := ""


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition and _failure == "":
		_failure = label
	return condition


func run(world) -> void:
	var panel = world.building_detail
	if panel == null:
		print("BUILDING_OPS status=error checks=0 reason=panel")
		world.get_tree().quit(1)
		return
	if not world._refresh_starter_order():
		_finish(world, "starter_order")
		return

	var home_id := _place_id(world, "base:cottage", 169.0, 125.0)
	var work_id := _place_id(world, "base:workshop", 169.0, 141.0)
	var civic_id := _place_id(world, "base:workshop", 155.0, 153.0)
	var utility_id := _place_id(world, "base:workshop", 183.0, 153.0)
	if not _check(
			home_id >= 0 and work_id >= 0 and civic_id >= 0 and utility_id >= 0,
			"place"):
		_finish(world, _failure)
		return

	# An in-progress site has no Operations section yet.
	if not _check(world._select_placement(work_id) and panel.is_open(),
			"construction.open"):
		_finish(world, _failure)
		return
	if not _check(not panel.operations_visible()
			and panel.operations_order().is_empty(), "construction.hidden"):
		_finish(world, _failure)
		return

	world.core.construction_add_materials(1_000_000)
	for _step in range(16):
		world._advance_construction(1000.0)
		var all_done := true
		for id in [home_id, work_id, civic_id, utility_id]:
			if not bool(world._construction_site_for(int(id)).get("complete", false)):
				all_done = false
		if all_done:
			break
	for id in [home_id, work_id, civic_id, utility_id]:
		if not _check(bool(world._construction_site_for(int(id)).get("complete", false)),
				"complete"):
			_finish(world, _failure)
			return
	# One more simulated step lets households move in and jobs assign.
	world._advance_construction(1000.0)

	var water: Dictionary = world.core.utility_add_site(SEED, utility_id, "water")
	var power: Dictionary = world.core.utility_add_site(SEED, utility_id, "power")
	if not _check(bool(water.get("ok", false)) and bool(power.get("ok", false)),
			"utility.add"):
		_finish(world, _failure)
		return

	# --- Workplace: staffing, commute, missing production/utility ----------
	if not _check(world._select_placement(work_id) and panel.is_open()
			and panel.operations_visible(), "work.open"):
		_finish(world, _failure)
		return
	var work_order: PackedStringArray = panel.operations_order()
	if not _check(work_order.has("workforce") and work_order.has("workplace_commute")
			and work_order.has("production") and work_order.has("utility_site"),
			"work.rows"):
		_finish(world, _failure)
		return
	if not _check(not panel.operation_missing("workforce")
			and panel.operation_value("workforce").contains("assigned")
			and panel.operation_value("workforce").contains("/"),
			"work.workforce"):
		_finish(world, _failure)
		return
	if not _check(not panel.operation_missing("workplace_commute")
			and panel.operation_value("workplace_commute").contains("commuting")
			and panel.operation_value("workplace_commute").contains("avg"),
			"work.commute"):
		_finish(world, _failure)
		return
	# Missing fields: dash plus a localized reason and no fabricated zero.
	if not _check(panel.operation_missing("production")
			and panel.operation_value("production") == "—"
			and panel.operation_reason("production") != ""
			and not panel.operation_reason("production").contains("!base."),
			"missing.production"):
		_finish(world, _failure)
		return
	if not _check(panel.operation_missing("utility_site")
			and panel.operation_value("utility_site") == "—"
			and panel.operation_reason("utility_site") != "",
			"missing.utility"):
		_finish(world, _failure)
		return

	# Live: designate a lumberjack while the card is open, refresh once.
	var industry: Dictionary = world.core.industry_add_site(SEED, work_id, "lumberjack")
	if not _check(bool(industry.get("ok", false)), "work.industry_add"):
		_finish(world, _failure)
		return
	world._update_building_detail()
	if not _check(panel.is_open() and panel.operations_visible()
			and not panel.operation_missing("production")
			and panel.operation_value("production").contains("Lumberjack")
			and panel.operation_value("production").contains("wood/day")
			and panel.operation_reason("production") == "", "live.production"):
		_finish(world, _failure)
		return

	# --- Home: residents/vacancy, needs, commute ---------------------------
	world._select_placement(home_id)
	var household: Dictionary = world._household_for(home_id)
	if not _check(panel.is_open() and panel.operations_visible()
			and int(household.get("residents", 0)) > 0
			and int(household.get("workers", 0)) > 0, "home.setup"):
		_finish(world, _failure)
		return
	var home_order: PackedStringArray = panel.operations_order()
	if not _check(home_order.has("home_occupancy") and home_order.has("home_needs")
			and home_order.has("home_commute")
			and not home_order.has("production"), "home.rows"):
		_finish(world, _failure)
		return
	if not _check(not panel.operation_missing("home_occupancy")
			and panel.operation_value("home_occupancy").contains("/")
			and panel.operation_value("home_occupancy").contains("vacant")
			and not panel.operation_missing("home_needs")
			and panel.operation_value("home_needs").contains("Food")
			and panel.operation_value("home_needs").contains("water")
			and panel.operation_value("home_needs").contains("rest"),
			"home.details"):
		_finish(world, _failure)
		return
	if not _check(not panel.operation_missing("home_commute")
			and panel.operation_value("home_commute").contains("workers")
			and panel.operation_value("home_commute").contains(" m")
			and panel.operation_value("home_commute").contains(" s"),
			"home.commute"):
		_finish(world, _failure)
		return

	# --- Civic service site: appears and fills live while the card is open --
	world._select_placement(civic_id)
	if not _check(panel.is_open() and panel.operations_visible()
			and not panel.operations_order().has("service_site"),
			"civic.before"):
		_finish(world, _failure)
		return
	var service: Dictionary = world.core.service_add_site(SEED, civic_id, "school")
	if not _check(bool(service.get("ok", false)), "civic.service_add"):
		_finish(world, _failure)
		return
	world._update_building_detail()
	if not _check(panel.operations_order().has("service_site")
			and panel.operations_order().has("service_load")
			and not panel.operation_missing("service_site")
			and panel.operation_value("service_site").contains("School")
			and panel.operation_value("service_site").contains("radius")
			and panel.operation_value("service_site").contains("capacity")
			and not panel.operation_missing("service_load")
			and panel.operation_value("service_load").contains("supply")
			and panel.operation_value("service_load").contains("coverage"),
			"civic.rows"):
		_finish(world, _failure)
		return

	# --- Utility host: water and power capacity/load ------------------------
	world._select_placement(utility_id)
	if not _check(panel.is_open() and panel.operations_visible()
			and not panel.operation_missing("utility_site")
			and panel.operation_value("utility_site").contains("Water")
			and panel.operation_value("utility_site").contains("Power")
			and panel.operation_value("utility_site").contains("radius")
			and panel.operation_value("utility_site").contains("capacity")
			and not panel.operation_missing("utility_load")
			and panel.operation_value("utility_load").contains("Water")
			and panel.operation_value("utility_load").contains("Power")
			and panel.operation_value("utility_load").contains("supply"),
			"utility.rows"):
		_finish(world, _failure)
		return

	# --- Read-only: repeated live refreshes leave every store unchanged -----
	for id in [home_id, work_id, civic_id, utility_id]:
		world._select_placement(int(id))
		world._update_building_detail()
	var before := _checksums(world)
	for _pass in range(3):
		for id in [home_id, work_id, civic_id, utility_id]:
			world._select_placement(int(id))
			world._update_building_detail()
	var after := _checksums(world)
	var unchanged := true
	for key in before.keys():
		if str(before[key]) != str(after.get(key, "")):
			unchanged = false
	if not _check(unchanged, "readonly"):
		_finish(world, _failure)
		return

	# --- Photo mode hides the card with its Operations section intact ------
	world._select_placement(utility_id)
	if not _check(world._enter_photo_mode() and not panel.visible
			and panel.operations_visible(), "photo.hide"):
		_finish(world, _failure)
		return
	if not _check(world._exit_photo_mode() and panel.visible
			and panel.operations_visible()
			and panel.operation_value("utility_site").contains("Water"),
			"photo.restore"):
		_finish(world, _failure)
		return

	# --- Focus/keyboard/pad close still returns to the selected building ----
	if not _check(world._dispatch_gamepad("detail") and panel.focus_inside(),
			"pad.focus"):
		_finish(world, _failure)
		return
	if not _check(world._dispatch_gamepad("ui_cancel") and not panel.is_open()
			and world.selected_id == utility_id and world.selection_box.visible,
			"pad.close"):
		_finish(world, _failure)
		return
	var owner: Control = world.get_viewport().gui_get_focus_owner()
	if not _check(owner != null and owner == world._build_pad, "pad.return"):
		_finish(world, _failure)
		return
	world._show_building_detail()
	world._focus_building_detail()
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	world._unhandled_input(esc)
	if not _check(not panel.is_open() and world.selected_id == utility_id,
			"esc.close"):
		_finish(world, _failure)
		return
	world._show_building_detail()
	var e_key := InputEventKey.new()
	e_key.physical_keycode = KEY_E
	e_key.pressed = true
	world._unhandled_input(e_key)
	if not _check(panel.focus_inside(), "e.focus"):
		_finish(world, _failure)
		return
	var b_key := InputEventKey.new()
	b_key.physical_keycode = KEY_B
	b_key.pressed = true
	world._unhandled_input(b_key)
	if not _check(not panel.is_open() and world.selected_id == utility_id,
			"b.close"):
		_finish(world, _failure)
		return

	# --- Reduced motion keeps the reveal instant ---------------------------
	MenuSettings.apply_reduced_motion(true)
	panel.close()
	var reopened: bool = world._show_building_detail()
	var instant: bool = panel.last_reveal_instant()
	MenuSettings.apply_reduced_motion(false)
	if not _check(reopened and instant and panel.operations_visible(),
			"reduced_motion"):
		_finish(world, _failure)
		return

	# --- EN/DE parity and bounded pseudo-expanded a11y ---------------------
	world._select_placement(work_id)
	var en_title: String = panel.operations_title_text()
	var en_workforce: String = panel.operation_value("workforce")
	var en_production: String = panel.operation_value("production")
	world.i18n.set_locale("de")
	panel.configure(world.i18n)
	world._update_building_detail()
	var de_title: String = panel.operations_title_text()
	var de_workforce: String = panel.operation_value("workforce")
	var de_production: String = panel.operation_value("production")
	var de_clean := true
	for field in ["workforce", "workplace_commute", "production", "utility_site"]:
		if panel.operation_value(field).contains("!base.") \
				or panel.operation_reason(field).contains("!base."):
			de_clean = false
	if not _check(de_title != en_title and de_title == "Betrieb"
			and de_workforce != en_workforce and de_workforce.contains("besetzt")
			and de_production != en_production and de_production.contains("Holzfäller")
			and de_clean, "i18n.de"):
		world.i18n.set_locale("en")
		panel.configure(world.i18n)
		world._update_building_detail()
		_finish(world, _failure)
		return
	world.i18n.set_locale("en")
	panel.configure(world.i18n)
	world._update_building_detail()
	if not _check(panel.operations_title_text() == en_title
			and panel.operations_title_text() == "Operations", "i18n.restore"):
		_finish(world, _failure)
		return

	var en_i18n = WorldI18n.new("en")
	var de_i18n = WorldI18n.new("de")
	var pseudo_table: Dictionary = {}
	var keys_ok := true
	for key in OPS_I18N_KEYS:
		var raw_en := str(en_i18n.raw(str(key), "en"))
		var raw_de := str(de_i18n.raw(str(key), "de"))
		var pseudo_len := maxi(raw_en.length() + 2, ceili(float(raw_en.length()) * 1.3))
		if raw_en == "" or raw_de == "" or raw_de == raw_en \
				or pseudo_len > A11Y_NAME_LIMIT:
			keys_ok = false
		pseudo_table[str(key)] = _pseudo_text(raw_en)
	if not _check(keys_ok, "i18n.keys"):
		_finish(world, _failure)
		return
	world.i18n.set_override_table(pseudo_table)
	panel.configure(world.i18n)
	world._update_building_detail()
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var ops_snap: Dictionary = snapshot.get("operations", {})
	var ops_title: Dictionary = ops_snap.get("title", {})
	var a11y_ok: bool = bool(ops_snap.get("visible", false))
	a11y_ok = a11y_ok and str(ops_title.get("name", "")) != ""
	a11y_ok = a11y_ok and str(ops_title.get("name", "")).length() <= A11Y_NAME_LIMIT
	a11y_ok = a11y_ok and str(ops_title.get("description", "")).length() <= A11Y_DESC_LIMIT
	a11y_ok = a11y_ok and not str(ops_title.get("name", "")).contains("!base.")
	var ops_rows: Array = ops_snap.get("rows", [])
	a11y_ok = a11y_ok and ops_rows.size() == panel.operations_order().size()
	for row in ops_rows:
		var entry: Dictionary = row
		var row_name := str(entry.get("name", ""))
		var row_desc := str(entry.get("description", ""))
		var row_reason := str(entry.get("reason", ""))
		if row_name == "" or row_name.length() > A11Y_NAME_LIMIT:
			a11y_ok = false
		if row_desc.length() > A11Y_DESC_LIMIT or row_reason.length() > A11Y_DESC_LIMIT:
			a11y_ok = false
		if row_name.contains("!base.") or row_desc.contains("!base."):
			a11y_ok = false
	if not _check(a11y_ok and panel.operations_title_text().contains("«"),
			"i18n.pseudo"):
		world.i18n.set_override_table({})
		panel.configure(world.i18n)
		world._update_building_detail()
		_finish(world, _failure)
		return
	world.i18n.set_override_table({})
	panel.configure(world.i18n)
	world._update_building_detail()
	if not _check(panel.operations_title_text() == "Operations", "i18n.pseudo_restore"):
		_finish(world, _failure)
		return

	_finish(world, "")


func _finish(world, reason: String) -> void:
	if reason == "" and _failure == "":
		print(
			"BUILDING_OPS status=ok checks=%d work=1 home=1 civic=1 utility=1 missing=1 live=1 readonly=1 pad=1 i18n=1"
			% _checks)
		world.get_tree().quit(0)
		return
	var shown := reason if reason != "" else _failure
	print("BUILDING_OPS status=error checks=%d reason=%s" % [_checks, shown])
	world.get_tree().quit(1)


func _place_id(world, starter_id: String, x: float, z: float) -> int:
	var placed := _place_starter(world, starter_id, x, z)
	if not bool(placed.get("ok", false)):
		return -1
	return int((placed.get("placement", {}) as Dictionary).get("id", -1))


func _place_starter(world, starter_id: String, x: float, z: float) -> Dictionary:
	var blueprint: Dictionary = world.core.starter_blueprint(SEED, starter_id)
	if not bool(blueprint.get("ok", false)):
		return {}
	return world.core.world_place_blueprint(
		SEED, str(blueprint.get("path", "")), x, z, 0.0)


func _checksums(world) -> Dictionary:
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(world.core.construction_sites().get("checksum", "")),
		"population": str(world.core.population_state().get("checksum", "")),
		"economy": str(world.core.economy_checksum()),
		"industry": str(world.core.industry_checksum()),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"waste": str(world.core.waste_state().get("checksum", 0)),
	}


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
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(accents.get(ch, ch))
	return out
