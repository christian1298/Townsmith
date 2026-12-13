extends Node

## Headless contract for the freehand zoning brush (docs/02, docs/100 B-21,
## D-050).
##
## Drives the real `ZoneBrush` against the real bridge and the real overlay
## class: a click is still one cell, a drag paints every entered cell in
## bounded batches, the running count matches the changed cells, one undo
## restores the pre-drag kind and checksum, an out-of-bounds cell stops the
## stroke, the pad-shaped stroke (begin, per-tap extension, second accept
## ends) is one undo step, and EN/DE carry every brush string.
##
## Marker (printed once):
##   ZONE_BRUSH status=ok checks=<n> click=1 drag=1 batch=1 undo=1 invalid=1 pad=1

const WorldI18n = preload("res://world_i18n.gd")
const ZoneBrushScript = preload("res://zone_brush.gd")
const ZoneOverlayScript = preload("res://zone_overlay.gd")

const SEED := 2026

var checks := 0
var failures: PackedStringArray = []

func _fail(check: String, detail := "") -> void:
	failures.append(check if detail.is_empty() else "%s(%s)" % [check, detail])

func _ok(condition: bool, check: String, detail := "") -> void:
	if condition:
		checks += 1
	else:
		_fail(check, detail)

func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell.x))
		out.append(int(cell.y))
	return out

func _count(core) -> int:
	return int(core.zone_state(SEED).get("count", 0))

func _checksum(core) -> String:
	return str(core.zone_state(SEED).get("checksum", ""))

func _kind_at(core, cell: Vector2i) -> String:
	var kinds: PackedStringArray = core.zone_kinds_at(SEED, _packed([cell]))
	return str(kinds[0]) if kinds.size() > 0 else ""

