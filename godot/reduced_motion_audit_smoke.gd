extends Node

## Headless audit for reduced-motion coverage (docs/102).
##
## Static half: every `create_tween()` call site in a shipped (non-smoke)
## `godot/*.gd` file must either live in `ui_motion.gd` (the single shared
## helper) or carry a `# reduced-motion: handled` annotation. A file that uses
## `UiMotion` must also preload it, and only the helper may write
## `tween_property()`, so no call site can bypass the gate by accident.
##
## Behaviour half: with the setting On the helper returns no Tween (final state
## applied in the calling frame) and a Mayor camera recall applies its pose
## immediately; with it Off the helper keeps the requested span under the
## 150 ms UI cap and the 250 ms camera cap and still animates.
##
## Prints exactly:
##
##   REDUCED_MOTION_AUDIT status=ok checks=<n> files=<n> tween_sites=<n> handled=<n> instant=1 capped=1

const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")
const MayorCamera = preload("res://mayor_camera.gd")

const GODOT_DIR := "res://"
## The one file allowed to create a Tween without an annotation: it is the gate.
const HELPER_FILE := "ui_motion.gd"
const ANNOTATION := "# reduced-motion: handled"
## Lines above a `create_tween()` call searched for the annotation.
const ANNOTATION_WINDOW := 6

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var report := _scan_sources()
	for problem in report["problems"]:
		_check(false, "source:" + str(problem))
	_check(int(report["files"]) > 0, "source.files")
	_check(int(report["sites"]) >= 1, "source.sites")
	_check(int(report["handled"]) == int(report["sites"]), "source.handled")

	var probe := ColorRect.new()
	probe.size = Vector2(24.0, 24.0)
	probe.position = Vector2(10.0, 20.0)
	add_child(probe)
	var resting := probe.position

	# --- Reduced motion on: instant final state, no Tween -----------------
	MenuSettings.apply_reduced_motion(true)
	_check(UiMotion.duration(0.12) == 0.0, "on.duration")
	_check(UiMotion.camera_duration(0.25) == 0.0, "on.camera_duration")

	var fade := UiMotion.fade_in(probe, 0.12)
	_check(fade == null, "on.fade_no_tween")
	_check(not UiMotion.is_active(probe), "on.fade_inactive")
	_check(is_equal_approx(probe.modulate.a, 1.0), "on.fade_alpha")
	var fade_out := UiMotion.fade_out(probe, 0.12)
	_check(fade_out == null, "on.fade_out_no_tween")
	_check(is_equal_approx(probe.modulate.a, 0.0), "on.fade_out_alpha")
	var slide := UiMotion.slide_in(probe, Vector2(0.0, 12.0), 0.12)
	_check(slide == null, "on.slide_no_tween")
	_check(probe.position.is_equal_approx(resting), "on.slide_rest")
	_check(is_equal_approx(probe.modulate.a, 1.0), "on.slide_alpha")

	var camera := MayorCamera.new()
	add_child(camera)
	camera.set_reduced_motion(true)
	var view := {
		"target": Vector3(5.0, 6.0, 7.0),
		"yaw": 30.0,
		"pitch": 40.0,
		"distance": 50.0,
	}
	var camera_ease := camera.ease_to_view(view, 0.25)
	_check(camera_ease == null, "on.camera_no_tween")
	_check(not camera.is_view_easing(), "on.camera_inactive")
	_check(camera.target.is_equal_approx(view["target"]), "on.camera_target")
	_check(is_equal_approx(camera.yaw_deg, 30.0), "on.camera_yaw")
	_check(is_equal_approx(camera.pitch_deg, 40.0), "on.camera_pitch")
	_check(is_equal_approx(camera.distance, 50.0), "on.camera_distance")

	# --- Reduced motion off: the shipped animation stays, under its cap ----
	MenuSettings.apply_reduced_motion(false)
	camera.set_reduced_motion(false)
	_check(is_equal_approx(UiMotion.duration(0.12), 0.12), "off.duration")
	_check(is_equal_approx(UiMotion.duration(1.0), UiMotion.MAX_SECONDS), "off.duration_capped")
	_check(
		is_equal_approx(UiMotion.camera_duration(1.0), UiMotion.CAMERA_MAX_SECONDS),
		"off.camera_capped"
	)

	var live_fade := UiMotion.fade_in(probe, 0.12)
	_check(live_fade != null, "off.fade_tween")
	_check(UiMotion.is_active(probe), "off.fade_active")
	UiMotion.cancel(live_fade, probe)
	_check(not UiMotion.is_active(probe), "off.fade_cancelled")
	_check(is_equal_approx(probe.modulate.a, 1.0), "off.fade_cancel_alpha")

	var live_slide := UiMotion.slide_in(probe, Vector2(0.0, 12.0), 0.12)
	_check(live_slide != null, "off.slide_tween")
	_check(UiMotion.is_active(probe), "off.slide_active")
	UiMotion.cancel(live_slide, probe)
	_check(probe.position.is_equal_approx(resting), "off.slide_cancel_rest")

	var live_camera := camera.ease_to_view(view, UiMotion.camera_duration(0.25))
	_check(live_camera != null, "off.camera_tween")
	_check(camera.is_view_easing(), "off.camera_active")
	camera.cancel_view_ease()
	_check(not camera.is_view_easing(), "off.camera_cancelled")

	probe.queue_free()
	camera.queue_free()
	var ok := _failures.is_empty()
	print(
		(
			"REDUCED_MOTION_AUDIT status=%s checks=%d files=%d tween_sites=%d handled=%d instant=1 capped=1"
			% [
				"ok" if ok else "error",
				_checks,
				int(report["files"]),
				int(report["sites"]),
				int(report["handled"]),
			]
		)
	)
	if not ok:
		printerr("REDUCED_MOTION_AUDIT problems: " + ",".join(_failures))
	get_tree().quit(0 if ok else 1)


