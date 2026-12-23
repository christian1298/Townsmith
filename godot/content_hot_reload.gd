extends RefCounted

## In-game content-pack hot reload (docs/06 §6.4, docs/16 §11e).
##
## Re-reads the configured resource-pack stack, the `voxel/tiles` and
## `ui/theme` presentation documents, and `user://languages` without
## restarting the game. The caller owns five optional hooks so this module
## never touches a scene directly:
##
##   apply_tiles(overrides: Dictionary) -> int
##       Rebuild the voxel atlas and apply it to the visible chunks. The return
##       value is the number of remesh passes performed (0 or 1 for a change).
##   apply_theme(colors: Dictionary) -> void
##       Install the merged pack theme layer on the `UiTheme` autoload (a
##       caller-owned hook so a headless script without the autoload is safe).
##   reload_strings(language_dir: String, packs: Array) -> void
##       Optional extra work after `WorldI18n` reloaded the language packs.
##   refresh_hud() -> void
##       Re-render the HUD after a string change.
##   clock() -> int
##       Optional simulated tick, sampled before and after a reload so a smoke
##       can prove the reload never advances it.
##
## The reload is staged: a new `ResourcePacks` instance and a
## `LanguagePacks.load_all` scan are built and validated before anything live
## changes. A malformed manifest, a missing/unsafe tile document, a rejected
## tile entry, an invalid `ui/theme` document, a malformed language pack, or an
## invalid pack font returns a failure with a reasons list and leaves the
## active stack, atlas, theme, strings, HUD and clock untouched.
##
## Identity (D-034 safety): `bind_identity()` records the pack-id set the
## loaded world was opened with. A reload whose set differs - a pack removed,
## added, or swapped - is refused with the existing `content_pack_*` /
## `content_identity_*` code. A string-only or tile-only edit inside the same
## pack id set applies normally.
##
## The module never saves, never advances the simulation clock, and never
## mutates `ResourcePacks`/`WorldI18n` state on a failure path.

const ResourcePacks = preload("res://resource_packs.gd")
const VoxelMaterials = preload("res://voxel_materials.gd")
const LanguagePacks = preload("res://language_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")

const CODE_OK := ""
const CODE_MISSING := "content_pack_missing"
const CODE_MISMATCH := "content_pack_mismatch"
const CODE_UNEXPECTED := "content_identity_unexpected"

const MANIFEST_FILE := "resource_pack.json"
const MAX_REASONS := 8

var _roots: Array = []
var _language_dir := ""
var _hooks: Dictionary = {}
var _bound: Dictionary = {"configured": false, "pack_ids": []}
var _active: Variant = null
var _pack_ids: Array = []
var _tiles: Dictionary = {}
var _theme: Dictionary = {}
var _strings := 0
var _fingerprint := ""
var _status: Dictionary = _empty_status()
var _reloads := 0


## Stored configuration for the reload pipeline.
##
## `roots` are `res://` pack roots (a directory with its own manifest, or one
## per child). `language_dir` empty means `LanguagePacks.pack_dir()`.
## `bound_identity` from `identity()` binds the world identity up front; a
## later reload must keep the same pack-id set.
func configure(config: Dictionary) -> void:
	_roots = []
	for root in config.get("roots", []):
		_roots.append(str(root))
	_language_dir = str(config.get("language_dir", "")).strip_edges()
	_hooks = config.get("hooks", {}) if typeof(config.get("hooks", {})) == TYPE_DICTIONARY else {}
	if config.has("bound_identity") and typeof(config["bound_identity"]) == TYPE_DICTIONARY:
		bind_identity(config["bound_identity"])


## Stage and apply the configured stack once, adopting its pack-id identity
## when no identity is bound yet. Used at world startup, before any player
## action. Returns the same status shape as `reload()`.
func prime() -> Dictionary:
	# Discovery already ran in `WorldI18n.new()`; prime must not reset a
	# pack font that startup applied for the player's locale.
	var result := _run(false, false)
	if bool(result.get("ok", false)) and not bool(_bound.get("configured", false)):
		bind_identity(_identity_for(_pack_ids))
		result["identity"] = identity()
		_status = result
	return result


## Re-run discovery with identity safety. This is the pause-menu action.
func reload() -> Dictionary:
	return _run(true, true)


## Record the pack-id set the current world was opened with.
func bind_identity(value: Dictionary) -> void:
	var ids: Array = []
	for id in value.get("pack_ids", []):
		ids.append(str(id))
	ids.sort()
	_bound = {"configured": true, "pack_ids": ids}


## Copy of the bound identity (`{configured, pack_ids}`).
func identity() -> Dictionary:
	return _bound.duplicate(true)


