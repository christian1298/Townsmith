extends Control

## Headless contract for data-only UI theme overrides from resource packs
## (docs/06 §6.5).
##
## Loads real fixture packs through the real resource-pack stack, applies the
## merged layer to the `UiTheme` autoload, and proves:
## - no pack (and an empty stack) leaves the base theme;
## - a valid document overrides only the allowlisted tokens;
## - merging is per token and later pack IDs win, independent of input order;
## - unknown keys, bad hex, wrong types, and out-of-range components are
##   rejected with a bounded diagnostic and the base theme stays intact;
## - one invalid document rejects the whole layer (no partial merge);
## - unloading restores the base theme;
## - the same stack applies deterministically.
##
## Run:
##   godot --headless --path godot res://pack_theme_smoke.tscn
##
## Success markers:
##   PACK_THEME status=ok checks=<n> valid=1 merge=1 invalid=1 base=1 unload=1 deterministic=1
##   PACK_THEME_LAYER tokens=<n> checksum=<16 hex>

const Design = preload("res://ui_theme.gd")
const ResourcePacks = preload("res://resource_packs.gd")
const PackTheme = preload("res://pack_theme.gd")

const FIXTURE_ROOT := "res://tests/resource_packs/pack_theme"
const ALPHA_ROOT := FIXTURE_ROOT + "/alpha"
const ZETA_ROOT := FIXTURE_ROOT + "/zeta"
const UNKNOWN_ROOT := FIXTURE_ROOT + "/invalid_unknown"
const HEX_ROOT := FIXTURE_ROOT + "/invalid_hex"
const TYPE_ROOT := FIXTURE_ROOT + "/invalid_type"
const RANGE_ROOT := FIXTURE_ROOT + "/invalid_range"
const SCHEMA_PATH := "res://ui_theme_schema.json"
const SCHEMA_FIXTURE := "res://tests/resource_packs/ui_theme_schema/ui_theme_schema.fixture.json"
const GLOW_DOCUMENT := "res://tests/resource_packs/ui_theme_schema/glow_theme.json"
const ACCENT_DOCUMENT := "res://tests/resource_packs/ui_theme_schema/accent_theme.json"

const ALPHA_ACCENT := Color("#d0662b")
const ALPHA_SURFACE := Color("#1a2230")
const ALPHA_BORDER := Color("#4a5a6a")
const ZETA_ACCENT := Color("#22c55e")
const ZETA_HOVER := Color(0.29, 0.87, 0.5, 1.0)

const SECTIONS := ["valid", "merge", "invalid", "base", "unload", "deterministic"]

var _checks := 0
var _failures: PackedStringArray = []
var _sections: Dictionary = {}
var _layer_tokens := 0
var _layer_checksum := ""


func _ready() -> void:
	_run("base", _check_base)
	_run("valid", _check_valid)
	_run("merge", _check_merge)
	_run("invalid", _check_invalid)
	_run("unload", _check_unload)
	_run("deterministic", _check_determinism)
	_report()


func _run(section: String, task: Callable) -> void:
	var before := _failures.size()
	task.call()
	_sections[section] = _failures.size() == before


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _report() -> void:
	for failure in _failures:
		print("PACK_THEME_FAIL ", failure)
	var parts := PackedStringArray()
	parts.append("PACK_THEME status=%s" % ("ok" if _failures.is_empty() else "failed"))
	parts.append("checks=%d" % _checks)
	for section in SECTIONS:
		parts.append("%s=%d" % [section, 1 if _sections.get(section, false) else 0])
	print(" ".join(parts))
	if _failures.is_empty():
		print("PACK_THEME_LAYER tokens=%d checksum=%s" % [_layer_tokens, _layer_checksum])
	get_tree().quit(0 if _failures.is_empty() else 1)


# --- Shared helpers --------------------------------------------------------

func _ui_theme():
	return get_node_or_null("/root/UiTheme")


func _stack(paths: Array) -> ResourcePacks:
	var packs := ResourcePacks.new()
	var status := packs.load_stack(paths)
	_check(
		bool(status.get("ok", false)),
		"stack.load:%s" % str(status.get("error_code", ""))
	)
	return packs


