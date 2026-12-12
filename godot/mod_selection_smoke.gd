extends Node

## Headless contract for the local single-player pack selection (docs/101).
##
## Drives the real `mod_manager.tscn` with a two-pack fixture and an isolated
## `mods.cfg`, then exercises:
##
## - toggling one row off and filtering it from the applied set;
## - saving, and reloading a fresh panel from the same file;
## - ignoring an unknown id with a warning line;
## - Reset to all;
## - refusing a saved world whose D-034 pack is now disabled, through the
##   existing content-mismatch overlay;
## - the multiplayer server-authority copy.
##
## Prints exactly one marker:
##   MOD_SELECTION status=ok checks=<n> toggle=1 persist=1 apply=1 reset=1 mismatch=1 deny=1

const ModSelection = preload("res://mod_selection.gd")
const ModManagerScene = preload("res://mod_manager.tscn")

const DEFAULT_CONFIG := "user://mod_selection_smoke/mods.cfg"
const DEFAULT_FIXTURE := "res://tests/mod_manager/packs.json"

var _cfg := DEFAULT_CONFIG
var _fixture := DEFAULT_FIXTURE
var _checks := 0
var _failures: PackedStringArray = []

var _toggle_ok := false
var _persist_ok := false
var _apply_ok := false
var _reset_ok := false
var _mismatch_ok := false
var _deny_ok := false


func _ready() -> void:
	_parse_args()
	_clean_config()
	_run()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--mods-cfg" and index + 1 < args.size():
			index += 1
			_cfg = args[index]
		elif arg == "--mods-json" and index + 1 < args.size():
			index += 1
			_fixture = args[index]
		index += 1


func _clean_config() -> void:
	var absolute := ProjectSettings.globalize_path(_cfg)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)
	var parent := absolute.get_base_dir()
	if not DirAccess.dir_exists_absolute(parent):
		DirAccess.make_dir_recursive_absolute(parent)


