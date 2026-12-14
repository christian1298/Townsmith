extends Node

## Headless contract for the costed terrain brush HUD tool (docs/101).
##
## Drives the real `TerraformTool` against the real bridge: preview cost grows
## monotonically with radius, Flatten writes the exact target height and
## charges the treasury, Level smooths while preserving the height sum, water
## is refused with the stable reason and an invalid overlay, completed
## placements block the brush, the returned token restores the exact delta
## checksum, the pad-facing helpers step radius/target/mode, and EN/DE carry
## every new string within the pseudo-locale bound.
##
## Marker (printed once):
##   TERRAFORM status=ok checks=<n> preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1

const TerraformToolScript = preload("res://terraform_tool.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const CENTER := Vector2(169.0, 125.0)
const WATER_CENTER := Vector2(128.0, 128.0)
const STARTING_BALANCE := 100000.0
const I18N_KEYS := [
	"base.ui.terraform.enter",
	"base.ui.terraform.unavailable",
	"base.ui.terraform.cancelled",
	"base.ui.terraform.done",
	"base.ui.terraform.failed",
	"base.ui.terraform.undone",
	"base.ui.terraform.undo_failed",
	"base.ui.terraform.flatten",
	"base.ui.terraform.level",
	"base.ui.terraform.chip_ready",
	"base.ui.terraform.chip_blocked",
	"base.ui.terraform.a11y",
	"base.ui.terraform.reason.water",
	"base.ui.terraform.reason.placement_blocked",
	"base.ui.terraform.reason.slope_budget",
	"base.ui.terraform.reason.height_limit",
	"base.ui.terraform.reason.invalid_radius",
	"base.ui.terraform.reason.invalid_center",
	"base.ui.terraform.reason.invalid_target_height",
	"base.ui.terraform.reason.no_cells",
	"base.ui.terraform.reason.insufficient_funds",
	"base.ui.terraform.reason.unknown",
]

class FakeWorld:
	var core = null
	var mode := "mayor"
	var target_x := 0.0
	var target_z := 0.0
	var blocked := false

	func _editing_blocked() -> bool:
		return blocked

var checks := 0
var failures: PackedStringArray = []

func _ok(condition: bool, check: String, detail := "") -> void:
	if condition:
		checks += 1
	else:
		failures.append(check if detail.is_empty() else "%s(%s)" % [check, detail])

func _height(core, x: float, z: float) -> float:
	return float(core.world_height_at(SEED, x, z))

func _sum_heights(core, cells: PackedInt64Array) -> int:
	var total := 0
	for index in range(0, cells.size(), 2):
		total += roundi(_height(core, float(cells[index]), float(cells[index + 1])))
	return total

func _variance(core, cells: PackedInt64Array) -> float:
	var count := cells.size() / 2
	if count <= 0:
		return 0.0
	var values: Array[float] = []
	var total := 0.0
	for index in range(0, cells.size(), 2):
		var value := _height(core, float(cells[index]), float(cells[index + 1]))
		values.append(value)
		total += value
	var mean := total / float(count)
	var variance := 0.0
	for value in values:
		var delta := value - mean
		variance += delta * delta
	return variance

func _new_world() -> FakeWorld:
	var world := FakeWorld.new()
	world.core = TownsmithCore.new()
	world.mode = "mayor"
	world.target_x = CENTER.x
	world.target_z = CENTER.y
	return world

func _blueprint(core) -> String:
	var root := OS.get_user_data_dir().path_join("terraform_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	var path := root.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not core.create_editor_volume(0, 0, 0):
		return ""
	if not core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = core.editor_save_blueprint(
		path, "local:acceptance_house", "Acceptance House"
	)
	return path if bool(saved.get("ok", false)) else ""

func _site_complete(core, id: int) -> bool:
	var state: Dictionary = core.construction_sites()
	for site in state.get("sites", []):
		if site is Dictionary and int(site.get("placement_id", -1)) == id:
			return bool(site.get("complete", false))
	return false

func _ready() -> void:
	var i18n = WorldI18n.new("en")
	var de = WorldI18n.new("de")

	# --- Preview monotonic with radius + overlay -------------------------
	var world := _new_world()
	var core = world.core
	var tool = TerraformToolScript.new()
	add_child(tool)
	tool.configure(world, i18n, SEED)
	var ground := roundf(_height(core, CENTER.x, CENTER.y))
	_ok(tool.arm(), "arm")
	_ok(tool.is_armed(), "armed")
	_ok(tool.overlay_visible(), "overlay_visible")
	_ok(absf(tool.center().x - CENTER.x) < 0.001 and absf(tool.center().y - CENTER.y) < 0.001, "center")
	tool.set_target_height_m(ground + 2.0)
	var costs: Array[float] = []
	var preview_ok := true
	for radius in [4.0, 6.0, 8.0]:
		tool.set_radius_m(radius)
		var state: Dictionary = tool.state()
		preview_ok = preview_ok and bool(state.get("valid", false))
		preview_ok = preview_ok and tool.overlay_visible()
		preview_ok = preview_ok and absf(tool.overlay_radius_m() - radius) < 0.001
		preview_ok = preview_ok and int(state.get("cell_count", 0)) > 0
		var plan: Dictionary = state.get("plan", {})
		preview_ok = preview_ok and plan.has("cut_m3") and plan.has("fill_m3") and plan.has("cost")
		preview_ok = preview_ok and plan.has("reason") and str(plan.get("reason", "x")) == ""
		var cost := float(state.get("cost", 0.0))
		preview_ok = preview_ok and cost > 0.0
		costs.append(cost)
	_ok(preview_ok, "preview_fields")
	_ok(costs.size() == 3 and costs[1] > costs[0] and costs[2] > costs[1], "preview_monotonic", str(costs))
	_ok(tool.overlay_color().g > tool.overlay_color().r, "overlay_valid_color")

	# --- Flatten exact heights, charge, token undo ----------------------
	tool.set_radius_m(4.0)
	var flatten_state: Dictionary = tool.state()
	var flatten_plan: Dictionary = flatten_state.get("plan", {})
	var flatten_cells: PackedInt64Array = flatten_plan.get("cells", PackedInt64Array())
	var flatten_cost := float(flatten_state.get("cost", 0.0))
	var checksum_before := str(core.terrain_delta_checksum())
	_ok(flatten_cells.size() > 0 and flatten_cost > 0.0, "flatten_preview")
	var applied: Dictionary = tool.confirm()
	var charged := float(applied.get("charged", 0.0))
	var token := int(applied.get("token", 0))
	var economy: Dictionary = core.economy_state()
	_ok(bool(applied.get("ok", false)) and token > 0, "flatten_applied", str(applied.get("reason", "")))
	_ok(is_equal_approx(charged, flatten_cost), "charge_matches_cost", "%s/%s" % [charged, flatten_cost])
	_ok(bool(economy.get("open", false)), "treasury_open")
	_ok(absf(float(economy.get("balance", 0.0)) - (STARTING_BALANCE - charged)) < 0.01, "charge_balance", str(economy.get("balance", "")))
	var exact_ok := true
	for index in range(0, flatten_cells.size(), 2):
		var height := _height(core, float(flatten_cells[index]), float(flatten_cells[index + 1]))
		exact_ok = exact_ok and absf(height - (ground + 2.0)) < 0.001
	_ok(exact_ok, "flatten_heights")
	_ok(str(core.terrain_delta_checksum()) != checksum_before, "flatten_changed_checksum")
	var undo_ok := tool.undo()
	_ok(undo_ok, "undo_ok")
	_ok(str(core.terrain_delta_checksum()) == checksum_before, "undo_checksum")
	_ok(bool(tool.state().get("undo_checksum_ok", false)), "undo_checksum_ok")
	_ok(not tool.has_undo(), "undo_token_consumed")
	_ok(not tool.undo(), "undo_single_use")

	# --- Level smoothing, sum preserved --------------------------------
	core.terrain_edit_height(SEED, int(CENTER.x), int(CENTER.y), int(ground) - 2)
	core.terrain_edit_height(SEED, int(CENTER.x) + 1, int(CENTER.y), int(ground) + 2)
	core.terrain_edit_height(SEED, int(CENTER.x), int(CENTER.y) + 1, int(ground) + 3)
	core.terrain_edit_height(SEED, int(CENTER.x) - 1, int(CENTER.y), int(ground) - 1)
	tool.set_center(CENTER.x, CENTER.y)
	tool.set_mode("level")
	tool.set_radius_m(4.0)
	var level_base_checksum := str(core.terrain_delta_checksum())
	var level_state: Dictionary = tool.state()
	var level_plan: Dictionary = level_state.get("plan", {})
	var level_cells: PackedInt64Array = level_plan.get("cells", PackedInt64Array())
	var before_sum := _sum_heights(core, level_cells)
	var before_variance := _variance(core, level_cells)
	var before_view: Array[float] = []
	for index in range(0, level_cells.size(), 2):
		before_view.append(_height(core, float(level_cells[index]), float(level_cells[index + 1])))
	_ok(tool.mode() == "level" and bool(level_state.get("valid", false)), "level_preview")
	var level_result: Dictionary = tool.confirm()
	_ok(bool(level_result.get("ok", false)), "level_applied", str(level_result.get("reason", "")))
	var after_sum := _sum_heights(core, level_cells)
	var after_variance := _variance(core, level_cells)
	var changed := 0
	for index in range(0, level_cells.size(), 2):
		var value := _height(core, float(level_cells[index]), float(level_cells[index + 1]))
		if absf(value - before_view[index / 2]) > 0.001:
			changed += 1
	_ok(after_sum == before_sum, "level_sum", "%d/%d" % [after_sum, before_sum])
	_ok(after_variance <= before_variance + 0.001, "level_variance", "%s/%s" % [after_variance, before_variance])
	_ok(changed > 0, "level_changed")
	_ok(tool.undo(), "level_undo")
	_ok(str(core.terrain_delta_checksum()) == level_base_checksum, "level_undo_checksum")
	core.terrain_clear_deltas()

	# --- Water refused --------------------------------------------------
	tool.set_mode("flatten")
	tool.set_center(WATER_CENTER.x, WATER_CENTER.y)
	tool.set_radius_m(4.0)
	tool.set_target_height_m(40.0)
	var water_state: Dictionary = tool.state()
	_ok(not bool(water_state.get("valid", true)), "water_blocked")
	_ok(str(water_state.get("reason", "")) == "water", "water_reason", str(water_state.get("reason", "")))
	_ok(tool.overlay_color().r > tool.overlay_color().g, "water_invalid_color")
	var water_checksum := str(core.terrain_delta_checksum())
	var water_apply: Dictionary = tool.confirm()
	_ok(not bool(water_apply.get("ok", true)), "water_apply_refused")
	_ok(str(core.terrain_delta_checksum()) == water_checksum, "water_unchanged")

	# --- Placements block the brush ------------------------------------
	var blueprint := _blueprint(core)
	_ok(blueprint != "", "blueprint")
	var placed: Dictionary = core.world_place_blueprint(SEED, blueprint, CENTER.x, CENTER.y, 0.0)
	_ok(bool(placed.get("ok", false)), "place", str(placed.get("error_code", "")))
	var placement = placed.get("placement", {})
	var id := int(placement.get("id", -1)) if placement is Dictionary else -1
	_ok(id >= 0, "placement_id")
	# The bridge treats a placement with no construction site as completed;
	# clearing sites keeps this fixture instant and deterministic.
	core.construction_clear()
	_ok(int(core.construction_sites().get("count", -1)) == 0, "placement_complete")
	tool.set_center(CENTER.x, CENTER.y)
	tool.set_radius_m(4.0)
	tool.set_target_height_m(ground + 2.0)
	var blocked_state: Dictionary = tool.state()
	_ok(not bool(blocked_state.get("valid", true)), "placement_blocked")
	_ok(str(blocked_state.get("reason", "")) == "placement_blocked", "placement_reason", str(blocked_state.get("reason", "")))
	var blocked_checksum := str(core.terrain_delta_checksum())
	var blocked_apply: Dictionary = tool.confirm()
	_ok(not bool(blocked_apply.get("ok", true)), "placement_apply_refused")
	_ok(str(core.terrain_delta_checksum()) == blocked_checksum, "placement_unchanged")
	tool.cancel()
	_ok(not tool.is_armed(), "cancel")
	_ok(not tool.overlay_visible(), "cancel_hides_overlay")
	tool.free()

	# --- Pad-facing controls -------------------------------------------
	var pad_world := _new_world()
	var pad_core = pad_world.core
	var pad_tool = TerraformToolScript.new()
	add_child(pad_tool)
	pad_tool.configure(pad_world, i18n, SEED)
	var pad_ground := roundf(_height(pad_core, CENTER.x, CENTER.y))
	_ok(pad_tool.arm(), "pad_arm")
	pad_tool.adjust_radius(-10.0)
	_ok(is_equal_approx(pad_tool.radius_m(), TerraformToolScript.MIN_RADIUS_M), "pad_radius_min")
	pad_tool.adjust_radius(100.0)
	_ok(is_equal_approx(pad_tool.radius_m(), TerraformToolScript.MAX_RADIUS_M), "pad_radius_max")
	pad_tool.cycle_radius()
	_ok(is_equal_approx(pad_tool.radius_m(), TerraformToolScript.MIN_RADIUS_M), "pad_radius_wrap")
	pad_tool.adjust_target(-1000.0)
	_ok(is_equal_approx(pad_tool.target_height_m(), TerraformToolScript.MIN_TARGET_M), "pad_target_min")
	pad_tool.adjust_target(1000.0)
	_ok(is_equal_approx(pad_tool.target_height_m(), TerraformToolScript.MAX_TARGET_M), "pad_target_max")
	pad_tool.set_target_height_m(pad_ground)
	pad_tool.adjust_target(2.0)
	_ok(is_equal_approx(pad_tool.target_height_m(), pad_ground + 2.0), "pad_target_step")
	pad_tool.toggle_mode()
	_ok(pad_tool.mode() == "level", "pad_mode_level")
	pad_tool.toggle_mode()
	_ok(pad_tool.mode() == "flatten", "pad_mode_flatten")
	pad_tool.set_radius_m(4.0)
	var pad_before := str(pad_core.terrain_delta_checksum())
	var pad_result: Dictionary = pad_tool.confirm()
	_ok(bool(pad_result.get("ok", false)) and int(pad_result.get("token", 0)) > 0, "pad_confirm")
	_ok(pad_tool.cancel(), "pad_cancel")
	_ok(not pad_tool.is_armed() and pad_tool.has_undo(), "pad_cancel_keeps_undo")
	_ok(pad_tool.undo(), "pad_undo")
	_ok(str(pad_core.terrain_delta_checksum()) == pad_before, "pad_undo_checksum")
	pad_tool.free()

	# --- EN/DE strings and pseudo bound ---------------------------------
	var i18n_ok := true
	for key in I18N_KEYS:
		var en_text := str(i18n.t(key, {"mode": "Flatten", "radius": "8", "target": "42", "cost": "10", "cut": "1", "fill": "2", "reason": "water", "error": "x", "hint": "hint"}))
		var de_text := str(de.t(key, {"mode": "Einebnen", "radius": "8", "target": "42", "cost": "10", "cut": "1", "fill": "2", "reason": "Wasser", "error": "x", "hint": "hint"}))
		i18n_ok = i18n_ok and en_text != "" and not en_text.begins_with("!")
		i18n_ok = i18n_ok and de_text != "" and not de_text.begins_with("!")
		i18n_ok = i18n_ok and en_text != de_text
		var template_en := str(i18n.raw(key, "en"))
		var pseudo_len := maxi(template_en.length() + 2, ceili(float(template_en.length()) * 1.3))
		i18n_ok = i18n_ok and pseudo_len <= 120
	_ok(i18n_ok, "i18n_keys_and_pseudo_bound")
	var help_en := str(i18n.t("base.ui.terraform.enter"))
	var help_de := str(de.t("base.ui.terraform.enter"))
	_ok(help_en.to_lower().contains("radius") and help_de.to_lower().contains("radius"), "help_text")

	if failures.is_empty():
		print("TERRAFORM status=ok checks=%d preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1" % checks)
		get_tree().quit(0)
	else:
		print("TERRAFORM status=error checks=%d failed=%s" % [checks, ",".join(failures)])
		get_tree().quit(1)
