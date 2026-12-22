extends RefCounted

## Global keybind catalog and conflict detection (docs/102, docs/100 F-4q).
##
## `input_bindings.gd` owns the four movement keys and the ten `[actions]`
## rows (including the four rebindable time controls). It cannot see the rest
## of the shipped shortcuts, so a rebound key can silently land on the editor
## grid, a camera preset, a UI focus key, or a system shortcut. This file is the single source of truth for **every**
## action that owns a key or pad button in the camera, build, editor, UI, and
## system groups, and it answers one question: do two actions resolve to the
## same input inside the same context?
##
## A conflict is:
##
##   * the same keycode with the same modifiers, or
##   * the same gamepad button with the same chord modifier,
##
## on two different actions whose `contexts` intersect. `menu`, `world`, and
## `editor` never run at the same time, so a menu-only Enter and a world-only
## Enter are not a conflict. Contexts are sets, not a hierarchy.
##
## Deliberate shares are listed in `ALLOWED_PAIRS`, one pair at a time, so the
## exception is visible and testable. The shipped pair is the camera-view
## D-pad: `camera_view_store_N` and `camera_view_recall_N` both register the
## same D-pad button, and the world distinguishes them by the shoulder held
## (`LB` store, `RB` recall). Blanket "pad buttons never conflict" rules are
## deliberately absent.
##
## The catalog is data, not scene state: `slots()` resolves the live values
## from `InputBindings`, and `scan()`/`conflict_count()` are pure over a
## `bindings` dictionary so the smoke can feed a synthetic table (including pad
## duplicates) without touching a real profile.
##
## Determinism: slots, actions, conflicts, and the startup line are sorted, so
## the same binding file always produces the same order and the same count. The
## startup line is `KEYBIND_CONFLICTS status=ok conflicts=N`, or `status=warn`
## when N > 0; it is information only and never blocks boot.
##
## See docs/102 §5 for the conflict rules, contexts, and the allowed pair.

const InputBindings = preload("res://input_bindings.gd")
const Profile = preload("res://profile.gd")

## Groups only label the catalog for docs and the audit; conflict checks use
## contexts. Every table entry belongs to exactly one group.
const GROUPS := ["camera", "build", "editor", "ui", "system", "world", "photo", "gamepad"]
## Runtime contexts. Two actions can share an input only when these intersect.
const CONTEXTS := ["menu", "world", "editor", "photo"]
## Prefix of the single headless startup line.
const MARKER := "KEYBIND_CONFLICTS"
## Sort modes for the Settings conflict list, in cycle order. `default` keeps
## the scan order (slot, catalog order, action id); the rest are presentation-
## only reorderings of the same set. There is no profile mode: the list always
## models the active profile.
const SORT_MODES := ["default", "action", "binding", "kind"]
const DEFAULT_SORT := "default"

