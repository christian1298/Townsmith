extends SceneTree

## Headless RTL mirroring contract for the benchmark report screen
## (`bench_screen.gd`) and Q-101 playtest capture form (`playtest_capture.gd`)
## (docs/16 §11c).
##
## Runs the real scenes at 1920x1080 with an isolated data directory and
## checks for each screen:
## - EN baseline: LTR roots/controls, text/data fields, geometry, and labels;
## - DE: stays LTR, localized labels change, then EN restores exact geometry;
## - RTL pack (`"direction": "rtl"`) with English fallback: mirrored panels,
##   cards, rows, buttons, columns, toolbars, and popups;
## - pseudo-RTL table: bidi-safe localized labels, numeric/data runs, graph
##   axes, paths, route ids, option metadata, and field values stay readable;
## - focus/keyboard/pad/action paths on the mirrored layouts;
## - explicit LTR pack override and exact EN restoration.
##
## Run with:
##   godot --headless --path godot --script res://rtl_benchmark_screens_smoke.gd \
##     -- --pseudo-rtl=/path/to/pseudo_rtl.json --playback-route=/path/route.json
##
## `scripts/smoke_rtl_benchmark_screens.sh` builds the pseudo-RTL table and
## asserts:
##   RTL_BENCHMARK_SCREENS status=ok checks=<n> rtl=1 en=1 pad=1 layout=1 data=1 i18n=1
## plus `RTL_BENCHMARK_SCREENS_SMOKE OK`.

const BenchScene = preload("res://bench_screen.tscn")
const PlaytestScene = preload("res://playtest_capture.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const BenchRoute = preload("res://bench_route.gd")

const PACK_DIR_NAME := "rtl_benchmark_screens_packs"
const VIEWPORT := Vector2i(1920, 1080)

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _pseudo: Dictionary = {}
var _pack_dir := ""
var _bench
var _playtest
var _width := float(VIEWPORT.x)


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _arg_value(args: PackedStringArray, prefix: String) -> String:
	for arg in args:
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func _frames(count: int = 2) -> void:
	for _index in count:
		await process_frame


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _mirrored_x(en: Rect2, rtl: Rect2, width: float, tolerance := 1.5) -> bool:
	return absf(rtl.position.x - (width - en.end.x)) <= tolerance \
		and absf(rtl.size.x - en.size.x) <= tolerance


func _same_rect(a: Rect2, b: Rect2, tolerance := 0.75) -> bool:
	return absf(a.position.x - b.position.x) <= tolerance \
		and absf(a.position.y - b.position.y) <= tolerance \
		and absf(a.size.x - b.size.x) <= tolerance \
		and absf(a.size.y - b.size.y) <= tolerance


func _inside_horizontal(rect: Rect2, width: float, tolerance := 1.0) -> bool:
	return rect.position.x >= -tolerance and rect.end.x <= width + tolerance


func _has_bidi(text: String) -> bool:
	return text.contains("\u2067") and text.contains("\u200f") \
		and text.contains("«") and text.contains("»") and text.contains("\u2069")


func _has_digit(text: String) -> bool:
	for ch in "0123456789":
		if text.contains(ch):
			return true
	return false


func _named(node: Node, node_name: String) -> Control:
	if node == null:
		return null
	var found := node.find_child(node_name, true, false)
	return found as Control


func _named_all(node: Node, node_name: String) -> Array:
	var out: Array = []
	_collect_named(node, node_name, out)
	return out


func _collect_named(node: Node, node_name: String, out: Array) -> void:
	if node == null:
		return
	if node.name == node_name:
		out.append(node)
	for child in node.get_children():
		_collect_named(child, node_name, out)


func _descendants(node: Node) -> Array:
	var out: Array = []
	_collect_descendants(node, out)
	return out


func _collect_descendants(node: Node, out: Array) -> void:
	for child in node.get_children():
		out.append(child)
		_collect_descendants(child, out)


func _all_text(node: Node) -> String:
	var parts: Array[String] = []
	for child in _descendants(node):
		if child is Label:
			parts.append((child as Label).text)
		elif child is Button:
			parts.append((child as Button).text)
		elif child is LineEdit:
			parts.append((child as LineEdit).text)
			parts.append((child as LineEdit).placeholder_text)
		elif child is TextEdit:
			parts.append((child as TextEdit).text)
			parts.append((child as TextEdit).placeholder_text)
		if child is OptionButton:
			var select := child as OptionButton
			for index in range(select.item_count):
				parts.append(select.get_item_text(index))
	return "\n".join(parts)


func _write_pack(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data))
	file.close()


func _remove_dir_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var child := path.path_join(name)
		if dir.current_is_dir():
			_remove_dir_tree(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _load_pseudo() -> void:
	var path := _arg_value(OS.get_cmdline_user_args(), "--pseudo-rtl=")
	_check(not path.is_empty(), "pseudo.path")
	if path.is_empty() or not FileAccess.file_exists(path):
		_check(false, "pseudo.file")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(parsed is Dictionary, "pseudo.parse")
	if not (parsed is Dictionary):
		return
	_pseudo = parsed
	_check(not _pseudo.is_empty(), "pseudo.nonempty")
	_check(_has_bidi(str(_pseudo.get("base.ui.bench_screen.title", ""))), "pseudo.bench_bidi")
	_check(_has_bidi(str(_pseudo.get("base.ui.playtest_capture.title_q101", ""))), "pseudo.capture_bidi")


func _setup_pack_dir() -> void:
	_pack_dir = OS.get_user_data_dir().path_join(PACK_DIR_NAME)
	_remove_dir_tree(_pack_dir)
	DirAccess.make_dir_recursive_absolute(_pack_dir)
	_write_pack(_pack_dir.path_join("ar.json"), {
		"code": "ar",
		"name": "RTL benchmark smoke",
		"version": 1,
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "RTL benchmark smoke"},
	})
	_write_pack(_pack_dir.path_join("fr.json"), {
		"code": "fr",
		"name": "LTR benchmark smoke",
		"version": 1,
		"direction": "ltr",
		"keys": {"base.ui.menu.title": "LTR benchmark smoke"},
	})
	WorldI18n.set_language_pack_dir(_pack_dir, true)


func _key_event(keycode: int, pressed := true) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = pressed
	return event