func _apply(packs: ResourcePacks) -> void:
	var autoload = _ui_theme()
	if not _check(autoload != null, "apply.autoload"):
		return
	var result: Dictionary = autoload.apply_pack_theme(packs.theme_overrides())
	_check(bool(result.get("ok", false)), "apply.result")


func _primary_bg() -> Color:
	var autoload = _ui_theme()
	if autoload == null or autoload.applied_theme == null:
		return Color.TRANSPARENT
	var style := autoload.applied_theme.get_stylebox("normal", "PrimaryButton") as StyleBoxFlat
	return style.bg_color if style != null else Color.TRANSPARENT


func _layer_signature(colors: Dictionary) -> String:
	var keys: Array = colors.keys()
	keys.sort()
	var parts := PackedStringArray()
	for key in keys:
		var color: Color = colors[key]
		parts.append("%s=%s" % [str(key), color.to_html(true)])
	return "\n".join(parts).sha256_text().substr(0, 16)


# --- Base theme ------------------------------------------------------------

func _check_base() -> void:
	var autoload = _ui_theme()
	if not _check(autoload != null, "base.autoload"):
		return
	var root_theme: Theme = get_tree().root.theme
	autoload.clear_pack_theme()
	_check(get_tree().root.theme == root_theme, "base.clear_is_noop")
	_check(not Design.has_pack_colors(), "base.no_pack_colors")
	_check(Design.pack_colors().is_empty(), "base.empty_layer")
	var palette := Design.palette()
	_check(palette["accent"] == Design.ACCENT, "base.accent")
	_check(palette["surface"] == Design.SURFACE, "base.surface")
	_check(palette["border"] == Design.BORDER, "base.border")
	_check(palette["text"] == Design.TEXT, "base.text")
	_check(Design.pack_token_keys() == PackTheme.allowed_colors(), "base.allowlist_match")
	_check(Design.pack_token_keys().size() == 6, "base.allowlist_size")

	# The runtime rules come from the shipped schema file, not from constants.
	var shipped: Variant = JSON.parse_string(FileAccess.get_file_as_string(SCHEMA_PATH))
	if _check(typeof(shipped) == TYPE_DICTIONARY, "schema.parsed"):
		var runtime := PackTheme.schema()
		_check(not runtime.is_empty(), "schema.loaded")
		_check(
			int(runtime.get("max_bytes", -1)) == int(shipped["max_bytes"]),
			"schema.max_bytes"
		)
		_check(
			int(runtime.get("format_version", -1)) == int(shipped["format_version"]),
			"schema.format_version"
		)
		var tokens: Array = []
		for token in shipped["allowed_colors"]:
			tokens.append(str(token))
		tokens.sort()
		_check(PackTheme.allowed_colors() == tokens, "schema.allowlist")
		var lengths: Array = []
		for length in shipped["array"]["lengths"]:
			lengths.append(int(length))
		_check(
			runtime.get("array", {}).get("lengths", []) == lengths,
			"schema.array_lengths"
		)
	_check(autoload.applied_theme != null, "base.applied")
	_check(get_tree().root.theme == autoload.applied_theme, "base.root_theme")
	_check(_primary_bg() == Design.ACCENT, "base.primary")

	var empty := ResourcePacks.new()
	var empty_status := empty.load_stack([])
	_check(bool(empty_status.get("ok", false)), "base.empty_stack")
	_check(empty.theme_overrides().is_empty(), "base.empty_theme")
	_check(bool(empty.theme_status().get("ok", false)), "base.empty_status")


# --- Valid document --------------------------------------------------------

