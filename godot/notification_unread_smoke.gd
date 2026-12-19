extends Node

## Headless contract for persisted notification acknowledgements and the
## pause-menu unread badge (docs/102). Runs the real world scene with an
## isolated profile (`--profile notification_unread_smoke`, shell-managed
## XDG_DATA_HOME) so the developer's default profile is never touched.
##
## Covered:
##   unread  - toasts increment unread while closed, same-second dedupe does
##             not double-count, and opening Notifications clears unread
##   badge   - the Notifications entry carries a bounded hidden-at-zero badge,
##             unread a11y name/description, and hides in photo mode
##   ack     - stable additive seq + deterministic ack_key round-trip in the
##             history payload; opening acknowledges and persists every row
##   clear   - Clear all clears history and persisted acks; New City and
##             Restart re-arm by removing the profile acknowledgement file
##   pad     - D-pad/Tab focus ring, Esc/B return, and filter controls keep
##             working with the badge present
##   i18n    - EN/DE unread copy differs with no raw keys; new pseudo-expanded
##             a11y strings stay within 120 characters
##   persist - notifications.cfg is a dedicated atomic v1 ConfigFile without
##             touching settings/saves; acknowledged keys survive a fresh
##             profile store and fresh world reload with restored history
##   reload  - a second WorldScene loads the same profile acknowledgements and
##             restored history reports zero unread
##   isolate - named profile a/b paths do not share keys and leave the legacy
##             default notifications.cfg byte-identical
##   corrupt - missing, corrupt, oversized, wrong-version, wrong-typed, and
##             long/invalid-key files fail cleanly to an empty bounded set
##   cap     - accepted keys stay at MAX_KEYS with oldest dropped and writes
##             stay inside MAX_FILE_BYTES
##   readonly - every world store checksum and save signature stays fixed
##
## Prints:
##   NOTIFICATION_UNREAD status=ok checks=<n> unread=1 badge=1 ack=1 clear=1 pad=1 i18n=1
##   NOTIFICATION_ACK status=ok checks=<n> persist=1 reload=1 isolate=1 corrupt=1 cap=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const NotificationAckStore = preload("res://notification_ack_store.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")
const UiMotion = preload("res://ui_motion.gd")