func _check_ltr_field(control: Control, label: String) -> void:
	_check(control != null, label + "_present")
	if control == null:
		return
	_check(
		control.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and not control.is_layout_rtl(),
		label + "_layout_ltr"
	)
	if control is Label:
		_check((control as Label).text_direction == Control.TEXT_DIRECTION_LTR,
			label + "_text_ltr")
	elif control is Button:
		_check((control as Button).text_direction == Control.TEXT_DIRECTION_LTR,
			label + "_text_ltr")
	elif control is LineEdit:
		_check((control as LineEdit).text_direction == Control.TEXT_DIRECTION_LTR,
			label + "_text_ltr")
	elif control is TextEdit:
		_check((control as TextEdit).text_direction == Control.TEXT_DIRECTION_LTR,
			label + "_text_ltr")


# --- Benchmark screen ------------------------------------------------------

func _bench_controls(screen) -> Dictionary:
	var out := {}
	var rows: Array = screen._playback_rows
	out["root"] = screen
	out["title"] = _named(screen, "BenchTitle")
	out["overall"] = _named(screen, "OverallPanel")
	out["overall_rating"] = _named(screen, "OverallRating")
	out["cards"] = _named(screen, "SceneCards")
	out["card_early"] = _named(screen, "SceneCard_early")
	out["card_mid"] = _named(screen, "SceneCard_mid")
	out["card_late"] = _named(screen, "SceneCard_late")
	out["graph_early"] = _named(out["card_early"], "FrameGraph")
	out["graph_mid"] = _named(out["card_mid"], "FrameGraph")
	out["graph_late"] = _named(out["card_late"], "FrameGraph")
	out["playback"] = _named(screen, "PlaybackPanel")
	out["playback_title"] = screen._playback_title
	out["playback_subtitle"] = screen._playback_subtitle
	out["playback_status"] = screen._playback_status
	out["playback_progress"] = screen._playback_progress
	out["playback_pause"] = screen._playback_pause
	out["playback_stop"] = screen._playback_stop
	out["playback_reset"] = screen._playback_reset
	if rows.size() == 3:
		out["row_early"] = rows[0]["button"]
		out["row_mid"] = rows[1]["button"]
		out["row_late"] = rows[2]["button"]
		out["play_early"] = rows[0]["play"]
		out["play_mid"] = rows[1]["play"]
		out["play_late"] = rows[2]["play"]
	out["gate"] = _named(screen, "ReferenceGateCard")
	out["gate_render"] = _named(screen, "ReferenceGate_render")
	out["gate_cohort"] = _named(screen, "ReferenceGate_cohort")
	out["footer"] = _named(screen, "BenchFooter")
	out["export"] = _named(screen, "ExportButton")
	out["run"] = _named(screen, "RunButton")
	out["export_status"] = screen._export_status
	out["run_status"] = screen._run_status
	return out


func _bench_rects(screen) -> Dictionary:
	var rects := {}
	var controls := _bench_controls(screen)
	for key in controls:
		if key in ["graph_early", "graph_mid", "graph_late"]:
			continue
		rects[key] = _rect(controls[key])
	return rects


func _check_bench_tree(phase: String, expect_rtl: bool) -> void:
	var controls := _bench_controls(_bench)
	var inherited := [
		"root", "title", "overall", "cards", "card_early", "card_mid", "card_late",
		"playback", "playback_title", "playback_subtitle", "playback_pause",
		"playback_stop", "playback_reset", "gate", "gate_render", "gate_cohort",
		"footer", "export", "run",
	]
	var ltr_controls := [
		"overall_rating", "playback_status", "playback_progress",
		"row_early", "row_mid", "row_late", "export_status", "run_status",
	]
	for key in inherited:
		var control = controls.get(key)
		_check(control is Control and is_instance_valid(control), "%s.%s_present" % [phase, key])
		if control is Control:
			_check((control as Control).is_layout_rtl() == expect_rtl,
				"%s.%s_dir" % [phase, key])
	for key in ltr_controls:
		_check_ltr_field(controls.get(key) as Control, "%s.%s" % [phase, key])
	for graph_key in ["graph_early", "graph_mid", "graph_late"]:
		var graph: Control = controls.get(graph_key)
		_check(graph != null, "%s.%s_present" % [phase, graph_key])
		if graph != null:
			_check(graph.layout_direction == Control.LAYOUT_DIRECTION_LTR,
				"%s.%s_axis_ltr" % [phase, graph_key])
			_check(graph.size.x > 0.0 and graph.size.y > 0.0,
				"%s.%s_geometry" % [phase, graph_key])
			_check(_inside_horizontal(graph.get_global_rect(), _width),
				"%s.%s_inside" % [phase, graph_key])
	for row_key in ["row_early", "row_mid", "row_late"]:
		_check_ltr_field(controls.get(row_key) as Control, "%s.%s" % [phase, row_key])


func _check_bench_ltr_data(phase: String) -> void:
	var controls := _bench_controls(_bench)
	for key in ["card_early", "card_mid", "card_late", "overall", "gate", "playback"]:
		var root: Node = controls.get(key)
		if root == null:
			continue
		for child in _descendants(root):
			if child is Label:
				var label := child as Label
				var text := label.text
				if _has_digit(text) or text.contains("FPS") or text.contains("ms") \
						or text.contains(".json") or text.contains("p50") \
						or text.contains("blake3"):
					_check(
						label.layout_direction == Control.LAYOUT_DIRECTION_LTR
							and label.text_direction == Control.TEXT_DIRECTION_LTR,
						"%s.data_label_ltr: %s" % [phase, text]
					)
	var export_status: Label = controls["export_status"]
	_check(export_status.text.contains(_bench.output_path), phase + ".export_path")
	var run_status: Label = controls["run_status"]
	_check(run_status.text.length() > 0, phase + ".run_status_text")


func _check_bench_order(phase: String, expect_rtl: bool) -> void:
	var controls := _bench_controls(_bench)
	var early := _rect(controls["card_early"])
	var late := _rect(controls["card_late"])
	var row_early := _rect(controls["row_early"])
	var play_early := _rect(controls["play_early"])
	var pause := _rect(controls["playback_pause"])
	var stop := _rect(controls["playback_stop"])
	var reset := _rect(controls["playback_reset"])
	var gate_render := _rect(controls["gate_render"])
	var gate_cohort := _rect(controls["gate_cohort"])
	var export := _rect(controls["export"])
	var run := _rect(controls["run"])
	if expect_rtl:
		_check(early.position.x > late.position.x, phase + ".cards_rtl")
		_check(play_early.position.x < row_early.position.x, phase + ".play_row_rtl")
		_check(pause.position.x > stop.position.x and stop.position.x > reset.position.x,
			phase + ".controls_rtl")
		_check(gate_render.position.x > gate_cohort.position.x, phase + ".gate_cards_rtl")
		_check(export.position.x > run.position.x, phase + ".footer_rtl")
		_check(_rect(controls["overall_rating"]).position.x > _width * 0.5,
			phase + ".overall_rating_right")
	else:
		_check(early.position.x < late.position.x, phase + ".cards_ltr")
		_check(row_early.position.x < play_early.position.x, phase + ".play_row_ltr")
		_check(pause.position.x < stop.position.x and stop.position.x < reset.position.x,
			phase + ".controls_ltr")
		_check(gate_render.position.x < gate_cohort.position.x, phase + ".gate_cards_ltr")
		_check(export.position.x < run.position.x, phase + ".footer_ltr")


