extends Node

## Headless contract for versioned Settings export/import (docs/102).
##
## Drives the helper module directly and the real `main_menu.tscn` Settings
## overlay over an isolated XDG user directory and `--profile
## settings_export_import_smoke`. Covers deterministic canonical exports,
## round-trip of all MenuSettings keys, atomic overwrite/bounds/IO failures,
## Cancel-first confirmation, every validation refusal leaving live controls,
## live statics, and disk byte-identical, rollback on save failure, profile
## isolation, focus/pad/search integration, EN/DE/pseudo copy, and no real
## settings writes.

const MenuSettings = preload("res://menu_settings.gd")
const SettingsProfiles = preload("res://settings_profiles.gd")
const Profile = preload("res://profile.gd")
const WorldI18n = preload("res://world_i18n.gd")
const ColorMode = preload("res://color_mode.gd")
const InputBindings = preload("res://input_bindings.gd")

const PROFILE := "settings_export_import_smoke"
const OTHER_PROFILE := "settings_export_import_other"
const INJECTED_PATH := "user://settings_export_import_smoke/export.json"
const BLOCKED_PARENT := "user://settings_export_import_smoke/blocked_parent"
const PSEUDO_KEYS := [
	"base.ui.menu.settings.transfer.export",
	"base.ui.menu.settings.transfer.import",
	"base.ui.menu.settings.transfer.exported",
	"base.ui.menu.settings.transfer.export_failed",
	"base.ui.menu.settings.transfer.imported",
	"base.ui.menu.settings.transfer.import_failed",
	"base.ui.menu.settings.transfer.save_failed",
	"base.ui.menu.settings.transfer.confirm.title",
	"base.ui.menu.settings.transfer.confirm.body",
	"base.ui.menu.settings.transfer.confirm.confirm",
	"base.ui.menu.settings.transfer.confirm.cancel",
	"base.ui.menu.settings.transfer.a11y.export",
	"base.ui.menu.settings.transfer.a11y.import",
	"base.ui.menu.settings.transfer.a11y.title",
	"base.ui.menu.settings.transfer.a11y.confirm",
	"base.ui.menu.settings.transfer.a11y.cancel",
	"base.ui.menu.settings.transfer.error.io",
	"base.ui.menu.settings.transfer.error.size",
	"base.ui.menu.settings.transfer.error.encoding",
	"base.ui.menu.settings.transfer.error.schema",
	"base.ui.menu.settings.transfer.error.format",
	"base.ui.menu.settings.transfer.error.version",
	"base.ui.menu.settings.transfer.error.checksum",
	"base.ui.menu.settings.transfer.error.missing",
	"base.ui.menu.settings.transfer.error.unknown",
	"base.ui.menu.settings.transfer.error.type",
	"base.ui.menu.settings.transfer.error.range",
]

var _checks := 0
var _failures := PackedStringArray()


