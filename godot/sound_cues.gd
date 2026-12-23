extends Node

## Procedural UI and city sound cues (docs/100 B-138, docs/102).
##
## There are no audio assets: each cue is a short deterministic mono 16-bit
## PCM wave built in code from fixed sine-note recipes (22,050 Hz, < 0.4 s,
## eight cues). Two runs always produce identical bytes, sample counts, and
## FNV-1a hashes. The node owns at most one `AudioStreamPlayer` child; scenes
## add one `SoundCues` node and call `play_ui_cue` / `play_world_cue`.
##
## Gating is checked on every request, before anything is queued or played:
## the per-profile `sound_cues` setting (default On), Master mute, Master
## volume 0, and AudioServer availability. A world context additionally obeys
## `world_suppressed` (the world sets this while paused, time-frozen, or in
## photo mode). Rejections increment `skipped_count` / `skip_reasons` and never
## touch the player. Accepted cues are rate-limited and de-duplicated against
## the node's frame-delta clock (`advance(delta)`); there are no wall-clock
## reads, sleeps, or random values, so headless smokes stay deterministic.
##
## Playback gain comes from the per-profile `sound_cue_volume` setting (default
## 80, 0..100). It is applied to the single `AudioStreamPlayer` at play time;
## 0 plays the accepted cue at zero amplitude (-80 dB floor) instead of
## changing the deterministic PCM bytes or synth hashes. Master mute / volume 0
## and `sound_cues` Off still gate before the player.
##
## Playback is logged (bounded) with cue id and context so the smoke can pin
## synthetic/UI/world triggers without measuring actual audio output. The
## Master bus volume/mute and all cue streams stay presentation-only: nothing
## here writes a world save, profile setting, or store checksum.

const MenuSettings = preload("res://menu_settings.gd")

const SAMPLE_RATE := 22050
const MAX_DURATION_SECONDS := 0.45
const MAX_SAMPLES := 9922
const MIN_GAP_SECONDS := 0.02
const DEDUPE_SECONDS := 0.06
const LOG_LIMIT := 32
const SILENT_VOLUME_DB := -80.0

## Bounded cue set: UI focus/confirm/cancel, placement, invalid placement,
## bridge/general error, construction completion, and objective/progression
## (first-hour steps, achievements, milestones, age-up).
const CUE_IDS := [
	"ui_focus",
	"ui_confirm",
	"ui_cancel",
	"placement",
	"placement_invalid",
	"error",
	"completion",
	"objective",
]

## Each note is `[frequency_hz, start_seconds, duration_seconds, gain]`.
const CUE_DEFS := {
	"ui_focus": {
		"duration": 0.04,
		"notes": [[880.0, 0.0, 0.035, 0.28]],
	},
	"ui_confirm": {
		"duration": 0.13,
		"notes": [
			[660.0, 0.0, 0.05, 0.32],
			[990.0, 0.05, 0.07, 0.32],
		],
	},
	"ui_cancel": {
		"duration": 0.14,
		"notes": [
			[520.0, 0.0, 0.05, 0.32],
			[349.0, 0.05, 0.08, 0.32],
		],
	},
	"placement": {
		"duration": 0.19,
		"notes": [
			[523.25, 0.0, 0.045, 0.28],
			[659.25, 0.045, 0.045, 0.28],
			[783.99, 0.09, 0.09, 0.28],
		],
	},
	"placement_invalid": {
		"duration": 0.19,
		"notes": [
			[196.0, 0.0, 0.075, 0.36],
			[146.83, 0.075, 0.105, 0.36],
		],
	},
	"error": {
		"duration": 0.22,
		"notes": [
			[246.94, 0.0, 0.08, 0.34],
			[246.94, 0.11, 0.10, 0.34],
		],
	},
	"completion": {
		"duration": 0.31,
		"notes": [
			[523.25, 0.0, 0.06, 0.28],
			[659.25, 0.06, 0.06, 0.28],
			[783.99, 0.12, 0.06, 0.28],
			[1046.5, 0.18, 0.12, 0.30],
		],
	},
	"objective": {
		"duration": 0.39,
		"notes": [
			[392.0, 0.0, 0.08, 0.28],
			[523.25, 0.08, 0.08, 0.28],
			[659.25, 0.16, 0.08, 0.28],
			[783.99, 0.24, 0.14, 0.30],
		],
	},
}

var _streams: Dictionary = {}
var _player: AudioStreamPlayer = null
var _clock := 0.0
var _last_play_clock := -1000.0
var _last_cue_clock: Dictionary = {}
var _log: Array = []
var played_count := 0
var skipped_count := 0
var skip_reasons: Dictionary = {}
var world_suppressed := false
var auto_tick := true
var _playback_volume := -1
var _playback_gain := 0.0
var _playback_volume_db := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_player()
	_sync_playback_volume()


