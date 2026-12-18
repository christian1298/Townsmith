extends Node3D

## Deterministic headless contract for procedural UI and city sound cues
## (docs/100 B-138, docs/102).
##
## Covers synthesis determinism and bounds (eight cues, two identical renders,
## PCM hashes/length/rate), cue mapping, real UI focus/confirm/cancel triggers,
## placement valid/invalid and bridge-error cues, one cue per construction
## completion batch, objective/achievement/milestone/age-up cues, Master mute
## and volume 0 gating (zero streams played), On/Off default and persistence,
## profile isolation, pause/photo/frozen suppression, no save/checksum changes,
## keyboard/pad reachability, Reduced-motion instant open, and EN/DE/pseudo
## bounded copy.
##
## Run with:
##   godot --headless --path godot res://sound_cues_smoke.tscn \
##     -- --sound-cues-smoke --profile sound_cues_smoke

const WorldScene = preload("res://world_placement.tscn")
const MainMenuScene = preload("res://main_menu.tscn")
const PauseMenuScene = preload("res://pause_menu.tscn")
const SoundCues = preload("res://sound_cues.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const PROFILE := "sound_cues_smoke"
const SEED := 2026
const BATCH_X := 193.0
const BATCH_Z := 125.0
const BATCH_STEP := 24.0
const ADVANCE_SECONDS := 7200.0
const SPOT_STEP := 8.0
const SPOT_RINGS := 12

var _checks := 0
var _volume_checks := 0
var _failures: PackedStringArray = []
var _world
var _sound_snapshot := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _volume_check(condition: bool, label: String) -> bool:
	_volume_checks += 1
	return _check(condition, label)


func _run() -> void:
	_remove_file(MenuSettings.active_settings_path())
	for id in [PROFILE, "sound_cues_other", "sound_cues_a", "sound_cues_b", "sound_cues_template"]:
		var paths := MenuSettings.profile_paths(id)
		_remove_tree(str(paths["settings"]).get_base_dir())
	MenuSettings.apply_sound_cues(MenuSettings.DEFAULT_SOUND_CUES)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	MenuSettings.apply(80, false)

	_test_synthesis()
	await _test_menu_ui_and_settings()
	await _test_world_and_pause()
	_cleanup()
	_report()


# --- synthesis --------------------------------------------------------------

func _test_synthesis() -> void:
	var node := SoundCues.new()
	add_child(node)
	node.set_auto_tick(false)
	var first: Dictionary = node.synth_snapshot()
	_check(int(first["cue_count"]) == SoundCues.CUE_IDS.size(), "synth.cue_count")
	_check(SoundCues.CUE_IDS.size() == 8, "synth.bounded_set")
	_check(bool(first["bounded"]), "synth.bounded")
	_check(int(first["total_bytes"]) > 0 and int(first["total_bytes"]) < 100000, "synth.total_bytes")
	var unique_ids := {}
	var second_node := SoundCues.new()
	add_child(second_node)
	second_node.set_auto_tick(false)
	var second: Dictionary = second_node.synth_snapshot()
	for raw_id in SoundCues.CUE_IDS:
		var id := str(raw_id)
		unique_ids[id] = true
		var cue: Dictionary = first["cues"][id]
		var cue2: Dictionary = second["cues"][id]
		_check(str(cue["hash"]) == str(cue2["hash"]), "synth.hash_" + id)
		_check(
			SoundCues.pcm_bytes(id) == SoundCues.pcm_bytes(id)
			and SoundCues.pcm_bytes(id) == SoundCues.synthesize(id).data,
			"synth.pcm_" + id
		)
		_check(
			int(cue["bytes"]) > 0
			and int(cue["bytes"]) % 2 == 0
			and int(cue["samples"]) <= SoundCues.MAX_SAMPLES
			and int(cue["rate"]) == SoundCues.SAMPLE_RATE
			and float(cue["duration"]) > 0.0
			and float(cue["duration"]) <= SoundCues.MAX_DURATION_SECONDS
			and float(cue["length"]) > 0.0,
			"synth.bounds_" + id
		)
	_check(unique_ids.size() == SoundCues.CUE_IDS.size(), "synth.unique_ids")
	_check(SoundCues.pcm_bytes("not_a_cue").is_empty(), "synth.unknown_empty")
	_check(SoundCues.synthesize("not_a_cue") == null, "synth.unknown_null")
	# Combined deterministic digest printed for the shell's two-run comparison.
	var digest_parts := PackedStringArray()
	for raw_id in SoundCues.CUE_IDS:
		digest_parts.append(str(first["cues"][str(raw_id)]["hash"]))
	_sound_snapshot = first
	print("SOUND_CUES_SYNTH cues=%d rate=%d total_bytes=%d max_ms=%d hash=%s" % [
		SoundCues.CUE_IDS.size(),
		SoundCues.SAMPLE_RATE,
		int(first["total_bytes"]),
		roundi(maxf(0.0, float((first["cues"]["objective"] as Dictionary)["duration"])) * 1000.0),
		SoundCues.fnv1a32("".join(digest_parts).to_utf8_buffer()),
	])
	node.queue_free()
	second_node.queue_free()


# --- main menu UI / settings / gating ---------------------------------------

func _test_menu_ui_and_settings() -> void:
	var active_path := MenuSettings.active_settings_path()
	var defaults := MenuSettings.defaults()
	_volume_check(
		int(defaults.get("sound_cue_volume", -1))
			== MenuSettings.DEFAULT_SOUND_CUE_VOLUME
		and MenuSettings.DEFAULT_SOUND_CUE_VOLUME == 80,
		"cue_volume.default"
	)
	_volume_check(
		MenuSettings.sanitize_sound_cue_volume(35) == 35
		and MenuSettings.sanitize_sound_cue_volume(0) == 0
		and MenuSettings.sanitize_sound_cue_volume(100.4) == 100
		and MenuSettings.sanitize_sound_cue_volume(150) == 100
		and MenuSettings.sanitize_sound_cue_volume(-12) == 0
		and MenuSettings.sanitize_sound_cue_volume(37.6) == 38,
		"cue_volume.sanitize_clamp"
	)
	_volume_check(
		MenuSettings.sanitize_sound_cue_volume(null)
			== MenuSettings.DEFAULT_SOUND_CUE_VOLUME
		and MenuSettings.sanitize_sound_cue_volume("55")
			== MenuSettings.DEFAULT_SOUND_CUE_VOLUME
		and MenuSettings.sanitize_sound_cue_volume(true)
			== MenuSettings.DEFAULT_SOUND_CUE_VOLUME
		and MenuSettings.sanitize_sound_cue_volume(NAN)
			== MenuSettings.DEFAULT_SOUND_CUE_VOLUME
		and MenuSettings.sanitize_sound_cue_volume(INF)
			== MenuSettings.DEFAULT_SOUND_CUE_VOLUME,
		"cue_volume.sanitize_invalid"
	)
	_volume_check(
		MenuSettings.apply_sound_cue_volume(150) == 100
		and MenuSettings.sound_cue_volume == 100
		and MenuSettings.apply_sound_cue_volume(-4) == 0
		and MenuSettings.sound_cue_volume == 0
		and MenuSettings.apply_sound_cue_volume("bad") == 80
		and MenuSettings.sound_cue_volume == 80,
		"cue_volume.apply_clamp"
	)
	MenuSettings.apply_sound_cues(true)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	MenuSettings.apply(80, false)
	var menu = MainMenuScene.instantiate()
	add_child(menu)
	await get_tree().process_frame
	await get_tree().process_frame
	var menu_sound = menu.get_node_or_null("SoundCues")
	_check(menu_sound != null and menu_sound == menu._sound_cues_node, "ui.sound_node")
	_check(menu.get_node_or_null("SoundCues") != null and menu_sound.get_node_or_null("CuePlayer") != null, "ui.single_player")
	menu_sound.set_auto_tick(false)
	menu_sound.reset_stats()
	menu_sound.advance(1.0)

	# Focus, confirm, and cancel cues at real main-menu edges.
	menu._on_button_focus(2)
	menu_sound.advance(0.2)
	_check(
		menu_sound.playback_count() == 1
		and str(menu_sound.playback_log()[-1]["cue"]) == "ui_focus"
		and str(menu_sound.playback_log()[-1]["context"]) == "ui",
		"ui.focus"
	)
	var smoke_was: bool = menu._smoke_mode
	menu._smoke_mode = false
	menu._on_button_pressed("settings")
	menu_sound.advance(0.2)
	_check(
		menu._settings_overlay.visible
		and str(menu_sound.playback_log()[-1]["cue"]) == "ui_confirm",
		"ui.open_confirm"
	)
	menu._on_settings_cancel()
	menu_sound.advance(0.2)
	_check(
		not menu._settings_overlay.visible
		and str(menu_sound.playback_log()[-1]["cue"]) == "ui_cancel",
		"ui.cancel"
	)
	menu._smoke_mode = smoke_was

	# Row/control/a11y/focus chain and live preview + Cancel restore.
	menu._open_settings()
	await get_tree().process_frame
	_check(
		menu._settings_sound_cues != null
		and menu._settings_sound_cues.focus_mode == Control.FOCUS_ALL
		and menu._settings_sound_cues.item_count == 2
		and menu._settings_sound_cues.selected == 0
		and str(menu._settings_sound_cues_label.text) == "Sound cues",
		"ui.row"
	)
	_volume_check(
		menu._settings_sound_cue_volume != null
		and menu._settings_sound_cue_volume is HSlider
		and menu._settings_sound_cue_volume.focus_mode == Control.FOCUS_ALL
		and menu._settings_sound_cue_volume.min_value == 0.0
		and menu._settings_sound_cue_volume.max_value == 100.0
		and menu._settings_sound_cue_volume.step == 1.0
		and is_equal_approx(menu._settings_sound_cue_volume.value, 80.0)
		and str(menu._settings_sound_cue_volume_label.text) == "Sound cue volume"
		and str(menu._settings_sound_cue_volume_value.text) == "80%",
		"cue_volume.ui_row"
	)
	_check(
		menu._settings_sound_cues.focus_neighbor_top == menu._settings_mute.get_path()
		and menu._settings_sound_cues.focus_neighbor_bottom == menu._settings_sound_cue_volume.get_path()
		and menu._settings_sound_cue_volume.focus_neighbor_top == menu._settings_sound_cues.get_path()
		and menu._settings_sound_cue_volume.focus_neighbor_bottom == menu._settings_window.get_path()
		and menu._settings_window.focus_neighbor_top == menu._settings_sound_cue_volume.get_path(),
		"ui.focus_chain"
	)
	var snap: Dictionary = menu.accessibility_snapshot()
	var entry: Dictionary = snap["settings"].get("sound_cues", {}) as Dictionary
	_check(
		str(entry.get("role", "")) == "option"
		and bool(entry.get("reachable", false))
		and str(entry.get("name", "")) == "Sound cues"
		and not str(entry.get("description", "")).is_empty()
		and str(entry.get("description", "")).length() <= 160
		and menu._a11y_no_leak(snap)
		and menu._a11y_descriptions_bounded(snap),
		"ui.a11y"
	)
	var volume_entry: Dictionary = snap["settings"].get("sound_cue_volume", {}) as Dictionary
	var volume_label_entry: Dictionary = snap["settings"].get("sound_cue_volume_label", {}) as Dictionary
	_volume_check(
		str(volume_entry.get("role", "")) == "slider"
		and bool(volume_entry.get("reachable", false))
		and str(volume_entry.get("name", "")) == "Sound cue volume"
		and not str(volume_entry.get("description", "")).is_empty()
		and _pseudo_length(str(volume_entry.get("description", ""))) <= 120
		and str(volume_label_entry.get("role", "")) == "label"
		and str(volume_label_entry.get("name", "")) == "Sound cue volume"
		and str(volume_label_entry.get("description", ""))
			== str(volume_entry.get("description", "")),
		"cue_volume.ui_a11y"
	)
	menu_sound.reset_stats()
	menu_sound.advance(1.0)
	menu._settings_sound_cues.select(1)
	menu._on_sound_cues_selected(1)
	menu._settings_sound_cue_volume.value = 35.0
	_volume_check(
		not menu._sound_cues
		and not MenuSettings.sound_cues
		and menu_sound.playback_count() == 0
		and menu._sound_cue_volume == 35
		and MenuSettings.sound_cue_volume == 35
		and str(menu._settings_sound_cue_volume_value.text) == "35%",
		"cue_volume.ui_preview"
	)
	menu._on_settings_cancel()
	await get_tree().process_frame
	_check(
		menu._sound_cues and MenuSettings.sound_cues
		and menu._sound_cue_volume == 80
		and MenuSettings.sound_cue_volume == 80
		and not FileAccess.file_exists(active_path),
		"ui.cancel_restore"
	)

	# Save persists Off to the active profile; reload reflects it; Reset
	# restores On live and on disk.
	menu._open_settings()
	_volume_check(
		is_equal_approx(menu._settings_sound_cue_volume.value, 80.0)
		and str(menu._settings_sound_cue_volume_value.text) == "80%",
		"cue_volume.reopen_restored"
	)
	menu._settings_sound_cues.select(1)
	menu._on_sound_cues_selected(1)
	menu._settings_sound_cue_volume.value = 35.0
	menu._on_settings_save()
	await get_tree().process_frame
	var saved_off: Dictionary = MenuSettings.load_from(active_path)
	_volume_check(
		FileAccess.file_exists(active_path)
		and bool(saved_off.get("sound_cues", true)) == false
		and int(saved_off.get("sound_cue_volume", -1)) == 35
		and MenuSettings.load_sound_cue_volume(active_path) == 35
		and active_path.contains("/profiles/" + PROFILE + "/")
		and bool(saved_off.get("loaded", false)),
		"cue_volume.persist.save"
	)
	menu._load_settings()
	menu._apply_locale(menu._language)
	menu._open_settings()
	await get_tree().process_frame
	_volume_check(
		not menu._sound_cues
		and not MenuSettings.sound_cues
		and menu._settings_sound_cues.selected == 1
		and menu._sound_cue_volume == 35
		and MenuSettings.sound_cue_volume == 35
		and is_equal_approx(menu._settings_sound_cue_volume.value, 35.0),
		"cue_volume.persist.reload"
	)
	menu._on_settings_cancel()
	menu._open_settings()
	menu._on_settings_reset()
	_check(
		menu._sound_cues and MenuSettings.sound_cues
		and menu._settings_sound_cues.selected == 0
		and bool(MenuSettings.load_from(active_path).get("sound_cues", true)) == false,
		"persist.reset_live"
	)
	_volume_check(
		menu._sound_cue_volume == 80
		and MenuSettings.sound_cue_volume == 80
		and is_equal_approx(menu._settings_sound_cue_volume.value, 80.0)
		and str(menu._settings_sound_cue_volume_value.text) == "80%"
		and int(MenuSettings.load_from(active_path).get("sound_cue_volume", -1)) == 35,
		"cue_volume.reset_live"
	)
	menu._on_settings_cancel()
	_check(not MenuSettings.sound_cues, "persist.reset_cancel_restore")
	menu._open_settings()
	menu._on_settings_reset()
	menu._on_settings_save()
	await get_tree().process_frame
	_check(bool(MenuSettings.load_from(active_path).get("sound_cues", false)), "persist.reset_save_on")
	_volume_check(
		int(MenuSettings.load_from(active_path).get("sound_cue_volume", -1)) == 80,
		"cue_volume.reset_save_default"
	)
	menu._load_settings()
	menu._apply_locale(menu._language)

	# Older files without the key default On; profile isolation keeps a second
	# profile at its own default and never touches the active file.
	var legacy_path := "user://sound_cues_legacy_probe.cfg"
	_remove_file(legacy_path)
	var legacy := ConfigFile.new()
	legacy.set_value("settings", "version", 1)
	legacy.set_value("audio", "master_volume", 75)
	legacy.set_value("audio", "muted", false)
	_check(legacy.save(legacy_path) == OK, "persist.legacy_write")
	var legacy_state: Dictionary = MenuSettings.load_from(legacy_path)
	_check(
		bool(legacy_state.get("sound_cues", false)) == true
		and MenuSettings.sanitize_sound_cues("off") == true
		and MenuSettings.sanitize_sound_cues(null) == true,
		"persist.legacy_default_on"
	)
	_volume_check(
		int(legacy_state.get("sound_cue_volume", -1)) == 80
		and MenuSettings.load_sound_cue_volume(legacy_path) == 80,
		"cue_volume.legacy_default"
	)
	_remove_file(legacy_path)
	var other_path := str(MenuSettings.profile_paths("sound_cues_other")["settings"])
	var active_before: String = FileAccess.get_file_as_string(active_path)
	_remove_file(other_path)
	_check(bool(MenuSettings.load_from(other_path).get("sound_cues", false)) == true, "persist.other_default_on")
	var temp_path := "user://sound_cues_off_probe.cfg"
	_remove_file(temp_path)
	_check(
		MenuSettings.save_to(
			temp_path, 80, false,
			null, null, null, null, null, null, null, null, null, null,
			null, null, null, null, null, null, null, null, null, null, null,
			false, 25
		) == OK,
		"persist.profile_write"
	)
	_check(
		bool(MenuSettings.load_from(temp_path).get("sound_cues", true)) == false
		and bool(MenuSettings.load_from(other_path).get("sound_cues", false)) == true
		and MenuSettings.load_sound_cues(temp_path) == false
		and FileAccess.get_file_as_string(active_path) == active_before,
		"persist.profile_isolation"
	)
	_volume_check(
		int(MenuSettings.load_from(temp_path).get("sound_cue_volume", -1)) == 25
		and MenuSettings.load_sound_cue_volume(temp_path) == 25
		and int(MenuSettings.load_from(other_path).get("sound_cue_volume", -1)) == 80
		and MenuSettings.load_from(other_path).get("sound_cue_volume", -1) == 80
		and FileAccess.get_file_as_string(active_path) == active_before,
		"cue_volume.profile_isolation"
	)
	_remove_file(temp_path)
	MenuSettings.apply_sound_cues(true)

	menu_sound.reset_stats()
	menu_sound.advance(1.0)
	var pcm_hash_before := SoundCues.pcm_hash("ui_confirm")
	MenuSettings.apply_sound_cue_volume(35)
	var gain_result: Dictionary = menu_sound.play_ui_cue("ui_confirm")
	var gain_log: Dictionary = menu_sound.playback_log()[-1]
	_volume_check(
		bool(gain_result.get("played", false))
		and menu_sound.playback_count() >= 1
		and menu_sound.playback_volume() == 35
		and is_equal_approx(menu_sound.playback_gain(), 0.35)
		and is_equal_approx(menu_sound.playback_volume_db(), linear_to_db(0.35))
		and is_equal_approx(
			float((menu_sound.get_node("CuePlayer") as AudioStreamPlayer).volume_db),
			linear_to_db(0.35)
		)
		and int(gain_log.get("volume", -1)) == 35
		and absf(float(gain_log.get("gain", -1.0)) - 0.35) < 0.001
		and SoundCues.pcm_hash("ui_confirm") == pcm_hash_before,
		"cue_volume.live_gain"
	)
	menu_sound.reset_stats()
	menu_sound.advance(1.0)
	MenuSettings.apply_sound_cue_volume(0)
	var silent_result: Dictionary = menu_sound.play_ui_cue("ui_confirm")
	var silent_log: Dictionary = menu_sound.playback_log()[-1]
	_volume_check(
		bool(silent_result.get("played", false))
		and menu_sound.playback_count() == 1
		and menu_sound.playback_volume() == 0
		and is_equal_approx(menu_sound.playback_gain(), 0.0)
		and is_equal_approx(menu_sound.playback_volume_db(), -80.0)
		and is_equal_approx(
			float((menu_sound.get_node("CuePlayer") as AudioStreamPlayer).volume_db),
			-80.0
		)
		and int(silent_log.get("volume", -1)) == 0
		and absf(float(silent_log.get("gain", -1.0))) < 0.0005,
		"cue_volume.zero_amplitude"
	)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)

	# Master mute and volume 0 gate every cue before the player (0 streams),
	# and Off does too.
	menu_sound.reset_stats()
	menu_sound.advance(1.0)
	MenuSettings.apply(0, false)
	var zero_result: Dictionary = menu_sound.play_ui_cue("ui_confirm")
	_check(
		not bool(zero_result.get("played", true))
		and str(zero_result.get("reason", "")) == "volume_zero"
		and menu_sound.playback_count() == 0
		and menu_sound.skip_count("volume_zero") == 1,
		"mute.volume_zero"
	)
	MenuSettings.apply(80, true)
	menu_sound.advance(1.0)
	var muted_result: Dictionary = menu_sound.play_ui_cue("ui_confirm")
	_check(
		not bool(muted_result.get("played", true))
		and str(muted_result.get("reason", "")) == "muted"
		and menu_sound.playback_count() == 0
		and menu_sound.skip_count("muted") == 1,
		"mute.muted"
	)
	MenuSettings.apply_sound_cues(false)
	MenuSettings.apply(80, false)
	MenuSettings.apply_sound_cue_volume(40)
	menu_sound.advance(1.0)
	var off_result: Dictionary = menu_sound.play_ui_cue("ui_confirm")
	_check(
		not bool(off_result.get("played", true))
		and str(off_result.get("reason", "")) == "off"
		and menu_sound.playback_count() == 0,
		"off.gate"
	)
	_volume_check(
		int(MenuSettings.sound_cue_volume) == 40
		and menu_sound.playback_count() == 0
		and str(off_result.get("reason", "")) == "off",
		"cue_volume.off_silent"
	)
	MenuSettings.apply_sound_cues(true)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	menu_sound.advance(1.0)
	var on_result: Dictionary = menu_sound.play_ui_cue("ui_confirm")
	_check(
		bool(on_result.get("played", false))
		and menu_sound.playback_count() == 1,
		"mute.unmuted_plays"
	)

	# Rate limit / dedupe in frame-delta terms: no burst, no wall clock.
	menu_sound.reset_stats()
	menu_sound.advance(1.0)
	_check(bool(menu_sound.play_ui_cue("ui_focus").get("played", false)), "rate.first")
	_check(
		not bool(menu_sound.play_ui_cue("ui_focus").get("played", true))
		and menu_sound.skip_count("rate_limited") + menu_sound.skip_count("deduped") >= 1,
		"rate.burst_limited"
	)
	menu_sound.advance(0.2)
	_check(bool(menu_sound.play_ui_cue("ui_focus").get("played", false)), "rate.after_delta")

	# Reduced-motion Settings open is instant (the new row adds no motion).
	MenuSettings.apply_reduced_motion(true)
	menu._reduced_motion = true
	menu._open_settings()
	_check(
		menu._settings_overlay.visible
		and is_equal_approx(menu._settings_overlay.modulate.a, 1.0)
		and not UiMotion.is_active(menu._settings_overlay)
		and menu._ring_target == menu._settings_slider,
		"ui.reduced_motion_instant"
	)

	# EN / DE labels + descriptions differ and stay within the 120-character
	# pseudo bound after the shared generator's expansion.
	var en_desc := str(entry.get("description", ""))
	var en_label := str(entry.get("name", ""))
	var en_volume_entry: Dictionary = snap["settings"].get("sound_cue_volume", {}) as Dictionary
	var en_volume_desc := str(en_volume_entry.get("description", ""))
	var en_volume_label := str(en_volume_entry.get("name", ""))
	_check(
		_pseudo_length(en_label) <= 120 and _pseudo_length(en_desc) <= 120,
		"i18n.pseudo_bounds"
	)
	_volume_check(
		_pseudo_length(en_volume_label) <= 120
		and _pseudo_length(en_volume_desc) <= 120
		and not en_volume_desc.is_empty(),
		"cue_volume.i18n_pseudo_bounds"
	)
	menu._apply_locale("de")
	var de_settings: Dictionary = menu.accessibility_snapshot()["settings"] as Dictionary
	var de_entry: Dictionary = de_settings["sound_cues"]
	var de_volume_entry: Dictionary = de_settings["sound_cue_volume"] as Dictionary
	_check(
		str(menu._settings_sound_cues_label.text) == "Klangsignale"
		and menu._settings_sound_cues.get_item_text(0) == "Ein"
		and menu._settings_sound_cues.get_item_text(1) == "Aus"
		and str(de_entry.get("name", "")) == "Klangsignale"
		and not str(de_entry.get("description", "")).is_empty()
		and str(de_entry.get("description", "")) != en_desc
		and str(de_entry.get("description", "")) != ""
		and _pseudo_length(str(de_entry.get("description", ""))) <= 160,
		"i18n.de"
	)
	_volume_check(
		str(menu._settings_sound_cue_volume_label.text) == "Klangsignallautstärke"
		and str(de_volume_entry.get("name", "")) == "Klangsignallautstärke"
		and not str(de_volume_entry.get("description", "")).is_empty()
		and str(de_volume_entry.get("description", "")) != en_volume_desc
		and _pseudo_length(str(de_volume_entry.get("description", ""))) <= 160,
		"cue_volume.i18n_de"
	)
	menu._apply_locale("en")
	_check(
		str(menu._settings_sound_cues_label.text) == "Sound cues"
		and menu._settings_sound_cues.get_item_text(0) == "On"
		and menu._settings_sound_cues.get_item_text(1) == "Off",
		"i18n.en"
	)
	_volume_check(
		str(menu._settings_sound_cue_volume_label.text) == "Sound cue volume"
		and str(menu._settings_sound_cue_volume_value.text) == "80%"
		and str((menu.accessibility_snapshot()["settings"] as Dictionary)
			.get("sound_cue_volume", {}).get("name", "")) == "Sound cue volume",
		"cue_volume.i18n_en"
	)
	menu._on_settings_cancel()
	MenuSettings.apply_reduced_motion(false)
	menu._reduced_motion = false
	menu.queue_free()
	await get_tree().process_frame
	# Clear dynamic state before the world proof.
	MenuSettings.apply_sound_cues(true)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	MenuSettings.apply(80, false)
	_remove_file(active_path)
	_remove_tree(active_path.get_base_dir())


