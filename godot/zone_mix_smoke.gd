extends Control

## Headless contract for the F1 dashboard Zone mix readout and its read-only
## bridge payload. Exercises the real `TownsmithCore` zone store and settlement
## layer, then the panel with the returned dictionary. No display is needed.
##
## Marker (printed once):
##   ZONE_MIX status=ok checks=<n> rows=4 empty=1 percent=1 multi=1 readonly=1 pad=1 i18n=1

const WorldI18n = preload("res://world_i18n.gd")
const ZoneMixPanel = preload("res://zone_mix_panel.gd")

const SEED := 2026
const I18N_KEYS := [
	"base.ui.zone_mix.title",
	"base.ui.zone_mix.scope_city",
	"base.ui.zone_mix.scope_settlement",
	"base.ui.zone_mix.scope_unavailable",
	"base.ui.zone_mix.row",
	"base.ui.zone_mix.row_unavailable",
	"base.ui.zone_mix.total",
	"base.ui.zone_mix.total_unavailable",
	"base.ui.zone_mix.mix",
	"base.ui.zone_mix.mix_unavailable",
	"base.ui.zone_mix.empty",
	"base.ui.zone_mix.a11y.title",
	"base.ui.zone_mix.a11y.scope_city",
	"base.ui.zone_mix.a11y.scope_settlement",
	"base.ui.zone_mix.a11y.row",
	"base.ui.zone_mix.a11y.row_unavailable",
	"base.ui.zone_mix.a11y.total",
	"base.ui.zone_mix.a11y.total_unavailable",
	"base.ui.zone_mix.a11y.mix",
	"base.ui.zone_mix.a11y.mix_unavailable",
	"base.ui.zone_mix.a11y.empty",
]