## Sorted active pack ids after the last successful `prime()`/`reload()`.
func pack_ids() -> Array:
	return _pack_ids.duplicate()


## Active resource-pack stack, or null before the first successful apply. A
## caller can resolve presentation textures from it without re-reading files.
func active_stack():
	return _active


## Copy of the last status dictionary.
func status() -> Dictionary:
	return _status.duplicate(true)


func reload_count() -> int:
	return _reloads


## Deterministic fingerprint of the pack manifest, tile documents, and language
## files. Empty before `prime()`. The `--hot-reload` watcher compares it once a
## second and calls `reload()` only when it changes.
func fingerprint() -> String:
	var parts := PackedStringArray()
	for root in _roots:
		for path in _json_files_under(str(root)):
			parts.append("%s|%d|%d" % [
				path,
				int(FileAccess.get_modified_time(path)),
				_file_size(path),
			])
	for path in _json_files_under(_effective_language_dir()):
		parts.append("%s|%d|%d" % [
			path,
			int(FileAccess.get_modified_time(path)),
			_file_size(path),
		])
	return "\n".join(parts)


## Watcher tick. Returns an empty dictionary when nothing changed, otherwise
## the same status shape as `reload()`.
func poll() -> Dictionary:
	if _fingerprint.is_empty():
		_fingerprint = fingerprint()
		return {}
	var current := fingerprint()
	if current == _fingerprint:
		return {}
	_fingerprint = current
	return reload()


## Translate a user-supplied pack directory into a safe `res://` path. Accepts
## `res://...` or a filesystem path inside the Godot project. Anything else is
## rejected so a pack can never escape the resource filesystem.
static func resolve_roots(raw_dir: String) -> Dictionary:
	var value := raw_dir.strip_edges().replace("\\", "/")
	if value.is_empty():
		return {"ok": true, "roots": [], "error": ""}
	var root := ""
	if value.begins_with("res://"):
		var relative := value.substr(6).trim_suffix("/")
		if relative.is_empty() or relative.begins_with("/"):
			return {"ok": false, "roots": [], "error": "unsafe res:// path"}
		root = "res://" + relative
	else:
		var project := ProjectSettings.globalize_path("res://").replace("\\", "/")
		if not project.ends_with("/"):
			project += "/"
		var absolute := value
		if not absolute.begins_with("/"):
			absolute = project + value
		absolute = absolute.simplify_path()
		var normalized_project := project.simplify_path()
		if not normalized_project.ends_with("/"):
			normalized_project += "/"
		if not absolute.begins_with(normalized_project):
			return {"ok": false, "roots": [], "error": "path is outside the Godot project"}
		root = "res://" + absolute.substr(normalized_project.length())
	var roots := discover_roots(root)
	if roots.is_empty():
		return {"ok": false, "roots": [], "error": "no resource_pack.json under %s" % root}
	return {"ok": true, "roots": roots, "error": ""}


## Immediate pack roots under `dir`, sorted by directory name. A manifest in
## `dir` itself makes it one pack root.
static func discover_roots(dir: String) -> Array:
	var roots: Array = []
	if FileAccess.file_exists(dir.path_join(MANIFEST_FILE)):
		roots.append(dir)
		return roots
	var handle := DirAccess.open(dir)
	if handle == null:
		return roots
	var names: Array = []
	handle.list_dir_begin()
	var name := handle.get_next()
	while name != "":
		if not name.begins_with(".") and handle.current_is_dir():
			var candidate := dir.path_join(name)
			if FileAccess.file_exists(candidate.path_join(MANIFEST_FILE)):
				names.append(name)
		name = handle.get_next()
	handle.list_dir_end()
	names.sort()
	for child in names:
		roots.append(dir.path_join(String(child)))
	return roots