## Every action that owns a key or pad binding. `source` entries resolve their
## single key from `InputBindings` (`movement` = the four camera keys,
## `action` = the ten `[actions]` rows, including the time controls); entries
## with an explicit `slots` array are fixed shipped shortcuts. `rebindable`
## marks the rows the Settings UI can capture; the rest are still checked so a
## capture can be refused or surfaced in Keybind conflicts.
##
## `shift_default` on `snap` mirrors the editor: the default G only toggles
## snapping with Shift held, while any other captured key needs no modifier.
const TABLE := [
	# Camera: shared by the world and editor cameras.
	{"id": "forward", "group": "camera", "contexts": ["world", "editor"], "rebindable": true, "source": "movement"},
	{"id": "back", "group": "camera", "contexts": ["world", "editor"], "rebindable": true, "source": "movement"},
	{"id": "left", "group": "camera", "contexts": ["world", "editor"], "rebindable": true, "source": "movement"},
	{"id": "right", "group": "camera", "contexts": ["world", "editor"], "rebindable": true, "source": "movement"},
	{"id": "camera_preset_1", "group": "camera", "contexts": ["world"], "rebindable": true, "source": "action"},
	{"id": "camera_preset_2", "group": "camera", "contexts": ["world"], "rebindable": true, "source": "action"},
	{"id": "camera_view_store_1", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_1, "mod": "ctrl"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_UP, "mod": "none"},
	]},
	{"id": "camera_view_store_2", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_2, "mod": "ctrl"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_DOWN, "mod": "none"},
	]},
	{"id": "camera_view_store_3", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_3, "mod": "ctrl"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_LEFT, "mod": "none"},
	]},
	{"id": "camera_view_store_4", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_4, "mod": "ctrl"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_RIGHT, "mod": "none"},
	]},
	{"id": "camera_view_recall_1", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_1, "mod": "shift"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_UP, "mod": "none"},
	]},
	{"id": "camera_view_recall_2", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_2, "mod": "shift"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_DOWN, "mod": "none"},
	]},
	{"id": "camera_view_recall_3", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_3, "mod": "shift"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_LEFT, "mod": "none"},
	]},
	{"id": "camera_view_recall_4", "group": "camera", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_4, "mod": "shift"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_RIGHT, "mod": "none"},
	]},

	# Build: the editor commits with Build and the world rotates/clears with
	# Rotate/Delete, so the contexts are set per action, not per group.
	{"id": "build", "group": "build", "contexts": ["world", "editor"], "rebindable": true, "source": "action"},
	{"id": "rotate", "group": "build", "contexts": ["world"], "rebindable": true, "source": "action"},
	{"id": "delete", "group": "build", "contexts": ["world", "editor"], "rebindable": true, "source": "action"},
	{"id": "snap", "group": "build", "contexts": ["editor"], "rebindable": true, "source": "action", "shift_default": true},

	# Gamepad: rebindable button actions stored under `[pad_actions]`. Defaults
	# preserve every fixed mapping in `world_placement.gd`/`editor.gd`; see
	# InputBindings.DEFAULT_PAD_ACTION_BUTTONS. Editor-only snap and world-only
	# detail share RB across disjoint contexts; every other default is unique.
	{"id": "pad_build", "group": "gamepad", "contexts": ["world", "editor"], "rebindable": true, "source": "pad_action", "pad_action": "build"},
	{"id": "pad_rotate", "group": "gamepad", "contexts": ["world"], "rebindable": true, "source": "pad_action", "pad_action": "rotate"},
	{"id": "pad_delete", "group": "gamepad", "contexts": ["world", "editor"], "rebindable": true, "source": "pad_action", "pad_action": "delete"},
	{"id": "pad_snap", "group": "gamepad", "contexts": ["editor"], "rebindable": true, "source": "pad_action", "pad_action": "snap"},
	{"id": "pad_library", "group": "gamepad", "contexts": ["world"], "rebindable": true, "source": "pad_action", "pad_action": "library"},
	{"id": "pad_detail", "group": "gamepad", "contexts": ["world"], "rebindable": true, "source": "pad_action", "pad_action": "detail"},
	{"id": "pad_guide", "group": "gamepad", "contexts": ["world"], "rebindable": true, "source": "pad_action", "pad_action": "guide"},
	{"id": "pad_time_focus", "group": "gamepad", "contexts": ["world"], "rebindable": true, "source": "pad_action", "pad_action": "time_focus"},
	{"id": "pad_save", "group": "gamepad", "contexts": ["world"], "rebindable": true, "source": "pad_action", "pad_action": "save"},

	# Editor: fixed shipped shortcuts that a captured key could collide with.
	{"id": "editor_undo", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Z, "mod": "ctrl"},
	]},
	{"id": "editor_redo", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Y, "mod": "ctrl"},
	]},
	{"id": "editor_brush", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_X, "mod": "none"},
	]},
	{"id": "editor_door", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_E, "mod": "none"},
	]},
	{"id": "editor_door_config", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Y, "mod": "none"},
	]},
	{"id": "editor_locale", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_L, "mod": "none"},
	]},
	{"id": "editor_mirror", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_M, "mod": "none"},
	]},
	{"id": "editor_room_overlay", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_R, "mod": "none"},
	]},
	{"id": "editor_grid", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_G, "mod": "none"},
	]},
	{"id": "editor_structure", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_H, "mod": "none"},
	]},

	# UI: focus navigation and modal accept/cancel. Menu-only, which is why a
	# menu Enter never collides with the world/editor Build key.
	{"id": "ui_accept", "group": "ui", "contexts": ["menu"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_ENTER, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_A, "mod": "none"},
	]},
	{"id": "ui_cancel", "group": "ui", "contexts": ["menu"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_ESCAPE, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_B, "mod": "none"},
	]},
	{"id": "ui_up", "group": "ui", "contexts": ["menu"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_UP, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_UP, "mod": "none"},
	]},
	{"id": "ui_down", "group": "ui", "contexts": ["menu"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_DOWN, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_DOWN, "mod": "none"},
	]},
	{"id": "ui_left", "group": "ui", "contexts": ["menu"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_LEFT, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_LEFT, "mod": "none"},
	]},
	{"id": "ui_right", "group": "ui", "contexts": ["menu"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_RIGHT, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_DPAD_RIGHT, "mod": "none"},
	]},

	# System: help and the world/editor save/load keys.
	{"id": "help", "group": "system", "contexts": ["menu", "world", "editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F12, "mod": "none"},
		{"kind": "key", "code": KEY_SLASH, "mod": "shift"},
	]},
	{"id": "save", "group": "system", "contexts": ["world", "editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F5, "mod": "none"},
	]},
	{"id": "load", "group": "system", "contexts": ["world", "editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F9, "mod": "none"},
	]},
	{"id": "editor_line", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_L, "mod": "shift"},
	]},
	{"id": "editor_mirror_z", "group": "editor", "contexts": ["editor"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_M, "mod": "shift"},
	]},

	# World: fixed Mayor/Architect tools, overlays, panels, and dashboard
	# chords read from `world_placement.gd` `_unhandled_input`. Same-chord
	# dashboard variants are listed separately and allowed by ALLOWED_PAIRS
	# because only one branch can be active at a time.
	{"id": "road_mode", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_G, "mod": "none"},
	]},
	{"id": "lot_mode", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_H, "mod": "none"},
	]},
	{"id": "zone_mode", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_O, "mod": "none"},
	]},
	{"id": "zone_overlay", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_O, "mod": "shift"},
	]},
	{"id": "bulldoze", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_X, "mod": "none"},
	]},
	{"id": "raise_terrain", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_X, "mod": "ctrl"},
	]},
	{"id": "lower_terrain", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Z, "mod": "none"},
	]},
	{"id": "world_undo", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Z, "mod": "ctrl"},
	]},
	{"id": "building_move", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_M, "mod": "shift"},
	]},
	{"id": "blueprint_stamp", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_B, "mod": "shift"},
	]},
	{"id": "utility_lines", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_U, "mod": "shift"},
	]},
	{"id": "building_upgrade", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_G, "mod": "shift"},
	]},
	{"id": "terraform", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_T, "mod": "shift"},
	]},
	{"id": "road_direction", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Q, "mod": "none"},
	]},
	{"id": "zone_residential", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_1, "mod": "none"},
	]},
	{"id": "zone_commercial", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_2, "mod": "none"},
	]},
	{"id": "zone_industrial", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_3, "mod": "none"},
	]},
	{"id": "zone_park", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_4, "mod": "none"},
	]},
	{"id": "zone_erase", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_0, "mod": "none"},
	]},
	{"id": "crew", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_C, "mod": "none"},
	]},
	{"id": "industry", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_I, "mod": "none"},
	]},
	{"id": "utility", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_U, "mod": "none"},
	]},
	{"id": "services", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_K, "mod": "none"},
	]},
	{"id": "starter_cycle", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_B, "mod": "none"},
	]},
	{"id": "tax_policy", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_T, "mod": "none"},
	]},
	{"id": "loan", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_L, "mod": "none"},
	]},
	{"id": "research", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Y, "mod": "none"},
	]},
	{"id": "founder", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_N, "mod": "none"},
	]},
	{"id": "clear_settlements", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_N, "mod": "shift"},
	]},
	{"id": "materials_boost", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_V, "mod": "none"},
	]},
	{"id": "demand_hints", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F, "mod": "none"},
	]},
	{"id": "service_coverage", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F, "mod": "shift"},
	]},
	{"id": "heatmap", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F7, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_LEFT_SHOULDER, "mod": "none"},
	]},
	{"id": "heatmap_metric", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F7, "mod": "shift"},
		{"kind": "pad", "code": JOY_BUTTON_RIGHT_SHOULDER, "mod": "none"},
	]},
	{"id": "materialization", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F4, "mod": "none"},
	]},
	{"id": "district_focus", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F6, "mod": "none"},
	]},
	{"id": "construction_clock", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F8, "mod": "none"},
	]},
	{"id": "follow", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F3, "mod": "shift"},
	]},
	{"id": "minimap", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_M, "mod": "none"},
	]},
	{"id": "bus_markers", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_M, "mod": "ctrl"},
		{"kind": "pad", "code": JOY_BUTTON_MISC1, "mod": "none"},
	]},
	{"id": "stalled_sites", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_H, "mod": "ctrl"},
		{"kind": "pad", "code": JOY_BUTTON_MISC2, "mod": "none"},
	]},
	{"id": "land_value_overlay", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_V, "mod": "shift"},
		{"kind": "pad", "code": JOY_BUTTON_MISC4, "mod": "none"},
	]},
	{"id": "photo_mode", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_P, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_LEFT_STICK, "mod": "none"},
	]},
	{"id": "events_panel", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_E, "mod": "ctrl"},
	]},
	{"id": "build_catalog", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_B, "mod": "ctrl"},
	]},
	{"id": "locate_building", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F, "mod": "ctrl"},
	]},
	{"id": "research_panel", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_R, "mod": "ctrl"},
		{"kind": "pad", "code": JOY_BUTTON_MISC3, "mod": "none"},
	]},
	{"id": "data_table", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_T, "mod": "ctrl"},
	]},
	{"id": "perf_hud", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F3, "mod": "none"},
	]},
	{"id": "perf_hud_page", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F3, "mod": "ctrl"},
	]},
	{"id": "dashboard", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F1, "mod": "none"},
	]},
	{"id": "dashboard_index", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_HOME, "mod": "none"},
	]},
	{"id": "citizen_panel", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F2, "mod": "none"},
	]},
	{"id": "first_hour", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F11, "mod": "none"},
	]},
	{"id": "settlement_screen", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F10, "mod": "none"},
	]},
	{"id": "time_pause", "group": "world", "contexts": ["world"], "rebindable": true, "source": "action"},
	{"id": "time_1x", "group": "world", "contexts": ["world"], "rebindable": true, "source": "action"},
	{"id": "time_2x", "group": "world", "contexts": ["world"], "rebindable": true, "source": "action"},
	{"id": "time_4x", "group": "world", "contexts": ["world"], "rebindable": true, "source": "action"},
	{"id": "policy_create", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_P, "mod": "none"},
	]},
	{"id": "policy_remove", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_P, "mod": "shift"},
	]},
	{"id": "policy_construction", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_J, "mod": "none"},
	]},
	{"id": "policy_tax_down", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_BRACKETLEFT, "mod": "none"},
	]},
	{"id": "policy_tax_up", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_BRACKETRIGHT, "mod": "none"},
	]},
	{"id": "policy_funding_down", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_COMMA, "mod": "none"},
	]},
	{"id": "policy_funding_up", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_PERIOD, "mod": "none"},
	]},
	{"id": "settlement_cycle_prev", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_PAGEUP, "mod": "none"},
	]},
	{"id": "settlement_cycle_next", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_PAGEDOWN, "mod": "none"},
	]},
	{"id": "settlement_rename", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_R, "mod": "shift"},
	]},
	{"id": "settlement_tax", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_T, "mod": "shift"},
	]},
	{"id": "settlement_member_role", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_M, "mod": "shift"},
	]},
	{"id": "settlement_claim", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_C, "mod": "shift"},
	]},
	{"id": "settlement_transfer", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_Y, "mod": "shift"},
	]},
	{"id": "settlement_release", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_X, "mod": "shift"},
	]},
	{"id": "settlement_invite", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_I, "mod": "shift"},
	]},
	{"id": "settlement_member_remove", "group": "world", "contexts": ["world"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_DELETE, "mod": "shift"},
	]},

	# Photo mode owns the keyboard while active, so its keys live in their own
	# context and never collide with the world tools they replace.
	{"id": "photo_filter", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_G, "mod": "none"},
	]},
	{"id": "photo_fov_decrease", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_BRACKETLEFT, "mod": "none"},
	]},
	{"id": "photo_fov_increase", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_BRACKETRIGHT, "mod": "none"},
	]},
	{"id": "photo_tilt_down", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_COMMA, "mod": "none"},
	]},
	{"id": "photo_tilt_up", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_PERIOD, "mod": "none"},
	]},
	{"id": "photo_gallery", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_L, "mod": "none"},
	]},
	{"id": "photo_screenshot", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_F12, "mod": "none"},
	]},
	{"id": "photo_exit", "group": "photo", "contexts": ["photo"], "rebindable": false, "slots": [
		{"kind": "key", "code": KEY_P, "mod": "none"},
		{"kind": "pad", "code": JOY_BUTTON_LEFT_STICK, "mod": "none"},
	]},
]