func _check_bench_mirrored(phase: String, baseline: Dictionary) -> void:
	var rects := _bench_rects(_bench)
	for key in baseline:
		if key == "root":
			continue
		var now: Rect2 = rects.get(key, Rect2())
		var en: Rect2 = baseline[key]
		_check(now.size.x >= 0.0, "%s.%s_present" % [phase, key])
		if key in ["play_mid", "play_late"]:
			continue
		_check(
			_mirrored_x(en, now, _width, 1.5)
				and absf(now.position.y - en.position.y) <= 1.5
				and absf(now.size.y - en.size.y) <= 1.5,
			"%s.%s_mirrored" % [phase, key]
		)
		_check(_inside_horizontal(now, _width), "%s.%s_inside" % [phase, key])


func _check_bench_playback_pad(phase: String) -> void:
	var rows: Array = _bench._playback_rows
	if not _check(rows.size() == 3, phase + ".rows"):
		return
	var row_button: Button = rows[0]["button"]
	var play: Button = rows[0]["play"]
	_bench._playback_focus_row(0)
	_check(row_button.has_focus(), phase + ".focus_row")
	var neighbor_left := row_button.get_node_or_null(row_button.focus_neighbor_left)
	_check(neighbor_left == play, phase + ".row_left_play")
	var play_right := play.get_node_or_null(play.focus_neighbor_right)
	_check(play_right == row_button, phase + ".play_right_row")
	var pause: Button = _bench._playback_pause
	var stop: Button = _bench._playback_stop
	var reset: Button = _bench._playback_reset
	_check(pause.get_node_or_null(pause.focus_neighbor_left) == stop, phase + ".pause_left_stop")
	_check(stop.get_node_or_null(stop.focus_neighbor_right) == pause, phase + ".stop_right_pause")
	_check(stop.get_node_or_null(stop.focus_neighbor_left) == reset, phase + ".stop_left_reset")
	_check(reset.get_node_or_null(reset.focus_neighbor_right) == stop, phase + ".reset_right_stop")
	var play_rect := _rect(play)
	var row_rect := _rect(row_button)
	var panel_rect := _rect(_bench._playback_panel)
	_check(play_rect.size.x > 0.0 and row_rect.size.x > 0.0, phase + ".hit_rects")
	_check(panel_rect.encloses(play_rect) and panel_rect.encloses(row_rect), phase + ".hit_inside")
	_check(play_rect.end.x <= row_rect.position.x + 0.5, phase + ".hit_no_overlap")

	_check(_bench._playback_handle_pad("ui_down") and _bench._playback_row_index == 1,
		phase + ".pad_down")
	_check(bool(rows[1]["play"].visible) and not bool(rows[0]["play"].visible),
		phase + ".pad_row_visible")
	_check(_bench._playback_handle_pad("ui_up") and _bench._playback_row_index == 0,
		phase + ".pad_up")
	_check(_bench._playback_handle_pad("ui_accept"), phase + ".pad_accept")
	_check(_bench._playback.state == _bench._playback.STATE_PLAYING, phase + ".pad_playing")
	_check(_bench._playback_handle_pad("ui_cancel"), phase + ".pad_cancel")
	_check(_bench._playback.state == _bench._playback.STATE_IDLE, phase + ".pad_stopped")
	_check(_bench._playback_handle_pad("ui_accept"), phase + ".key_accept")
	_check(_bench._playback.state == _bench._playback.STATE_PLAYING, phase + ".key_playing")
	var escape := _key_event(KEY_ESCAPE)
	_bench._unhandled_key_input(escape)
	_check(_bench._playback.state == _bench._playback.STATE_IDLE, phase + ".key_escape")


func _check_bench_en_baseline() -> Dictionary:
	var controls := _bench_controls(_bench)
	_check(_bench._i18n.locale() == "en", "bench.en.locale")
	_check(_bench.ui_direction() == "ltr", "bench.en.direction")
	_check(_bench.layout_direction == Control.LAYOUT_DIRECTION_LTR, "bench.en.root_ltr")
	_check(not _bench.is_layout_rtl(), "bench.en.root_effective")
	_check(_bench._card_count == 3 and _bench._graph_count == 3 and _bench._gate_card_count == 2,
		"bench.en.counts")
	_check(controls["title"].text == "Benchmark report", "bench.en.title")
	_check(controls["export"].text == "Export JSON", "bench.en.export_label")
	_check(controls["run"].text == "Run Early / Mid / Late", "bench.en.run_label")
	_check(controls["overall_rating"].text == "PLAYABLE", "bench.en.rating")
	_check(controls["export_status"].text.contains(_bench.output_path), "bench.en.export_path")
	_check(not _all_text(_bench).contains("!base.ui."), "bench.en.no_key_leak")
	_check_bench_tree("bench.en", false)
	_check_bench_ltr_data("bench.en")
	_check_bench_order("bench.en", false)
	var rects := _bench_rects(_bench)
	for key in rects:
		_check((rects[key] as Rect2).size.x > 0.0, "bench.en.%s_rect" % key)
		_check(_inside_horizontal(rects[key], _width), "bench.en.%s_inside" % key)
	var scene_label_text := ""
	for child in _descendants(controls["card_early"]):
		if child is Label and (child as Label).text == "Early Settlement":
			scene_label_text = (child as Label).text
			break
	_check(scene_label_text == "Early Settlement", "bench.en.scene_data_verbatim")
	return rects


