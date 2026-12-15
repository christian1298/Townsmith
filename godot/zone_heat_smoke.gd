extends Node

## Headless contract for zone demand heat hints (docs/02, docs/100 B-59).
##
## Boots the real world scene and checks the read-only heat tint:
##   empty    - no city data draws no tint
##   demand   - housing-short city paints green residential + red commercial/industrial
##   legend   - legend line names green/amber/red and the gaps in EN/DE
##   readonly - refresh, zone mode, photo mode, and 1 Hz ticks change no store
##   pad      - pad zone stroke still works and focus stays on the build strip
##   reduced  - static markers: no tween and identical cells across refreshes
##
## Prints once:
##   ZONE_HEAT status=ok checks=<n> empty=1 demand=1 legend=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const CELLS := {
	"residential": Vector2i(45, 29),
	"commercial": Vector2i(46, 29),
	"industrial": Vector2i(47, 29),
	"park": Vector2i(48, 29),
	"offroad": Vector2i(60, 60),
}

var _checks := 0
var _failures: PackedStringArray = []
var _world

func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition

func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(cell.x)
		out.append(cell.y)
	return out

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()

func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.i18n.set_locale("en")
	var overlay = _world.zone_overlay
	if not _check(overlay != null, "overlay.node"):
		return _report()

	var core = _world.core
	var i18n = _world.i18n
	# Fixture road: the frontage cells are deterministic from its geometry.
	var road_ok: bool = bool(_world._add_road(180, 125, 200, 125).get("ok", false))
	if not _check(road_ok, "fixture.road"):
		return _report()
	# Paint a row of cells along the road frontage plus one off-road cell.
	var painted_ok := true
	for kind in ["residential", "commercial", "industrial", "park"]:
		var res: Dictionary = core.zone_paint(
			SEED, _packed([CELLS[kind]]), kind
		)
		painted_ok = painted_ok and bool(res.get("ok", false))
	painted_ok = painted_ok and bool(
		core.zone_paint(SEED, _packed([CELLS["offroad"]]), "residential").get("ok", false)
	)
	if not _check(painted_ok, "fixture.paint"):
		return _report()
	var zones_before := str(core.zone_state(SEED).get("checksum", ""))
	var placements_before := str(core.world_placement_checksum())
	_check(zones_before != "", "fixture.checksum")

	# 1. Empty city: no data -> no tint, no fabricated gap.
	overlay.set_heat_active(true)
	var empty_state: Dictionary = overlay.refresh_heat(core, SEED, {})
	var empty_ok := true
	empty_ok = _check(not bool(empty_state.get("available", true)), "empty.available") and empty_ok
	empty_ok = _check(int(empty_state.get("cells", -1)) == 0, "empty.cells") and empty_ok
	empty_ok = _check(overlay.heat_count() == 0, "empty.count") and empty_ok
	empty_ok = _check(overlay.heat_legend_text().contains("—"), "empty.legend_dash") and empty_ok
	empty_ok = _check(not (overlay._heat_instance as Node3D).visible, "empty.hidden") and empty_ok
	_check(empty_ok, "marker.empty")

	# 2. Housing-short city: pop 40 vs 10 homes (gap 30); workers 10 vs 100 jobs.
	var city_short := {
		"ok": true,
		"population": 40,
		"housing_capacity": 10,
		"jobs": 100,
		"employed": 5,
		"unemployed": 5,
	}
	var short_state: Dictionary = overlay.refresh_heat(core, SEED, city_short)
	var by_heat: Dictionary = short_state.get("by_heat", {})
	var demand_ok := true
	demand_ok = _check(bool(short_state.get("available", false)), "demand.available") and demand_ok
	demand_ok = _check(int(short_state.get("cells", 0)) == 3, "demand.cells") and demand_ok
	demand_ok = _check(int(by_heat.get("demand", 0)) == 1, "demand.green_count") and demand_ok
	demand_ok = _check(int(by_heat.get("over", 0)) == 2, "demand.red_count") and demand_ok
	var res_entry := _cell_entry(overlay, CELLS["residential"])
	var com_entry := _cell_entry(overlay, CELLS["commercial"])
	var ind_entry := _cell_entry(overlay, CELLS["industrial"])
	demand_ok = _check(str(res_entry.get("heat", "")) == "demand", "demand.residential_green") and demand_ok
	demand_ok = _check(str(com_entry.get("heat", "")) == "over", "demand.commercial_red") and demand_ok
	demand_ok = _check(str(ind_entry.get("heat", "")) == "over", "demand.industrial_red") and demand_ok
	demand_ok = _check(
		(res_entry.get("color", Color.BLACK) as Color).is_equal_approx(overlay.heat_color("demand")),
		"demand.residential_color"
	) and demand_ok
	demand_ok = _check(
		(com_entry.get("color", Color.BLACK) as Color).is_equal_approx(overlay.heat_color("over")),
		"demand.commercial_color"
	) and demand_ok
	demand_ok = _check(_cell_entry(overlay, CELLS["park"]).is_empty(), "demand.park_skipped") and demand_ok
	demand_ok = _check(_cell_entry(overlay, CELLS["offroad"]).is_empty(), "demand.road_filter") and demand_ok
	demand_ok = _check(overlay.heat_legend_text().contains("30"), "demand.legend_gap") and demand_ok
	_check(demand_ok, "marker.demand")

	# Balanced city -> amber; then back to the short fixture.
	var city_bal := {
		"ok": true,
		"population": 10,
		"housing_capacity": 10,
		"jobs": 10,
		"employed": 5,
		"unemployed": 5,
	}
	overlay.refresh_heat(core, SEED, city_bal)
	var bal_entry := _cell_entry(overlay, CELLS["residential"])
	_check(str(bal_entry.get("heat", "")) == "balanced", "balanced.amber")

	# 3. Toggling the painted kind changes the tint (residential -> commercial).
	overlay.refresh_heat(core, SEED, city_short)
	core.zone_paint(SEED, _packed([CELLS["residential"]]), "commercial")
	var toggled: Dictionary = overlay.refresh_heat(core, SEED, city_short)
	var toggled_entry := _cell_entry(overlay, CELLS["residential"])
	_check(
		str(toggled_entry.get("kind", "")) == "commercial"
		and str(toggled_entry.get("heat", "")) == "over"
		and int(toggled.get("by_heat", {}).get("over", 0)) == 3,
		"kind_toggle.updates"
	)
	# Deliberate paint moved the checksum; capture the baseline for read-only.
	zones_before = str(core.zone_state(SEED).get("checksum", ""))

	# 4. Legend EN/DE and static markers under Reduced motion.
	var legend_ok := true
	var en_legend: String = overlay.heat_legend_text()
	legend_ok = _check(
		en_legend.contains("green") and en_legend.contains("amber")
		and en_legend.contains("red") and en_legend.contains("30"),
		"legend.en_colors"
	) and legend_ok
	legend_ok = _check(
		overlay.heat_legend_label().text == en_legend, "legend.label_matches"
	) and legend_ok
	_world.i18n.set_locale("de")
	overlay.configure(_world.i18n)
	var de_legend: String = overlay.heat_legend_text()
	legend_ok = _check(
		de_legend.contains("grün") and de_legend.contains("bernstein")
		and de_legend.contains("rot") and de_legend.contains("30") and de_legend.contains("Lücken"),
		"legend.de_colors"
	) and legend_ok
	legend_ok = _check(de_legend != en_legend and not de_legend.contains("!base.ui."), "legend.de_differs") and legend_ok
	_world.i18n.set_locale("en")
	overlay.configure(_world.i18n)
	_check(legend_ok, "marker.legend")

	var reduced_ok := true
	var sig_before := _signature(overlay)
	overlay.refresh_heat(core, SEED, city_short)
	var sig_after := _signature(overlay)
	reduced_ok = _check(sig_before == sig_after, "reduced.stable") and reduced_ok
	reduced_ok = _check(_count_tweens(overlay) == 0, "reduced.no_tween") and reduced_ok
	reduced_ok = _check(not (overlay._heat_instance as Node3D).is_queued_for_deletion(), "reduced.static_node") and reduced_ok
	_check(reduced_ok, "reduced.static")

	# 5. EN/DE keys render without fallback in both locales.
	var i18n_ok := true
	for locale in ["en", "de"]:
		var tr = WorldI18n.new(locale)
		for key in ["base.ui.world.zone_heat_legend", "base.ui.world.zone_heat_a11y"]:
			var text := str(tr.t(key, {
				"housing_gap": "30", "jobs_gap": "0", "legend": en_legend,
			}))
			i18n_ok = _check(
				not text.is_empty() and not text.begins_with("!"),
				"i18n_%s_%s" % [locale, key.get_slice(".", 3)]
			) and i18n_ok
			i18n_ok = _check(text.length() <= 240, "i18n_%s_len" % locale) and i18n_ok
	_check(i18n_ok, "marker.i18n")

	# 6. World wiring: pad focus, once-only a11y, ~1 Hz refresh, hide on exit/photo.
	_world._ensure_focus_owner()
	var focus_before := _focus_owner()
	var accepted_before: int = _world.toast_a11y.accepted_count()
	var heat_refreshes_before: int = _world.zone_heat_refresh_count
	_world._toggle_zone_mode()
	var zone_entered_ok := true
	zone_entered_ok = _check(_world.zone_mode, "zone.entered") and zone_entered_ok
	zone_entered_ok = _check(overlay.heat_active(), "zone.heat_active") and zone_entered_ok
	zone_entered_ok = _check(_focus_owner() == focus_before, "zone.focus_unchanged") and zone_entered_ok
	zone_entered_ok = _check(
		_world.zone_heat_refresh_count > heat_refreshes_before, "zone.enter_refresh"
	) and zone_entered_ok
	zone_entered_ok = _check(
		_world.toast_a11y.accepted_count() == accepted_before + 1, "zone.a11y_once"
	) and zone_entered_ok
	var accepted_after_enter: int = _world.toast_a11y.accepted_count()
	var refreshes_after_enter: int = _world.zone_heat_refresh_count
	_world._process(1.0)
	zone_entered_ok = _check(
		_world.zone_heat_refresh_count > refreshes_after_enter, "zone.one_hz_refresh"
	) and zone_entered_ok
	zone_entered_ok = _check(
		_world.toast_a11y.accepted_count() == accepted_after_enter, "zone.a11y_not_spam"
	) and zone_entered_ok
	zone_entered_ok = _check(_focus_owner() == focus_before, "zone.focus_after_tick") and zone_entered_ok
	# Paint via the pad path and undo; the checksum returns to baseline.
	_world.target_x = 208.0
	_world.target_z = 125.0
	var pad_start: bool = _world._dispatch_gamepad("ui_accept")
	var pad_end: bool = _world._dispatch_gamepad("ui_accept")
	var pad_changed := str(core.zone_state(SEED).get("checksum", "")) != zones_before
	var pad_undone: bool = _world._undo_zone_brush()
	var pad_ok := true
	pad_ok = _check(pad_start and pad_end, "pad.stroke") and pad_ok
	pad_ok = _check(pad_changed, "pad.painted") and pad_ok
	pad_ok = _check(pad_undone, "pad.undo") and pad_ok
	pad_ok = _check(
		str(core.zone_state(SEED).get("checksum", "")) == zones_before, "pad.checksum_restored"
	) and pad_ok
	pad_ok = _check(_focus_owner() == focus_before, "pad.focus_unchanged") and pad_ok
	_check(pad_ok, "marker.pad")

	# Photo and exit hide the layer and clear the tint.
	_world._enter_photo_mode()
	var photo_hidden: bool = _world._editing_blocked() and not overlay.heat_active() \
		and overlay.heat_count() == 0 and not (overlay._heat_instance as Node3D).visible
	_world._exit_photo_mode()
	# Photo mode's own hide/restore owns focus while it is open; prove the
	# zone exit path itself never moves focus afterwards.
	_world._ensure_focus_owner()
	var focus_before_exit := _focus_owner()
	_world._exit_zone_mode()
	var exit_ok := _check(photo_hidden, "photo.hidden")
	exit_ok = _check(not _world.zone_mode, "exit.zone_mode") and exit_ok
	exit_ok = _check(not overlay.heat_active() and overlay.heat_count() == 0, "exit.hidden") and exit_ok
	exit_ok = _check(_focus_owner() == focus_before_exit, "exit.focus_unchanged") and exit_ok
	_check(exit_ok, "photo_exit")

	# 7. Read-only checksums across every heat refresh and mode toggle.
	var readonly_ok := true
	readonly_ok = _check(
		str(core.zone_state(SEED).get("checksum", "")) == zones_before, "readonly.zones"
	) and readonly_ok
	readonly_ok = _check(
		str(core.world_placement_checksum()) == placements_before, "readonly.placements"
	) and readonly_ok
	readonly_ok = _check(_count_tweens(overlay) == 0, "readonly.no_tween") and readonly_ok
	_check(readonly_ok, "marker.readonly")

	if empty_ok and demand_ok and legend_ok and readonly_ok and pad_ok and i18n_ok:
		_report()
	else:
		_report()

func _cell_entry(overlay, cell: Vector2i) -> Dictionary:
	for entry in overlay.heat_cells():
		if int(entry.get("x", -999999)) == cell.x and int(entry.get("z", -999999)) == cell.y:
			return entry
	return {}

func _signature(overlay) -> String:
	var parts: Array[String] = []
	for entry in overlay.heat_cells():
		parts.append("%d,%d:%s:%s" % [
			int(entry.get("x", 0)), int(entry.get("z", 0)),
			str(entry.get("kind", "")), str(entry.get("heat", "")),
		])
	return "|".join(parts)

func _focus_owner() -> Control:
	var owner := get_viewport().gui_get_focus_owner()
	return owner

func _count_tweens(_node: Node) -> int:
	return get_tree().get_processed_tweens().size()

func _report() -> void:
	if _failures.is_empty():
		print(
			"ZONE_HEAT status=ok checks=%d empty=1 demand=1 legend=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		print("ZONE_HEAT status=error checks=%d failed=%s" % [_checks, ",".join(_failures)])
		get_tree().quit(1)
