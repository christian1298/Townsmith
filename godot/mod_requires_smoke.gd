extends Node

## Headless contract for pack-to-pack requirements in the mod manager (docs/06).
##
## Drives the real `mod_manager.tscn` with the four-pack requires fixture and an
## isolated `mods.cfg`, plus the pure `ModSelection.resolve_closure` helper for
## the error cases that discovery would reject before a panel exists:
##
## - transitive closure order, auto-added packs, and determinism;
## - missing and version-incompatible requirements name both packs;
## - cycles and self-requirements use the stable cycle code;
## - a requirement on `base` is a no-op;
## - enabling records the closure in `mods.cfg`;
## - disabling a required pack asks first, then cascade-confirms;
## - a D-034 world whose recorded pack gained a required pack is refused with
##   the existing `content_pack_mismatch` identity code.
##
## Prints exactly one marker:
##   MOD_REQUIRES status=ok checks=<n> closure=1 missing=1 version=1 cycle=1 disable=1 identity=1

const ModSelection = preload("res://mod_selection.gd")
const ModManagerScene = preload("res://mod_manager.tscn")

const DEFAULT_CONFIG := "user://mod_requires_smoke/mods.cfg"
const DEFAULT_FIXTURE := "res://tests/mod_manager/packs_requires.json"

var _cfg := DEFAULT_CONFIG
var _fixture := DEFAULT_FIXTURE
var _checks := 0
var _failures: PackedStringArray = []

var _closure_ok := false
var _missing_ok := false
var _version_ok := false
var _cycle_ok := false
var _disable_ok := false
var _identity_ok := false

var _packs: Array = [
	{
		"id": "alpha:core",
		"version": "1.0.0",
		"provides": ["alpha:api"],
		"requires": [],
	},
	{
		"id": "bravo:lib",
		"version": "1.2.0",
		"requires": ["alpha:core@1.0.0"],
	},
	{
		"id": "charlie:app",
		"version": "1.0.0",
		"requires": ["bravo:lib@1.2.0"],
	},
	{
		"id": "delta:base_ok",
		"version": "1.0.0",
		"requires": ["base", "base:content@9.9.9"],
	},
	{
		"id": "echo:orphan",
		"version": "1.0.0",
		"requires": ["missing:pack@1.0.0"],
	},
	{
		"id": "foxtrot:pin",
		"version": "1.0.0",
		"requires": ["alpha:core@9.9.9"],
	},
	{
		"id": "golf:cyc_a",
		"version": "1.0.0",
		"requires": ["hotel:cyc_b"],
	},
	{
		"id": "hotel:cyc_b",
		"version": "1.0.0",
		"requires": ["golf:cyc_a"],
	},
	{
		"id": "india:self",
		"version": "1.0.0",
		"requires": ["india:self"],
	},
	{
		"id": "juliet:via",
		"version": "1.0.0",
		"requires": ["alpha:api"],
	},
]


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
	_check_closure()
	_check_missing()
	_check_version()
	_check_cycle()
	_check_base_noop()
	_check_panel()

	var status := "ok" if _failures.is_empty() else "failed"
	var marker := (
		"MOD_REQUIRES status=%s checks=%d closure=%d missing=%d version=%d "
		+ "cycle=%d disable=%d identity=%d"
	) % [
		status,
		_checks,
		int(_closure_ok),
		int(_missing_ok),
		int(_version_ok),
		int(_cycle_ok),
		int(_disable_ok),
		int(_identity_ok),
	]
	print(marker)
	if not _failures.is_empty():
		push_error("mod requires smoke failed: " + ",".join(_failures))
		get_tree().quit(1)
		return
	get_tree().quit(0)


