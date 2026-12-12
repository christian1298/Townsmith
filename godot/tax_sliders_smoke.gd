extends Node

## Headless contract for the district per-zone tax-rate rows.
##
## The editor scene owns the real form, pending/confirm/cancel state, live
## projection, and accessibility labels; this runner only instantiates it and
## asks for the contract result. It prints exactly one marker:
##
##   TAX_SLIDERS status=ok checks=<n> res=1 com=1 ind=1 clamp=1 cancel=1
##     persist=1 projection=1 pad=1
##
## Run through `scripts/smoke_tax_sliders.sh`, which requires the marker twice
## and compares the whole line for determinism. No display or human input is
## required.

const EDITOR_SCENE := preload("res://policy_editor.tscn")


func _ready() -> void:
	await get_tree().process_frame
	var editor := EDITOR_SCENE.instantiate()
	add_child(editor)
	var result: Dictionary = editor.run_tax_sliders_smoke()
	var flags: Dictionary = result.get("flags", {})
	var ok := str(result.get("status", "")) == "ok"
	print("TAX_SLIDERS status=%s checks=%d res=%d com=%d ind=%d clamp=%d cancel=%d persist=%d projection=%d pad=%d" % [
		"ok" if ok else "failed",
		int(result.get("checks", 0)),
		1 if bool(flags.get("res", false)) else 0,
		1 if bool(flags.get("com", false)) else 0,
		1 if bool(flags.get("ind", false)) else 0,
		1 if bool(flags.get("clamp", false)) else 0,
		1 if bool(flags.get("cancel", false)) else 0,
		1 if bool(flags.get("persist", false)) else 0,
		1 if bool(flags.get("projection", false)) else 0,
		1 if bool(flags.get("pad", false)) else 0,
	])
	get_tree().quit(0 if ok else 1)
