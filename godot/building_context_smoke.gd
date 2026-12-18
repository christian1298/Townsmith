extends RefCounted

## Headless contract for the read-only city-context rows on the
## selected-building details card (docs/100 B-125, docs/101).
##
## Drives the real `world_placement.tscn`: first checks the fresh absent-store
## state (no settlement layer, Outside district, no land-value cache), then
## builds a completed Cottage + Workshop fixture with a real settlement,
## district policy, and assessed land-value cache; verifies owning settlement,
## containing district, effective policy summary (kind-specific zone rate,
## funding percent, tax multiplier, construction switch), and cached land
## value/rent band; mutates policy fields while the card stays open to prove
## live refresh; exercises EN/DE and pseudo-expanded bounded a11y; verifies
## polite reveal, Reduced motion, photo-mode hide/restore, focusable row
## pad/keyboard ring, missing/outside states, and unchanged checksums/save.
##
## Prints exactly:
##   BUILDING_CONTEXT status=ok checks=<n> settlement=1 district=1 policy=1 land=1 empty=1 missing=1 readonly=1 pad=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const LandValueOverlay = preload("res://land_value_overlay.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 200
const SAVE_PATH := "user://building_context_smoke.json"
const SETTLEMENT_NAME := "Riverside"
const DISTRICT_NAME := "Old Town"
const CONTEXT_I18N_KEYS := [
	"base.ui.building_detail.context.title",
	"base.ui.building_detail.context.a11y.title",
	"base.ui.building_detail.context.a11y.description",
	"base.ui.building_detail.context.a11y.live_name",
	"base.ui.building_detail.context.a11y.live_desc",
	"base.ui.building_detail.context.a11y.live",
	"base.ui.building_detail.context.row.settlement",
	"base.ui.building_detail.context.row.district",
	"base.ui.building_detail.context.row.policy",
	"base.ui.building_detail.context.row.land_value",
	"base.ui.building_detail.context.outside",
	"base.ui.building_detail.context.id_line",
	"base.ui.building_detail.context.named_line",
	"base.ui.building_detail.context.zone.residential",
	"base.ui.building_detail.context.zone.commercial",
	"base.ui.building_detail.context.zone.industrial",
	"base.ui.building_detail.context.zone_rate",
	"base.ui.building_detail.context.funding",
	"base.ui.building_detail.context.tax",
	"base.ui.building_detail.context.construction_allowed",
	"base.ui.building_detail.context.construction_blocked",
	"base.ui.building_detail.context.land_line",
	"base.ui.building_detail.context.land_line_no_rent",
	"base.ui.building_detail.context.band.low",
	"base.ui.building_detail.context.band.fair",
	"base.ui.building_detail.context.band.high",
	"base.ui.building_detail.context.missing.no_center",
	"base.ui.building_detail.context.missing.settlement_not_tracked",
	"base.ui.building_detail.context.missing.no_settlement",
	"base.ui.building_detail.context.missing.settlement_unavailable",
	"base.ui.building_detail.context.missing.policies_unavailable",
	"base.ui.building_detail.context.missing.outside_district",
	"base.ui.building_detail.context.missing.land_closed",
	"base.ui.building_detail.context.missing.land_no_record",
	"base.ui.building_detail.context.missing.land_unavailable",
	"base.ui.building_detail.context.missing.policy_fields",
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
		print("BUILDING_CONTEXT status=error checks=0 reason=panel")
		world.get_tree().quit(1)
		return
	world.i18n.set_locale("en")
	panel.configure(world.i18n)
	_remove_save()

	var home_id := _place_starter(world, "base:cottage", 169.0, 125.0)
	var work_id := _place_starter(world, "base:workshop", 169.0, 141.0)
	if not _check(home_id >= 0 and work_id >= 0, "place"):
		return _finish(world, "")

	# 1. Fresh stores: honest `—` reasons and Outside, never fabricated zeros.
	if not _check(world._select_placement(home_id) and panel.is_open()
			and panel.context_visible(), "empty.open"):
		return _finish(world, "")
	if not _check(panel.context_order() == PackedStringArray([
			"settlement", "district", "policy", "land_value"]), "empty.order"):
		return _finish(world, "")
	if not _check(panel.context_value("settlement") == "—"
			and panel.context_missing("settlement")
			and panel.context_reason("settlement") == "No settlement layer is open for this world.",
			"empty.settlement"):
		return _finish(world, "")
	if not _check(panel.context_value("district") == "Outside"
			and not panel.context_missing("district")
			and panel.context_reason("district") == "", "empty.district"):
		return _finish(world, "")
	if not _check(panel.context_value("policy") == "—"
			and panel.context_missing("policy")
			and panel.context_reason("policy") == "No district policy covers this building.",
			"empty.policy"):
		return _finish(world, "")
	if not _check(panel.context_value("land_value") == "—"
			and panel.context_missing("land_value")
			and panel.context_reason("land_value")
				== "Land values have not been assessed yet. Open Ctrl+V to assess.",
			"empty.land"):
		return _finish(world, "")
	if not _check(panel.live_level() == 1 and panel.live_text() != ""
			and panel.live_text().length() <= A11Y_NAME_LIMIT, "empty.live"):
		return _finish(world, "")

	# 2. Complete both buildings, then create real settlement, district policy,
	# and cached land values.
	world.core.construction_add_materials(1_000_000)
	for _step in range(16):
		world._advance_construction(1000.0)
		if bool(world._construction_site_for(home_id).get("complete", false)) \
				and bool(world._construction_site_for(work_id).get("complete", false)):
			break
	if not _check(bool(world._construction_site_for(home_id).get("complete", false))
			and bool(world._construction_site_for(work_id).get("complete", false)),
			"fixture.complete"):
		return _finish(world, "")
	var found: Dictionary = world.core.settlement_found(
		SEED, SETTLEMENT_NAME, "player", 169, 125, 40)
	if not _check(bool(found.get("ok", false)), "fixture.settlement"):
		return _finish(world, "")
	var settlement_id := int((found.get("settlement", {}) as Dictionary).get("id", -1))
	if not _check(settlement_id >= 0, "fixture.settlement_id"):
		return _finish(world, "")
	var created: Dictionary = world.core.district_policy_create(
		SEED, DISTRICT_NAME, 169.0, 125.0, 40.0, 1.5, 1.25, true, PackedStringArray())
	if not _check(bool(created.get("ok", false)), "fixture.policy"):
		return _finish(world, "")
	var policy_id := int((created.get("policy", {}) as Dictionary).get("id", -1))
	if not _check(policy_id >= 0, "fixture.policy_id"):
		return _finish(world, "")
	if not _check(bool(world.core.district_policy_set_zone_tax_rates(
			SEED, policy_id, 110, 120, 130).get("ok", false)), "fixture.zone_rates"):
		return _finish(world, "")
	var land_tick: Dictionary = world.core.land_value_tick(SEED)
	if not _check(bool(land_tick.get("ok", false))
			and bool(land_tick.get("open", false)), "fixture.land_tick"):
		return _finish(world, "")
	var raw_land: Dictionary = {}
	for raw in land_tick.get("placements", []):
		if raw is Dictionary \
				and int((raw as Dictionary).get("placement_id", -1)) == home_id:
			raw_land = raw
			break
	if not _check(not raw_land.is_empty(), "fixture.land_row"):
		return _finish(world, "")
	var raw_land_value = raw_land.get("value", null)
	if not _check((raw_land_value is int or raw_land_value is float)
			and is_finite(float(raw_land_value)), "fixture.land_value"):
		return _finish(world, "")

	# 3. Populated context rows for the home (residential zone rate).
	world._update_building_detail()
	var named_settlement := "%s (#%d)" % [SETTLEMENT_NAME, settlement_id]
	var named_district := "%s (#%d)" % [DISTRICT_NAME, policy_id]
	if not _check(panel.context_value("settlement") == named_settlement
			and not panel.context_missing("settlement"), "settlement.row"):
		return _finish(world, "")
	if not _check(panel.context_value("district") == named_district
			and not panel.context_missing("district"), "district.row"):
		return _finish(world, "")
	if not _check(panel.context_value("policy")
			== "Residential 110% · funding 125% · tax ×1.50 · construction allowed"
			and not panel.context_missing("policy"), "policy.home"):
		return _finish(world, "")
	var land_value := float(raw_land.get("value", 0.0))
	var rent := float(raw_land.get("monthly_rent", 0.0))
	var band := _band(land_value)
	var expected_land := "%s · value %s · rent %s/month" % [
		band, world.i18n.format_float(land_value, 2),
		world.i18n.format_int(roundi(rent)),
	]
	if not _check(panel.context_value("land_value") == expected_land
			and not panel.context_missing("land_value"), "land.row"):
		return _finish(world, "")

	# 4. Kind-specific policy rate for the Industry-category Workshop.
	if not _check(world._select_placement(work_id) and panel.is_open(), "work.open"):
		return _finish(world, "")
	if not _check(panel.context_value("policy").begins_with("Industry 130%")
			and panel.context_value("settlement") == named_settlement, "policy.work"):
		return _finish(world, "")

	# 5. Live refresh while the card stays open: change zone rates, funding,
	# tax multiplier, and construction switch; the summary updates in place.
	if not _check(bool(world.core.district_policy_set_zone_tax_rates(
			SEED, policy_id, 120, 130, 140).get("ok", false)), "live.zone_rates"):
		return _finish(world, "")
	if not _check(bool(world.core.district_policy_set_service_funding(
			SEED, policy_id, 90).get("ok", false)), "live.funding"):
		return _finish(world, "")
	if not _check(bool(world.core.district_policy_update(
			SEED, policy_id, DISTRICT_NAME, 169.0, 125.0, 40.0,
			1.75, 0.9, false, PackedStringArray()).get("ok", false)), "live.update"):
		return _finish(world, "")
	if not _check(world._select_placement(home_id), "live.reselect"):
		return _finish(world, "")
	world._update_building_detail()
	if not _check(panel.is_open()
			and panel.context_value("policy")
				== "Residential 120% · funding 90% · tax ×1.75 · construction blocked",
			"live.policy_home"):
		return _finish(world, "")
	if not _check(world._select_placement(work_id), "live.reselect_work"):
		return _finish(world, "")
	world._update_building_detail()
	if not _check(panel.context_value("policy")
			== "Industry 140% · funding 90% · tax ×1.75 · construction blocked",
			"live.policy_work"):
		return _finish(world, "")
	if not _check(world._select_placement(home_id), "live.home_again"):
		return _finish(world, "")

	# 6. EN/DE copy differs and never leaks raw keys.
	var en_title: String = panel.context_title_text()
	var en_settlement: String = panel.context_value("settlement")
	var en_policy: String = panel.context_value("policy")
	var en_land: String = panel.context_value("land_value")
	world.i18n.set_locale("de")
	panel.configure(world.i18n)
	world._update_building_detail()
	var de_title: String = panel.context_title_text()
	var de_policy: String = panel.context_value("policy")
	var de_land: String = panel.context_value("land_value")
	var de_labels: Array = []
	for row in panel.context_snapshot_rows():
		de_labels.append(str((row as Dictionary).get("label", "")))
	if not _check(de_title != en_title and de_title == "Stadtkontext"
			and panel.context_value("settlement") == en_settlement
			and de_policy != en_policy
			and de_policy.contains("Wohnen 120%")
			and de_policy.contains("Förderung 90%")
			and de_policy.contains("Steuer ×1,75")
			and de_policy.contains("Bau gesperrt")
			and de_land != en_land and _no_raw_keys(panel)
			and de_labels.has("Siedlung") and de_labels.has("Grundstückswert"),
			"i18n.de"):
		world.i18n.set_locale("en")
		panel.configure(world.i18n)
		world._update_building_detail()
		return _finish(world, "")
	world.i18n.set_locale("en")
	panel.configure(world.i18n)
	world._update_building_detail()
	if not _check(panel.context_title_text() == en_title
			and panel.context_value("policy") == en_policy
			and panel.context_value("land_value") == en_land, "i18n.restore"):
		return _finish(world, "")

	# 7. Pseudo-expanded a11y stays bounded and every key exists EN/DE.
	var en_i18n = WorldI18n.new("en")
	var de_i18n = WorldI18n.new("de")
	var pseudo_table: Dictionary = {}
	var keys_ok := true
	for key in CONTEXT_I18N_KEYS:
		var raw_en := str(en_i18n.raw(str(key), "en"))
		var raw_de := str(de_i18n.raw(str(key), "de"))
		if raw_en == "" or raw_de == "":
			keys_ok = false
		pseudo_table[str(key)] = _pseudo_text(raw_en)
	if not _check(keys_ok, "i18n.keys"):
		return _finish(world, "")
	world.i18n.set_override_table(pseudo_table)
	panel.configure(world.i18n)
	world._update_building_detail()
	if not _check(panel.context_title_text().contains("«")
			and _context_a11y_bounded(panel), "i18n.pseudo"):
		world.i18n.set_override_table({})
		panel.configure(world.i18n)
		world._update_building_detail()
		return _finish(world, "")
	world.i18n.set_override_table({})
	panel.configure(world.i18n)
	world._update_building_detail()
	if not _check(panel.context_title_text() == "City context", "i18n.pseudo_restore"):
		return _finish(world, "")

	# 8. Photo mode hides the card and restores context intact.
	if not _check(world._enter_photo_mode() and not panel.visible
			and panel.context_visible(), "photo.hide"):
		return _finish(world, "")
	if not _check(world._exit_photo_mode() and panel.visible
			and panel.context_visible()
			and panel.context_value("settlement") == named_settlement
			and panel.context_value("policy").contains("Residential 120%"),
			"photo.restore"):
		return _finish(world, "")

	# 9. Polite announce on reveal and Reduced-motion instant open.
	MenuSettings.apply_reduced_motion(true)
	panel.close()
	var reopened: bool = world._show_building_detail()
	var instant: bool = panel.last_reveal_instant()
	MenuSettings.apply_reduced_motion(false)
	if not _check(reopened and instant and panel.is_open()
			and panel.context_visible()
			and panel.live_level() == 1 and panel.live_text() != ""
			and panel.live_text().length() <= A11Y_NAME_LIMIT, "reveal"):
		return _finish(world, "")

	# 10. Focusable rows: keyboard/pad ring, read-only activation, close.
	if not _check(panel.context_focus_style_present()
			and panel.context_focus_neighbors_ok(), "pad.style"):
		return _finish(world, "")
	if not _check(world._dispatch_gamepad("detail") and panel.focus_inside(),
			"pad.focus_card"):
		return _finish(world, "")
	if not _check(world._dispatch_gamepad("ui_up")
			and panel.context_focused_row() == "land_value", "pad.up_last"):
		return _finish(world, "")
	if not _check(world._dispatch_gamepad("ui_up")
			and panel.context_focused_row() == "policy", "pad.up_policy"):
		return _finish(world, "")
	if not _check(world._dispatch_gamepad("ui_down")
			and panel.context_focused_row() == "land_value", "pad.down_land"):
		return _finish(world, "")
	if not _check(world._dispatch_gamepad("ui_accept")
			and panel.live_text().contains("Land value"), "pad.accept_announce"):
		return _finish(world, "")
	var focused_before_accept: String = panel.context_focused_row()
	if not _check(focused_before_accept == "land_value", "pad.readonly_focus"):
		return _finish(world, "")
	if not _check(world._dispatch_gamepad("ui_cancel") and not panel.is_open()
			and world.selected_id == home_id and world.selection_box.visible,
			"pad.close"):
		return _finish(world, "")
	var owner: Control = world.get_viewport().gui_get_focus_owner()
	if not _check(owner != null and owner == world._build_pad, "pad.return"):
		return _finish(world, "")

	# 11. Without policy (Outside) and without a containing settlement show `—`
	# with localized reasons; removing live state updates the open card.
	if not _check(bool(world.core.district_policy_remove(SEED, policy_id).get("ok", false)),
			"without.remove_policy"):
		return _finish(world, "")
	if not _check(world.core.settlement_clear(), "without.clear_settlement"):
		return _finish(world, "")
	if not _check(world._show_building_detail() and panel.is_open(), "without.open"):
		return _finish(world, "")
	world._update_building_detail()
	if not _check(panel.context_value("district") == "Outside"
			and not panel.context_missing("district")
			and panel.context_value("policy") == "—"
			and panel.context_missing("policy")
			and panel.context_reason("policy") == "No district policy covers this building.",
			"without.district"):
		return _finish(world, "")
	if not _check(panel.context_value("settlement") == "—"
			and panel.context_missing("settlement")
			and panel.context_reason("settlement") == "No owning settlement contains this building.",
			"without.settlement"):
		return _finish(world, "")
	# An open land cache with no row for a newly placed site is honest `—`.
	var extra_id := _place_starter(world, "base:cottage", 155.0, 153.0)
	if extra_id >= 0 and world._select_placement(extra_id):
		world._update_building_detail()
		if not _check(panel.context_value("land_value") == "—"
				and panel.context_missing("land_value")
				and panel.context_reason("land_value")
					== "No land value is recorded for this building.", "missing.land_row"):
			return _finish(world, "")
	if not _check(world._select_placement(home_id), "readonly.reselect"):
		return _finish(world, "")

	# 12. Read-only: repeated refreshes, locale switches, open/close, and photo
	# mode leave every store checksum and saved bytes unchanged.
	var before := _checksums(world)
	var save_before := _save_text(world)
	for _pass in range(3):
		world._update_building_detail()
		world.i18n.set_locale("de")
		panel.configure(world.i18n)
		world._update_building_detail()
		world.i18n.set_locale("en")
		panel.configure(world.i18n)
		world._update_building_detail()
	if not _check(world._enter_photo_mode() and not panel.visible, "readonly.photo"):
		return _finish(world, "")
	if not _check(world._exit_photo_mode() and panel.visible, "readonly.photo_exit"):
		return _finish(world, "")
	panel.close()
	if not _check(world._show_building_detail() and panel.is_open(), "readonly.reopen"):
		return _finish(world, "")
	var after := _checksums(world)
	var save_after := _save_text(world)
	if not _check(before == after and save_before == save_after
			and not save_before.is_empty(), "readonly"):
		_remove_save()
		return _finish(world, "")
	_remove_save()
	_finish(world, "")


func _finish(world, reason: String) -> void:
	if reason == "" and _failure == "":
		print(
			"BUILDING_CONTEXT status=ok checks=%d settlement=1 district=1 policy=1 land=1 empty=1 missing=1 readonly=1 pad=1 i18n=1"
			% _checks)
		world.get_tree().quit(0)
		return
	var shown := reason if reason != "" else _failure
	print("BUILDING_CONTEXT status=error checks=%d reason=%s" % [_checks, shown])
	world.get_tree().quit(1)


func _place_starter(world, starter_id: String, x: float, z: float) -> int:
	var blueprint: Dictionary = world.core.starter_blueprint(SEED, starter_id)
	if not bool(blueprint.get("ok", false)):
		return -1
	var placed: Dictionary = world.core.world_place_blueprint(
		SEED, str(blueprint.get("path", "")), x, z, 0.0)
	if not bool(placed.get("ok", false)):
		return -1
	return int((placed.get("placement", {}) as Dictionary).get("id", -1))


func _band(value: float) -> String:
	match LandValueOverlay.band_for_value(value):
		"low":
			return "Low"
		"high":
			return "High"
		_:
			return "Fair"


func _no_raw_keys(panel) -> bool:
	for row in panel.context_snapshot_rows():
		var entry: Dictionary = row
		if str(entry.get("value", "")).contains("!base.") \
				or str(entry.get("reason", "")).contains("!base.") \
				or str(entry.get("name", "")).contains("!base."):
			return false
	return not panel.context_title_text().contains("!base.") \
		and not panel.live_text().contains("!base.")


func _context_a11y_bounded(panel) -> bool:
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var context: Dictionary = snapshot.get("context", {})
	if not bool(context.get("visible", false)):
		return false
	var title: Dictionary = context.get("title", {})
	if str(title.get("name", "")) == "" \
			or str(title.get("name", "")).length() > A11Y_NAME_LIMIT \
			or str(title.get("description", "")).length() > A11Y_DESC_LIMIT:
		return false
	var rows: Array = context.get("rows", [])
	if rows.size() != 4:
		return false
	for raw in rows:
		var row: Dictionary = raw
		var name := str(row.get("name", ""))
		if name == "" or name.length() > A11Y_NAME_LIMIT \
				or str(row.get("description", "")).length() > A11Y_DESC_LIMIT \
				or str(row.get("reason", "")).length() > A11Y_DESC_LIMIT:
			return false
		if str(row.get("value", "")).contains("!base.") \
				or str(row.get("reason", "")).contains("!base."):
			return false
	var live: Dictionary = context.get("live", {})
	if int(live.get("level", 0)) != 1:
		return false
	var live_text := str(live.get("text", ""))
	return live_text != "" and live_text.length() <= A11Y_NAME_LIMIT \
		and str(live.get("name", "")).length() <= A11Y_NAME_LIMIT \
		and str(live.get("description", "")).length() <= A11Y_NAME_LIMIT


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
		"settlements": str(world.core.settlement_checksum()),
		"policies": str(world.core.district_policies_state(SEED).get("checksum", "")),
		"land": str(world.core.land_value_state().get("checksum", "")),
	}


func _save_text(world) -> String:
	var absolute := ProjectSettings.globalize_path(SAVE_PATH)
	var result: Dictionary = world.core.world_save(absolute)
	if not bool(result.get("ok", false)):
		return ""
	return FileAccess.get_file_as_string(absolute)


func _remove_save() -> void:
	var absolute := ProjectSettings.globalize_path(SAVE_PATH)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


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
