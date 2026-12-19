extends Node

## Process-wide hand-off flags for scene changes (docs/94 M0.4).
##
## Autoloaded as `AppState`. The main menu sets `resume_requested` immediately
## before opening `world_placement.tscn`; the world scene consumes (clears) the
## flag in `_ready` and loads the campaign save once. Keeping this in an
## autoload avoids threading a resume argument through `change_scene_to_file`
## and leaves every existing scene/smoke entry point untouched.
##
## This node owns no state beyond the flags and has no side effects in
## `_enter_tree`, `_ready`, or `_process`.

var resume_requested := false
## Set by the menu when New City starts a fresh campaign.
var new_city_requested := false
## Set by the menu before opening the blueprint browser; the browser consumes
## it on Back/Esc so a standalone browser launch still quits.
var blueprint_browser_return := false
## Localized menu-started load failure. The world scene sets it (so the menu
## can explain a failed Continue/Load Game instead of leaving the player in a
## half-open world) and the menu consumes it on the next `_ready`.
var menu_load_error := ""
## Structured local content refusal carried beside `menu_load_error`. Non-empty
## while a menu-started load failed because the saved world's live content pack
## is missing/mismatched/malformed; the menu shows the read-only mismatch panel
## and clears this on the next `_ready`. Contains `{code, message, detail}`.
var menu_content_failure := {}

## Save-slot selection (M0 save depth).
##
## Slots are 1-based; the menu sets the slot it found before opening the world,
## and the world scene may also take `--slot N`. Values outside 1..3 clamp.
const SLOT_COUNT := 3
var selected_slot := 1


static func clamp_slot(slot: int) -> int:
	return clampi(slot, 1, SLOT_COUNT)


func set_slot(slot: int) -> int:
	selected_slot = clamp_slot(slot)
	return selected_slot
