extends SceneTree

## Headless bridge smoke for `terrain_chunk_cells`.
##
## Pins chunk-local border mapping in one place:
## - edits at the near `(0, 0)` and far `(255, 255)` corners of chunk `(0, 0)`
##   stay in that chunk and use their exact local coordinates;
## - the four neighbouring chunks stay empty, so no edit leaks across a border;
## - a distant edit at world `(519, -253)` maps by floor division to chunk
##   `(2, -1)` local `(7, 3)`, and the naive chunk `(519, -253)` stays empty;
## - the streamer's `chunk_cell_count()` matches the bridge `cells`, and its
##   derived `last` matches `cells - 1`.
##
## Run:
##   godot --headless --path godot -s res://terrain_chunk_cells_smoke.gd
##
## `scripts/smoke_terrain_cells.sh` runs this twice and requires the same
## marker and checksum.

const TerrainStreamer = preload("res://terrain_streamer.gd")

const SEED := 2026
const ORIGIN_CELLS := 256
const ORIGIN_LAST := 255
const ORIGIN_CELL_COUNT := 256 * 256
const CHUNK_METERS := 256.0

const NEAR_HEIGHT := 40
const FAR_HEIGHT := 52
const DISTANT_HEIGHT := 33
const DISTANT_WORLD_X := 519
const DISTANT_WORLD_Z := -253
const DISTANT_CHUNK_X := 2
const DISTANT_CHUNK_Z := -1
const DISTANT_LOCAL_X := 7
const DISTANT_LOCAL_Z := 3

const CHECKSUM_OFFSET := 2166136261
const CHECKSUM_PRIME := 16777619

