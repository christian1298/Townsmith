extends Node

## Headless contract for the display-only save-slot content-pack badge
## (Wave 106 Task 15, docs/86 §4.1, docs/102).
##
## Runs against an isolated `user://save_pack_badge_smoke/` root and proves:
##   - read-only save-header parsing records bridge D-034 v2 and server v3
##     pack identity (`content_pack_id`, `content_pack_version`, optional
##     `content_pack_checksum`) in `slot-N.info.json` without touching the save
##   - base-only saves omit the keys and a no-op refresh leaves sidecar bytes
##     byte-identical; stale keys are cleared on base-only/invalid saves
##   - invalid/oversized/malformed headers and sidecars are handled gracefully
##   - rename, copy, repair, and backup restore preserve the sidecar keys
##   - the main-menu picker row/detail, a11y description, and TSV export show
##     the localized EN/DE/pseudo badge or `—` plus an explicit Missing reason,
##     sourced only from the display sidecar (never by reading save content)
##   - picker/export/refresh leave every save/thumbnail byte and listing
##     unchanged
##
## Prints exactly:
##   SAVE_PACK_BADGE status=ok checks=<n> base=1 live=1 version=1 checksum=1 omit=1 refresh=1 invalid=1 copy=1 repair=1 restore=1 picker=1 missing=1 export=1 i18n=1 pseudo=1 a11y=1 readonly=1