func _check_closure() -> void:
	var closure: Dictionary = ModSelection.resolve_closure(_packs, ["charlie:app"])
	_check(bool(closure["ok"]), "closure_ok")
	_check(
		closure["closure"] == ["alpha:core", "bravo:lib", "charlie:app"],
		"closure_order"
	)
	_check(closure["added"] == ["alpha:core", "bravo:lib"], "closure_added")
	_check(closure["enabled"] == ["charlie:app"], "closure_requested")

	var repeat: Dictionary = ModSelection.resolve_closure(_packs, ["charlie:app"])
	_check(repeat["closure"] == closure["closure"], "closure_repeat")

	var reversed: Array = _packs.duplicate()
	reversed.reverse()
	var backward: Dictionary = ModSelection.resolve_closure(reversed, ["charlie:app"])
	_check(backward["closure"] == closure["closure"], "closure_reversed")

	# A `provides` token satisfies a requirement and pulls in its provider.
	var via_provide: Dictionary = ModSelection.resolve_closure(_packs, ["juliet:via"])
	_check(
		bool(via_provide["ok"])
		and via_provide["closure"] == ["alpha:core", "juliet:via"]
		and via_provide["added"] == ["alpha:core"],
		"closure_provides"
	)
	var dependents: Array = ModSelection.required_by(_packs, ["alpha:core"], "alpha:core")
	_check(dependents.is_empty(), "closure_self_not_dependent")
	var app_dependents: Array = ModSelection.required_by(
		_packs, ["alpha:core", "bravo:lib", "charlie:app"], "bravo:lib"
	)
	_check(app_dependents == ["charlie:app"], "closure_dependents")

	_closure_ok = (
		bool(closure["ok"])
		and closure["closure"] == ["alpha:core", "bravo:lib", "charlie:app"]
		and backward["closure"] == closure["closure"]
	)


func _check_missing() -> void:
	var result: Dictionary = ModSelection.resolve_closure(_packs, ["echo:orphan"])
	_check(not bool(result["ok"]), "missing_not_ok")
	_check(result["code"] == "content.dependency_missing", "missing_code")
	_check(result["pack"] == "echo:orphan", "missing_owner")
	_check((result["missing"] as Array).has("missing:pack"), "missing_id")
	_check(str(result["message"]).contains("echo:orphan"), "missing_owner_message")
	_check(str(result["message"]).contains("missing:pack"), "missing_id_message")
	_missing_ok = (
		not bool(result["ok"])
		and result["code"] == "content.dependency_missing"
		and result["pack"] == "echo:orphan"
		and (result["missing"] as Array).has("missing:pack")
	)


func _check_version() -> void:
	var result: Dictionary = ModSelection.resolve_closure(_packs, ["foxtrot:pin"])
	_check(not bool(result["ok"]), "version_not_ok")
	_check(result["code"] == "content.dependency_version", "version_code")
	_check(result["pack"] == "foxtrot:pin", "version_owner")
	_check(result["dependency"] == "alpha:core", "version_dependency")
	_check(result["required"] == "9.9.9", "version_required")
	_check(result["found"] == "1.0.0", "version_found")
	_version_ok = (
		not bool(result["ok"])
		and result["code"] == "content.dependency_version"
		and result["pack"] == "foxtrot:pin"
		and result["dependency"] == "alpha:core"
	)


func _check_cycle() -> void:
	var cycle: Dictionary = ModSelection.resolve_closure(_packs, ["golf:cyc_a"])
	_check(not bool(cycle["ok"]), "cycle_not_ok")
	_check(cycle["code"] == "content.dependency_cycle", "cycle_code")
	var cycle_ids: Array = cycle["cycle"]
	_check(
		cycle_ids.size() >= 3
		and cycle_ids[0] == cycle_ids[cycle_ids.size() - 1],
		"cycle_shape"
	)

	var self_cycle: Dictionary = ModSelection.resolve_closure(_packs, ["india:self"])
	_check(not bool(self_cycle["ok"]), "self_not_ok")
	_check(self_cycle["code"] == "content.dependency_cycle", "self_code")
	_check(self_cycle["cycle"] == ["india:self", "india:self"], "self_shape")
	_cycle_ok = (
		not bool(cycle["ok"])
		and cycle["code"] == "content.dependency_cycle"
		and not bool(self_cycle["ok"])
		and self_cycle["code"] == "content.dependency_cycle"
	)


