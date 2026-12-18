extends Node

## Headless contract for user-saved named district policy presets (docs/100
## B-124). Runs the real standalone policy editor against an isolated profile
## (`--profile policy_presets_save_smoke`, shell-managed XDG_DATA_HOME) so the
## developer's default profile and world saves are never touched.
##
## Covers saving the pending form under a validated/sanitized name, listing,
## empty/duplicate/invalid/limit refusals with stable codes, clamping to the
## bridge bounds, applying into pending values (built-in custom state flips,
## Cancel restores, registry checksum untouched), reopen/new panel persistence,
## Cancel-default inline delete confirmation via Esc and pad B, pad reach and
## confirmation, EN/DE copy with <=120-character pseudo-expanded a11y names,
## polite leave-open status announcements, and no bridge/registry mutation
## until the existing Create/Save/Confirm path.
##
## Prints:
##   POLICY_PRESETS_SAVE status=ok checks=<n> save=1 apply=1 delete=1 cancel=1
##     cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1

const EDITOR_SCENE := preload("res://policy_editor.tscn")
const Profile = preload("res://profile.gd")

const SMOKE_PROFILE := "policy_presets_save_smoke"
const A11Y_LIMIT := 120

var _checks := 0
var _failures: Array = []


func _ready() -> void:
	await get_tree().process_frame
	await _run_contract()
	var ok := _failures.is_empty()
	if not ok:
		push_error("Policy presets save smoke failed: " + ", ".join(_failures))
	print("POLICY_PRESETS_SAVE status=%s checks=%d save=%d apply=%d delete=%d cancel=%d cap=%d invalid=%d persist=%d pad=%d pending=%d readonly=%d i18n=%d" % [
		"ok" if ok else "failed",
		_checks,
		_flag(ok, "save"),
		_flag(ok, "apply"),
		_flag(ok, "delete"),
		_flag(ok, "cancel"),
		_flag(ok, "cap"),
		_flag(ok, "invalid"),
		_flag(ok, "persist"),
		_flag(ok, "pad"),
		_flag(ok, "pending"),
		_flag(ok, "readonly"),
		_flag(ok, "i18n"),
	])
	get_tree().quit(0 if ok else 1)


var _flags := {}