## Deliberate existing shares, one explicit pair at a time. Every entry names
## both actions and the reason; nothing here weakens context checking.
const ALLOWED_PAIRS := [
	{"a": "camera_view_store_1", "b": "camera_view_recall_1", "why": "D-pad Up: LB stores, RB recalls"},
	{"a": "camera_view_store_2", "b": "camera_view_recall_2", "why": "D-pad Down: LB stores, RB recalls"},
	{"a": "camera_view_store_3", "b": "camera_view_recall_3", "why": "D-pad Left: LB stores, RB recalls"},
	{"a": "camera_view_store_4", "b": "camera_view_recall_4", "why": "D-pad Right: LB stores, RB recalls"},
	{"a": "pad_detail", "b": "heatmap_metric", "why": "RB cycles the heatmap metric while open and focuses details otherwise"},
	{"a": "camera_preset_1", "b": "dashboard", "why": "F1 slots are placeholders; the world opens the dashboard"},
	{"a": "camera_preset_2", "b": "citizen_panel", "why": "F2 slots are placeholders; the world opens the citizens panel"},
	{"a": "photo_mode", "b": "policy_create", "why": "P enters photo mode only while the dashboard is closed"},
	{"a": "building_move", "b": "settlement_member_role", "why": "Shift+M moves a building only without a selected settlement"},
	{"a": "terraform", "b": "settlement_tax", "why": "Shift+T opens terraform only without a selected settlement"},
	{"a": "time_1x", "b": "zone_residential", "why": "1 sets the rate except while lot zone painting is active"},
	{"a": "time_2x", "b": "zone_commercial", "why": "2 sets the rate except while lot zone painting is active"},
	{"a": "time_4x", "b": "zone_park", "why": "4 sets the rate except while lot zone painting is active"},
]

