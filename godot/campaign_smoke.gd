extends Node

## Headless contract for `godot/campaign.gd` (M0 objective state machine).
##
## Run:
##   godot --headless --path godot res://campaign_smoke.tscn
##
## Pure logic: no bridge, no scene dependencies beyond this Node, no wall
## clock, no RNG, no file writes. Prints exactly one marker line and quits:
##   CAMPAIGN status=ok checks=8 completed=5 done=true
##
## Check list (the marker's `checks` value is this list's length):
##   1 initial state, current objective, and empty evaluate
##   2 out-of-order completion (farm before lumber camp)
##   3 population just below the move-in threshold
##   4 population at the move-in threshold completes the campaign
##   5 duplicate evaluate is idempotent
##   6 `current` advances in fixed order despite an early later objective
##   7 serialize -> restore roundtrip
##   8 malformed restores are rejected and leave state unchanged

const EXPECTED_CHECKS := 8

var _checks := 0
var _failures := 0


func _ready() -> void:
	_check_initial()
	_check_out_of_order()
	var near := _check_population_below()
	_check_population_at(near)
	_check_idempotent(near)
	var ordered := _check_fixed_order()
	_check_roundtrip(ordered)
	_check_bad_restore(ordered)

	var status := "ok" if _failures == 0 else "failed"
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		status = "failed"
		printerr("CAMPAIGN_FAIL check=expected_checks got=%d want=%d" % [_checks, EXPECTED_CHECKS])
	print("CAMPAIGN status=%s checks=%d completed=%d done=%s" % [
		status,
		_checks,
		ordered.completed_ids().size(),
		"true" if ordered.is_done() else "false",
	])
	get_tree().quit(0 if _failures == 0 else 1)


func _check_initial() -> void:
	var campaign := Campaign.new()
	var result := campaign.evaluate(_state(0, [], false))
	_check("initial",
		campaign.current_id() == Campaign.ID_LUMBER_CAMP
		and campaign.completed_ids().is_empty()
		and not campaign.is_done()
		and not campaign.is_complete(Campaign.ID_LUMBER_CAMP)
		and not campaign.is_complete(Campaign.ID_MOVE_IN)
		and Array(result[Campaign.KEY_NEWLY_COMPLETED]).is_empty()
		and result[Campaign.KEY_CURRENT] == Campaign.ID_LUMBER_CAMP
		and result[Campaign.KEY_DONE] == false)


func _check_out_of_order() -> void:
	var campaign := Campaign.new()
	var result := campaign.evaluate(_state(0, [Campaign.ID_FARM], false))
	_check("out_of_order_farm",
		Array(result[Campaign.KEY_NEWLY_COMPLETED]) == [Campaign.ID_FARM]
		and campaign.is_complete(Campaign.ID_FARM)
		and not campaign.is_complete(Campaign.ID_LUMBER_CAMP)
		and campaign.current_id() == Campaign.ID_LUMBER_CAMP
		and result[Campaign.KEY_CURRENT] == Campaign.ID_LUMBER_CAMP)


func _check_population_below() -> Campaign:
	var campaign := Campaign.new()
	var tags := _all_tags_except_move_in()
	var result := campaign.evaluate(_state(Campaign.MOVE_IN_POPULATION - 1, tags, true))
	_check("population_below_threshold",
		Array(result[Campaign.KEY_NEWLY_COMPLETED]) == [
			Campaign.ID_LUMBER_CAMP, Campaign.ID_FARM, Campaign.ID_ROAD_LINK, Campaign.ID_HOUSE,
		]
		and campaign.is_complete(Campaign.ID_ROAD_LINK)
		and not campaign.is_complete(Campaign.ID_MOVE_IN)
		and campaign.current_id() == Campaign.ID_MOVE_IN
		and result[Campaign.KEY_DONE] == false)
	return campaign


func _check_population_at(campaign: Campaign) -> void:
	var result := campaign.evaluate(_state(Campaign.MOVE_IN_POPULATION, _all_tags_except_move_in(), true))
	_check("population_at_threshold",
		Array(result[Campaign.KEY_NEWLY_COMPLETED]) == [Campaign.ID_MOVE_IN]
		and campaign.is_complete(Campaign.ID_MOVE_IN)
		and campaign.current_id().is_empty()
		and result[Campaign.KEY_CURRENT].is_empty()
		and result[Campaign.KEY_DONE] == true
		and campaign.completed_ids().size() == Campaign.OBJECTIVE_IDS.size())