func _ready() -> void:
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	var all_state := _all_nondefault_state()
	var default_state: Dictionary = MenuSettings.defaults()
	_check(MenuSettings.active_profile() == PROFILE, "profile")
	var active_path := MenuSettings.active_settings_path()
	var active_dir := active_path.get_base_dir()
	var other_path := str(
		MenuSettings.profile_paths(OTHER_PROFILE)["settings"]
	)
	var default_path := str(MenuSettings.profile_paths("default")["settings"])
	var legacy_before := _snapshot(default_path)
	_remove_tree(ProjectSettings.globalize_path(active_dir))
	_remove_tree(ProjectSettings.globalize_path(
		str(MenuSettings.profile_paths(OTHER_PROFILE)["settings"]).get_base_dir()
	))
	var export_default := SettingsProfiles.export_path_for(PROFILE)
	if FileAccess.file_exists(export_default):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(export_default))
	_remove_tree(ProjectSettings.globalize_path(INJECTED_PATH.get_base_dir()))
	# Sibling profile sentinel: every later operation must leave it byte-identical.
	var sentinel_ok := MenuSettings.save_to(
		other_path, 17, true, "fullscreen"
	) == OK
	_check(sentinel_ok, "other_profile_sentinel")
	var other_bytes := _bytes(other_path)
	_check(active_path.contains("/profiles/" + PROFILE + "/"), "profile_path")

	# --- document schema, canonical determinism, checksum ---------------
	var doc_a := SettingsProfiles.build(default_state)
	var doc_b := SettingsProfiles.build(default_state)
	var text_a := SettingsProfiles.to_text(doc_a)
	var text_b := SettingsProfiles.to_text(doc_b)
	_check(
		text_a == text_b and text_a.ends_with("\n"),
		"document_deterministic"
	)
	_check(
		str(doc_a.get("format", "")) == "townsmith.settings"
		and int(doc_a.get("version", 0)) == 1
		and str(doc_a.get("checksum", "")).length() == 64,
		"document_schema"
	)
	_check(
		(doc_a["settings"] as Dictionary).size() == 8
		and SettingsProfiles.count_settings(doc_a["settings"]) == 30,
		"document_sections_keys"
	)
	_check(
		SettingsProfiles.checksum_for(doc_a) == str(doc_a["checksum"]),
		"checksum_formula"
	)
	# Canonical sorted compact body: audio < display < ... < notifications.
	var canonical := JSON.stringify(
		{"format": "townsmith.settings", "version": 1, "settings": doc_a["settings"]},
		"", true, true
	)
	_check(
		text_a.find('"accessibility"') < text_a.find('"audio"')
		and text_a.find('"audio"') < text_a.find('"display"')
		and text_a.find('"display"') < text_a.find('"gameplay"')
		and text_a.find('"gameplay"') < text_a.find('"input"')
		and text_a.find('"input"') < text_a.find('"notifications"')
		and text_a.find('"notifications"') < text_a.find('"privacy"')
		and text_a.find('"privacy"') < text_a.find('"ui"')
		and canonical.length() > 0,
		"canonical_sorted"
	)
	# Unrelated sections/keys and private/save-looking fields never export.
	var state_with_extra := all_state.duplicate(true)
	state_with_extra["saves"] = "SECRET_SAVE_DATA"
	state_with_extra["blueprints"] = ["SECRET_BLUEPRINT"]
	state_with_extra["private"] = {"note": "SECRET_PRIVATE"}
	state_with_extra["unrelated_section"] = {"flag": true}
	var extra_doc := SettingsProfiles.build(state_with_extra)
	var extra_text := SettingsProfiles.to_text(extra_doc)
	_check(
		not extra_text.contains("SECRET_")
		and not extra_text.contains("unrelated_section")
		and SettingsProfiles.validate_document(extra_doc)["status"] == "ok",
		"exclude_unrelated"
	)
	# Round-trip every MenuSettings-owned key through document validation.
	var parsed_round := SettingsProfiles.parse_text(
		SettingsProfiles.to_text(extra_doc)
	)
	_check(
		str(parsed_round.get("status", "")) == "ok"
		and int(parsed_round.get("count", 0)) == 30
		and parsed_round["flat"] == all_state
		and str(parsed_round.get("checksum", "")) == str(extra_doc["checksum"]),
		"roundtrip_all_keys"
	)

	# --- export: atomic, deterministic overwrite, bounds, IO failure ----
	var first_export := SettingsProfiles.export_state(all_state, INJECTED_PATH)
	_check(
		str(first_export.get("status", "")) == "ok"
		and int(first_export.get("count", 0)) == 30
		and FileAccess.file_exists(INJECTED_PATH)
		and not FileAccess.file_exists(INJECTED_PATH + ".tmp"),
		"export_first"
	)
	var expected_first := SettingsProfiles.to_text(
		SettingsProfiles.build(all_state)
	)
	_check(
		_read_text(INJECTED_PATH) == expected_first,
		"export_text_deterministic"
	)
	var second_export := SettingsProfiles.export_state(all_state, INJECTED_PATH)
	_check(
		str(second_export.get("status", "")) == "ok"
		and _read_text(INJECTED_PATH) == expected_first
		and not FileAccess.file_exists(INJECTED_PATH + ".tmp"),
		"export_overwrite_deterministic"
	)
	var overwrite := SettingsProfiles.export_state(default_state, INJECTED_PATH)
	var default_text := SettingsProfiles.to_text(
		SettingsProfiles.build(default_state)
	)
	_check(
		str(overwrite.get("status", "")) == "ok"
		and _read_text(INJECTED_PATH) == default_text
		and default_text != expected_first,
		"export_overwrite_changes"
	)
	var before_bounds := _read_text(INJECTED_PATH)
	var bound_fail := SettingsProfiles.export_state(
		all_state, INJECTED_PATH, 32
	)
	_check(
		str(bound_fail.get("status", "")) == "error"
		and int(bound_fail.get("code", -1)) == SettingsProfiles.CODE_SIZE
		and _read_text(INJECTED_PATH) == before_bounds
		and not FileAccess.file_exists(INJECTED_PATH + ".tmp"),
		"export_bound"
	)
	_check(
		_write_text(BLOCKED_PARENT, "not a directory"),
		"blocked_parent_fixture"
	)
	var io_fail := SettingsProfiles.export_state(
		all_state, BLOCKED_PARENT.path_join("settings.json")
	)
	_check(
		str(io_fail.get("status", "")) == "error"
		and int(io_fail.get("code", -1)) == SettingsProfiles.CODE_IO
		and _read_text(INJECTED_PATH) == before_bounds
		and _read_text(BLOCKED_PARENT) == "not a directory",
		"export_io_failure"
	)
	# Default helper path and round-trip import of all settings.
	var default_export := SettingsProfiles.export_state(
		all_state, export_default
	)
	_check(
		str(default_export.get("status", "")) == "ok"
		and FileAccess.file_exists(export_default)
		and export_default == "user://profiles/%s/exports/settings_profile.json" % PROFILE
		and SettingsProfiles.export_path_for("default") == SettingsProfiles.DEFAULT_EXPORT_PATH
		and SettingsProfiles.export_path_for("other") != export_default
		and SettingsProfiles.DEFAULT_EXPORT_PATH == "user://exports/settings_profile.json",
		"export_default_path"
	)
	var imported_default := SettingsProfiles.import_file(export_default)
	_check(
		str(imported_default.get("status", "")) == "ok"
		and imported_default["flat"] == all_state
		and int(imported_default.get("count", 0)) == 30
		and str(imported_default.get("checksum", ""))
			== str(default_export.get("checksum", ""))
		and FileAccess.file_exists(export_default),
		"import_roundtrip_file"
	)

	# --- validation refusals (pure + bytes) -----------------------------
	for fixture in _bad_documents():
		var label := str(fixture["label"])
		var expected_code := int(fixture["code"])
		var result: Dictionary
		if fixture.has("raw"):
			result = SettingsProfiles.parse_text(str(fixture["raw"]))
		elif fixture.has("bytes"):
			result = SettingsProfiles.parse_bytes(fixture["bytes"])
		else:
			result = SettingsProfiles.parse_text(
				SettingsProfiles.to_text(fixture["doc"])
			)
		_check(
			str(result.get("status", "")) == "error"
			and int(result.get("code", -1)) == expected_code,
			"refuse_" + label
		)
	# Version refusal carries the actual and expected versions structurally.
	var version_probe := SettingsProfiles.build(all_state)
	version_probe["version"] = 2
	var version_result := SettingsProfiles.parse_text(
		SettingsProfiles.to_text(SettingsProfiles.seal(version_probe))
	)
	var version_args := SettingsProfiles.message_args(version_result)
	var version_key := SettingsProfiles.message_key(
		int(version_result.get("code", -1))
	)
	var version_msg_en := WorldI18n.new("en").t(version_key, version_args)
	var version_msg_de := WorldI18n.new("de").t(version_key, version_args)
	_check(
		str(version_result.get("status", "")) == "error"
		and int(version_result.get("code", -1)) == SettingsProfiles.CODE_VERSION
		and str(version_result.get("version", "")) == "2"
		and str(version_args.get("version", "")) == "2"
		and str(version_args.get("expected", "")) == str(SettingsProfiles.VERSION)
		and version_msg_en.contains("2") and version_msg_en.contains("1")
		and not version_msg_en.contains("version ;")
		and version_msg_de.contains("2") and version_msg_de.contains("1"),
		"version_message_args"
	)
	# Empty/oversize/malformed/invalid UTF-8 file reads.
	_check(
		int(SettingsProfiles.import_file(_missing_path()).get("code", -1))
			== SettingsProfiles.CODE_IO,
		"refuse_missing_file"
	)
	_check(_write_bytes(INJECTED_PATH, PackedByteArray()), "empty_fixture")
	_check(
		int(SettingsProfiles.import_file(INJECTED_PATH).get("code", -1))
			== SettingsProfiles.CODE_SIZE,
		"refuse_empty_file"
	)
	var oversize := default_text + " ".repeat(SettingsProfiles.FILE_LIMIT)
	_check(_write_text(INJECTED_PATH, oversize), "oversize_fixture")
	_check(
		int(SettingsProfiles.import_file(INJECTED_PATH).get("code", -1))
			== SettingsProfiles.CODE_SIZE,
		"refuse_oversize_file"
	)
	_check(
		_write_bytes(INJECTED_PATH, PackedByteArray([123, 255, 125])),
		"encoding_fixture"
	)
	_check(
		int(SettingsProfiles.import_file(INJECTED_PATH).get("code", -1))
			== SettingsProfiles.CODE_ENCODING,
		"refuse_invalid_utf8"
	)

	# --- main-menu integration ------------------------------------------
	var menu = load("res://main_menu.tscn").instantiate()
	add_child(menu)
	for _i in 3:
		await get_tree().process_frame
	_check(
		menu._settings_path == active_path
		and menu._settings_export_path == export_default
		and menu._settings_export_path.contains("/profiles/" + PROFILE + "/exports/"),
		"menu_profile_paths"
	)
	_check(
		menu._settings_transfer_export != null
		and menu._settings_transfer_import != null
		and menu._settings_transfer_export.focus_mode == Control.FOCUS_ALL
		and menu._settings_transfer_import.focus_mode == Control.FOCUS_ALL
		and menu._settings_transfer_row != null,
		"menu_transfer_controls"
	)
	menu._open_settings()
	await get_tree().process_frame
	_check(
		menu._settings_overlay.visible
		and menu._settings_transfer_row.is_visible_in_tree()
		and menu._settings_transfer_export.text
			== menu._i18n.t("base.ui.menu.settings.transfer.export")
		and menu._settings_transfer_import.text
			== menu._i18n.t("base.ui.menu.settings.transfer.import"),
		"menu_transfer_visible"
	)
	_check(
		menu._settings_transfer_export.focus_neighbor_right
			== menu._settings_transfer_import.get_path()
		and menu._settings_transfer_import.focus_neighbor_left
			== menu._settings_transfer_export.get_path()
		and menu._settings_clear_thumbs.focus_neighbor_top
			== menu._settings_transfer_export.get_path(),
		"menu_transfer_focus_wiring"
	)
	# The new row sits after Controls reference and before maintenance, with
	# closed keyboard/pad navigation on both buttons.
	var chain_controls: Array = [
		menu._settings_reference,
		menu._settings_transfer_export,
		menu._settings_clear_thumbs,
		menu._settings_reset,
		menu._settings_save,
		menu._settings_search,
		menu._settings_search_clear,
		menu._settings_language,
		menu._language_copy_button,
		menu._language_export_button,
		menu._settings_slider,
	]
	var chain_ok := true
	for index in chain_controls.size() - 1:
		var from_control: Control = chain_controls[index]
		var to_control: Control = chain_controls[index + 1]
		var found := from_control.get_node_or_null(
			from_control.focus_neighbor_bottom
		)
		if found != to_control:
			chain_ok = false
	_check(
		chain_ok
		and menu._settings_transfer_export.focus_neighbor_right
			== menu._settings_transfer_import.get_path()
		and menu._settings_transfer_import.focus_neighbor_left
			== menu._settings_transfer_export.get_path()
		and menu._settings_transfer_import.focus_neighbor_top
			== menu._settings_reference.get_path()
		and menu._settings_transfer_import.focus_neighbor_bottom
			== menu._settings_clear_thumbs.get_path()
		and menu._settings_overlay.is_ancestor_of(
			menu._settings_transfer_export
		)
		and menu._settings_overlay.is_ancestor_of(
			menu._settings_transfer_import
		),
		"menu_focus_ring"
	)
	var snap_a11y: Dictionary = menu.accessibility_snapshot()
	_check(
		menu._a11y_no_leak(snap_a11y)
		and menu._a11y_descriptions_bounded(snap_a11y)
		and snap_a11y["settings"].has("transfer_export")
		and snap_a11y["settings"].has("transfer_import")
		and snap_a11y["settings"].has("transfer_confirm_cancel"),
		"menu_a11y_bounds"
	)

	# Search filter hides/restores the transfer row and keeps pending values.
	await _stage_menu_baseline(menu)
	menu._open_settings()
	await get_tree().process_frame
	var staged_state: Dictionary = menu._menu_settings_state()
	var staged_controls := _controls_snapshot(menu)
	var staged_live := _live_snapshot(menu)
	menu._settings_search_set_for_smoke("language")
	await get_tree().process_frame
	_check(
		menu._settings_search_active
		and not menu._settings_transfer_row.is_visible_in_tree()
		and menu._menu_settings_state() == staged_state,
		"search_hides_transfer"
	)
	menu._settings_search_set_for_smoke("export")
	await get_tree().process_frame
	var search_snap: Dictionary = menu.settings_search_snapshot()
	_check(
		search_snap["visible_ids"] == ["keybind_profiles"]
		and menu._settings_transfer_row.is_visible_in_tree()
		and menu._settings_export.is_visible_in_tree()
		and menu._settings_import.is_visible_in_tree(),
		"search_shows_export_import"
	)
	menu._settings_search_set_for_smoke("zzzz-no-match")
	await get_tree().process_frame
	_check(
		not menu._settings_transfer_row.is_visible_in_tree()
		and menu._settings_search_no_match.visible
		and menu._menu_settings_state() == staged_state,
		"search_nomatch_preserves"
	)
	menu._on_settings_search_clear_pressed()
	await get_tree().process_frame
	_check(
		not menu._settings_search_active
		and menu._settings_transfer_row.is_visible_in_tree()
		and menu._menu_settings_state() == staged_state
		and _controls_unchanged(menu, staged_controls),
		"search_clear_restores"
	)

	# Search-filtered focus ring reaches visible export/import controls.
	menu._settings_search_set_for_smoke("export")
	await get_tree().process_frame
	_check(
		menu._smoke_focus_cycle_ok(
			menu._settings_transfer_export,
			[menu._settings_transfer_export, menu._settings_transfer_import],
			[menu._settings_slider, menu._settings_window]
		),
		"search_focus_cycle"
	)
	menu._on_settings_search_clear_pressed()
	await get_tree().process_frame

	# Export from the overlay: writes only the JSON export, never settings.
	var settings_before_export := _bytes(active_path)
	menu._settings_transfer_export.grab_focus()
	menu._settings_transfer_export.pressed.emit()
	await get_tree().process_frame
	var export_result := SettingsProfiles.import_file(export_default)
	_check(
		menu._settings_status.text.contains("30")
		and menu._settings_status.text.contains("settings_profile.json")
		and str(export_result.get("status", "")) == "ok"
		and export_result["flat"] == staged_state
		and _bytes(active_path) == settings_before_export
		and menu._settings_transfer_export.has_focus(),
		"menu_export"
	)
	# A locale change must not relabel an unrelated success status as failure.
	menu._apply_locale("de")
	var locale_status_cleared: bool = menu._settings_status.text.is_empty()
	menu._apply_locale("en")
	_check(
		locale_status_cleared and menu._settings_status.text.is_empty(),
		"locale_status_not_save_failed"
	)

	# Every validation rejection through the real overlay preserves live,
	# controls, focus, and on-disk settings.
	menu._settings_transfer_import.grab_focus()
	menu._ring_target = menu._settings_transfer_import
	var import_refused_prefix: String = menu._i18n.t(
		"base.ui.menu.settings.transfer.import_failed", {"reason": ""}
	).strip_edges()
	for ui_bad in _ui_bad_payloads():
		var payload: PackedByteArray = ui_bad["bytes"]
		var label := str(ui_bad["label"])
		if bool(ui_bad.get("missing", false)):
			if FileAccess.file_exists(export_default):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(export_default))
		else:
			_check(_write_bytes(export_default, payload), "ui_write_" + label)
		menu._settings_transfer_import.grab_focus()
		menu._ring_target = menu._settings_transfer_import
		menu._settings_transfer_import.pressed.emit()
		await get_tree().process_frame
		_check(
			not menu._settings_import_confirm_open
			and not menu._settings_import_confirm_overlay.visible
			and menu._settings_transfer_import.has_focus()
			and menu._ring_target == menu._settings_transfer_import
			and menu._settings_status.text.begins_with(import_refused_prefix)
			and menu._menu_settings_state() == staged_state
			and _controls_unchanged(menu, staged_controls)
			and _same_live(_live_snapshot(menu), staged_live)
			and _bytes(active_path) == settings_before_export,
			"ui_refuse_" + label
		)

	# Valid import opens Cancel-first confirmation with source + checksum.
	var valid_export := SettingsProfiles.export_state(
		all_state, export_default
	)
	_check(str(valid_export.get("status", "")) == "ok", "valid_fixture")
	var valid_bytes := _bytes(export_default)
	menu._settings_transfer_import.grab_focus()
	menu._settings_transfer_import.pressed.emit()
	await get_tree().process_frame
	_check(
		menu._settings_import_confirm_open
		and menu._settings_import_confirm_overlay.visible
		and menu._settings_import_confirm_cancel.has_focus()
		and menu._ring_target == menu._settings_import_confirm_cancel
		and menu._settings_import_confirm_title.text
			== menu._i18n.t("base.ui.menu.settings.transfer.confirm.title")
		and menu._settings_import_confirm_body.text.contains(
			export_default
		)
		and menu._settings_import_confirm_body.text.contains(
			str(valid_export["checksum"])
		)
		and menu._settings_import_confirm_body.text.contains("30")
		and menu._settings_import_confirm_cancel.text
			== menu._i18n.t("base.ui.menu.settings.transfer.confirm.cancel"),
		"confirm_modal"
	)
	_check(
		menu._settings_import_confirm_cancel.focus_neighbor_right
			== menu._settings_import_confirm_confirm.get_path()
		and menu._settings_import_confirm_confirm.focus_neighbor_left
			== menu._settings_import_confirm_cancel.get_path()
		and menu._settings_import_confirm_cancel.focus_neighbor_top
			== menu._settings_import_confirm_confirm.get_path()
		and menu._settings_import_confirm_confirm.focus_next
			== menu._settings_import_confirm_cancel.get_path(),
		"confirm_pad_focus"
	)
	_check(
		menu._menu_settings_state() == staged_state
		and _controls_unchanged(menu, staged_controls)
		and _same_live(_live_snapshot(menu), staged_live)
		and _bytes(active_path) == settings_before_export
		and _bytes(export_default) == valid_bytes,
		"confirm_open_no_mutation"
	)
	var confirm_a11y: Dictionary = menu.accessibility_snapshot()
	_check(
		menu._a11y_no_leak(confirm_a11y)
		and menu._a11y_descriptions_bounded(confirm_a11y)
		and confirm_a11y["settings"]["transfer_confirm_title"]["role"] == "heading"
		and confirm_a11y["settings"]["transfer_confirm_cancel"]["role"] == "button",
		"confirm_a11y"
	)
	# Esc / pad B cancels only the confirmation and restores Import focus.
	var cancel_event := InputEventAction.new()
	cancel_event.action = "ui_cancel"
	cancel_event.pressed = true
	menu._unhandled_input(cancel_event)
	await get_tree().process_frame
	_check(
		not menu._settings_import_confirm_open
		and not menu._settings_import_confirm_overlay.visible
		and menu._settings_overlay.visible
		and menu._settings_transfer_import.has_focus()
		and menu._ring_target == menu._settings_transfer_import
		and menu._menu_settings_state() == staged_state
		and _controls_unchanged(menu, staged_controls)
		and _same_live(_live_snapshot(menu), staged_live)
		and _bytes(active_path) == settings_before_export,
		"confirm_cancel"
	)

	# Confirm applies all imported settings and persists via MenuSettings.
	menu._settings_transfer_import.pressed.emit()
	await get_tree().process_frame
	menu._settings_import_confirm_confirm.pressed.emit()
	await get_tree().process_frame
	_check(
		not menu._settings_import_confirm_open
		and not menu._settings_import_confirm_overlay.visible
		and menu._settings_transfer_import.has_focus()
		and menu._ring_target == menu._settings_transfer_import
		and menu._menu_settings_state() == all_state
		and _same_live(_live_snapshot(menu), _expected_live(all_state))
		and menu._i18n.locale() == "de"
		and menu._settings_transfer_export.text
			== menu._i18n.t("base.ui.menu.settings.transfer.export")
		and menu._settings_status.text.contains("30")
		and menu._settings_status.text.contains("settings_profile.json")
		and FileAccess.file_exists(active_path)
		and _bytes(active_path) != settings_before_export
		and _controls_match_flat(menu, all_state),
		"import_confirm_apply"
	)
	var saved := MenuSettings.load_from(active_path)
	_check(
		_saved_matches_state(saved, all_state),
		"import_persist"
	)
	_check(
		_bytes(other_path) == other_bytes
		and menu._settings_path.contains("/profiles/" + PROFILE + "/"),
		"profile_isolation"
	)
	# Cancel of the Settings overlay after a committed import keeps the new
	# persisted baseline instead of rewinding the pre-open snapshot.
	var imported_bytes := _bytes(active_path)
	menu._on_settings_cancel()
	await get_tree().process_frame
	_check(
		not menu._settings_overlay.visible
		and menu._menu_settings_state() == all_state
		and _bytes(active_path) == imported_bytes,
		"cancel_after_import_baseline"
	)
	menu._open_settings()
	await get_tree().process_frame

	# --- rollback when save fails ----------------------------------------
	var rollback_before: Dictionary = menu._menu_settings_state()
	var rollback_controls := _controls_snapshot(menu)
	var rollback_live := _live_snapshot(menu)
	var fail_state := _distinct_state()
	var fail_export := SettingsProfiles.export_state(fail_state, export_default)
	_check(str(fail_export.get("status", "")) == "ok", "rollback_fixture")
	var original_path: String = menu._settings_path
	menu._settings_path = BLOCKED_PARENT.path_join("settings.cfg")
	menu._settings_transfer_import.pressed.emit()
	await get_tree().process_frame
	menu._settings_import_confirm_confirm.pressed.emit()
	await get_tree().process_frame
	_check(
		not menu._settings_import_confirm_open
		and menu._settings_overlay.visible
		and menu._settings_transfer_import.has_focus()
		and menu._settings_status.text
			== menu._i18n.t("base.ui.menu.settings.transfer.save_failed")
		and menu._menu_settings_state() == rollback_before
		and _controls_unchanged(menu, rollback_controls)
		and _same_live(_live_snapshot(menu), rollback_live)
		and _bytes(active_path) == imported_bytes
		and _read_text(BLOCKED_PARENT) == "not a directory"
		and menu._i18n.locale() == "de",
		"rollback_on_save_failure"
	)
	menu._settings_path = original_path

	# Defensive rollback: even if validation is bypassed and apply/save fails
	# after the file write, live state and exact on-disk bytes return to before.
	var bypass_before: Dictionary = menu._menu_settings_state()
	var bypass_bytes := _bytes(active_path)
	var bypass_live := _live_snapshot(menu)
	var bypass_flat := _distinct_state()
	bypass_flat["language"] = "fr"
	menu._settings_import_pending = {
		"flat": bypass_flat,
		"count": 30,
		"file": "settings_profile.json",
		"path": export_default,
	}
	menu._settings_import_confirm_open = true
	menu._on_settings_import_confirm_confirm_pressed()
	await get_tree().process_frame
	_check(
		not menu._settings_import_confirm_open
		and menu._menu_settings_state() == bypass_before
		and _same_live(_live_snapshot(menu), bypass_live)
		and _bytes(active_path) == bypass_bytes
		and menu._settings_status.text
			== menu._i18n.t("base.ui.menu.settings.transfer.save_failed")
		and menu._i18n.locale() == str(bypass_before["language"]),
		"rollback_unsupported_locale_disk"
	)

	# --- EN/DE/pseudo copy and bounds ------------------------------------
	var en_i18n := WorldI18n.new("en")
	var de_i18n := WorldI18n.new("de")
	var pseudo_ok := true
	var pseudo_table: Dictionary = {}
	var pseudo_path := _arg_value("--pseudo-locale", "")
	if pseudo_path.is_empty():
		pseudo_ok = false
	else:
		var parsed_pseudo = JSON.parse_string(_read_text(pseudo_path))
		if parsed_pseudo is Dictionary:
			pseudo_table = parsed_pseudo
		else:
			pseudo_ok = false
	var i18n_ok := true
	for key in PSEUDO_KEYS:
		var en_text := en_i18n.t(str(key))
		var de_text := de_i18n.t(str(key))
		if not en_i18n.has_key(str(key), "en") \
				or not en_i18n.has_key(str(key), "de") \
				or en_text == str(key) or de_text == str(key) \
				or en_text.strip_edges().is_empty() \
				or de_text.strip_edges().is_empty() \
				or en_text == de_text:
			i18n_ok = false
		if not pseudo_table.has(str(key)):
			pseudo_ok = false
		else:
			var pseudo_text := str(pseudo_table[str(key)])
			if not pseudo_text.begins_with("«") or pseudo_text.length() > 120:
				pseudo_ok = false
	_check(i18n_ok, "i18n_en_de_keys")
	_check(pseudo_ok, "i18n_pseudo_bound")
	# Current locale is DE after the applied import.
	_check(
		menu._settings_transfer_export.text
			== de_i18n.t("base.ui.menu.settings.transfer.export")
		and menu._settings_transfer_import.text
			== de_i18n.t("base.ui.menu.settings.transfer.import")
		and menu._settings_transfer_export.text != en_i18n.t(
			"base.ui.menu.settings.transfer.export"
		)
		and menu._settings_transfer_import.text != en_i18n.t(
			"base.ui.menu.settings.transfer.import"
		),
		"i18n_de_ui"
	)
	menu._settings_transfer_import.pressed.emit()
	await get_tree().process_frame
	_check(
		menu._settings_import_confirm_open
		and menu._settings_import_confirm_title.text
			== de_i18n.t("base.ui.menu.settings.transfer.confirm.title")
		and menu._settings_import_confirm_cancel.text
			== de_i18n.t("base.ui.menu.settings.transfer.confirm.cancel")
		and menu._settings_import_confirm_confirm.text
			== de_i18n.t("base.ui.menu.settings.transfer.confirm.confirm"),
		"i18n_de_confirm"
	)
	menu._on_settings_import_confirm_cancel_pressed()
	await get_tree().process_frame
	if not pseudo_table.is_empty():
		menu._i18n.set_override_table(pseudo_table)
		menu._apply_locale("en")
		await get_tree().process_frame
		var pseudo_snapshot: Dictionary = menu.accessibility_snapshot()
		_check(
			menu._settings_transfer_export.text.begins_with("«")
			and menu._settings_transfer_import.text.begins_with("«")
			and menu._settings_transfer_export.text.length() <= 120
			and menu._settings_transfer_import.text.length() <= 120
			and menu._a11y_no_leak(pseudo_snapshot)
			and menu._a11y_descriptions_bounded(pseudo_snapshot),
			"i18n_pseudo_ui"
		)
		menu._settings_transfer_import.pressed.emit()
		await get_tree().process_frame
		_check(
			menu._settings_import_confirm_open
			and menu._settings_import_confirm_title.text.begins_with("«")
			and menu._settings_import_confirm_confirm.text.begins_with("«")
			and menu._settings_import_confirm_cancel.text.begins_with("«"),
			"i18n_pseudo_confirm"
		)
		menu._on_settings_import_confirm_cancel_pressed()
		menu._i18n.set_override_table({})
		menu._i18n.set_locale("en")
		menu._apply_locale("en")
		await get_tree().process_frame
		_check(
			menu._settings_transfer_export.text
				== en_i18n.t("base.ui.menu.settings.transfer.export")
			and menu._settings_transfer_import.text
				== en_i18n.t("base.ui.menu.settings.transfer.import"),
			"i18n_restore_en"
		)
	else:
		_check(false, "i18n_pseudo_missing")
	menu._close_settings()
	# No real writes: default legacy settings and sibling profile untouched.
	_check(
		_snapshot(default_path) == legacy_before
		and _bytes(other_path) == other_bytes,
		"readonly_no_real_writes"
	)
	menu.queue_free()
	await get_tree().process_frame
	# Cleanup isolated artifacts.
	if FileAccess.file_exists(active_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(active_path))
	_remove_tree(ProjectSettings.globalize_path(active_dir))
	_remove_tree(ProjectSettings.globalize_path(
		str(MenuSettings.profile_paths(OTHER_PROFILE)["settings"]).get_base_dir()
	))
	if FileAccess.file_exists(export_default):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(export_default))
	_remove_tree(ProjectSettings.globalize_path(INJECTED_PATH.get_base_dir()))
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://settings_export_import_smoke")):
		_remove_tree(ProjectSettings.globalize_path("user://settings_export_import_smoke"))

	if _failures.is_empty():
		print(
			(
				"SETTINGS_EXPORT_IMPORT status=ok checks=%d export=1 import=1 "
				+ "confirm=1 cancel=1 checksum=1 refuse=1 preserve=1 focus=1 "
				+ "pad=1 i18n=1 readonly=1"
			) % _checks
		)
		print("SETTINGS_EXPORT_IMPORT_SMOKE status=ok")
		get_tree().quit(0)
	else:
		for failure in _failures:
			print("SETTINGS_EXPORT_IMPORT_FAIL ", failure)
		print(
			"SETTINGS_EXPORT_IMPORT status=error checks=%d problem=%s"
			% [_checks, _failures[0]]
		)
		get_tree().quit(1)