func _ready() -> void:
	var core = TownsmithCore.new()
	var brush = ZoneBrushScript.new()
	var i18n = WorldI18n.new("en")

	# A painted base cell makes the undo checksum comparison exact: the store is
	# already open, so "unchanged" means the same checksum, not an absent store.
	core.zone_paint(SEED, _packed([Vector2i(5, 5)]), "commercial")
	var base_count := _count(core)
	var base_checksum := _checksum(core)
	_ok(base_count == 1, "base", str(base_count))

	# 1) A single click is still exactly one cell and one batched call.
	_ok(brush.begin(core, SEED, Vector2i(0, 0), "residential"), "click_begin")
	_ok(brush.is_active(), "click_active")
	_ok(brush.changed_count() == 1, "click_changed", str(brush.changed_count()))
	_ok(brush.paint_calls() == 1, "click_calls", str(brush.paint_calls()))
	_ok(_count(core) == base_count + 1, "click_painted", str(_count(core)))
	_ok(_kind_at(core, Vector2i(0, 0)) == "residential", "click_kind")
	_ok(brush.end_drag() == 1, "click_end")
	_ok(brush.preview_cells().size() == 1, "click_preview")
	_ok(brush.undo() == 1, "click_undo")
	_ok(_count(core) == base_count, "click_undo_count", str(_count(core)))
	_ok(_checksum(core) == base_checksum, "click_undo_checksum")

	# 2) A drag paints every entered cell, including the cells a Bresenham
	# segment adds between pointer samples.
	var calls_before := brush.paint_calls()
	_ok(brush.begin(core, SEED, Vector2i(10, 10), "residential"), "drag_begin")
	_ok(brush.stroke_to(Vector2i(10, 13)) == 3, "drag_first_segment")
	_ok(brush.stroke_to(Vector2i(12, 13)) == 2, "drag_second_segment")
	_ok(brush.changed_count() == 6, "drag_changed", str(brush.changed_count()))
	_ok(brush.preview_cells().size() == 6, "drag_preview", str(brush.preview_cells().size()))
	_ok(brush.end_drag() == 6, "drag_end")
	_ok(brush.paint_calls() - calls_before == 3, "drag_segment_batches", str(brush.paint_calls() - calls_before))
	_ok(_kind_at(core, Vector2i(10, 13)) == "residential", "drag_tail")
	_ok(_kind_at(core, Vector2i(12, 13)) == "residential", "drag_corner")
	_ok(_count(core) == base_count + 6, "drag_count", str(_count(core)))

	# 3) One undo restores every touched cell to its pre-drag kind and checksum.
	_ok(brush.undo() == 6, "undo_all")
	_ok(_count(core) == base_count, "undo_count", str(_count(core)))
	_ok(_checksum(core) == base_checksum, "undo_checksum")
	_ok(_kind_at(core, Vector2i(10, 10)) == "", "undo_prior_empty")

	# 4) A 300-cell stroke flushes in bounded batches of 256: two calls, and
	# nothing larger reaches the bridge.
	_ok(ZoneBrushScript.MAX_BATCH == 256, "batch_constant", str(ZoneBrushScript.MAX_BATCH))
	calls_before = brush.paint_calls()
	_ok(brush.begin(core, SEED, Vector2i(100, 100), "residential"), "batch_begin")
	var calls_after_begin := brush.paint_calls()
	var added: int = brush.stroke_to(Vector2i(100, 399))
	_ok(added == 299, "batch_added", str(added))
	var batch_calls := brush.paint_calls() - calls_after_begin
	_ok(batch_calls == 2, "batch_calls", str(batch_calls))
	_ok(brush.changed_count() == 300, "batch_changed", str(brush.changed_count()))
	_ok(brush.end_drag() == 300, "batch_end")
	_ok(brush.undo() == 300, "batch_undo")
	_ok(_count(core) == base_count, "batch_undo_count", str(_count(core)))
	_ok(_checksum(core) == base_checksum, "batch_undo_checksum")

	# 5) The live status names the kind and the running changed count in EN/DE.
	_ok(brush.begin(core, SEED, Vector2i(200, 200), "park"), "label_begin")
	brush.stroke_to(Vector2i(203, 200))
	_ok(brush.changed_count() == 4, "label_changed", str(brush.changed_count()))
	_ok(brush.status_key() == "base.ui.world.zone_brush_active", "label_key")
	var label_en := str(i18n.t(brush.status_key(), {"kind": "Park", "count": brush.changed_count()}))
	_ok(label_en.contains("4 cells"), "label_en", label_en)
	var de = WorldI18n.new("de")
	var label_de := str(de.t(brush.status_key(), {"kind": "Park", "count": brush.changed_count()}))
	_ok(label_de.contains("4 Zellen"), "label_de", label_de)
	_ok(label_en != label_de, "label_locale_differs")
	# Cancel puts an in-progress stroke back without touching a finished one.
	_ok(brush.cancel() == 4, "cancel_reverts")
	_ok(_count(core) == base_count, "cancel_count", str(_count(core)))
	_ok(_checksum(core) == base_checksum, "cancel_checksum")
	_ok(not brush.has_undo(), "cancel_no_undo")

	# 6) The first out-of-bounds cell stops the stroke: it is never painted and
	# the cells already entered stay until the stroke ends (one undo step).
	var edge := Vector2i(ZoneBrushScript.MAX_CELL_COORD, 5)
	_ok(brush.begin(core, SEED, edge, "industrial"), "invalid_begin")
	_ok(brush.changed_count() == 1, "invalid_start_changed", str(brush.changed_count()))
	brush.stroke_to(Vector2i(ZoneBrushScript.MAX_CELL_COORD + 1, 5))
	_ok(brush.is_invalid(), "invalid_flag")
	_ok(brush.invalid_at == Vector2i(ZoneBrushScript.MAX_CELL_COORD + 1, 5), "invalid_cell")
	_ok(brush.changed_count() == 1, "invalid_stopped", str(brush.changed_count()))
	_ok(brush.preview_cells().size() == 1, "invalid_preview", str(brush.preview_cells().size()))
	_ok(_kind_at(core, Vector2i(ZoneBrushScript.MAX_CELL_COORD + 1, 5)) == "", "invalid_unpainted")
	_ok(brush.end_drag() == 1, "invalid_end")
	_ok(brush.undo() == 1, "invalid_undo")
	_ok(_count(core) == base_count, "invalid_undo_count", str(_count(core)))
	_ok(_checksum(core) == base_checksum, "invalid_undo_checksum")
	# An invalid start never leaves a phantom active stroke.
	_ok(not brush.begin(core, SEED, Vector2i(ZoneBrushScript.MAX_CELL_COORD + 2, 7), "park"), "invalid_start")
	_ok(not brush.is_active(), "invalid_start_inactive")
	_ok(brush.is_invalid(), "invalid_start_flag")
	brush.cancel()

	# 7) The pad-shaped stroke: A begins, each D-pad tap extends one cell, and
	# the next A ends. It is still one stroke and one undo step.
	_ok(brush.begin(core, SEED, Vector2i(300, 300), "residential"), "pad_begin")
	brush.stroke_to(Vector2i(300, 301))
	brush.stroke_to(Vector2i(301, 301))
	brush.stroke_to(Vector2i(301, 302))
	_ok(brush.changed_count() == 4, "pad_changed", str(brush.changed_count()))
	_ok(brush.end_drag() == 4, "pad_end")
	_ok(_kind_at(core, Vector2i(301, 302)) == "residential", "pad_tail")
	_ok(brush.undo() == 4, "pad_undo")
	_ok(_count(core) == base_count, "pad_undo_count", str(_count(core)))
	_ok(_checksum(core) == base_checksum, "pad_undo_checksum")

	# 8) Erase is the same stroke path.
	_ok(brush.begin(core, SEED, Vector2i(5, 5), "erase"), "erase_begin")
	_ok(brush.changed_count() == 1, "erase_changed")
	_ok(_kind_at(core, Vector2i(5, 5)) == "", "erase_applied")
	_ok(brush.end_drag() == 1, "erase_end")
	_ok(brush.undo() == 1, "erase_undo")
	_ok(_kind_at(core, Vector2i(5, 5)) == "commercial", "erase_undo_kind")
	_ok(_checksum(core) == base_checksum, "erase_undo_checksum")

	# 9) The live preview layer carries the path plus a red invalid cell and
	# clears when the stroke ends.
	var overlay = ZoneOverlayScript.new()
	overlay.configure(i18n)
	brush.begin(core, SEED, Vector2i(400, 400), "commercial")
	brush.stroke_to(Vector2i(402, 400))
	var path: Array = brush.preview_cells()
	_ok(overlay.set_preview(core, SEED, path, "commercial", Vector2i(-999999, -999999)) == 3, "preview_path")
	_ok(overlay.preview_count() == 3, "preview_count", str(overlay.preview_count()))
	_ok(overlay.set_preview(core, SEED, path, "commercial", Vector2i(402, 401)) == 4, "preview_invalid")
	_ok(overlay.preview_count() == 4, "preview_invalid_count", str(overlay.preview_count()))
	overlay.clear_preview()
	_ok(overlay.preview_count() == 0, "preview_cleared")
	brush.cancel()
	overlay.free()

	# 10) EN/DE carry every brush key (never a `!key!` fallback) and the tool
	# help names the drag.
	for locale in ["en", "de"]:
		var tr = WorldI18n.new(locale)
		for key in [
			"base.ui.world.zone_brush_active",
			"base.ui.world.zone_brush_done",
			"base.ui.world.zone_brush_empty",
			"base.ui.world.zone_brush_invalid",
			"base.ui.world.zone_brush_undone",
			"base.ui.world.zone_mode_help",
		]:
			var text := str(tr.t(key, {"kind": "Park", "count": 1, "x": 0, "z": 0}))
			_ok(not text.is_empty() and not text.begins_with("!"), "i18n_%s_%s" % [locale, key.get_slice(".", 3)])
	var help_en := str(i18n.t("base.ui.world.zone_mode_help", {"kind": "Park"}))
	var help_de := str(de.t("base.ui.world.zone_mode_help", {"kind": "Park"}))
	_ok(help_en.to_lower().contains("drag"), "help_en", help_en)
	_ok(help_de.to_lower().contains("zieh"), "help_de", help_de)

	# The undo record never leaks between strokes.
	_ok(not brush.has_undo(), "no_stale_undo")

	if failures.is_empty():
		print(
			"ZONE_BRUSH status=ok checks=%d click=1 drag=1 batch=1 undo=1 invalid=1 pad=1"
			% checks
		)
		get_tree().quit(0)
	else:
		print("ZONE_BRUSH status=error checks=%d failed=%s" % [checks, ",".join(failures)])
		get_tree().quit(1)