## i18n key for one action label. Shared by the Settings rows and the
## conflict list, so a new catalog action cannot ship without a name.
static func label_key(action_id: String) -> String:
	return "base.ui.menu.settings.actions." + action_id


## Table entry for `action_id`, or `{}`. Never returns the live table object.
static func entry(action_id: String) -> Dictionary:
	for spec in TABLE:
		if str(spec.get("id", "")) == action_id:
			return (spec as Dictionary).duplicate(true)
	return {}


static func exists(action_id: String) -> bool:
	return not entry(action_id).is_empty()


static func ids() -> Array:
	var result: Array = []
	for spec in TABLE:
		result.append(str(spec.get("id", "")))
	return result


static func group_of(action_id: String) -> String:
	return str(entry(action_id).get("group", ""))


static func contexts(action_id: String) -> Array:
	return (entry(action_id).get("contexts", []) as Array).duplicate()


static func is_rebindable(action_id: String) -> bool:
	return bool(entry(action_id).get("rebindable", false))


static func is_pad_rebindable(action_id: String) -> bool:
	var spec := entry(action_id)
	return bool(spec.get("rebindable", false)) \
		and str(spec.get("source", "")) == "pad_action"


static func pad_action_of(action_id: String) -> String:
	var spec := entry(action_id)
	if str(spec.get("source", "")) != "pad_action":
		return ""
	return str(spec.get("pad_action", str(action_id).trim_prefix("pad_")))


static func catalog_id_for_pad_action(action: String) -> String:
	return "pad_" + str(action)


## Live `{scheme, movement, actions}` snapshot. Movement resolves through the
## active scheme, so a conflict check sees the four keys in use today.
static func live_bindings() -> Dictionary:
	var movement := {}
	for action in InputBindings.ACTIONS:
		movement[action] = InputBindings.key_for(action)
	return {
		"scheme": InputBindings.scheme(),
		"movement": movement,
		"actions": InputBindings.action_keys(),
		"pad_actions": InputBindings.pad_action_buttons(),
	}


## The shipped defaults, used to decide which side of a conflict is the
## offender that a reset should move.
static func default_bindings() -> Dictionary:
	var movement := {}
	var keys: Dictionary = InputBindings.SCHEME_KEYS[InputBindings.DEFAULT_SCHEME]
	for action in InputBindings.ACTIONS:
		movement[action] = int(keys.get(action, 0))
	return {
		"scheme": InputBindings.DEFAULT_SCHEME,
		"movement": movement,
		"actions": InputBindings.DEFAULT_ACTION_KEYS.duplicate(),
		"pad_actions": InputBindings.default_pad_action_buttons(),
	}


## `{kind, code, mod}` list for one action. Fixed actions return their table
## slots; rebindable actions resolve one key from `bindings` (or the live map).
static func slots(action_id: String, bindings = null) -> Array:
	var spec := entry(action_id)
	if spec.is_empty():
		return []
	if spec.has("slots"):
		return (spec["slots"] as Array).duplicate(true)
	var map: Dictionary = bindings if bindings != null else live_bindings()
	if str(spec.get("source", "")) == "pad_action":
		var base := str(spec.get("pad_action", action_id.trim_prefix("pad_")))
		var pad_map: Dictionary = map.get("pad_actions", {})
		var button := int(pad_map.get(base, InputBindings.default_pad_action_button(base)))
		if button < 0:
			return []
		return [{"kind": "pad", "code": button, "mod": "none"}]
	var key := 0
	if str(spec.get("source", "")) == "movement":
		key = int((map.get("movement", {}) as Dictionary).get(action_id, 0))
	else:
		key = int((map.get("actions", {}) as Dictionary).get(action_id, 0))
	if key <= 0:
		return []
	var mod := "none"
	if bool(spec.get("shift_default", false)) \
			and key == int(InputBindings.default_action_key(action_id)):
		mod = "shift"
	return [{"kind": "key", "code": key, "mod": mod}]


## Stable identity for a slot: `key:<code>:<mod>` or `pad:<button>:<mod>`.
static func slot_key(slot: Dictionary) -> String:
	return "%s:%d:%s" % [
		str(slot.get("kind", "key")),
		int(slot.get("code", 0)),
		str(slot.get("mod", "none")),
	]


## The whole catalog resolved against `bindings`, sorted by action id.
static func entries(bindings = null) -> Array:
	var result: Array = []
	for action_id in ids():
		result.append({
			"id": action_id,
			"group": group_of(action_id),
			"contexts": contexts(action_id),
			"slots": slots(action_id, bindings),
		})
	return result


## Every conflict, deterministically ordered by slot then action ids.
## Entry: `{slot, kind, code, mod, a, b, contexts}`; `a` sorts before `b`.
static func scan(bindings = null) -> Array:
	return detect(entries(bindings))


