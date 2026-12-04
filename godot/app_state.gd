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
