extends Node3D

## Headless contract for the opt-in developer performance HUD (F3).
##
## Run:
##   godot --headless --fixed-fps 60 --path godot res://perf_hud_smoke.tscn
##
## It proves the overlay is hidden by default, F3 shows/hides it, the toggle
## survives a reload through the per-profile config, refreshes never exceed
## 4 Hz, no control accepts mouse/focus, the polite status announcement fires
## once per enable (never per update), `--perf-hud` forces it on without
## writing a preference, and the off state leaves a deterministic streamed
## render checksum unchanged across two fresh runs.
##
## Prints exactly one contract line:
##   PERF_HUD status=ok checks=<n> toggle=1 persist=1 throttle=1 noninteractive=1 bench=1

const PerfHudScene = preload("res://perf_hud.tscn")
const PerfHud = preload("res://perf_hud.gd")
const TerrainStreamer = preload("res://terrain_streamer.gd")

const SMOKE_CONFIG := "user://perf_hud_smoke.cfg"
const FORCED_CONFIG := "user://perf_hud_forced_smoke.cfg"
const RENDER_SEED := 2026
const RENDER_FRAME_BUDGET := 4000
## Minimum separation between two scheduled refreshes. A little under 0.25
## absorbs binary floating point while still rejecting a faster cadence.
const MIN_REFRESH_GAP := 0.249


class FakeSource:
	extends RefCounted

	func perf_hud_values() -> Dictionary:
		return {"agents": 12, "chunks": 34, "day": 5, "tick": 678}


var _checks := 0
var _status := "ok"
var _failures: PackedStringArray = []
var _hud
var _focus_probe: Button


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, name: String) -> void:
	_checks += 1
	if condition:
		return
	_status = "fail"
	_failures.append(name)


func _path(path: String) -> String:
	return ProjectSettings.globalize_path(path)