## Pure detector over resolved `{id, contexts, slots}` entries. `scan()` feeds
## the live catalog; the smoke feeds synthetic entries (including pad
## duplicates) without touching a profile.
static func detect(items: Array) -> Array:
	var by_slot := {}
	for item in items:
		for slot in (item.get("slots", []) as Array):
			var key := slot_key(slot as Dictionary)
			if not by_slot.has(key):
				by_slot[key] = []
			(by_slot[key] as Array).append(str(item.get("id", "")))
	var slot_keys: Array = by_slot.keys()
	slot_keys.sort()
	var found: Array = []
	for key in slot_keys:
		var owners: Array = by_slot[key]
		if owners.size() < 2:
			continue
		for i in owners.size():
			for j in range(i + 1, owners.size()):
				var a := str(owners[i])
				var b := str(owners[j])
				if is_allowed_pair(a, b):
					continue
				var shared := _shared_contexts_in(items, a, b)
				if shared.is_empty():
					continue
				var slot := _owning_slot(a, str(key), items)
				found.append({
					"slot": str(key),
					"kind": str(slot.get("kind", "key")),
					"code": int(slot.get("code", 0)),
					"mod": str(slot.get("mod", "none")),
					"a": a,
					"b": b,
					"contexts": shared,
				})
	found.sort_custom(_conflict_less)
	return found


static func conflict_count(bindings = null) -> int:
	return scan(bindings).size()


## i18n key for one sort mode's short label (shared by the Settings indicator).
static func sort_label_key(mode: String) -> String:
	return "base.ui.menu.settings.conflicts.sort." + sanitize_sort_mode(mode)


## Unknown or non-string modes fall back to `default`.
static func sanitize_sort_mode(mode) -> String:
	var value := str(mode)
	return value if SORT_MODES.has(value) else DEFAULT_SORT


## Next mode in the fixed cycle, wrapping back to `default`.
static func next_sort_mode(mode: String) -> String:
	var index := SORT_MODES.find(sanitize_sort_mode(mode))
	return str(SORT_MODES[(index + 1) % SORT_MODES.size()])


## Reorder conflicts for display without changing the set. `default` returns
## the exact `scan()` order. Action sorts by the two action ids, Binding by the
## semantic slot (kind, modifier, numeric code), and Kind groups keyboard
## before gamepad then by action. Every mode finishes on action id then slot
## key, so equal primary keys never depend on input or dictionary order.
static func sort_conflicts(conflicts: Array, mode: String) -> Array:
	var result: Array = conflicts.duplicate(true)
	var active := sanitize_sort_mode(mode)
	if active == DEFAULT_SORT:
		return result
	result.sort_custom(func(a, b): return _sort_conflict_less(a, b, active))
	return result


## The other action that already owns `key` for `action_id` in a shared
## context, or `""`. The UI calls this before `capture_key`, so a refused
## capture never mutates the draft map. The candidate replaces the action's
## whole key slot, matching what a capture assigns.
static func conflict_for_capture(action_id: String, key: int, bindings = null) -> String:
	if not InputBindings.is_rebind_action(action_id):
		return ""
	var map: Dictionary = (bindings if bindings != null else live_bindings()).duplicate(true)
	if InputBindings.is_move_action(action_id):
		(map["movement"] as Dictionary)[action_id] = int(key)
	else:
		(map["actions"] as Dictionary)[action_id] = int(key)
	for conflict in scan(map):
		var a := str(conflict["a"])
		var b := str(conflict["b"])
		var other := ""
		if a == action_id:
			other = b
		elif b == action_id:
			other = a
		else:
			continue
		# Fixed world/editor chords are contextual hard bindings, not rebindable
		# actions: they do not block capturing a movement or build key.
		if not is_rebindable(other):
			continue
		return other
	return ""


## The other catalog action that already owns `button` for a pad action in a
## shared context, or `""`. Checks fitted fixed pad slots too, so binding a
## button to MISC1/LB/RB names the shipped shortcut it would shadow. The UI
## calls this before `capture_pad_button` so a refusal never mutates the map.
static func conflict_for_pad_capture(action_id: String, button: int, bindings = null) -> String:
	var spec := entry(action_id)
	if str(spec.get("source", "")) != "pad_action" \
			or not bool(spec.get("rebindable", false)):
		return ""
	var base := pad_action_of(action_id)
	var map: Dictionary = (bindings if bindings != null else live_bindings()).duplicate(true)
	if not map.has("pad_actions") or not (map["pad_actions"] is Dictionary):
		map["pad_actions"] = InputBindings.pad_action_buttons()
	(map["pad_actions"] as Dictionary)[base] = int(button)
	for conflict in scan(map):
		var a := str(conflict["a"])
		var b := str(conflict["b"])
		if a == action_id:
			return b
		if b == action_id:
			return a
	return ""


static func is_allowed_pair(a: String, b: String) -> bool:
	for pair in ALLOWED_PAIRS:
		var first := str(pair.get("a", ""))
		var second := str(pair.get("b", ""))
		if (first == a and second == b) or (first == b and second == a):
			return true
	return false


## Which side a one-click reset should move: the action whose live slot differs
## from its shipped default. Both differ -> the later id; neither -> the later
## id. Always one of the two conflict actions.
static func offender(conflict: Dictionary, bindings = null) -> String:
	var map: Dictionary = bindings if bindings != null else live_bindings()
	var a := str(conflict.get("a", ""))
	var b := str(conflict.get("b", ""))
	var defaults := default_bindings()
	var a_differs := _signature(a, map) != _signature(a, defaults)
	var b_differs := _signature(b, map) != _signature(b, defaults)
	if a_differs and not b_differs:
		return a
	if b_differs and not a_differs:
		return b
	return b


## The single headless startup line. Pure, so the smoke can print the warn
## variant without a second boot.
static func startup_line(bindings = null) -> String:
	var count := conflict_count(bindings)
	return "%s status=%s conflicts=%d" % [
		MARKER,
		"warn" if count > 0 else "ok",
		count,
	]