func _run() -> void:
	# Pure helper unit tests first (no panel state).
	_check(ModSelection.parse_ids(" b, a ,b,, ") == ["b", "a"], "parse_trim_dedupe")
	var cleaned: Dictionary = ModSelection.sanitize(["x", "a"], ["a", "b"])
	_check(cleaned["enabled"] == ["a"], "sanitize_known")
	_check(cleaned["unknown"] == ["x"], "sanitize_unknown")
	var base_match: Dictionary = ModSelection.compare_identity(null, ["copper:age"], 1)
	_check(bool(base_match["match"]), "base_identity_match")
	var direct: Dictionary = ModSelection.compare_identity(
		{
			"format_version": 1,
			"pack_id": "example:copper_age",
			"pack_checksum": "ad4c645869a411ed",
			"registry_checksum": "330a538d07805b50",
		},
		["copper:age"],
		2
	)
	_check(not bool(direct["match"]), "direct_mismatch")
	_check(direct["code"] == "content_pack_missing", "direct_code")
	_check(direct["missing"] == ["example:copper_age"], "direct_missing")
	_check(direct["extra"] == ["copper:age"], "direct_extra")

	var panel = _make_panel()
	_check(panel.enabled_ids() == ["copper:age", "example:copper_age"], "missing_all")
	_check(panel.applied_order() == ["copper:age", "example:copper_age"], "missing_all_applied")

	# toggle=1, apply=1: one row off removes it from the applied set.
	var toggled: bool = panel.set_pack_enabled("example:copper_age", false)
	_check(toggled, "toggle_api")
	_check(not panel.is_pack_enabled("example:copper_age"), "toggle_state")
	_check(panel.applied_order() == ["copper:age"], "toggle_applied")
	_toggle_ok = toggled and panel.applied_order() == ["copper:age"]
	_apply_ok = _toggle_ok

	# persist=1: save, then a fresh panel reads the same choice.
	_check(panel.save_selection(), "save_ok")
	_check(FileAccess.file_exists(ProjectSettings.globalize_path(_cfg)), "save_file")
	_check(_stored_value() == "copper:age", "save_value")
	var reloaded = _make_panel()
	_check(reloaded.enabled_ids() == ["copper:age"], "persist_enabled")
	_check(reloaded.applied_order() == ["copper:age"], "persist_applied")
	_persist_ok = reloaded.enabled_ids() == ["copper:age"]
	_free_panel(reloaded)

	# unknown ids are ignored with a warning line, never a crash.
	_write_config("ghost:pack,copper:age")
	var unknown_panel = _make_panel()
	_check(unknown_panel.enabled_ids() == ["copper:age"], "unknown_ignored")
	_check(_has_warning(unknown_panel, "ghost:pack"), "unknown_warning")

	# reset=1: Reset to all re-enables both and writes the file.
	_check(unknown_panel.reset_selection(), "reset_ok")
	_check(unknown_panel.applied_order() == ["copper:age", "example:copper_age"], "reset_applied")
	_check(_stored_value() == "copper:age,example:copper_age", "reset_persisted")
	_reset_ok = (
		unknown_panel.applied_order() == ["copper:age", "example:copper_age"]
		and _stored_value() == "copper:age,example:copper_age"
	)

	# mismatch=1: a world saved with example:copper_age is refused once disabled.
	_write_world()
	unknown_panel.set_pack_enabled("example:copper_age", false)
	var world_path := _world_path()
	var refusal: Dictionary = unknown_panel.check_world_save(world_path)
	_check(not bool(refusal["match"]), "mismatch_refused")
	_check(refusal["code"] == "content_pack_missing", "mismatch_code")
	_check(refusal["missing"] == ["example:copper_age"], "mismatch_missing")
	_check(refusal["extra"] == ["copper:age"], "mismatch_extra")
	var overlay: Node = unknown_panel.get_node_or_null("ContentMismatch")
	_check(overlay != null, "mismatch_overlay")
	if overlay != null:
		var snap: Dictionary = overlay.snapshot()
		_check(bool(snap["visible"]), "mismatch_visible")
		_check(str(snap["code"]) == "content_pack_missing", "mismatch_overlay_code")
		_check(str(snap["message"]).contains("example:copper_age"), "mismatch_overlay_missing")
		_check(str(snap["message"]).contains("copper:age"), "mismatch_overlay_extra")
	_mismatch_ok = (
		not bool(refusal["match"])
		and refusal["code"] == "content_pack_missing"
		and refusal["missing"] == ["example:copper_age"]
		and overlay != null
		and bool(overlay.snapshot()["visible"])
	)

	# deny=1: multiplayer copy still states server authority.
	var footer := str(unknown_panel.accessibility_snapshot()["entries"]["footer"]["description"])
	_check(footer.to_lower().contains("server"), "deny_server")
	_check(footer.to_lower().contains("authoritative"), "deny_authoritative")
	_check(footer.to_lower().contains("multiplayer"), "deny_multiplayer")
	_deny_ok = (
		footer.to_lower().contains("server")
		and footer.to_lower().contains("authoritative")
		and footer.to_lower().contains("multiplayer")
	)

	_free_panel(unknown_panel)
	_free_panel(panel)

	var status := "ok" if _failures.is_empty() else "failed"
	var marker := (
		"MOD_SELECTION status=%s checks=%d toggle=%d persist=%d apply=%d reset=%d mismatch=%d deny=%d"
		% [
			status,
			_checks,
			int(_toggle_ok),
			int(_persist_ok),
			int(_apply_ok),
			int(_reset_ok),
			int(_mismatch_ok),
			int(_deny_ok),
		]
	)
	print(marker)
	if not _failures.is_empty():
		push_error("mod selection smoke failed: " + ",".join(_failures))
		get_tree().quit(1)
		return
	get_tree().quit(0)


func _make_panel():
	var panel = ModManagerScene.instantiate()
	panel.configure(true, _cfg)
	add_child(panel)
	return panel


func _free_panel(panel) -> void:
	if panel != null and is_instance_valid(panel):
		panel.free()


func _stored_value() -> String:
	var config := ConfigFile.new()
	if config.load(ProjectSettings.globalize_path(_cfg)) != OK:
		return ""
	return str(config.get_value("packs", "enabled", ""))


func _write_config(value: String) -> void:
	var config := ConfigFile.new()
	config.set_value("packs", "enabled", value)
	config.save(ProjectSettings.globalize_path(_cfg))


func _world_path() -> String:
	return ProjectSettings.globalize_path(_cfg).get_base_dir().path_join("world.json")


func _write_world() -> void:
	var save := {
		"format_version": 2,
		"seed": 2026,
		"next_id": 1,
		"placements": [],
		"content": {
			"format_version": 1,
			"pack_id": "example:copper_age",
			"pack_checksum": "ad4c645869a411ed",
			"registry_checksum": "330a538d07805b50",
		},
	}
	var absolute := _world_path()
	var file := FileAccess.open(absolute, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(save))
	file.close()


func _has_warning(panel, needle: String) -> bool:
	var rows: Array = panel.accessibility_snapshot()["error_rows"]
	for row in rows:
		if str(row).contains(needle):
			return true
	return false


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		return
	_failures.append(label)
	print("MOD_SELECTION_FAIL %s" % label)