## Walk every shipped root script once. Returns counts plus a problem list so a
## new tween call site fails with its exact file and line.
func _scan_sources() -> Dictionary:
	var files := 0
	var sites := 0
	var handled := 0
	var problems: Array[String] = []
	var dir := DirAccess.open(GODOT_DIR)
	if dir == null:
		problems.append("dir")
		return {"files": files, "sites": sites, "handled": handled, "problems": problems}
	var names: Array[String] = []
	for name in dir.get_files():
		if name.ends_with(".gd"):
			names.append(name)
	names.sort()
	for name in names:
		# Test scenes may create throwaway tweens; shipped UI may not bypass.
		if name.ends_with("_smoke.gd"):
			continue
		files += 1
		var text := FileAccess.get_file_as_string(GODOT_DIR + name)
		if text.is_empty():
			problems.append("read:" + name)
			continue
		var lines := text.split("\n")
		var code_lines := _strip_comments(lines)
		var preloads_helper := text.contains("preload(\"res://ui_motion.gd\")")
		if _any_contains(code_lines, "UiMotion.") and not preloads_helper:
			problems.append("no_preload:" + name)
		if name != HELPER_FILE and _any_contains(code_lines, "tween_property("):
			problems.append("tween_property:" + name)
		for index in code_lines.size():
			if not code_lines[index].contains("create_tween("):
				continue
			sites += 1
			if name == HELPER_FILE or _has_annotation(lines, index):
				handled += 1
			else:
				problems.append("unannotated:%s:%d" % [name, index + 1])
	return {"files": files, "sites": sites, "handled": handled, "problems": problems}


## Drop `#` comments so prose that names `UiMotion` or `tween_property` never
## counts as a call site. A `#` inside a string literal is rare enough here.
func _strip_comments(lines: PackedStringArray) -> PackedStringArray:
	var code := PackedStringArray()
	for line in lines:
		code.append(line.split("#", true, 1)[0])
	return code


func _any_contains(lines: PackedStringArray, needle: String) -> bool:
	for line in lines:
		if line.contains(needle):
			return true
	return false


## True when `index` or one of the ANNOTATION_WINDOW lines above it carries the
## convention marker, so the note can sit beside the tween setup it explains.
func _has_annotation(lines: PackedStringArray, index: int) -> bool:
	for probe in range(maxi(index - ANNOTATION_WINDOW, 0), index + 1):
		if lines[probe].contains(ANNOTATION):
			return true
	return false


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