func _run(check_identity: bool, apply_strings: bool) -> Dictionary:
	var clock_before := _clock()
	var status := _empty_status()
	status["identity"] = identity()
	status["clock_before"] = clock_before

	# 1. Stage the stack. Never touch `_active` until every check has passed.
	var staged := ResourcePacks.new()
	var stack_status := staged.load_stack(_roots)
	if not bool(stack_status.get("ok", false)):
		return _fail(
			status,
			String(stack_status.get("error_code", "resource.invalid_manifest")),
			[String(stack_status.get("error", "resource pack stack failed"))],
			clock_before,
		)

	# 2. Validate the tile document. A document-level failure (missing file,
	#    oversized, malformed, too many entries) or a rejected entry means the
	#    tile change is incomplete, so the whole reload is refused and the old
	#    tiles stay.
	var tile_status: Dictionary = staged.tile_status()
	var tile_document_error := String(tile_status.get("error_code", ""))
	if not tile_document_error.is_empty():
		return _fail(
			status,
			tile_document_error,
			["voxel/tiles: %s (missing=%d)" % [
				tile_document_error,
				int(stack_status.get("missing", 0)),
			]],
			clock_before,
		)
	if int(tile_status.get("rejected", 0)) > 0:
		return _fail(
			status,
			String(tile_status.get("error_code", VoxelMaterials.ERR_INVALID_SPEC)),
			["voxel/tiles: %d entries rejected (%s)" % [
				int(tile_status.get("rejected", 0)),
				String(tile_status.get("error_code", "voxel.tile_invalid_spec")),
			]],
			clock_before,
		)
	var staged_tiles: Dictionary = staged.tile_overrides()
	var tile_validation := VoxelMaterials.validate_overrides(staged_tiles)
	if int(tile_validation.get("rejected", 0)) > 0:
		return _fail(
			status,
			String(tile_validation.get("error_code", VoxelMaterials.ERR_INVALID_SPEC)),
			["voxel/tiles: %d entries rejected (%s)" % [
				int(tile_validation.get("rejected", 0)),
				String(tile_validation.get("error_code", "voxel.tile_invalid_spec")),
			]],
			clock_before,
		)

	# 2b. The UI theme layer is all-or-nothing too. One invalid ui/theme
	#     document refuses the reload so the active theme stays untouched.
	var theme_status: Dictionary = staged.theme_status()
	if not bool(theme_status.get("ok", true)):
		return _fail(
			status,
			String(theme_status.get("error_code", "pack_theme.invalid")),
			[String(theme_status.get("error", "invalid ui/theme document"))],
			clock_before,
		)
	var staged_theme: Dictionary = staged.theme_overrides()

	# 3. Stage the language packs. `load_all` is pure: it reads files and
	#    returns validated data, leaving the active `WorldI18n` table alone.
	var language := LanguagePacks.load_all(_effective_language_dir())
	var reasons: Array = []
	for skip in language.get("skipped", []):
		reasons.append("language/%s: %s" % [
			String(skip.get("file", "")),
			String(skip.get("reason", "invalid")),
		])
	for pack in language.get("packs", []):
		if not bool(pack.get("font_valid", true)):
			var font_errors: Array = []
			for error in pack.get("font_errors", []):
				font_errors.append(str(error))
			reasons.append("language/%s: font %s" % [
				String(pack.get("code", "")),
				", ".join(font_errors) if not font_errors.is_empty() else "invalid",
			])
	if not reasons.is_empty():
		return _fail(status, _code_for(reasons), reasons, clock_before)

	# 4. Identity safety before any live mutation.
	var staged_ids := _ids_for(staged)
	if check_identity:
		var identity_error := _check_identity(staged_ids)
		if not identity_error.is_empty():
			return _fail(
				status,
				String(identity_error["code"]),
				[String(identity_error["reason"])],
				clock_before,
			)

	# 5. Apply. Everything validated above, so this path is deterministic and
	#    only calls the caller's hooks once.
	_active = staged
	_pack_ids = staged_ids
	_tiles = staged_tiles
	_theme = staged_theme
	_strings = language.get("packs", []).size()
	if apply_strings:
		if not _language_dir.is_empty():
			WorldI18n.set_language_pack_dir(_language_dir, true)
		else:
			WorldI18n.reload_language_packs()
		if _hooks.has("reload_strings") and _hooks["reload_strings"].is_valid():
			_hooks["reload_strings"].call(_effective_language_dir(), language.get("packs", []))
	var remesh := 0
	if _hooks.has("apply_tiles") and _hooks["apply_tiles"].is_valid():
		remesh = int(_hooks["apply_tiles"].call(_tiles))
	if _hooks.has("apply_theme") and _hooks["apply_theme"].is_valid():
		_hooks["apply_theme"].call(_theme)
	if _hooks.has("refresh_hud") and _hooks["refresh_hud"].is_valid():
		_hooks["refresh_hud"].call()

	var clock_after := _clock()
	_fingerprint = fingerprint()
	_reloads += 1
	status = {
		"ok": true,
		"code": CODE_OK,
		"reasons": [],
		"packs": staged_ids.size(),
		"pack_ids": staged_ids.duplicate(),
		"keys": int(stack_status.get("keys", 0)),
		"effective": int(stack_status.get("effective", 0)),
		"missing": int(stack_status.get("missing", 0)),
		"tiles": 0 if _tiles.is_empty() else 1,
		"tile_entries": _tiles.size(),
		"theme": _theme.size(),
		"strings": _strings,
		"remesh": remesh,
		"identity": identity(),
		"clock_before": clock_before,
		"clock_after": clock_after,
		"clock_unchanged": clock_after == clock_before,
		"changed": _reloads > 1,
	}
	_status = status
	return status.duplicate(true)


