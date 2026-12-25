extends SceneTree

## Headless deterministic contract for structured live content definitions.
##
## Through the real `TownsmithCore` bridge: no live content reports every kind
## as `found:false` with null fields; `load_live_content(content/mods,
## "copper:age")` resolves the Copper Age pack; `content_definition_json`
## returns every authored field for materials, props, rooms, recipes,
## buildings, and tech; missing IDs and unknown kinds keep their stable
## shapes; reads leave the held pack identity untouched; and
## `clear_live_content` returns every kind to `found:false`.
##
## Prints:
##   CONTENT_DEFINITIONS status=ok checks=<n> kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 deterministic=1
##   CONTENT_DEFINITIONS_SMOKE OK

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

func _strings(value) -> Array:
	var out: Array = []
	if typeof(value) == TYPE_ARRAY:
		for item in value:
			out.append(str(item))
	return out

func _numbers(value) -> Array:
	var out: Array = []
	if typeof(value) == TYPE_ARRAY:
		for item in value:
			out.append(float(item))
	return out

func _num(value, expected: float) -> bool:
	return abs(float(value) - expected) <= 0.000001

func _has_fields(result: Dictionary, keys: Array, label: String) -> void:
	for key in keys:
		_ok(result.has(key), "%s.key.%s" % [label, key], str(result))

func _cases() -> Array:
	return [
		{
			"kind": "materials",
			"id": "copper:copper_ingot",
			"name": "content.material.copper_ingot",
		},
		{
			"kind": "props",
			"id": "copper:smelting_furnace",
			"name": "content.prop.smelting_furnace",
		},
		{
			"kind": "rooms",
			"id": "copper:smelter_floor",
			"name": "content.room.smelter_floor",
		},
		{
			"kind": "recipes",
			"id": "copper:smelt_copper_ingot",
			"name": "content.recipe.smelt_copper_ingot",
		},
		{
			"kind": "buildings",
			"id": "copper:smelter_house",
			"name": "content.building.smelter_house",
		},
		{
			"kind": "tech",
			"id": "copper:copper_smelting",
			"name": "content.tech.copper_smelting",
		},
	]

func _expect_absent(result: Dictionary, kind: String, id: String, label: String) -> void:
	_has_fields(
		result,
		["status", "kind", "id", "found", "name", "source", "pack_id", "pack_version", "definition"],
		label
	)
	_ok(str(result.get("status", "")) == "ok", label + ".status", str(result))
	_ok(str(result.get("kind", "")) == kind, label + ".kind", str(result))
	_ok(str(result.get("id", "")) == id, label + ".id", str(result))
	_ok(bool(result.get("found", true)) == false, label + ".found", str(result))
	for key in ["name", "source", "pack_id", "pack_version", "definition"]:
		_ok(result.get(key) == null, "%s.%s_null" % [label, key], str(result))

func _expect_found(core, kind: String, id: String, name: String) -> Dictionary:
	var raw: String = core.content_definition_json(kind, id)
	var result := _json(raw, "found." + kind)
	_has_fields(
		result,
		["status", "kind", "id", "found", "name", "source", "pack_id", "pack_version", "definition"],
		"found." + kind
	)
	_ok(str(result.get("status", "")) == "ok", "found.%s.status" % kind, str(result))
	_ok(str(result.get("kind", "")) == kind, "found.%s.kind" % kind, str(result))
	_ok(str(result.get("id", "")) == id, "found.%s.id" % kind, str(result))
	_ok(bool(result.get("found", false)) == true, "found.%s.found" % kind, str(result))
	_ok(str(result.get("name", "")) == name, "found.%s.name" % kind, str(result))
	_ok(str(result.get("source", "")) == "live", "found.%s.source" % kind, str(result))
	_ok(str(result.get("pack_id", "")) == PACK_ID, "found.%s.pack_id" % kind, str(result))
	_ok(str(result.get("pack_version", "")) == "0.1.0", "found.%s.pack_version" % kind, str(result))
	_ok(typeof(result.get("definition")) == TYPE_DICTIONARY, "found.%s.definition" % kind, str(result))
	var again: String = core.content_definition_json(kind, id)
	_ok(again == raw, "found.%s.deterministic" % kind)
	return result

func _definition(result: Dictionary) -> Dictionary:
	if typeof(result.get("definition")) == TYPE_DICTIONARY:
		return result["definition"]
	return {}

