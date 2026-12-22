extends Node

## Headless contract for the keybind conflict list sort modes (docs/102 §5).
##
## Drives the real `main_menu.tscn` Settings panel over an isolated profile:
##   - the focusable Sort row appears only while the conflict list is open;
##   - Default preserves the exact `scan()` order;
##   - Action, Binding, and Kind reorder the same set with deterministic
##     action-id then slot tie-breakers (Kind groups keyboard before gamepad);
##   - the displayed Reset rows and the shared `conflict_rows()` model follow
##     the active order, so any Copy/Export action sees the same sequence;
##   - activation cycles Default -> Action -> Binding -> Kind -> Default,
##     EN/DE indicators resolve, and a11y names/descriptions stay bounded;
##   - the mode is session-only: closing resets Default and the live bindings
##     snapshot is unchanged.
##
## Run with `--headless` and an isolated `--profile`; prints exactly:
##   KEYBIND_CONFLICTS_SORT status=ok checks=<n> default=1 action=1 binding=1 kind=1 cycle=1 display=1 export=1 focus=1 i18n=1 readonly=1

const MainMenuScene = preload("res://main_menu.tscn")
const KeybindConflicts = preload("res://keybind_conflicts.gd")
const InputBindings = preload("res://input_bindings.gd")
const WorldI18n = preload("res://world_i18n.gd")