var _checks := 0
var _failures: PackedStringArray = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell[0]))
		out.append(int(cell[1]))
	return out


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var i18n = WorldI18n.new("en")
	var panel = ZoneMixPanel.new()
	panel.name = "ZoneMixPanel"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	var rows_ok := true
	var empty_ok := true
	var percent_ok := true
	var multi_ok := true
	var readonly_ok := true
	var pad_ok := true
	var locale_ok := true

	# 1. Neutral/empty city: bridge payload is empty, save stays byte-identical,
	# panel shows the named empty state with dashes.
	var base := OS.get_user_data_dir().path_join("world_zone_mix_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var save_path := base.path_join("empty.json")
	var empty_core = TownsmithCore.new()
	# Open the empty world layer without painting any cell; the save must keep
	# omitting the optional `zones` object and stay byte-identical.
	empty_core.zone_paint(SEED, PackedInt32Array(), "park")
	var empty_before: Dictionary = empty_core.world_save(save_path)
	var empty_before_text := FileAccess.get_file_as_string(save_path)
	var empty_payload: Dictionary = empty_core.zone_mix_state(SEED)
	var empty_after: Dictionary = empty_core.world_save(save_path)
	var empty_after_text := FileAccess.get_file_as_string(save_path)
	readonly_ok = _check(bool(empty_before.get("ok", false)), "readonly.empty_save_before") and readonly_ok
	readonly_ok = _check(bool(empty_after.get("ok", false)), "readonly.empty_save_after") and readonly_ok
	readonly_ok = _check(not empty_before_text.contains("\"zones\""), "readonly.empty_no_zones_field") and readonly_ok
	readonly_ok = _check(empty_before_text == empty_after_text, "readonly.empty_bytes") and readonly_ok
	readonly_ok = _check(bool(empty_payload.get("ok", false)), "empty_payload.ok") and readonly_ok
	readonly_ok = _check(int(empty_payload.get("count", -1)) == 0, "empty_payload.count") and readonly_ok
	var empty_state: Dictionary = panel.refresh(empty_payload, -1)
	empty_ok = _check(bool(empty_state.get("empty", false)), "empty.state") and empty_ok
	empty_ok = _check(int(empty_state.get("total", -1)) == 0, "empty.total") and empty_ok
	empty_ok = _check(panel.rows().size() == 4, "empty.rows") and empty_ok
	empty_ok = _check(panel.empty_visible(), "empty.visible") and empty_ok
	empty_ok = _check(panel.empty_text().contains("No zoned cells yet"), "empty.text") and empty_ok
	empty_ok = _check(panel.scope_text().contains("Total city"), "empty.scope") and empty_ok
	empty_ok = _check(not panel.title_text().contains("!base.ui."), "empty.no_missing_key") and empty_ok
	empty_ok = _check(panel.total_text().contains("—"), "empty.total_dash") and empty_ok
	empty_ok = _check(panel.mix_text().contains("—"), "empty.mix_dash") and empty_ok
	empty_ok = _check(panel.row_text("residential").contains("—"), "empty.row_dash") and empty_ok
	empty_ok = _check(panel.row_a11y_name("residential").length() <= 120, "empty.a11y_bound") and empty_ok

	# 2. Multi-settlement fixture: Alpha around x=10, Beta around x=90, Gamma
	# empty. Each 4 m cell is attributed by its centre; a far cell stays in the
	# city total only.
	var core = TownsmithCore.new()
	var alpha_found: Dictionary = core.settlement_found(SEED, "Alpha", "player", 10, 10, 16)
	var beta_found: Dictionary = core.settlement_found(SEED, "Beta", "player", 90, 10, 16)
	var gamma_found: Dictionary = core.settlement_found(SEED, "Gamma", "player", -200, -200, 16)
	_ok_fixture(bool(alpha_found.get("ok", false)), "fixture.alpha")
	_ok_fixture(bool(beta_found.get("ok", false)), "fixture.beta")
	_ok_fixture(bool(gamma_found.get("ok", false)), "fixture.gamma")
	var alpha_id := int(alpha_found.get("settlement", {}).get("id", 1))
	var beta_id := int(beta_found.get("settlement", {}).get("id", 2))
	var gamma_id := int(gamma_found.get("settlement", {}).get("id", 3))

	var paint_ok := true
	paint_ok = paint_ok and bool(core.zone_paint(SEED, _packed([[0, 0], [1, 0], [2, 0], [3, 0]]), "residential").get("ok", false))
	paint_ok = paint_ok and bool(core.zone_paint(SEED, _packed([[0, 1], [1, 1]]), "commercial").get("ok", false))
	paint_ok = paint_ok and bool(core.zone_paint(SEED, _packed([[0, 2]]), "park").get("ok", false))
	paint_ok = paint_ok and bool(core.zone_paint(SEED, _packed([[20, 0], [21, 0], [22, 0]]), "industrial").get("ok", false))
	paint_ok = paint_ok and bool(core.zone_paint(SEED, _packed([[23, 0]]), "residential").get("ok", false))
	paint_ok = paint_ok and bool(core.zone_paint(SEED, _packed([[20, 1]]), "park").get("ok", false))
	paint_ok = paint_ok and bool(core.zone_paint(SEED, _packed([[100, 100]]), "residential").get("ok", false))
	_ok_fixture(paint_ok, "fixture.paint")

	var zones_before := str(core.zone_state(SEED).get("checksum", ""))
	var placements_before := str(core.world_placement_checksum())
	var settlements_before := str(core.settlements().get("checksum", ""))
	var payload: Dictionary = core.zone_mix_state(SEED)
	var payload_again: Dictionary = core.zone_mix_state(SEED)
	multi_ok = _check(bool(payload.get("ok", false)), "bridge.ok") and multi_ok
	multi_ok = _check(int(payload.get("count", -1)) == 13, "bridge.count") and multi_ok
	multi_ok = _check(
		str(payload.get("checksum", "")) == str(core.zone_state(SEED).get("checksum", "")),
		"bridge.checksum"
	) and multi_ok
	multi_ok = _check(str(payload) == str(payload_again), "bridge.deterministic") and multi_ok
	var counts: Dictionary = payload.get("counts", {})
	multi_ok = _check(
		int(counts.get("residential", -1)) == 6 and int(counts.get("commercial", -1)) == 2
			and int(counts.get("industrial", -1)) == 3 and int(counts.get("park", -1)) == 2
			and int(counts.get("total", -1)) == 13,
		"bridge.city_counts"
	) and multi_ok
	var mix: Dictionary = payload.get("mix", {})
	multi_ok = _check(
		int(mix.get("home_cells", -1)) == 6 and int(mix.get("work_cells", -1)) == 5
			and absf(float(mix.get("home_share", 0.0)) - 6.0 / 11.0) < 0.0001
			and absf(float(mix.get("work_share", 0.0)) - 5.0 / 11.0) < 0.0001,
		"bridge.city_mix"
	) and multi_ok
	var entries: Array = payload.get("settlements", [])
	multi_ok = _check(entries.size() == 3, "bridge.settlement_count") and multi_ok
	multi_ok = _check(
		int(payload.get("settlement_count", -1)) == 3,
		"bridge.settlement_count_field"
	) and multi_ok
	if entries.size() == 3:
		multi_ok = _check(
			int(entries[0].get("id", -1)) == alpha_id and str(entries[0].get("name", "")) == "Alpha"
				and int(entries[0].get("counts", {}).get("total", -1)) == 7
				and int(entries[0].get("counts", {}).get("residential", -1)) == 4
				and int(entries[0].get("counts", {}).get("commercial", -1)) == 2
				and int(entries[0].get("counts", {}).get("industrial", -1)) == 0
				and int(entries[0].get("counts", {}).get("park", -1)) == 1,
			"bridge.alpha"
		) and multi_ok
		multi_ok = _check(
			int(entries[1].get("id", -1)) == beta_id and str(entries[1].get("name", "")) == "Beta"
				and int(entries[1].get("counts", {}).get("total", -1)) == 5
				and int(entries[1].get("counts", {}).get("residential", -1)) == 1
				and int(entries[1].get("counts", {}).get("commercial", -1)) == 0
				and int(entries[1].get("counts", {}).get("industrial", -1)) == 3
				and int(entries[1].get("counts", {}).get("park", -1)) == 1,
			"bridge.beta"
		) and multi_ok
		multi_ok = _check(
			int(entries[2].get("id", -1)) == gamma_id and str(entries[2].get("name", "")) == "Gamma"
				and int(entries[2].get("counts", {}).get("total", -1)) == 0,
			"bridge.gamma"
		) and multi_ok
		var attributed := int(entries[0].get("counts", {}).get("total", 0)) \
			+ int(entries[1].get("counts", {}).get("total", 0)) \
			+ int(entries[2].get("counts", {}).get("total", 0))
		multi_ok = _check(attributed == 12, "bridge.outside_excluded") and multi_ok
	else:
		multi_ok = _check(false, "bridge.entries_missing") and multi_ok

	# 3. City-wide panel: four rows with counts and locale-formatted percentages,
	# total, mix context, and honest city-wide scope.
	var city_state: Dictionary = panel.refresh(payload, -1)
	rows_ok = _check(panel.rows().size() == 4, "city.rows") and rows_ok
	rows_ok = _check(str(city_state.get("scope", "")) == "city", "city.scope_state") and rows_ok
	rows_ok = _check(panel.scope_text().contains("Total city"), "city.scope_text") and rows_ok
	rows_ok = _check(not panel.empty_visible(), "city.no_empty") and rows_ok
	rows_ok = _check(panel.row_text("residential").contains("Residential: 6 cells · 46%"), "city.residential") and rows_ok
	rows_ok = _check(panel.row_text("commercial").contains("Commercial: 2 cells · 15%"), "city.commercial") and rows_ok
	rows_ok = _check(panel.row_text("industrial").contains("Industrial: 3 cells · 23%"), "city.industrial") and rows_ok
	rows_ok = _check(panel.row_text("park").contains("Park: 2 cells · 15%"), "city.park") and rows_ok
	percent_ok = _check(panel.row_text("residential").contains("46%"), "percent.residential") and percent_ok
	percent_ok = _check(panel.row_text("commercial").contains("15%"), "percent.commercial") and percent_ok
	rows_ok = _check(panel.total_text().contains("Total zoned cells: 13"), "city.total") and rows_ok
	rows_ok = _check(
		panel.mix_text().contains("Home 55% · Work 45% · park neutral"),
		"city.mix"
	) and rows_ok
	rows_ok = _check(panel.row_a11y_name("residential").contains("6 cells"), "city.a11y_name") and rows_ok
	rows_ok = _check(panel.row_a11y_description("residential").contains("total city"), "city.a11y_desc") and rows_ok

	# 4. Per-settlement panel switches with the selected id and labels the
	# centre-attribution rule. A true zero kind shows 0 / 0%.
	var alpha_state: Dictionary = panel.refresh(payload, alpha_id)
	var alpha_ok := true
	alpha_ok = _check(str(alpha_state.get("scope", "")) == "settlement", "multi.alpha_scope") and alpha_ok
	alpha_ok = _check(str(alpha_state.get("settlement_name", "")) == "Alpha", "multi.alpha_name") and alpha_ok
	alpha_ok = _check(int(alpha_state.get("total", -1)) == 7, "multi.alpha_total") and alpha_ok
	alpha_ok = _check(
		panel.scope_text().contains("Settlement: Alpha")
			and panel.scope_text().contains("cells attributed by centre"),
		"multi.alpha_scope_text"
	) and alpha_ok
	alpha_ok = _check(panel.row_text("residential").contains("4 cells · 57%"), "multi.alpha_residential") and alpha_ok
	alpha_ok = _check(panel.row_text("industrial").contains("0 cells · 0%"), "multi.alpha_zero") and alpha_ok
	alpha_ok = _check(panel.total_text().contains("Total zoned cells: 7"), "multi.alpha_total_text") and alpha_ok
	percent_ok = _check(panel.row_text("residential").contains("57%"), "percent.alpha") and percent_ok
	var beta_state: Dictionary = panel.refresh(payload, beta_id)
	var beta_ok := true
	beta_ok = _check(str(beta_state.get("settlement_name", "")) == "Beta", "multi.beta_name") and beta_ok
	beta_ok = _check(int(beta_state.get("total", -1)) == 5, "multi.beta_total") and beta_ok
	beta_ok = _check(panel.row_text("industrial").contains("3 cells · 60%"), "multi.beta_industrial") and beta_ok
	beta_ok = _check(panel.row_text("commercial").contains("0 cells · 0%"), "multi.beta_zero") and beta_ok
	beta_ok = _check(panel.scope_text().contains("Settlement: Beta"), "multi.beta_scope_text") and beta_ok
	multi_ok = _check(alpha_ok and beta_ok, "multi.switch") and multi_ok

	# 5. Selected settlement with no painted cells: named empty state, dashes,
	# and the settlement scope label.
	var gamma_state: Dictionary = panel.refresh(payload, gamma_id)
	empty_ok = _check(bool(gamma_state.get("empty", false)), "empty.selected_state") and empty_ok
	empty_ok = _check(int(gamma_state.get("total", -1)) == 0, "empty.selected_total") and empty_ok
	empty_ok = _check(panel.empty_visible(), "empty.selected_visible") and empty_ok
	empty_ok = _check(panel.empty_text().contains("No zoned cells yet"), "empty.selected_text") and empty_ok
	empty_ok = _check(panel.scope_text().contains("Settlement: Gamma"), "empty.selected_scope") and empty_ok
	empty_ok = _check(panel.row_text("park").contains("—"), "empty.selected_row") and empty_ok
	empty_ok = _check(panel.total_text().contains("—"), "empty.selected_total_dash") and empty_ok
	# Unavailable payload stays explicit rather than showing a fake zero.
	var unavailable_state: Dictionary = panel.refresh({"ok": false}, -1)
	empty_ok = _check(not bool(unavailable_state.get("available", true)), "unavailable.state") and empty_ok
	empty_ok = _check(not panel.empty_visible(), "unavailable.no_empty") and empty_ok
	empty_ok = _check(panel.scope_text().contains("Zone mix unavailable"), "unavailable.scope") and empty_ok
	empty_ok = _check(panel.total_text().contains("—"), "unavailable.total_dash") and empty_ok

	# 6. Refresh reuses nodes and stays read-only.
	panel.refresh(payload, -1)
	var child_count := panel.get_child_count()
	for _index in 20:
		panel.refresh(payload, -1)
	rows_ok = _check(panel.get_child_count() == child_count, "readonly.no_new_nodes") and rows_ok

	# 7. Pad focus ring over the four rows; Accept is read-only and changes no
	# state or bridge checksum.
	pad_ok = _check(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _check(panel.focus_first(), "pad.focus_first") and pad_ok
	pad_ok = _check(panel.focused_index() == 0, "pad.focus_index_zero") and pad_ok
	for index in range(1, 4):
		pad_ok = _check(
			panel.handle_pad("ui_down") and panel.focused_index() == index,
			"pad.down_%d" % index
		) and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 0, "pad.down_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == 3, "pad.up_wrap") and pad_ok
	var row_text_before := panel.row_text("residential")
	var panel_state_before := str(panel.state())
	pad_ok = _check(panel.handle_pad("ui_accept"), "pad.accept") and pad_ok
	pad_ok = _check(panel.row_text("residential") == row_text_before, "pad.accept_readonly_row") and pad_ok
	pad_ok = _check(str(panel.state()) == panel_state_before, "pad.accept_readonly_state") and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok
	pad_ok = _check(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _check(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	for row in panel.rows():
		pad_ok = _check(row.focus_mode == Control.FOCUS_ALL, "pad.focus_mode") and pad_ok
		row.release_focus()

	# 8. Read-only bridge/panel calls leave every store checksum untouched.
	rows_ok = _check(str(core.zone_state(SEED).get("checksum", "")) == zones_before, "readonly.zones") and rows_ok
	rows_ok = _check(str(core.world_placement_checksum()) == placements_before, "readonly.placements") and rows_ok
	rows_ok = _check(str(core.settlements().get("checksum", "")) == settlements_before, "readonly.settlements") and rows_ok
	readonly_ok = _check(
		str(core.zone_state(SEED).get("checksum", "")) == zones_before
			and str(core.world_placement_checksum()) == placements_before
			and str(core.settlements().get("checksum", "")) == settlements_before,
		"readonly.checksums"
	) and readonly_ok

	# 9. EN/DE labels, numbers, empty state, bounded a11y names, and the
	# pseudo-locale string bound for every new key.
	for key in ["residential", "commercial", "industrial", "park"]:
		locale_ok = _check(
			panel.row_a11y_name(key).length() <= 120 and not panel.row_a11y_name(key).is_empty(),
			"locale.en_a11y_%s" % key
		) and locale_ok
		locale_ok = _check(panel.row_a11y_description(key).length() <= 240, "locale.en_desc_%s" % key) and locale_ok
	locale_ok = _check(panel.row_a11y_name("residential").contains("6 cells"), "locale.en_a11y_name") and locale_ok
	locale_ok = _check(panel.row_a11y_description("residential").contains("total city"), "locale.en_a11y_desc") and locale_ok

	i18n.set_locale("de")
	panel.refresh(payload, -1)
	locale_ok = _check(panel.title_text().contains("Zonenmix"), "locale.de_title") and locale_ok
	locale_ok = _check(panel.scope_text().contains("Gesamtstadt"), "locale.de_scope") and locale_ok
	locale_ok = _check(panel.row_text("residential").contains("Wohngebiet"), "locale.de_row_name") and locale_ok
	locale_ok = _check(panel.row_text("residential").contains("6 Zellen"), "locale.de_row_count") and locale_ok
	locale_ok = _check(panel.row_text("residential").contains("46%"), "locale.de_row_percent") and locale_ok
	locale_ok = _check(panel.total_text().contains("Zonenzellen gesamt: 13"), "locale.de_total") and locale_ok
	locale_ok = _check(panel.mix_text().contains("Wohnen") and panel.mix_text().contains("Arbeiten"), "locale.de_mix") and locale_ok
	locale_ok = _check(panel.row_a11y_name("residential").length() <= 120, "locale.de_a11y_bound") and locale_ok
	panel.refresh(payload, gamma_id)
	locale_ok = _check(panel.empty_text().contains("Noch keine Zonenzellen"), "locale.de_empty") and locale_ok
	locale_ok = _check(panel.scope_text().contains("Siedlung: Gamma"), "locale.de_scope_settlement") and locale_ok
	locale_ok = _check(not panel.row_text("residential").contains("!base.ui."), "locale.de_no_missing_key") and locale_ok
	i18n.set_locale("en")
	panel.refresh(payload, -1)

	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	for key in I18N_KEYS:
		var en_text := str(en.raw(key, "en"))
		var de_text := str(de.raw(key, "de"))
		locale_ok = _check(not en_text.is_empty() and not de_text.is_empty(), "i18n.nonempty_%s" % key) and locale_ok
		locale_ok = _check(str(en.t(key, {})) != "" and not str(de.t(key, {})).begins_with("!"), "i18n.resolve_%s" % key) and locale_ok
		var pseudo_len := maxi(en_text.length() + 2, ceili(float(en_text.length()) * 1.3))
		locale_ok = _check(pseudo_len <= 120, "i18n.pseudo_bound_%s" % key) and locale_ok
	for key in ["base.ui.zone_mix.title", "base.ui.zone_mix.scope_city", "base.ui.zone_mix.row", "base.ui.zone_mix.empty"]:
		locale_ok = _check(str(en.raw(key, "en")) != str(de.raw(key, "de")), "i18n.differs_%s" % key) and locale_ok

	_remove_tree(base)
	var flags := {
		"rows": 4 if rows_ok else 0,
		"empty": 1 if empty_ok else 0,
		"percent": 1 if percent_ok else 0,
		"multi": 1 if multi_ok else 0,
		"readonly": 1 if readonly_ok else 0,
		"pad": 1 if pad_ok else 0,
		"i18n": 1 if locale_ok else 0,
	}
	if _failures.is_empty():
		print(
			"ZONE_MIX status=ok checks=%d rows=%d empty=%d percent=%d multi=%d readonly=%d pad=%d i18n=%d"
			% [
				_checks,
				flags["rows"],
				flags["empty"],
				flags["percent"],
				flags["multi"],
				flags["readonly"],
				flags["pad"],
				flags["i18n"],
			]
		)
		print("ZONE_MIX_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("ZONE_MIX_FAIL %s" % failure)
	print(
		"ZONE_MIX status=failed checks=%d rows=%d empty=%d percent=%d multi=%d readonly=%d pad=%d i18n=%d"
		% [
			_checks,
			flags["rows"],
			flags["empty"],
			flags["percent"],
			flags["multi"],
			flags["readonly"],
			flags["pad"],
			flags["i18n"],
		]
	)
	print("ZONE_MIX_SMOKE status=failed")
	get_tree().quit(1)


func _ok_fixture(condition: bool, label: String) -> void:
	if not condition:
		_failures.append(label)