func _check_material(result: Dictionary) -> void:
	var definition := _definition(result)
	_ok(str(definition.get("id", "")) == "copper:copper_ingot", "material.id", str(definition))
	_ok(str(definition.get("name_key", "")) == "content.material.copper_ingot", "material.name_key")
	_ok(str(definition.get("category", "")) == "metal", "material.category")
	_ok(_num(definition.get("density_kg_m3", -1), 8960.0), "material.density_kg_m3")
	var color := _numbers(definition.get("color", []))
	_ok(
		color.size() == 3 and _num(color[0], 0.72) and _num(color[1], 0.42) and _num(color[2], 0.24),
		"material.color",
		str(color)
	)
	_ok(_num(definition.get("cost_per_litre", -1), 0.3), "material.cost_per_litre")
	_ok(
		_strings(definition.get("tags", [])) == ["metal", "copper", "ingot", "conductive"],
		"material.tags",
		str(definition.get("tags"))
	)
	_ok(bool(definition.get("draft", false)) == true, "material.draft")

func _check_prop(result: Dictionary) -> void:
	var definition := _definition(result)
	_ok(str(definition.get("id", "")) == "copper:smelting_furnace", "prop.id", str(definition))
	_ok(str(definition.get("name_key", "")) == "content.prop.smelting_furnace", "prop.name_key")
	var footprint := _numbers(definition.get("footprint_m", []))
	_ok(
		footprint.size() == 2 and _num(footprint[0], 2.0) and _num(footprint[1], 2.0),
		"prop.footprint_m",
		str(footprint)
	)
	_ok(_num(definition.get("height_m", -1), 2.4), "prop.height_m")
	_ok(_num(definition.get("cost", -1), 800.0), "prop.cost")
	_ok(
		_strings(definition.get("allowed_rooms", [])) == ["copper:smelter_floor"],
		"prop.allowed_rooms",
		str(definition.get("allowed_rooms"))
	)
	_ok(
		_strings(definition.get("tags", [])) == ["craft", "heat", "copper"],
		"prop.tags",
		str(definition.get("tags"))
	)
	_ok(bool(definition.get("draft", false)) == true, "prop.draft")

func _check_room(result: Dictionary) -> void:
	var definition := _definition(result)
	_ok(str(definition.get("id", "")) == "copper:smelter_floor", "room.id", str(definition))
	_ok(str(definition.get("name_key", "")) == "content.room.smelter_floor", "room.name_key")
	_ok(str(definition.get("category", "")) == "work", "room.category")
	_ok(_num(definition.get("min_area_m2", -1), 30.0), "room.min_area_m2")
	_ok(
		_strings(definition.get("required_tags", [])) == ["smelter"],
		"room.required_tags",
		str(definition.get("required_tags"))
	)
	_ok(bool(definition.get("draft", false)) == true, "room.draft")

func _check_recipe(result: Dictionary) -> void:
	var definition := _definition(result)
	_ok(str(definition.get("id", "")) == "copper:smelt_copper_ingot", "recipe.id", str(definition))
	_ok(
		str(definition.get("name_key", "")) == "content.recipe.smelt_copper_ingot",
		"recipe.name_key"
	)
	var inputs = definition.get("inputs", [])
	var outputs = definition.get("outputs", [])
	_ok(
		typeof(inputs) == TYPE_ARRAY
		and inputs.size() == 1
		and typeof(inputs[0]) == TYPE_DICTIONARY
		and str(inputs[0].get("material", "")) == "copper:copper_ore"
		and int(inputs[0].get("quantity", -1)) == 4,
		"recipe.inputs",
		str(inputs)
	)
	_ok(
		typeof(outputs) == TYPE_ARRAY
		and outputs.size() == 1
		and typeof(outputs[0]) == TYPE_DICTIONARY
		and str(outputs[0].get("material", "")) == "copper:copper_ingot"
		and int(outputs[0].get("quantity", -1)) == 1,
		"recipe.outputs",
		str(outputs)
	)
	_ok(int(definition.get("seconds", -1)) == 45, "recipe.seconds")

func _check_building(result: Dictionary) -> void:
	var definition := _definition(result)
	_ok(str(definition.get("id", "")) == "copper:smelter_house", "building.id", str(definition))
	_ok(
		str(definition.get("name_key", "")) == "content.building.smelter_house",
		"building.name_key"
	)
	var footprint := _numbers(definition.get("footprint", []))
	_ok(
		footprint.size() == 2 and int(round(footprint[0])) == 3 and int(round(footprint[1])) == 4,
		"building.footprint",
		str(footprint)
	)
	_ok(int(definition.get("stories", -1)) == 1, "building.stories")
	_ok(
		_strings(definition.get("rooms", [])) == ["copper:smelter_floor", "copper:ingot_store"],
		"building.rooms",
		str(definition.get("rooms"))
	)
	var materials = definition.get("materials", [])
	_ok(
		typeof(materials) == TYPE_ARRAY
		and materials.size() == 2
		and typeof(materials[0]) == TYPE_DICTIONARY
		and str(materials[0].get("material", "")) == "copper:copper_ingot"
		and int(materials[0].get("quantity", -1)) == 40
		and typeof(materials[1]) == TYPE_DICTIONARY
		and str(materials[1].get("material", "")) == "copper:patinated_copper_roof"
		and int(materials[1].get("quantity", -1)) == 16,
		"building.materials",
		str(materials)
	)