func _fail(status: Dictionary, code: String, reasons: Array, clock_before: int) -> Dictionary:
	var shown: Array = []
	for reason in reasons:
		shown.append(str(reason))
		if shown.size() >= MAX_REASONS:
			break
	var clock_after := _clock()
	status["ok"] = false
	status["code"] = code
	status["reasons"] = shown
	status["tiles"] = 0 if _tiles.is_empty() else 1
	status["tile_entries"] = _tiles.size()
	status["theme"] = _theme.size()
	status["strings"] = _strings
	status["remesh"] = 0
	status["clock_before"] = clock_before
	status["clock_after"] = clock_after
	status["clock_unchanged"] = clock_after == clock_before
	status["active_pack_ids"] = _pack_ids.duplicate()
	status["atomic"] = true
	_status = status
	return status.duplicate(true)


func _check_identity(staged_ids: Array) -> Dictionary:
	if not bool(_bound.get("configured", false)):
		return {}
	var bound_ids: Array = _bound.get("pack_ids", [])
	if bound_ids.is_empty():
		if staged_ids.is_empty():
			return {}
		return {
			"code": CODE_UNEXPECTED,
			"reason": "the loaded world is base-only; the reload would add %s" % ", ".join(PackedStringArray(staged_ids)),
		}
	if staged_ids.is_empty():
		return {
			"code": CODE_MISSING,
			"reason": "the loaded world requires pack %s; the reload removed it" % ", ".join(PackedStringArray(bound_ids)),
		}
	var missing: Array = []
	for id in bound_ids:
		if not staged_ids.has(id):
			missing.append(id)
	if not missing.is_empty():
		return {
			"code": CODE_MISSING,
			"reason": "the loaded world requires pack %s; the reload removed it" % ", ".join(PackedStringArray(missing)),
		}
	var extra: Array = []
	for id in staged_ids:
		if not bound_ids.has(id):
			extra.append(id)
	if not extra.is_empty():
		return {
			"code": CODE_MISMATCH,
			"reason": "the loaded world is bound to %s; the reload adds %s" % [
				", ".join(PackedStringArray(bound_ids)),
				", ".join(PackedStringArray(extra)),
			],
		}
	return {}


func _identity_for(ids: Array) -> Dictionary:
	# Identity v1 is the pack-id set. A tile/string edit inside the same set is
	# presentation-only; the bridge owns D-034 checksums for content packs.
	return {"configured": true, "pack_ids": ids.duplicate()}


func _ids_for(packs) -> Array:
	var ids: Array = []
	if packs != null and packs.has_method("pack_ids"):
		for id in packs.pack_ids():
			ids.append(str(id))
	ids.sort()
	return ids


func _effective_language_dir() -> String:
	return _language_dir if not _language_dir.is_empty() else LanguagePacks.pack_dir()


func _clock() -> int:
	if _hooks.has("clock") and _hooks["clock"].is_valid():
		return int(_hooks["clock"].call())
	return 0


func _code_for(reasons: Array) -> String:
	for reason in reasons:
		var text := str(reason)
		if text.begins_with("language/") and text.contains("font"):
			return "language.font_invalid"
		if text.begins_with("language/"):
			return "language.invalid_pack"
	return "language.invalid_pack"


func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return 0
	var length := file.get_length()
	file.close()
	return length


func _json_files_under(root: String) -> Array:
	var files: Array = []
	if root.is_empty():
		return files
	var handle := DirAccess.open(root)
	if handle == null:
		return files
	handle.list_dir_begin()
	var name := handle.get_next()
	while name != "":
		if name.begins_with("."):
			name = handle.get_next()
			continue
		var path := root.path_join(name)
		if handle.current_is_dir():
			for nested in _json_files_under(path):
				files.append(nested)
		elif name.to_lower().ends_with(".json"):
			files.append(path)
		name = handle.get_next()
	handle.list_dir_end()
	files.sort()
	return files


static func _empty_status() -> Dictionary:
	return {
		"ok": false,
		"code": "",
		"reasons": [],
		"packs": 0,
		"pack_ids": [],
		"keys": 0,
		"effective": 0,
		"missing": 0,
		"tiles": 0,
		"tile_entries": 0,
		"strings": 0,
		"remesh": 0,
		"identity": {"configured": false, "pack_ids": []},
		"clock_before": 0,
		"clock_after": 0,
		"clock_unchanged": true,
		"changed": false,
	}