func _check_idempotent(campaign: Campaign) -> void:
	var before := campaign.completed_ids()
	var result := campaign.evaluate(_state(Campaign.MOVE_IN_POPULATION, _all_tags_except_move_in(), true))
	_check("idempotent",
		Array(result[Campaign.KEY_NEWLY_COMPLETED]).is_empty()
		and campaign.completed_ids() == before
		and campaign.current_id().is_empty()
		and result[Campaign.KEY_DONE] == true)


func _check_fixed_order() -> Campaign:
	var campaign := Campaign.new()
	# House, road, and residents all arrive before the lumber camp and farm.
	var early := campaign.evaluate(_state(Campaign.MOVE_IN_POPULATION, [Campaign.ID_HOUSE], true))
	var step_one := campaign.evaluate(_state(Campaign.MOVE_IN_POPULATION,
		[Campaign.ID_LUMBER_CAMP, Campaign.ID_HOUSE], true))
	var step_two := campaign.evaluate(_state(Campaign.MOVE_IN_POPULATION,
		[Campaign.ID_LUMBER_CAMP, Campaign.ID_FARM, Campaign.ID_HOUSE], true))
	_check("fixed_order",
		Array(early[Campaign.KEY_NEWLY_COMPLETED]) == [
			Campaign.ID_ROAD_LINK, Campaign.ID_HOUSE, Campaign.ID_MOVE_IN,
		]
		and early[Campaign.KEY_CURRENT] == Campaign.ID_LUMBER_CAMP
		and Array(step_one[Campaign.KEY_NEWLY_COMPLETED]) == [Campaign.ID_LUMBER_CAMP]
		and step_one[Campaign.KEY_CURRENT] == Campaign.ID_FARM
		and Array(step_two[Campaign.KEY_NEWLY_COMPLETED]) == [Campaign.ID_FARM]
		and step_two[Campaign.KEY_CURRENT].is_empty()
		and step_two[Campaign.KEY_DONE] == true
		and Array(campaign.completed_ids()) == Campaign.OBJECTIVE_IDS)
	return campaign


func _check_roundtrip(campaign: Campaign) -> void:
	var data := campaign.serialize()
	var restored := Campaign.new()
	_check("serialize_restore",
		data[Campaign.KEY_VERSION] == Campaign.VERSION
		and data[Campaign.KEY_DONE] == true
		and data[Campaign.KEY_COMPLETED] is Array
		and restored.restore(data)
		and restored.completed_ids() == campaign.completed_ids()
		and restored.current_id() == campaign.current_id()
		and restored.is_done())


func _check_bad_restore(campaign: Campaign) -> void:
	var before := campaign.completed_ids()
	var bad_cases := [
		{Campaign.KEY_VERSION: Campaign.VERSION + 1, Campaign.KEY_COMPLETED: []},
		{Campaign.KEY_COMPLETED: [Campaign.ID_FARM]},
		{Campaign.KEY_VERSION: Campaign.VERSION, Campaign.KEY_COMPLETED: Campaign.ID_FARM},
		{Campaign.KEY_VERSION: Campaign.VERSION, Campaign.KEY_COMPLETED: ["not_an_objective"]},
		{Campaign.KEY_VERSION: Campaign.VERSION, Campaign.KEY_COMPLETED: [Campaign.ID_FARM, Campaign.ID_FARM]},
		{Campaign.KEY_VERSION: Campaign.VERSION, Campaign.KEY_COMPLETED: [7]},
		{Campaign.KEY_VERSION: Campaign.VERSION, Campaign.KEY_COMPLETED: [Campaign.ID_FARM], Campaign.KEY_DONE: "yes"},
	]
	var rejected := 0
	for bad in bad_cases:
		if not campaign.restore(bad):
			rejected += 1
	_check("bad_restore",
		rejected == bad_cases.size()
		and campaign.completed_ids() == before
		and campaign.current_id().is_empty()
		and campaign.is_done()
		and before.size() == Campaign.OBJECTIVE_IDS.size())


func _state(population: int, completed: Array, road_linked: bool) -> Dictionary:
	return {
		Campaign.KEY_POPULATION: population,
		Campaign.KEY_COMPLETED: completed,
		Campaign.KEY_ROAD_LINKED: road_linked,
	}


func _all_tags_except_move_in() -> Array:
	return [Campaign.ID_LUMBER_CAMP, Campaign.ID_FARM, Campaign.ID_HOUSE]


func _check(label: String, condition: bool) -> void:
	_checks += 1
	if condition:
		return
	_failures += 1
	printerr("CAMPAIGN_FAIL check=%s" % label)