func _process(delta: float) -> void:
	if auto_tick:
		advance(delta)


## Release playback objects and cached streams with the tree. A cue holds an
## `AudioStreamPlaybackWAV` (and through it the `AudioStreamWAV`) until the
## AudioServer mix thread reclaims it, so leaving without stopping leaks both
## at exit. Cached streams are rebuilt on demand, so clearing them is safe.
func _exit_tree() -> void:
	if _player != null and is_instance_valid(_player):
		var had_playback := _player.playing or _player.stream_paused
		_player.stop()
		_player.stream = null
		if had_playback:
			# A stopped playback is reclaimed on the AudioServer's next mix
			# step. At exit no frame follows, so give the mix thread that step
			# (bounded by one buffer plus margin) before the server is torn
			# down; otherwise the playback and its stream are reported as
			# leaked ObjectDB instances.
			var wait_seconds := maxf(AudioServer.get_time_to_next_mix(), 0.0) + 0.05
			OS.delay_msec(int(ceil(wait_seconds * 1000.0)))
	_player = null
	_streams.clear()


## Advance the frame/simulated-delta clock used by rate limits and dedupe.
func advance(delta: float) -> void:
	if delta > 0.0:
		_clock += delta


func set_auto_tick(enabled: bool) -> void:
	auto_tick = enabled


func set_world_suppressed(suppressed: bool) -> void:
	world_suppressed = suppressed


func playback_count() -> int:
	return played_count


func playback_log() -> Array:
	return _log.duplicate(true)


func skip_count(reason: String) -> int:
	return int(skip_reasons.get(reason, 0))


## Live cue playback volume (`sound_cue_volume`, 0..100).
func playback_volume() -> int:
	return MenuSettings.sanitize_sound_cue_volume(
		MenuSettings.ensure_sound_cue_volume_loaded()
	)


## Linear playback gain (0.0..1.0) for the live cue volume.
func playback_gain() -> float:
	return float(playback_volume()) / float(MenuSettings.MAX_VOLUME)


## Player gain in dB; 0% maps to the -80 dB silent floor.
func playback_volume_db() -> float:
	var gain := playback_gain()
	if gain <= 0.0:
		return SILENT_VOLUME_DB
	return linear_to_db(gain)


## Push the live cue volume to the player before playback. The deterministic
## PCM streams are never scaled or regenerated; only player gain changes.
func _sync_playback_volume() -> void:
	_playback_volume = playback_volume()
	_playback_gain = playback_gain()
	_playback_volume_db = playback_volume_db()
	if _player != null and is_instance_valid(_player):
		_player.volume_db = _playback_volume_db


func reset_stats() -> void:
	played_count = 0
	skipped_count = 0
	skip_reasons.clear()
	_log.clear()


## Static deterministic PCM bytes for `cue_id` (empty for unknown ids).
static func pcm_bytes(cue_id: String) -> PackedByteArray:
	var bytes := PackedByteArray()
	if not CUE_DEFS.has(cue_id):
		return bytes
	var definition: Dictionary = CUE_DEFS[cue_id]
	var duration := clampf(float(definition.get("duration", 0.0)), 0.0, MAX_DURATION_SECONDS)
	var samples := mini(roundi(duration * float(SAMPLE_RATE)), MAX_SAMPLES)
	if samples <= 0:
		return bytes
	bytes.resize(samples * 2)
	var notes: Array = definition.get("notes", [])
	for index in samples:
		var t := float(index) / float(SAMPLE_RATE)
		var mix := 0.0
		for raw_note in notes:
			if not (raw_note is Array) or (raw_note as Array).size() < 4:
				continue
			var note: Array = raw_note
			var freq := float(note[0])
			var start := float(note[1])
			var note_duration := float(note[2])
			var gain := float(note[3])
			if t < start or t >= start + note_duration:
				continue
			var local_t := t - start
			var attack := minf(0.008, note_duration * 0.25)
			var release := minf(0.03, note_duration * 0.35)
			var env := 1.0
			if attack > 0.0 and local_t < attack:
				env = local_t / attack
			elif release > 0.0 and local_t > note_duration - release:
				env = maxf(0.0, (note_duration - local_t) / release)
			mix += gain * env * (
				sin(TAU * freq * local_t)
				+ 0.15 * sin(TAU * freq * 2.0 * local_t)
			)
		var sample := int(round(clampf(mix, -1.0, 1.0) * 32767.0))
		bytes.encode_s16(index * 2, sample)
	return bytes


static func synthesize(cue_id: String) -> AudioStreamWAV:
	if not CUE_DEFS.has(cue_id):
		return null
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = pcm_bytes(cue_id)
	return stream


static func fnv1a32(bytes: PackedByteArray) -> String:
	var hash := 0x811c9dc5
	for byte in bytes:
		hash ^= int(byte)
		hash = (hash * 0x01000193) & 0xffffffff
	return "%08x" % hash


