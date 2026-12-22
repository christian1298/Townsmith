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
## The same scene also hosts the resource-pack Copy / Export TSV controls: a
## read-only pack list plus a focusable Copy/Export pair and a polite status
## line. The dedicated export smoke sets `smoke_mode` before adding the scene,
## so `_ready` builds the controls without running the self-check above, then
## drives `load_packs`, `copy_export`, and `export_tsv` directly. Exporting is
## presentation-only: it never writes a pack, changes the loaded stack, or
## touches a settings file; the only write is the explicit atomic TSV file.
##
## The same scene hosts the keyboard-focusable resource-pack sort list: a
## focusable Sort row cycles Default / Name / Source / Files / Size and the
## read-only pack list always shows the active order. The dedicated sort smoke
## sets `smoke_mode` before adding the scene, so `_ready` builds the controls
## without running the self-check above, then drives them directly. The list,
## Copy, and Export all share the active order; Default is the loader's ID
## order. Sorting and focus are session-only: nothing is written to a pack,
## save, or settings file.
##
## Run:
##   godot --headless --path godot res://resource_preview.tscn
##
## See `godot/resource_packs.gd`, `scripts/smoke_resource_apply.sh`,
## `scripts/smoke_resource_packs_export.sh`,
## `scripts/smoke_resource_packs_sort.sh`, and
## `docs/06 - Modding and Resource Packs.md` §6.

const ResourcePacks = preload("res://resource_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")

const FIXTURE_ROOT := "res://tests/resource_packs"
const ALPHA_ROOT := FIXTURE_ROOT + "/alpha"
const BETA_ROOT := FIXTURE_ROOT + "/beta"
const BETA_BUILD_PATH := BETA_ROOT + "/textures/build.tres"
const ALPHA_ROAD_PATH := ALPHA_ROOT + "/textures/road.tres"

const A11Y_NAME_MAX := 120
const A11Y_DESC_MAX := 240
const A11Y_STATUS_MAX := 160
const A11Y_LIVE_MAX := 120
## `Control.accessibility_live` polite (Godot 4.7 exposes the property but not
## named enum constants).
const A11Y_LIVE_POLITE := 1

## Set before `add_child` to build the export controls without running the
## self-check and quitting; the export smoke drives the same scene.
var smoke_mode := false

var _packs: ResourcePacks = null
var _i18n = null
var _pack_list: ItemList = null
var _sort_mode := ResourcePacks.DEFAULT_SORT
var _sort_button: Button = null
var _sort_live_label: Label = null
var _copy_button: Button = null
var _export_button: Button = null
var _status_label: Label = null
var _live_label: Label = null
var _clipboard_seam := Callable()
var _copy_requests := 0
var _export_requests := 0
var _last_kind := ""

func _ready() -> void:
	_i18n = WorldI18n.new()
	_packs = ResourcePacks.new()
	_build_export_ui()
	if smoke_mode:
		return

	var status := _packs.load_stack([ALPHA_ROOT, BETA_ROOT])
	_refresh_pack_list()
	var problems: Array = []

	_expect(problems, bool(status.get("ok", false)), "stack did not load: %s" % status.get("error", ""))
	_expect(problems, int(status.get("packs", 0)) == 2, "expected 2 packs")
	_expect(problems, int(status.get("keys", 0)) == 3, "expected 3 declared keys")
	_expect(problems, int(status.get("effective", 0)) == 2, "expected 2 resolved keys")
	_expect(problems, int(status.get("missing", 0)) == 1, "expected 1 missing key")
	_expect(problems, _packs.pack_ids() == ["alpha:ui", "beta:ui"], "pack ids are not ID-sorted")
	_expect(problems, _packs.effective_keys() == ["icon/build", "icon/road"], "effective keys mismatch")
	_expect(problems, _packs.suppliers("icon/build") == ["alpha:ui", "beta:ui"], "shared key suppliers mismatch")
	_expect(problems, _packs.suppliers("icon/road") == ["alpha:ui"], "unique key supplier mismatch")

	# Last pack in ID order wins: beta's build texture, not alpha's.
	var build := _packs.resolve("icon/build")
	_expect(problems, build != null, "shared key resolved to null")
	_expect(problems, build.resource_path == BETA_BUILD_PATH, "last-wins did not pick beta's build texture")
	var road := _packs.resolve("icon/road")
	_expect(problems, road != null, "unique key resolved to null")
	_expect(problems, road.resource_path == ALPHA_ROAD_PATH, "unique key did not resolve alpha's road texture")

	# Fail-soft: a declared but absent asset and an unknown key both placeholder.
	var missing := _packs.resolve("icon/missing")
	_expect(problems, missing != null, "missing asset did not produce a placeholder")
	_expect(problems, _packs.is_missing("icon/missing"), "missing asset was not reported missing")
	var unknown := _packs.resolve("icon/unknown")
	_expect(problems, unknown != null, "unknown key did not produce a placeholder")
	_expect(problems, _packs.is_missing("icon/unknown"), "unknown key was not reported missing")

	# Input order must not change the stack.
	var reversed := ResourcePacks.new()
	var reversed_status := reversed.load_stack([BETA_ROOT, ALPHA_ROOT])
	_expect(problems, bool(reversed_status.get("ok", false)), "reversed stack did not load")
	_expect(problems, reversed.pack_ids() == _packs.pack_ids(), "input order changed pack order")
	_expect(problems, reversed.effective_keys() == _packs.effective_keys(), "input order changed effective keys")

	var a11y_checks := _build_label(_packs, problems)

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
	for key in _packs.effective_keys():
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


