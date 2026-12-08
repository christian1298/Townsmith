## Editor usage metrics for manual playtests.
##
## Counts coarse authoring actions only: placement/removal, undo/redo, saves,
## loads, palette choices, brush cycles, door edits, and library inserts. It
## stores no cell coordinates, blueprint names, or free text, so a recording
## stays safe to share. `--editor-playtest` writes the snapshot to
## `user://editor_metrics.json` on exit; the normal editor never writes it.
extends RefCounted

var started_msec := Time.get_ticks_msec()
var actions: Dictionary = {}
var details: Dictionary = {}
var history_max := 0
var last_save: Dictionary = {}


## Record one action. `detail` is a short stable tag (material id, brush name,
## door state) and never user text.
func record(action: String, detail: String = "") -> void:
	actions[action] = int(actions.get(action, 0)) + 1
	if not detail.is_empty():
		details[detail] = int(details.get(detail, 0)) + 1


## Track how deep the undo history grows during the session.
func note_history(depth: int) -> void:
	history_max = maxi(history_max, depth)


## Remember the shape of the last successful save. Only counts, no path/hash.
func record_save(solid_voxels: int, rooms: int) -> void:
	last_save = {"solid_voxels": solid_voxels, "rooms": rooms}


func snapshot() -> Dictionary:
	return {
		"duration_s": float(Time.get_ticks_msec() - started_msec) / 1000.0,
		"actions": actions.duplicate(true),
		"details": details.duplicate(true),
		"history_max": history_max,
		"last_save": last_save.duplicate(true),
	}


## Write the snapshot as pretty JSON. Returns false when the file cannot open.
func write(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(snapshot(), "\t"))
	file.close()
	return true