static func pcm_hash(cue_id: String) -> String:
	return fnv1a32(pcm_bytes(cue_id))


func stream_for_cue(cue_id: String) -> AudioStreamWAV:
	if not CUE_DEFS.has(cue_id):
		return null
	if _streams.has(cue_id):
		return _streams[cue_id]
	var stream := synthesize(cue_id)
	_streams[cue_id] = stream
	return stream


## Deterministic synthesis report: per-cue hash, byte/sample counts, rate,
## duration, and stream length, plus the global bounded flag. Used by the
## headless smoke and safe to call before audio is available.
func synth_snapshot() -> Dictionary:
	var cues := {}
	var total_bytes := 0
	var bounded := true
	for cue_id in CUE_IDS:
		var bytes := pcm_bytes(str(cue_id))
		var samples := bytes.size() / 2
		var duration := float(samples) / float(SAMPLE_RATE)
		var stream := stream_for_cue(str(cue_id))
		var length := stream.get_length() if stream != null else 0.0
		cues[str(cue_id)] = {
			"hash": fnv1a32(bytes),
			"bytes": bytes.size(),
			"samples": samples,
			"rate": SAMPLE_RATE,
			"duration": duration,
			"length": length,
		}
		total_bytes += bytes.size()
		if bytes.is_empty() or samples > MAX_SAMPLES \
				or duration > MAX_DURATION_SECONDS or duration <= 0.0 \
				or (stream != null and absf(length - duration) > 0.002):
			bounded = false
	return {
		"cue_count": CUE_IDS.size(),
		"bounded": bounded,
		"total_bytes": total_bytes,
		"cues": cues,
	}


func play_ui_cue(cue_id: String) -> Dictionary:
	return play_cue(cue_id, false)


func play_world_cue(cue_id: String) -> Dictionary:
	return play_cue(cue_id, true)


func play_cue(cue_id: String, world_context: bool = false) -> Dictionary:
	if not CUE_IDS.has(cue_id):
		return _skip(cue_id, "unknown", world_context)
	var gate := _gate_reason(world_context)
	if gate != "":
		return _skip(cue_id, gate, world_context)
	if _clock - _last_play_clock < MIN_GAP_SECONDS:
		return _skip(cue_id, "rate_limited", world_context)
	if _last_cue_clock.has(cue_id) \
			and _clock - float(_last_cue_clock[cue_id]) < DEDUPE_SECONDS:
		return _skip(cue_id, "deduped", world_context)
	if not _ensure_player():
		return _skip(cue_id, "audio_unavailable", world_context)
	var stream := stream_for_cue(cue_id)
	if stream == null:
		return _skip(cue_id, "synth", world_context)
	_sync_playback_volume()
	_player.stream = stream
	_player.play()
	_last_play_clock = _clock
	_last_cue_clock[cue_id] = _clock
	played_count += 1
	_log.append({
		"cue": cue_id,
		"context": "world" if world_context else "ui",
		"clock": snappedf(_clock, 0.0001),
		"volume": _playback_volume,
		"gain": snappedf(_playback_gain, 0.001),
	})
	if _log.size() > LOG_LIMIT:
		_log = _log.slice(_log.size() - LOG_LIMIT, _log.size())
	return {
		"ok": true,
		"played": true,
		"cue": cue_id,
		"reason": "",
		"count": played_count,
	}


func _skip(cue_id: String, reason: String, world_context: bool) -> Dictionary:
	skipped_count += 1
	skip_reasons[reason] = int(skip_reasons.get(reason, 0)) + 1
	return {
		"ok": false,
		"played": false,
		"cue": cue_id,
		"reason": reason,
		"context": "world" if world_context else "ui",
		"count": played_count,
	}


func _gate_reason(world_context: bool) -> String:
	if world_context and world_suppressed:
		return "suppressed"
	if not MenuSettings.ensure_sound_cues_loaded():
		return "off"
	MenuSettings.ensure_audio_loaded()
	if MenuSettings.live_muted:
		return "muted"
	if MenuSettings.live_volume <= 0:
		return "volume_zero"
	if not _audio_bus_available():
		return "audio_unavailable"
	if AudioServer.is_bus_mute(0):
		return "muted"
	if AudioServer.get_bus_volume_db(0) <= -79.5:
		return "volume_zero"
	return ""


func _audio_bus_available() -> bool:
	return AudioServer.get_bus_count() > 0 and AudioServer.get_bus_index("Master") >= 0


func _ensure_player() -> bool:
	if _player != null and is_instance_valid(_player):
		return true
	if not _audio_bus_available():
		return false
	var existing := get_node_or_null("CuePlayer") as AudioStreamPlayer
	if existing != null:
		_player = existing
		return true
	_player = AudioStreamPlayer.new()
	_player.name = "CuePlayer"
	_player.bus = "Master"
	add_child(_player)
	return true