func _check_bench_de(baseline_rects: Dictionary, baseline_texts: Dictionary) -> void:
	_bench._i18n.set_override_table({})
	_bench._i18n.set_locale("de")
	await _frames(3)
	_check(_bench._i18n.locale() == "de", "bench.de.locale")
	_check(_bench.ui_direction() == "ltr", "bench.de.direction")
	_check(_bench.layout_direction == Control.LAYOUT_DIRECTION_LTR, "bench.de.root_ltr")
	_check(not _bench.is_layout_rtl(), "bench.de.root_effective")
	var controls := _bench_controls(_bench)
	_check(controls["title"].text == "Benchmark-Bericht", "bench.de.title")
	_check(controls["export"].text == "JSON exportieren", "bench.de.export_label")
	_check(controls["run"].text == "Früh / Mitte / Spät starten", "bench.de.run_label")
	_check(_bench._playback_title.text == "Kamera-Routenwiedergabe", "bench.de.playback_title")
	_check(not _all_text(_bench).contains("!base.ui."), "bench.de.no_key_leak")
	_check_bench_tree("bench.de", false)
	_check_bench_ltr_data("bench.de")
	_check_bench_order("bench.de", false)
	_bench._i18n.set_locale("en")
	await _frames(3)
	_check(_bench.ui_direction() == "ltr", "bench.de.en_direction")
	var restored := _bench_rects(_bench)
	for key in baseline_rects:
		if key == "root":
			continue
		_check(_same_rect(baseline_rects[key], restored.get(key, Rect2())),
			"bench.de.%s_restored_geometry" % key)
	var texts := _bench_controls(_bench)
	for key in baseline_texts:
		_check(str(texts[key].text) == str(baseline_texts[key]),
			"bench.de.%s_restored_text" % key)


func _check_bench_rtl_direction(baseline_rects: Dictionary, baseline_texts: Dictionary) -> void:
	_bench._i18n.set_override_table({})
	_bench._i18n.set_locale("ar")
	await _frames(3)
	_check(_bench._i18n.locale() == "ar", "bench.rtl.locale")
	_check(_bench.ui_direction() == "rtl", "bench.rtl.direction")
	_check(_bench.layout_direction == Control.LAYOUT_DIRECTION_RTL, "bench.rtl.root_rtl")
	_check(_bench.is_layout_rtl(), "bench.rtl.root_effective")
	var controls := _bench_controls(_bench)
	_check(controls["title"].text == str(baseline_texts["title"]), "bench.rtl.fallback_text")
	_check_bench_tree("bench.rtl", true)
	_check_bench_ltr_data("bench.rtl")
	_check_bench_order("bench.rtl", true)
	_check_bench_mirrored("bench.rtl", baseline_rects)
	_check_bench_playback_pad("bench.rtl")
	# Focus state settles after the pad contract for the next transition.
	controls["playback_pause"].release_focus()


func _check_bench_pseudo_rtl() -> void:
	_bench._i18n.set_override_table(_pseudo)
	_bench._i18n.set_locale("ar")
	await _frames(3)
	_check(_bench.ui_direction() == "rtl", "bench.pseudo.direction")
	_check(_bench.is_layout_rtl(), "bench.pseudo.root_effective")
	var controls := _bench_controls(_bench)
	var title_text: String = controls["title"].text
	_check(_has_bidi(title_text), "bench.pseudo.title_bidi")
	_check(_has_bidi(controls["export"].text), "bench.pseudo.export_bidi")
	_check(_has_bidi(controls["run"].text), "bench.pseudo.run_bidi")
	_check(not _all_text(_bench).contains("!base.ui."), "bench.pseudo.no_key_leak")
	_check(not _all_text(_bench).contains("{0}"), "bench.pseudo.no_placeholder")
	# Report/measurement data stays verbatim and LTR-readable.
	_check(controls["overall_rating"].text == "PLAYABLE", "bench.pseudo.rating_verbatim")
	var card_early: Control = controls["card_early"]
	var card_text := ""
	for child in _descendants(card_early):
		if child is Label:
			card_text += (child as Label).text + "\n"
	_check(card_text.contains("Early Settlement"), "bench.pseudo.scene_label_verbatim")
	_check(card_text.contains("80.0"), "bench.pseudo.fps_verbatim")
	_check(card_text.contains("godot_phase0_city_early_summary.json"),
		"bench.pseudo.summary_path_verbatim")
	_check(card_text.contains("p50 12.50 ms"), "bench.pseudo.graph_stats_verbatim")
	_check(controls["export_status"].text.contains(_bench.output_path),
		"bench.pseudo.export_path_verbatim")
	_check(controls["row_early"].text.contains(".json"), "bench.pseudo.route_path_verbatim")
	_check(controls["row_early"].text.contains("s"), "bench.pseudo.route_duration_verbatim")
	_check_bench_tree("bench.pseudo", true)
	_check_bench_ltr_data("bench.pseudo")
	# Focus/pad neighbors stay mapped to the mirrored geometry after rebuild.
	var rows: Array = _bench._playback_rows
	_bench._playback_focus_row(0)
	var row_button: Button = rows[0]["button"]
	var play: Button = rows[0]["play"]
	_check(row_button.get_node_or_null(row_button.focus_neighbor_left) == play,
		"bench.pseudo.pad_row_left")
	_check(_bench._playback_handle_pad("ui_down") and _bench._playback_row_index == 1,
		"bench.pseudo.pad_down")
	_check(_bench._playback_handle_pad("ui_up") and _bench._playback_row_index == 0,
		"bench.pseudo.pad_up")
	# Export action still writes the report with localized chrome active.
	_bench._on_export_pressed()
	_check(FileAccess.file_exists(_bench.output_path), "bench.pseudo.export_written")
	_check(_bench._export_status.text.contains(_bench.output_path),
		"bench.pseudo.export_status_path")
	row_button.release_focus()


func _check_bench_ltr_pack_and_restore(baseline_rects: Dictionary, baseline_texts: Dictionary) -> void:
	_bench._i18n.set_override_table({})
	_bench._i18n.set_locale("fr")
	await _frames(3)
	_check(_bench._i18n.locale() == "fr" and _bench._i18n.direction() == "ltr",
		"bench.fr.direction")
	_check(_bench.layout_direction == Control.LAYOUT_DIRECTION_LTR
		and not _bench.is_layout_rtl(), "bench.fr.root_ltr")
	_check_bench_order("bench.fr", false)
	_check_bench_tree("bench.fr", false)
	_bench._i18n.set_locale("en")
	await _frames(3)
	_check(_bench.ui_direction() == "ltr", "bench.restore.direction")
	_check(_bench.layout_direction == Control.LAYOUT_DIRECTION_LTR, "bench.restore.root_ltr")
	_check(not _bench.is_layout_rtl(), "bench.restore.root_effective")
	var rects := _bench_rects(_bench)
	for key in baseline_rects:
		if key == "root":
			continue
		_check(_same_rect(baseline_rects[key], rects.get(key, Rect2())),
			"bench.restore.%s_geometry" % key)
	var controls := _bench_controls(_bench)
	for key in baseline_texts:
		_check(str(controls[key].text) == str(baseline_texts[key]),
			"bench.restore.%s_text" % key)
	_check(not _all_text(_bench).contains("\u2067"), "bench.restore.no_bidi")
	_check(not _all_text(_bench).contains("!base.ui."), "bench.restore.no_key_leak")
	_check_bench_tree("bench.restore", false)
	_check_bench_order("bench.restore", false)