# --- Copy / Export TSV ------------------------------------------------------
#
# Read-only table over every modeled conflict (docs/102 §5). Rows default to
# the deterministic `scan()` slot-then-catalog order; the Settings list passes
# its active sort order so display and Copy/Export always agree. Selection,
# scroll, search, focus, and locale UI state can neither reorder nor filter
# it. The columns mirror only what the panel models: the
# active profile, both action ids and labels, the shared binding, the shared
# contexts, the binding kind, and an explicit Missing reason.

const EXPORT_FILENAME := "keybind_conflicts.tsv"
const EXPORT_DIR := "user://exports"
const EXPORT_MAX_ROWS := 1024
const EXPORT_MAX_BYTES := 1_048_576
const EXPORT_DASH := "—"
const EXPORT_COLUMN_IDS := [
	"profile", "action", "label", "binding", "conflicts_with",
	"conflict_label", "contexts", "kind", "missing",
]
const EXPORT_COLUMN_FALLBACKS := {
	"profile": "Profile",
	"action": "Action",
	"label": "Label",
	"binding": "Binding",
	"conflicts_with": "Conflicts with",
	"conflict_label": "Conflicting action",
	"contexts": "Contexts",
	"kind": "Kind",
	"missing": "Missing",
}


## Localized header row, in the fixed `EXPORT_COLUMN_IDS` order.
static func export_columns(i18n = null) -> Array:
	var columns: Array = []
	for raw_id in EXPORT_COLUMN_IDS:
		var column_id := str(raw_id)
		columns.append(_export_t(
			i18n,
			"base.ui.menu.settings.conflicts.export.column." + column_id,
			str(EXPORT_COLUMN_FALLBACKS.get(column_id, column_id))
		))
	return columns


## Every modeled conflict row plus its counts. `conflicts` defaults to
## `scan(bindings)`; the seam lets a smoke feed a malformed row without
## touching a profile. Missing values carry an explicit reason.
static func export_stats(
	bindings = null, i18n = null, conflicts = null
) -> Dictionary:
	var map: Dictionary = (
		(bindings as Dictionary).duplicate(true)
		if bindings is Dictionary else live_bindings()
	)
	var items: Array = conflicts if conflicts is Array else scan(map)
	var none_text := _export_t(
		i18n, "base.ui.menu.settings.conflicts.export.none", "None"
	)
	var profile := Profile.active_profile()
	var rows: Array = []
	var missing := 0
	for raw in items:
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw
		var reasons: Array = []
		var action_id := _export_action(
			str(entry.get("a", "")), i18n, reasons
		)
		var other_id := _export_action(
			str(entry.get("b", "")), i18n, reasons
		)
		var label := _export_label(str(entry.get("a", "")), i18n, reasons)
		var other_label := _export_label(
			str(entry.get("b", "")), i18n, reasons
		)
		var slot := {
			"kind": str(entry.get("kind", "key")),
			"code": int(entry.get("code", 0)),
			"mod": str(entry.get("mod", "none")),
		}
		var binding := _export_slot(slot, i18n, reasons)
		var kind := _export_kind(str(slot["kind"]), i18n, reasons)
		var contexts: Array = []
		for context in entry.get("contexts", []):
			contexts.append(str(context))
		contexts.sort()
		var context_text := ", ".join(PackedStringArray(contexts))
		if contexts.is_empty():
			context_text = EXPORT_DASH
			reasons.append(_export_t(
				i18n,
				"base.ui.menu.settings.conflicts.export.missing.context",
				"No shared context"
			))
		rows.append([
			profile,
			action_id,
			label,
			binding,
			other_id,
			other_label,
			context_text,
			kind,
			(
				" · ".join(PackedStringArray(reasons))
				if not reasons.is_empty() else none_text
			),
		])
		if not reasons.is_empty():
			missing += 1
	return {
		"rows": rows,
		"count": rows.size(),
		"missing": missing,
		"profile": profile,
	}


static func export_rows(bindings = null, i18n = null, conflicts = null) -> Array:
	return export_stats(bindings, i18n, conflicts).get("rows", [])


static func export_summary(bindings = null, i18n = null, conflicts = null) -> String:
	var stats := export_stats(bindings, i18n, conflicts)
	return _export_t(
		i18n,
		"base.ui.menu.settings.conflicts.export.summary",
		"Keybind conflicts — {profile} · {rows} rows · {missing} missing",
		{
			"profile": str(stats.get("profile", "")),
			"rows": _export_int(i18n, int(stats.get("count", 0))),
			"missing": _export_int(i18n, int(stats.get("missing", 0))),
		}
	)


static func export_missing_summary(missing: int, i18n = null) -> String:
	return _export_t(
		i18n,
		"base.ui.menu.settings.conflicts.export.missing_summary",
		"Missing values: {count}",
		{"count": _export_int(i18n, missing)}
	)


## Localized summary lines plus the escaped header and rows, LF endings, and a
## trailing newline. Empty when there is nothing modeled to export.
static func export_build_text(
	bindings = null, i18n = null, conflicts = null
) -> String:
	var stats := export_stats(bindings, i18n, conflicts)
	if int(stats.get("count", 0)) <= 0:
		return ""
	var summary := export_summary(bindings, i18n, conflicts).replace(
		"\r", " "
	).replace("\n", " ")
	var missing_line := export_missing_summary(
		int(stats.get("missing", 0)), i18n
	).replace("\r", " ").replace("\n", " ")
	return (
		"# " + summary + "\n# " + missing_line + "\n"
		+ format_tsv(export_columns(i18n), stats.get("rows", []))
	)


