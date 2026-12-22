extends Node

## Headless contract for deterministic sort modes in the resource-pack
## preview list (docs/06 §6.0).
##
## Fixed synthetic rows exercise:
##   - Default: exact loader order preserved (ID ascending, never re-sorted);
##   - Name: case-insensitive display name ascending, tie-break ID then name;
##   - Source: namespace ascending, then ID then name;
##   - Files / Size: declared override count and summed asset bytes
##     descending, then ID then name;
##   - input-order determinism for every mode and unknown/empty mode aliases.
##
## The real two-pack fixture stack then proves Default still equals the legacy
## `pack_ids()` order, row copies carry file counts, and every mode is a
## permutation. The preview scene (in `smoke_mode`) proves the displayed list
## is the active order for every mode, the focusable Sort row cycles with
## Enter/Left/Right/D-pad and joins the focus ring with the list, EN/DE
## indicators and bounded a11y copy resolve, and cycling writes nothing.
##
## Run with `--headless`; prints exactly:
##   RESOURCE_PACKS_SORT status=ok checks=<n> default=1 name=1 source=1 files=1 size=1 cycle=1 tie=1 display=1 focus=1 i18n=1 readonly=1

const ResourcePacks = preload("res://resource_packs.gd")
const ResourcePreviewScene = preload("res://resource_preview.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const FIXTURE_ROOT := "res://tests/resource_packs"
const ALPHA_ROOT := FIXTURE_ROOT + "/alpha"
const BETA_ROOT := FIXTURE_ROOT + "/beta"
const A11Y_NAME_MAX := 120
const A11Y_DESC_MAX := 240
const SORT_KEYS := [
	"base.ui.resource_packs.sort",
	"base.ui.resource_packs.sort.default",
	"base.ui.resource_packs.sort.name",
	"base.ui.resource_packs.sort.source",
	"base.ui.resource_packs.sort.files",
	"base.ui.resource_packs.sort.size",
	"base.ui.resource_packs.sort.a11y",
	"base.ui.resource_packs.sort.a11y_desc",
	"base.ui.resource_packs.sort.announce",
	"base.ui.resource_packs.row",
]
const EXPECTED := {
	"default": ["alpha:extra", "alpha:ui", "beta:ui", "gamma:ui", "zeta:ui"],
	"name": ["alpha:extra", "alpha:ui", "beta:ui", "zeta:ui", "gamma:ui"],
	"source": ["alpha:extra", "alpha:ui", "beta:ui", "gamma:ui", "zeta:ui"],
	"files": ["beta:ui", "alpha:extra", "alpha:ui", "gamma:ui", "zeta:ui"],
	"size": ["gamma:ui", "zeta:ui", "beta:ui", "alpha:extra", "alpha:ui"],
}

var _checks := 0
var _failures: PackedStringArray = []
var _preview = null


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	await get_tree().process_frame
	_model_checks()
	_fixture_checks()
	await _ui_checks()
	_report()


# --- model checks ----------------------------------------------------------

## Deliberately shuffled: equal primary keys must fall back to ID then name,
## and Default must preserve this exact input order rather than re-sort it.
func _synthetic_rows() -> Array:
	return [
		{"id": "zeta:ui", "name": "Beta", "namespace": "zeta", "files": 2, "size": 30},
		{"id": "alpha:ui", "name": "alpha", "namespace": "alpha", "files": 2, "size": 10},
		{"id": "beta:ui", "name": "Alpha", "namespace": "beta", "files": 5, "size": 20},
		{"id": "alpha:extra", "name": "Alpha", "namespace": "alpha", "files": 2, "size": 10},
		{"id": "gamma:ui", "name": "gamma", "namespace": "gamma", "files": 2, "size": 40},
	]


func _ids(rows: Array) -> Array:
	var ids: Array = []
	for row in rows:
		ids.append(String(row["id"]))
	return ids


func _model_checks() -> void:
	var rows := _synthetic_rows()
	var reversed_rows: Array = rows.duplicate(true)
	reversed_rows.reverse()
	# The loader hands over ID-sorted rows; Default must keep exactly that.
	var loader_rows: Array = rows.duplicate(true)
	loader_rows.sort_custom(func(a, b): return String(a["id"]) < String(b["id"]))
	_check(_ids(ResourcePacks.sort_pack_rows(loader_rows, "default")) == EXPECTED["default"], "order.default")
	for mode in ResourcePacks.SORT_MODES:
		if mode == ResourcePacks.DEFAULT_SORT:
			continue
		var expected: Array = EXPECTED[mode]
		_check(_ids(ResourcePacks.sort_pack_rows(rows, mode)) == expected, "order." + mode)
		_check(
			_ids(ResourcePacks.sort_pack_rows(reversed_rows, mode)) == expected,
			"deterministic." + mode,
		)
	# Default returns the input untouched; unknown and empty modes alias it.
	_check(ResourcePacks.sort_pack_rows(rows, "default") == rows, "default.exact")
	_check(
		ResourcePacks.sort_pack_rows(reversed_rows, "default") == reversed_rows,
		"default.input_order",
	)
	_check(ResourcePacks.sort_pack_rows(rows, "bogus") == rows, "unknown.default")
	_check(ResourcePacks.sanitize_sort_mode("") == "default", "sanitize.empty")
	_check(ResourcePacks.sanitize_sort_mode("bogus") == "default", "sanitize.unknown")
	_check(ResourcePacks.next_sort_mode("bogus") == "name", "cycle.unknown_to_name")
	# Full cycle wraps back to Default.
	var mode := ResourcePacks.DEFAULT_SORT
	var cycle: Array = []
	for _index in ResourcePacks.SORT_MODES.size():
		mode = ResourcePacks.next_sort_mode(mode)
		cycle.append(mode)
	_check(
		cycle == ["name", "source", "files", "size", "default"],
		"cycle.order",
	)
	_check(
		ResourcePacks.sort_label_key("bogus")
			== "base.ui.resource_packs.sort.default",
		"label.unknown",
	)


# --- real fixture stack ----------------------------------------------------

func _fixture_checks() -> void:
	var packs := ResourcePacks.new()
	var status := packs.load_stack([BETA_ROOT, ALPHA_ROOT])
	_check(bool(status.get("ok", false)), "fixture.load")
	_check(packs.pack_ids() == ["alpha:ui", "beta:ui"], "fixture.legacy_order")
	_check(
		packs.sorted_pack_ids() == packs.pack_ids(),
		"fixture.default_matches_pack_ids",
	)
	_check(
		packs.sorted_pack_ids("name") == ["alpha:ui", "beta:ui"],
		"fixture.name",
	)
	_check(
		packs.sorted_pack_ids("source") == ["alpha:ui", "beta:ui"],
		"fixture.source",
	)
	_check(
		_ids(packs.sorted_pack_rows("name")) == packs.sorted_pack_ids("name"),
		"fixture.shared_order",
	)
	var rows := packs.pack_sort_rows()
	_check(rows.size() == 2, "fixture.row_count")
	_check(int(rows[0]["files"]) == 2, "fixture.alpha_files")
	_check(int(rows[1]["files"]) == 2, "fixture.beta_files")
	_check(
		_ids(ResourcePacks.sort_pack_rows(rows, "files")) == ["alpha:ui", "beta:ui"],
		"fixture.files_tie",
	)
	var size_ids := packs.sorted_pack_ids("size")
	_check(size_ids == _ids(ResourcePacks.sort_pack_rows(rows, "size")), "fixture.size_stable")
	size_ids.sort()
	_check(size_ids == ["alpha:ui", "beta:ui"], "fixture.size_permutation")


# --- preview scene integration --------------------------------------------

func _ui_checks() -> void:
	_preview = ResourcePreviewScene.instantiate()
	_preview.smoke_mode = true
	add_child(_preview)
	await get_tree().process_frame
	var before_files := _user_files()

	var status: Dictionary = _preview.load_packs([BETA_ROOT, ALPHA_ROOT])
	_check(bool(status.get("ok", false)), "ui.load")
	_check(_preview.sort_mode() == "default", "ui.default_mode")
	_check(_preview.displayed_pack_ids() == ["alpha:ui", "beta:ui"], "ui.default_display")
	_check(_preview.sort_indicator_text() == "Sort: Default", "ui.default_indicator")

	for mode in ResourcePacks.SORT_MODES:
		_check(_preview.set_sort_mode(mode), "ui.set." + mode)
		_check(
			_preview.displayed_pack_ids() == _preview.sorted_pack_ids(mode),
			"ui.display." + mode,
		)
		var export_ids: Array = []
		for row in _preview.export_rows():
			export_ids.append(String(row[0]))
		_check(export_ids == _preview.displayed_pack_ids(), "ui.export." + mode)
		var text_ids: Array = []
		var data_started := false
		for line in _preview.export_text().split("\n"):
			if line.is_empty() or line.begins_with("#"):
				continue
			if not data_started:
				data_started = true
				continue
			text_ids.append(String(line.split("\t")[0]))
		_check(text_ids == _preview.displayed_pack_ids(), "ui.export_text." + mode)
	_check(not _preview.set_sort_mode("bogus"), "ui.reject_unknown")
	_check(_preview.sort_mode() == "size", "ui.unknown_unchanged")

	# Enter/Space on the focused row and Left/Right both cycle.
	_preview.set_sort_mode("default")
	_preview.sort_button().pressed.emit()
	_check(_preview.sort_mode() == "name", "ui.button_cycle")
	_check(_preview.cycle_sort() == "source", "ui.method_cycle")

	_preview.sort_button().grab_focus()
	await get_tree().process_frame
	_check(
		get_viewport().gui_get_focus_owner() == _preview.sort_button(),
		"focus.sort",
	)
	_check(_preview.handle_pad("ui_right"), "focus.pad_right")
	_check(_preview.sort_mode() == "files", "focus.pad_right_mode")
	_check(_preview.handle_pad("ui_down"), "focus.pad_down")
	_check(
		get_viewport().gui_get_focus_owner() == _preview.pack_list(),
		"focus.list",
	)
	_check(_preview.handle_pad("ui_up"), "focus.pad_up")
	_check(
		get_viewport().gui_get_focus_owner() == _preview.sort_button(),
		"focus.sort_again",
	)
	var button: Button = _preview.sort_button()
	var list: ItemList = _preview.pack_list()
	var export_button: Button = _preview.export_button()
	_check(button.get_node(button.focus_neighbor_bottom) == list, "focus.ring_down")
	_check(button.get_node(button.focus_next) == list, "focus.ring_next")
	_check(button.get_node(button.focus_previous) == export_button, "focus.ring_previous")
	_check(list.get_node(list.focus_neighbor_top) == button, "focus.ring_up")
	_check(list.get_node(list.focus_previous) == button, "focus.ring_tab_back")
	_check(export_button.get_node(export_button.focus_next) == button, "focus.ring_wrap")

	# EN/DE indicator and bounded screen-reader copy.
	_preview.set_sort_mode("default")
	_preview.set_export_locale("en")
	_check(_preview.sort_indicator_text() == "Sort: Default", "i18n.en_indicator")
	_check(_preview.sort_mode_text("files") == "Files", "i18n.en_files")
	_preview.set_export_locale("de")
	_check(
		_preview.sort_indicator_text() == "Sortierung: Standard",
		"i18n.de_indicator",
	)
	_check(_preview.sort_mode_text("files") == "Dateien", "i18n.de_files")
	var i18n := WorldI18n.new("en")
	for key in SORT_KEYS:
		_check(i18n.has_key(key, "en"), "i18n.en." + key)
		_check(i18n.has_key(key, "de"), "i18n.de." + key)
	var snapshot: Dictionary = _preview.sort_a11y_snapshot()
	for field in snapshot:
		var value := String(snapshot[field])
		_check(not value.is_empty(), "a11y.nonempty." + field)
		_check(value.length() <= A11Y_DESC_MAX, "a11y.bounded." + field)
	_check(
		String(snapshot["button_name"]).length() <= A11Y_NAME_MAX,
		"a11y.name_bound",
	)

	# Session-only: cycling never writes to user://.
	_preview.set_sort_mode("size")
	_preview.cycle_sort()
	_check(_user_files() == before_files, "readonly.user_files")

	_preview.queue_free()
	await get_tree().process_frame


func _user_files() -> Array:
	var entries: Array = []
	for file in DirAccess.get_files_at("user://"):
		entries.append(String(file))
	for dir in DirAccess.get_directories_at("user://"):
		entries.append(String(dir) + "/")
	entries.sort()
	return entries


func _report() -> void:
	if _failures.is_empty():
		print(
			"RESOURCE_PACKS_SORT status=ok checks=%d default=1 name=1 source=1 files=1 size=1 cycle=1 tie=1 display=1 focus=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("RESOURCE_PACKS_SORT problem: %s" % failure)
	print(
		"RESOURCE_PACKS_SORT status=failed checks=%d failures=%d"
		% [_checks, _failures.size()]
	)
	get_tree().quit(1)