func _run_bench_screen() -> void:
	_bench = BenchScene.instantiate()
	root.add_child(_bench)
	await _frames(3)
	_bench._i18n.set_override_table({})
	_bench._i18n.set_locale("en")
	await _frames(2)
	var baseline_rects := _check_bench_en_baseline()
	var baseline_texts := {
		"title": _bench_controls(_bench)["title"].text,
		"export": _bench_controls(_bench)["export"].text,
		"run": _bench_controls(_bench)["run"].text,
	}
	await _check_bench_de(baseline_rects, baseline_texts)
	await _check_bench_rtl_direction(baseline_rects, baseline_texts)
	await _check_bench_pseudo_rtl()
	await _check_bench_ltr_pack_and_restore(baseline_rects, baseline_texts)
	root.remove_child(_bench)
	_bench.queue_free()
	_bench = null
	await _frames(2)


# --- Playtest capture form -------------------------------------------------

func _playtest_controls(screen) -> Dictionary:
	var out := {
		"root": screen,
		"title": _named(screen, "CaptureTitle"),
		"subtitle": _named(screen, "CaptureSubtitle"),
		"columns": _named(screen, "CaptureColumns"),
		"route_scroll": _named(screen, "RouteScroll"),
		"capture_scroll": _named(screen, "CaptureScroll"),
		"route_panel": _named(screen, "RoutePanel"),
		"capture_panel": _named(screen, "CapturePanel"),
		"footer": _named(screen, "CaptureFooter"),
		"export": screen._export_button,
		"copy": screen._copy_button,
		"status": screen._status_label,
		"timer": screen._timer_label,
		"timer_state": screen._timer_state_label,
		"start": screen._start_button,
		"stage1": _named(screen, "StageRow_1"),
		"stage8": _named(screen, "StageRow_8"),
		"check1": screen._stage_checks[0],
		"friction1": screen._friction_select[0],
		"note1": screen._stage_note[0],
		"help_hints": _named(screen, "HelpRow_hints_shown"),
		"mark_button": screen._mark_button,
		"mark_count": screen._mark_count_label,
		"issue1": _named(screen, "IssueRow_1"),
		"issue_rank1": _named(screen, "IssueRank_1"),
		"issue_area1": screen._issue_area[0],
		"issue_severity1": screen._issue_severity[0],
		"issue_desc1": screen._issue_description[0],
		"tester_name": screen._tester_name,
		"experience": screen._experience_select,
		"notes": screen._notes,
		"validation": screen._validation_label,
	}
	return out


func _playtest_rects(screen) -> Dictionary:
	var rects := {}
	var controls := _playtest_controls(screen)
	for key in controls:
		rects[key] = _rect(controls[key])
	return rects


func _check_playtest_fields(screen, phase: String) -> void:
	var fields: Array = [
		screen._tester_name, screen._tester_build, screen._tester_seed,
		screen._tester_hardware, screen._tester_display, screen._tester_fps_notes,
		screen._notes,
	]
	fields.append_array(screen._stage_note)
	fields.append_array(screen._issue_description)
	for index in range(fields.size()):
		_check_ltr_field(fields[index] as Control, "%s.field_%d" % [phase, index])
	var labels: Array = [
		screen._timer_label, screen._timer_state_label, screen._status_label,
		screen._validation_label, screen._mark_count_label, screen._mark_button,
	]
	labels.append_array(screen._stage_checks)
	labels.append_array(screen._help_labels)
	for index in range(labels.size()):
		_check_ltr_field(labels[index] as Control, "%s.ltr_label_%d" % [phase, index])


func _check_playtest_tree(phase: String, expect_rtl: bool) -> void:
	var controls := _playtest_controls(_playtest)
	var inherited := [
		"title", "subtitle", "columns", "route_scroll", "capture_scroll",
		"route_panel", "capture_panel", "footer", "export", "copy", "start",
		"stage1", "stage8", "friction1", "help_hints", "issue1",
		"issue_area1", "issue_severity1", "experience",
	]
	for key in inherited:
		var control = controls.get(key)
		_check(control is Control and is_instance_valid(control), "%s.%s_present" % [phase, key])
		if control is Control:
			_check((control as Control).is_layout_rtl() == expect_rtl,
				"%s.%s_dir" % [phase, key])
	_check_playtest_fields(_playtest, phase)
	var popups: Array = [
		_playtest._experience_select.get_popup(),
		_playtest._friction_select[0].get_popup(),
		_playtest._issue_area[0].get_popup(),
		_playtest._issue_severity[0].get_popup(),
	]
	for index in range(popups.size()):
		var popup: Window = popups[index]
		_check(
			popup.get_layout_direction() == (
				Window.LAYOUT_DIRECTION_RTL if expect_rtl else Window.LAYOUT_DIRECTION_LTR
			),
			"%s.popup_%d_dir" % [phase, index]
		)


func _check_playtest_order(phase: String, expect_rtl: bool) -> void:
	var controls := _playtest_controls(_playtest)
	var route_col := _rect(controls["route_panel"])
	var capture_col := _rect(controls["capture_panel"])
	var check1 := _rect(controls["check1"])
	var friction1 := _rect(controls["friction1"])
	var note1 := _rect(controls["note1"])
	var export_rect := _rect(controls["export"])
	var copy_rect := _rect(controls["copy"])
	var rank := _rect(controls["issue_rank1"])
	var area := _rect(controls["issue_area1"])
	var severity := _rect(controls["issue_severity1"])
	var tester_name := _rect(controls["tester_name"])
	var tester_label := _rect(controls["tester_name"].get_parent().get_child(0))
	if expect_rtl:
		_check(route_col.position.x > capture_col.position.x, phase + ".columns_rtl")
		_check(note1.position.x < friction1.position.x
			and friction1.position.x < check1.position.x, phase + ".stage_row_rtl")
		_check(export_rect.position.x > copy_rect.position.x, phase + ".footer_rtl")
		_check(rank.position.x > area.position.x, phase + ".issue_top_rtl")
		_check(tester_label.position.x > tester_name.position.x, phase + ".grid_rtl")
	else:
		_check(route_col.position.x < capture_col.position.x, phase + ".columns_ltr")
		_check(check1.position.x < friction1.position.x
			and friction1.position.x < note1.position.x, phase + ".stage_row_ltr")
		_check(export_rect.position.x < copy_rect.position.x, phase + ".footer_ltr")
		_check(rank.position.x < area.position.x, phase + ".issue_top_ltr")
		_check(tester_label.position.x < tester_name.position.x, phase + ".grid_ltr")


