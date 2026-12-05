extends Node

## Headless contract for the M0 balance table (docs/94 §20).
##
## Proves the defaults, the aliases the world scene and panel consume, that the
## shipped table validates clean, and that a deliberately broken copy reports a
## readable problem for every knob. Prints a single marker:
##
##   CAMPAIGN_BALANCE status=ok checks=14 treasury=100000 loan=50000 founded=10

const CampaignBalance = preload("res://campaign_balance.gd")
const CampaignPanel = preload("res://campaign_panel.gd")
const WorldPlacement = preload("res://world_placement.gd")

const EXPECTED_CHECKS := 14

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	_check(CampaignBalance.BALANCE.size() == CampaignBalance.DEFAULTS.size(), "table.size")
	_check(is_equal_approx(CampaignBalance.starting_treasury(), 100000.0), "starting_treasury")
	_check(is_equal_approx(CampaignBalance.loan_amount(), 50000.0), "loan_amount")
	_check(CampaignBalance.founded_population() == 10, "founded_population")
	_check(is_equal_approx(CampaignBalance.toast_seconds(), 3.5), "toast_seconds")
	_check(is_equal_approx(CampaignBalance.intro_seconds(), 2.5), "intro_seconds")
	_check(is_equal_approx(CampaignBalance.intro_distance_scale(), 2.6), "intro_distance_scale")
	_check(_defaults_match(), "defaults_match")
	_check(CampaignBalance.validate().is_empty(), "validate_defaults")
	_check(CampaignBalance.value_of("unknown_knob", 7) == 7, "unknown_fallback")
	_check(
		is_equal_approx(WorldPlacement.STARTING_TREASURY, CampaignBalance.STARTING_TREASURY)
		and is_equal_approx(WorldPlacement.LOAN_AMOUNT, CampaignBalance.LOAN_AMOUNT)
		and is_equal_approx(
			WorldPlacement.CAMPAIGN_TOAST_SECONDS, CampaignBalance.TOAST_SECONDS
		)
		and is_equal_approx(
			WorldPlacement.CAMPAIGN_INTRO_SECONDS, CampaignBalance.INTRO_SECONDS
		)
		and is_equal_approx(
			WorldPlacement.CAMPAIGN_INTRO_DISTANCE_SCALE,
			CampaignBalance.INTRO_DISTANCE_SCALE
		),
		"world_placement_aliases"
	)
	_check(
		CampaignPanel.FOUNDED_POPULATION == CampaignBalance.FOUNDED_POPULATION,
		"campaign_panel_alias"
	)

	var broken: Dictionary = CampaignBalance.BALANCE.duplicate(true)
	broken["starting_treasury"]["value"] = -1.0
	broken["loan_amount"]["value"] = -2.0
	broken["founded_population"]["value"] = 0
	broken["toast_seconds"]["value"] = 0.0
	broken["intro_seconds"]["value"] = -3.0
	broken["intro_distance_scale"]["value"] = 0.5
	var problems: PackedStringArray = CampaignBalance.validate(broken)
	_check(problems.size() >= CampaignBalance.BALANCE.size(), "validate_invalid_count")
	_check(_problems_name_every_knob(problems), "validate_invalid_keys")

	if _failures.is_empty() and _checks == EXPECTED_CHECKS:
		print(
			"CAMPAIGN_BALANCE status=ok checks=%d treasury=%d loan=%d founded=%d"
			% [
				_checks,
				int(CampaignBalance.starting_treasury()),
				int(CampaignBalance.loan_amount()),
				CampaignBalance.founded_population(),
			]
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("CAMPAIGN_BALANCE_FAIL %s" % failure)
	if _checks != EXPECTED_CHECKS:
		printerr("CAMPAIGN_BALANCE_FAIL checks=%d expected=%d" % [_checks, EXPECTED_CHECKS])
	print("CAMPAIGN_BALANCE status=error checks=%d" % _checks)
	get_tree().quit(1)


func _defaults_match() -> bool:
	for key in CampaignBalance.DEFAULTS:
		if not CampaignBalance.BALANCE.has(key):
			return false
		if CampaignBalance.BALANCE[key]["value"] != CampaignBalance.DEFAULTS[key]:
			return false
	return true


func _problems_name_every_knob(problems: PackedStringArray) -> bool:
	var combined := "\n".join(problems)
	for key in CampaignBalance.BALANCE:
		if not combined.contains(key):
			return false
	return true


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
