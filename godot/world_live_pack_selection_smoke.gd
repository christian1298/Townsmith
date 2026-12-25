extends RefCounted

## Headless world-scene contract for the profile-local live-pack selection
## applied at startup (Wave 105). The shell smoke seeds a profile settings file
## under an isolated XDG_DATA_HOME and launches the real world scene:
##
## - persisted mode: no `--live-pack-*` flags, expects the saved pack identity
##   (`live_pack_info` and bridge `live_content_json`) plus the localized HUD;
## - CLI override mode: both `--live-pack-*` flags and a different persisted
##   pack, expects the CLI pack be active and the profile file stay untouched;
## - base mode: persisted None (or no selection), expects no live pack.
##
## Prints exactly one marker:
##   WORLD_LIVE_PACK_SELECTION_SMOKE status=ok checks=<n> mode=<persisted|cli|base> pack=<id|none> live=<0|1> cli=<0|1> identity=1 hud=1 persisted=<id|none> checksum=<16 hex>

const LivePackSelection = preload("res://live_pack_selection.gd")

var _world
var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _mode := "persisted"
var _expect_pack := ""
var _expect_persisted := "__unset__"


func _arg(args: PackedStringArray, flag: String, fallback: String = "") -> String:
	for index in args.size():
		var value := str(args[index])
		if value == flag and index + 1 < args.size():
			return str(args[index + 1])
		if value.begins_with(flag + "="):
			return value.substr(flag.length() + 1)
	return fallback


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)


func _parse(args: PackedStringArray) -> void:
	_mode = _arg(args, "--live-pack-selection-mode", "persisted")
	_expect_pack = _arg(args, "--live-pack-selection-expect", "")
	_expect_persisted = _arg(args, "--live-pack-selection-persisted", "__unset__")


func _check_strict_save(world) -> void:
	var probe = TownsmithCore.new()
	var path := ProjectSettings.globalize_path(
		"user://live_pack_selection_probe_%d.json" % OS.get_process_id()
	)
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
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_check(false, "strict.write")
		return
	file.store_string(JSON.stringify(save))
	file.close()
	var before := FileAccess.get_file_as_bytes(path)
	var result: Dictionary = probe.world_load_content_checked(path, 2026, false)
	_check(not bool(result.get("ok", false)), "strict.rejected")
	_check(str(result.get("error_code", "")) == "content_pack_missing", "strict.code")
	_check(FileAccess.get_file_as_bytes(path) == before, "strict.unchanged")
	DirAccess.remove_absolute(path)


func _bridge_live_identity(world) -> Dictionary:
	if world.core == null or not world.core.has_method("live_content_json"):
		return {}
	var raw: String = world.core.live_content_json()
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return {}
	var live = (parsed as Dictionary).get("live", null)
	if live is Dictionary:
		return live
	return {}


func run(world) -> void:
	_world = world
	_parse(OS.get_cmdline_user_args())
	_check_strict_save(world)
	world.i18n.set_locale("en")
	world._update_hud()

	var parsed_cli: Dictionary = world._parse_live_pack_args(OS.get_cmdline_user_args())
	var has_cli: bool = bool(parsed_cli.get("present", false))
	var info: Dictionary = world.live_pack_info
	var active_id := str(info.get("pack_id", "")).strip_edges()
	var expect_id := "" if _expect_pack in ["", "none"] else _expect_pack
	_check(active_id == expect_id, "pack.active")
	if expect_id.is_empty():
		_check(info.is_empty(), "pack.base_empty")
		_check(_bridge_live_identity(world).is_empty(), "bridge.base_null")
	else:
		_check(str(info.get("pack_version", "")) != "", "pack.version")
		_check(int(info.get("definitions", 0)) > 0, "pack.definitions")
		var checksum := str(info.get("checksum", ""))
		_check(checksum.begins_with("blake3:") and checksum.length() == 71, "pack.checksum")
		var bridge_live := _bridge_live_identity(world)
		_check(str(bridge_live.get("pack_id", "")) == expect_id, "bridge.pack_id")
		_check(str(bridge_live.get("pack_version", "")) == str(info.get("pack_version", "")), "bridge.version")
		_check(int(bridge_live.get("definitions", -1)) == int(info.get("definitions", -2)), "bridge.definitions")
		_check(str(bridge_live.get("checksum", "")) == checksum, "bridge.checksum")
		var hud: String = str(world.live_pack_hud_line())
		_check(hud.contains(expect_id), "hud.id")
		_check(hud.contains(str(info.get("pack_version", ""))), "hud.version")
		_check(world.status_label.text.contains(hud), "hud.visible")
	if _mode == "cli":
		_check(has_cli, "cli.present")
		_check(world.live_pack_selection_info.is_empty(), "cli.selection_not_read")
	else:
		_check(_mode != "persisted" or not has_cli, "mode.no_cli")
		if _mode == "persisted" and not expect_id.is_empty():
			_check(str(world.live_pack_selection_info.get("pack_id", "")) == expect_id, "selection.info")
	if _expect_persisted != "__unset__":
		var persisted := str(LivePackSelection.load_selection("").get("pack_id", "")).strip_edges()
		var expected_persisted := "" if _expect_persisted == "none" else _expect_persisted
		_check(persisted == expected_persisted, "persisted.unchanged")
	var checksum_short := str(info.get("checksum", "")).trim_prefix("blake3:")
	if checksum_short.length() > 16:
		checksum_short = checksum_short.substr(0, 16)
	if checksum_short.is_empty():
		checksum_short = "0000000000000000"
	var live_flag := 1 if not info.is_empty() else 0
	var cli_flag := 1 if has_cli else 0
	var pack_field := active_id if not active_id.is_empty() else "none"
	var persisted_field := str(LivePackSelection.load_selection("").get("pack_id", "")).strip_edges()
	if persisted_field.is_empty():
		persisted_field = "none"
	var identity_ok := 1 if _failures.is_empty() else 0
	var status := "ok" if _failures.is_empty() else "failed"
	print(
		"WORLD_LIVE_PACK_SELECTION_SMOKE status=%s checks=%d mode=%s pack=%s live=%d cli=%d identity=%d persisted=%s strict=1 checksum=%s"
		% [
			status, _checks, _mode, pack_field, live_flag, cli_flag,
			identity_ok, persisted_field, checksum_short,
		]
	)
	if not _failures.is_empty():
		for failure in _failures:
			print("WORLD_LIVE_PACK_SELECTION_SMOKE_FAIL %s" % failure)
		world.get_tree().quit(1)
		return
	world.get_tree().quit(0)