func _check_valid() -> void:
	var packs := _stack([ALPHA_ROOT])
	var status := packs.theme_status()
	_check(bool(status.get("ok", false)), "valid.status")
	_check(int(status.get("tokens", 0)) == 3, "valid.tokens=%d" % int(status.get("tokens", 0)))
	_check(packs.theme_sources().get("accent", "") == "theme:alpha", "valid.source")
	var autoload = _ui_theme()
	var root_before: Theme = get_tree().root.theme
	_apply(packs)
	_check(get_tree().root.theme == root_before, "valid.root_instance_stable")
	var reapplied: Dictionary = autoload.apply_pack_theme(packs.theme_overrides())
	_check(not bool(reapplied.get("changed", true)), "valid.reapply_noop")
	_check(get_tree().root.theme == root_before, "valid.reapply_instance_stable")
	_check(Design.has_pack_colors(), "valid.layer")
	var palette := Design.palette()
	_check(palette["accent"] == ALPHA_ACCENT, "valid.accent=%s" % (palette["accent"] as Color).to_html(false))
	_check(palette["surface"] == ALPHA_SURFACE, "valid.surface")
	_check(palette["border"] == ALPHA_BORDER, "valid.border")
	_check(palette["text"] == Design.TEXT, "valid.untouched_text")
	_check(palette["accent_hover"] == Design.ACCENT_HOVER, "valid.untouched_hover")
	var light := Design.palette_for(Design.MODE_LIGHT)
	_check(light["accent"] == ALPHA_ACCENT, "valid.light_layered")
	_check(light["surface"] == ALPHA_SURFACE, "valid.light_surface")
	_check(light["text"] == Design.LIGHT_TEXT, "valid.light_untouched")
	_check(_primary_bg() == ALPHA_ACCENT, "valid.primary")
	if _check(autoload != null and autoload.applied_theme != null, "valid.applied"):
		var panel := autoload.applied_theme.get_stylebox("panel", "PanelContainer") as StyleBoxFlat
		_check(panel != null and panel.bg_color == ALPHA_SURFACE, "valid.panel")
		_check(get_tree().root.theme == autoload.applied_theme, "valid.root")


# --- Merge and precedence --------------------------------------------------

func _check_merge() -> void:
	var forward := _stack([ALPHA_ROOT, ZETA_ROOT])
	var backward := _stack([ZETA_ROOT, ALPHA_ROOT])
	_check(forward.pack_ids() == ["theme:alpha", "theme:zeta"], "merge.id_order")
	_check(backward.pack_ids() == forward.pack_ids(), "merge.input_order_irrelevant")
	var merged := forward.theme_overrides()
	_check(merged == backward.theme_overrides(), "merge.same_tokens")
	_check(merged.get("accent", Color.TRANSPARENT) == ZETA_ACCENT, "merge.later_wins")
	_check(merged.get("surface", Color.TRANSPARENT) == ALPHA_SURFACE, "merge.earlier_kept")
	var hover: Color = merged.get("accent_hover", Color.TRANSPARENT)
	_check(hover.is_equal_approx(ZETA_HOVER), "merge.array_color")
	_check(forward.theme_sources().get("accent", "") == "theme:zeta", "merge.source_later")
	_check(forward.theme_sources().get("surface", "") == "theme:alpha", "merge.source_earlier")
	_apply(forward)
	_check(Design.palette()["accent"] == ZETA_ACCENT, "merge.applied_accent")
	_check(Design.palette()["surface"] == ALPHA_SURFACE, "merge.applied_surface")


# --- Invalid documents -----------------------------------------------------