func _check_playtest_mirrored(phase: String, baseline: Dictionary) -> void:
	var rects := _playtest_rects(_playtest)
	for key in baseline:
		if key == "root":
			continue
		var now: Rect2 = rects.get(key, Rect2())
		var en: Rect2 = baseline[key]
		_check(now.size.x > 0.0, "%s.%s_present" % [phase, key])
		_check(
			_mirrored_x(en, now, _width, 1.5)
				and absf(now.position.y - en.position.y) <= 1.5
				and absf(now.size.y - en.size.y) <= 1.5,
			"%s.%s_mirrored" % [phase, key]
		)
		_check(_inside_horizontal(now, _width), "%s.%s_inside" % [phase, key])


func _check_playtest_en_baseline() -> Dictionary:
	var controls := _playtest_controls(_playtest)
	_check(_playtest._i18n.locale() == "en", "capture.en.locale")
	_check(_playtest.ui_direction() == "ltr", "capture.en.direction")
	_check(_playtest.layout_direction == Control.LAYOUT_DIRECTION_LTR, "capture.en.root_ltr")
	_check(not _playtest.is_layout_rtl(), "capture.en.root_effective")
	_check(controls["title"].text == "Q-101 playtest capture", "capture.en.title")
	_check(controls["export"].text == "Export JSON (F7)", "capture.en.export_label")
	_check(controls["copy"].text == "Copy summary (F8)", "capture.en.copy_label")
	_check(controls["start"].text == "Start (F5)", "capture.en.start_label")
	_check(controls["timer"].text == "00:00", "capture.en.timer_digits")
	_check(controls["validation"].text.begins_with("Partial report:"), "capture.en.validation")
	_check(controls["status"].text.contains("user://q101_playtest_"), "capture.en.status_prefix")
	_check(controls["check1"].text.begins_with("1. Orient"), "capture.en.stage1")
	_check(controls["check1"].text.contains("0–3 min"), "capture.en.stage1_minutes")
	_check(controls["friction1"].get_item_text(0) == "Smooth", "capture.en.friction_label")
	_check(_playtest._selected_id(controls["friction1"]) == "ok", "capture.en.friction_default")
	_check(_playtest._selected_id(controls["issue_severity1"]) == "high",
		"capture.en.severity_default")
	_check(not _all_text(_playtest).contains("!base.ui."), "capture.en.no_key_leak")
	_check_playtest_tree("capture.en", false)
	_check_playtest_order("capture.en", false)
	var rects := _playtest_rects(_playtest)
	for key in rects:
		_check((rects[key] as Rect2).size.x > 0.0, "capture.en.%s_rect" % key)
		_check(_inside_horizontal(rects[key], _width),
			"capture.en.%s_inside" % key)
	return rects


func _check_playtest_de(baseline_rects: Dictionary, baseline_texts: Dictionary) -> void:
	_playtest._i18n.set_override_table({})
	_playtest._i18n.set_locale("de")
	await _frames(3)
	_check(_playtest._i18n.locale() == "de", "capture.de.locale")
	_check(_playtest.ui_direction() == "ltr", "capture.de.direction")
	_check(_playtest.layout_direction == Control.LAYOUT_DIRECTION_LTR, "capture.de.root_ltr")
	var controls := _playtest_controls(_playtest)
	_check(controls["title"].text == "Q-101 Playtest-Erfassung", "capture.de.title")
	_check(controls["export"].text == "JSON exportieren (F7)", "capture.de.export_label")
	_check(controls["copy"].text == "Zusammenfassung kopieren (F8)", "capture.de.copy_label")
	_check(controls["start"].text == "Start (F5)", "capture.de.start_label")
	_check(controls["friction1"].get_item_text(2) == "Festgefahren",
		"capture.de.friction_label")
	_check(controls["note1"].placeholder_text == "Notiz (optional, 160 Zeichen)",
		"capture.de.note_placeholder")
	_check(controls["tester_name"].placeholder_text == "für vollständigen Bericht nötig",
		"capture.de.tester_placeholder")
	_check(controls["validation"].text.begins_with("Teilbericht:"), "capture.de.validation")
	_check(not _all_text(_playtest).contains("!base.ui."), "capture.de.no_key_leak")
	_check_playtest_tree("capture.de", false)
	_check_playtest_order("capture.de", false)
	_check(_playtest._selected_id(controls["friction1"]) == "ok",
		"capture.de.friction_default_preserved")
	_playtest._i18n.set_locale("en")
	await _frames(3)
	_check(_playtest.ui_direction() == "ltr", "capture.de.en_direction")
	var restored := _playtest_rects(_playtest)
	for key in baseline_rects:
		_check(_same_rect(baseline_rects[key], restored.get(key, Rect2())),
			"capture.de.%s_restored_geometry" % key)
	var restored_controls := _playtest_controls(_playtest)
	for key in baseline_texts:
		if key == "placeholder_note":
			_check(restored_controls["note1"].placeholder_text == baseline_texts[key],
				"capture.de.%s_restored_text" % key)
		else:
			_check(str(restored_controls[key].text) == str(baseline_texts[key]),
				"capture.de.%s_restored_text" % key)


func _check_playtest_rtl_direction(baseline_rects: Dictionary, baseline_texts: Dictionary) -> void:
	_playtest._i18n.set_override_table({})
	_playtest._i18n.set_locale("ar")
	await _frames(3)
	_check(_playtest._i18n.locale() == "ar", "capture.rtl.locale")
	_check(_playtest.ui_direction() == "rtl", "capture.rtl.direction")
	_check(_playtest.layout_direction == Control.LAYOUT_DIRECTION_RTL, "capture.rtl.root_rtl")
	_check(_playtest.is_layout_rtl(), "capture.rtl.root_effective")
	var controls := _playtest_controls(_playtest)
	_check(controls["title"].text == str(baseline_texts["title"]), "capture.rtl.fallback_text")
	_check(controls["status"].text == str(baseline_texts["status"]), "capture.rtl.status_text")
	_check(controls["validation"].text == str(baseline_texts["validation"]),
		"capture.rtl.validation_text")
	_check(not _all_text(_playtest).contains("!base.ui."), "capture.rtl.no_key_leak")
	_check_playtest_tree("capture.rtl", true)
	_check_playtest_order("capture.rtl", true)
	_check_playtest_mirrored("capture.rtl", baseline_rects)