const PROFILE := "notification_unread_smoke"
const PROFILE_A := "notification_ack_a"
const PROFILE_B := "notification_ack_b"
const CAP_PROFILE := "notification_ack_cap"
const MISSING_PROFILE := "notification_ack_missing"
const CORRUPT_PROFILE := "notification_ack_corrupt"
const A11Y_LIMIT := 120
const NEW_I18N_KEYS := [
	"base.ui.notifications.a11y.button_unread",
	"base.ui.notifications.a11y.button_unread_desc",
	"base.ui.notifications.a11y.unread_badge",
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {}
var _world
var _menu
var _center
var _legacy_before := PackedByteArray()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(false)
	_legacy_before = _file_bytes("user://notifications.cfg")
	_cleanup_profiles()
	_check_in(["persist", "isolate"], Profile.active_profile() == PROFILE, "profile.active")
	_check_in(
		["isolate"],
		Profile.profile_paths(PROFILE)["notifications"]
			== "user://profiles/%s/notifications.cfg" % PROFILE,
		"profile.named_path"
	)
	_check_in(
		["isolate"],
		Profile.profile_paths("default")["notifications"] == "user://notifications.cfg",
		"profile.default_path"
	)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_menu = _world.pause_menu
	_center = _world.toast_center
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_menu._apply_labels()
	_check(_menu != null and _center != null, "setup.world")
	_check(_center.ack_store() != null, "setup.ack_store")
	_check(str(_center.ack_store().path()) == Profile.notifications_path(), "setup.ack_path")
	_world.reset_notification_history(true)
	_menu.set_photo_mode_active(false)
	_menu._apply_labels()
	var state_before := _state_snapshot()
	var save_before := _save_snapshot()

	# --- unread increments while closed and badge/a11y copy update ---------
	_check(_menu.notification_unread_count() == 0, "unread.initial_zero")
	_check(not _menu.notification_badge_visible(), "badge.initial_hidden")
	_check(_menu.notification_button_text() == "Notifications", "badge.label_base")
	_check(
		_menu.notification_button_a11y_name() == "Notifications"
			and _menu.notification_button_a11y_description()
				== "Opens the notification history",
		"badge.initial_a11y"
	)
	_world._game_seconds = 100.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info", "construction")
	_check_in(["unread"], _menu.notification_unread_count() == 1, "unread.closed_one")
	_check_in(["badge"], _menu.notification_badge_visible(), "badge.closed_visible")
	_check_in(["badge"], _menu.notification_badge_text() == "1", "badge.closed_text")
	_check_in(
		["badge"],
		_menu.notification_button_text() == "Notifications",
		"badge.label_unchanged"
	)
	_check_in(
		["badge"],
		_menu.notification_button_a11y_name() == "Notifications, 1 unread",
		"badge.closed_a11y_name"
	)
	_check_in(
		["badge"],
		_menu.notification_button_a11y_description()
			== "Opens the notification history. 1 unread notifications.",
		"badge.closed_a11y_desc"
	)
	_world._game_seconds = 101.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_check_in(["unread"], _menu.notification_unread_count() == 2, "unread.closed_two")
	_check_in(["badge"], _menu.notification_badge_text() == "2", "badge.closed_two")
	_check_in(
		["badge"],
		_menu.notification_button_a11y_name() == "Notifications, 2 unread"
			and _menu.notification_button_a11y_description().contains("2 unread"),
		"badge.closed_two_a11y"
	)
	# Same-second dedupe increments the row count but not unread/badge.
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	var entries: Array = _center.entries()
	_check_in(
		["unread"],
		entries.size() == 2 and int(entries[0].get("count", 0)) == 2
			and _menu.notification_unread_count() == 2,
		"unread.dedupe_no_increment"
	)

	# --- stable identity: additive seq + deterministic ack_key -------------
	var key_newest := str(entries[0].get("ack_key", ""))
	var key_older := str(entries[1].get("ack_key", ""))
	_check(
		int(entries[0].get("seq", 0)) == 2 and int(entries[1].get("seq", 0)) == 1,
		"ack.seq_order"
	)
	_check(
		not key_newest.is_empty() and not key_older.is_empty()
			and key_newest != key_older,
		"ack.keys_distinct"
	)
	_check(
		NotificationAckStore.sanitize_key(key_newest) == key_newest
			and key_newest.length() <= NotificationAckStore.MAX_KEY_LENGTH,
		"ack.key_bounded"
	)
	_check(
		key_newest.contains(":economy:warning:")
			and key_newest.contains(":t1010:"),
		"ack.key_structural"
	)
	var payload_before: Dictionary = _center.to_payload()
	var clone = ToastCenter.new()
	_check(clone.restore(payload_before), "ack.payload_restore")
	var clone_entries: Array = clone.entries()
	_check(
		str(clone_entries[0].get("ack_key", "")) == key_newest
			and str(clone_entries[1].get("ack_key", "")) == key_older,
		"ack.payload_key_roundtrip"
	)
	var legacy_restore = ToastCenter.new()
	var legacy_payload: Dictionary = payload_before.duplicate(true)
	for row in legacy_payload.get("entries", []):
		(row as Dictionary).erase("seq")
		(row as Dictionary).erase("ack_key")
	_check(legacy_restore.restore(legacy_payload), "ack.legacy_restore")
	_check(
		str(legacy_restore.entries()[0].get("ack_key", "")).is_empty() == false
			and int(legacy_restore.entries()[0].get("seq", 0)) == 1,
		"ack.legacy_derived"
	)

	# --- photo mode hides the badge, exit restores it ----------------------
	_check(_world._enter_photo_mode(), "badge.photo_enter")
	_check_in(["badge"], _menu.notification_photo_mode_active(), "badge.photo_flag")
	_check_in(["badge"], not _menu.notification_badge_visible(), "badge.photo_hidden")
	_check_in(["badge"], _menu.notification_badge_text().is_empty(), "badge.photo_empty")
	_check_in(
		["badge"],
		_menu.notification_button_a11y_name() == "Notifications",
		"badge.photo_a11y_base"
	)
	_check(_world._exit_photo_mode(), "badge.photo_exit")
	_check_in(["badge"], _menu.notification_badge_visible(), "badge.photo_restored")
	_check_in(["badge"], _menu.notification_badge_text() == "2", "badge.photo_restored_text")

	# --- open acknowledges current entries and clears unread ----------------
	_check(_menu.open(), "open.pause")
	_check(_menu.open_notifications(), "open.panel")
	_check_in(["ack"], _menu.notification_unread_count() == 0, "ack.open_zero")
	_check_in(["badge"], not _menu.notification_badge_visible(), "badge.open_hidden")
	_check_in(["ack"], _center.unread_count() == 0, "ack.open_model_zero")
	var ack_store = _center.ack_store()
	_check_in(["ack"], ack_store.size() == 2, "ack.open_store_size")
	_check_in(["ack"], ack_store.has_key(key_newest) and ack_store.has_key(key_older), "ack.open_store_keys")
	var ack_path := Profile.notifications_path()
	_check_in(["persist"], FileAccess.file_exists(ack_path), "persist.file_created")
	_check_in(["persist"], not FileAccess.file_exists(ack_path + ".tmp"), "persist.temp_clean")
	var config := ConfigFile.new()
	_check_in(["persist"], config.load(ack_path) == OK, "persist.config_load")
	_check_in(
		["persist"],
		int(config.get_value("ack", "version", 0)) == NotificationAckStore.VERSION
			and config.get_value("ack", "keys", []) is Array,
		"persist.schema"
	)
	_check_in(
		["persist"],
		(FileAccess.get_file_as_bytes(ack_path) as PackedByteArray).size()
			<= NotificationAckStore.MAX_FILE_BYTES,
		"persist.bounded_size"
	)
	_check_in(
		["ack"],
		_center.mark_all_read() == 0 and ack_store.size() == 2,
		"ack.mark_all_idempotent"
	)
	# Filters and the row/focus ring remain intact with the badge present.
	_check(_menu.notification_row_count() == 2, "pad.rows")
	_check(_menu.notification_category_filter() == "all", "pad.filter_default")
	_check(_menu.handle_key(KEY_ESCAPE), "pad.esc_close")
	_check(
		not _menu.notifications_open() and _menu.focused_id() == "notifications",
		"pad.esc_focus"
	)
	_check(_menu.open_notifications(), "pad.reopen")
	_check(_menu.handle_key(KEY_DOWN), "pad.down")
	_check(_menu.notification_focus_id() == "notification_1", "pad.down_focus")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.dpad")
	_check(_menu.notification_focus_id() == "notifications_category", "pad.category_focus")
	_check(_menu.handle_key(KEY_RIGHT), "filter.category_cycle")
	_check(_menu.notification_category_filter() == "construction", "filter.category_value")
	_check(_menu.notification_shown_count() == 1, "filter.category_rows")
	_check(_menu.handle_key(KEY_DOWN), "filter.severity_focus_move")
	_check(_menu.notification_focus_id() == "notifications_severity", "filter.severity_focus")
	_check(_menu.handle_key(KEY_RIGHT), "filter.severity_cycle")
	_check(_menu.notification_severity_filter() == "info", "filter.severity_value")
	_check(_menu.notification_shown_count() == 1, "filter.combined_rows")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "pad.b_close")
	_check(
		not _menu.notifications_open() and _menu.focused_id() == "notifications",
		"pad.b_focus"
	)
	_check(_menu.resume(), "open.resume")
	# Reset the session filters for later steps.
	_menu._notification_category_filter = "all"
	_menu._notification_severity_filter = "all"

	# --- new toast after acknowledging re-arms unread in-session -----------
	_world._game_seconds = 102.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info", "construction")
	_check_in(
		["unread"],
		_menu.notification_unread_count() == 1 and _menu.notification_badge_text() == "1",
		"unread.after_ack"
	)
	_check(_menu.open() and _menu.open_notifications(), "open.reack")
	_check_in(["unread"], _menu.notification_unread_count() == 0, "unread.reack_zero")
	_check(_center.ack_store().size() == 3, "ack.third_key")

	# --- Clear all clears history + persisted acks and re-arms -------------
	for _step in 20:
		if _menu.notification_focus_id() == "notifications_clear":
			break
		_menu.handle_key(KEY_DOWN)
	_check(_menu.notification_focus_id() == "notifications_clear", "clear.focus")
	_check(_menu.handle_key(KEY_ENTER), "clear.enter")
	_check_in(["clear"], _center.size() == 0, "clear.history")
	_check_in(["clear"], _center.ack_store().size() == 0, "clear.acks")
	_check_in(["clear"], not FileAccess.file_exists(ack_path), "clear.file_removed")
	_check_in(["clear"], _menu.notification_unread_count() == 0, "clear.unread")
	_check_in(["clear"], not _menu.notification_badge_visible(), "clear.badge_hidden")
	_check_in(
		["clear"],
		_menu.notification_status_text() == "Notifications cleared.",
		"clear.status"
	)
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "clear.close_panel")
	_check(_menu.handle_key(KEY_ESCAPE), "clear.close_overlay")
	_check(not _menu.is_open() and not get_tree().paused, "clear.resumed")
	_world._game_seconds = 103.0
	_world._show_campaign_toast("Fresh notice", 3.0, "info", "system")
	_check_in(
		["clear"],
		_menu.notification_unread_count() == 1 and _menu.notification_badge_text() == "1",
		"clear.rearmed"
	)
	_check_in(["clear"], int(_center.entries()[0].get("seq", 0)) == 1, "clear.seq_reset")

	# --- EN/DE and bounded pseudo copy for the unread badge/a11y -----------
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	var en_name: String = _menu.notification_button_a11y_name()
	var en_desc: String = _menu.notification_button_a11y_description()
	var en_badge_a11y: String = _menu._notifications_badge.accessibility_name
	_check_in(["i18n"], en_name == "Notifications, 1 unread", "i18n.en_name")
	_check_in(["i18n"], en_desc.contains("1 unread"), "i18n.en_desc")
	_check_in(["i18n"], en_badge_a11y == "Unread notifications: 1", "i18n.en_badge")
	_world.i18n.set_locale("de")
	_menu._apply_labels()
	var de_name: String = _menu.notification_button_a11y_name()
	var de_desc: String = _menu.notification_button_a11y_description()
	var de_badge_a11y: String = _menu._notifications_badge.accessibility_name
	_check_in(
		["i18n"],
		de_name == "Benachrichtigungen, 1 ungelesen" and de_name != en_name,
		"i18n.de_name"
	)
	_check_in(["i18n"], de_desc.contains("ungelesene") and de_desc != en_desc, "i18n.de_desc")
	_check_in(
		["i18n"],
		de_badge_a11y == "Ungelesene Benachrichtigungen: 1"
			and de_badge_a11y != en_badge_a11y,
		"i18n.de_badge"
	)
	_check_in(
		["i18n"],
		not de_name.contains("!base.") and not de_desc.contains("!base.")
			and not de_badge_a11y.contains("!base."),
		"i18n.de_no_raw"
	)
	var en_i18n = WorldI18n.new("en")
	var pseudo_table: Dictionary = {}
	var pseudo_ok := true
	for raw_key in NEW_I18N_KEYS:
		var key := str(raw_key)
		var raw := str(en_i18n.raw(key, "en"))
		var pseudo := _pseudo_text(raw)
		if raw.is_empty() or pseudo.length() > A11Y_LIMIT:
			pseudo_ok = false
		pseudo_table[key] = pseudo
	_check_in(["i18n"], pseudo_ok, "i18n.pseudo_templates")
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	_menu._apply_labels()
	var p_name: String = _menu.notification_button_a11y_name()
	var p_desc: String = _menu.notification_button_a11y_description()
	var p_badge: String = _menu._notifications_badge.accessibility_name
	_check_in(
		["i18n"],
		not p_name.is_empty() and p_name.length() <= A11Y_LIMIT
			and p_name.contains("«") and not p_name.contains("!base."),
		"i18n.pseudo_name"
	)
	_check_in(
		["i18n"],
		not p_desc.is_empty() and p_desc.length() <= A11Y_LIMIT
			and p_desc.contains("«") and not p_desc.contains("!base."),
		"i18n.pseudo_desc"
	)
	_check_in(
		["i18n"],
		not p_badge.is_empty() and p_badge.length() <= A11Y_LIMIT
			and p_badge.contains("«") and not p_badge.contains("!base."),
		"i18n.pseudo_badge"
	)
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_menu._apply_labels()

	# --- persistence across store + fresh world reload ---------------------
	_world.reset_notification_history(true)
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	_world._game_seconds = 200.0
	_world._show_campaign_toast("Scoped notice", 3.0, "warning", "economy")
	var scoped_key := str(_center.entries()[0].get("ack_key", ""))
	var scoped_payload: Dictionary = _center.to_payload()
	_check(_menu.open() and _menu.open_notifications(), "persist.open_mark")
	_check_in(["persist"], FileAccess.file_exists(ack_path), "persist.written")
	_check(_menu.close_notifications(), "persist.close_panel")
	_check(_menu.resume(), "persist.resume")
	var store_reload = NotificationAckStore.new()
	store_reload.configure(ack_path)
	_check_in(["persist"], store_reload.is_loaded(), "persist.store_loaded")
	_check_in(["persist"], store_reload.has_key(scoped_key), "persist.store_key")
	_check_in(["reload"], store_reload.size() == 1, "persist.store_size")
	var fresh_world = WorldScene.instantiate()
	add_child(fresh_world)
	await get_tree().process_frame
	_check_in(["reload"], fresh_world.toast_center.ack_store() != null, "reload.store")
	_check_in(
		["reload"],
		fresh_world.toast_center.ack_store().has_key(scoped_key),
		"reload.key_loaded"
	)
	_check_in(["reload"], fresh_world.toast_center.restore(scoped_payload), "reload.restore")
	_check_in(
		["reload"],
		fresh_world.toast_center.unread_count() == 0
			and fresh_world.toast_center.is_acknowledged(
				fresh_world.toast_center.entries()[0]
			),
		"reload.acknowledged"
	)
	fresh_world.pause_menu.refresh_notification_unread()
	_check_in(
		["reload"],
		fresh_world.pause_menu.notification_unread_count() == 0
			and not fresh_world.pause_menu.notification_badge_visible(),
		"reload.badge_zero"
	)
	# Unacknowledged new row on reloaded history becomes unread.
	fresh_world._game_seconds = 201.0
	fresh_world.toast_center.record("Unread notice", "info", 201.0, {}, "system")
	fresh_world.pause_menu.refresh_notification_unread()
	_check_in(
		["reload"],
		fresh_world.toast_center.unread_count() == 1
			and fresh_world.pause_menu.notification_badge_text() == "1",
		"reload.new_unread"
	)
	fresh_world.queue_free()
	await get_tree().process_frame

	# --- per-profile isolation --------------------------------------------
	var path_a := str(Profile.profile_paths(PROFILE_A)["notifications"])
	var path_b := str(Profile.profile_paths(PROFILE_B)["notifications"])
	_check_in(
		["isolate"],
		path_a == "user://profiles/%s/notifications.cfg" % PROFILE_A
			and path_b == "user://profiles/%s/notifications.cfg" % PROFILE_B
			and path_a != path_b,
		"isolate.paths"
	)
	var store_a = NotificationAckStore.new()
	store_a.configure(path_a)
	store_a.add_keys(["alpha_key"])
	_check_in(["isolate"], store_a.save() == OK, "isolate.a_save")
	var store_b = NotificationAckStore.new()
	store_b.configure(path_b)
	_check_in(
		["isolate"],
		not store_b.is_loaded() and store_b.size() == 0
			and not FileAccess.file_exists(path_b),
		"isolate.b_missing"
	)
	store_b.add_keys(["beta_key"])
	_check_in(["isolate"], store_b.save() == OK, "isolate.b_save")
	var store_a_reload = NotificationAckStore.new()
	store_a_reload.configure(path_a)
	var store_b_reload = NotificationAckStore.new()
	store_b_reload.configure(path_b)
	_check_in(
		["isolate"],
		store_a_reload.has_key("alpha_key") and not store_a_reload.has_key("beta_key")
			and store_b_reload.has_key("beta_key") and not store_b_reload.has_key("alpha_key"),
		"isolate.keys_separate"
	)
	_check_in(
		["isolate"],
		_file_bytes("user://notifications.cfg") == _legacy_before,
		"isolate.legacy_untouched"
	)

	# --- corrupt / missing / oversized / unknown fallback ------------------
	var missing_path := str(Profile.profile_paths(MISSING_PROFILE)["notifications"])
	var missing_store = NotificationAckStore.new()
	missing_store.configure(missing_path)
	_check_in(
		["corrupt"],
		not missing_store.is_loaded() and missing_store.size() == 0
			and missing_store.load_status() == "missing"
			and not DirAccess.dir_exists_absolute(missing_path.get_base_dir()),
		"corrupt.missing"
	)
	_check_in(
		["corrupt"],
		missing_store.add_keys(["fresh_key"])
			and not missing_store.add_keys(["fresh_key"]),
		"corrupt.missing_add"
	)
	var corrupt_path := str(Profile.profile_paths(CORRUPT_PROFILE)["notifications"])
	var corrupt_store = NotificationAckStore.new()
	_write_bytes(corrupt_path, PackedByteArray([0, 1, 2, 255, 13, 10, 91, 91, 33]))
	corrupt_store.configure(corrupt_path)
	_check_in(
		["corrupt"],
		not corrupt_store.is_loaded() and corrupt_store.size() == 0
			and corrupt_store.load_status() == "corrupt",
		"corrupt.bytes"
	)
	_write_text(corrupt_path, "[ack]\nversion=1\nkeys=[\"ok_key\"]\n")
	corrupt_store.configure(corrupt_path)
	var check_recovered: bool = (
		corrupt_store.is_loaded() and corrupt_store.has_key("ok_key")
	)
	_check_in(["corrupt"], check_recovered, "corrupt.valid_reload")
	# Unknown/wrong version.
	_write_text(corrupt_path, "[ack]\nversion=99\nkeys=[\"future_key\"]\n")
	corrupt_store.configure(corrupt_path)
	_check_in(
		["corrupt"],
		not corrupt_store.is_loaded() and corrupt_store.size() == 0
			and corrupt_store.load_status() == "version",
		"corrupt.version"
	)
	# Wrong keys type.
	_write_text(corrupt_path, "[ack]\nversion=1\nkeys=\"not_an_array\"\n")
	corrupt_store.configure(corrupt_path)
	_check_in(
		["corrupt"],
		not corrupt_store.is_loaded() and corrupt_store.size() == 0
			and corrupt_store.load_status() == "keys",
		"corrupt.keys_type"
	)
	# Oversized file fails before parsing.
	_write_text(
		corrupt_path,
		"x".repeat(NotificationAckStore.MAX_FILE_BYTES + 1)
	)
	corrupt_store.configure(corrupt_path)
	_check_in(
		["corrupt"],
		not corrupt_store.is_loaded() and corrupt_store.size() == 0
			and corrupt_store.load_status() == "oversized",
		"corrupt.oversized"
	)
	# Invalid/long keys in a valid file are ignored, valid duplicates collapse.
	var mixed_keys := ["valid_key", "bad key", "x".repeat(NotificationAckStore.MAX_KEY_LENGTH + 1), 7, "valid_key"]
	_write_text(
		corrupt_path,
		"[ack]\nversion=1\nkeys=[%s]\n" % ",".join(
			PackedStringArray(mixed_keys.filter(func(v): return typeof(v) == TYPE_STRING)
				.map(func(v): return "\"%s\"" % str(v)))
		)
	)
	corrupt_store.configure(corrupt_path)
	_check_in(
		["corrupt"],
		corrupt_store.is_loaded() and corrupt_store.size() == 1
			and corrupt_store.has_key("valid_key"),
		"corrupt.invalid_keys_filtered"
	)
	# Recovery after a corrupt read writes a fresh valid atomic file.
	corrupt_store.clear(false)
	corrupt_store.add_keys(["recovered_key"])
	_check_in(["corrupt"], corrupt_store.save() == OK, "corrupt.rewrite")
	var recovered_store = NotificationAckStore.new()
	recovered_store.configure(corrupt_path)
	_check_in(
		["corrupt"],
		recovered_store.is_loaded() and recovered_store.has_key("recovered_key"),
		"corrupt.recovered"
	)

	# --- bounded accepted keys / cap ---------------------------------------
	var cap_path := str(Profile.profile_paths(CAP_PROFILE)["notifications"])
	var cap_store = NotificationAckStore.new()
	cap_store.configure(cap_path)
	var overflow_keys: Array = []
	for index in NotificationAckStore.MAX_KEYS + 12:
		overflow_keys.append("key_%04d" % index)
	cap_store.add_keys(["bad key", "x".repeat(NotificationAckStore.MAX_KEY_LENGTH + 1)])
	_check_in(["cap"], cap_store.add_keys(overflow_keys), "cap.add")
	_check_in(["cap"], cap_store.size() == NotificationAckStore.MAX_KEYS, "cap.size")
	_check_in(
		["cap"],
		not cap_store.has_key("key_0000")
			and not cap_store.has_key("key_0011")
			and cap_store.has_key("key_0012")
			and cap_store.has_key("key_%04d" % (NotificationAckStore.MAX_KEYS + 11)),
		"cap.oldest_dropped"
	)
	_check_in(["cap"], cap_store.save() == OK, "cap.save")
	_check_in(
		["cap"],
		_file_bytes(cap_path).size() <= NotificationAckStore.MAX_FILE_BYTES,
		"cap.file_bounded"
	)
	var cap_reload = NotificationAckStore.new()
	cap_reload.configure(cap_path)
	_check_in(
		["cap"],
		cap_reload.size() == NotificationAckStore.MAX_KEYS
			and cap_reload.has_key("key_0012"),
		"cap.reload"
	)
	# An overlong key list written by hand is truncated to the newest MAX_KEYS.
	var oversized_key_list: Array = []
	for index in range(NotificationAckStore.MAX_KEYS + 5):
		oversized_key_list.append("hand_%04d" % index)
	_write_text(
		cap_path,
		"[ack]\nversion=1\nkeys=[%s]\n" % ",".join(
			PackedStringArray(oversized_key_list.map(func(v): return "\"%s\"" % str(v)))
		)
	)
	var cap_truncate = NotificationAckStore.new()
	cap_truncate.configure(cap_path)
	_check_in(
		["cap"],
		cap_truncate.is_loaded()
			and cap_truncate.size() == NotificationAckStore.MAX_KEYS
			and not cap_truncate.has_key("hand_0000")
			and cap_truncate.has_key("hand_%04d" % (NotificationAckStore.MAX_KEYS + 4)),
		"cap.load_truncates"
	)

	# --- New City/restart re-arm removes the acknowledgement file ----------
	_world.set_notification_ack_path(ack_path)
	_world.reset_notification_history(true)
	_check_in(
		["clear"],
		not FileAccess.file_exists(ack_path)
			and _center.ack_store().size() == 0
			and _menu.notification_unread_count() == 0,
		"clear.new_city_rearm"
	)
	_world._game_seconds = 300.0
	_world._show_campaign_toast("Founding notice", 3.0, "info", "system")
	_check_in(
		["clear"],
		_menu.notification_unread_count() == 1,
		"clear.new_city_unread"
	)
	_check(_menu.open() and _menu.open_notifications(), "clear.new_city_mark")
	_check(FileAccess.file_exists(ack_path), "clear.new_city_file")
	_check(_menu.close_notifications() and _menu.resume(), "clear.new_city_close")
	_check_in(
		["clear"],
		Profile.clear_notifications()
			and not FileAccess.file_exists(ack_path)
			and Profile.clear_notifications() == false,
		"profile.clear_notifications"
	)
	# New City/Restart world hook clears the live store as well.
	_check_in(
		["clear"],
		_center.ack_store().size() == 1 and not FileAccess.file_exists(ack_path),
		"clear.file_only_before_hook"
	)
	_world.reset_notification_history(true)
	_check_in(
		["clear"],
		_center.ack_store().size() == 0
			and not FileAccess.file_exists(ack_path)
			and _menu.notification_unread_count() == 0,
		"clear.world_hook"
	)

	# --- readonly: world stores/save unchanged -----------------------------
	_check_in(["readonly"], _state_matches(state_before), "readonly.state")
	_check_in(["readonly"], _save_snapshot() == save_before, "readonly.save")
	_check_in(
		["readonly"],
		not FileAccess.file_exists(ack_path + ".tmp"),
		"readonly.no_temp"
	)

	_cleanup_profiles()
	if _failures.is_empty():
		print(
			"NOTIFICATION_UNREAD status=ok checks=%d unread=1 badge=1 ack=1 clear=1 pad=1 i18n=1"
			% _checks
		)
		print(
			"NOTIFICATION_ACK status=ok checks=%d persist=1 reload=1 isolate=1 corrupt=1 cap=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Notification unread smoke failed: " + ", ".join(_failures))
	print("NOTIFICATION_UNREAD status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("NOTIFICATION_ACK status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _check_in(groups: Array, condition: bool, label: String) -> bool:
	var ok := _check(condition, label)
	if not ok:
		for group in groups:
			_groups[str(group)] = false
	return ok


func _state_snapshot() -> Dictionary:
	return {
		"world": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"signature": str(_world.core.world_state_signature()),
	}


func _state_matches(before: Dictionary) -> bool:
	var after := _state_snapshot()
	for key in before.keys():
		if str(before[key]) != str(after.get(key, "")):
			return false
	return true


func _save_snapshot() -> Dictionary:
	var path := str(_world.save_path)
	return {
		"path": path,
		"exists": FileAccess.file_exists(path),
		"bytes": _file_bytes(path),
	}


func _file_bytes(path: String) -> PackedByteArray:
	if path.is_empty() or not FileAccess.file_exists(path):
		return PackedByteArray()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var data := file.get_buffer(file.get_length())
	file.close()
	return data


func _ensure_parent(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	var base_dir := absolute.get_base_dir()
	if not base_dir.is_empty() and not DirAccess.dir_exists_absolute(base_dir):
		DirAccess.make_dir_recursive_absolute(base_dir)


func _write_text(path: String, text: String) -> void:
	_ensure_parent(path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _write_bytes(path: String, data: PackedByteArray) -> void:
	_ensure_parent(path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_buffer(data)
	file.close()


func _cleanup_profiles() -> void:
	for id in [PROFILE, PROFILE_A, PROFILE_B, CAP_PROFILE, MISSING_PROFILE, CORRUPT_PROFILE]:
		var paths := Profile.profile_paths(id)
		_remove_tree(str(paths["notifications"]).get_base_dir())
		if id == PROFILE:
			_remove_file(str(paths["notifications"]))


func _cleanup() -> void:
	_cleanup_profiles()


func _remove_file(path: String) -> void:
	if path.is_empty():
		return
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


func _remove_tree(path: String) -> void:
	if path.is_empty() or path == "user://" or path == "user://profiles":
		return
	var absolute := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := absolute.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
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