func _remove(path: String) -> void:
	var absolute := _path(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


func _run() -> void:
	_remove(SMOKE_CONFIG)
	_remove(FORCED_CONFIG)

	_hud = PerfHudScene.instantiate()
	_hud.name = "PerfHud"
	add_child(_hud)
	_hud.configure(null, false, SMOKE_CONFIG)
	await get_tree().process_frame

	# --- hidden by default and invisible to screen readers -------------------
	_check(not _hud.is_shown(), "default.hidden")
	var snapshot: Dictionary = _hud.accessibility_snapshot()
	_check(
		not bool(snapshot["root_visible"]) and str(snapshot["live"]) == "off"
		and int(snapshot["announcements"]) == 0,
		"default.a11y_hidden"
	)
	_check(_noninteractive(_hud), "default.noninteractive")
	_check(
		_hud.process_mode != Node.PROCESS_MODE_DISABLED and not _hud.is_processing(),
		"default.no_process"
	)

	# --- off state does not change the render checksum across runs ----------
	var first_checksum: String = await _render_checksum()
	var second_checksum: String = await _render_checksum()
	_check(
		not first_checksum.is_empty() and first_checksum == second_checksum,
		"bench.checksum_stable"
	)

	# --- focus is never taken ------------------------------------------------
	_focus_probe = Button.new()
	_focus_probe.name = "FocusProbe"
	_focus_probe.text = "focus"
	add_child(_focus_probe)
	_focus_probe.grab_focus()
	await get_tree().process_frame
	var focus_before := get_viewport().gui_get_focus_owner()
	_hud.show_hud(false)
	await get_tree().process_frame
	_check(get_viewport().gui_get_focus_owner() == focus_before, "noninteractive.focus")

	# --- announced once per enable, never per update ------------------------
	_check(int(snapshot["announcements"]) == 0, "a11y.before_any")
	var announcements_before := int(_hud.accessibility_snapshot()["announcements"])
	_check(announcements_before == 1, "a11y.announce_on_enable")
	var status_text := str(_hud.accessibility_snapshot()["status_text"])
	_hud.set_process(false)
	for _i in 16:
		_hud.tick(0.05)
	var after_ticks: Dictionary = _hud.accessibility_snapshot()
	_check(
		int(after_ticks["announcements"]) == announcements_before
		and str(after_ticks["status_text"]) == status_text,
		"a11y.no_reannounce"
	)
	_hud.hide_hud(false)

	# --- F3 shows and hides --------------------------------------------------
	_check(_press_f3(), "toggle.show")
	_check(_hud.is_shown(), "toggle.shown")
	_check(_press_f3(), "toggle.hide")
	_check(not _hud.is_shown(), "toggle.hidden")
	_check(_press_f3(), "toggle.show_again")
	_check(_hud.is_shown(), "toggle.shown_again")

	# --- throttle: at most four scheduled refreshes per second --------------
	_hud.set_process(false)
	var last_updates := int(_hud.read_values()["update_count"])
	var refresh_times: Array[float] = []
	for _i in 20:
		_hud.tick(0.05)
		var values: Dictionary = _hud.read_values()
		var now := int(values["update_count"])
		if now != last_updates:
			refresh_times.append(float(values["clock"]))
			last_updates = now
	_check(refresh_times.size() <= 4, "throttle.count")
	var gap_ok := true
	for index in range(1, refresh_times.size()):
		if refresh_times[index] - refresh_times[index - 1] < MIN_REFRESH_GAP:
			gap_ok = false
	_check(gap_ok, "throttle.gap")
	# Between refreshes the steady-state frame path only samples numbers: it
	# must not touch a Label or run the refresh body.
	var writes_before := int(_hud.read_values()["label_writes"])
	var updates_before := int(_hud.read_values()["update_count"])
	for _i in 5:
		_hud.tick(0.02)
	var steady: Dictionary = _hud.read_values()
	_check(
		int(steady["label_writes"]) == writes_before
		and int(steady["update_count"]) == updates_before,
		"throttle.steady"
	)

	# --- frame values are sampled, not invented -----------------------------
	var values: Dictionary = _hud.read_values()
	_check(float(values["fps"]) > 0.0, "values.fps")
	_check(float(values["frame_avg_ms"]) > 0.0, "values.frame_avg")
	_check(float(values["frame_max_ms"]) >= float(values["frame_avg_ms"]), "values.frame_max")
	# No world source was attached, so the shell-specific rows stay unknown.
	_check(int(values["agents"]) == -1 and int(values["chunks"]) == -1, "values.unknown")

	# --- a real source fills the shell rows ---------------------------------
	var fake := FakeSource.new()
	_hud.configure(fake, false, SMOKE_CONFIG)
	_hud.set_process(false)
	_hud.tick(0.25)
	var sourced: Dictionary = _hud.read_values()
	_check(
		int(sourced["agents"]) == 12 and int(sourced["chunks"]) == 34
		and int(sourced["day"]) == 5 and int(sourced["tick"]) == 678,
		"values.source"
	)

	# --- persistence: shown survives a reload -------------------------------
	_check(PerfHud.load_shown(SMOKE_CONFIG), "persist.written")
	var reload = PerfHudScene.instantiate()
	add_child(reload)
	reload.configure(null, false, SMOKE_CONFIG)
	_check(reload.is_shown(), "persist.reload_shown")
	reload.toggle()
	_check(not reload.is_shown() and not PerfHud.load_shown(SMOKE_CONFIG), "persist.off_written")
	reload.queue_free()
	await get_tree().process_frame
	var reload_off = PerfHudScene.instantiate()
	add_child(reload_off)
	reload_off.configure(null, false, SMOKE_CONFIG)
	_check(not reload_off.is_shown(), "persist.reload_hidden")
	reload_off.queue_free()
	await get_tree().process_frame

	# --- per-profile paths ---------------------------------------------------
	_check(
		PerfHud.config_path("default") == "user://perf_hud.cfg"
		and PerfHud.config_path("work") == "user://profiles/work/perf_hud.cfg"
		and PerfHud.config_path("../evil") == "user://perf_hud.cfg",
		"persist.per_profile"
	)

	# --- --perf-hud force path does not write the profile -------------------
	var forced = PerfHudScene.instantiate()
	add_child(forced)
	forced.configure(null, true, FORCED_CONFIG)
	_check(forced.is_shown() and bool(forced.read_values()["forced"]), "bench.force_on")
	forced.toggle()
	_check(
		not forced.is_shown() and not FileAccess.file_exists(_path(FORCED_CONFIG)),
		"bench.force_no_write"
	)
	forced.queue_free()
	await get_tree().process_frame

	# Leave no preference file behind; the assertions above already read it.
	_remove(SMOKE_CONFIG)

	if _status == "ok":
		print("PERF_HUD status=ok checks=%d toggle=1 persist=1 throttle=1 noninteractive=1 bench=1" % _checks)
		get_tree().quit(0)
		return
	print("PERF_HUD status=fail checks=%d failed=%s" % [_checks, ",".join(_failures)])
	get_tree().quit(1)


func _press_f3() -> bool:
	var event := InputEventKey.new()
	event.pressed = true
	event.physical_keycode = KEY_F3
	return _hud.handle_key(event)


func _noninteractive(node: Node) -> bool:
	if node is Control:
		var control := node as Control
		if control.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			return false
		if control.focus_mode != Control.FOCUS_NONE:
			return false
	for child in node.get_children():
		if not _noninteractive(child):
			return false
	return true


## Two fixed terrain-streaming runs with the HUD in its off state. The commit
## checksum is the same deterministic value `smoke_stream_order.sh` gates, so
## an overlay that accidentally draws would move it.
func _render_checksum() -> String:
	var streamer = TerrainStreamer.new()
	streamer.seed = RENDER_SEED
	streamer.view_radius = 1
	streamer.keep_radius = 1
	streamer.builds_per_frame = 4
	streamer.commit_barrier = true
	add_child(streamer)

	var camera := Camera3D.new()
	camera.position = Vector3(128.0, 70.0, 128.0)
	camera.current = true
	add_child(camera)
	streamer.bind_camera(camera)

	var frames := 0
	while not streamer.is_drained() and frames < RENDER_FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	var result := "%s:%d" % [streamer.commit_checksum_hex(), streamer.chunk_count()]
	camera.queue_free()
	streamer.queue_free()
	await get_tree().process_frame
	return result
