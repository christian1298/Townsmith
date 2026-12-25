extends SceneTree

## Headless deterministic contract for structured live content definitions.
##
## Through the real `TownsmithCore` bridge: no live content reports every kind
## as `found:false` with null fields and an empty batch listing;
## `load_live_content(content/mods, "copper:age")` resolves the Copper Age
## pack; `content_definition_json` returns every authored field for materials,
## props, rooms, recipes, buildings, and tech; `content_definitions_json`
## lists all six kinds in canonical order with exact single-read parity,
## kind/namespace filters, deterministic cursor pagination, limit clamps and
## stable error codes; missing IDs and unknown kinds keep their stable
## shapes; reads leave the held pack identity untouched; and
## `clear_live_content` returns every kind to `found:false`.
##
## Prints:
##   CONTENT_DEFINITIONS status=ok checks=<n> kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1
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

	var empty_batch_raw: String = core.content_definitions_json("", "", "", 0)
	_ok(empty_batch_raw.find("NaN") == -1, "empty_batch.no_nan")
	_ok(empty_batch_raw.find("Infinity") == -1, "empty_batch.no_infinity")
	var empty_batch := _json(empty_batch_raw, "empty_batch")
	_has_fields(
		empty_batch,
		[
			"status",
			"format_version",
			"kind",
			"namespace",
			"kinds",
			"pack_id",
			"pack_version",
			"checksum",
			"total",
			"count",
			"limit",
			"after",
			"truncated",
			"next_after",
			"entries",
		],
		"empty_batch"
	)
	_ok(str(empty_batch.get("status", "")) == "ok", "empty_batch.status", str(empty_batch))
	_ok(int(empty_batch.get("format_version", 0)) == 1, "empty_batch.format_version")
	_ok(empty_batch.get("kind") == null, "empty_batch.kind_null")
	_ok(empty_batch.get("namespace") == null, "empty_batch.namespace_null")
	_ok(
		_strings(empty_batch.get("kinds", []))
			== ["materials", "props", "rooms", "recipes", "buildings", "tech"],
		"empty_batch.kinds",
		str(empty_batch.get("kinds"))
	)
	for key in ["pack_id", "pack_version", "checksum"]:
		_ok(empty_batch.get(key) == null, "empty_batch.%s_null" % key, str(empty_batch))
	_ok(int(empty_batch.get("total", -1)) == 0, "empty_batch.total")
	_ok(int(empty_batch.get("count", -1)) == 0, "empty_batch.count")
	_ok(int(empty_batch.get("limit", -1)) == 50, "empty_batch.limit")
	_ok(empty_batch.get("after") == null, "empty_batch.after_null")
	_ok(bool(empty_batch.get("truncated", true)) == false, "empty_batch.truncated")
	_ok(empty_batch.get("next_after") == null, "empty_batch.next_after_null")
	var empty_batch_entries = empty_batch.get("entries", [])
	_ok(
		typeof(empty_batch_entries) == TYPE_ARRAY and empty_batch_entries.is_empty(),
		"empty_batch.entries",
		str(empty_batch_entries)
	)
	_ok(
		core.content_definitions_json("", "", "", 0) == empty_batch_raw,
		"empty_batch.deterministic"
	)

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

	# Bounded batch listing: all six kinds in canonical order with single-read parity.
	var batch_raw: String = core.content_definitions_json("", "", "", 0)
	_ok(batch_raw.find("NaN") == -1, "batch.no_nan")
	_ok(batch_raw.find("Infinity") == -1, "batch.no_infinity")
	var batch := _json(batch_raw, "batch")
	_has_fields(
		batch,
		[
			"status",
			"format_version",
			"kind",
			"namespace",
			"kinds",
			"pack_id",
			"pack_version",
			"checksum",
			"total",
			"count",
			"limit",
			"after",
			"truncated",
			"next_after",
			"entries",
		],
		"batch"
	)
	_ok(str(batch.get("status", "")) == "ok", "batch.status", str(batch))
	_ok(int(batch.get("format_version", 0)) == 1, "batch.format_version")
	_ok(batch.get("kind") == null, "batch.kind_null")
	_ok(batch.get("namespace") == null, "batch.namespace_null")
	_ok(
		_strings(batch.get("kinds", []))
			== ["materials", "props", "rooms", "recipes", "buildings", "tech"],
		"batch.kinds",
		str(batch.get("kinds"))
	)
	_ok(str(batch.get("pack_id", "")) == PACK_ID, "batch.pack_id", str(batch))
	_ok(str(batch.get("pack_version", "")) == "0.1.0", "batch.pack_version")
	_ok(str(batch.get("checksum", "")) == str(loaded.get("checksum", "")), "batch.checksum")
	_ok(int(batch.get("total", -1)) == 11, "batch.total", str(batch))
	_ok(int(batch.get("count", -1)) == 11, "batch.count", str(batch))
	_ok(int(batch.get("limit", -1)) == 50, "batch.limit")
	_ok(batch.get("after") == null, "batch.after_null")
	_ok(bool(batch.get("truncated", true)) == false, "batch.truncated")
	_ok(batch.get("next_after") == null, "batch.next_after_null")
	_ok(core.content_definitions_json("", "", "", 0) == batch_raw, "batch.deterministic")

	var batch_entries = batch.get("entries", [])
	_ok(typeof(batch_entries) == TYPE_ARRAY, "batch.entries_type", str(batch_entries))
	if typeof(batch_entries) == TYPE_ARRAY:
		_ok(batch_entries.size() == 11, "batch.entries_size", str(batch_entries.size()))
		var kind_order := {
			"materials": 0,
			"props": 1,
			"rooms": 2,
			"recipes": 3,
			"buildings": 4,
			"tech": 5,
		}
		var kind_counts := {
			"materials": 0,
			"props": 0,
			"rooms": 0,
			"recipes": 0,
			"buildings": 0,
			"tech": 0,
		}
		var seen_batch := {}
		var order_ok := true
		var last_order := -1
		for item in batch_entries:
			var item_kind := str(item.get("kind", ""))
			var item_id := str(item.get("id", ""))
			_has_fields(
				item,
				[
					"status",
					"kind",
					"id",
					"found",
					"name",
					"source",
					"pack_id",
					"pack_version",
					"definition",
				],
				"batch.entry"
			)
			_ok(str(item.get("status", "")) == "ok", "batch.entry.status." + item_kind)
			_ok(bool(item.get("found", false)) == true, "batch.entry.found." + item_kind)
			_ok(str(item.get("source", "")) == "live", "batch.entry.source." + item_kind)
			_ok(str(item.get("pack_id", "")) == PACK_ID, "batch.entry.pack_id." + item_kind)
			_ok(str(item.get("pack_version", "")) == "0.1.0", "batch.entry.pack_version." + item_kind)
			var single := _json(
				core.content_definition_json(item_kind, item_id),
				"batch.single." + item_kind
			)
			_ok(
				JSON.stringify(item) == JSON.stringify(single),
				"batch.parity.%s.%s" % [item_kind, item_id],
				"%s != %s" % [JSON.stringify(item), JSON.stringify(single)]
			)
			seen_batch[item_kind + "/" + item_id] = true
			var order_value := int(kind_order.get(item_kind, -1))
			if order_value < last_order or order_value < 0:
				order_ok = false
			last_order = order_value
			kind_counts[item_kind] = int(kind_counts.get(item_kind, 0)) + 1
		_ok(seen_batch.size() == 11, "batch.unique", str(seen_batch.size()))
		_ok(order_ok, "batch.order")
		_ok(
			int(kind_counts["materials"]) == 3
				and int(kind_counts["props"]) == 3
				and int(kind_counts["rooms"]) == 2
				and int(kind_counts["recipes"]) == 1
				and int(kind_counts["buildings"]) == 1
				and int(kind_counts["tech"]) == 1,
			"batch.kind_counts",
			str(kind_counts)
		)
		for case_entry in _cases():
			var case_key := str(case_entry["kind"]) + "/" + str(case_entry["id"])
			_ok(seen_batch.has(case_key), "batch.has." + str(case_entry["kind"]), case_key)

	# Kind and namespace filters.
	for filter_spec in [
		["materials", 3],
		["props", 3],
		["rooms", 2],
		["recipes", 1],
		["buildings", 1],
		["tech", 1],
	]:
		var filter_kind: String = str(filter_spec[0])
		var filter_expected := int(filter_spec[1])
		var filtered := _json(
			core.content_definitions_json(filter_kind, "", "", 0),
			"filter." + filter_kind
		)
		_ok(str(filtered.get("status", "")) == "ok", "filter.%s.status" % filter_kind)
		_ok(str(filtered.get("kind", "")) == filter_kind, "filter.%s.kind" % filter_kind)
		_ok(
			_strings(filtered.get("kinds", [])) == [filter_kind],
			"filter.%s.kinds" % filter_kind,
			str(filtered.get("kinds"))
		)
		_ok(
			int(filtered.get("total", -1)) == filter_expected,
			"filter.%s.total" % filter_kind,
			str(filtered)
		)
		_ok(
			int(filtered.get("count", -1)) == filter_expected,
			"filter.%s.count" % filter_kind
		)
		var filtered_entries = filtered.get("entries", [])
		_ok(
			typeof(filtered_entries) == TYPE_ARRAY and filtered_entries.size() == filter_expected,
			"filter.%s.entries" % filter_kind
		)
		if typeof(filtered_entries) == TYPE_ARRAY:
			for filtered_item in filtered_entries:
				_ok(
					str(filtered_item.get("kind", "")) == filter_kind,
					"filter.%s.entry_kind" % filter_kind
				)

	for ns_filter in ["copper", "copper:age"]:
		var ns_page := _json(
			core.content_definitions_json("", ns_filter, "", 0),
			"namespace." + ns_filter
		)
		_ok(str(ns_page.get("status", "")) == "ok", "namespace.%s.status" % ns_filter)
		_ok(str(ns_page.get("namespace", "")) == ns_filter, "namespace.%s.echo" % ns_filter)
		_ok(int(ns_page.get("total", -1)) == 11, "namespace.%s.total" % ns_filter)
		_ok(int(ns_page.get("count", -1)) == 11, "namespace.%s.count" % ns_filter)

	var prefix_page := _json(core.content_definitions_json("", "copper:smel", "", 0), "namespace.prefix")
	_ok(str(prefix_page.get("status", "")) == "ok", "namespace.prefix.status")
	_ok(int(prefix_page.get("total", -1)) == 4, "namespace.prefix.total", str(prefix_page))
	_ok(int(prefix_page.get("count", -1)) == 4, "namespace.prefix.count")

	var absent_page := _json(core.content_definitions_json("", "other", "", 0), "namespace.absent")
	_ok(str(absent_page.get("status", "")) == "ok", "namespace.absent.status")
	_ok(str(absent_page.get("pack_id", "")) == PACK_ID, "namespace.absent.pack_id")
	_ok(int(absent_page.get("total", -1)) == 0, "namespace.absent.total")
	_ok(int(absent_page.get("count", -1)) == 0, "namespace.absent.count")
	var absent_entries = absent_page.get("entries", [])
	_ok(
		typeof(absent_entries) == TYPE_ARRAY and absent_entries.is_empty(),
		"namespace.absent.entries"
	)

	# Cursor pagination: pages concatenate to the full deterministic listing.
	var page_cursor := ""
	var page_count := 0
	var page_total := 0
	var page_seen := {}
	var page_collected: Array = []
	while true:
		var page := _json(
			core.content_definitions_json("", "", page_cursor, 2),
			"page"
		)
		page_count += 1
		_ok(page_count <= 20, "page.terminates")
		if page_count > 20:
			break
		page_total = int(page.get("total", -1))
		var page_entries = page.get("entries", [])
		_ok(page_total == 11, "page.total", str(page))
		_ok(
			typeof(page_entries) == TYPE_ARRAY
				and page_entries.size() > 0
				and page_entries.size() <= 2,
			"page.size",
			str(page_entries)
		)
		if typeof(page_entries) == TYPE_ARRAY:
			_ok(int(page.get("count", -1)) == page_entries.size(), "page.count")
		_ok(int(page.get("limit", -1)) == 2, "page.limit")
		if page_cursor.is_empty():
			_ok(page.get("after") == null, "page.after_null")
		else:
			_ok(str(page.get("after", "")) == page_cursor, "page.after_echo")
		var next_value = page.get("next_after", null)
		var has_next := next_value != null
		_ok(bool(page.get("truncated", not has_next)) == has_next, "page.truncated_matches")
		if typeof(page_entries) == TYPE_ARRAY:
			for page_item in page_entries:
				var page_key := str(page_item.get("kind", "")) + "/" + str(page_item.get("id", ""))
				_ok(not page_seen.has(page_key), "page.no_duplicate", page_key)
				page_seen[page_key] = true
				page_collected.append(page_item)
		if has_next:
			page_cursor = str(next_value)
		else:
			break
	_ok(page_count == 6, "page.count_pages", str(page_count))
	_ok(page_total == 11, "page.final_total", str(page_total))
	_ok(page_seen.size() == 11, "page.unique", str(page_seen.size()))
	_ok(page_collected.size() == 11, "page.collected", str(page_collected.size()))
	if typeof(batch_entries) == TYPE_ARRAY:
		_ok(
			JSON.stringify(page_collected) == JSON.stringify(batch_entries),
			"page.continuity"
		)

	# Limit clamps and stable error shapes.
	var one_page := _json(core.content_definitions_json("", "", "", 1), "bounds.one")
	_ok(int(one_page.get("count", -1)) == 1, "bounds.one.count")
	_ok(bool(one_page.get("truncated", false)) == true, "bounds.one.truncated")
	_ok(
		str(one_page.get("next_after", "")) == "materials:copper:copper_ingot",
		"bounds.one.next_after",
		str(one_page.get("next_after"))
	)
	var max_page := _json(core.content_definitions_json("", "", "", 201), "bounds.max")
	_ok(str(max_page.get("status", "")) == "ok", "bounds.max.status")
	_ok(int(max_page.get("limit", -1)) == 200, "bounds.max.limit", str(max_page))
	_ok(int(max_page.get("count", -1)) == 11, "bounds.max.count")
	_ok(bool(max_page.get("truncated", true)) == false, "bounds.max.truncated")
	var bounds_bad_kind := _json(
		core.content_definitions_json("unknown", "", "", 0),
		"bounds.bad_kind"
	)
	_ok(str(bounds_bad_kind.get("code", "")) == "content.definition_kind", "bounds.bad_kind")
	var bounds_bad_limit := _json(
		core.content_definitions_json("", "", "", -1),
		"bounds.bad_limit"
	)
	_ok(str(bounds_bad_limit.get("code", "")) == "content.definition_limit", "bounds.bad_limit")
	var bounds_bad_cursor := _json(
		core.content_definitions_json("", "", "materials", 0),
		"bounds.bad_cursor"
	)
	_ok(
		str(bounds_bad_cursor.get("code", "")) == "content.definition_cursor",
		"bounds.bad_cursor"
	)
	var bounds_bad_cursor_kind := _json(
		core.content_definitions_json("", "", "unknown:x", 0),
		"bounds.bad_cursor_kind"
	)
	_ok(
		str(bounds_bad_cursor_kind.get("code", "")) == "content.definition_cursor",
		"bounds.bad_cursor_kind"
	)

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
	var cleared_batch := _json(core.content_definitions_json("", "", "", 0), "cleared_batch")
	_ok(str(cleared_batch.get("status", "")) == "ok", "cleared_batch.status", str(cleared_batch))
	_ok(cleared_batch.get("pack_id") == null, "cleared_batch.pack_id_null")
	_ok(cleared_batch.get("checksum") == null, "cleared_batch.checksum_null")
	_ok(int(cleared_batch.get("total", -1)) == 0, "cleared_batch.total")
	_ok(int(cleared_batch.get("count", -1)) == 0, "cleared_batch.count")
	_ok(bool(cleared_batch.get("truncated", true)) == false, "cleared_batch.truncated")
	_ok(cleared_batch.get("next_after") == null, "cleared_batch.next_after_null")
	var cleared_entries = cleared_batch.get("entries", [])
	_ok(
		typeof(cleared_entries) == TYPE_ARRAY and cleared_entries.is_empty(),
		"cleared_batch.entries"
	)

	if not failures.is_empty():
		print("CONTENT_DEFINITIONS_FAILURES %s" % " | ".join(failures))
		print("CONTENT_DEFINITIONS status=fail checks=%d" % checks)
		quit(1)
		return
	print(
		"CONTENT_DEFINITIONS status=ok checks=%d kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1"
		% checks
	)
	print("CONTENT_DEFINITIONS_SMOKE OK")
	quit(0)