func _check_tech(result: Dictionary) -> void:
	var definition := _definition(result)
	_ok(str(definition.get("id", "")) == "copper:copper_smelting", "tech.id", str(definition))
	_ok(str(definition.get("name_key", "")) == "content.tech.copper_smelting", "tech.name_key")
	_ok(int(definition.get("cost", -1)) == 1200, "tech.cost")
	var requires = definition.get("requires", null)
	var unlocks = definition.get("unlocks", [])
	_ok(
		typeof(requires) == TYPE_ARRAY and requires.is_empty(),
		"tech.requires",
		str(requires)
	)
	_ok(
		_strings(unlocks) == ["copper:smelter_house"],
		"tech.unlocks",
		str(unlocks)
	)

func _init() -> void:
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var mods_dir := repo.path_join("content/mods")
	var core = TownsmithCore.new()

	# Before loading: every kind is absent with null structured fields.
	for entry in _cases():
		var kind := str(entry["kind"])
		var id := str(entry["id"])
		var empty := _json(core.content_definition_json(kind, id), "empty." + kind)
		_expect_absent(empty, kind, id, "empty." + kind)
	var empty_bad_kind := _json(core.content_definition_json("unknown", "copper:smelter_house"), "empty_bad_kind")
	_ok(str(empty_bad_kind.get("status", "")) == "error", "empty_bad_kind.status", str(empty_bad_kind))
	_ok(
		str(empty_bad_kind.get("code", "")) == "content.definition_kind",
		"empty_bad_kind.code",
		str(empty_bad_kind)
	)
	var empty_live := _json(core.live_content_json(), "empty_live")
	_ok(empty_live.has("live") and empty_live["live"] == null, "empty.live_null", str(empty_live))

	# Load the real Copper Age fixture pack through the bridge.
	var loaded := _json(core.load_live_content(mods_dir, PACK_ID), "load")
	_ok(str(loaded.get("status", "")) == "ok", "load.status", str(loaded))
	_ok(str(loaded.get("pack_id", "")) == PACK_ID, "load.pack_id", str(loaded))
	_ok(int(loaded.get("definitions", -1)) == 11, "load.definitions", str(loaded))
	var identity_before := str(core.live_content_json())

	var results: Dictionary = {}
	for entry in _cases():
		var kind := str(entry["kind"])
		var id := str(entry["id"])
		var name := str(entry["name"])
		var found := _expect_found(core, kind, id, name)
		results[kind] = found

	_check_material(results["materials"])
	_check_prop(results["props"])
	_check_room(results["rooms"])
	_check_recipe(results["recipes"])
	_check_building(results["buildings"])
	_check_tech(results["tech"])

	# Every kind keeps the missing-ID shape with no structured definition.
	for entry in _cases():
		var kind := str(entry["kind"])
		var missing := _json(core.content_definition_json(kind, "copper:absent"), "missing." + kind)
		_expect_absent(missing, kind, "copper:absent", "missing." + kind)

	var bad_kind := _json(core.content_definition_json("unknown", "copper:smelter_house"), "bad_kind")
	_ok(str(bad_kind.get("status", "")) == "error", "bad_kind.status", str(bad_kind))
	_ok(str(bad_kind.get("code", "")) == "content.definition_kind", "bad_kind.code", str(bad_kind))

	# Reads leave the held pack identity and checksum untouched.
	_ok(str(core.live_content_json()) == identity_before, "readonly.live_identity")

	var cleared := _json(core.clear_live_content(), "clear")
	_ok(str(cleared.get("status", "")) == "ok", "clear.status", str(cleared))
	_ok(cleared.has("live") and cleared["live"] == null, "clear.live_null", str(cleared))
	var live_after := _json(core.live_content_json(), "live_after")
	_ok(live_after.has("live") and live_after["live"] == null, "clear.live_json_null", str(live_after))
	for entry in _cases():
		var kind := str(entry["kind"])
		var id := str(entry["id"])
		var cleared_result := _json(core.content_definition_json(kind, id), "cleared." + kind)
		_expect_absent(cleared_result, kind, id, "cleared." + kind)

	if not failures.is_empty():
		print("CONTENT_DEFINITIONS_FAILURES %s" % " | ".join(failures))
		print("CONTENT_DEFINITIONS status=fail checks=%d" % checks)
		quit(1)
		return
	print(
		"CONTENT_DEFINITIONS status=ok checks=%d kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 deterministic=1"
		% checks
	)
	print("CONTENT_DEFINITIONS_SMOKE OK")
	quit(0)