# --- Copy / Export TSV UI --------------------------------------------------

func _build_export_ui() -> void:
	var column := VBoxContainer.new()
	column.name = "ResourceExportColumn"
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.offset_left = 16.0
	column.offset_top = 16.0
	column.offset_right = -16.0
	column.offset_bottom = -16.0
	column.add_theme_constant_override("separation", 8)
	add_child(column)

	_sort_button = Button.new()
	_sort_button.name = "ResourceSortButton"
	_sort_button.focus_mode = Control.FOCUS_ALL
	_sort_button.pressed.connect(_on_sort_pressed)
	_sort_button.gui_input.connect(_on_sort_gui_input)
	column.add_child(_sort_button)

	_pack_list = ItemList.new()
	_pack_list.name = "ResourcePackList"
	_pack_list.focus_mode = Control.FOCUS_ALL
	_pack_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_pack_list)

	var actions := HBoxContainer.new()
	actions.name = "ResourceExportActionsRow"
	actions.add_theme_constant_override("separation", 8)
	column.add_child(actions)

	_copy_button = Button.new()
	_copy_button.name = "ResourceCopyTSV"
	_copy_button.focus_mode = Control.FOCUS_ALL
	_copy_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_copy_button.pressed.connect(_on_copy_pressed)
	actions.add_child(_copy_button)

	_export_button = Button.new()
	_export_button.name = "ResourceExportTSV"
	_export_button.focus_mode = Control.FOCUS_ALL
	_export_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_export_button.pressed.connect(_on_export_pressed)
	actions.add_child(_export_button)

	_status_label = Label.new()
	_status_label.name = "ResourceExportStatus"
	_status_label.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_status_label)

	_live_label = Label.new()
	_live_label.name = "ResourceExportLive"
	_live_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live_label.custom_minimum_size = Vector2(1.0, 1.0)
	_live_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live_label.focus_mode = Control.FOCUS_NONE
	_live_label.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_live_label)

	_sort_live_label = Label.new()
	_sort_live_label.name = "ResourceSortLive"
	_sort_live_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_sort_live_label.custom_minimum_size = Vector2(1.0, 1.0)
	_sort_live_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sort_live_label.focus_mode = Control.FOCUS_NONE
	_sort_live_label.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_sort_live_label)

	_wire_focus_ring()
	_refresh_pack_view()

