extends Node3D

## Headless contracts for the chunk rebuild budget profiler.
##
## Checks the pure helpers (priority order, percentile, budget gate, marker
## shape) and the streamer itself: a tiny budget applies one chunk and leaves
## the next staged with its previous mesh still in the scene. The wrapper
## `scripts/smoke_chunk_budget.sh` only needs the final marker line.

const TerrainStreamer = preload("res://terrain_streamer.gd")
const ChunkBudget = preload("res://chunk_budget.gd")

const EXPECTED_MARKER := "CHUNK_BUDGET status=ok frames=10 rebuilt=37 p50=0.250 p95=0.500 max=0.750 dropped=2 budget_ms=1.000"

var failures: Array[String] = []

func _ready() -> void:
	_check_order()
	_check_percentile()
	_check_budget_gate()
	_check_marker()
	await _check_streamer_deferral()
	_report()

func _check(condition: bool, name: String, detail: String = "") -> void:
	if condition:
		print("CHUNK_BUDGET_CHECK %s ok" % name)
		return
	failures.append(name if detail == "" else "%s (%s)" % [name, detail])
	print("CHUNK_BUDGET_CHECK %s failed %s" % [name, detail])

func _check_order() -> void:
	var coords: Array[Vector2i] = [
		Vector2i(2, 0),
		Vector2i(0, 1),
		Vector2i(0, 0),
		Vector2i(1, 0),
		Vector2i(-1, 0),
	]
	var expected: Array[Vector2i] = [
		Vector2i(0, 0),
		Vector2i(-1, 0),
		Vector2i(0, 1),
		Vector2i(1, 0),
		Vector2i(2, 0),
	]
	var first := ChunkBudget.sort_coords(coords, Vector2i.ZERO)
	var second := ChunkBudget.sort_coords(coords, Vector2i.ZERO)
	_check(first == expected, "order_expected", str(first))
	_check(first == second, "order_stable", "%s != %s" % [str(first), str(second)])

func _check_percentile() -> void:
	var sample: Array[float] = [10.0, 20.0, 30.0, 40.0, 50.0]
	_check(is_equal_approx(ChunkBudget.percentile(sample, 0.50), 30.0), "percentile_p50")
	_check(is_equal_approx(ChunkBudget.percentile(sample, 0.95), 50.0), "percentile_p95")
	_check(is_equal_approx(ChunkBudget.percentile([], 0.95), 0.0), "percentile_empty")

func _check_budget_gate() -> void:
	_check(not ChunkBudget.budget_reached(0, 1.0, 0), "budget_requires_first_apply")
	_check(not ChunkBudget.budget_reached(999, 1.0, 1), "budget_under_limit")
	_check(ChunkBudget.budget_reached(1000, 1.0, 1), "budget_at_limit")
	_check(ChunkBudget.budget_reached(0, 0.0, 1) == false, "budget_zero_unlimited")
	_check(ChunkBudget.budget_reached(0, 0.000001, 1), "budget_forces_one_apply")

func _check_marker() -> void:
	var profile := {
		"status": "ok",
		"frames": 10,
		"rebuilt": 37,
		"p50_ms": 0.25,
		"p95_ms": 0.5,
		"max_ms": 0.75,
		"dropped": 2,
		"budget_ms": 1.0,
	}
	var line := ChunkBudget.marker(profile)
	_check(line == EXPECTED_MARKER, "marker_exact", line)
	var parts := line.split(" ")
	var names: Array[String] = []
	for index in range(1, parts.size()):
		names.append(parts[index].split("=")[0])
	var expected_names: Array[String] = [
		"status", "frames", "rebuilt", "p50", "p95", "max", "dropped", "budget_ms",
	]
	_check(parts.size() == 9, "marker_field_count", str(parts.size()))
	_check(names == expected_names, "marker_field_order", str(names))

func _check_streamer_deferral() -> void:
	var streamer = TerrainStreamer.new()
	streamer.rebuild_budget_ms = 0.0
	streamer.track_commit_sequence = true
	add_child(streamer)
	await get_tree().process_frame

	var a := Vector2i(0, 0)
	var b := Vector2i(1, 0)
	var old_mesh_a := ArrayMesh.new()
	var old_mesh_b := ArrayMesh.new()
	streamer._stage_chunk(a, 1, old_mesh_a, 0)
	streamer._stage_chunk(b, 2, old_mesh_b, 0)
	streamer._commit_ready(Vector2i.ZERO)
	_check(streamer.chunks.has(a) and streamer.chunks.has(b), "streamer_seed_commit")
	_check(streamer.commit_sequence == [a, b], "streamer_commit_order", str(streamer.commit_sequence))
	_check(streamer.chunks[b].mesh == old_mesh_b, "streamer_old_mesh_seeded")

	var new_mesh_a := ArrayMesh.new()
	var new_mesh_b := ArrayMesh.new()
	streamer._stage_chunk(a, 1, new_mesh_a, 0)
	streamer._stage_chunk(b, 2, new_mesh_b, 0)
	streamer.rebuild_budget_ms = 0.000001
	streamer.start_rebuild_profile()
	streamer._commit_ready(Vector2i.ZERO)
	var profile := streamer.finish_rebuild_profile()

	_check(streamer.chunks[a].mesh == new_mesh_a, "streamer_budget_hit_applies_first")
	_check(streamer.chunks[b].mesh == old_mesh_b, "streamer_deferred_keeps_old_mesh")
	_check(streamer.ready_chunks.has(b), "streamer_deferred_stays_staged")
	_check(int(profile.get("rebuilt", 0)) == 1, "budget_accounting_rebuilt", str(profile.get("rebuilt")))
	_check(int(profile.get("budget_hits", 0)) == 1, "budget_accounting_hits", str(profile.get("budget_hits")))
	_check(int(profile.get("deferred", 0)) >= 1, "budget_accounting_deferred", str(profile.get("deferred")))

	remove_child(streamer)
	streamer.queue_free()
	await get_tree().process_frame

func _report() -> void:
	if failures.is_empty():
		print("CHUNK_BUDGET_SMOKE status=ok budget=1 defer=1 stable=1 marker=1")
		get_tree().quit(0)
		return
	print("CHUNK_BUDGET_SMOKE status=error failed=%d checks=%s" % [failures.size(), ",".join(failures)])
	get_tree().quit(1)