func _init() -> void:
	var core := TownsmithCore.new()

	var near := core.terrain_edit_height(SEED, 0, 0, NEAR_HEIGHT)
	if not _check(bool(near.get("ok", false)), "edit_near_failed", str(near)):
		return
	if not _check(
		int(near.get("chunk_x", -1)) == 0
		and int(near.get("chunk_z", -1)) == 0
		and int(near.get("local_x", -1)) == 0
		and int(near.get("local_z", -1)) == 0,
		"edit_near_mapping",
		str(near)
	):
		return

	var far := core.terrain_edit_height(SEED, 255, 255, FAR_HEIGHT)
	if not _check(bool(far.get("ok", false)), "edit_far_failed", str(far)):
		return
	if not _check(
		int(far.get("chunk_x", -1)) == 0
		and int(far.get("chunk_z", -1)) == 0
		and int(far.get("local_x", -1)) == 255
		and int(far.get("local_z", -1)) == 255,
		"edit_far_mapping",
		str(far)
	):
		return

	var distant := core.terrain_edit_height(
		SEED, DISTANT_WORLD_X, DISTANT_WORLD_Z, DISTANT_HEIGHT
	)
	if not _check(bool(distant.get("ok", false)), "edit_distant_failed", str(distant)):
		return
	if not _check(
		int(distant.get("chunk_x", 0)) == DISTANT_CHUNK_X
		and int(distant.get("chunk_z", 0)) == DISTANT_CHUNK_Z
		and int(distant.get("local_x", -1)) == DISTANT_LOCAL_X
		and int(distant.get("local_z", -1)) == DISTANT_LOCAL_Z,
		"edit_distant_mapping",
		str(distant)
	):
		return

	var origin: Dictionary = core.terrain_chunk_cells(0, 0)
	if not _check(bool(origin.get("ok", false)), "origin_query_failed", str(origin)):
		return
	if not _check(
		int(origin.get("cells", -1)) == ORIGIN_CELLS,
		"origin_cells",
		str(origin.get("cells", null))
	):
		return
	if not _check(
		int(origin.get("last", -1)) == ORIGIN_LAST,
		"origin_last",
		str(origin.get("last", null))
	):
		return
	if not _check(
		int(origin.get("cell_count", -1)) == ORIGIN_CELL_COUNT,
		"origin_cell_count",
		str(origin.get("cell_count", null))
	):
		return
	if not _check(
		is_equal_approx(float(origin.get("chunk_size_m", -1.0)), CHUNK_METERS),
		"origin_chunk_size",
		str(origin.get("chunk_size_m", null))
	):
		return

	var origin_edits: Array = origin.get("edits", [])
	if not _check(origin_edits.size() == 2, "origin_edit_count", str(origin_edits.size())):
		return
	if not _check(
		_cell_at(origin_edits, 0, 0, NEAR_HEIGHT),
		"origin_near_cell",
		str(origin_edits)
	):
		return
	if not _check(
		_cell_at(origin_edits, 255, 255, FAR_HEIGHT),
		"origin_far_cell",
		str(origin_edits)
	):
		return

	var neighbours := [
		Vector2i(1, 0),
		Vector2i(-1, 0),
		Vector2i(0, 1),
		Vector2i(0, -1),
	]
	for neighbour in neighbours:
		var result: Dictionary = core.terrain_chunk_cells(neighbour.x, neighbour.y)
		if not _check(
			bool(result.get("ok", false)), "neighbour_query_failed", str(neighbour)
		):
			return
		if not _check(
			(result.get("edits", []) as Array).is_empty(),
			"neighbour_not_empty",
			"%d,%d %s" % [neighbour.x, neighbour.y, str(result.get("edits", []))]
		):
			return

	var distant_chunk: Dictionary = core.terrain_chunk_cells(
		DISTANT_CHUNK_X, DISTANT_CHUNK_Z
	)
	if not _check(
		bool(distant_chunk.get("ok", false)), "distant_chunk_query_failed", str(distant_chunk)
	):
		return
	var distant_edits: Array = distant_chunk.get("edits", [])
	if not _check(
		distant_edits.size() == 1, "distant_edit_count", str(distant_edits.size())
	):
		return
	if not _check(
		_cell_at(distant_edits, DISTANT_LOCAL_X, DISTANT_LOCAL_Z, DISTANT_HEIGHT),
		"distant_cell",
		str(distant_edits)
	):
		return

	var naive_chunk: Dictionary = core.terrain_chunk_cells(
		DISTANT_WORLD_X, DISTANT_WORLD_Z
	)
	if not _check(
		bool(naive_chunk.get("ok", false)), "naive_chunk_query_failed", str(naive_chunk)
	):
		return
	if not _check(
		(naive_chunk.get("edits", []) as Array).is_empty(),
		"naive_chunk_not_empty",
		str(naive_chunk.get("edits", []))
	):
		return

	var streamer = TerrainStreamer.new()
	var streamer_cells := int(streamer.chunk_cell_count())
	var streamer_last := streamer_cells - 1
	streamer.free()
	if not _check(
		streamer_cells == ORIGIN_CELLS, "streamer_cells", str(streamer_cells)
	):
		return
	if not _check(
		streamer_last == int(origin.get("last", -1)), "streamer_last", str(streamer_last)
	):
		return

	var checksum := _checksum()
	print(
		"TERRAIN_CHUNK_CELLS status=ok near=2 far=1 cells=%d checksum=%08x"
		% [ORIGIN_CELLS, checksum]
	)
	quit(0)

## True when the edit list contains the given local cell and height.
func _cell_at(edits: Array, x: int, z: int, height: int) -> bool:
	if edits.size() <= 0:
		return false
	for edit in edits:
		if (
			int(edit.get("x", -1)) == x
			and int(edit.get("z", -1)) == z
			and int(edit.get("height", -1)) == height
		):
			return true
	return false

## 32-bit FNV-1a over the ordered edit facts, so a mapping regression changes
## the marker instead of only the failure line.
func _checksum() -> int:
	var payload := "origin:0,0,%d;0,0,255,255,%d;distant:%d,%d,%d,%d,%d" % [
		NEAR_HEIGHT,
		FAR_HEIGHT,
		DISTANT_CHUNK_X,
		DISTANT_CHUNK_Z,
		DISTANT_LOCAL_X,
		DISTANT_LOCAL_Z,
		DISTANT_HEIGHT,
	]
	var hash := CHECKSUM_OFFSET
	for byte in payload.to_utf8_buffer():
		hash = (hash ^ byte) & 0xffffffff
		hash = (hash * CHECKSUM_PRIME) & 0xffffffff
	return hash

func _check(ok: bool, code: String, detail: String = "") -> bool:
	if ok:
		return true
	print("TERRAIN_CHUNK_CELLS status=fail code=%s detail=%s" % [code, detail])
	quit(1)
	return false
