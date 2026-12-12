extends "res://world_placement.gd"

## Headless contract for applying an autosave cadence change to a running
## world without a reload (docs/101, docs/102).
##
## The script extends the real world scene so it exercises the same `_ready`
## setup, signal connection, and `_process` accumulator a player session uses.
## It prints exactly
## `AUTOSAVE_HOTSWAP status=ok checks=N apply=1 off=1 reset=1 nosave=1 persist=1`.
##
## Run it with:
##   godot --headless --path godot res://autosave_hotswap_smoke.tscn

const HOT_SMOKE_SETTINGS := "user://autosave_hotswap_smoke.cfg"
const HOT_SMOKE_SAVE := "user://autosave_hotswap_smoke_world.json"


func _ready() -> void:
	super._ready()
	_run_autosave_hotswap_contract()


func _run_autosave_hotswap_contract() -> void:
	var checks := 0
	var failure := ""
	var apply_ok := false
	var off_ok := false
	var reset_ok := false
	var nosave_ok := false
	var persist_ok := false
	_remove(HOT_SMOKE_SETTINGS)
	_remove(HOT_SMOKE_SAVE)
	# Headless runs disable the periodic write by design. The contract forces
	# the session gate on so it can prove the cadence transition and the
	# "no immediate save" rule exactly as an interactive session would.
	_autosave_allowed = true
	save_path = HOT_SMOKE_SAVE
	_autosave_accum = 0.0

	# 1. Apply while enabled: 30 s -> 5 min updates the interval, enables the
	# timer, and resets an accumulator that was almost due.
	_autosave_accum = MenuSettings.DEFAULT_AUTOSAVE_SECONDS - 0.5
	MenuSettings.apply_autosave(300)
	checks += 1
	if is_equal_approx(_autosave_interval, 300.0) and _autosave_enabled:
		apply_ok = true
		reset_ok = _autosave_accum == 0.0
	else:
		failure = "apply"
	if not reset_ok and failure == "":
		failure = "reset"

	# 2. Off disables the timer without touching an in-flight write and a long
	# frame while Off never writes.
	var token_before := _async_save_token
	var in_flight_before := _save_in_flight
	MenuSettings.apply_autosave(0)
	checks += 1
	if _autosave_interval == 0.0 and not _autosave_enabled \
			and _autosave_accum == 0.0 \
			and _async_save_token == token_before \
			and _save_in_flight == in_flight_before:
		off_ok = true
	else:
		failure = "off"
	if failure == "":
		_process(5.0)
		checks += 1
		if _async_save_token != token_before or _save_in_flight != in_flight_before \
				or FileAccess.file_exists(HOT_SMOKE_SAVE):
			failure = "off_wrote"

	# 3. Re-enabling a disabled timer starts a fresh window and does not save
	# immediately; one second of processing leaves the accumulator well short
	# of the 30 s cadence.
	if failure == "":
		MenuSettings.apply_autosave(MenuSettings.DEFAULT_AUTOSAVE_SECONDS)
		checks += 1
		if _autosave_enabled \
				and is_equal_approx(_autosave_interval, float(MenuSettings.DEFAULT_AUTOSAVE_SECONDS)) \
				and _autosave_accum == 0.0:
			_process(1.0)
			checks += 1
			if _autosave_accum > 0.0 and _autosave_accum < 2.0 \
					and not FileAccess.file_exists(HOT_SMOKE_SAVE) \
					and _async_save_token == token_before \
					and not _save_in_flight:
				nosave_ok = true
			else:
				failure = "immediate_save"
		else:
			failure = "enable"

	# 4. Applying is a preview; only the Settings Save path writes the file,
	# and the persisted value is what a reload picks up.
	if failure == "":
		var first := MenuSettings.save_to(
			HOT_SMOKE_SETTINGS, 50, false, null, null, null, null, null, null,
			null, MenuSettings.DEFAULT_AUTOSAVE_SECONDS
		)
		checks += 1
		if first != OK or int(MenuSettings.load_from(HOT_SMOKE_SETTINGS).get(
				"autosave_seconds", -1)) != MenuSettings.DEFAULT_AUTOSAVE_SECONDS:
			failure = "save_default"
	if failure == "":
		MenuSettings.apply_autosave(300)
		checks += 1
		if int(MenuSettings.load_from(HOT_SMOKE_SETTINGS).get(
				"autosave_seconds", -1)) != MenuSettings.DEFAULT_AUTOSAVE_SECONDS:
			failure = "preview_persisted"
	if failure == "":
		var second := MenuSettings.save_to(
			HOT_SMOKE_SETTINGS, 50, false, null, null, null, null, null, null,
			null, 300
		)
		checks += 1
		if second != OK or int(MenuSettings.load_from(HOT_SMOKE_SETTINGS).get(
				"autosave_seconds", -1)) != 300:
			failure = "save_300"
	if failure == "":
		MenuSettings.apply_autosave(MenuSettings.DEFAULT_AUTOSAVE_SECONDS)
		checks += 1
		if MenuSettings.load_autosave(HOT_SMOKE_SETTINGS) != 300:
			failure = "reload_value"
		else:
			checks += 1
			if is_equal_approx(_autosave_interval, 300.0) and _autosave_enabled:
				persist_ok = true
			else:
				failure = "reload_world"

	_remove(HOT_SMOKE_SETTINGS)
	_remove(HOT_SMOKE_SAVE)
	MenuSettings.apply_autosave(MenuSettings.DEFAULT_AUTOSAVE_SECONDS)
	var fields := "apply=%d off=%d reset=%d nosave=%d persist=%d" % [
		int(apply_ok), int(off_ok), int(reset_ok), int(nosave_ok), int(persist_ok)
	]
	if failure == "" and apply_ok and off_ok and reset_ok and nosave_ok and persist_ok:
		print("AUTOSAVE_HOTSWAP status=ok checks=%d %s" % [checks, fields])
		get_tree().quit(0)
	else:
		printerr("AUTOSAVE_HOTSWAP_FAIL %s" % failure)
		print("AUTOSAVE_HOTSWAP status=error checks=%d %s" % [checks, fields])
		get_tree().quit(1)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
