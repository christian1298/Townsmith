class_name ZoneBrush
extends RefCounted

## Freehand zoning brush (docs/02, docs/100 B-21, D-050).
##
## The shell feeds pointer cells in as the player drags. Every newly entered
## cell is queued, then flushed in bounded batches of `MAX_BATCH` through the
## bridge's existing `zone_paint` / `zone_erase` calls. A cell that already has
## the target kind is never written and never counted, so `changed_count()` is
## the number of cells whose painted mix actually changes.
##
## The first coordinate outside the world bounds (or the first batch the bridge
## rejects) stops the stroke: `invalid` stays set, later cells are ignored, and
## `last_error()` carries the reason for the toast. Nothing mutates the zone
## store except the batched paint/erase calls.
##
## `undo()` restores the pre-stroke kind of every changed cell, in batches, so
## one `Ctrl+Z` returns the exact prior mix and checksum.

const CELL_M := 4.0
## `MAX_WORLD_COORD_M` (1,000,000 m) divided by the 4 m cell, mirroring
## `core_city::zone::MAX_ZONE_CELL_COORD`. Checked before the bridge so a drag
## off the edge stops at the first bad cell instead of rejecting the batch.
const MAX_CELL_COORD := 250000
## Largest single `zone_paint` / `zone_erase` request. Keeps one flush a small
## ordered command and bounds the snapshot read.
const MAX_BATCH := 256

var core = null
var seed := 0
var active := false
var kind := "residential"
var invalid := false
var invalid_at := Vector2i(-999999, -999999)

var _cursor := Vector2i(-999999, -999999)
var _path: Array[Vector2i] = []
var _entered: Dictionary = {}
var _pending: Array[Vector2i] = []
var _changed := 0
var _paint_calls := 0
var _total := 0
var _error := ""

# Changed cells and their prior kind, for the in-progress stroke.
var _stroke_cells: Array[Vector2i] = []
var _stroke_prior: Dictionary = {}
# Completed stroke, kept for exactly one `undo()`.
var _undo_cells: Array[Vector2i] = []
var _undo_prior: Dictionary = {}

func cell_key(cell: Vector2i) -> String:
	return "%d,%d" % [cell.x, cell.y]

func is_active() -> bool:
	return active

func is_invalid() -> bool:
	return invalid

func changed_count() -> int:
	return _changed

func paint_calls() -> int:
	return _paint_calls

func total_count() -> int:
	return _total

func last_error() -> String:
	return _error

func has_undo() -> bool:
	return not _undo_cells.is_empty()

func preview_cells() -> Array[Vector2i]:
	return _path

## i18n key for the current stroke; the shell formats `{count}`.
func status_key() -> String:
	if invalid:
		return "base.ui.world.zone_brush_invalid"
	if active:
		return "base.ui.world.zone_brush_active"
	if _changed > 0:
		return "base.ui.world.zone_brush_done"
	return "base.ui.world.zone_brush_empty"

## Start a stroke on `cell`, painting it immediately so a click stays a
## one-cell paint. Returns false when the starting cell is invalid.
func begin(core_ref, world_seed: int, cell: Vector2i, paint_kind: String) -> bool:
	cancel()
	core = core_ref
	seed = world_seed
	kind = paint_kind
	active = true
	_cursor = cell
	if not _enter(cell):
		active = false
		return false
	_flush()
	return true

## Extend the stroke to `cell`, walking every cell in between so a fast drag
## cannot skip one. Flushes at most `MAX_BATCH` cells per bridge call, in
## order, and returns the cells this call changed.
func stroke_to(cell: Vector2i) -> int:
	if not active or invalid:
		return 0
	var before := _changed
	for step in _line_cells(_cursor, cell):
		if not _enter(step):
			break
	_cursor = cell
	_flush()
	return _changed - before

## Finish the stroke: flush the tail, promote the stroke to the undo record,
## and leave `active` false. Returns the total cells changed by this stroke.
func end_drag() -> int:
	if not active:
		return 0
	_flush()
	active = false
	_undo_cells = _stroke_cells.duplicate()
	_undo_prior = _stroke_prior.duplicate()
	_stroke_cells.clear()
	_stroke_prior.clear()
	return _changed

## Stop an in-progress stroke and put every cell it changed back. A finished
## stroke is never touched. Returns the number of cells restored.
func cancel() -> int:
	var restored := 0
	if active:
		restored = _restore(_stroke_cells, _stroke_prior)
	active = false
	invalid = false
	invalid_at = Vector2i(-999999, -999999)
	_cursor = Vector2i(-999999, -999999)
	_path.clear()
	_entered.clear()
	_pending.clear()
	_changed = 0
	_total = 0
	_error = ""
	_stroke_cells.clear()
	_stroke_prior.clear()
	return restored