func _flag(ok: bool, name: String) -> int:
	if not ok:
		return 0
	return 1 if bool(_flags.get(name, false)) else 0


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run_contract() -> void:
	# --- Isolated profile path, never the real/default profile ------------
	var expected_path := "user://profiles/%s/policy_presets.cfg" % SMOKE_PROFILE
	_check(Profile.active_profile() == SMOKE_PROFILE, "profile.active")
	_check(
		str(Profile.profile_paths("default").get("policy_presets", ""))
		== "user://policy_presets.cfg",
		"profile.default_path"
	)
	_check(
		str(Profile.profile_paths(SMOKE_PROFILE).get("policy_presets", "")) == expected_path,
		"profile.named_path"
	)
	var profile_dir := "user://profiles/%s" % SMOKE_PROFILE
	var stale := ProjectSettings.globalize_path(expected_path)
	if FileAccess.file_exists(stale):
		DirAccess.remove_absolute(stale)
	var legacy_before := FileAccess.file_exists("user://policy_presets.cfg")

	var editor = EDITOR_SCENE.instantiate()
	add_child(editor)
	await get_tree().process_frame
	editor._i18n.set_locale("en")
	editor._refresh_preset_labels()
	_check(editor.saved_presets_path() == expected_path, "path.named")
	_check(editor.saved_preset_count() == 0, "initial.empty")
	_check(editor._saved_preset_list.item_count == 0, "initial.list_empty")
	_check(editor._saved_preset_empty_label.visible, "initial.empty_label")
	_check(
		editor._saved_preset_status_label.accessibility_live == editor.A11Y_LIVE_POLITE,
		"initial.status_polite"
	)
	_check(
		editor._saved_preset_list.accessibility_live == editor.A11Y_LIVE_POLITE,
		"initial.list_polite"
	)
	_check(not FileAccess.file_exists(expected_path), "initial.no_file")

	# --- Build one real policy so the bridge checksum is meaningful ------
	editor._set_form(
		"Smoke Preset District", 16.0, -24.0, 80.0, 1.25, 110.0, true,
		"base:workshop, base:house"
	)
	editor._select_policy(0)
	var created: Dictionary = editor._create_from_form()
	var policy_id := int((created.get("policy", {}) as Dictionary).get("id", 0))
	_check(bool(created.get("ok", false)) and policy_id == 1, "policy.create")
	editor._select_policy(policy_id)
	editor._set_form(
		"Smoke Preset District", 16.0, -24.0, 80.0, 1.25, 110.0, true,
		"base:workshop, base:house"
	)
	editor._on_rate_changed(120.0, "residential")
	editor._on_rate_changed(90.0, "commercial")
	editor._on_rate_changed(130.0, "industrial")
	var baseline_checksum := str(
		editor._core.district_policies_state(editor._seed).get("checksum", "")
	)
	var baseline_policy := str(editor._find_policy(policy_id))

	# --- Invalid names: stable codes, no file, no list, no registry change
	var invalid_results := [
		editor.save_current_form_as_preset(""),
		editor.save_current_form_as_preset("   \t "),
		editor.save_current_form_as_preset("x".repeat(33)),
		editor.save_current_form_as_preset("Bad\u0001Name"),
	]
	_check(str(invalid_results[0].get("error_code", "")) == "empty_name", "invalid.empty")
	_check(str(invalid_results[1].get("error_code", "")) == "empty_name", "invalid.whitespace")
	_check(str(invalid_results[2].get("error_code", "")) == "invalid_name", "invalid.long")
	_check(str(invalid_results[3].get("error_code", "")) == "invalid_name", "invalid.control")
	_check(editor.saved_preset_count() == 0, "invalid.count")
	_check(not FileAccess.file_exists(expected_path), "invalid.no_file")
	_check(editor.saved_preset_status_text().contains("invalid_name"), "invalid.status")
	_check(editor._saved_preset_status_label.get_theme_color("font_color") == editor.ERROR_COLOR, "invalid.color")
	_check(
		str(editor._core.district_policies_state(editor._seed).get("checksum", ""))
		== baseline_checksum,
		"invalid.readonly"
	)

	# --- Save, sanitize, list, duplicate rejection -----------------------
	var saved: Dictionary = editor.save_current_form_as_preset("  Rauch  Street  ")
	_check(bool(saved.get("ok", false)), "save.ok")
	_check(str(saved.get("name", "")) == "Rauch Street", "save.sanitize")
	_check(editor.saved_preset_count() == 1, "save.count")
	_check(FileAccess.file_exists(expected_path), "save.file")
	_check(editor._saved_preset_list.item_count == 1, "save.list")
	_check(editor._saved_preset_list.get_item_text(0).contains("Rauch Street"), "save.row")
	_check(editor.saved_preset_status_text().contains("Rauch Street"), "save.status")
	_check(not editor._saved_preset_empty_label.visible, "save.empty_hidden")
	var bytes_after_first := FileAccess.get_file_as_string(expected_path)
	_check(not bytes_after_first.is_empty(), "save.file_text")

	var duplicate: Dictionary = editor.save_current_form_as_preset("rauch street")
	_check(str(duplicate.get("error_code", "")) == "duplicate_name", "duplicate.code")
	_check(editor.saved_preset_count() == 1, "duplicate.count")
	_check(
		FileAccess.get_file_as_string(expected_path) == bytes_after_first,
		"duplicate.file_unchanged"
	)
	_check(editor.saved_preset_status_text().contains("duplicate_name"), "duplicate.status")

	# --- Second preset, clamp out-of-range form values to bridge bounds ---
	editor._set_form("Harbour Pending", 10.0, 20.0, 48.0, 1.4, 125.0, false, "base:house")
	editor._on_rate_changed(80.0, "residential")
	editor._on_rate_changed(140.0, "commercial")
	editor._on_rate_changed(60.0, "industrial")
	var second: Dictionary = editor.save_current_form_as_preset("Harbour Core")
	_check(bool(second.get("ok", false)), "save.second")
	_check(editor.saved_preset_count() == 2, "save.count_two")
	var names_two: PackedStringArray = editor.saved_preset_names()
	_check(
		names_two.size() == 2
		and names_two[0] == "Rauch Street" and names_two[1] == "Harbour Core",
		"list.order"
	)

	editor._set_form("Clamp Pending", 2000000.0, -3000000.0, 8.0, 9.0, 10.0, false, "base:house")
	editor._on_rate_changed(999.0, "residential")
	editor._on_rate_changed(-5.0, "commercial")
	editor._on_rate_changed(151.0, "industrial")
	var clamped_save: Dictionary = editor.save_current_form_as_preset("Clamped")
	_check(bool(clamped_save.get("ok", false)), "clamp.save")
	_check(editor.saved_preset_count() == 3, "clamp.count")
	var clamped_values: Dictionary = editor.saved_preset_values("Clamped")
	var clamped_rates: Dictionary = clamped_values.get("rates", {})
	_check(absf(float(clamped_values.get("tax", 0.0)) - editor.MAX_TAX) < 0.0001, "clamp.tax")
	_check(absf(float(clamped_values.get("funding", 0.0)) - editor.MIN_FUNDING) < 0.0001, "clamp.funding")
	_check(absf(float(clamped_values.get("radius_m", 0.0)) - editor.MIN_RADIUS_M) < 0.0001, "clamp.radius")
	_check(
		absf(float(clamped_values.get("center_x", 0.0)) - editor.MAX_WORLD_COORD_M) < 0.0001
		and absf(float(clamped_values.get("center_z", 0.0)) + editor.MAX_WORLD_COORD_M) < 0.0001,
		"clamp.center"
	)
	_check(
		int(clamped_rates.get("residential", 0)) == editor.MAX_ZONE_RATE
		and int(clamped_rates.get("commercial", 0)) == editor.MIN_ZONE_RATE
		and int(clamped_rates.get("industrial", 0)) == editor.MAX_ZONE_RATE,
		"clamp.rates"
	)
	_check(not bool(clamped_values.get("construction", true)), "clamp.construction")
	var applied_clamped: Dictionary = editor.apply_saved_preset_by_name("Clamped")
	_check(bool(applied_clamped.get("ok", false)), "clamp.apply")
	_check(
		absf(editor._tax.value - editor.MAX_TAX) < 0.0001
		and absf(editor._funding.value - editor.MIN_FUNDING) < 0.0001
		and absf(editor._radius.value - editor.MIN_RADIUS_M) < 0.0001
		and absf(editor._center_x.value - editor.MAX_WORLD_COORD_M) < 0.0001
		and absf(editor._center_z.value + editor.MAX_WORLD_COORD_M) < 0.0001
		and not editor._construction.button_pressed
		and int(editor._rate_pending.get("residential", 0)) == editor.MAX_ZONE_RATE
		and int(editor._rate_pending.get("commercial", 0)) == editor.MIN_ZONE_RATE
		and int(editor._rate_pending.get("industrial", 0)) == editor.MAX_ZONE_RATE
		and int(editor._rate_rows["residential"]["spin"].value) == editor.MAX_ZONE_RATE
		and int(editor._rate_rows["commercial"]["spin"].value) == editor.MIN_ZONE_RATE
		and int(editor._rate_rows["industrial"]["spin"].value) == editor.MAX_ZONE_RATE,
		"clamp.widgets"
	)

	# --- Bounded count: 16 max, 17th refused without rewriting the file ---
	for index in 13:
		var bulk: Dictionary = editor.save_current_form_as_preset("Bulk %02d" % index)
		if not _check(bool(bulk.get("ok", false)), "cap.save_%02d" % index):
			break
	_check(editor.saved_preset_count() == editor.SAVED_PRESET_LIMIT, "cap.count_16")
	var bytes_at_cap := FileAccess.get_file_as_string(expected_path)
	var overflow: Dictionary = editor.save_current_form_as_preset("Overflow")
	_check(str(overflow.get("error_code", "")) == "preset_limit", "cap.code")
	_check(editor.saved_preset_count() == editor.SAVED_PRESET_LIMIT, "cap.count_still")
	_check(FileAccess.get_file_as_string(expected_path) == bytes_at_cap, "cap.file_unchanged")
	_check(editor.saved_preset_status_text().contains("preset_limit"), "cap.status")

	# --- Apply pending, custom flip, Cancel restore, built-ins intact -----
	editor._set_form("Pending Base", 500.0, -600.0, 200.0, 0.55, 60.0, false, "base:workshop")
	editor._on_rate_changed(90.0, "residential")
	editor._on_rate_changed(100.0, "commercial")
	editor._on_rate_changed(110.0, "industrial")
	var applied: Dictionary = editor.apply_saved_preset_by_name("Rauch Street")
	_check(bool(applied.get("ok", false)), "apply.ok")
	_check(
		absf(editor._tax.value - 1.25) < 0.0001
		and absf(editor._funding.value - 110.0) < 0.0001
		and editor._construction.button_pressed
		and absf(editor._center_x.value - 16.0) < 0.0001
		and absf(editor._center_z.value + 24.0) < 0.0001
		and absf(editor._radius.value - 80.0) < 0.0001
		and editor._allowlist_edit.text == "base:workshop, base:house"
		and int(editor._rate_pending.get("residential", 0)) == 120
		and int(editor._rate_pending.get("commercial", 0)) == 90
		and int(editor._rate_pending.get("industrial", 0)) == 130
		and int(editor._rate_rows["residential"]["spin"].value) == 120
		and int(editor._rate_rows["commercial"]["spin"].value) == 90
		and int(editor._rate_rows["industrial"]["spin"].value) == 130,
		"apply.values"
	)
	_check(editor._saved_preset_active_name == "Rauch Street", "pending.active_name")
	_check(editor._preset_status_label.text.contains("Rauch Street"), "pending.status")
	_check(not editor._preset_status_label.text.contains("base.ui."), "pending.no_key")
	_check(editor.saved_preset_status_text().contains("Rauch Street"), "pending.saved_status")
	_check(
		str(editor._core.district_policies_state(editor._seed).get("checksum", ""))
		== baseline_checksum
		and str(editor._find_policy(policy_id)) == baseline_policy,
		"pending.readonly_registry"
	)
	_check(
		int(editor._rate_original.get("residential", 0)) == 100
		and int(editor._rate_original.get("commercial", 0)) == 100
		and int(editor._rate_original.get("industrial", 0)) == 100,
		"pending.no_confirm"
	)
	editor._on_form_field_changed()
	_check(editor._saved_preset_active_name.is_empty() and editor._preset_key.is_empty(), "pending.custom_flip")
	_check(
		editor._preset_status_label.text
		== editor._i18n.t("base.ui.policy_presets.custom"),
		"pending.custom_text"
	)
	# Apply and Cancel restore the whole pre-apply pending form.
	editor._set_form("Pending Base", 500.0, -600.0, 200.0, 0.55, 60.0, false, "base:workshop")
	editor._on_rate_changed(90.0, "residential")
	editor._on_rate_changed(100.0, "commercial")
	editor._on_rate_changed(110.0, "industrial")
	editor._preset_restore = {}
	editor.apply_saved_preset_by_name("Harbour Core")
	editor._cancel_form()
	_check(
		editor._name_edit.text == "Pending Base"
		and absf(editor._tax.value - 0.55) < 0.0001
		and absf(editor._funding.value - 60.0) < 0.0001
		and not editor._construction.button_pressed
		and int(editor._rate_pending.get("residential", 0)) == 90
		and int(editor._rate_pending.get("commercial", 0)) == 100
		and int(editor._rate_pending.get("industrial", 0)) == 110
		and editor._saved_preset_active_name.is_empty(),
		"pending.cancel_restore"
	)
	_check(
		str(editor._core.district_policies_state(editor._seed).get("checksum", ""))
		== baseline_checksum,
		"pending.cancel_readonly"
	)
	# Built-in templates keep their own pending status while saved presets exist.
	editor._apply_preset("balanced")
	_check(
		editor._preset_key == "balanced"
		and editor._saved_preset_active_name.is_empty()
		and editor._preset_status_label.text.contains(editor._preset_label("balanced"))
		and absf(editor._tax.value - 1.0) < 0.0001
		and absf(editor._funding.value - 100.0) < 0.0001
		and int(editor._rate_pending.get("residential", 0)) == 100,
		"pending.builtin_intact"
	)
	editor._cancel_form()
	_check(editor._preset_key.is_empty() and editor._saved_preset_active_name.is_empty(), "pending.builtin_cancel")

	# --- Persist across a fresh panel (profile file reload) ---------------
	remove_child(editor)
	editor.queue_free()
	await get_tree().process_frame
	var editor2 = EDITOR_SCENE.instantiate()
	add_child(editor2)
	await get_tree().process_frame
	editor2._i18n.set_locale("en")
	editor2._refresh_preset_labels()
	_check(editor2.saved_presets_path() == expected_path, "persist.path")
	_check(editor2.saved_preset_count() == editor2.SAVED_PRESET_LIMIT, "persist.count")
	_check(editor2._saved_preset_list.item_count == editor2.SAVED_PRESET_LIMIT, "persist.list")
	var loaded_names: PackedStringArray = editor2.saved_preset_names()
	_check(
		loaded_names.size() >= 3
		and loaded_names[0] == "Rauch Street"
		and loaded_names[1] == "Harbour Core"
		and loaded_names[2] == "Clamped",
		"persist.order"
	)
	var reloaded_apply: Dictionary = editor2.apply_saved_preset_by_name("Rauch Street")
	_check(
		bool(reloaded_apply.get("ok", false))
		and absf(editor2._tax.value - 1.25) < 0.0001
		and absf(editor2._funding.value - 110.0) < 0.0001
		and absf(editor2._center_x.value - 16.0) < 0.0001
		and absf(editor2._center_z.value + 24.0) < 0.0001
		and int(editor2._rate_pending.get("residential", 0)) == 120
		and int(editor2._rate_pending.get("commercial", 0)) == 90
		and int(editor2._rate_pending.get("industrial", 0)) == 130,
		"persist.apply_values"
	)
	editor2._cancel_form()
	var clamp_reloaded: Dictionary = editor2.apply_saved_preset_by_name("Clamped")
	_check(
		bool(clamp_reloaded.get("ok", false))
		and absf(editor2._tax.value - editor2.MAX_TAX) < 0.0001
		and absf(editor2._funding.value - editor2.MIN_FUNDING) < 0.0001
		and int(editor2._rate_pending.get("residential", 0)) == editor2.MAX_ZONE_RATE,
		"persist.clamp_still"
	)
	editor2._cancel_form()
	# New panel shares the same registry seed/checksum until an explicit action.
	editor2._set_form(
		"Smoke Preset District", 16.0, -24.0, 80.0, 1.25, 110.0, true,
		"base:workshop, base:house"
	)
	var created2: Dictionary = editor2._create_from_form()
	_check(bool(created2.get("ok", false)), "persist.policy_create")
	var checksum2 := str(editor2._core.district_policies_state(editor2._seed).get("checksum", ""))
	_check(checksum2 == baseline_checksum, "persist.registry_checksum")

	# --- Pad reach, safe-default Cancel (Esc + B), and confirm delete -----
	editor2._select_saved_index(0)
	editor2._gamepad_focus = "saved_name"
	editor2.gamepad_action("ui_right")
	_check(editor2.gamepad_snapshot()["focus"] == "saved_save", "pad.ring_save")
	editor2.gamepad_action("ui_right")
	_check(editor2.gamepad_snapshot()["focus"] == "saved_list", "pad.ring_list")
	editor2.gamepad_action("ui_right")
	_check(editor2.gamepad_snapshot()["focus"] == "saved_apply", "pad.ring_apply")
	editor2.gamepad_action("ui_right")
	_check(editor2.gamepad_snapshot()["focus"] == "saved_delete", "pad.ring_delete")
	editor2.gamepad_action("ui_right")
	_check(editor2.gamepad_snapshot()["focus"] == "preset_residential", "pad.ring_builtin")
	editor2._gamepad_focus = "saved_list"
	editor2._select_saved_index(0)
	editor2.gamepad_action("ui_down")
	_check(editor2._selected_saved_index() == 1, "pad.list_down")
	editor2.gamepad_action("ui_up")
	_check(editor2._selected_saved_index() == 0, "pad.list_up")
	# Pad Accept on the list applies the selected saved preset (pending only).
	editor2._select_saved_index(editor2.saved_preset_names().find("Harbour Core"))
	editor2._gamepad_focus = "saved_list"
	editor2._set_form("Pad Base", 0.0, 0.0, 64.0, 1.0, 100.0, true, "")
	editor2._on_rate_changed(100.0, "residential")
	editor2.gamepad_action("ui_accept")
	_check(
		editor2._saved_preset_active_name == "Harbour Core"
		and absf(editor2._tax.value - 1.4) < 0.0001
		and absf(editor2._funding.value - 125.0) < 0.0001
		and not editor2._construction.button_pressed
		and int(editor2._rate_pending.get("residential", 0)) == 80
		and int(editor2._rate_pending.get("commercial", 0)) == 140
		and int(editor2._rate_pending.get("industrial", 0)) == 60,
		"pad.apply"
	)
	editor2._cancel_form()

	editor2._select_saved_index(editor2.saved_preset_names().find("Rauch Street"))
	var bytes_before_delete := FileAccess.get_file_as_string(expected_path)
	var delete_request: Dictionary = editor2.request_delete_saved_preset("Rauch Street")
	_check(bool(delete_request.get("ok", false)), "delete.request")
	_check(editor2.saved_delete_pending_name() == "Rauch Street", "cancel.pending")
	_check(editor2._saved_delete_confirm_row.visible, "cancel.row_visible")
	_check(
		editor2.get_viewport().gui_get_focus_owner() == editor2._saved_delete_cancel_button,
		"cancel.focus_default"
	)
	_check(editor2.saved_preset_count() == editor2.SAVED_PRESET_LIMIT, "cancel.count")
	_check(FileAccess.get_file_as_string(expected_path) == bytes_before_delete, "cancel.file")
	_check(editor2.saved_preset_status_text().contains("Rauch Street"), "cancel.status")
	var key_event := InputEventKey.new()
	key_event.keycode = KEY_ESCAPE
	key_event.pressed = true
	editor2._unhandled_input(key_event)
	_check(editor2.saved_delete_pending_name().is_empty(), "cancel.esc_pending")
	_check(not editor2._saved_delete_confirm_row.visible, "cancel.esc_hidden")
	_check(
		editor2.saved_preset_count() == editor2.SAVED_PRESET_LIMIT
		and FileAccess.get_file_as_string(expected_path) == bytes_before_delete,
		"cancel.esc_unchanged"
	)
	_check(
		editor2.get_viewport().gui_get_focus_owner() == editor2._saved_preset_delete_button,
		"cancel.esc_focus_restore"
	)
	_check(editor2.saved_preset_status_text().contains("cancelled"), "cancel.esc_status")
	# Pad B cancels too and restores the delete focus + list selection.
	editor2.request_delete_saved_preset("Rauch Street")
	var pad_cancel: Dictionary = editor2.gamepad_action("ui_cancel")
	_check(
		editor2.saved_delete_pending_name().is_empty()
		and str(pad_cancel.get("focus", "")) == "saved_delete"
		and not bool(pad_cancel.get("active", true))
		and editor2.saved_preset_count() == editor2.SAVED_PRESET_LIMIT
		and FileAccess.get_file_as_string(expected_path) == bytes_before_delete,
		"cancel.pad_b"
	)
	_check(
		editor2.get_viewport().gui_get_focus_owner() == editor2._saved_preset_delete_button,
		"cancel.pad_focus_restore"
	)
	# Pad A on the Cancel-default confirmation cancels without deleting.
	editor2.request_delete_saved_preset("Rauch Street")
	editor2.gamepad_action("ui_accept")
	_check(
		editor2.saved_delete_pending_name().is_empty()
		and editor2.saved_preset_count() == editor2.SAVED_PRESET_LIMIT
		and FileAccess.get_file_as_string(expected_path) == bytes_before_delete,
		"cancel.pad_safe_default"
	)
	# Right to Confirm delete, then A commits the deletion and persists it.
	editor2.request_delete_saved_preset("Rauch Street")
	editor2.gamepad_action("ui_right")
	_check(
		editor2.gamepad_snapshot()["focus"] == "saved_delete_confirm"
		and editor2.get_viewport().gui_get_focus_owner() == editor2._saved_delete_confirm_button,
		"delete.confirm_focus"
	)
	var deleted: Dictionary = editor2.confirm_delete_saved_preset()
	_check(bool(deleted.get("ok", false)), "delete.confirm_ok")
	_check(editor2.saved_delete_pending_name().is_empty(), "delete.pending_clear")
	_check(not editor2._saved_delete_confirm_row.visible, "delete.row_hidden")
	_check(editor2.saved_preset_count() == editor2.SAVED_PRESET_LIMIT - 1, "delete.count")
	_check(
		not editor2.saved_preset_names().has("Rauch Street")
		and editor2._saved_preset_list.item_count == editor2.SAVED_PRESET_LIMIT - 1,
		"delete.list"
	)
	_check(
		editor2.get_viewport().gui_get_focus_owner() == editor2._saved_preset_list,
		"delete.focus_list"
	)
	_check(editor2.saved_preset_status_text().contains("Rauch Street"), "delete.status")
	_check(
		FileAccess.get_file_as_string(expected_path) != bytes_before_delete,
		"delete.file_changed"
	)
	_check(
		str(editor2._core.district_policies_state(editor2._seed).get("checksum", ""))
		== checksum2,
		"delete.readonly"
	)
	# Reopen one more time to prove the confirmed delete persisted.
	var editor3 = EDITOR_SCENE.instantiate()
	add_child(editor3)
	await get_tree().process_frame
	_check(
		editor3.saved_preset_count() == editor2.SAVED_PRESET_LIMIT - 1
		and not editor3.saved_preset_names().has("Rauch Street")
		and editor3.saved_preset_names().has("Harbour Core"),
		"delete.persist_reload"
	)
	remove_child(editor2)
	editor2.queue_free()
	remove_child(editor3)
	editor3.queue_free()
	await get_tree().process_frame

	# --- EN/DE copy and bounded a11y under pseudo expansion ---------------
	editor = EDITOR_SCENE.instantiate()
	add_child(editor)
	await get_tree().process_frame
	editor._i18n.set_locale("en")
	editor._refresh_preset_labels()
	var en_title: String = editor._saved_preset_title_label.text
	var en_hint: String = editor._saved_preset_hint_label.text
	var en_save: String = editor._saved_preset_save_button.text
	var en_delete: String = editor._saved_preset_delete_button.text
	editor._i18n.set_locale("de")
	editor._refresh_preset_labels()
	_check(editor._saved_preset_title_label.text != en_title, "i18n.de_title")
	_check(editor._saved_preset_hint_label.text != en_hint, "i18n.de_hint")
	_check(editor._saved_preset_save_button.text != en_save, "i18n.de_save")
	_check(editor._saved_preset_delete_button.text != en_delete, "i18n.de_delete")
	_check(
		not editor._saved_preset_title_label.text.contains("base.ui.")
		and not editor._saved_preset_hint_label.text.contains("base.ui.")
		and not editor._saved_preset_save_button.text.contains("!base.ui.")
		and not editor._saved_preset_delete_button.text.contains("!base.ui."),
		"i18n.de_no_keys"
	)
	var de_ok := _check_a11y(editor, "de")
	editor._i18n.set_locale("en")
	editor._refresh_preset_labels()
	var en_ok := _check_a11y(editor, "en")
	_check(de_ok and en_ok, "i18n.a11y_bounds")
	# Pseudo-expanded override table: every saved key fits <=120 chars and every
	# saved a11y snapshot entry stays bounded/leak-free.
	var saved_keys := [
		"base.ui.policy_presets.saved_title",
		"base.ui.policy_presets.saved_hint",
		"base.ui.policy_presets.saved_name_label",
		"base.ui.policy_presets.saved_name_placeholder",
		"base.ui.policy_presets.saved_save",
		"base.ui.policy_presets.saved_apply",
		"base.ui.policy_presets.saved_delete",
		"base.ui.policy_presets.saved_confirm",
		"base.ui.policy_presets.saved_cancel",
		"base.ui.policy_presets.saved_empty",
		"base.ui.policy_presets.saved_active",
		"base.ui.policy_presets.saved_ok",
		"base.ui.policy_presets.saved_applied",
		"base.ui.policy_presets.saved_delete_requested",
		"base.ui.policy_presets.saved_deleted",
		"base.ui.policy_presets.saved_delete_cancelled",
		"base.ui.policy_presets.saved_prompt",
		"base.ui.policy_presets.saved_row",
		"base.ui.policy_presets.saved_list_a11y",
		"base.ui.policy_presets.saved_none_selected",
		"base.ui.policy_presets.saved_a11y_title",
		"base.ui.policy_presets.saved_a11y_name",
		"base.ui.policy_presets.saved_a11y_save",
		"base.ui.policy_presets.saved_a11y_list",
		"base.ui.policy_presets.saved_a11y_apply",
		"base.ui.policy_presets.saved_a11y_delete",
		"base.ui.policy_presets.saved_a11y_confirm",
		"base.ui.policy_presets.saved_a11y_cancel",
		"base.ui.policy_presets.saved_a11y_status",
		"base.ui.policy_presets.saved_a11y_status_desc",
	]
	var pseudo_table := {}
	var template_ok := true
	for key in saved_keys:
		var raw_en := str(editor._i18n.raw(key, "en"))
		if raw_en.is_empty():
			template_ok = false
			_failures.append("i18n.missing_key_%s" % key)
			continue
		var pseudo_text := _pseudo_text(raw_en)
		if pseudo_text.length() > A11Y_LIMIT:
			template_ok = false
			_failures.append("i18n.pseudo_len_%s" % key)
		pseudo_table[key] = pseudo_text
	_check(template_ok, "i18n.template_pseudo")
	editor._i18n.set_override_table(pseudo_table)
	editor._refresh_preset_labels()
	editor.apply_saved_preset_by_name("Harbour Core")
	editor.request_delete_saved_preset("Harbour Core")
	var pseudo_a11y := _check_a11y(editor, "pseudo")
	_check(pseudo_a11y, "i18n.pseudo_a11y")
	_check(not editor._saved_preset_title_label.text.contains("base.ui."), "i18n.pseudo_title")
	_check(
		editor._saved_preset_title_label.text.contains("«")
		and editor._saved_preset_title_label.text.contains("»"),
		"i18n.pseudo_marker"
	)
	editor._i18n.set_override_table({})
	editor._i18n.set_locale("en")
	editor._refresh_preset_labels()
	_check(editor._saved_preset_title_label.text == en_title, "i18n.pseudo_restore")
	# Status announcement is polite, stays open (panel still visible), and the
	# confirmation is shown/hidden instantly with no Tween created.
	_check(
		editor._saved_preset_status_label.accessibility_live == editor.A11Y_LIVE_POLITE
		and editor.visible
		and editor._saved_delete_prompt_label.accessibility_live == editor.A11Y_LIVE_POLITE,
		"a11y.polite_leave_open"
	)
	_check(get_tree().get_processed_tweens().is_empty(), "motion.instant_no_tween")
	remove_child(editor)
	editor.queue_free()
	await get_tree().process_frame

	# Never touch the default legacy preset file from a named profile.
	_check(
		FileAccess.file_exists("user://policy_presets.cfg") == legacy_before,
		"profile.default_untouched"
	)
	_check(DirAccess.dir_exists_absolute(profile_dir), "profile.named_dir")
	var stale_removed := ProjectSettings.globalize_path(expected_path)
	if FileAccess.file_exists(stale_removed):
		DirAccess.remove_absolute(stale_removed)
	if _failures.is_empty():
		for flag in ["save", "apply", "delete", "cancel", "cap", "invalid", "persist", "pad", "pending", "readonly", "i18n"]:
			_flags[flag] = true