func _all_nondefault_state() -> Dictionary:
	return {
		"volume": 37,
		"muted": true,
		"sound_cues": false,
		"sound_cue_volume": 42,
		"window_mode": "borderless",
		"vsync": false,
		"fps_cap": 120,
		"ui_scale": 1.25,
		"sensitivity": 1.75,
		"invert_y": true,
		"language": "de",
		"color_mode": "protanopia",
		# The third theme mode proves the document model carries the full set.
		"ui_theme": "high_contrast",
		"reduced_motion": true,
		"toast_announcements": "assertive",
		"toast_verbosity": "verbose",
		"notification_prefs": {
			"construction": "off",
			"economy": "banner",
			"citizens": "banner_history",
			"multiplayer": "off",
			"system": "banner",
		},
		"autosave_seconds": 900,
		"slot_sort": "age",
		"day_night": false,
		"weather_visuals": false,
		"weather_affects_sim": false,
		"camera_edge_scroll": true,
		"camera_zoom_to_cursor": true,
		"zone_auto_grow": true,
		"crash_reports": "always",
	}


func _distinct_state() -> Dictionary:
	var state := _all_nondefault_state()
	state["volume"] = 22
	state["window_mode"] = "fullscreen"
	state["language"] = "en"
	state["zone_auto_grow"] = false
	state["sound_cues"] = true
	return state