func _check_invalid() -> void:
	var cases := [
		[UNKNOWN_ROOT, "unknown"],
		[HEX_ROOT, "hex"],
		[TYPE_ROOT, "type"],
		[RANGE_ROOT, "range"],
	]
	var autoload = _ui_theme()
	for entry in cases:
		var root := String(entry[0])
		var label := String(entry[1])
		# Start from a valid layer so the rejection is observable.
		_apply(_stack([ALPHA_ROOT]))
		_check(Design.palette()["accent"] == ALPHA_ACCENT, "invalid.%s.precondition" % label)
		var packs := _stack([root])
		var status := packs.theme_status()
		_check(not bool(status.get("ok", true)), "invalid.%s.status" % label)
		_check(
			String(status.get("error_code", "")) == "pack_theme.invalid",
			"invalid.%s.code=%s" % [label, str(status.get("error_code", ""))]
		)
		var message := String(status.get("error", ""))
		_check(not message.is_empty(), "invalid.%s.message" % label)
		_check(message.length() <= 200, "invalid.%s.bounded=%d" % [label, message.length()])
		_check(packs.theme_overrides().is_empty(), "invalid.%s.no_colors" % label)
		if autoload != null:
			autoload.apply_pack_theme(packs.theme_overrides())
		_check(Design.palette()["accent"] == Design.ACCENT, "invalid.%s.base_intact" % label)
		_check(_primary_bg() == Design.ACCENT, "invalid.%s.root_intact" % label)

	# One invalid document rejects the whole merge: alpha's valid tokens are
	# not applied partially.
	var mixed := _stack([ALPHA_ROOT, HEX_ROOT])
	_check(not bool(mixed.theme_status().get("ok", true)), "invalid.mixed.status")
	_check(mixed.theme_overrides().is_empty(), "invalid.mixed.no_partial")
	_check(
		String(mixed.theme_status().get("error", "")).contains("theme:bad_hex"),
		"invalid.mixed.names_pack"
	)

	# The schema is the only source of the allowlist: the fixture schema
	# renames `accent` to `glow` and flips which documents are accepted. The
	# Rust test reads the same fixture.
	var fixture_text := FileAccess.get_file_as_string(SCHEMA_FIXTURE)
	_check(PackTheme.set_schema_for_test(fixture_text), "schema.fixture.parsed")
	_check(
		bool(PackTheme.load_document(GLOW_DOCUMENT).get("ok", false)),
		"schema.fixture.renamed"
	)
	_check(
		not bool(PackTheme.load_document(ACCENT_DOCUMENT).get("ok", true)),
		"schema.fixture.original"
	)
	_check(not PackTheme.set_schema_for_test("{ not json"), "schema.fixture.invalid")
	_check(
		not bool(PackTheme.load_document(GLOW_DOCUMENT).get("ok", true)),
		"schema.fixture.invalid_closed"
	)
	PackTheme.reset_schema()
	_check(PackTheme.allowed_colors().has("accent"), "schema.fixture.restored")


# --- Unload restores base ---------------------------------------------------

func _check_unload() -> void:
	var packs := _stack([ALPHA_ROOT, ZETA_ROOT])
	_apply(packs)
	_check(Design.has_pack_colors(), "unload.applied")
	var root_before: Theme = get_tree().root.theme
	var empty := _stack([])
	_apply(empty)
	_check(get_tree().root.theme == root_before, "unload.root_instance_stable")
	_check(not Design.has_pack_colors(), "unload.cleared")
	var palette := Design.palette()
	_check(palette["accent"] == Design.ACCENT, "unload.accent")
	_check(palette["surface"] == Design.SURFACE, "unload.surface")
	_check(palette["border"] == Design.BORDER, "unload.border")
	_check(_primary_bg() == Design.ACCENT, "unload.primary")
	var autoload = _ui_theme()
	if _check(autoload != null and autoload.applied_theme != null, "unload.applied_theme"):
		var panel := autoload.applied_theme.get_stylebox("panel", "PanelContainer") as StyleBoxFlat
		_check(panel != null and panel.bg_color == Design.SURFACE, "unload.panel")


# --- Determinism -----------------------------------------------------------

func _check_determinism() -> void:
	var signatures: Array = []
	for _run_index in 2:
		_apply(_stack([ZETA_ROOT, ALPHA_ROOT]))
		signatures.append(_layer_signature(Design.pack_colors()))
	_check(signatures[0] == signatures[1], "deterministic.repeat")
	_apply(_stack([ALPHA_ROOT, ZETA_ROOT]))
	_check(_layer_signature(Design.pack_colors()) == signatures[0], "deterministic.input_order")
	_layer_tokens = Design.pack_colors().size()
	_layer_checksum = signatures[0]
	var autoload = _ui_theme()
	if autoload != null:
		autoload.clear_pack_theme()
	_check(not Design.has_pack_colors(), "deterministic.cleared")