# --- world cues / pause / photo / readonly ---------------------------------

func _test_world_and_pause() -> void:
	_menu_apply_clean_audio()
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.sound_cues.set_auto_tick(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_sound_cues(true)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	MenuSettings.apply(80, false)
	var world_sound = _world.get_node_or_null("SoundCues")
	_check(world_sound != null and world_sound == _world.sound_cues, "place.node_match")
	var sound_nodes: Array = _world.find_children("SoundCues", "", true, false)
	_check(sound_nodes.size() == 1, "place.node_count")
	_check(world_sound != null and world_sound.get_node_or_null("CuePlayer") != null, "place.single_player")
	world_sound.reset_stats()
	world_sound.advance(1.0)

	# Valid / invalid placement edges.
	_check(_world.blueprint_path != "" and _world._ensure_blueprint(), "place.blueprint")
	var spot := _find_spot(169.0, 125.0)
	_world.target_x = spot.x
	_world.target_z = spot.y
	_world._refresh_preview(true)
	_check(_world.preview_valid, "place.preview_valid")
	var before_count: int = _world.core.world_placement_count()
	_world.preview_valid = false
	world_sound.advance(0.2)
	var refused: bool = _world._place_at_target()
	_check(
		not refused
		and _world.core.world_placement_count() == before_count
		and _str_cue(world_sound) == "placement_invalid",
		"place.invalid"
	)
	_world._refresh_preview(true)
	world_sound.advance(0.2)
	var placed_ok: bool = _world._place_at_target()
	_check(
		placed_ok
		and _world.core.world_placement_count() == before_count + 1
		and _str_cue(world_sound) == "placement",
		"place.valid_commit"
	)

	# Bridge failure -> error cue (missing blueprint path), state unchanged.
	world_sound.advance(0.2)
	var real_blueprint: String = _world.blueprint_path
	_world.blueprint_path = _world.world_root.path_join("missing_sound_cue.tsbp")
	_world.preview_valid = true
	var before_error_count: int = _world.core.world_placement_count()
	var error_attempt: bool = _world._place_at_target()
	_world.blueprint_path = real_blueprint
	_world._refresh_preview(true)
	_check(
		not error_attempt
		and _world.core.world_placement_count() == before_error_count
		and _str_cue(world_sound) == "error",
		"error.bridge"
	)
	# Error toast path (bridge warnings/errors surface through this sink).
	world_sound.advance(0.2)
	_world._show_campaign_toast("sound probe error", 2.0, "error")
	_check(_str_cue(world_sound) == "error", "error.toast")
	_world.reset_notification_history()

	# Completion batch: three sites complete together, exactly one cue.
	_world.core.economy_borrow(SEED, 250000.0)
	_world.core.construction_add_materials(1000000)
	var batch_ids: Array = []
	for index in 3:
		var batch_spot := _find_spot(BATCH_X + BATCH_STEP * float(index), BATCH_Z)
		var result: Dictionary = _world.core.world_place_blueprint(
			SEED, real_blueprint, batch_spot.x, batch_spot.y, 0.0
		)
		if bool(result.get("ok", false)):
			batch_ids.append(int((result.get("placement", {}) as Dictionary).get("id", -1)))
	_check(batch_ids.size() == 3, "completion.place_batch")
	world_sound.reset_stats()
	world_sound.advance(1.0)
	_world._advance_construction(ADVANCE_SECONDS, true)
	world_sound.reset_stats()
	world_sound.advance(1.0)
	var batch_line: Dictionary = _world.flush_construction_announcements(true)
	var completion_cues := 0
	for log_entry in world_sound.playback_log():
		if str(log_entry.get("cue", "")) == "completion" \
				and str(log_entry.get("context", "")) == "world":
			completion_cues += 1
	_check(
		bool(batch_line.get("ok", false))
		and int(batch_line.get("count", 0)) >= 1
		and completion_cues == 1
		and world_sound.playback_count() == 1,
		"completion.one_batch_cue"
	)
	world_sound.advance(1.0)
	_check(
		_world.flush_construction_announcements(true).is_empty()
		and world_sound.playback_count() == 1,
		"completion.no_repeat"
	)

	# Objective / achievement / milestone / age-up progression cue edges.
	world_sound.reset_stats()
	world_sound.advance(1.0)
	_world._on_first_hour_step_completed("hut", "Place a hut")
	_check(_str_cue(world_sound) == "objective", "objective.step")
	world_sound.advance(0.2)
	_world._on_first_hour_completed()
	_check(
		_str_cue(world_sound) == "objective"
		and _count_cue(world_sound, "objective") == 2,
		"objective.complete"
	)
	world_sound.advance(0.2)
	var ach_shown: int = _world.apply_achievements_state({
		"ok": true,
		"earned": 1,
		"claimed": 0,
		"rows": [{
			"id": "sound_probe",
			"earned": true,
			"claimed": false,
			"progress": 1,
			"target": 1,
			"name": "base.ui.achievement.first_road",
		}],
	})
	_check(
		ach_shown == 1 and _str_cue(world_sound) == "objective",
		"objective.achievement"
	)
	world_sound.advance(0.2)
	var ach_dup: int = _world.apply_achievements_state({
		"ok": true,
		"earned": 1,
		"claimed": 0,
		"rows": [{
			"id": "sound_probe",
			"earned": true,
			"claimed": false,
			"progress": 1,
			"target": 1,
			"name": "base.ui.achievement.first_road",
		}],
	})
	_check(ach_dup == 0, "objective.achievement_no_replay")
	world_sound.advance(0.2)
	var ms_shown: int = _world.apply_milestones_state({
		"ok": true,
		"milestones": [{
			"id": "sound_ms_probe",
			"threshold": 100,
			"claimed": true,
			"available": false,
			"reward": 500.0,
			"name_key": "base.ui.milestone.pop_100",
		}],
	})
	_check(
		ms_shown == 1 and _str_cue(world_sound) == "objective",
		"objective.milestone"
	)
	world_sound.advance(0.2)
	_check(
		_world.apply_milestones_state({
			"ok": true,
			"milestones": [{
				"id": "sound_ms_probe",
				"threshold": 100,
				"claimed": true,
				"available": false,
				"reward": 500.0,
				"name_key": "base.ui.milestone.pop_100",
			}],
		}) == 0,
		"objective.milestone_no_replay"
	)
	_world._reset_sound_age_baseline()
	world_sound.reset_stats()
	world_sound.advance(1.0)
	_world._note_age_change("village")
	_check(world_sound.playback_count() == 0, "objective.age_seed_silent")
	_world._note_age_change("town")
	_check(
		_str_cue(world_sound) == "objective"
		and _count_cue(world_sound, "objective") == 1,
		"objective.age_up"
	)
	world_sound.advance(0.2)
	_world._note_age_change("town")
	_check(world_sound.playback_count() == 1, "objective.age_no_repeat")
	# Loaded-state resets do not replay completion/achievement/age cues.
	world_sound.reset_stats()
	_world._reset_construction_announcements()
	_world._reset_achievement_announcements()
	_world._reset_sound_age_baseline()
	_world._note_age_change("town")
	_check(world_sound.playback_count() == 0, "load.no_duplicate_cues")

	# Read-only proof: pure sound requests and settings changes leave the world
	# save bytes and every core checksum untouched.
	var checksum_before := _world_checksums()
	var probe_save: String = str(_world.world_root).path_join("sound_readonly_probe.json")
	var save_result: Dictionary = _world.core.world_save(probe_save)
	var save_bytes_before := FileAccess.get_file_as_bytes(probe_save)
	_check(bool(save_result.get("ok", false)) and save_bytes_before.size() > 0, "readonly.save_fixture")
	world_sound.reset_stats()
	world_sound.advance(1.0)
	for raw_id in SoundCues.CUE_IDS:
		world_sound.advance(0.2)
		_world._play_world_cue(str(raw_id))
	MenuSettings.apply_sound_cues(false)
	world_sound.advance(0.2)
	_world._play_world_cue("completion")
	MenuSettings.apply_sound_cues(true)
	_check(
		_world_checksums() == checksum_before
		and FileAccess.get_file_as_bytes(probe_save) == save_bytes_before,
		"readonly.unchanged"
	)

	# Pause/photo/frozen suppression for world cues.
	world_sound.reset_stats()
	world_sound.advance(1.0)
	_world.time_paused = true
	var paused_result: Dictionary = _world._play_world_cue("completion")
	_world.time_paused = false
	_check(
		not bool(paused_result.get("played", true))
		and str(paused_result.get("reason", "")) == "suppressed"
		and world_sound.playback_count() == 0,
		"pause.time_freeze_suppressed"
	)
	var entered_photo: bool = _world._enter_photo_mode()
	world_sound.advance(1.0)
	var photo_result: Dictionary = _world._play_world_cue("objective")
	_check(
		entered_photo and _world.photo_mode.is_active()
		and not bool(photo_result.get("played", true))
		and str(photo_result.get("reason", "")) == "suppressed"
		and world_sound.playback_count() == 0,
		"pause.photo_suppressed"
	)
	_world._exit_photo_mode()
	_check(not _world.photo_mode.is_active(), "pause.photo_exit")

	# Pause menu row: keyboard + pad reachable, live persisted toggle, and UI
	# cues still play while the tree is paused while world cues stay muted.
	var pause_path := "user://sound_cues_pause_smoke.cfg"
	_remove_file(pause_path)
	var pause = PauseMenuScene.instantiate()
	add_child(pause)
	await get_tree().process_frame
	pause.set_settings_path(pause_path)
	pause.configure(
		_world.i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable()
	)
	var pause_sound = pause.get_node_or_null("SoundCues")
	_check(pause_sound != null and pause_sound == pause._sound_cues_node, "pause.sound_node")
	pause_sound.set_auto_tick(false)
	pause_sound.reset_stats()
	pause_sound.advance(1.0)
	_check(pause.open() and get_tree().paused, "pause.open")
	var pause_snap: Dictionary = pause.accessibility_snapshot()
	var pause_status: Dictionary = pause_snap.get("status", {}) as Dictionary
	var pause_settings: Dictionary = pause_snap.get("settings", {}) as Dictionary
	var pause_entry: Dictionary = pause_settings.get("sound_cues", {}) as Dictionary
	var pause_volume_entry: Dictionary = pause_settings.get("sound_cue_volume", {}) as Dictionary
	var pause_volume_label: Dictionary = pause_settings.get("sound_cue_volume_label", {}) as Dictionary
	_check(
		int(pause_status.get("live", 0)) == 1
		and not str(pause_entry.get("description", "")).is_empty()
		and _pseudo_length(str(pause_entry.get("description", ""))) <= 120,
		"pause.polite_status_a11y"
	)
	_volume_check(
		str(pause_volume_entry.get("name", "")) == "Sound cue volume"
		and str(pause_volume_entry.get("description", "")).contains("80")
		and _pseudo_length(str(pause_volume_entry.get("description", ""))) <= 120
		and str(pause_volume_label.get("name", "")) == "Sound cue volume"
		and not str(pause_volume_label.get("description", "")).is_empty()
		and str(pause._sound_cue_volume_value.text) == "80%"
		and pause._sound_cue_volume_slider.focus_mode == Control.FOCUS_ALL,
		"cue_volume.pause_a11y"
	)
	_check(
		pause.focus_order().has("sound_cues")
		and pause.focus_order().has("sound_cue_volume")
		and int(pause_settings.get("sound_cue_volume_percent", -1)) == 80,
		"pause.focus_order"
	)
	_world.i18n.set_locale("de")
	pause.configure(_world.i18n, Callable(), "res://main_menu.tscn", Callable())
	var pause_snap_de: Dictionary = pause.accessibility_snapshot()
	var pause_entry_de: Dictionary = (pause_snap_de.get("settings", {}) as Dictionary).get("sound_cues", {}) as Dictionary
	var pause_volume_de: Dictionary = (pause_snap_de.get("settings", {}) as Dictionary).get("sound_cue_volume", {}) as Dictionary
	_check(
		str(pause._sound_cues_label.text) == "Klangsignale"
		and str(pause_entry_de.get("name", "")) == "Klangsignale"
		and str(pause_entry_de.get("description", "")) != str(pause_entry.get("description", "")),
		"pause.i18n_de"
	)
	_volume_check(
		str(pause._sound_cue_volume_label.text) == "Klangsignallautstärke"
		and str(pause_volume_de.get("name", "")) == "Klangsignallautstärke"
		and not str(pause_volume_de.get("description", "")).is_empty()
		and str(pause_volume_de.get("description", ""))
			!= str(pause_volume_entry.get("description", "")),
		"cue_volume.pause_i18n_de"
	)
	_world.i18n.set_locale("en")
	pause.configure(_world.i18n, Callable(), "res://main_menu.tscn", Callable())
	for _step in 16:
		if pause.focused_id() == "sound_cues":
			break
		pause.handle_key(KEY_DOWN)
	_check(pause.focused_id() == "sound_cues", "pause.keyboard_reach")
	pause_sound.advance(0.2)
	_check(
		pause_sound.playback_count() >= 1
		and str(pause_sound.playback_log()[-1]["cue"]) == "ui_focus",
		"pause.ui_focus_while_paused"
	)
	pause.handle_key(KEY_RIGHT)
	var persisted_off: Dictionary = MenuSettings.load_from(pause_path)
	_check(
		not pause.sound_cues_enabled()
		and not MenuSettings.sound_cues
		and bool(persisted_off.get("sound_cues", true)) == false,
		"pause.keyboard_off_persist"
	)
	pause.handle_joy_button(JOY_BUTTON_DPAD_RIGHT)
	var persisted_on: Dictionary = MenuSettings.load_from(pause_path)
	_check(
		pause.sound_cues_enabled()
		and MenuSettings.sound_cues
		and bool(persisted_on.get("sound_cues", false)) == true,
		"pause.pad_on_persist"
	)
	# Sound cue volume row follows Sound cues: keyboard and pad step it,
	# update the live player gain, and persist immediately.
	pause.handle_key(KEY_DOWN)
	_check(pause.focused_id() == "sound_cue_volume", "pause.cue_volume_keyboard_reach")
	_volume_check(
		pause.focused_id() == "sound_cue_volume"
		and pause.sound_cue_volume() == 80
		and MenuSettings.sound_cue_volume == 80
		and is_equal_approx(pause._sound_cue_volume_slider.value, 80.0),
		"cue_volume.pause_default"
	)
	pause.handle_key(KEY_LEFT)
	var persisted_cue_lower: Dictionary = MenuSettings.load_from(pause_path)
	_volume_check(
		pause.sound_cue_volume() == 75
		and MenuSettings.sound_cue_volume == 75
		and int(persisted_cue_lower.get("sound_cue_volume", -1)) == 75
		and is_equal_approx(pause._sound_cue_volume_slider.value, 75.0)
		and str(pause._sound_cue_volume_value.text) == "75%"
		and str(pause._sound_cue_volume_slider.accessibility_description).contains("75"),
		"cue_volume.pause_keyboard_left"
	)
	pause.handle_key(KEY_RIGHT)
	var persisted_cue_restore: Dictionary = MenuSettings.load_from(pause_path)
	_volume_check(
		pause.sound_cue_volume() == 80
		and MenuSettings.sound_cue_volume == 80
		and int(persisted_cue_restore.get("sound_cue_volume", -1)) == 80,
		"cue_volume.pause_keyboard_right"
	)
	pause.handle_joy_button(JOY_BUTTON_DPAD_RIGHT)
	var persisted_cue_pad: Dictionary = MenuSettings.load_from(pause_path)
	_volume_check(
		pause.sound_cue_volume() == 85
		and MenuSettings.sound_cue_volume == 85
		and int(persisted_cue_pad.get("sound_cue_volume", -1)) == 85
		and str(pause._sound_cue_volume_value.text) == "85%",
		"cue_volume.pause_pad_right"
	)
	pause.handle_joy_button(JOY_BUTTON_DPAD_LEFT)
	var persisted_cue_pad_back: Dictionary = MenuSettings.load_from(pause_path)
	_volume_check(
		pause.sound_cue_volume() == 80
		and MenuSettings.sound_cue_volume == 80
		and int(persisted_cue_pad_back.get("sound_cue_volume", -1)) == 80,
		"cue_volume.pause_pad_left"
	)
	# While the tree is paused, world cues stay suppressed but pause UI cue
	# confirms still play.
	world_sound.reset_stats()
	world_sound.advance(1.0)
	var paused_world: Dictionary = _world._play_world_cue("placement")
	_check(
		get_tree().paused
		and not bool(paused_world.get("played", true))
		and world_sound.playback_count() == 0,
		"pause.tree_world_suppressed"
	)
	pause_sound.reset_stats()
	pause_sound.advance(1.0)
	var ui_while_paused: Dictionary = pause_sound.play_ui_cue("ui_confirm")
	_check(bool(ui_while_paused.get("played", false)), "pause.ui_plays_while_paused")
	pause_sound.advance(0.2)
	pause.handle_key(KEY_ESCAPE)
	_check(
		not pause.is_open() and not get_tree().paused
		and str(pause_sound.playback_log()[-1]["cue"]) == "ui_cancel",
		"pause.cancel_cue"
	)
	_remove_file(pause_path)
	pause.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_sound_cues(true)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	_world.queue_free()
	await get_tree().process_frame


func _menu_apply_clean_audio() -> void:
	MenuSettings.apply_sound_cues(true)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	MenuSettings.apply(80, false)


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _str_cue(node) -> String:
	var log_entries: Array = node.playback_log()
	if log_entries.is_empty():
		return ""
	return str(log_entries[-1].get("cue", ""))


func _count_cue(node, cue_id: String) -> int:
	var count := 0
	for log_entry in node.playback_log():
		if str(log_entry.get("cue", "")) == cue_id:
			count += 1
	return count


func _world_checksums() -> Dictionary:
	return {
		"placement": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"road": str(_world.core.road_checksum()),
		"settlement": str(_world.core.settlement_checksum()),
		"terrain": str(_world.core.terrain_delta_checksum()),
	}


func _pseudo_length(text: String) -> int:
	return maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))


