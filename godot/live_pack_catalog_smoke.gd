extends SceneTree

## Headless deterministic contract for the read-only live-pack catalog.
##
## Through the real `TownsmithCore` bridge: `content_live_packs_json` lists the
## committed Copper Age and example packs with runtime checksum parity, does
## not activate a pack or change the held live identity, reports missing/empty/
## invalid roots and per-entry errors deterministically, and stays strict JSON.

const PACK_ID := "copper:age"

var checks := 0
var failures: PackedStringArray = []

func _ok(condition: bool, label: String, detail := "") -> void:
	if condition:
		checks += 1
	else:
		failures.append(label if detail.is_empty() else "%s(%s)" % [label, detail])

func _json(raw: String, label: String) -> Dictionary:
	var value = JSON.parse_string(raw)
	if typeof(value) != TYPE_DICTIONARY:
		_ok(false, "json." + label, raw)
		return {}
	return value

func _has_fields(result: Dictionary, keys: Array, label: String) -> void:
	for key in keys:
		_ok(result.has(key), "%s.key.%s" % [label, key], str(result))

func _num(value, expected: float) -> bool:
	return abs(float(value) - expected) <= 0.000001

func _write_text(path: String, body: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_ok(false, "write." + path)
		return
	file.store_string(body)
	file.close()

func _init() -> void:
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var mods_dir := repo.path_join("content/mods")
	var core = TownsmithCore.new()

	var empty_live := _json(core.live_content_json(), "empty_live")
	_ok(empty_live.has("live") and empty_live["live"] == null, "empty.live_null", str(empty_live))

	var raw := core.content_live_packs_json(mods_dir)
	_ok(raw.find("NaN") == -1, "strict.no_nan")
	var catalog := _json(raw, "mods")
	_has_fields(
		catalog,
		["status", "format_version", "count", "valid", "invalid", "truncated", "omitted", "entries", "errors"],
		"mods"
	)
	_ok(str(catalog.get("status", "")) == "ok", "mods.status", str(catalog))
	_ok(int(catalog.get("format_version", 0)) == 1, "mods.format_version")
	_ok(int(catalog.get("count", -1)) == 2, "mods.count", str(catalog))
	_ok(int(catalog.get("valid", -1)) == 2, "mods.valid", str(catalog))
	_ok(int(catalog.get("invalid", -1)) == 0, "mods.invalid", str(catalog))
	_ok(bool(catalog.get("truncated", true)) == false, "mods.truncated")
	_ok(int(catalog.get("omitted", -1)) == 0, "mods.omitted")
	var top_errors = catalog.get("errors", null)
	_ok(typeof(top_errors) == TYPE_ARRAY and top_errors.is_empty(), "mods.errors")
	var entries = catalog.get("entries", [])
	_ok(typeof(entries) == TYPE_ARRAY and entries.size() == 2, "mods.entries", str(entries))
	if typeof(entries) == TYPE_ARRAY and entries.size() == 2:
		var copper: Dictionary = entries[0]
		var example: Dictionary = entries[1]
		_has_fields(
			copper,
			["id", "version", "namespace", "path", "status", "valid", "definitions", "counts", "checksum", "code", "message"],
			"copper"
		)
		_ok(str(copper.get("id", "")) == "copper:age", "copper.id", str(copper))
		_ok(str(example.get("id", "")) == "example:copper_age", "example.id", str(example))
		_ok(str(copper.get("version", "")) == "0.1.0", "copper.version")
		_ok(str(copper.get("namespace", "")) == "copper", "copper.namespace")
		_ok(str(copper.get("path", "")) == mods_dir.path_join("copper-age"), "copper.path")
		_ok(str(copper.get("status", "")) == "ok", "copper.status")
		_ok(bool(copper.get("valid", false)) == true, "copper.valid")
		_ok(int(copper.get("definitions", -1)) == 11, "copper.definitions", str(copper))
		var counts: Dictionary = copper.get("counts", {})
		_ok(
			_num(counts.get("materials", -1), 3.0)
				and _num(counts.get("props", -1), 3.0)
				and _num(counts.get("rooms", -1), 2.0)
				and _num(counts.get("recipes", -1), 1.0)
				and _num(counts.get("buildings", -1), 1.0)
				and _num(counts.get("tech", -1), 1.0),
			"copper.counts",
			str(counts)
		)
		var checksum := str(copper.get("checksum", ""))
		_ok(checksum.begins_with("blake3:") and checksum.length() == 71, "copper.checksum", checksum)
		_ok(copper.get("code") == null and copper.get("message") == null, "copper.error_null")
		_ok(str(example.get("status", "")) == "ok", "example.status")
		_ok(bool(example.get("valid", false)) == true, "example.valid")
		var example_checksum := str(example.get("checksum", ""))
		_ok(
			example_checksum.begins_with("blake3:") and example_checksum.length() == 71,
			"example.checksum",
			example_checksum
		)

	# Discovery never activates or holds a pack.
	var still_empty := _json(core.live_content_json(), "still_empty")
	_ok(still_empty.has("live") and still_empty["live"] == null, "readonly.not_activated")

	var loaded := _json(core.load_live_content(mods_dir, PACK_ID), "load")
	_ok(str(loaded.get("status", "")) == "ok", "load.status", str(loaded))
	_ok(int(loaded.get("definitions", -1)) == 11, "load.definitions")
	var identity_before := str(core.live_content_json())
	var raw_again := core.content_live_packs_json(mods_dir)
	_ok(raw_again == raw, "deterministic.raw")
	var catalog_again := _json(raw_again, "again")
	var again_entries = catalog_again.get("entries", [])
	_ok(typeof(again_entries) == TYPE_ARRAY and again_entries.size() == 2, "again.entries")
	if typeof(again_entries) == TYPE_ARRAY and again_entries.size() == 2:
		_ok(
			str(again_entries[0].get("checksum", "")) == str(loaded.get("checksum", "")),
			"parity.checksum",
			"catalog=%s live=%s" % [str(again_entries[0].get("checksum", "")), str(loaded.get("checksum", ""))]
		)
		_ok(int(again_entries[0].get("definitions", -1)) == int(loaded.get("definitions", -2)), "parity.definitions")
	_ok(str(core.live_content_json()) == identity_before, "readonly.live_identity")

	var cleared := _json(core.clear_live_content(), "clear")
	_ok(cleared.has("live") and cleared["live"] == null, "clear.live_null", str(cleared))

	# Missing, relative, and parent-traversal roots fail with stable root errors.
	var missing := _json(core.content_live_packs_json(repo.path_join("content/does-not-exist")), "missing")
	_ok(str(missing.get("status", "")) == "error", "missing.status")
	_ok(str(missing.get("code", "")) == "content.directory_missing", "missing.code", str(missing))
	var relative := _json(core.content_live_packs_json("content/mods"), "relative")
	_ok(str(relative.get("status", "")) == "error", "relative.status")
	_ok(str(relative.get("code", "")) == "invalid_content_path", "relative.code", str(relative))
	var traversal := _json(
		core.content_live_packs_json(repo.path_join("content").path_join("..").path_join("content/mods")),
		"traversal"
	)
	_ok(str(traversal.get("status", "")) == "error", "traversal.status")
	_ok(str(traversal.get("code", "")) == "invalid_content_path", "traversal.code", str(traversal))

	# A second committed valid pack locations resolves independently.
	var tutorial_dir := repo.path_join("examples/mod")
	var tutorial := _json(core.content_live_packs_json(tutorial_dir), "tutorial")
	_ok(str(tutorial.get("status", "")) == "ok", "tutorial.status")
	_ok(int(tutorial.get("count", -1)) == 1 and int(tutorial.get("valid", -1)) == 1, "tutorial.count")
	var tutorial_entries = tutorial.get("entries", [])
	if typeof(tutorial_entries) == TYPE_ARRAY and tutorial_entries.size() == 1:
		_ok(str(tutorial_entries[0].get("id", "")) == "tutorial:town", "tutorial.id")
		_ok(int(tutorial_entries[0].get("definitions", -1)) == 3, "tutorial.definitions")
	else:
		_ok(false, "tutorial.entries", str(tutorial_entries))

	# Empty and broken roots in an isolated temp tree.
	var fixture_root := OS.get_temp_dir().path_join(
		"townsmith-live-pack-catalog-smoke-%d" % OS.get_process_id()
	)
	DirAccess.make_dir_recursive_absolute(fixture_root)
	var empty := _json(core.content_live_packs_json(fixture_root), "empty")
	_ok(str(empty.get("status", "")) == "ok", "empty.status", str(empty))
	_ok(int(empty.get("count", -1)) == 0, "empty.count", str(empty))
	_ok(int(empty.get("valid", -1)) == 0 and int(empty.get("invalid", -1)) == 0, "empty.counts", str(empty))
	var empty_entries = empty.get("entries", null)
	_ok(typeof(empty_entries) == TYPE_ARRAY and empty_entries.is_empty(), "empty.entries", str(empty))

	var broken_dir := fixture_root.path_join("broken")
	DirAccess.make_dir_recursive_absolute(broken_dir)
	_write_text(broken_dir.path_join("mod.json"), "{ not json")
	var broken := _json(core.content_live_packs_json(fixture_root), "broken")
	_ok(str(broken.get("status", "")) == "ok", "broken.status")
	_ok(int(broken.get("count", -1)) == 1, "broken.count")
	_ok(int(broken.get("valid", -1)) == 0, "broken.valid")
	_ok(int(broken.get("invalid", -1)) == 1, "broken.invalid")
	var broken_entries = broken.get("entries", [])
	if typeof(broken_entries) == TYPE_ARRAY and broken_entries.size() == 1:
		var entry: Dictionary = broken_entries[0]
		_ok(str(entry.get("status", "")) == "error", "broken.entry.status")
		_ok(bool(entry.get("valid", true)) == false, "broken.entry.valid")
		_ok(str(entry.get("code", "")) == "content.invalid_manifest", "broken.entry.code", str(entry))
		_ok(entry.get("id") == null and entry.get("checksum") == null, "broken.entry.nulls", str(entry))
		_ok(int(entry.get("definitions", -1)) == 0, "broken.entry.definitions")
		_ok(str(entry.get("path", "")) == broken_dir, "broken.entry.path")
	else:
		_ok(false, "broken.entries", str(broken_entries))
	var broken_errors = broken.get("errors", null)
	_ok(typeof(broken_errors) == TYPE_ARRAY and broken_errors.size() == 1, "broken.errors")

	DirAccess.remove_absolute(broken_dir.path_join("mod.json"))
	DirAccess.remove_absolute(broken_dir)
	DirAccess.remove_absolute(fixture_root)

	if not failures.is_empty():
		print("LIVE_PACK_CATALOG_FAILURES %s" % " | ".join(failures))
		print("LIVE_PACK_CATALOG status=fail checks=%d" % checks)
		quit(1)
		return
	print(
		"LIVE_PACK_CATALOG status=ok checks=%d packs=2 valid=2 invalid=0 parity=1 errors=1 empty=1 readonly=1 deterministic=1"
		% checks
	)
	print("LIVE_PACK_CATALOG_SMOKE OK")
	quit(0)
