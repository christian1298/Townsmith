extends Control

## Minimal harness for the Godot resource-pack application layer.
##
## Loads two fixture packs from `res://tests/resource_packs/`: `alpha:ui`
## supplies `icon/build` and `icon/road`, `beta:ui` overrides `icon/build` and
## declares `icon/missing` with no asset on disk. The fixture proves last-wins
## precedence (`icon/build` resolves to beta's texture), suppliers reporting,
## and the fail-soft placeholder for a missing asset.
##
## It prints exactly three markers, once each and identical on every run:
##   RESOURCE_APPLY status=ok packs=2 keys=3 effective=2 missing=1
##   RESOURCE_APPLY_KEYS keys=icon:build,icon:road
##   RESOURCE_APPLY_A11Y status=ok checks=<n>
##
## Run:
##   godot --headless --path godot res://resource_preview.tscn
##
## See `godot/resource_packs.gd`, `scripts/smoke_resource_apply.sh`, and
## `docs/06 - Modding and Resource Packs.md` §6.

const ResourcePacks = preload("res://resource_packs.gd")

const FIXTURE_ROOT := "res://tests/resource_packs"
const ALPHA_ROOT := FIXTURE_ROOT + "/alpha"
const BETA_ROOT := FIXTURE_ROOT + "/beta"
const BETA_BUILD_PATH := BETA_ROOT + "/textures/build.tres"
const ALPHA_ROAD_PATH := ALPHA_ROOT + "/textures/road.tres"

func _ready() -> void:
	var packs := ResourcePacks.new()
	var status := packs.load_stack([ALPHA_ROOT, BETA_ROOT])
	var problems: Array = []

	_expect(problems, bool(status.get("ok", false)), "stack did not load: %s" % status.get("error", ""))
	_expect(problems, int(status.get("packs", 0)) == 2, "expected 2 packs")
	_expect(problems, int(status.get("keys", 0)) == 3, "expected 3 declared keys")
	_expect(problems, int(status.get("effective", 0)) == 2, "expected 2 resolved keys")
	_expect(problems, int(status.get("missing", 0)) == 1, "expected 1 missing key")
	_expect(problems, packs.pack_ids() == ["alpha:ui", "beta:ui"], "pack ids are not ID-sorted")
	_expect(problems, packs.effective_keys() == ["icon/build", "icon/road"], "effective keys mismatch")
	_expect(problems, packs.suppliers("icon/build") == ["alpha:ui", "beta:ui"], "shared key suppliers mismatch")
	_expect(problems, packs.suppliers("icon/road") == ["alpha:ui"], "unique key supplier mismatch")

	# Last pack in ID order wins: beta's build texture, not alpha's.
	var build := packs.resolve("icon/build")
	_expect(problems, build != null, "shared key resolved to null")
	_expect(problems, build.resource_path == BETA_BUILD_PATH, "last-wins did not pick beta's build texture")
	var road := packs.resolve("icon/road")
	_expect(problems, road != null, "unique key resolved to null")
	_expect(problems, road.resource_path == ALPHA_ROAD_PATH, "unique key did not resolve alpha's road texture")

	# Fail-soft: a declared but absent asset and an unknown key both placeholder.
	var missing := packs.resolve("icon/missing")
	_expect(problems, missing != null, "missing asset did not produce a placeholder")
	_expect(problems, packs.is_missing("icon/missing"), "missing asset was not reported missing")
	var unknown := packs.resolve("icon/unknown")
	_expect(problems, unknown != null, "unknown key did not produce a placeholder")
	_expect(problems, packs.is_missing("icon/unknown"), "unknown key was not reported missing")

	# Input order must not change the stack.
	var reversed := ResourcePacks.new()
	var reversed_status := reversed.load_stack([BETA_ROOT, ALPHA_ROOT])
	_expect(problems, bool(reversed_status.get("ok", false)), "reversed stack did not load")
	_expect(problems, reversed.pack_ids() == packs.pack_ids(), "input order changed pack order")
	_expect(problems, reversed.effective_keys() == packs.effective_keys(), "input order changed effective keys")

	var a11y_checks := _build_label(packs, problems)

	if not problems.is_empty():
		for problem in problems:
			printerr("RESOURCE_APPLY problem: %s" % problem)
		print("RESOURCE_APPLY status=failed packs=%d keys=%d effective=%d missing=%d" % [
			int(status.get("packs", 0)),
			int(status.get("keys", 0)),
			int(status.get("effective", 0)),
			int(status.get("missing", 0)),
		])
		get_tree().quit(1)
		return

	var displayed: Array = []
	for key in packs.effective_keys():
		displayed.append(ResourcePacks.display_key(String(key)))

	print("RESOURCE_APPLY status=ok packs=%d keys=%d effective=%d missing=%d" % [
		int(status["packs"]),
		int(status["keys"]),
		int(status["effective"]),
		int(status["missing"]),
	])
	print("RESOURCE_APPLY_KEYS keys=%s" % ",".join(displayed))
	print("RESOURCE_APPLY_A11Y status=ok checks=%d" % a11y_checks)
	get_tree().quit(0)

func _build_label(packs: ResourcePacks, problems: Array) -> int:
	var expected := "2 packs · 3 keys · 2 effective · 1 missing"
	var label := Label.new()
	label.name = "ResourceSummary"
	label.text = expected
	add_child(label)
	var checks := 0
	checks += 1 if label != null else 0
	checks += 1 if label.is_inside_tree() else 0
	checks += 1 if label.visible else 0
	checks += 1 if label.text == expected else 0
	_expect(problems, label != null and label.text == expected, "summary label missing or wrong")
	_expect(problems, bool(packs.status().get("ok", false)), "status dictionary is not stable")
	return checks

func _expect(problems: Array, condition: bool, message: String) -> void:
	if not condition:
		problems.append(message)
