extends RefCounted

## Report-only camera-route playback model for `bench_screen.gd`.
##
## Loads a benchmark route JSON — the same shape `benchmark.gd` consumes: an
## `id`, a positive `duration_seconds`, an optional `warmup_seconds`, and at
## least two `waypoints` carrying `t`, `position`, `look_at`, and an optional
## `fov` — then advances a deterministic clock over it. The screen only draws
## the returned pose in a small preview world. This model never measures a
## frame, records a metric, or writes a result file.
##
## Validation is stricter than `benchmark.gd` on purpose: a route that would
## divide by a zero duration, step the camera backwards, or hand `look_at` an
## unusable pair is rejected before playback starts, with a stable code the
## panel localizes and keeps visible (`route_json`, `route_waypoints`,
## `route_t_order_3`, ...). A rejected route never starts: the state stays
## `rejected` and `pose()` keeps returning the last applied pose.
##
## The clock is advanced by the caller (`advance(delta)`), never by wall time,
## so the headless smoke reproduces the same keyframe order every run.

const STATE_IDLE := "idle"
const STATE_PLAYING := "playing"
const STATE_PAUSED := "paused"
const STATE_FINISHED := "finished"
const STATE_REJECTED := "rejected"

const MIN_FOV := 1.0
const MAX_FOV := 179.0
## Below this the `t` comparison tolerates float noise instead of rejecting a
## route whose waypoints were written as 0.1 + 0.2.
const T_EPSILON := 0.000001