const A11Y_LIMIT := 160
const SORT_KEYS := [
	"base.ui.menu.settings.conflicts.sort",
	"base.ui.menu.settings.conflicts.sort.default",
	"base.ui.menu.settings.conflicts.sort.action",
	"base.ui.menu.settings.conflicts.sort.binding",
	"base.ui.menu.settings.conflicts.sort.kind",
	"base.ui.menu.a11y.conflicts_sort_hint",
]
## Real catalog fixture: three key pairs, one world key, one pad duplicate,
## and two pad conflicts on a fixed D-pad slot (the store/recall pair is
## allowed and must not appear).
const EXPECTED_DEFAULT := [
	"left|rotate",
	"forward|build",
	"back|delete",
	"crew|time_pause",
	"camera_view_store_1|pad_delete",
	"camera_view_recall_1|pad_delete",
	"pad_build|pad_rotate",
]
const EXPECTED_ACTION := [
	"back|delete",
	"camera_view_recall_1|pad_delete",
	"camera_view_store_1|pad_delete",
	"crew|time_pause",
	"forward|build",
	"left|rotate",
	"pad_build|pad_rotate",
]
const EXPECTED_BINDING := [
	"crew|time_pause",
	"left|rotate",
	"forward|build",
	"back|delete",
	"pad_build|pad_rotate",
	"camera_view_recall_1|pad_delete",
	"camera_view_store_1|pad_delete",
]
const EXPECTED_KIND := [
	"back|delete",
	"crew|time_pause",
	"forward|build",
	"left|rotate",
	"camera_view_recall_1|pad_delete",
	"camera_view_store_1|pad_delete",
	"pad_build|pad_rotate",
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"default": true,
	"action": true,
	"binding": true,
	"kind": true,
	"cycle": true,
	"display": true,
	"export": true,
	"focus": true,
	"i18n": true,
	"readonly": true,
}
var _menu


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(group: String, condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		if _groups.has(group):
			_groups[group] = false
	return condition


func _run() -> void:
	_menu = MainMenuScene.instantiate()
	add_child(_menu)
	for _index in 3:
		await get_tree().process_frame
	_install_fixture()
	var conflicts := KeybindConflicts.scan()
	_check("default", conflicts.size() == 7, "fixture.count")
	_check_model(conflicts)
	_check_i18n_tables()

	_menu._open_settings()
	await get_tree().process_frame
	_check("focus", _menu._conflicts_sort != null, "sort.exists")
	_check("focus", _menu._conflicts_sort_row != null
		and not _menu._conflicts_sort_row.visible, "sort.hidden_closed")
	_check("focus", _menu._conflicts_sort != null
		and _menu._conflicts_sort.focus_mode == Control.FOCUS_ALL, "sort.focusable")

	_menu._on_conflicts_pressed()
	await get_tree().process_frame
	_check("display", _menu._conflicts_open, "list.open")
	_check("focus", _menu._conflicts_sort_row.visible, "sort.visible_open")
	_check("default", _menu._conflicts_sort_mode == "default", "mode.default")
	_check("default", _menu._conflicts_sort.text == _indicator("default"),
		"indicator.default")
	_check("display", _displayed_rows() == _expected_rows(conflicts),
		"rows.default")
	_check("display", _pairs(_menu.conflict_rows()) == EXPECTED_DEFAULT,
		"shared.default")
	_check("export", _export_pairs() == EXPECTED_DEFAULT, "export.default")

	_menu._conflicts_sort.grab_focus()
	await get_tree().process_frame
	_check("focus", _menu._conflicts_sort.has_focus(), "sort.focus_owner")
	_check("focus", _menu._ring_target == _menu._conflicts_sort,
		"sort.focus_ring")
	_check("focus", _menu._conflicts_sort.focus_neighbor_top
		== _menu._settings_conflicts_export_tsv.get_path(), "sort.neighbor_top")
	_check("focus", _menu._settings_conflicts_copy_tsv.focus_neighbor_top
		== _menu._settings_conflicts.get_path()
		and _menu._settings_conflicts_export_tsv.focus_neighbor_top
		== _menu._settings_conflicts.get_path(), "export.neighbor_top")
	_check("focus", _menu._settings_conflicts_copy_tsv.focus_neighbor_bottom
		== _menu._conflicts_sort.get_path()
		and _menu._settings_conflicts_export_tsv.focus_neighbor_bottom
		== _menu._conflicts_sort.get_path(), "export.neighbor_bottom")
	var first: Button = _menu._first_conflict_reset()
	_check("focus", first != null
		and _menu._conflicts_sort.focus_neighbor_bottom == first.get_path(),
		"sort.neighbor_bottom")
	_check("focus", first != null
		and first.focus_neighbor_top == _menu._conflicts_sort.get_path(),
		"reset.neighbor_top")
	var resets: Array = _menu._conflict_resets()
	_check("focus", not resets.is_empty() and resets[-1].focus_neighbor_bottom
		== _menu._settings_reference.get_path(), "reset.neighbor_bottom")

	var before_snapshot := JSON.stringify(InputBindings.snapshot())
	for mode in ["action", "binding", "kind", "default"]:
		_menu._conflicts_sort.pressed.emit()
		await get_tree().process_frame
		_check("cycle", _menu._conflicts_sort_mode == mode, "cycle." + mode)
		_check("cycle", _menu._conflicts_sort.text == _indicator(mode),
			"indicator." + mode)
		_check("display", _displayed_rows() == _expected_rows(
			KeybindConflicts.sort_conflicts(conflicts, mode)), "rows." + mode)
		_check("display", _pairs(_menu.conflict_rows()) == _pairs(
			KeybindConflicts.sort_conflicts(conflicts, mode)), "shared." + mode)
		_check("export", _export_pairs() == _pairs(
			KeybindConflicts.sort_conflicts(conflicts, mode)), "export." + mode)
		_check("focus", _menu._conflicts_sort.has_focus(), "focus.kept." + mode)
	_check("readonly", JSON.stringify(InputBindings.snapshot()) == before_snapshot,
		"bindings.unchanged")
	_check("readonly", _pairs(KeybindConflicts.scan()) == EXPECTED_DEFAULT,
		"model.unchanged")

	var settings: Dictionary = _menu.accessibility_snapshot().get("settings", {})
	var entry: Dictionary = settings.get("conflicts_sort", {})
	_check("i18n", not str(entry.get("name", "")).is_empty(), "a11y.name")
	_check("i18n", str(entry.get("name", "")).length() <= A11Y_LIMIT
		and str(entry.get("description", "")).length() <= A11Y_LIMIT,
		"a11y.bounds")
	_check("i18n", not str(entry.get("description", "")).begins_with("base.ui."),
		"a11y.no_raw_key")

	_menu._apply_locale("de")
	await get_tree().process_frame
	_check("i18n", _menu._conflicts_sort.text == _indicator("default", "de"),
		"indicator.de")
	_menu._apply_locale("en")
	await get_tree().process_frame
	_check("i18n", _menu._conflicts_sort.text == _indicator("default"),
		"indicator.en")

	_menu._set_conflicts_open(false)
	_check("cycle", not _menu._conflicts_sort_row.visible, "sort.hidden_closed")
	_check("cycle", _menu._conflicts_sort_mode == "default", "mode.reset")
	_menu._on_conflicts_pressed()
	_check("cycle", _menu._conflicts_sort_mode == "default", "mode.reopen_default")
	_menu._set_conflicts_open(false)

	InputBindings.reset_defaults()
	_report()


## Model: exact orders for every mode, determinism under input reversal, and a
## synthetic tie fixture where Kind (keyboard first) differs from Action
## (action id first) while Binding orders by numeric slot.
func _check_model(conflicts: Array) -> void:
	_check("default", _pairs(conflicts) == EXPECTED_DEFAULT, "model.default_exact")
	var expected := {
		"action": EXPECTED_ACTION,
		"binding": EXPECTED_BINDING,
		"kind": EXPECTED_KIND,
	}
	for mode in expected:
		_check(mode, _pairs(KeybindConflicts.sort_conflicts(conflicts, mode))
			== expected[mode], "model." + mode + "_exact")
		var reversed := conflicts.duplicate(true)
		reversed.reverse()
		_check(mode, _pairs(KeybindConflicts.sort_conflicts(reversed, mode))
			== expected[mode], "model." + mode + "_stable")
	_check("cycle", KeybindConflicts.next_sort_mode("default") == "action",
		"next.default")
	_check("cycle", KeybindConflicts.next_sort_mode("kind") == "default",
		"next.wrap")
	_check("cycle", KeybindConflicts.next_sort_mode("bogus") == "action",
		"next.fallback")
	_check("cycle", KeybindConflicts.sanitize_sort_mode("bogus") == "default",
		"sanitize.fallback")
	_check("cycle", KeybindConflicts.sort_label_key("bogus")
		== "base.ui.menu.settings.conflicts.sort.default", "label.fallback")
	var synthetic := [
		{"slot": "key:9:none", "kind": "key", "code": 9, "mod": "none",
			"a": "zeta", "b": "alpha", "contexts": ["world"]},
		{"slot": "key:9:none", "kind": "key", "code": 9, "mod": "none",
			"a": "alpha", "b": "zeta", "contexts": ["world"]},
		{"slot": "pad:1:none", "kind": "pad", "code": 1, "mod": "none",
			"a": "aaa", "b": "beta", "contexts": ["world"]},
	]
	_check("default", _pairs(KeybindConflicts.sort_conflicts(synthetic, "default"))
		== ["zeta|alpha", "alpha|zeta", "aaa|beta"], "synthetic.default")
	_check("binding", _pairs(KeybindConflicts.sort_conflicts(synthetic, "binding"))
		== ["alpha|zeta", "zeta|alpha", "aaa|beta"], "synthetic.binding")
	_check("kind", _pairs(KeybindConflicts.sort_conflicts(synthetic, "kind"))
		== ["alpha|zeta", "zeta|alpha", "aaa|beta"], "synthetic.kind")
	_check("action", _pairs(KeybindConflicts.sort_conflicts(synthetic, "action"))
		== ["aaa|beta", "alpha|zeta", "zeta|alpha"], "synthetic.action")


func _check_i18n_tables() -> void:
	var en := WorldI18n.new()
	var de := WorldI18n.new()
	en.set_locale("en")
	de.set_locale("de")
	for key in SORT_KEYS:
		_check("i18n", en.t(key) != key and de.t(key) != key, "i18n.missing." + key)
		_check("i18n", en.t(key) != de.t(key), "i18n.same." + key)
		_check("i18n", _pseudo_length(en.t(key)) <= 120, "i18n.pseudo." + key)


## Install a deterministic binding set that exercises key, world, and pad
## conflicts without writing a profile file. `install` deliberately skips the
## duplicate/reserved fallback that a hand-edited file would trip.
func _install_fixture() -> void:
	InputBindings.reset_defaults()
	var snapshot: Dictionary = InputBindings.snapshot()
	snapshot["scheme"] = "arrows"
	snapshot["keys"] = {
		"forward": KEY_UP,
		"back": KEY_DOWN,
		"left": KEY_LEFT,
		"right": KEY_RIGHT,
	}
	var actions: Dictionary = snapshot["actions"]
	actions["build"] = KEY_UP
	actions["rotate"] = KEY_LEFT
	actions["delete"] = KEY_DOWN
	actions["time_pause"] = KEY_C
	var pads: Dictionary = snapshot["pad_actions"]
	pads["build"] = JOY_BUTTON_X
	pads["delete"] = JOY_BUTTON_DPAD_UP
	InputBindings.install(snapshot)


func _pairs(conflicts: Array) -> Array:
	var result: Array = []
	for raw in conflicts:
		var conflict: Dictionary = raw
		result.append("%s|%s" % [
			str(conflict.get("a", "")), str(conflict.get("b", "")),
		])
	return result


func _displayed_rows() -> Array:
	var names: Array = []
	if _menu == null or _menu._conflicts_panel == null:
		return names
	for row in _menu._conflicts_panel.get_children():
		names.append(str(row.name))
	return names


## The Copy/Export table's action and conflicting-action columns, in order.
func _export_pairs() -> Array:
	var pairs: Array = []
	for raw in _menu.keybind_conflicts_export_rows():
		var row: Array = raw
		pairs.append("%s|%s" % [str(row[1]), str(row[4])])
	return pairs


func _expected_rows(conflicts: Array) -> Array:
	var names: Array = []
	for raw in conflicts:
		var conflict: Dictionary = raw
		names.append("Conflict_%s_%s" % [
			str(conflict.get("a", "")), str(conflict.get("b", "")),
		])
	return names


func _indicator(mode: String, locale := "en") -> String:
	var i18n := WorldI18n.new()
	i18n.set_locale(locale)
	return i18n.t("base.ui.menu.settings.conflicts.sort", {
		"mode": i18n.t("base.ui.menu.settings.conflicts.sort." + mode),
	})


func _pseudo_length(text: String) -> int:
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


func _report() -> void:
	if not _failures.is_empty():
		printerr("KEYBIND_CONFLICTS_SORT_FAIL " + ", ".join(_failures))
		print("KEYBIND_CONFLICTS_SORT status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)
		return
	var values: Array = [_checks]
	for key in [
		"default", "action", "binding", "kind", "cycle", "display", "export",
		"focus", "i18n", "readonly",
	]:
		values.append(int(_groups[key]))
	print(
		"KEYBIND_CONFLICTS_SORT status=ok checks=%d default=%d action=%d binding=%d kind=%d cycle=%d display=%d export=%d focus=%d i18n=%d readonly=%d"
		% values
	)
	get_tree().quit(0)