func _check_playtest_pseudo_rtl() -> void:
	# Preserve non-default option selections across locale refreshes.
	_playtest._select_by_metadata(_playtest._experience_select, "some")
	_playtest._select_by_metadata(_playtest._issue_area[0], "save_load")
	_playtest._select_by_metadata(_playtest._issue_severity[0], "low")
	_playtest._set_friction(0, "smooth", 1.0)
	_playtest._i18n.set_override_table(_pseudo)
	_playtest._i18n.set_locale("ar")
	await _frames(3)
	_check(_playtest.ui_direction() == "rtl", "capture.pseudo.direction")
	_check(_playtest.is_layout_rtl(), "capture.pseudo.root_effective")
	var controls := _playtest_controls(_playtest)
	_check(_has_bidi(controls["title"].text), "capture.pseudo.title_bidi")
	_check(_has_bidi(controls["export"].text), "capture.pseudo.export_bidi")
	_check(_has_bidi(controls["check1"].text), "capture.pseudo.stage_bidi")
	_check(controls["check1"].text.contains("Orient"), "capture.pseudo.stage_label_verbatim")
	_check(controls["check1"].text.contains("0–3"), "capture.pseudo.stage_range_verbatim")
	_check(_has_bidi(controls["note1"].placeholder_text),
		"capture.pseudo.note_placeholder_bidi")
	_check(_has_bidi(controls["issue_rank1"].text), "capture.pseudo.rank_bidi")
	_check(controls["issue_rank1"].text.contains("#1"), "capture.pseudo.rank_verbatim")
	_check(_has_bidi(controls["mark_count"].text), "capture.pseudo.mark_bidi")
	_check(controls["mark_count"].text.contains("0"), "capture.pseudo.mark_count_verbatim")
	_check(controls["status"].text.contains("user://q101_playtest_"),
		"capture.pseudo.status_prefix_verbatim")
	_check(_has_bidi(controls["validation"].text), "capture.pseudo.validation_bidi")
	_check(not _all_text(_playtest).contains("!base.ui."), "capture.pseudo.no_key_leak")
	_check(not _all_text(_playtest).contains("{0}"), "capture.pseudo.no_placeholder")
	_check(_playtest._selected_id(controls["experience"]) == "some", "capture.pseudo.experience_state")
	_check(_playtest._selected_id(controls["issue_area1"]) == "save_load", "capture.pseudo.area_state")
	_check(_playtest._selected_id(controls["issue_severity1"]) == "low", "capture.pseudo.severity_state")
	_check(_playtest._selected_id(controls["friction1"]) == "smooth", "capture.pseudo.friction_state")
	_check(_has_bidi(controls["experience"].get_item_text(2)),
		"capture.pseudo.option_bidi")
	_check(controls["experience"].get_item_metadata(2) == "some",
		"capture.pseudo.option_metadata")
	_check(_has_bidi(controls["issue_area1"].get_item_text(7)),
		"capture.pseudo.area_option_bidi")
	_check(controls["issue_area1"].get_item_metadata(7) == "save_load",
		"capture.pseudo.area_option_metadata")
	_check(_playtest._friction_ids() == ["smooth", "ok", "stuck"],
		"capture.pseudo.friction_ids")
	_check_playtest_tree("capture.pseudo", true)
	_check(controls["timer"].text == "00:00", "capture.pseudo.timer_digits")

	# Focus, keyboard, and action paths under mirrored pseudo-RTL.
	controls["note1"].grab_focus()
	_check(controls["note1"].has_focus(), "capture.pseudo.note_focus")
	# Input isolation: while a text field owns focus, global shortcuts ignore it.
	_playtest._input(_key_event(KEY_F11))
	_check(_playtest._friction_marks.is_empty(), "capture.pseudo.text_focus_blocks_hotkey")
	controls["note1"].release_focus()
	_playtest._input(_key_event(KEY_F11))
	_check(_playtest._friction_marks.size() == 1, "capture.pseudo.mark_added")
	_check(_playtest._friction_value[0] == "stuck", "capture.pseudo.mark_friction")
	_check(_playtest._selected_id(controls["friction1"]) == "stuck", "capture.pseudo.mark_selected")
	_check(controls["mark_count"].text.contains("1"), "capture.pseudo.mark_updated")
	_playtest._input(_key_event(KEY_F5))
	_check(_playtest._started and _playtest._running, "capture.pseudo.start")
	_check(controls["start"].text == _playtest._i18n.t("base.ui.playtest_capture.pause"),
		"capture.pseudo.pause_label")
	_playtest._advance_clock(5.0)
	_playtest._refresh_timer()
	_check(controls["timer"].text == "00:05", "capture.pseudo.timer_tick")
	_check(_has_bidi(controls["timer_state"].text), "capture.pseudo.timer_state_bidi")
	_playtest._input(_key_event(KEY_F5))
	_check(_playtest._started and not _playtest._running, "capture.pseudo.pause")
	_playtest._input(_key_event(KEY_F6))
	_check(_playtest._stage_complete[0], "capture.pseudo.stage_tick")
	_check(_playtest._completed_count() == 1, "capture.pseudo.stage_count")
	_check(controls["validation"].text.begins_with(
		_playtest._i18n.t("base.ui.playtest_capture.validation_partial", [
			"tester_name_missing",
		]).left(12)), "capture.pseudo.validation_refresh")

	# Export remains a stable English-data payload with localized status chrome.
	_playtest.output_path = ProjectSettings.globalize_path(
		"user://rtl_benchmark_screens_q101.json"
	)
	_playtest._on_export_pressed()
	_check(FileAccess.file_exists(_playtest.output_path), "capture.pseudo.export_written")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(_playtest.output_path))
	_check(parsed is Dictionary, "capture.pseudo.export_parse")
	if parsed is Dictionary:
		var report: Dictionary = parsed
		_check(str(report.get("suite", "")) == "q101_playtest_capture",
			"capture.pseudo.export_suite")
		_check(str(report.get("route_id", "")) == "q101", "capture.pseudo.export_route_id")
		_check(int(report.get("stages_total", 0)) == 8, "capture.pseudo.export_stages")
		_check((report.get("route", {}) as Dictionary).get("title", "")
			== "Q-101 30-minute vertical-slice route", "capture.pseudo.export_route_title")
		_check(not str(report.get("route", {})).contains("\u2067"),
			"capture.pseudo.export_not_pseudo")
		var stages: Array = report.get("stages", [])
		_check(stages.size() == 8 and bool((stages[0] as Dictionary).get("complete", false)),
			"capture.pseudo.export_stage_tick")
		var friction: Array = report.get("friction", [])
		_check(friction.size() == 8
			and str((friction[0] as Dictionary).get("value", "")) == "stuck",
			"capture.pseudo.export_friction")
	_check(_has_bidi(controls["status"].text), "capture.pseudo.export_status_bidi")
	_check(controls["status"].text.contains(_playtest.output_path),
		"capture.pseudo.export_status_path")

	# Restore deterministic form state before the EN geometry restore.
	_playtest._on_reset_timer()
	_playtest._set_stage_complete(0, false)
	_playtest._friction_marks.clear()
	_playtest._set_friction(0, "ok", -1.0)
	_playtest._select_by_metadata(_playtest._experience_select, "")
	_playtest._select_by_metadata(_playtest._issue_area[0], "")
	_playtest._select_by_metadata(_playtest._issue_severity[0], "high")
	_playtest._set_i18n(
		_playtest._status_label,
		"base.ui.playtest_capture.status_ready",
		["user://q101_playtest_"]
	)
	_playtest._refresh_mark_label()
	_playtest._refresh_timer()
	_playtest._refresh_validation()
	controls["note1"].release_focus()