## Panel strings. Developer-facing screen, so this table is local to the
## feature (the same pattern as `time_vote_panel.gd` and
## `blueprint_browser.gd`); the gated editor/world/content tables are untouched.
const TEXT := {
	"en": {
		"title": "Camera route playback",
		"subtitle": "Report only: plays a benchmark route in the preview world. Nothing is measured and no result file is written.",
		"row_label": "%s · %s · %.0f s",
		"tier_early": "Early Settlement",
		"tier_mid": "Mid City",
		"tier_late": "Late Metropolis",
		"play": "Play",
		"pause": "Pause",
		"stop": "Stop",
		"reset": "Reset",
		"status_idle": "No route played yet.",
		"status_playing": "Playing %s · %d%%",
		"status_paused": "Paused %s · %d%%",
		"status_finished": "Finished %s · 100%%",
		"status_stopped": "Stopped. Camera at the first keyframe.",
		"status_reset": "Reset to the first keyframe.",
		"status_rejected": "Route rejected: %s (%s)",
		"progress_loaded": "%s s / %s s · keyframe %d/%d",
		"progress_empty": "No route loaded.",
		"a11y_title_desc": "Plays a benchmark camera route in a preview world. Report only; it never writes a benchmark result.",
		"a11y_row_name": "Route %s",
		"a11y_row_desc": "Selects the %s route and reveals its Play button.",
		"a11y_play_name": "Play %s",
		"a11y_play_desc": "Plays the selected route camera path for its full duration.",
		"a11y_pause_desc": "Pauses the route camera where it is.",
		"a11y_stop_desc": "Stops playback and returns the camera to the first keyframe.",
		"a11y_reset_desc": "Returns the camera to the first keyframe and keeps the route loaded.",
		"a11y_status_name": "Playback status",
		"a11y_progress_name": "Playback progress",
		"a11y_preview_name": "Route preview world",
		"a11y_preview_desc": "A small 3D preview driven by the selected benchmark route.",
		"error_route_read": "the file could not be read",
		"error_route_json": "the file is not a JSON object",
		"error_route_id": "the id is missing or not text",
		"error_route_duration": "duration_seconds must be a positive number",
		"error_route_warmup": "warmup_seconds must be zero or more",
		"error_route_waypoints": "at least two waypoints are required",
		"error_route_waypoint": "waypoint %d is not an object",
		"error_route_t": "waypoint %d has no numeric t",
		"error_route_t_range": "waypoint %d t is outside 0..1",
		"error_route_t_order": "waypoint %d t goes backwards",
		"error_route_position": "waypoint %d position is not three numbers",
		"error_route_look": "waypoint %d look_at is not three numbers",
		"error_route_fov": "waypoint %d fov is outside 1..179",
		"error_unknown": "an unknown validation error",
	},
	"de": {
		"title": "Kamera-Routenwiedergabe",
		"subtitle": "Nur Bericht: spielt eine Benchmark-Route in der Vorschau ab. Es wird nichts gemessen und keine Ergebnisdatei geschrieben.",
		"row_label": "%s · %s · %.0f s",
		"tier_early": "Frühe Siedlung",
		"tier_mid": "Mittlere Stadt",
		"tier_late": "Späte Metropole",
		"play": "Abspielen",
		"pause": "Pause",
		"stop": "Stopp",
		"reset": "Zurücksetzen",
		"status_idle": "Noch keine Route abgespielt.",
		"status_playing": "Spielt %s · %d %%",
		"status_paused": "Pausiert %s · %d %%",
		"status_finished": "Beendet %s · 100 %%",
		"status_stopped": "Gestoppt. Kamera am ersten Schlüsselbild.",
		"status_reset": "Auf das erste Schlüsselbild zurückgesetzt.",
		"status_rejected": "Route abgelehnt: %s (%s)",
		"progress_loaded": "%s s / %s s · Schlüsselbild %d/%d",
		"progress_empty": "Keine Route geladen.",
		"a11y_title_desc": "Spielt eine Benchmark-Kameraroute in einer Vorschau ab. Nur Bericht; es wird kein Benchmark-Ergebnis geschrieben.",
		"a11y_row_name": "Route %s",
		"a11y_row_desc": "Wählt die Route %s und zeigt ihre Abspielen-Schaltfläche.",
		"a11y_play_name": "%s abspielen",
		"a11y_play_desc": "Spielt die Kameraroute der gewählten Route über die volle Dauer ab.",
		"a11y_pause_desc": "Pausiert die Routenkamera an der aktuellen Stelle.",
		"a11y_stop_desc": "Stoppt die Wiedergabe und setzt die Kamera auf das erste Schlüsselbild.",
		"a11y_reset_desc": "Setzt die Kamera auf das erste Schlüsselbild zurück und behält die Route.",
		"a11y_status_name": "Wiedergabestatus",
		"a11y_progress_name": "Wiedergabefortschritt",
		"a11y_preview_name": "Routenvorschau",
		"a11y_preview_desc": "Eine kleine 3D-Vorschau, gesteuert von der gewählten Benchmark-Route.",
		"error_route_read": "die Datei konnte nicht gelesen werden",
		"error_route_json": "die Datei ist kein JSON-Objekt",
		"error_route_id": "die id fehlt oder ist kein Text",
		"error_route_duration": "duration_seconds muss eine positive Zahl sein",
		"error_route_warmup": "warmup_seconds muss null oder größer sein",
		"error_route_waypoints": "mindestens zwei Wegpunkte sind nötig",
		"error_route_waypoint": "Wegpunkt %d ist kein Objekt",
		"error_route_t": "Wegpunkt %d hat kein numerisches t",
		"error_route_t_range": "Wegpunkt %d liegt mit t außerhalb von 0..1",
		"error_route_t_order": "Wegpunkt %d läuft mit t rückwärts",
		"error_route_position": "Wegpunkt %d position sind nicht drei Zahlen",
		"error_route_look": "Wegpunkt %d look_at sind nicht drei Zahlen",
		"error_route_fov": "Wegpunkt %d fov liegt außerhalb von 1..179",
		"error_unknown": "ein unbekannter Prüffehler",
	},
}

var locale := "en"
var path := ""
var route_id := ""
var duration_s := 0.0
var warmup_s := 0.0
var waypoints: Array = []
var state := STATE_IDLE
var elapsed_s := 0.0
var problem := ""
var loaded := false
## Last pose handed to a camera. Kept so a rejected start leaves the preview
## exactly where it was instead of jumping to the origin.
var _last_pose: Dictionary = {}


func set_locale(code: String) -> void:
	locale = code if TEXT.has(code) else "en"


## Look up one panel string. Missing keys stay visible as `!key!` rather than
## silently rendering an empty label.
func t(key: String, params: Array = []) -> String:
	var table: Dictionary = TEXT.get(locale, TEXT["en"])
	var text := str(table.get(key, "!" + key + "!"))
	if params.is_empty():
		return text
	return text % params