const SaveSlots = preload("res://save_slots.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MainMenuScene = preload("res://main_menu.tscn")

const ROOT_NAME := "save_pack_badge_smoke"
const MISSING_FIELD := "—"
const A11Y_DESC_LIMIT := 240
const COL_PACK := 16
const PACK_ID := "copper:age"
const PACK_VERSION := "0.1.0"
const PACK_CHECKSUM := "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _write_text(path: String, text: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _file_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _slot_snapshot(root: String) -> Dictionary:
	var out := {}
	for slot in range(1, SaveSlots.SLOT_COUNT + 1):
		for path in SaveSlots.slot_artifact_paths(root, slot):
			out[path] = SaveSlots._sha256(path) if FileAccess.file_exists(path) else "<missing>"
	return out


func _slots_dir_listing(root: String) -> PackedStringArray:
	var out := PackedStringArray()
	var dir_path := root.path_join(SaveSlots.SLOT_DIR)
	if not DirAccess.dir_exists_absolute(dir_path):
		return out
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != ".." and not dir.current_is_dir():
			out.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		var start := match.get_start()
		var raw := text.substr(cursor, start - cursor)
		for ch in raw:
			body += str(PSEUDO_ACCENTS.get(ch, ch))
		body += match.get_string()
		cursor = match.get_end()
	var tail := text.substr(cursor)
	for ch in tail:
		body += str(PSEUDO_ACCENTS.get(ch, ch))
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _placeholders(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var found: Array = []
	for match in re.search_all(text):
		found.append(match.get_string())
	found.sort()
	return ",".join(found)


func _a11y_bounded(control: Control) -> bool:
	if control == null:
		return false
	var name_text := str(control.accessibility_name)
	var desc_text := str(control.accessibility_description)
	return (
		not name_text.is_empty()
		and not desc_text.is_empty()
		and name_text.length() <= 120
		and desc_text.length() <= A11Y_DESC_LIMIT
		and not name_text.contains("!base.")
		and not desc_text.contains("!base.")
	)


func _has_pack_keys(raw: Dictionary) -> bool:
	return (
		raw.has(SaveSlots.INFO_CONTENT_PACK_ID_KEY)
		or raw.has(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY)
		or raw.has(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY)
	)


func _run() -> void:
	var base_ok := true
	var live_ok := true
	var version_ok := true
	var checksum_ok := true
	var omit_ok := true
	var refresh_ok := true
	var invalid_ok := true
	var copy_ok := true
	var repair_ok := true
	var restore_ok := true
	var picker_ok := true
	var missing_ok := true
	var export_ok := true
	var i18n_ok := true
	var pseudo_ok := true
	var a11y_ok := true
	var readonly_ok := true

	var root := OS.get_user_data_dir().path_join(ROOT_NAME)
	_remove_tree(root)

	# --- writer/header unit fixtures ---------------------------------------
	var unit_root := root.path_join("unit")
	DirAccess.make_dir_recursive_absolute(unit_root.path_join(SaveSlots.SLOT_DIR))

	# Base-only save: no content object, refresh is a byte-preserving no-op and
	# merge_info never adds the new keys.
	var base_save := "{\"format_version\":1,\"seed\":7}"
	var base_info_text := JSON.stringify({"version": 1, "population": 10, "age_days": 2})
	_check(_write_text(SaveSlots.slot_path(unit_root, 1), base_save), "base.save")
	_check(_write_text(SaveSlots.info_path(unit_root, 1), base_info_text), "base.info")
	var base_save_before := _bytes(SaveSlots.slot_path(unit_root, 1))
	var base_info_before := _bytes(SaveSlots.info_path(unit_root, 1))
	base_ok = _check(
		SaveSlots.read_save_content_pack(SaveSlots.slot_path(unit_root, 1)).is_empty(),
		"base.header_empty"
	) and base_ok
	base_ok = _check(SaveSlots.refresh_info_content_pack(unit_root, 1), "base.refresh_ok") and base_ok
	base_ok = _check(
		_bytes(SaveSlots.info_path(unit_root, 1)) == base_info_before
			and not _has_pack_keys(SaveSlots.read_info_raw(unit_root, 1))
			and _bytes(SaveSlots.slot_path(unit_root, 1)) == base_save_before
			and not FileAccess.file_exists(SaveSlots.info_path(unit_root, 1) + ".tmp"),
		"base.bytes_unchanged"
	) and base_ok
	base_ok = _check(
		SaveSlots.merge_info(unit_root, 1, {})
			and _bytes(SaveSlots.info_path(unit_root, 1)) == base_info_before
			and _bytes(SaveSlots.slot_path(unit_root, 1)) == base_save_before,
		"base.merge_empty_bytes_unchanged"
	) and base_ok
	base_ok = _check(
		SaveSlots.merge_info(unit_root, 1, {"population": 11}),
		"base.merge_ok"
	) and base_ok
	base_ok = _check(
		not _has_pack_keys(SaveSlots.read_info_raw(unit_root, 1))
			and int(SaveSlots.read_info_raw(unit_root, 1).get("population", -1)) == 11
			and int(SaveSlots.read_info_raw(unit_root, 1).get("age_days", -1)) == 2
			and _bytes(SaveSlots.slot_path(unit_root, 1)) == base_save_before,
		"base.merged_no_keys"
	) and base_ok

	# Bridge D-034 v2 header: pack_id + pack_checksum (no pack_version member).
	var bridge_save := (
		"{\"format_version\":2,\"seed\":7,\"content\":{\"format_version\":1,"
		+ "\"pack_id\":\"example:copper_age\","
		+ "\"pack_checksum\":\"ad4c645869a411ed\","
		+ "\"registry_checksum\":\"330a538d07805b50\"}}"
	)
	_check(_write_text(SaveSlots.slot_path(unit_root, 2), bridge_save), "bridge.save")
	_check(_write_text(
		SaveSlots.info_path(unit_root, 2),
		JSON.stringify({"version": 1, "population": 20, "age_days": 3, "future": "keep"})
	), "bridge.info")
	var bridge_save_before := _bytes(SaveSlots.slot_path(unit_root, 2))
	var bridge_identity := SaveSlots.read_save_content_pack(SaveSlots.slot_path(unit_root, 2))
	live_ok = _check(
		str(bridge_identity.get(SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == "example:copper_age"
			and not bridge_identity.has(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY)
			and str(bridge_identity.get(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY, ""))
				== "ad4c645869a411ed",
		"bridge.identity"
	) and live_ok
	live_ok = _check(
		SaveSlots.refresh_info_content_pack(unit_root, 2), "bridge.refresh"
	) and live_ok
	var bridge_raw := SaveSlots.read_info_raw(unit_root, 2)
	live_ok = _check(
		str(bridge_raw.get(SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == "example:copper_age"
			and str(bridge_raw.get(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY, ""))
				== "ad4c645869a411ed"
			and not bridge_raw.has(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY)
			and int(bridge_raw.get("population", -1)) == 20
			and str(bridge_raw.get("future", "")) == "keep"
			and _bytes(SaveSlots.slot_path(unit_root, 2)) == bridge_save_before
			and not FileAccess.file_exists(SaveSlots.info_path(unit_root, 2) + ".tmp"),
		"bridge.sidecar"
	) and live_ok
	var bridge_info_after := _bytes(SaveSlots.info_path(unit_root, 2))
	live_ok = _check(
		SaveSlots.refresh_info_content_pack(unit_root, 2)
			and _bytes(SaveSlots.info_path(unit_root, 2)) == bridge_info_after,
		"bridge.idempotent"
	) and live_ok
	checksum_ok = _check(
		str(SaveSlots.read_info(unit_root, 2).get(
			SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY, "")) == "ad4c645869a411ed",
		"bridge.read_checksum"
	) and checksum_ok

	# Server v3-style header: id + version + documents checksum; merge_info and
	# thumbnail pose preserve the identity and unknown fields.
	var server_save := (
		"{\"format_version\":3,\"seed\":7,\"content\":{\"pack_id\":\"%s\","
		+ "\"pack_version\":\"%s\",\"documents_checksum\":\"%s\"}}"
	) % [PACK_ID, PACK_VERSION, PACK_CHECKSUM]
	_check(_write_text(SaveSlots.slot_path(unit_root, 3), server_save), "server.save")
	_check(_write_text(
		SaveSlots.info_path(unit_root, 3),
		JSON.stringify({"version": 1, "future": {"kept": true}})
	), "server.info")
	var server_save_before := _bytes(SaveSlots.slot_path(unit_root, 3))
	version_ok = _check(
		SaveSlots.merge_info(unit_root, 3, {
			"population": 30, "age_days": 4, "updated_unix": 123,
		}),
		"server.merge"
	) and version_ok
	var server_raw := SaveSlots.read_info_raw(unit_root, 3)
	version_ok = _check(
		str(server_raw.get(SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == PACK_ID
			and str(server_raw.get(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY, "")) == PACK_VERSION
			and str(server_raw.get(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY, "")) == PACK_CHECKSUM
			and server_raw.get("future", {}) == {"kept": true}
			and int(server_raw.get("population", -1)) == 30,
		"server.sidecar"
	) and version_ok
	version_ok = _check(
		SaveSlots.record_thumbnail_pose(unit_root, 3, {
			"mode": "mayor", "position": [1.0, 2.0, 3.0],
			"rotation": [0.0, 0.5, 0.0], "fov": 60.0,
		}),
		"server.pose"
	) and version_ok
	var server_raw_pose := SaveSlots.read_info_raw(unit_root, 3)
	version_ok = _check(
		str(server_raw_pose.get(SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == PACK_ID
			and str(server_raw_pose.get(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY, "")) == PACK_VERSION
			and str(server_raw_pose.get(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY, "")) == PACK_CHECKSUM
			and server_raw_pose.get("future", {}) == {"kept": true}
			and typeof(server_raw_pose.get("thumbnail_pose", null)) == TYPE_DICTIONARY
			and _bytes(SaveSlots.slot_path(unit_root, 3)) == server_save_before,
		"server.pose_preserves_pack"
	) and version_ok
	var server_info := SaveSlots.read_info(unit_root, 3)
	version_ok = _check(
		str(server_info.get(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY, "")) == PACK_VERSION
			and str(server_info.get(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY, "")) == PACK_CHECKSUM,
		"server.read_fields"
	) and version_ok

	# Omitted optional fields and malformed/oversized inputs.
	var edge_root := root.path_join("edge")
	DirAccess.make_dir_recursive_absolute(edge_root.path_join(SaveSlots.SLOT_DIR))
	_write_text(
		SaveSlots.slot_path(edge_root, 1),
		JSON.stringify({"format_version":2, "content": {"pack_id": "solo:pack"}}),
	)
	_write_text(SaveSlots.info_path(edge_root, 1), JSON.stringify({"population": 1}))
	omit_ok = _check(
		SaveSlots.refresh_info_content_pack(edge_root, 1), "omit.refresh"
	) and omit_ok
	var omit_raw := SaveSlots.read_info_raw(edge_root, 1)
	omit_ok = _check(
		str(omit_raw.get(SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == "solo:pack"
			and not omit_raw.has(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY)
			and not omit_raw.has(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY),
		"omit.optional_keys_absent"
	) and omit_ok
	_write_text(
		SaveSlots.slot_path(edge_root, 2),
		JSON.stringify({
			"format_version": 3,
			"content": {
				"pack_id": "valid:pack", "pack_version": 42,
				"documents_checksum": ["bad"],
			},
		}),
	)
	_write_text(SaveSlots.info_path(edge_root, 2), "{not json")
	omit_ok = _check(
		SaveSlots.refresh_info_content_pack(edge_root, 2)
			and str(SaveSlots.read_info_raw(edge_root, 2).get(
				SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == "valid:pack"
			and not SaveSlots.read_info_raw(edge_root, 2).has(
				SaveSlots.INFO_CONTENT_PACK_VERSION_KEY)
			and not SaveSlots.read_info_raw(edge_root, 2).has(
				SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY),
		"omit.invalid_optional_dropped"
	) and omit_ok
	# A stale sidecar beside a base-only/invalid save loses its keys.
	_write_text(SaveSlots.slot_path(edge_root, 3), "{\"format_version\":1}")
	_write_text(
		SaveSlots.info_path(edge_root, 3),
		JSON.stringify({
			"population": 2,
			"content_pack_id": "stale:pack",
			"content_pack_version": "9.9.9",
			"content_pack_checksum": "deadbeef",
		}),
	)
	invalid_ok = _check(
		SaveSlots.refresh_info_content_pack(edge_root, 3), "invalid.stale_refresh"
	) and invalid_ok
	invalid_ok = _check(
		not _has_pack_keys(SaveSlots.read_info_raw(edge_root, 3))
			and int(SaveSlots.read_info_raw(edge_root, 3).get("population", -1)) == 2
			and SaveSlots.read_info(edge_root, 3).get(
				SaveSlots.INFO_CONTENT_PACK_ID_KEY, "") == "",
		"invalid.stale_cleared"
	) and invalid_ok
	# Malformed/oversized save header and wrong-typed sidecar values.
	_write_text(SaveSlots.slot_path(edge_root, 1), "{not json")
	invalid_ok = _check(
		SaveSlots.read_save_content_pack(SaveSlots.slot_path(edge_root, 1)).is_empty(),
		"invalid.malformed_header"
	) and invalid_ok
	_write_text(
		SaveSlots.info_path(edge_root, 1),
		JSON.stringify({
			"content_pack_id": "base",
			"content_pack_version": "1.0.0",
			"content_pack_checksum": "abc",
		}),
	)
	invalid_ok = _check(
		SaveSlots.read_info(edge_root, 1).is_empty(),
		"invalid.base_sidecar_rejected"
	) and invalid_ok
	_write_text(
		SaveSlots.info_path(edge_root, 1),
		JSON.stringify({
			"content_pack_id": "valid:pack",
			"content_pack_version": 5,
			"content_pack_checksum": "bad space",
		}),
	)
	var partial_info := SaveSlots.read_info(edge_root, 1)
	invalid_ok = _check(
		str(partial_info.get(SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == "valid:pack"
			and not partial_info.has(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY)
			and not partial_info.has(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY),
		"invalid.sidecar_wrong_types"
	) and invalid_ok
	_write_text(
		SaveSlots.info_path(edge_root, 1),
		JSON.stringify({
			"content_pack_id": "bad\nid",
			"content_pack_version": "1.0.0",
		}),
	)
	invalid_ok = _check(
		SaveSlots.read_info(edge_root, 1).is_empty(),
		"invalid.sidecar_control_rejected"
	) and invalid_ok
	var oversize_save := "{\"format_version\":1,\"pad\":\"" + "x".repeat(
		SaveSlots.SAVE_PARSE_LIMIT) + "\"}"
	_write_text(SaveSlots.slot_path(edge_root, 2), oversize_save)
	invalid_ok = _check(
		SaveSlots.read_save_content_pack(SaveSlots.slot_path(edge_root, 2)).is_empty(),
		"invalid.oversize_header_skipped"
	) and invalid_ok
	# Oversized legacy info sidecar remains ignored.
	_write_text(
		SaveSlots.info_path(edge_root, 2),
		"{\"content_pack_id\":\"" + "p".repeat(SaveSlots.SLOT_META_LIMIT) + "\"}",
	)
	invalid_ok = _check(
		SaveSlots.read_info(edge_root, 2).is_empty(),
		"invalid.oversize_sidecar_ignored"
	) and invalid_ok
	refresh_ok = _check(
		SaveSlots.refresh_info_content_pack(edge_root, 1)
			and SaveSlots.refresh_info_content_pack(edge_root, 1),
		"refresh.malformed_noop"
	) and refresh_ok

	# --- rename / copy / repair / restore preserve -------------------------
	var preserve_root := root.path_join("preserve")
	DirAccess.make_dir_recursive_absolute(preserve_root.path_join(SaveSlots.SLOT_DIR))
	var live_save := server_save
	_write_text(SaveSlots.slot_path(preserve_root, 1), live_save)
	_write_text(SaveSlots.meta_path(preserve_root, 1), JSON.stringify({"name": "Harbor"}))
	_write_text(SaveSlots.info_path(preserve_root, 1), JSON.stringify({
		"version": 1, "population": 100, "age_days": 5,
		"content_pack_id": PACK_ID, "content_pack_version": PACK_VERSION,
		"content_pack_checksum": PACK_CHECKSUM,
		"future": {"kept": true},
	}))
	# Also write a live save through merge_info, then copy/repair.
	_check(SaveSlots.merge_info(preserve_root, 1, {"population": 101}), "preserve.merge")
	var preserve_save_bytes := _bytes(SaveSlots.slot_path(preserve_root, 1))
	var preserve_info_bytes := _bytes(SaveSlots.info_path(preserve_root, 1))
	copy_ok = _check(
		SaveSlots.write_meta(preserve_root, 1, "Renamed")
			and _bytes(SaveSlots.info_path(preserve_root, 1)) == preserve_info_bytes
			and _bytes(SaveSlots.slot_path(preserve_root, 1)) == preserve_save_bytes,
		"copy.rename_preserves"
	) and copy_ok
	copy_ok = _check(
		SaveSlots.copy_slot_artifacts(preserve_root, 1, 2)
			and _bytes(SaveSlots.info_path(preserve_root, 2)) == preserve_info_bytes
			and _bytes(SaveSlots.slot_path(preserve_root, 2)) == preserve_save_bytes
			and str(SaveSlots.read_info(preserve_root, 2).get(
				SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == PACK_ID,
		"copy.artifacts_preserve"
	) and copy_ok
	var repair1 := SaveSlots.repair_previews(preserve_root)
	repair_ok = _check(
		int(repair1.get("repaired", -1)) == 2
			and _bytes(SaveSlots.info_path(preserve_root, 1)) == preserve_info_bytes
			and _bytes(SaveSlots.info_path(preserve_root, 2)) == preserve_info_bytes
			and _bytes(SaveSlots.slot_path(preserve_root, 1)) == preserve_save_bytes
			and _bytes(SaveSlots.slot_path(preserve_root, 2)) == preserve_save_bytes,
		"repair.preserve"
	) and repair_ok
	# Corrupt slot 3 with a live backup and matching pack sidecar. Restore must
	# copy the backup and leave the sidecar bytes untouched.
	var backup_save := (
		"{\"format_version\":3,\"seed\":9,\"content\":{\"pack_id\":\"%s\","
		+ "\"pack_version\":\"%s\",\"documents_checksum\":\"%s\"}}"
	) % [PACK_ID, PACK_VERSION, PACK_CHECKSUM]
	_write_text(SaveSlots.slot_path(preserve_root, 3), "{not json")
	_write_text(SaveSlots.slot_path(preserve_root, 3) + ".bak", backup_save)
	_write_text(SaveSlots.info_path(preserve_root, 3), JSON.stringify({
		"version": 1, "population": 7,
		"content_pack_id": PACK_ID, "content_pack_version": PACK_VERSION,
		"content_pack_checksum": PACK_CHECKSUM,
	}))
	var restore_info_bytes := _bytes(SaveSlots.info_path(preserve_root, 3))
	var restore_menu = MainMenuScene.instantiate()
	restore_menu._slot_root = preserve_root
	restore_menu._settings_path = preserve_root.path_join("settings.cfg")
	add_child(restore_menu)
	await get_tree().process_frame
	restore_menu._recover_target = {
		"slot": 3,
		"path": SaveSlots.slot_path(preserve_root, 3),
		"backup": SaveSlots.slot_path(preserve_root, 3) + ".bak",
	}
	restore_ok = _check(restore_menu._restore_backup(), "restore.ok") and restore_ok
	restore_ok = _check(
		_bytes(SaveSlots.slot_path(preserve_root, 3)) == backup_save.to_utf8_buffer()
			and _bytes(SaveSlots.info_path(preserve_root, 3)) == restore_info_bytes
			and str(SaveSlots.read_info(preserve_root, 3).get(
				SaveSlots.INFO_CONTENT_PACK_ID_KEY, "")) == PACK_ID,
		"restore.preserve"
	) and restore_ok
	restore_menu.queue_free()
	await get_tree().process_frame

	# --- main-menu picker detail / export / i18n / readonly ----------------
	var ui_root := root.path_join("ui")
	DirAccess.make_dir_recursive_absolute(ui_root.path_join(SaveSlots.SLOT_DIR))
	var ui_save_live := server_save
	var ui_save_base := "{\"format_version\":1,\"seed\":5}"
	# Slot 3's save header carries a live pack, but its sidecar deliberately
	# omits the pack keys: the badge must stay `—` (sidecar-only source).
	var ui_save_sidecar_absent := bridge_save
	_check(_write_text(SaveSlots.slot_path(ui_root, 1), ui_save_live), "ui.save1")
	_check(_write_text(SaveSlots.meta_path(ui_root, 1), JSON.stringify({"name": "Harbor"})), "ui.meta1")
	_check(_write_text(
		SaveSlots.info_path(ui_root, 1),
		JSON.stringify({
			"version": 1, "population": 1234, "age_days": 12,
			"city_age": "industrial", "city_tier": 3,
			"completed_buildings": 42, "placement_count": 45,
			"content_pack_id": PACK_ID, "content_pack_version": PACK_VERSION,
			"content_pack_checksum": PACK_CHECKSUM,
		})
	), "ui.info1")
	_check(_write_text(SaveSlots.slot_path(ui_root, 2), ui_save_base), "ui.save2")
	_check(_write_text(SaveSlots.meta_path(ui_root, 2), JSON.stringify({"name": "Base"})), "ui.meta2")
	_check(_write_text(
		SaveSlots.info_path(ui_root, 2),
		JSON.stringify({"version": 1, "population": 55, "age_days": 7})
	), "ui.info2")
	_check(_write_text(SaveSlots.slot_path(ui_root, 3), ui_save_sidecar_absent), "ui.save3")
	_check(_write_text(SaveSlots.meta_path(ui_root, 3), JSON.stringify({"name": "Hidden"})), "ui.meta3")
	_check(_write_text(
		SaveSlots.info_path(ui_root, 3),
		JSON.stringify({"version": 1, "population": 9, "age_days": 1})
	), "ui.info3")
	var ui_save_hashes := {}
	for slot in range(1, SaveSlots.SLOT_COUNT + 1):
		ui_save_hashes[slot] = SaveSlots._sha256(SaveSlots.slot_path(ui_root, slot))
	var ui_snapshot_before := _slot_snapshot(ui_root)
	var ui_listing_before := _slots_dir_listing(ui_root)

	var menu = MainMenuScene.instantiate()
	menu._slot_root = ui_root
	menu._settings_path = ui_root.path_join("settings.cfg")
	add_child(menu)
	await get_tree().process_frame
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	menu._open_slot_picker()
	await get_tree().process_frame

	var en_badge := "Pack %s %s" % [PACK_ID, PACK_VERSION]
	var state1: Dictionary = menu._slot_state(1)
	var state2: Dictionary = menu._slot_state(2)
	var state3: Dictionary = menu._slot_state(3)
	picker_ok = _check(
		str(state1.get("content_pack_id", "")) == PACK_ID
			and str(state1.get("content_pack_version", "")) == PACK_VERSION
			and str(state1.get("content_pack_checksum", "")) == PACK_CHECKSUM
			and str(state2.get("content_pack_id", "")) == ""
			and str(state3.get("content_pack_id", "")) == "",
		"picker.state_sidecar_only"
	) and picker_ok
	picker_ok = _check(
		menu._slot_pack_badge_text(state1) == en_badge
			and menu._slot_pack_badge_text(state2) == MISSING_FIELD
			and menu._slot_pack_badge_text(state3) == MISSING_FIELD,
		"picker.badge_helper"
	) and picker_ok
	var card1: Button = menu._slot_buttons.get(1)
	var card2: Button = menu._slot_buttons.get(2)
	var card3: Button = menu._slot_buttons.get(3)
	picker_ok = _check(
		card1 != null and card2 != null and card3 != null
			and card1.text.contains(en_badge)
			and card1.text.contains("· %s ·" % en_badge)
			and not card2.text.contains("Pack ")
			and not card3.text.contains("Pack ")
			and menu._slot_detail_text(state2).contains("· %s ·" % MISSING_FIELD)
			and menu._slot_detail_text(state3).contains("· %s ·" % MISSING_FIELD),
		"picker.row_detail"
	) and picker_ok
	a11y_ok = _check(
		card1.accessibility_description.contains(en_badge)
			and _a11y_bounded(card1)
			and card2.accessibility_description.contains(MISSING_FIELD)
			and _a11y_bounded(card2)
			and _a11y_bounded(card3),
		"picker.a11y_badge"
	) and a11y_ok

	# Search matches the detail (including the sidecar badge) without filtering
	# the export model.
	menu._on_slot_search_changed("copper")
	picker_ok = _check(
		menu._slot_entries.size() == 1
			and int(menu._slot_entries[0]["slot"]) == 1
			and menu._slot_all_entries.size() == 3,
		"picker.search_pack"
	) and picker_ok
	menu._on_slot_search_changed("")

	export_ok = _check(
		str(menu.export_columns()[COL_PACK]) == "Pack",
		"export.en_column"
	) and export_ok
	var rows: Array = menu.export_rows()
	export_ok = _check(
		rows.size() == 3
			and rows[0].size() == menu.export_columns().size()
			and str((rows[0] as Array)[COL_PACK]) == en_badge
			and str((rows[1] as Array)[COL_PACK]) == MISSING_FIELD
			and str((rows[2] as Array)[COL_PACK]) == MISSING_FIELD,
		"export.pack_cells"
	) and export_ok
	missing_ok = _check(
		str((rows[0] as Array)[COL_PACK + 1]).is_empty()
			and str((rows[1] as Array)[COL_PACK + 1]).contains("pack unavailable")
			and str((rows[2] as Array)[COL_PACK + 1]).contains("pack unavailable"),
		"missing.pack_reason"
	) and missing_ok
	var export_text_en: String = menu.export_text()
	export_ok = _check(
		export_text_en.contains("\t%s\t" % en_badge)
			and export_text_en.contains("\tPack\tMissing\n")
			and not export_text_en.contains("!base."),
		"export.text_badge"
	) and export_ok

	# DE localization of the badge/column/missing reason/a11y.
	menu._i18n.set_locale("de")
	menu._refresh_slots_locale()
	await get_tree().process_frame
	var de_badge := "Paket %s %s" % [PACK_ID, PACK_VERSION]
	var de_rows: Array = menu.export_rows()
	i18n_ok = _check(
		str(menu.export_columns()[COL_PACK]) == "Paket"
			and str((de_rows[0] as Array)[COL_PACK]) == de_badge
			and str((de_rows[1] as Array)[COL_PACK]) == MISSING_FIELD
			and str((de_rows[1] as Array)[COL_PACK + 1]).contains("Paket nicht verfügbar")
			and str(menu._slot_buttons[1].text).contains(de_badge)
			and str(menu._slot_buttons[1].text).contains("Paket")
			and str(menu._slot_buttons[1].accessibility_description).contains(de_badge)
			and not str(menu._slot_buttons[1].text).contains("!base.")
			and not str(menu._slot_buttons[1].accessibility_description).contains("!base.")
			and str(menu._slot_buttons[1].accessibility_description).length() <= A11Y_DESC_LIMIT,
		"i18n.de_badge"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in [
		"base.ui.menu.slots.pack_badge",
		"base.ui.menu.slots.pack_badge_no_version",
		"base.ui.menu.slots.export.column.pack",
		"base.ui.menu.slots.export.missing.pack",
	]:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!")
				and raw_en != raw_de
				and _placeholders(raw_en) == _placeholders(raw_de),
			"i18n.key_%s" % key
		) and i18n_ok
	# Versionless badge path uses the dedicated localized string.
	i18n_ok = _check(
		menu._i18n.t("base.ui.menu.slots.pack_badge_no_version", {"pack": "solo:pack"})
			== "Paket solo:pack"
			and str(en_table.raw("base.ui.menu.slots.pack_badge_no_version", "en"))
				== "Pack {pack}"
			and str(de_table.raw("base.ui.menu.slots.pack_badge_no_version", "de"))
				== "Paket {pack}",
		"i18n.versionless"
	) and i18n_ok

	# Pseudo-expanded labels/columns/status stay bounded and leak no keys.
	menu._i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.menu.slots."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	menu._i18n.set_override_table(pseudo_table)
	menu._refresh_slots_locale()
	await get_tree().process_frame
	var pseudo_badge: String = menu._slot_pack_badge_text(menu._slot_state(1))
	var pseudo_rows: Array = menu.export_rows()
	pseudo_ok = _check(
		pseudo_badge.contains("«")
			and str((pseudo_rows[0] as Array)[COL_PACK]) == pseudo_badge
			and str(menu.export_columns()[COL_PACK]).contains("«")
			and not pseudo_badge.contains("!base.")
			and not str(menu.export_columns()[COL_PACK]).contains("!base.")
			and not str(menu._slot_buttons[1].text).contains("!base.")
			and not str(menu._slot_buttons[1].accessibility_description).contains("!base."),
		"pseudo.badge"
	) and pseudo_ok
	pseudo_ok = _check(
		_a11y_bounded(menu._slot_buttons[1])
			and str(menu._slot_buttons[1].accessibility_description).length() <= A11Y_DESC_LIMIT,
		"pseudo.a11y_bounded"
	) and pseudo_ok
	menu._i18n.set_override_table({})
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	await get_tree().process_frame

	# Read-only: picker/detail/export never wrote a save, sidecar, or preview.
	var ui_snapshot_after := _slot_snapshot(ui_root)
	var ui_listing_after := _slots_dir_listing(ui_root)
	var saves_unchanged := true
	for slot in range(1, SaveSlots.SLOT_COUNT + 1):
		if SaveSlots._sha256(SaveSlots.slot_path(ui_root, slot)) != str(ui_save_hashes[slot]):
			saves_unchanged = false
	readonly_ok = _check(
		ui_snapshot_after == ui_snapshot_before
			and ui_listing_after == ui_listing_before
			and saves_unchanged,
		"readonly.unchanged"
	) and readonly_ok
	menu._close_slot_picker()
	menu.queue_free()
	await get_tree().process_frame

	_remove_tree(root)

	var flags := {
		"base": base_ok, "live": live_ok, "version": version_ok,
		"checksum": checksum_ok, "omit": omit_ok, "refresh": refresh_ok,
		"invalid": invalid_ok, "copy": copy_ok, "repair": repair_ok,
		"restore": restore_ok, "picker": picker_ok, "missing": missing_ok,
		"export": export_ok, "i18n": i18n_ok, "pseudo": pseudo_ok,
		"a11y": a11y_ok, "readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"SAVE_PACK_BADGE status=ok checks=%d base=1 live=1 version=1 checksum=1 omit=1 refresh=1 invalid=1 copy=1 repair=1 restore=1 picker=1 missing=1 export=1 i18n=1 pseudo=1 a11y=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("SAVE_PACK_BADGE_FAIL %s" % failure)
	print("SAVE_PACK_BADGE status=error checks=%d" % _checks)
	get_tree().quit(1)