static func export_within_bounds(
	bindings = null, i18n = null,
	max_rows: int = EXPORT_MAX_ROWS, max_bytes: int = EXPORT_MAX_BYTES,
	conflicts = null
) -> bool:
	var stats := export_stats(bindings, i18n, conflicts)
	var count := int(stats.get("count", 0))
	var limit_rows := max_rows if max_rows > 0 else EXPORT_MAX_ROWS
	var limit_bytes := max_bytes if max_bytes > 0 else EXPORT_MAX_BYTES
	if count <= 0 or count > limit_rows:
		return false
	return (
		export_build_text(bindings, i18n, conflicts)
		.to_utf8_buffer().size() <= limit_bytes
	)


## Standard TSV field escaping: backslashes are doubled so an escaped tab can
## never be mistaken for a literal one; fields with tabs, newlines, carriage
## returns, or quotes are double-quoted with quotes doubled.
static func tsv_escape(value: String) -> String:
	var text := value.replace("\\", "\\\\")
	if not (
		text.contains("\t") or text.contains("\n")
		or text.contains("\r") or text.contains("\"")
	):
		return text
	return "\"" + text.replace("\"", "\"\"") + "\""


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for raw_row in rows:
		var row: Array = raw_row if raw_row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for index in columns.size():
			var cell := str(row[index]) if index < row.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


## Write the modeled table atomically through a `.tmp` sibling plus rename.
## `path` may be a file, a directory, or a trailing-slash directory. Only the
## export file is written. Row/byte caps refuse before any file is touched.
static func export_tsv(
	path: String = "",
	bindings = null,
	i18n = null,
	max_rows: int = EXPORT_MAX_ROWS,
	max_bytes: int = EXPORT_MAX_BYTES,
	conflicts = null
) -> Dictionary:
	var stats := export_stats(bindings, i18n, conflicts)
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": int(stats.get("count", 0)),
		"missing": int(stats.get("missing", 0)),
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if int(stats.get("count", 0)) <= 0:
		result["status"] = "empty"
		result["error"] = "empty"
		return result
	var limit_rows := max_rows if max_rows > 0 else EXPORT_MAX_ROWS
	var limit_bytes := max_bytes if max_bytes > 0 else EXPORT_MAX_BYTES
	if int(stats.get("count", 0)) > limit_rows:
		result["status"] = "too_large"
		result["error"] = "too_large"
		return result
	var content := export_build_text(bindings, i18n, conflicts)
	result["bytes"] = content.to_utf8_buffer().size()
	if int(result["bytes"]) > limit_bytes:
		result["status"] = "too_large"
		result["error"] = "too_large"
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = EXPORT_DIR.path_join(EXPORT_FILENAME)
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(EXPORT_FILENAME)
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	elif not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["text"] = content
	return result


## Copy the modeled table. The injectable `clipboard_seam(text) -> bool` is the
## headless test hook; the real DisplayServer clipboard is used only when
## available. A refused or headless clipboard reports unavailable honestly
## while the exact text stays recorded in the result.
static func copy_tsv(
	bindings = null, i18n = null, clipboard_seam := Callable(),
	conflicts = null
) -> Dictionary:
	var stats := export_stats(bindings, i18n, conflicts)
	var result := {
		"ok": false,
		"status": "empty",
		"rows": int(stats.get("count", 0)),
		"bytes": 0,
		"text": "",
		"clipboard": false,
		"written": false,
		"reason": "",
	}
	if int(stats.get("count", 0)) <= 0:
		return result
	var text := export_build_text(bindings, i18n, conflicts)
	result["bytes"] = text.to_utf8_buffer().size()
	result["text"] = text
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		var copied := bool(accepted)
		result["clipboard"] = copied
		result["written"] = copied
		result["status"] = "copied" if copied else "unavailable"
		if not copied:
			result["reason"] = "refused"
	else:
		var headless := DisplayServer.get_name() == "headless"
		if not headless and DisplayServer.has_feature(
				DisplayServer.FEATURE_CLIPBOARD):
			DisplayServer.clipboard_set(text)
			result["clipboard"] = true
			result["written"] = true
			result["status"] = "copied"
		else:
			result["status"] = "unavailable"
			result["reason"] = "headless" if headless else "no_clipboard"
	result["ok"] = true
	return result


static func _export_action(action_id: String, i18n, reasons: Array) -> String:
	var text := action_id.strip_edges()
	if text.is_empty():
		reasons.append(_export_t(
			i18n,
			"base.ui.menu.settings.conflicts.export.missing.action",
			"No action"
		))
		return EXPORT_DASH
	return text


static func _export_label(action_id: String, i18n, reasons: Array) -> String:
	var text := _export_t(i18n, label_key(action_id), "")
	if text.is_empty() or text.begins_with("!") or not exists(action_id):
		reasons.append(_export_t(
			i18n,
			"base.ui.menu.settings.conflicts.export.missing.label",
			"No action label"
		))
		return EXPORT_DASH
	return text


static func _export_slot(slot: Dictionary, i18n, reasons: Array) -> String:
	var kind := str(slot.get("kind", "key"))
	var code := int(slot.get("code", 0))
	if kind == "pad":
		var pad := InputBindings.pad_button_label(code)
		if pad.is_empty():
			reasons.append(_export_t(
				i18n,
				"base.ui.menu.settings.conflicts.export.missing.binding",
				"No binding"
			))
			return EXPORT_DASH
		return pad
	if kind == "axis":
		return _export_t(
			i18n,
			"base.ui.menu.settings.conflicts.export.axis",
			"Axis {axis}",
			{"axis": str(code)}
		)
	if kind != "key" or code <= 0:
		reasons.append(_export_t(
			i18n,
			"base.ui.menu.settings.conflicts.export.missing.binding",
			"No binding"
		))
		return EXPORT_DASH
	var label := OS.get_keycode_string(code)
	if label.is_empty():
		label = "#%d" % code
	return _export_mod_prefix(str(slot.get("mod", "none"))) + label


static func _export_kind(kind: String, i18n, reasons: Array) -> String:
	match kind:
		"key":
			return _export_t(
				i18n, "base.ui.menu.settings.conflicts.export.kind.key", "Key"
			)
		"pad":
			return _export_t(
				i18n,
				"base.ui.menu.settings.conflicts.export.kind.pad",
				"Gamepad"
			)
		"axis":
			return _export_t(
				i18n, "base.ui.menu.settings.conflicts.export.kind.axis", "Axis"
			)
	reasons.append(_export_t(
		i18n,
		"base.ui.menu.settings.conflicts.export.missing.kind",
		"Unknown binding kind"
	))
	return EXPORT_DASH


