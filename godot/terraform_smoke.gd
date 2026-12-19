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
## The stack suite drives the bounded LIFO history (depth 8): multiple edits
## undo in reverse with exact checksum/treasury/refund, the cap evicts the
## oldest safely, failed/cancelled/no-change confirms push nothing, stale
## terrain refuses without mutation, load/clear/new-city resets empty it, and
## a completed placement added later blocks undo without corruption.
##
## Markers (printed once):
##   TERRAFORM status=ok checks=<n> preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1
##   TERRAFORM_UNDO_STACK status=ok checks=<n> stack=1 undo=1 refund=1 cap=1 reset=1 stale=1 pad=1 i18n=1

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
	"base.ui.terraform.undo_ready",
	"base.ui.terraform.undo_none",
	"base.ui.terraform.undo_stale",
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
	"base.ui.terraform.reason.stale_undo",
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
var stack_checks := 0
var failures: PackedStringArray = []

func _ok(condition: bool, check: String, detail := "") -> void:
	if condition:
		checks += 1
	else:
		failures.append(check if detail.is_empty() else "%s(%s)" % [check, detail])

func _ok_stack(condition: bool, check: String, detail := "") -> void:
	_ok(condition, check, detail)
	if condition:
		stack_checks += 1

func _new_stack_tool() -> Array:
	var world := _new_world()
	var tool = TerraformToolScript.new()
	add_child(tool)
	tool.configure(world, WorldI18n.new("en"), SEED)
	if not tool.arm():
		failures.append("stack_tool_arm")
	tool.set_radius_m(4.0)
	tool.set_mode("flatten")
	return [world, world.core, tool]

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
	var pad_charged := float(pad_result.get("charged", 0.0))
	_ok(bool(pad_result.get("ok", false)) and int(pad_result.get("token", 0)) > 0, "pad_confirm")
	_ok_stack(int(pad_tool.state().get("undo_depth", -1)) == 1, "pad_stack_depth")
	_ok(pad_tool.cancel(), "pad_cancel")
	_ok(not pad_tool.is_armed() and pad_tool.has_undo(), "pad_cancel_keeps_undo")
	_ok_stack(pad_tool.undo(), "pad_undo")
	_ok(str(pad_core.terrain_delta_checksum()) == pad_before, "pad_undo_checksum")
	_ok_stack(is_equal_approx(pad_tool.last_refund(), pad_charged), "pad_undo_refund", "%s/%s" % [pad_tool.last_refund(), pad_charged])
	_ok_stack(absf(float(pad_core.economy_state().get("balance", 0.0)) - STARTING_BALANCE) < 0.01, "pad_undo_balance")
	_ok_stack(int(pad_tool.state().get("undo_depth", -1)) == 0 and not pad_tool.has_undo(), "pad_undo_empty")
	pad_tool.free()

	# --- Multi-step LIFO undo: exact checksums, treasury, and refunds ---
	var multi = _new_stack_tool()
	var multi_core = multi[1]
	var multi_tool = multi[2]
	var multi_ground := roundf(_height(multi_core, CENTER.x, CENTER.y))
	var multi_base_checksum := str(multi_core.terrain_delta_checksum())
	var multi_checksums: Array[String] = [multi_base_checksum]
	var multi_costs: Array[float] = []
	var multi_balances: Array[float] = []
	var multi_targets := [multi_ground + 2.0, multi_ground + 4.0, multi_ground + 1.0]
	var multi_push_ok := true
	for index in range(multi_targets.size()):
		multi_tool.set_target_height_m(float(multi_targets[index]))
		var preview_state: Dictionary = multi_tool.state()
		multi_push_ok = multi_push_ok and bool(preview_state.get("valid", false))
		var multi_result: Dictionary = multi_tool.confirm()
		var multi_charged := float(multi_result.get("charged", 0.0))
		var balance_after := float(multi_result.get("balance_after", 0.0))
		multi_push_ok = multi_push_ok and bool(multi_result.get("ok", false)) \
			and int(multi_result.get("token", 0)) > 0 and multi_charged > 0.0 \
			and int(multi_tool.state().get("undo_depth", -1)) == index + 1 \
			and absf(float(multi_core.economy_state().get("balance", 0.0)) - balance_after) < 0.01
		multi_costs.append(multi_charged)
		multi_balances.append(balance_after)
		multi_checksums.append(str(multi_core.terrain_delta_checksum()))
	_ok_stack(multi_push_ok, "stack_push_three")
	_ok_stack(int(multi_tool.state().get("undo_cap", -1)) == TerraformToolScript.UNDO_CAP, "stack_cap_value")
	var multi_undo_ok := true
	for index in range(multi_targets.size() - 1, -1, -1):
		var refund_ok: bool = multi_tool.undo()
		var expected_balance := STARTING_BALANCE if index == 0 else multi_balances[index - 1]
		multi_undo_ok = multi_undo_ok and refund_ok \
			and str(multi_core.terrain_delta_checksum()) == multi_checksums[index] \
			and bool(multi_tool.state().get("undo_checksum_ok", false)) \
			and is_equal_approx(multi_tool.last_refund(), multi_costs[index]) \
			and int(multi_tool.state().get("undo_depth", -1)) == index \
			and absf(float(multi_core.economy_state().get("balance", 0.0)) - expected_balance) < 0.01
	_ok_stack(multi_undo_ok, "stack_undo_lifo_exact")
	_ok_stack(not multi_tool.has_undo() and not multi_tool.undo(), "stack_empty_after_undo")
	_ok_stack(str(multi_tool.state().get("next_undo_status", "")) == "unavailable", "stack_status_unavailable")
	multi_tool.free()

	# --- Failed, cancelled, and no-change confirms push nothing -------
	var no_push = _new_stack_tool()
	var no_push_core = no_push[1]
	var no_push_tool = no_push[2]
	var no_push_ground := roundf(_height(no_push_core, CENTER.x, CENTER.y))
	no_push_tool.set_target_height_m(no_push_ground + 2.0)
	var no_push_base_checksum := str(no_push_core.terrain_delta_checksum())
	var first_push: Dictionary = no_push_tool.confirm()
	var first_checksum := str(no_push_core.terrain_delta_checksum())
	var first_balance := float(no_push_core.economy_state().get("balance", 0.0))
	_ok_stack(bool(first_push.get("ok", false)) and int(no_push_tool.state().get("undo_depth", -1)) == 1, "no_push_first")
	no_push_tool.set_center(WATER_CENTER.x, WATER_CENTER.y)
	no_push_tool.set_target_height_m(40.0)
	var water_result: Dictionary = no_push_tool.confirm()
	_ok_stack(not bool(water_result.get("ok", true)) \
		and int(no_push_tool.state().get("undo_depth", -1)) == 1 \
		and str(no_push_core.terrain_delta_checksum()) == first_checksum \
		and absf(float(no_push_core.economy_state().get("balance", 0.0)) - first_balance) < 0.01, "no_push_water")
	no_push_tool.set_center(CENTER.x, CENTER.y)
	no_push_tool.cancel()
	_ok_stack(int(no_push_tool.state().get("undo_depth", -1)) == 1, "no_push_cancel")
	_ok_stack(no_push_tool.arm(), "no_push_rearm")
	no_push_tool.set_mode("flatten")
	no_push_tool.set_radius_m(4.0)
	no_push_tool.set_center(CENTER.x, CENTER.y)
	no_push_tool.set_target_height_m(no_push_ground + 2.0)
	var no_change: Dictionary = no_push_tool.confirm()
	_ok_stack(bool(no_change.get("ok", false)) and int(no_change.get("token", -1)) == 0 \
		and int(no_push_tool.state().get("undo_depth", -1)) == 1 \
		and str(no_push_core.terrain_delta_checksum()) == first_checksum \
		and absf(float(no_push_core.economy_state().get("balance", 0.0)) - first_balance) < 0.01, "no_push_no_change")
	_ok_stack(no_push_tool.undo() \
		and str(no_push_core.terrain_delta_checksum()) == no_push_base_checksum \
		and absf(float(no_push_core.economy_state().get("balance", 0.0)) - STARTING_BALANCE) < 0.01 \
		and int(no_push_tool.state().get("undo_depth", -1)) == 0, "no_push_keep_stack")
	no_push_tool.free()

	# --- Bounded cap evicts the oldest entry safely --------------------
	var cap = _new_stack_tool()
	var cap_core = cap[1]
	var cap_tool = cap[2]
	var cap_ground := roundf(_height(cap_core, CENTER.x, CENTER.y))
	var cap_base_checksum := str(cap_core.terrain_delta_checksum())
	var cap_checksums: Array[String] = [cap_base_checksum]
	var cap_costs: Array[float] = []
	var cap_balances: Array[float] = []
	var cap_tokens: Array[int] = []
	var cap_push_ok := true
	for index in range(TerraformToolScript.UNDO_CAP + 1):
		cap_tool.set_target_height_m(cap_ground + (2.0 if index % 2 == 0 else 3.0))
		var plan_state: Dictionary = cap_tool.state()
		cap_push_ok = cap_push_ok and bool(plan_state.get("valid", false))
		var cap_result: Dictionary = cap_tool.confirm()
		var cap_charged := float(cap_result.get("charged", 0.0))
		cap_push_ok = cap_push_ok and bool(cap_result.get("ok", false)) \
			and int(cap_result.get("token", 0)) > 0 and cap_charged > 0.0 \
			and int(cap_tool.state().get("undo_depth", -1)) == mini(index + 1, TerraformToolScript.UNDO_CAP)
		cap_costs.append(cap_charged)
		cap_balances.append(float(cap_result.get("balance_after", 0.0)))
		cap_checksums.append(str(cap_core.terrain_delta_checksum()))
		cap_tokens.append(int(cap_result.get("token", 0)))
	_ok_stack(cap_push_ok, "cap_push_nine")
	_ok_stack(int(cap_tool.state().get("undo_depth", -1)) == TerraformToolScript.UNDO_CAP, "cap_depth_limited")
	var cap_checksum_before_evicted := str(cap_core.terrain_delta_checksum())
	var cap_balance_before_evicted := float(cap_core.economy_state().get("balance", 0.0))
	var evicted: Dictionary = cap_core.terraform_undo(cap_tokens[0])
	_ok_stack(not bool(evicted.get("ok", true)) \
		and str(evicted.get("error_code", "")) == "unknown_token" \
		and int(cap_tool.state().get("undo_depth", -1)) == TerraformToolScript.UNDO_CAP \
		and str(cap_core.terrain_delta_checksum()) == cap_checksum_before_evicted \
		and absf(float(cap_core.economy_state().get("balance", 0.0)) - cap_balance_before_evicted) < 0.01, "cap_evicted_refused")
	var cap_undo_ok := true
	for index in range(TerraformToolScript.UNDO_CAP, 0, -1):
		var cap_undo: bool = cap_tool.undo()
		cap_undo_ok = cap_undo_ok and cap_undo \
			and str(cap_core.terrain_delta_checksum()) == cap_checksums[index] \
			and bool(cap_tool.state().get("undo_checksum_ok", false)) \
			and is_equal_approx(cap_tool.last_refund(), cap_costs[index]) \
			and int(cap_tool.state().get("undo_depth", -1)) == index - 1
	_ok_stack(cap_undo_ok, "cap_undo_remaining_lifo")
	_ok_stack(str(cap_core.terrain_delta_checksum()) == cap_checksums[1] \
		and absf(float(cap_core.economy_state().get("balance", 0.0)) - cap_balances[0]) < 0.01 \
		and not cap_tool.has_undo(), "cap_oldest_retained_state")
	cap_tool.free()

	# --- Stale terrain refuses safely without corruption ---------------
	var stale = _new_stack_tool()
	var stale_core = stale[1]
	var stale_tool = stale[2]
	var stale_ground := roundf(_height(stale_core, CENTER.x, CENTER.y))
	stale_tool.set_target_height_m(stale_ground + 2.0)
	var stale_applied: Dictionary = stale_tool.confirm()
	var stale_after_edit := str(stale_core.terrain_delta_checksum())
	var stale_balance := float(stale_core.economy_state().get("balance", 0.0))
	var stale_token := int(stale_applied.get("token", 0))
	_ok_stack(bool(stale_applied.get("ok", false)) and stale_token > 0, "stale_apply")
	stale_core.terrain_edit_height(SEED, int(CENTER.x) + 20, int(CENTER.y) + 20, 45)
	var stale_checksum := str(stale_core.terrain_delta_checksum())
	_ok_stack(stale_checksum != stale_after_edit, "stale_changed")
	_ok_stack(str(stale_tool.state().get("next_undo_status", "")) == "stale", "stale_status")
	var stale_undo: bool = stale_tool.undo()
	_ok_stack(not stale_undo and str(stale_tool.last_error()) == "stale_undo", "stale_refused", str(stale_tool.last_error()))
	_ok_stack(str(stale_core.terrain_delta_checksum()) == stale_checksum \
		and absf(float(stale_core.economy_state().get("balance", 0.0)) - stale_balance) < 0.01 \
		and int(stale_tool.state().get("undo_depth", -1)) == 1 \
		and stale_tool.has_undo(), "stale_unchanged")
	var stale_direct: Dictionary = stale_core.terraform_undo(stale_token)
	_ok_stack(not bool(stale_direct.get("ok", true)) \
		and str(stale_direct.get("error_code", "")) == "stale_undo", "stale_bridge_refused")
	stale_core.terrain_clear_deltas()
	_ok_stack(int(stale_tool.state().get("undo_depth", -1)) == 0 \
		and not stale_tool.has_undo() \
		and str(stale_tool.state().get("next_undo_status", "")) == "unavailable", "stale_cleared")
	stale_tool.free()

	# --- Load, clear, new-city, and placement-clear reset the stack ----
	var reset = _new_stack_tool()
	var reset_core = reset[1]
	var reset_tool = reset[2]
	var reset_ground := roundf(_height(reset_core, CENTER.x, CENTER.y))
	# Open a placement store (world_save requires one) with a far edit that the
	# brush never touches.
	reset_core.terrain_edit_height(SEED, 900, 900, 77)
	reset_tool.set_target_height_m(reset_ground + 2.0)
	reset_tool.confirm()
	reset_tool.set_target_height_m(reset_ground + 4.0)
	var reset_saved_result: Dictionary = reset_tool.confirm()
	var reset_saved_checksum := str(reset_core.terrain_delta_checksum())
	_ok_stack(int(reset_tool.state().get("undo_depth", -1)) == 2 and bool(reset_saved_result.get("ok", false)), "reset_seeded")
	var root := OS.get_user_data_dir().path_join("terraform_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	var save_path := root.path_join("terraform_undo_stack_save.json")
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)
	var saved: Dictionary = reset_core.world_save(save_path)
	_ok_stack(bool(saved.get("ok", false)), "reset_save_ok", str(saved.get("error_code", "")))
	reset_tool.set_target_height_m(reset_ground + 1.0)
	reset_tool.confirm()
	_ok_stack(int(reset_tool.state().get("undo_depth", -1)) == 3, "reset_three")
	var loaded: Dictionary = reset_core.world_load(save_path, SEED)
	_ok_stack(bool(loaded.get("ok", false)), "reset_load_ok", str(loaded.get("error_code", "")))
	_ok_stack(int(reset_tool.state().get("undo_depth", -1)) == 0 \
		and not reset_tool.has_undo() \
		and str(reset_tool.state().get("next_undo_status", "")) == "unavailable" \
		and str(reset_core.terrain_delta_checksum()) == reset_saved_checksum, "reset_load_clears", "%s/%s" % [str(reset_core.terrain_delta_checksum()), reset_saved_checksum])
	reset_tool.set_target_height_m(reset_ground + 2.0)
	reset_tool.confirm()
	var clear_checksum := str(reset_core.terrain_delta_checksum())
	_ok_stack(reset_core.world_clear_placements() \
		and int(reset_tool.state().get("undo_depth", -1)) == 0 \
		and str(reset_core.terrain_delta_checksum()) == clear_checksum, "reset_placement_clear")
	reset_tool.set_target_height_m(reset_ground + 1.0)
	reset_tool.confirm()
	_ok_stack(int(reset_tool.state().get("undo_depth", -1)) == 1, "reset_econ_seeded")
	_ok_stack(reset_core.economy_clear() \
		and int(reset_tool.state().get("undo_depth", -1)) == 0 \
		and not reset_tool.has_undo(), "reset_economy_clear")
	reset_tool.set_target_height_m(reset_ground + 2.0)
	reset_tool.confirm()
	_ok_stack(int(reset_tool.state().get("undo_depth", -1)) == 1, "reset_delta_seeded")
	_ok_stack(reset_core.terrain_clear_deltas() \
		and int(reset_tool.state().get("undo_depth", -1)) == 0 \
		and not reset_tool.has_undo(), "reset_delta_clear")
	reset_tool.free()
	var fresh = _new_stack_tool()
	var fresh_tool = fresh[2]
	_ok_stack(int(fresh_tool.state().get("undo_depth", -1)) == 0 \
		and not fresh_tool.has_undo() \
		and fresh_tool.last_token() == 0, "reset_new_city")
	fresh_tool.free()

	# --- Placement added after apply blocks undo without mutation ------
	var guard = _new_stack_tool()
	var guard_core = guard[1]
	var guard_tool = guard[2]
	var guard_ground := roundf(_height(guard_core, CENTER.x, CENTER.y))
	var guard_base_checksum := str(guard_core.terrain_delta_checksum())
	guard_tool.set_radius_m(12.0)
	guard_tool.set_target_height_m(guard_ground + 2.0)
	var guard_applied: Dictionary = guard_tool.confirm()
	var guard_charged := float(guard_applied.get("charged", 0.0))
	_ok_stack(bool(guard_applied.get("ok", false)) and int(guard_tool.state().get("undo_depth", -1)) == 1, "guard_apply")
	var guard_blueprint := _blueprint(guard_core)
	var guard_placed: Dictionary = guard_core.world_place_blueprint(SEED, guard_blueprint, CENTER.x, CENTER.y, 0.0)
	var guard_placement = guard_placed.get("placement", {})
	var guard_id := int(guard_placement.get("id", -1)) if guard_placement is Dictionary else -1
	guard_core.construction_clear()
	_ok_stack(bool(guard_placed.get("ok", false)) and guard_id >= 0, "guard_place", str(guard_placed.get("error_code", "")))
	var guard_checksum := str(guard_core.terrain_delta_checksum())
	var guard_balance := float(guard_core.economy_state().get("balance", 0.0))
	var guard_undo: bool = guard_tool.undo()
	_ok_stack(not guard_undo and str(guard_tool.last_error()) == "placement_blocked", "guard_blocked", str(guard_tool.last_error()))
	_ok_stack(str(guard_core.terrain_delta_checksum()) == guard_checksum \
		and absf(float(guard_core.economy_state().get("balance", 0.0)) - guard_balance) < 0.01 \
		and int(guard_tool.state().get("undo_depth", -1)) == 1, "guard_unchanged")
	_ok_stack(guard_core.world_remove_placement(guard_id), "guard_remove")
	var guard_balance_before := float(guard_core.economy_state().get("balance", 0.0))
	_ok_stack(guard_tool.undo() \
		and str(guard_core.terrain_delta_checksum()) == guard_base_checksum \
		and is_equal_approx(guard_tool.last_refund(), guard_charged) \
		and absf(float(guard_core.economy_state().get("balance", 0.0)) - (guard_balance_before + guard_charged)) < 0.01, "guard_undo_after_remove")
	guard_tool.free()

	# --- EN/DE strings and pseudo bound ---------------------------------
	var i18n_ok := true
	var params_en := {"mode": "Flatten", "radius": "8", "target": "42", "cost": "10", "cut": "1", "fill": "2", "reason": "water", "error": "x", "hint": "hint", "undo": "undo 1/8", "refund": "16", "depth": "1", "cap": "8"}
	var params_de := {"mode": "Einebnen", "radius": "8", "target": "42", "cost": "10", "cut": "1", "fill": "2", "reason": "Wasser", "error": "x", "hint": "hint", "undo": "Rückgängig 1/8", "refund": "16", "depth": "1", "cap": "8"}
	for key in I18N_KEYS:
		var en_text := str(i18n.t(key, params_en))
		var de_text := str(de.t(key, params_de))
		i18n_ok = i18n_ok and en_text != "" and not en_text.begins_with("!")
		i18n_ok = i18n_ok and de_text != "" and not de_text.begins_with("!")
		i18n_ok = i18n_ok and en_text != de_text
		var template_en := str(i18n.raw(key, "en"))
		var pseudo_len := maxi(template_en.length() + 2, ceili(float(template_en.length()) * 1.3))
		i18n_ok = i18n_ok and pseudo_len <= 120
	_ok(i18n_ok, "i18n_keys_and_pseudo_bound")
	_ok_stack(str(i18n.t("base.ui.terraform.chip_ready", params_en)).contains("undo 1/8") \
		and str(de.t("base.ui.terraform.chip_ready", params_de)).contains("Rückgängig 1/8") \
		and str(i18n.t("base.ui.terraform.undo_none")) != str(de.t("base.ui.terraform.undo_none")) \
		and str(i18n.t("base.ui.terraform.undo_stale", {"depth": "1", "cap": "8"})) != str(de.t("base.ui.terraform.undo_stale", {"depth": "1", "cap": "8"})), "i18n_undo_hint")
	var help_en := str(i18n.t("base.ui.terraform.enter"))
	var help_de := str(de.t("base.ui.terraform.enter"))
	_ok(help_en.to_lower().contains("radius") and help_de.to_lower().contains("radius"), "help_text")
	_ok_stack(help_en.to_lower().contains("ctrl+z") and help_de.to_lower().contains("ctrl+z"), "help_undo_hint")

	if failures.is_empty():
		print("TERRAFORM status=ok checks=%d preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1" % checks)
		print("TERRAFORM_UNDO_STACK status=ok checks=%d stack=1 undo=1 refund=1 cap=1 reset=1 stale=1 pad=1 i18n=1" % stack_checks)
		print("TERRAFORM_UNDO_STACK_SMOKE status=ok")
		get_tree().quit(0)
	else:
		print("TERRAFORM status=error checks=%d failed=%s" % [checks, ",".join(failures)])
		print("TERRAFORM_UNDO_STACK status=error checks=%d failed=%s" % [stack_checks, ",".join(failures)])
		get_tree().quit(1)
