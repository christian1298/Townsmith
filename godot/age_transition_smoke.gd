extends Node

## Headless contract for city age transition announcements (docs/100 B-121,
## docs/101, docs/59, docs/102).
##
## Boots the real `world_placement.tscn`, seeds the baseline from the real
## `core.progression_state(SEED)` bridge fixture, and drives the real toast /
## history / live-region sink:
##   baseline - fresh boot and `_load_world` seed the current age silently; an
##              old city at Masonry never replays its transition
##   edge     - repeated ticks in the same age and paused ticks do nothing;
##              photo mode hides the toast, restores it, and neither loses nor
##              doubles the announcement
##   once     - one upward transition announces once (also under Reduced
##              motion), and an identical state is suppressed
##   jump     - a multi-age jump announces only the final age once
##   pref     - System Off suppresses banner/history/a11y while still advancing
##              the edge; Banner shows/announces without a history row
##   history  - Banner + history records one localized row with severity/stamp
##   readonly - transitions, preferences, refresh, and load leave every store
##              checksum and save byte unchanged (no new save field)
##   i18n     - EN/DE names, unlocks, and locale-formatted thresholds differ;
##              no raw templates; pseudo-expanded final text stays <=120 chars
##
## Prints exactly:
##   AGE_TRANSITION status=ok checks=<n> edge=1 baseline=1 once=1 jump=1 pref=1 history=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const ToastA11y = preload("res://toast_a11y.gd")

const SEED := 2026
const SAVE_PATH := "user://age_transition_smoke_world.json"
const SAVE_BEFORE_PATH := "user://age_transition_smoke_before.json"
const SAVE_AFTER_PATH := "user://age_transition_smoke_after.json"
const A11Y_LIMIT := 120
const AGE_IDS := ["wood", "masonry", "industrial", "modern", "information"]
const AGE_INDEX := {
	"wood": 0,
	"masonry": 1,
	"industrial": 2,
	"modern": 3,
	"information": 4,
}
const AGE_THRESHOLDS := [0, 250, 20000, 150000, 750000]
const AGE_NEXT := {
	"wood": "masonry",
	"masonry": "industrial",
	"industrial": "modern",
	"modern": "information",
	"information": "",
}
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _fixture(age_id: String) -> Dictionary:
	var index := int(AGE_INDEX.get(age_id, -1))
	var next_id := str(AGE_NEXT.get(age_id, ""))
	var next_threshold := 0
	if next_id != "":
		next_threshold = int(AGE_THRESHOLDS[int(AGE_INDEX[next_id])])
	return {
		"ok": index >= 0,
		"seed": SEED,
		"population": int(AGE_THRESHOLDS[index]) if index >= 0 else 0,
		"age": age_id,
		"age_index": index,
		"next_age": next_id,
		"next_threshold": next_threshold,
		"progress": 0.0 if next_id != "" else 1.0,
		"final_age": next_id == "",
		"materials": [],
	}


func _pseudo(text: String) -> String:
	var body := ""
	var index := 0
	while index < text.length():
		var character := text.substr(index, 1)
		if character == "{":
			var close := text.find("}", index)
			if close >= 0:
				body += text.substr(index, close - index + 1)
				index = close + 1
				continue
		body += str(PSEUDO_ACCENTS.get(character, character))
		index += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var padding := target - body.length() - 2
	if padding > 0:
		body += "·".repeat(padding)
	return "«" + body + "»"