func _check_a11y(editor, locale: String) -> bool:
	var snapshot: Dictionary = editor.accessibility_snapshot()
	var entries: Dictionary = snapshot.get("entries", {})
	var ok := true
	var pseudo_mode := locale == "pseudo"
	for key in entries.keys():
		var entry: Dictionary = entries[key]
		var name_text := str(entry.get("name", ""))
		var desc := str(entry.get("description", ""))
		if name_text.is_empty() or desc.is_empty():
			ok = false
			_failures.append("a11y.%s.%s.empty" % [locale, key])
			continue
		if name_text.contains("!base.ui.") or desc.contains("!base.ui.") or desc.contains("base.ui."):
			ok = false
			_failures.append("a11y.%s.%s.leak" % [locale, key])
		if not str(key).begins_with("saved_"):
			continue
		if name_text.length() > A11Y_LIMIT or desc.length() > A11Y_LIMIT:
			ok = false
			_failures.append("a11y.%s.%s.length" % [locale, key])
		if not pseudo_mode and (
			_pseudo_length(name_text) > A11Y_LIMIT or _pseudo_length(desc) > A11Y_LIMIT
		):
			ok = false
			_failures.append("a11y.%s.%s.pseudo" % [locale, key])
	_checks += 1
	return ok


func _pseudo_length(text: String) -> int:
	# Mirrors scripts/check_pseudo_locale.py: accented vowels keep length, then
	# pad to max(len + 2, ceil(len * 1.3)) with markers.
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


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