## Load and validate `route_path`. Returns `{"ok": bool, "problem": String}`.
## A rejected route clears every loaded field, sets `state` to `rejected`, and
## never starts playback.
func load(path_value: String) -> Dictionary:
	path = path_value
	loaded = false
	waypoints = []
	route_id = ""
	duration_s = 0.0
	warmup_s = 0.0
	elapsed_s = 0.0
	problem = ""
	if path.is_empty() or not FileAccess.file_exists(path):
		return _reject("route_read")
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return _reject("route_read")
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return _reject("route_json")
	var route: Dictionary = parsed
	var id_value: Variant = route.get("id")
	if not (typeof(id_value) == TYPE_STRING or typeof(id_value) == TYPE_STRING_NAME):
		return _reject("route_id")
	var id_text := str(id_value).strip_edges()
	if id_text.is_empty():
		return _reject("route_id")
	if not _is_number(route.get("duration_seconds")):
		return _reject("route_duration")
	var duration := float(route.get("duration_seconds"))
	if duration <= 0.0:
		return _reject("route_duration")
	var warmup := 0.0
	if route.has("warmup_seconds"):
		if not _is_number(route.get("warmup_seconds")):
			return _reject("route_warmup")
		warmup = float(route.get("warmup_seconds"))
		if warmup < 0.0:
			return _reject("route_warmup")
	var waypoint_value: Variant = route.get("waypoints")
	if typeof(waypoint_value) != TYPE_ARRAY:
		return _reject("route_waypoints")
	var raw_waypoints: Array = waypoint_value
	if raw_waypoints.size() < 2:
		return _reject("route_waypoints")
	var parsed_waypoints: Array = []
	for index in range(raw_waypoints.size()):
		# `_parse_waypoint` appends the normalized entry only when it is valid.
		var problem_code := _parse_waypoint(raw_waypoints[index], index, parsed_waypoints)
		if problem_code != "":
			return _reject(problem_code)
	route_id = id_text
	duration_s = duration
	warmup_s = warmup
	waypoints = parsed_waypoints
	loaded = true
	state = STATE_IDLE
	problem = ""
	return {"ok": true, "problem": ""}


func play() -> bool:
	if not loaded:
		return false
	if state == STATE_FINISHED:
		elapsed_s = 0.0
	state = STATE_PLAYING
	return true


func pause() -> bool:
	if state != STATE_PLAYING:
		return false
	state = STATE_PAUSED
	return true


## Stop clears playback and returns to the first keyframe. The route stays
## loaded so it can be played again.
func stop() -> bool:
	if not loaded:
		return false
	state = STATE_IDLE
	elapsed_s = 0.0
	return true


## Reset keeps the route loaded and places the camera on the first keyframe.
func reset() -> bool:
	if not loaded:
		return false
	state = STATE_PAUSED
	elapsed_s = 0.0
	return true


func is_playing() -> bool:
	return state == STATE_PLAYING


func progress() -> float:
	if not loaded or duration_s <= 0.0:
		return 0.0
	return clampf(elapsed_s / duration_s, 0.0, 1.0)


## Advance the deterministic clock. Paused, idle, finished, and rejected
## states ignore time so a stray frame cannot move a stopped camera.
func advance(delta: float) -> void:
	if state != STATE_PLAYING or not loaded:
		return
	if not _is_number(delta):
		return
	var step := float(delta)
	if step <= 0.0:
		return
	elapsed_s = minf(elapsed_s + step, duration_s)
	if elapsed_s >= duration_s:
		state = STATE_FINISHED


## Interpolated pose for the current clock. `index` is the left waypoint of the
## active segment, so the smoke can prove the route advances keyframes.
func pose() -> Dictionary:
	if not loaded or waypoints.size() < 2:
		return _last_pose.duplicate()
	var t := progress()
	var index := 0
	while index < waypoints.size() - 2 and t > float(waypoints[index + 1]["t"]):
		index += 1
	var left: Dictionary = waypoints[index]
	var right: Dictionary = waypoints[index + 1]
	var span := maxf(float(right["t"]) - float(left["t"]), 0.0001)
	var f := clampf((t - float(left["t"])) / span, 0.0, 1.0)
	var pos: Vector3 = (left["position"] as Vector3).lerp(right["position"] as Vector3, f)
	var look: Vector3 = (left["look_at"] as Vector3).lerp(right["look_at"] as Vector3, f)
	var fov := lerpf(float(left["fov"]), float(right["fov"]), f)
	_last_pose = {
		"t": t,
		"index": index,
		"count": waypoints.size(),
		"position": pos,
		"look_at": look,
		"fov": fov,
	}
	return _last_pose.duplicate()