func _checksums() -> String:
	var core = _world.core
	return "|".join(PackedStringArray([
		str(core.world_placement_checksum()),
		str(core.population_checksum()),
		str(core.construction_checksum()),
		str(core.economy_checksum()),
		str(core.industry_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
		str(core.road_checksum()),
		str(core.lot_checksum()),
		str(core.settlement_checksum()),
		str(core.terrain_delta_checksum()),
		str(core.research_checksum()),
	]))


func _clear_history_and_ui() -> void:
	_world.reset_notification_history()
	_world.campaign_toast.visible = false
	_world.campaign_toast.text = ""
	_world.toast_a11y.reset_queue()
	if _world.campaign_toast_a11y != null:
		_world.campaign_toast_a11y.text = ""
		_world.campaign_toast_a11y.accessibility_live = ToastA11y.A11Y_LIVE_OFF


func _history_row(index: int = 0) -> Dictionary:
	var entries: Array = _world.toast_center.entries()
	if index < 0 or index >= entries.size():
		return {}
	return entries[index]


func _run() -> void:
	var edge_ok := true
	var baseline_ok := true
	var once_ok := true
	var jump_ok := true
	var pref_ok := true
	var history_ok := true
	var readonly_ok := true
	var i18n_ok := true

	MenuSettings.apply_notification_prefs({})
	MenuSettings.apply_reduced_motion(false)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.set_toast_announcements("polite")
	_world.set_toast_verbosity("normal")
	_world.time_paused = false
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_world._game_seconds = 100.0
	_world.save_path = ProjectSettings.globalize_path(SAVE_PATH)
	if not _check(_world.core != null and _world.campaign_toast != null, "setup.world"):
		return _report(edge_ok, baseline_ok, once_ok, jump_ok, pref_ok, history_ok, readonly_ok, i18n_ok)
	# A road gives the store checksums and save bytes a real projection.
	_check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road")

	# --- 1. Real progression bridge fixture and fresh baseline ------------
	var real_state: Dictionary = _world.core.progression_state(SEED)
	baseline_ok = _check(bool(real_state.get("ok", false)), "real.ok") and baseline_ok
	baseline_ok = _check(str(real_state.get("age", "")) == "wood", "real.age") and baseline_ok
	baseline_ok = _check(int(real_state.get("age_index", -1)) == 0, "real.index") and baseline_ok
	baseline_ok = _check(str(real_state.get("next_age", "")) == "masonry", "real.next") and baseline_ok
	baseline_ok = _check(int(real_state.get("next_threshold", -1)) == 250, "real.threshold") and baseline_ok
	baseline_ok = _check(_world._age_transition_last_index == 0, "boot.baseline_index") and baseline_ok
	baseline_ok = _check(_world.toast_center.size() == 0, "boot.no_history") and baseline_ok
	baseline_ok = _check(not _world.campaign_toast.visible, "boot.no_toast") and baseline_ok

	# --- 2. Baseline no-replay on load and on an old Masonry city ---------
	_clear_history_and_ui()
	var saved_ok: Dictionary = _world.core.world_save(_world.save_path)
	baseline_ok = _check(bool(saved_ok.get("ok", false)), "load.save") and baseline_ok
	baseline_ok = _check(_world._load_world(), "load.loaded") and baseline_ok
	baseline_ok = _check(_world._age_transition_last_index == 0, "load.baseline_index") and baseline_ok
	baseline_ok = _check(_world.toast_center.size() == 0, "load.no_history") and baseline_ok
	baseline_ok = _check(not _world.campaign_toast.visible, "load.no_toast") and baseline_ok

	_world._reset_age_transition_state()
	baseline_ok = _check(
		_world._seed_age_transition_baseline(_fixture("masonry")),
		"old.seed"
	) and baseline_ok
	baseline_ok = _check(_world._age_transition_last_index == 1, "old.index") and baseline_ok
	baseline_ok = _check(
		_world.apply_age_transition_state(_fixture("masonry")) == 0,
		"old.no_replay"
	) and baseline_ok
	baseline_ok = _check(_world.toast_center.size() == 0, "old.no_history") and baseline_ok
	baseline_ok = _check(not _world.campaign_toast.visible, "old.no_toast") and baseline_ok

	# A stale in-session baseline must be replaced by the loaded save's age.
	_world._seed_age_transition_baseline(_fixture("information"))
	baseline_ok = _check(_world._age_transition_last_index == 4, "load.stale_baseline") and baseline_ok
	baseline_ok = _check(_world._load_world(), "load.second") and baseline_ok
	baseline_ok = _check(_world._age_transition_last_index == 0, "load.reset_baseline") and baseline_ok
	baseline_ok = _check(
		_world.toast_center.size() == 0 and not _world.campaign_toast.visible,
		"load.second_silent"
	) and baseline_ok

	# --- 3. Readonly baseline capture (store checksums + save bytes) ------
	_clear_history_and_ui()
	var checksums_before := _checksums()
	var save_before: Dictionary = _world.core.world_save(ProjectSettings.globalize_path(SAVE_BEFORE_PATH))
	readonly_ok = _check(bool(save_before.get("ok", false)), "readonly.save_before") and readonly_ok
	var save_before_text := FileAccess.get_file_as_string(ProjectSettings.globalize_path(SAVE_BEFORE_PATH))

	# --- 4. Paused cadence does not poll; repeated ticks do nothing -------
	_world._reset_age_transition_state()
	_world._game_seconds = 110.0
	_world.time_paused = true
	_world._tick_age_transition(0.5)
	edge_ok = _check(_world._age_transition_last_index == -1, "paused.no_advance") and edge_ok
	edge_ok = _check(
		_world.toast_center.size() == 0 and not _world.campaign_toast.visible,
		"paused.silent"
	) and edge_ok
	_world.time_paused = false
	_world._tick_age_transition(0.5)
	edge_ok = _check(_world._age_transition_last_index == 0, "cadence.baseline") and edge_ok
	edge_ok = _check(
		_world.toast_center.size() == 0 and not _world.campaign_toast.visible,
		"cadence.seed_silent"
	) and edge_ok
	_world._tick_age_transition(0.5)
	_world._tick_age_transition(0.5)
	edge_ok = _check(_world._age_transition_last_index == 0, "cadence.same_age") and edge_ok
	edge_ok = _check(
		_world.toast_center.size() == 0 and not _world.campaign_toast.visible,
		"cadence.repeat_silent"
	) and edge_ok

	# --- 5. Single upward transition once, history, Reduced motion, photo --
	_clear_history_and_ui()
	_world._seed_age_transition_baseline(real_state)
	MenuSettings.apply_reduced_motion(true)
	_world._game_seconds = 120.0
	var fired_single: int = _world.apply_age_transition_state(_fixture("masonry"))
	once_ok = _check(fired_single == 1, "once.edge") and once_ok
	var masonry_text: String = _world.campaign_toast.text
	once_ok = _check(_world.campaign_toast.visible, "once.banner") and once_ok
	once_ok = _check(
		masonry_text.contains("New age:") and masonry_text.contains("Masonry")
			and masonry_text.contains("brick and stone buildings")
			and masonry_text.contains("250 residents")
			and not masonry_text.contains("!base.ui.")
			and not masonry_text.contains("{"),
		"once.text"
	) and once_ok
	once_ok = _check(_world.toast_center.size() == 1, "once.history_count") and once_ok
	history_ok = _check(_world.toast_center.size() == 1, "history.one_row") and history_ok
	var row := _history_row(0)
	history_ok = _check(str(row.get("text", "")) == masonry_text, "history.text") and history_ok
	history_ok = _check(str(row.get("severity", "")) == "info", "history.severity") and history_ok
	history_ok = _check(int(row.get("day", 0)) >= 1 and str(row.get("time", "")) != "", "history.stamp") and history_ok
	history_ok = _check(not row.has("focus"), "history.no_anchor") and history_ok
	once_ok = _check(_world.toast_a11y.pending_size() == 1, "once.a11y_queued") and once_ok
	_world._tick_toast_a11y(0.0)
	once_ok = _check(
		_world.campaign_toast_a11y.text == masonry_text
			and _world.campaign_toast_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE,
		"once.a11y_live"
	) and once_ok
	once_ok = _check(MenuSettings.reduced_motion, "once.reduced_motion_on") and once_ok
	MenuSettings.apply_reduced_motion(false)
	var accepted_after_single: int = _world.toast_a11y.accepted_count()
	once_ok = _check(
		_world.apply_age_transition_state(_fixture("masonry")) == 0,
		"once.duplicate_edge"
	) and once_ok
	once_ok = _check(
		_world.toast_center.size() == 1
			and _world.toast_a11y.accepted_count() == accepted_after_single,
		"once.duplicate_silent"
	) and once_ok

	# Photo mode hides the live toast and restores it without re-announcing.
	once_ok = _check(_world._enter_photo_mode(), "photo.enter") and once_ok
	once_ok = _check(not _world.campaign_toast.visible, "photo.hidden") and once_ok
	once_ok = _check(
		_world.toast_center.size() == 1
			and _world.toast_a11y.accepted_count() == accepted_after_single,
		"photo.no_duplicate"
	) and once_ok
	once_ok = _check(_world._exit_photo_mode(), "photo.exit") and once_ok
	once_ok = _check(_world.campaign_toast.visible, "photo.restored") and once_ok
	once_ok = _check(
		_world.toast_center.size() == 1
			and _world.toast_a11y.accepted_count() == accepted_after_single,
		"photo.no_double_after_exit"
	) and once_ok
	once_ok = _check(
		_world.apply_age_transition_state(_fixture("masonry")) == 0,
		"photo.edge_kept"
	) and once_ok

	# A transition delivered while photo mode is active stays hidden but still
	# records history/live-region once; exit does not replay it.
	_check(_world._enter_photo_mode(), "photo.active_enter")
	_clear_history_and_ui()
	_world._seed_age_transition_baseline(_fixture("wood"))
	_world._game_seconds = 130.0
	once_ok = _check(
		_world.apply_age_transition_state(_fixture("masonry")) == 1,
		"photo.active_edge"
	) and once_ok
	once_ok = _check(not _world.campaign_toast.visible, "photo.active_hidden") and once_ok
	once_ok = _check(_world.toast_center.size() == 1, "photo.active_history") and once_ok
	var active_accepted: int = _world.toast_a11y.accepted_count()
	once_ok = _check(
		active_accepted == 1 and _world.toast_a11y.pending_size() == 1,
		"photo.active_a11y_once"
	) and once_ok
	once_ok = _check(
		_world.apply_age_transition_state(_fixture("masonry")) == 0,
		"photo.active_duplicate"
	) and once_ok
	_check(_world._exit_photo_mode(), "photo.active_exit")
	once_ok = _check(
		_world.toast_center.size() == 1 and _world.toast_a11y.accepted_count() == active_accepted,
		"photo.active_not_doubled"
	) and once_ok

	# --- 6. Multiple-age jump announces only the final age once -----------
	_clear_history_and_ui()
	_world._seed_age_transition_baseline(_fixture("wood"))
	_world._game_seconds = 140.0
	jump_ok = _check(
		_world.apply_age_transition_state(_fixture("information")) == 1,
		"jump.edge"
	) and jump_ok
	var jump_text: String = _world.campaign_toast.text
	jump_ok = _check(
		jump_text.contains("Information") and jump_text.contains("composites and electronics")
			and jump_text.contains("750,000 residents")
			and not jump_text.contains("Masonry")
			and not jump_text.contains("Industrial")
			and not jump_text.contains("Modern"),
		"jump.final_age_only"
	) and jump_ok
	jump_ok = _check(_world.toast_center.size() == 1, "jump.one_history") and jump_ok
	jump_ok = _check(
		_world.apply_age_transition_state(_fixture("information")) == 0,
		"jump.duplicate"
	) and jump_ok
	jump_ok = _check(
		_world.toast_center.size() == 1
			and _world.toast_a11y.pending_size() == 1,
		"jump.no_extra"
	) and jump_ok
	_world._tick_toast_a11y(0.0)
	jump_ok = _check(
		_world.campaign_toast_a11y.text == jump_text,
		"jump.a11y_text"
	) and jump_ok

	# --- 7. Notification preferences Off / Banner / Banner+history --------
	_clear_history_and_ui()
	MenuSettings.apply_notification_pref("system", "off")
	_world._seed_age_transition_baseline(_fixture("wood"))
	_world._game_seconds = 150.0
	pref_ok = _check(
		_world.apply_age_transition_state(_fixture("masonry")) == 1,
		"pref.off_edge"
	) and pref_ok
	pref_ok = _check(_world._age_transition_last_index == 1, "pref.off_baseline") and pref_ok
	pref_ok = _check(
		not _world.campaign_toast.visible,
		"pref.off_no_banner"
	) and pref_ok
	pref_ok = _check(
		_world.toast_center.size() == 0 and _world.toast_a11y.pending_size() == 0,
		"pref.off_no_history_or_a11y"
	) and pref_ok

	MenuSettings.apply_notification_pref("system", "banner")
	pref_ok = _check(
		_world.apply_age_transition_state(_fixture("masonry")) == 0,
		"pref.reenable_no_replay"
	) and pref_ok
	pref_ok = _check(
		_world.toast_center.size() == 0 and not _world.campaign_toast.visible,
		"pref.reenable_silent"
	) and pref_ok

	_world._seed_age_transition_baseline(_fixture("masonry"))
	_world._game_seconds = 160.0
	pref_ok = _check(
		_world.apply_age_transition_state(_fixture("industrial")) == 1,
		"pref.banner_edge"
	) and pref_ok
	var industrial_text: String = _world.campaign_toast.text
	pref_ok = _check(
		_world.campaign_toast.visible and industrial_text.contains("Industrial"),
		"pref.banner_shown"
	) and pref_ok
	pref_ok = _check(_world.toast_center.size() == 0, "pref.banner_no_history") and pref_ok
	pref_ok = _check(_world.toast_a11y.pending_size() == 1, "pref.banner_a11y") and pref_ok
	_world._tick_toast_a11y(0.0)
	pref_ok = _check(
		_world.campaign_toast_a11y.text == industrial_text,
		"pref.banner_a11y_text"
	) and pref_ok
	MenuSettings.apply_notification_pref("system", "banner_history")

	# Banner + history on the next age records exactly one row.
	_clear_history_and_ui()
	_world._seed_age_transition_baseline(_fixture("industrial"))
	_world._game_seconds = 170.0
	history_ok = _check(
		_world.apply_age_transition_state(_fixture("modern")) == 1,
		"history.edge"
	) and history_ok
	history_ok = _check(_world.toast_center.size() == 1, "history.row") and history_ok
	history_ok = _check(
		str(_history_row(0).get("text", "")) == _world.campaign_toast.text
			and str(_history_row(0).get("severity", "")) == "info",
		"history.match"
	) and history_ok
	history_ok = _check(
		_world.apply_age_transition_state(_fixture("modern")) == 0
			and _world.toast_center.size() == 1,
		"history.dedupe"
	) and history_ok

	# --- 8. EN/DE strings, locale numbers, pseudo bound -------------------
	_world.i18n.set_locale("en")
	var en_texts: Array[String] = []
	var expected_en := {
		"masonry": ["Masonry", "brick and stone buildings", "250 residents"],
		"industrial": ["Industrial", "steel, concrete, and factories", "20,000 residents"],
		"modern": ["Modern", "reinforced concrete high-rises", "150,000 residents"],
		"information": ["Information", "composites and electronics", "750,000 residents"],
	}
	for step in range(1, AGE_IDS.size()):
		var previous_id: String = AGE_IDS[step - 1]
		var age_id: String = AGE_IDS[step]
		_clear_history_and_ui()
		_world._seed_age_transition_baseline(_fixture(previous_id))
		_world._game_seconds = 200.0 + float(step)
		_check(_world.apply_age_transition_state(_fixture(age_id)) == 1, "i18n.en_edge_" + age_id)
		var text: String = _world.campaign_toast.text
		en_texts.append(text)
		var parts: Array = expected_en[age_id]
		var ok := text.contains(str(parts[0])) and text.contains(str(parts[1])) \
			and text.contains(str(parts[2])) and text.contains("New age:") \
			and not text.contains("!base.ui.") and not text.contains("{")
		i18n_ok = _check(ok, "i18n.en_" + age_id) and i18n_ok
		i18n_ok = _check(_pseudo(text).length() <= A11Y_LIMIT, "i18n.pseudo_" + age_id) and i18n_ok
		i18n_ok = _check(_pseudo(text).contains("«") and _pseudo(text).contains("»"), "i18n.pseudo_mark_" + age_id) and i18n_ok
		i18n_ok = _check(_world.toast_center.size() == 1, "i18n.history_" + age_id) and i18n_ok

	_world.i18n.set_locale("de")
	var expected_de := {
		"masonry": ["Mauerwerk", "Ziegel- und Steinbauten", "250 Einwohnern"],
		"industrial": ["Industrie", "Stahl, Beton und Fabriken", "20.000 Einwohnern"],
		"modern": ["Moderne", "Stahlbeton-Hochhäuser", "150.000 Einwohnern"],
		"information": ["Information", "Verbundwerkstoffe und Elektronik", "750.000 Einwohnern"],
	}
	for step in range(1, AGE_IDS.size()):
		var previous_id: String = AGE_IDS[step - 1]
		var age_id: String = AGE_IDS[step]
		_clear_history_and_ui()
		_world._seed_age_transition_baseline(_fixture(previous_id))
		_world._game_seconds = 300.0 + float(step)
		_check(_world.apply_age_transition_state(_fixture(age_id)) == 1, "i18n.de_edge_" + age_id)
		var text: String = _world.campaign_toast.text
		var parts: Array = expected_de[age_id]
		var ok := text.contains(str(parts[0])) and text.contains(str(parts[1])) \
			and text.contains(str(parts[2])) and text.contains("Neues Zeitalter:") \
			and not text.contains("!base.ui.") and not text.contains("{") \
			and text != en_texts[step - 1]
		i18n_ok = _check(ok, "i18n.de_" + age_id) and i18n_ok
	_world.i18n.set_locale("en")

	# --- 9. Readonly proof: stores and save bytes unchanged ---------------
	_clear_history_and_ui()
	readonly_ok = _check(_checksums() == checksums_before, "readonly.checksums") and readonly_ok
	var save_after: Dictionary = _world.core.world_save(ProjectSettings.globalize_path(SAVE_AFTER_PATH))
	readonly_ok = _check(bool(save_after.get("ok", false)), "readonly.save_after") and readonly_ok
	var save_after_text := FileAccess.get_file_as_string(ProjectSettings.globalize_path(SAVE_AFTER_PATH))
	readonly_ok = _check(save_after_text == save_before_text, "readonly.save_bytes") and readonly_ok
	readonly_ok = _check(not save_after_text.contains("age_transition"), "readonly.no_new_field") and readonly_ok
	readonly_ok = _check(
		_world._age_transition_last_index == 4,
		"readonly.edge_only"
	) and readonly_ok

	# Leave global settings defaults for any following scene in the process.
	MenuSettings.apply_notification_prefs({})
	MenuSettings.apply_reduced_motion(false)
	_report(edge_ok, baseline_ok, once_ok, jump_ok, pref_ok, history_ok, readonly_ok, i18n_ok)


func _report(
	edge_ok: bool,
	baseline_ok: bool,
	once_ok: bool,
	jump_ok: bool,
	pref_ok: bool,
	history_ok: bool,
	readonly_ok: bool,
	i18n_ok: bool
) -> void:
	var flags := {
		"edge": 1 if edge_ok else 0,
		"baseline": 1 if baseline_ok else 0,
		"once": 1 if once_ok else 0,
		"jump": 1 if jump_ok else 0,
		"pref": 1 if pref_ok else 0,
		"history": 1 if history_ok else 0,
		"readonly": 1 if readonly_ok else 0,
		"i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty():
		print(
			"AGE_TRANSITION status=ok checks=%d edge=%d baseline=%d once=%d jump=%d pref=%d history=%d readonly=%d i18n=%d"
			% [
				_checks, flags["edge"], flags["baseline"], flags["once"], flags["jump"],
				flags["pref"], flags["history"], flags["readonly"], flags["i18n"],
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("AGE_TRANSITION_FAIL %s" % failure)
		print("AGE_TRANSITION status=error checks=%d failed=%s" % [_checks, ",".join(_failures)])
		get_tree().quit(1)