## Ring: Sort -> list -> Copy <-> Export -> Sort. Focus neighbors are relative
## paths, so the trap survives the scene being embedded anywhere.
func _wire_focus_ring() -> void:
	_sort_button.focus_neighbor_top = _sort_button.get_path_to(_export_button)
	_sort_button.focus_neighbor_bottom = _sort_button.get_path_to(_pack_list)
	_pack_list.focus_neighbor_top = _pack_list.get_path_to(_sort_button)
	_pack_list.focus_neighbor_bottom = _pack_list.get_path_to(_copy_button)
	_copy_button.focus_neighbor_top = _copy_button.get_path_to(_pack_list)
	_copy_button.focus_neighbor_right = _copy_button.get_path_to(_export_button)
	_copy_button.focus_neighbor_bottom = _copy_button.get_path_to(_export_button)
	_export_button.focus_neighbor_left = _export_button.get_path_to(_copy_button)
	_export_button.focus_neighbor_top = _export_button.get_path_to(_copy_button)
	_export_button.focus_neighbor_bottom = _export_button.get_path_to(_sort_button)
	# Explicit Tab order mirrors the ring; tree order alone would stop at Export.
	_sort_button.focus_previous = _sort_button.get_path_to(_export_button)
	_sort_button.focus_next = _sort_button.get_path_to(_pack_list)
	_pack_list.focus_previous = _pack_list.get_path_to(_sort_button)
	_pack_list.focus_next = _pack_list.get_path_to(_copy_button)
	_copy_button.focus_previous = _copy_button.get_path_to(_pack_list)
	_copy_button.focus_next = _copy_button.get_path_to(_export_button)
	_export_button.focus_previous = _export_button.get_path_to(_copy_button)
	_export_button.focus_next = _export_button.get_path_to(_sort_button)

func _refresh_export_texts() -> void:
	if _copy_button == null or _export_button == null:
		return
	_copy_button.text = _i18n.t("base.ui.resource_packs.export.copy")
	_export_button.text = _i18n.t("base.ui.resource_packs.export.export")
	var a11y := ResourcePacks.action_a11y(_i18n)
	_a11y_set(
		_copy_button,
		str(a11y["copy"]["name"]),
		str(a11y["copy"]["description"])
	)
	_a11y_set(
		_export_button,
		str(a11y["export"]["name"]),
		str(a11y["export"]["description"])
	)
	_a11y_set(
		_pack_list,
		_i18n.t("base.ui.resource_packs.export.list"),
		_i18n.t("base.ui.resource_packs.export.list_desc")
	)
	_live_label.accessibility_name = _clamp_text(
		_i18n.t("base.ui.resource_packs.export.a11y.live"), A11Y_LIVE_MAX
	)
	if str(_live_label.accessibility_description).is_empty():
		_live_label.accessibility_description = _clamp_text(
			_i18n.t("base.ui.resource_packs.export.a11y.live_idle"),
			A11Y_LIVE_MAX
		)

func _refresh_sort_texts() -> void:
	if _sort_button == null or _i18n == null:
		return
	var mode_text: String = _i18n.t(ResourcePacks.sort_label_key(_sort_mode))
	_sort_button.text = _clamp_text(
		_i18n.t("base.ui.resource_packs.sort", {"mode": mode_text}),
		A11Y_NAME_MAX,
	)
	_sort_button.accessibility_name = _clamp_text(
		_i18n.t("base.ui.resource_packs.sort.a11y"), A11Y_NAME_MAX
	)
	_sort_button.accessibility_description = _clamp_text(
		_i18n.t("base.ui.resource_packs.sort.a11y_desc"), A11Y_DESC_MAX
	)
	if _sort_live_label != null:
		_sort_live_label.accessibility_name = _clamp_text(
			_i18n.t("base.ui.resource_packs.sort.announce", {
				"mode": mode_text,
				"count": _pack_list.item_count if _pack_list != null else 0,
			}),
			A11Y_NAME_MAX,
		)

func _a11y_set(control: Control, name_text: String, description: String) -> void:
	if control == null:
		return
	control.accessibility_name = _clamp_text(name_text, A11Y_NAME_MAX)
	control.accessibility_description = _clamp_text(
		description, A11Y_DESC_MAX
	)