static func _export_mod_prefix(mod: String) -> String:
	match mod:
		"ctrl":
			return "Ctrl+"
		"shift":
			return "Shift+"
		"alt":
			return "Alt+"
		"meta":
			return "Meta+"
	return ""


## Localized text with an English fallback, so the model also works without an
## i18n object (headless model tests) and never leaks a raw `!key!`.
static func _export_t(
	i18n, key: String, fallback: String, params: Dictionary = {}
) -> String:
	if i18n != null and i18n.has_method("t"):
		var text := str(i18n.t(key, params))
		if not text.is_empty() and not text.begins_with("!"):
			return text
	var out := fallback
	for name in params.keys():
		out = out.replace("{%s}" % str(name), str(params[name]))
	return out


static func _export_int(i18n, value: int) -> String:
	if i18n != null and i18n.has_method("format_int"):
		return str(i18n.format_int(value))
	return str(value)


static func _signature(action_id: String, bindings) -> String:
	var keys: Array = []
	for slot in slots(action_id, bindings):
		keys.append(slot_key(slot as Dictionary))
	keys.sort()
	return ",".join(PackedStringArray(keys))


static func _shared_contexts(a: String, b: String) -> Array:
	var shared: Array = []
	for context in contexts(a):
		if contexts(b).has(context):
			shared.append(str(context))
	shared.sort()
	return shared


static func _shared_contexts_in(items: Array, a: String, b: String) -> Array:
	var first: Array = []
	var second: Array = []
	for item in items:
		if str(item.get("id", "")) == a:
			first = item.get("contexts", [])
		elif str(item.get("id", "")) == b:
			second = item.get("contexts", [])
	var shared: Array = []
	for context in first:
		if second.has(context):
			shared.append(str(context))
	shared.sort()
	return shared


## One representative slot for the pair, so the conflict row can print a key
## name. Falls back to parsing the slot key when the owner has several slots.
static func _owning_slot(action_id: String, key: String, items: Array) -> Dictionary:
	for item in items:
		if str(item.get("id", "")) != action_id:
			continue
		for slot in (item.get("slots", []) as Array):
			if slot_key(slot as Dictionary) == key:
				return (slot as Dictionary).duplicate(true)
	var parts := key.split(":")
	return {
		"kind": parts[0] if parts.size() > 0 else "key",
		"code": int(parts[1]) if parts.size() > 1 else 0,
		"mod": parts[2] if parts.size() > 2 else "none",
	}


static func _conflict_less(a, b) -> bool:
	var left := str(a.get("slot", ""))
	var right := str(b.get("slot", ""))
	if left != right:
		return left < right
	var left_a := _order_of(str(a.get("a", "")))
	var right_a := _order_of(str(b.get("a", "")))
	if left_a != right_a:
		return left_a < right_a
	return _order_of(str(a.get("b", ""))) < _order_of(str(b.get("b", "")))


## Total order for one non-default sort mode. The mode-specific primary key is
## followed by action id (`a`, then `b`) and finally the slot key, which is
## unique per conflict, so `sort_custom` never depends on input order.
static func _sort_conflict_less(a, b, mode: String) -> bool:
	var left: Dictionary = a
	var right: Dictionary = b
	var primary := 0
	match mode:
		"action":
			primary = _compare_text(str(left.get("a", "")), str(right.get("a", "")))
			if primary == 0:
				primary = _compare_text(str(left.get("b", "")), str(right.get("b", "")))
		"binding":
			primary = _compare_slots(left, right)
		"kind":
			primary = _kind_rank(left) - _kind_rank(right)
			if primary == 0:
				primary = _compare_text(str(left.get("a", "")), str(right.get("a", "")))
				if primary == 0:
					primary = _compare_text(str(left.get("b", "")), str(right.get("b", "")))
	if primary != 0:
		return primary < 0
	var by_a := _compare_text(str(left.get("a", "")), str(right.get("a", "")))
	if by_a != 0:
		return by_a < 0
	var by_b := _compare_text(str(left.get("b", "")), str(right.get("b", "")))
	if by_b != 0:
		return by_b < 0
	return _compare_text(str(left.get("slot", "")), str(right.get("slot", ""))) < 0


static func _compare_text(a: String, b: String) -> int:
	if a == b:
		return 0
	return -1 if a < b else 1


## Semantic slot order: keyboard before gamepad, then modifier, then the
## numeric code (so `1` sorts before an arrow key), then the raw identity.
static func _compare_slots(a: Dictionary, b: Dictionary) -> int:
	var kind := _kind_rank(a) - _kind_rank(b)
	if kind != 0:
		return kind
	var mod := _mod_rank(str(a.get("mod", "none"))) - _mod_rank(str(b.get("mod", "none")))
	if mod != 0:
		return mod
	var mod_name := _compare_text(str(a.get("mod", "none")), str(b.get("mod", "none")))
	if mod_name != 0:
		return mod_name
	var code := int(a.get("code", 0)) - int(b.get("code", 0))
	if code != 0:
		return code
	return _compare_text(str(a.get("slot", "")), str(b.get("slot", "")))


static func _kind_rank(conflict: Dictionary) -> int:
	match str(conflict.get("kind", "key")):
		"key":
			return 0
		"pad":
			return 1
	return 2


static func _mod_rank(mod: String) -> int:
	match mod:
		"none":
			return 0
		"shift":
			return 1
		"ctrl":
			return 2
		"alt":
			return 3
	return 4


## Catalog position, so conflicts list and refusal naming follow the table
## (camera, build, editor, UI, system) instead of alphabetical ids.
static func _order_of(action_id: String) -> int:
	var index := ids().find(action_id)
	return index if index >= 0 else 9999