func _remove_file(path: String) -> void:
	if path.is_empty():
		return
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _remove_tree(absolute: String) -> void:
	if absolute.is_empty():
		return
	var full := ProjectSettings.globalize_path(absolute) if absolute.begins_with("user://") else absolute
	var dir := DirAccess.open(full)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		var child := full.path_join(entry)
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(child)
		entry = dir.get_next()


func _cleanup() -> void:
	for path in [
		"user://sound_cues_pause_smoke.cfg",
		MenuSettings.active_settings_path(),
	]:
		_remove_file(path)
	for id in ["sound_cues_other", "sound_cues_a", "sound_cues_b", "sound_cues_template"]:
		_remove_tree(str(MenuSettings.profile_paths(id)["settings"]).get_base_dir())
		_remove_file(str(MenuSettings.profile_paths(id)["settings"]))
	_remove_tree(str(MenuSettings.profile_paths(PROFILE)["settings"]).get_base_dir())
	MenuSettings.apply_sound_cues(MenuSettings.DEFAULT_SOUND_CUES)
	MenuSettings.apply_sound_cue_volume(MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	MenuSettings.apply(MenuSettings.DEFAULT_VOLUME, MenuSettings.DEFAULT_MUTED)


func _report() -> void:
	if _failures.is_empty():
		print(
			(
				"SOUND_CUES status=ok checks=%d synth=1 ui=1 place=1 error=1 "
				+ "completion=1 mute=1 off=1 persist=1 pause=1 readonly=1 "
				+ "pad=1 i18n=1"
			) % _checks
		)
		print(
			(
				"SOUND_CUE_VOLUME status=ok checks=%d default=1 clamp=1 "
				+ "persist=1 isolate=1 apply=1 zero=1 off=1 ui=1 pad=1 i18n=1"
			) % _volume_checks
		)
		print("SOUND_CUES_SMOKE status=ok")
		get_tree().quit(0)
		return
	print("SOUND_CUES_FAIL " + ", ".join(_failures))
	print(
		"SOUND_CUES status=error checks=%d problem=%s"
		% [_checks, _failures[0]]
	)
	get_tree().quit(1)