func _check_playtest_ltr_pack_and_restore(
	baseline_rects: Dictionary, baseline_texts: Dictionary
) -> void:
	_playtest._i18n.set_override_table({})
	_playtest._i18n.set_locale("fr")
	await _frames(3)
	_check(_playtest._i18n.locale() == "fr" and _playtest._i18n.direction() == "ltr",
		"capture.fr.direction")
	_check(_playtest.layout_direction == Control.LAYOUT_DIRECTION_LTR
		and not _playtest.is_layout_rtl(), "capture.fr.root_ltr")
	_check_playtest_order("capture.fr", false)
	_check_playtest_tree("capture.fr", false)
	_playtest._i18n.set_locale("en")
	await _frames(3)
	_check(_playtest.ui_direction() == "ltr", "capture.restore.direction")
	_check(_playtest.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"capture.restore.root_ltr")
	_check(not _playtest.is_layout_rtl(), "capture.restore.root_effective")
	var rects := _playtest_rects(_playtest)
	for key in baseline_rects:
		_check(_same_rect(baseline_rects[key], rects.get(key, Rect2())),
			"capture.restore.%s_geometry" % key)
	var controls := _playtest_controls(_playtest)
	for key in baseline_texts:
		if key == "placeholder_note":
			_check(controls["note1"].placeholder_text == baseline_texts[key],
				"capture.restore.%s_text" % key)
		else:
			_check(str(controls[key].text) == str(baseline_texts[key]),
				"capture.restore.%s_text" % key)
	_check(not _all_text(_playtest).contains("\u2067"), "capture.restore.no_bidi")
	_check(not _all_text(_playtest).contains("!base.ui."), "capture.restore.no_key_leak")
	_check_playtest_tree("capture.restore", false)
	_check_playtest_order("capture.restore", false)


func _run_playtest_capture() -> void:
	_playtest = PlaytestScene.instantiate()
	root.add_child(_playtest)
	await _frames(3)
	_playtest._i18n.set_override_table({})
	_playtest._i18n.set_locale("en")
	await _frames(2)
	var baseline_rects := _check_playtest_en_baseline()
	var baseline_controls := _playtest_controls(_playtest)
	var baseline_texts := {
		"title": baseline_controls["title"].text,
		"export": baseline_controls["export"].text,
		"copy": baseline_controls["copy"].text,
		"start": baseline_controls["start"].text,
		"timer": baseline_controls["timer"].text,
		"timer_state": baseline_controls["timer_state"].text,
		"status": baseline_controls["status"].text,
		"validation": baseline_controls["validation"].text,
		"mark_count": baseline_controls["mark_count"].text,
		"check1": baseline_controls["check1"].text,
		"placeholder_note": baseline_controls["note1"].placeholder_text,
	}
	await _check_playtest_de(baseline_rects, baseline_texts)
	await _check_playtest_rtl_direction(baseline_rects, baseline_texts)
	await _check_playtest_pseudo_rtl()
	await _check_playtest_ltr_pack_and_restore(baseline_rects, baseline_texts)
	root.remove_child(_playtest)
	_playtest.queue_free()
	_playtest = null
	await _frames(2)


func _run() -> void:
	_load_pseudo()
	_setup_pack_dir()
	root.size = VIEWPORT
	_width = float(VIEWPORT.x)
	await _frames(2)
	_check_bench_route_pose()
	await _run_bench_screen()
	await _run_playtest_capture()
	if not _pack_dir.is_empty():
		_remove_dir_tree(_pack_dir)
	_report()


## The playback preview poses its camera before the node enters the tree, where
## `Camera3D.look_at` refuses to rotate. `apply_pose` must still orient the
## camera (via the position-taking variant) and report success.
func _check_bench_route_pose() -> void:
	var camera := Camera3D.new()
	var pos := Vector3(4.0, 3.0, 2.0)
	var look := Vector3(9.0, 3.0, 2.0)
	_check(BenchRoute.apply_pose(camera, pos, look), "bench_route.pose_applied")
	_check(camera.position == pos, "bench_route.pose_position")
	var forward := -camera.basis.z
	_check(forward.dot((look - pos).normalized()) > 0.999, "bench_route.pose_forward")
	var vertical := Vector3(4.0, 13.0, 2.0)
	_check(BenchRoute.apply_pose(camera, pos, vertical), "bench_route.pose_vertical")
	_check(
		(-camera.basis.z).dot((vertical - pos).normalized()) > 0.999,
		"bench_route.pose_vertical_forward"
	)
	camera.free()


func _report() -> void:
	if _failures.is_empty():
		print(
			"RTL_BENCHMARK_SCREENS status=ok checks=%d rtl=1 en=1 pad=1 layout=1 data=1 i18n=1"
				% _checks
		)
		quit(0)
		return
	push_error("RTL benchmark screens smoke failed: " + ", ".join(_failures))
	print(
		"RTL_BENCHMARK_SCREENS status=error checks=%d failures=%d problem=%s"
			% [_checks, _failures.size(), _failures[0]]
	)
	quit(1)