## Drop the last completed stroke's undo record, e.g. after a world load.
func clear() -> void:
	cancel()
	_undo_cells.clear()
	_undo_prior.clear()

## Restore the pre-stroke kind of every cell the last stroke changed.
## Returns the number of cells restored; 0 when there is nothing to undo.
func undo() -> int:
	if active or _undo_cells.is_empty():
		return 0
	var restored := _restore(_undo_cells, _undo_prior)
	_undo_cells.clear()
	_undo_prior.clear()
	return restored

func _target_kind() -> String:
	return "" if kind == "erase" else kind

func _in_bounds(cell: Vector2i) -> bool:
	return absi(cell.x) <= MAX_CELL_COORD and absi(cell.y) <= MAX_CELL_COORD

func _enter(cell: Vector2i) -> bool:
	if invalid:
		return false
	if not _in_bounds(cell):
		invalid = true
		invalid_at = cell
		_error = "coordinate_out_of_range"
		return false
	var key := cell_key(cell)
	if _entered.has(key):
		return true
	_entered[key] = true
	_path.append(cell)
	_pending.append(cell)
	return true

## Paint every queued cell, `MAX_BATCH` at a time. The prior kind is read for
## the whole batch first, so the undo snapshot is exact and the batch call
## never exceeds the cap.
func _flush() -> void:
	while not _pending.is_empty() and not invalid:
		var take := mini(_pending.size(), MAX_BATCH)
		var batch: Array[Vector2i] = []
		for index in range(take):
			batch.append(_pending[index])
		_pending = _pending.slice(take)
		_flush_batch(batch)

func _flush_batch(batch: Array[Vector2i]) -> void:
	if batch.is_empty():
		return
	var probes := PackedInt32Array()
	for cell in batch:
		probes.append(cell.x)
		probes.append(cell.y)
	var kinds: PackedStringArray = core.zone_kinds_at(seed, probes)
	var target := _target_kind()
	var changed: Array[Vector2i] = []
	var prior: Dictionary = {}
	for index in range(batch.size()):
		var was := str(kinds[index]) if index < kinds.size() else ""
		if was == target:
			continue
		changed.append(batch[index])
		prior[cell_key(batch[index])] = was
	if changed.is_empty():
		return
	var packed := _packed(changed)
	var result: Dictionary
	if kind == "erase":
		result = core.zone_erase(seed, packed)
	else:
		result = core.zone_paint(seed, packed, kind)
	_paint_calls += 1
	if not bool(result.get("ok", false)):
		invalid = true
		invalid_at = changed[0]
		_error = str(result.get("error_code", result.get("error", "zone_failed")))
		return
	for cell in changed:
		_stroke_cells.append(cell)
		_stroke_prior[cell_key(cell)] = prior[cell_key(cell)]
	_changed += changed.size()
	_total = int(result.get("count", _total))

## Put `cells` back to their recorded kinds: erase the touched set, then paint
## each prior kind back, both in `MAX_BATCH` batches.
func _restore(cells: Array[Vector2i], prior: Dictionary) -> int:
	if cells.is_empty():
		return 0
	for start in range(0, cells.size(), MAX_BATCH):
		var batch := cells.slice(start, mini(start + MAX_BATCH, cells.size()))
		core.zone_erase(seed, _packed(batch))
	var groups: Dictionary = {}
	for cell in cells:
		var was := str(prior.get(cell_key(cell), ""))
		if was.is_empty():
			continue
		if not groups.has(was):
			groups[was] = []
		groups[was].append(cell)
	for was in groups:
		var group: Array = groups[was]
		for start in range(0, group.size(), MAX_BATCH):
			var batch: Array = group.slice(start, mini(start + MAX_BATCH, group.size()))
			var result: Dictionary = core.zone_paint(seed, _packed(batch), was)
			if not bool(result.get("ok", false)):
				_error = str(result.get("error_code", result.get("error", "zone_failed")))
				return 0
	var state: Dictionary = core.zone_state(seed)
	_total = int(state.get("count", _total))
	return cells.size()

func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell.x))
		out.append(int(cell.y))
	return out

## Inclusive straight line in cell space, so a fast drag cannot skip a cell.
func _line_cells(from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var dx := absi(to.x - from.x)
	var dz := absi(to.y - from.y)
	var sx := signi(to.x - from.x)
	var sz := signi(to.y - from.y)
	var x := from.x
	var z := from.y
	var error := dx - dz
	while true:
		cells.append(Vector2i(x, z))
		if x == to.x and z == to.y:
			break
		var doubled := error * 2
		if doubled > -dz:
			error -= dz
			x += sx
		if doubled < dx:
			error += dx
			z += sz
	return cells