func _bad_documents() -> Array:
	var good := SettingsProfiles.build(_all_nondefault_state())
	var fixtures: Array = []
	var copy: Dictionary
	# format mismatch
	copy = good.duplicate(true)
	copy["format"] = "other.settings"
	fixtures.append({"label": "format", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_FORMAT})
	# version mismatch
	copy = good.duplicate(true)
	copy["version"] = 2
	fixtures.append({"label": "version", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_VERSION})
	copy = good.duplicate(true)
	copy["version"] = "1"
	fixtures.append({"label": "version_type", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_TYPE})
	# checksum mismatch and malformed checksum
	copy = good.duplicate(true)
	copy["checksum"] = "0".repeat(64)
	fixtures.append({"label": "checksum", "doc": copy, "code": SettingsProfiles.CODE_CHECKSUM})
	copy = good.duplicate(true)
	copy["settings"]["audio"]["master_volume"] = 55
	fixtures.append({"label": "tampered_body", "doc": copy, "code": SettingsProfiles.CODE_CHECKSUM})
	# missing / unknown top-level fields
	copy = good.duplicate(true)
	copy.erase("format")
	fixtures.append({"label": "missing_top_format", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_MISSING})
	copy = good.duplicate(true)
	copy.erase("checksum")
	fixtures.append({"label": "missing_checksum", "doc": copy, "code": SettingsProfiles.CODE_MISSING})
	copy = good.duplicate(true)
	copy["extra"] = true
	fixtures.append({"label": "unknown_top", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_UNKNOWN})
	# missing / unknown sections and keys
	copy = good.duplicate(true)
	(copy["settings"] as Dictionary).erase("privacy")
	fixtures.append({"label": "missing_section", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_MISSING})
	copy = good.duplicate(true)
	(copy["settings"]["audio"] as Dictionary).erase("muted")
	fixtures.append({"label": "missing_key", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_MISSING})
	copy = good.duplicate(true)
	copy["settings"]["extra_section"] = {}
	fixtures.append({"label": "unknown_section", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_UNKNOWN})
	copy = good.duplicate(true)
	copy["settings"]["audio"]["bogus"] = 1
	fixtures.append({"label": "unknown_key", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_UNKNOWN})
	copy = good.duplicate(true)
	copy["settings"]["notifications"]["bogus"] = "off"
	fixtures.append({"label": "unknown_notification", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_UNKNOWN})
	# wrong types
	copy = good.duplicate(true)
	copy["settings"]["audio"]["master_volume"] = "80"
	fixtures.append({"label": "type_volume_string", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_TYPE})
	copy = good.duplicate(true)
	copy["settings"]["audio"]["muted"] = "true"
	fixtures.append({"label": "type_bool_string", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_TYPE})
	copy = good.duplicate(true)
	copy["settings"]["audio"]["master_volume"] = 50.5
	fixtures.append({"label": "type_non_integral", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_TYPE})
	copy = good.duplicate(true)
	copy["settings"] = "x"
	fixtures.append({"label": "type_settings", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_TYPE})
	copy = good.duplicate(true)
	copy["settings"]["audio"] = "x"
	fixtures.append({"label": "type_settings_section", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_TYPE})
	# out of range / unsupported enum values
	copy = good.duplicate(true)
	copy["settings"]["audio"]["master_volume"] = 101
	fixtures.append({"label": "range_volume", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["audio"]["sound_cue_volume"] = -1
	fixtures.append({"label": "range_cue_volume", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["display"]["fps_cap"] = 45
	fixtures.append({"label": "range_fps", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["display"]["window_mode"] = "bogus"
	fixtures.append({"label": "range_window", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["display"]["ui_scale"] = 1.1
	fixtures.append({"label": "range_ui_scale", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["input"]["sensitivity"] = 4.0
	fixtures.append({"label": "range_sensitivity", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["input"]["sensitivity"] = 1.23
	fixtures.append({"label": "range_sensitivity_step", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["accessibility"]["color_mode"] = "sepia"
	fixtures.append({"label": "range_color_mode", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["accessibility"]["ui_theme"] = "sepia"
	fixtures.append({"label": "range_ui_theme", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["accessibility"]["toast_announcements"] = "loud"
	fixtures.append({"label": "range_announcements", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["gameplay"]["autosave_seconds"] = 45
	fixtures.append({"label": "range_autosave", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["gameplay"]["slot_sort"] = "bogus"
	fixtures.append({"label": "range_slot_sort", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["privacy"]["crash_reports"] = "upload"
	fixtures.append({"label": "range_privacy", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["notifications"]["economy"] = "bogus"
	fixtures.append({"label": "range_notification", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["ui"]["language"] = "EN"
	fixtures.append({"label": "range_language", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	copy = good.duplicate(true)
	copy["settings"]["ui"]["language"] = "fr"
	fixtures.append({"label": "range_language_unavailable", "doc": SettingsProfiles.seal(copy), "code": SettingsProfiles.CODE_RANGE})
	# malformed JSON / not an object / invalid UTF-8
	fixtures.append({"label": "malformed_json", "raw": "{not json", "code": SettingsProfiles.CODE_SCHEMA})
	fixtures.append({"label": "not_object", "raw": "[1, 2, 3]", "code": SettingsProfiles.CODE_SCHEMA})
	fixtures.append({"label": "invalid_utf8", "bytes": PackedByteArray([123, 255, 125]), "code": SettingsProfiles.CODE_ENCODING})
	return fixtures


func _ui_bad_payloads() -> Array:
	var payloads: Array = []
	var good := SettingsProfiles.build(_all_nondefault_state())
	var raw_doc := SettingsProfiles.to_text(good)
	# Representative refusals through the real overlay for every error class.
	var cases := [
		["format", SettingsProfiles.CODE_FORMAT, _doc_payload(good, "format")],
		["version", SettingsProfiles.CODE_VERSION, _doc_payload(good, "version")],
		["checksum", SettingsProfiles.CODE_CHECKSUM, _doc_payload(good, "checksum")],
		["missing", SettingsProfiles.CODE_MISSING, _doc_payload(good, "missing")],
		["unknown", SettingsProfiles.CODE_UNKNOWN, _doc_payload(good, "unknown")],
		["type", SettingsProfiles.CODE_TYPE, _doc_payload(good, "type")],
		["range", SettingsProfiles.CODE_RANGE, _doc_payload(good, "range")],
		["language", SettingsProfiles.CODE_RANGE, _doc_payload(good, "language")],
		["malformed", SettingsProfiles.CODE_SCHEMA, "{not json".to_utf8_buffer()],
		["oversize", SettingsProfiles.CODE_SIZE, (raw_doc + " ".repeat(SettingsProfiles.FILE_LIMIT)).to_utf8_buffer()],
		["empty", SettingsProfiles.CODE_SIZE, PackedByteArray()],
		["encoding", SettingsProfiles.CODE_ENCODING, PackedByteArray([123, 255, 125])],
	]
	for entry in cases:
		payloads.append({
			"label": str(entry[0]),
			"code": int(entry[1]),
			"bytes": entry[2] as PackedByteArray,
		})
	payloads.append({
		"label": "missing_file",
		"code": SettingsProfiles.CODE_IO,
		"bytes": PackedByteArray(),
		"missing": true,
	})
	return payloads


func _doc_payload(good: Dictionary, kind: String) -> PackedByteArray:
	var copy := good.duplicate(true)
	match kind:
		"format":
			copy["format"] = "other.settings"
			copy = SettingsProfiles.seal(copy)
		"version":
			copy["version"] = 2
			copy = SettingsProfiles.seal(copy)
		"checksum":
			copy["settings"]["audio"]["master_volume"] = 55
		"missing":
			copy["settings"]["audio"].erase("muted")
			copy = SettingsProfiles.seal(copy)
		"unknown":
			copy["settings"]["audio"]["bogus"] = 1
			copy = SettingsProfiles.seal(copy)
		"type":
			copy["settings"]["audio"]["master_volume"] = "80"
			copy = SettingsProfiles.seal(copy)
		"range":
			copy["settings"]["audio"]["master_volume"] = 101
			copy = SettingsProfiles.seal(copy)
		"language":
			copy["settings"]["ui"]["language"] = "fr"
			copy = SettingsProfiles.seal(copy)
	return SettingsProfiles.to_text(copy).to_utf8_buffer()


func _stage_menu_baseline(menu) -> void:
	menu._open_settings()
	await get_tree().process_frame
	menu._settings_slider.value = 63.0
	menu._on_volume_changed(63.0)
	menu._settings_mute.button_pressed = true
	menu._on_muted_toggled(true)
	var fullscreen := MenuSettings.WINDOW_MODES.find("fullscreen")
	menu._settings_window.select(fullscreen)
	menu._on_window_mode_selected(fullscreen)
	menu._on_settings_save()
	await get_tree().process_frame
	menu._open_settings()
	await get_tree().process_frame


func _controls_snapshot(menu) -> Dictionary:
	return {
		"volume": menu._settings_slider.value,
		"mute": menu._settings_mute.button_pressed,
		"sound_cues": menu._settings_sound_cues.selected,
		"sound_cue_volume": menu._settings_sound_cue_volume.value,
		"window": menu._settings_window.selected,
		"vsync": menu._settings_vsync.selected,
		"fps": menu._settings_fps.selected,
		"ui_scale": menu._settings_ui_scale.selected,
		"sensitivity": menu._settings_sensitivity.value,
		"invert_y": menu._settings_invert.selected,
		"edge_scroll": menu._settings_edge_scroll.selected,
		"zoom_cursor": menu._settings_zoom_cursor.selected,
		"color_mode": menu._settings_color_mode.selected,
		"theme": menu._settings_theme.selected,
		"autosave": menu._settings_autosave.selected,
		"motion": menu._settings_motion.selected,
		"day_night": menu._settings_day_night.selected,
		"weather_visuals": menu._settings_weather_visuals.selected,
		"weather_affects_sim": menu._settings_weather_affects_sim.selected,
		"announcements": menu._settings_announcements.selected,
		"verbosity": menu._settings_verbosity.selected,
		"notifications": {
			"construction": menu._settings_notification_rows["construction"].selected,
			"economy": menu._settings_notification_rows["economy"].selected,
			"citizens": menu._settings_notification_rows["citizens"].selected,
			"multiplayer": menu._settings_notification_rows["multiplayer"].selected,
			"system": menu._settings_notification_rows["system"].selected,
		},
		"privacy": menu._settings_privacy.selected,
		"language": menu._settings_language.selected,
		"export_text": menu._settings_transfer_export.text,
		"import_text": menu._settings_transfer_import.text,
	}


func _controls_unchanged(menu, snapshot: Dictionary) -> bool:
	return _controls_snapshot(menu) == snapshot


func _live_snapshot(menu) -> Dictionary:
	return {
		"volume": MenuSettings.live_volume,
		"muted": MenuSettings.live_muted,
		"sound_cues": MenuSettings.sound_cues,
		"sound_cue_volume": MenuSettings.sound_cue_volume,
		"color_mode": MenuSettings.color_mode,
		"ui_theme": MenuSettings.ui_theme,
		"reduced_motion": MenuSettings.reduced_motion,
		"toast_announcements": MenuSettings.toast_announcements,
		"toast_verbosity": MenuSettings.toast_verbosity,
		"notification_prefs": MenuSettings.notification_prefs.duplicate(),
		"autosave_seconds": MenuSettings.autosave_seconds,
		"day_night": MenuSettings.day_night,
		"weather_visuals": MenuSettings.weather_visuals,
		"weather_affects_sim": MenuSettings.weather_affects_sim,
		"edge_scroll": MenuSettings.camera_edge_scroll,
		"zoom_cursor": MenuSettings.camera_zoom_to_cursor,
		"zone_auto_grow": MenuSettings.zone_auto_grow,
		"crash_reports": MenuSettings.crash_reports,
		"look_sensitivity": MenuSettings.look_sensitivity,
		"look_invert_y": MenuSettings.look_invert_y,
		"locale": menu._i18n.locale(),
	}


func _expected_live(flat: Dictionary) -> Dictionary:
	return {
		"volume": int(flat["volume"]),
		"muted": bool(flat["muted"]),
		"sound_cues": bool(flat["sound_cues"]),
		"sound_cue_volume": int(flat["sound_cue_volume"]),
		"color_mode": str(flat["color_mode"]),
		"ui_theme": str(flat["ui_theme"]),
		"reduced_motion": bool(flat["reduced_motion"]),
		"toast_announcements": str(flat["toast_announcements"]),
		"toast_verbosity": str(flat["toast_verbosity"]),
		"notification_prefs": (flat["notification_prefs"] as Dictionary).duplicate(),
		"autosave_seconds": int(flat["autosave_seconds"]),
		"day_night": bool(flat["day_night"]),
		"weather_visuals": bool(flat["weather_visuals"]),
		"weather_affects_sim": bool(flat["weather_affects_sim"]),
		"edge_scroll": bool(flat["camera_edge_scroll"]),
		"zoom_cursor": bool(flat["camera_zoom_to_cursor"]),
		"zone_auto_grow": bool(flat["zone_auto_grow"]),
		"crash_reports": str(flat["crash_reports"]),
		"look_sensitivity": float(flat["sensitivity"]),
		"look_invert_y": bool(flat["invert_y"]),
		"locale": str(flat["language"]),
	}


func _same_live(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key in a.keys():
		if not b.has(key):
			return false
		var av = a[key]
		var bv = b[key]
		if (typeof(av) == TYPE_FLOAT or typeof(av) == TYPE_INT) \
				and (typeof(bv) == TYPE_FLOAT or typeof(bv) == TYPE_INT):
			if not is_equal_approx(float(av), float(bv)):
				return false
		elif av != bv:
			return false
	return true


func _controls_match_flat(menu, flat: Dictionary) -> bool:
	var notif: Dictionary = flat["notification_prefs"]
	return (
		is_equal_approx(menu._settings_slider.value, float(flat["volume"]))
		and menu._settings_mute.button_pressed == bool(flat["muted"])
		and menu._settings_sound_cues.selected
			== (0 if bool(flat["sound_cues"]) else 1)
		and is_equal_approx(
			menu._settings_sound_cue_volume.value,
			float(flat["sound_cue_volume"])
		)
		and menu._settings_window.selected
			== MenuSettings.WINDOW_MODES.find(str(flat["window_mode"]))
		and menu._settings_vsync.selected == (0 if bool(flat["vsync"]) else 1)
		and menu._settings_fps.selected
			== MenuSettings.FPS_CAPS.find(int(flat["fps_cap"]))
		and menu._settings_ui_scale.selected
			== MenuSettings.ui_scale_index(float(flat["ui_scale"]))
		and is_equal_approx(
			menu._settings_sensitivity.value, float(flat["sensitivity"])
		)
		and menu._settings_invert.selected
			== (0 if bool(flat["invert_y"]) else 1)
		and menu._settings_edge_scroll.selected
			== (0 if bool(flat["camera_edge_scroll"]) else 1)
		and menu._settings_zoom_cursor.selected
			== (0 if bool(flat["camera_zoom_to_cursor"]) else 1)
		and menu._settings_color_mode.selected
			== ColorMode.mode_index(str(flat["color_mode"]))
		and menu._settings_theme.selected
			== MenuSettings.ui_theme_index(str(flat["ui_theme"]))
		and menu._settings_autosave.selected
			== MenuSettings.autosave_index(int(flat["autosave_seconds"]))
		and menu._settings_motion.selected
			== (0 if bool(flat["reduced_motion"]) else 1)
		and menu._settings_day_night.selected
			== (0 if bool(flat["day_night"]) else 1)
		and menu._settings_weather_visuals.selected
			== (0 if bool(flat["weather_visuals"]) else 1)
		and menu._settings_weather_affects_sim.selected
			== (0 if bool(flat["weather_affects_sim"]) else 1)
		and menu._settings_announcements.selected
			== MenuSettings.toast_announcements_index(
				str(flat["toast_announcements"])
			)
		and menu._settings_verbosity.selected
			== MenuSettings.toast_verbosity_index(str(flat["toast_verbosity"]))
		and menu._settings_notification_rows["construction"].selected
			== MenuSettings.NOTIFICATION_MODES.find(str(notif["construction"]))
		and menu._settings_privacy.selected
			== MenuSettings.crash_reports_index(str(flat["crash_reports"]))
		and menu._settings_language.selected
			== menu._language_codes.find(str(flat["language"]))
	)


func _saved_matches_state(saved: Dictionary, flat: Dictionary) -> bool:
	if int(saved["volume"]) != int(flat["volume"]):
		return false
	if bool(saved["muted"]) != bool(flat["muted"]):
		return false
	if bool(saved["sound_cues"]) != bool(flat["sound_cues"]):
		return false
	if int(saved["sound_cue_volume"]) != int(flat["sound_cue_volume"]):
		return false
	if str(saved["window_mode"]) != str(flat["window_mode"]):
		return false
	if bool(saved["vsync"]) != bool(flat["vsync"]):
		return false
	if int(saved["fps_cap"]) != int(flat["fps_cap"]):
		return false
	if not is_equal_approx(float(saved["ui_scale"]), float(flat["ui_scale"])):
		return false
	if not is_equal_approx(
		float(saved["sensitivity"]), float(flat["sensitivity"])
	):
		return false
	if bool(saved["invert_y"]) != bool(flat["invert_y"]):
		return false
	if str(saved["language"]) != str(flat["language"]):
		return false
	if str(saved["color_mode"]) != str(flat["color_mode"]):
		return false
	if str(saved["ui_theme"]) != str(flat["ui_theme"]):
		return false
	if bool(saved["reduced_motion"]) != bool(flat["reduced_motion"]):
		return false
	if str(saved["toast_announcements"]) != str(flat["toast_announcements"]):
		return false
	if str(saved["toast_verbosity"]) != str(flat["toast_verbosity"]):
		return false
	if saved["notification_prefs"] != flat["notification_prefs"]:
		return false
	if int(saved["autosave_seconds"]) != int(flat["autosave_seconds"]):
		return false
	if str(saved["slot_sort"]) != str(flat["slot_sort"]):
		return false
	if bool(saved["day_night"]) != bool(flat["day_night"]):
		return false
	if bool(saved["weather_visuals"]) != bool(flat["weather_visuals"]):
		return false
	if bool(saved["weather_affects_sim"]) != bool(flat["weather_affects_sim"]):
		return false
	if bool(saved["camera_edge_scroll"]) != bool(flat["camera_edge_scroll"]):
		return false
	if bool(saved["camera_zoom_to_cursor"]) \
			!= bool(flat["camera_zoom_to_cursor"]):
		return false
	if bool(saved["zone_auto_grow"]) != bool(flat["zone_auto_grow"]):
		return false
	if str(saved["crash_reports"]) != str(flat["crash_reports"]):
		return false
	return true


func _arg_value(name: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for index in args.size():
		var arg := str(args[index])
		if arg == name:
			return str(args[index + 1]) if index + 1 < args.size() else fallback
		if arg.begins_with(name + "="):
			return arg.substr(name.length() + 1)
	return fallback


func _missing_path() -> String:
	return "user://settings_export_import_smoke/does_not_exist.json"


func _snapshot(path: String) -> Dictionary:
	var exists := FileAccess.file_exists(path)
	return {
		"exists": exists,
		"text": _read_text(path) if exists else "",
	}


func _bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _write_text(path: String, text: String) -> bool:
	return _write_bytes(path, text.to_utf8_buffer())


func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	var directory := absolute.get_base_dir()
	if not DirAccess.dir_exists_absolute(directory):
		if DirAccess.make_dir_recursive_absolute(directory) != OK:
			return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.close()
	return true


func _remove_tree(absolute: String) -> void:
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := absolute.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)