## Localized sentence for a rejection code. The raw code is appended by the
## caller, so a named error never disappears behind prose.
func reason_text(code: String) -> String:
	var base := code
	var index := -1
	var cut := code.rfind("_")
	if cut > 0:
		var tail := code.substr(cut + 1)
		if tail.is_valid_int():
			base = code.substr(0, cut)
			index = int(tail)
	var key := "error_" + base
	var table: Dictionary = TEXT.get(locale, TEXT["en"])
	if not table.has(key):
		return t("error_unknown")
	if index >= 0:
		return t(key, [index])
	return t(key)


## Stable snapshot for the headless smoke and the panel refresh.
func snapshot() -> Dictionary:
	var current := pose()
	return {
		"locale": locale,
		"state": state,
		"loaded": loaded,
		"problem": problem,
		"path": path,
		"route_id": route_id,
		"duration_s": duration_s,
		"warmup_s": warmup_s,
		"elapsed_s": elapsed_s,
		"progress": progress(),
		"waypoint_count": waypoints.size(),
		"pose": current,
		"status_text": status_text(),
		"progress_text": progress_text(),
	}


func status_text() -> String:
	match state:
		STATE_REJECTED:
			return t("status_rejected", [reason_text(problem), problem])
		STATE_PLAYING:
			return t("status_playing", [route_id, int(round(progress() * 100.0))])
		STATE_PAUSED:
			return t("status_paused", [route_id, int(round(progress() * 100.0))])
		STATE_FINISHED:
			return t("status_finished", [route_id])
		_:
			return t("status_idle")


func progress_text() -> String:
	if not loaded:
		return t("progress_empty")
	var current := pose()
	var keys := maxi(int(current.get("count", 0)), 1)
	var index := clampi(int(current.get("index", 0)) + 1, 1, keys)
	return t("progress_loaded", [
		"%.1f" % elapsed_s,
		"%.1f" % duration_s,
		index,
		keys,
	])


## Rejection code for a UI action that was refused. `last_action_problem` is
## separate from `problem` so a failed play attempt can be named without
## discarding the loaded route.
func _reject(code: String) -> Dictionary:
	state = STATE_REJECTED
	problem = code
	loaded = false
	waypoints = []
	route_id = ""
	duration_s = 0.0
	elapsed_s = 0.0
	return {"ok": false, "problem": code}


func _parse_waypoint(value: Variant, index: int, out: Array) -> String:
	if typeof(value) != TYPE_DICTIONARY:
		return "route_waypoint_%d" % index
	var waypoint: Dictionary = value
	if not _is_number(waypoint.get("t")):
		return "route_t_%d" % index
	var t := float(waypoint.get("t"))
	if t < 0.0 or t > 1.0:
		return "route_t_range_%d" % index
	if index > 0 and t + T_EPSILON < float(out[index - 1]["t"]):
		return "route_t_order_%d" % index
	if not _is_vec3(waypoint.get("position")):
		return "route_position_%d" % index
	if not _is_vec3(waypoint.get("look_at")):
		return "route_look_%d" % index
	var fov := 70.0
	if waypoint.has("fov"):
		if not _is_number(waypoint.get("fov")):
			return "route_fov_%d" % index
		fov = float(waypoint.get("fov"))
		if fov < MIN_FOV or fov > MAX_FOV:
			return "route_fov_%d" % index
	out.append({
		"t": t,
		"position": _vec3(waypoint.get("position")),
		"look_at": _vec3(waypoint.get("look_at")),
		"fov": fov,
	})
	return ""


func _is_number(value: Variant) -> bool:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return false
	var number := float(value)
	return not is_nan(number) and not is_inf(number)


func _is_vec3(value: Variant) -> bool:
	if typeof(value) != TYPE_ARRAY:
		return false
	var values: Array = value
	if values.size() != 3:
		return false
	for item in values:
		if not _is_number(item):
			return false
	return true


func _vec3(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))