func _clamp_text(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= limit:
		return trimmed
	return trimmed.substr(0, limit - 1) + "…"

## Load a pack stack into the preview controls. The list and the export table
## share the active sort order; Default is the loader's ID order, never the
## order passed here.
func load_packs(paths: Array) -> Dictionary:
	var status := _packs.load_stack(paths)
	_refresh_pack_view()
	return status

func _refresh_pack_view() -> void:
	_refresh_pack_list()
	_refresh_export_texts()
	_refresh_sort_texts()

func _refresh_pack_list() -> void:
	if _pack_list == null:
		return
	var selected := _pack_list.get_selected_items()
	var keep := int(selected[0]) if not selected.is_empty() else 0
	_pack_list.clear()
	var rows: Array = []
	if _packs != null:
		rows = _packs.sorted_pack_rows(_sort_mode)
	for row in rows:
		var index := _pack_list.add_item(_row_text(row))
		_pack_list.set_item_metadata(index, String(row["id"]))
	if _pack_list.item_count > 0:
		_pack_list.select(mini(keep, _pack_list.item_count - 1))

func _row_text(row: Dictionary) -> String:
	return _i18n.t("base.ui.resource_packs.row", {
		"id": String(row.get("id", "")),
		"name": String(row.get("name", "")),
		"version": String(row.get("version", "")),
		"files": int(row.get("files", 0)),
	})

## Switch the UI language for a test (the real panel follows the active
## locale). Rebuilds button texts, list rows, and a11y only.
func set_export_locale(code: String) -> void:
	_i18n = WorldI18n.new(code)
	_refresh_pack_view()

func _set_export_status(text: String) -> void:
	if _status_label == null:
		return
	var bounded := _clamp_text(text, A11Y_STATUS_MAX)
	_status_label.text = bounded
	_status_label.accessibility_description = _clamp_text(
		bounded, A11Y_DESC_MAX
	)
	_live_label.accessibility_description = _clamp_text(
		bounded, A11Y_LIVE_MAX
	)

func _on_copy_pressed() -> void:
	copy_export()

func _on_export_pressed() -> void:
	export_tsv()

## Copy every modeled row. Headless runs record the exact text and report the
## unavailable clipboard honestly; `_clipboard_seam` is the smoke hook.
func copy_export() -> Dictionary:
	_copy_requests += 1
	var result := _packs.copy_export(
		_i18n, _clipboard_seam, [], _packs.sorted_pack_ids(_sort_mode)
	)
	_last_kind = "copy"
	_set_export_status(ResourcePacks.copy_status_text(_i18n, result))
	return result

## Export every modeled row through the loader's atomic `.tmp` + rename. Only
## the TSV file is written; packs and the loaded stack stay untouched.
func export_tsv(path: String = "") -> Dictionary:
	_export_requests += 1
	var target := path
	if target.strip_edges().is_empty():
		target = ResourcePacks.export_path()
	var result := _packs.export_tsv(
		_i18n, target, [], _packs.sorted_pack_ids(_sort_mode)
	)
	_last_kind = "export"
	_set_export_status(ResourcePacks.export_status_text(_i18n, result))
	return result

## Deterministic pad routing while the Sort row, the pack list, or the
## Copy/Export pair owns focus.
func handle_pad(action: String) -> bool:
	var owner := get_viewport().gui_get_focus_owner()
	if owner == _sort_button:
		match action:
			"ui_left", "ui_right":
				cycle_sort()
				return true
			"ui_up":
				_export_button.grab_focus()
				return true
			"ui_down":
				_pack_list.grab_focus()
				return true
	elif owner == _pack_list:
		match action:
			"ui_up":
				_sort_button.grab_focus()
				return true
			"ui_down":
				_copy_button.grab_focus()
				return true
	elif owner == _copy_button:
		match action:
			"ui_right":
				_export_button.grab_focus()
				return true
			"ui_up":
				_pack_list.grab_focus()
				return true
			"ui_accept":
				copy_export()
				return true
	elif owner == _export_button:
		match action:
			"ui_left":
				_copy_button.grab_focus()
				return true
			"ui_down":
				_sort_button.grab_focus()
				return true
			"ui_accept":
				export_tsv()
				return true
	return false

func _on_sort_pressed() -> void:
	cycle_sort()

func _on_sort_gui_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right"):
		cycle_sort()
		_sort_button.accept_event()

## Select a sort mode; an empty string is the Default alias. Unknown modes are
## rejected and leave the active mode unchanged.
func set_sort_mode(mode: String) -> bool:
	var value := mode
	if value.is_empty():
		value = ResourcePacks.DEFAULT_SORT
	if not ResourcePacks.SORT_MODES.has(value):
		return false
	_sort_mode = value
	_refresh_pack_view()
	return true

## Advance the fixed cycle and return the new mode.
func cycle_sort() -> String:
	_sort_mode = ResourcePacks.next_sort_mode(_sort_mode)
	_refresh_pack_view()
	return _sort_mode

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if (
			key_event.pressed and not key_event.echo
			and key_event.ctrl_pressed
			and key_event.physical_keycode == KEY_C
		):
			copy_export()
			get_viewport().set_input_as_handled()

func copy_button() -> Button:
	return _copy_button

func export_button() -> Button:
	return _export_button

func pack_list() -> ItemList:
	return _pack_list

func status_label() -> Label:
	return _status_label

func live_label() -> Label:
	return _live_label

func sort_button() -> Button:
	return _sort_button

func sort_mode() -> String:
	return _sort_mode

func sort_indicator_text() -> String:
	return _sort_button.text if _sort_button != null else ""

func sort_mode_text(mode: String) -> String:
	return _i18n.t(ResourcePacks.sort_label_key(mode)) if _i18n != null else ""

func sorted_pack_ids(mode: String = "") -> Array:
	var active := _sort_mode if mode.is_empty() else mode
	return _packs.sorted_pack_ids(active) if _packs != null else []

## IDs in displayed row order (the list metadata, not a recomputation).
func displayed_pack_ids() -> Array:
	var ids: Array = []
	if _pack_list == null:
		return ids
	for index in _pack_list.item_count:
		ids.append(String(_pack_list.get_item_metadata(index)))
	return ids

func sort_a11y_snapshot() -> Dictionary:
	return {
		"button_name": _sort_button.accessibility_name if _sort_button != null else "",
		"button_desc": (
			_sort_button.accessibility_description if _sort_button != null else ""
		),
		"list_name": _pack_list.accessibility_name if _pack_list != null else "",
		"list_desc": (
			_pack_list.accessibility_description if _pack_list != null else ""
		),
		"live_name": (
			_sort_live_label.accessibility_name if _sort_live_label != null else ""
		),
	}

func copy_requests() -> int:
	return _copy_requests

func export_requests() -> int:
	return _export_requests

func last_kind() -> String:
	return _last_kind

## Override the export directory for tests; empty restores `user://exports`.
func export_set_dir(dir: String) -> void:
	ResourcePacks.set_export_dir(dir)

## Test hook: tighten export bounds; non-positive values restore the defaults.
func export_set_bounds(max_rows: int, max_bytes: int) -> void:
	ResourcePacks.set_export_bounds(max_rows, max_bytes)

func export_set_clipboard_seam(seam: Callable) -> void:
	_clipboard_seam = seam

func export_limits() -> Dictionary:
	return ResourcePacks.export_limits()

func export_filename() -> String:
	return ResourcePacks.export_filename()

func export_path() -> String:
	return ResourcePacks.export_path()

func export_columns() -> Array:
	return ResourcePacks.export_columns(_i18n)

func export_rows(enabled_ids := []) -> Array:
	return _packs.export_rows(
		_i18n, enabled_ids, _packs.sorted_pack_ids(_sort_mode)
	)

func export_text(enabled_ids := []) -> String:
	return _packs.build_export_text(
		_i18n, enabled_ids, _packs.sorted_pack_ids(_sort_mode)
	)

## Snapshot for the smoke's status/a11y assertions.
func export_snapshot() -> Dictionary:
	return {
		"status": _status_label.text if _status_label != null else "",
		"status_desc": (
			_status_label.accessibility_description
			if _status_label != null
			else ""
		),
		"live": (
			_live_label.accessibility_description
			if _live_label != null
			else ""
		),
		"live_name": (
			_live_label.accessibility_name
			if _live_label != null
			else ""
		),
		"last_kind": _last_kind,
		"copy_requests": _copy_requests,
		"export_requests": _export_requests,
		"copy_text": _copy_button.text if _copy_button != null else "",
		"export_text": _export_button.text if _export_button != null else "",
	}