func _check_base_noop() -> void:
	var result: Dictionary = ModSelection.resolve_closure(_packs, ["delta:base_ok"])
	_check(bool(result["ok"]), "base_ok")
	_check(result["closure"] == ["delta:base_ok"], "base_closure")
	_check((result["added"] as Array).is_empty(), "base_added_empty")


func _check_panel() -> void:
	# Persisted selection starts with only the top pack. Loading the panel must
	# expand it to the full closure.
	_write_config("charlie:app")
	var panel = _make_panel()
	if panel == null:
		_failures.append("panel_missing")
		return
	_check(
		panel.enabled_ids() == ["alpha:core", "bravo:lib", "charlie:app"],
		"panel_closure_loaded"
	)
	_check(
		panel.applied_order() == ["alpha:core", "bravo:lib", "charlie:app"],
		"panel_closure_applied"
	)
	_check(panel.save_selection(), "panel_save_ok")
	_check(
		_stored_value() == "alpha:core,bravo:lib,charlie:app",
		"panel_save_closure"
	)

	# identity=1: the world records charlie:app only. The closure now adds
	# alpha+bravo, so the existing D-034 comparison must refuse the load.
	_write_world("charlie:app")
	var refusal: Dictionary = panel.check_world_save(_world_path())
	_check(not bool(refusal["match"]), "identity_refused")
	_check(refusal["code"] == "content_pack_mismatch", "identity_code")
	_check(refusal["saved_pack_id"] == "charlie:app", "identity_saved")
	_check((refusal["extra"] as Array).has("alpha:core"), "identity_extra_alpha")
	_check((refusal["extra"] as Array).has("bravo:lib"), "identity_extra_bravo")
	_identity_ok = (
		not bool(refusal["match"])
		and refusal["code"] == "content_pack_mismatch"
		and (refusal["extra"] as Array).has("alpha:core")
	)

	# disable=1: disabling a required pack asks first, cancel keeps state, then
	# confirm removes the dependent (charlie:app) and the required pack.
	var plan: Dictionary = panel.request_disable("bravo:lib")
	_check(bool(plan["needs_confirmation"]), "disable_needs_confirmation")
	_check((plan["dependents"] as Array).has("charlie:app"), "disable_dependent")
	_check(plan["closure"] == ["alpha:core"], "disable_closure")
	_check(not panel.set_pack_enabled("bravo:lib", false), "disable_cancelled")
	_check(
		panel.enabled_ids() == ["alpha:core", "bravo:lib", "charlie:app"],
		"disable_unchanged"
	)
	_check(not panel.pending_disable().is_empty(), "disable_pending")
	_check(panel.cancel_disable(), "disable_cancel_ok")
	_check(panel.pending_disable().is_empty(), "disable_pending_cleared")

	_check(not panel.set_pack_enabled("bravo:lib", false), "disable_prompt_again")
	_check(panel.confirm_disable(), "disable_confirm_ok")
	_check(panel.enabled_ids() == ["alpha:core"], "disable_result")
	_check(panel.applied_order() == ["alpha:core"], "disable_applied")
	_check(panel.save_selection(), "disable_save_ok")
	_check(_stored_value() == "alpha:core", "disable_persisted")
	_disable_ok = (
		bool(plan["needs_confirmation"])
		and plan["closure"] == ["alpha:core"]
		and panel.enabled_ids() == ["alpha:core"]
		and _stored_value() == "alpha:core"
	)

	_free_panel(panel)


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


func _write_world(pack_id: String) -> void:
	var save := {
		"format_version": 2,
		"seed": 2026,
		"next_id": 1,
		"placements": [],
		"content": {
			"format_version": 1,
			"pack_id": pack_id,
			"pack_checksum": "ad4c645869a411ed",
			"registry_checksum": "330a538d07805b50",
		},
	}
	var file := FileAccess.open(_world_path(), FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(save))
	file.close()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		return
	_failures.append(label)
	print("MOD_REQUIRES_FAIL %s" % label)
