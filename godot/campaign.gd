class_name Campaign
extends RefCounted

## Deterministic M0 campaign objective state machine.
##
## Pure logic: no scene tree, no autoloads, no bridge, no clock, no RNG, no
## localization lookups. The HUD/panel reads `OBJECTIVE_IDS`, `title_key`, and
## `hint_key` and renders the strings; this file only decides *what* is done.
## The smoke (`campaign_smoke.gd`) is the executable contract.
##
## Objectives are a fixed ordered list. Completion is monotonic: an objective
## that was satisfied once stays complete even if the driving state later
## regresses (population drops, a placement is removed), and `current_id()`
## always reports the first incomplete objective in fixed order, so completing
## a later objective early does not skip its predecessors.
##
## Public state dictionary (as passed to `evaluate`):
##   population: int      current resident count
##   completed: Array     placement tags already completed (`lumber_camp`, ...)
##   road_linked: bool    a completed road touches the settlement
##
## See `docs/94 - M0 Vertical Slice.md` (open PR #682).

## Save/serialize schema version. `restore` rejects any other version.
const VERSION := 1

# State dictionary keys. The panel and the save layer reuse these constants
# instead of duplicating string literals.
const KEY_POPULATION := "population"
const KEY_COMPLETED := "completed"
const KEY_ROAD_LINKED := "road_linked"
const KEY_VERSION := "version"
const KEY_DONE := "done"
const KEY_NEWLY_COMPLETED := "newly_completed"
const KEY_CURRENT := "current"

# Objective ids, in fixed order.
const ID_LUMBER_CAMP := "lumber_camp"
const ID_FARM := "farm"
const ID_ROAD_LINK := "road_link"
const ID_HOUSE := "house"
const ID_MOVE_IN := "move_in"

## Fixed evaluation/display order. Index here is authoritative for `current_id`.
const OBJECTIVE_IDS := [
	ID_LUMBER_CAMP,
	ID_FARM,
	ID_ROAD_LINK,
	ID_HOUSE,
	ID_MOVE_IN,
]

# Predicate kinds. Kept as data strings so `OBJECTIVES` stays a plain constant
# (serializable, comparable, and free of callable references).
const PREDICATE_TAG := "tag"
const PREDICATE_ROAD := "road"
const PREDICATE_POPULATION := "population"

## Residents required by `move_in`.
const MOVE_IN_POPULATION := 10

const TITLE_KEY_PREFIX := "base.ui.campaign.objective."
const HINT_KEY_SUFFIX := ".hint"
const TITLE_KEY_SUFFIX := ".title"

## Objective table. `title_key`/`hint_key` are the only string decisions here;
## no localized text lives in this file.
const OBJECTIVES := [
	{
		"id": ID_LUMBER_CAMP,
		"title_key": "base.ui.campaign.objective.lumber_camp.title",
		"hint_key": "base.ui.campaign.objective.lumber_camp.hint",
		"predicate": PREDICATE_TAG,
		"tag": ID_LUMBER_CAMP,
	},
	{
		"id": ID_FARM,
		"title_key": "base.ui.campaign.objective.farm.title",
		"hint_key": "base.ui.campaign.objective.farm.hint",
		"predicate": PREDICATE_TAG,
		"tag": ID_FARM,
	},
	{
		"id": ID_ROAD_LINK,
		"title_key": "base.ui.campaign.objective.road_link.title",
		"hint_key": "base.ui.campaign.objective.road_link.hint",
		"predicate": PREDICATE_ROAD,
	},
	{
		"id": ID_HOUSE,
		"title_key": "base.ui.campaign.objective.house.title",
		"hint_key": "base.ui.campaign.objective.house.hint",
		"predicate": PREDICATE_TAG,
		"tag": ID_HOUSE,
	},
	{
		"id": ID_MOVE_IN,
		"title_key": "base.ui.campaign.objective.move_in.title",
		"hint_key": "base.ui.campaign.objective.move_in.hint",
		"predicate": PREDICATE_POPULATION,
	},
]

## Completed ids in fixed objective order.
var _completed := PackedStringArray()


## First incomplete objective in fixed order, or "" when the campaign is done.
func current_id() -> String:
	for objective in OBJECTIVES:
		var id: String = objective["id"]
		if not _completed.has(id):
			return id
	return ""


## True when `id` is a known objective that has been completed.
func is_complete(id: String) -> bool:
	return _completed.has(id)


## Completed ids in fixed objective order; a copy, so callers cannot mutate state.
func completed_ids() -> PackedStringArray:
	return _completed.duplicate()


## True when every objective is complete.
func is_done() -> bool:
	return _completed.size() >= OBJECTIVES.size()


## Applies `state` and returns what changed this call.
##
## Every satisfied objective is marked, in fixed order, even when the caller
## supplies an out-of-order predicate (for example a farm tag before the lumber
## camp). Only first-time completions appear in `newly_completed`, so repeated
## calls with the same state are idempotent.
func evaluate(state: Dictionary) -> Dictionary:
	var newly := PackedStringArray()
	for objective in OBJECTIVES:
		var id: String = objective["id"]
		if _completed.has(id):
			continue
		if _satisfied(objective, state):
			_completed.append(id)
			newly.append(id)
	if not newly.is_empty():
		# Keep the stored order canonical even when a later objective lands first.
		_completed = _ordered(_completed)
	return {
		KEY_NEWLY_COMPLETED: newly,
		KEY_CURRENT: current_id(),
		KEY_DONE: is_done(),
	}


## Snapshot for the save layer. `done` is informational; `restore` derives it.
func serialize() -> Dictionary:
	var completed: Array = []
	completed.assign(_completed)
	return {
		KEY_VERSION: VERSION,
		KEY_COMPLETED: completed,
		KEY_DONE: is_done(),
	}


## Restores a `serialize` snapshot.
##
## Returns false and leaves the current state untouched when the payload is
## malformed: wrong/missing version, non-array `completed`, non-string or
## unknown ids, duplicate ids, or a non-boolean `done`. A valid payload may list
## ids in any order; they are re-canonicalized to fixed objective order.
func restore(data: Dictionary) -> bool:
	var version: Variant = data.get(KEY_VERSION, null)
	if typeof(version) != TYPE_INT or int(version) != VERSION:
		return false

	var raw: Variant = data.get(KEY_COMPLETED, null)
	if not (raw is Array or raw is PackedStringArray):
		return false

	if data.has(KEY_DONE) and typeof(data[KEY_DONE]) != TYPE_BOOL:
		return false

	var restored := PackedStringArray()
	for value in raw:
		if typeof(value) != TYPE_STRING:
			return false
		var id := String(value)
		if not _is_known_id(id) or restored.has(id):
			return false
		restored.append(id)

	# Canonical order regardless of the stored order; commit only after the
	# whole payload validated.
	_completed = _ordered(restored)
	return true


## Clears all progress.
func reset() -> void:
	_completed = PackedStringArray()


## Objective ids in fixed order, for panel setup.
static func objective_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for objective in OBJECTIVES:
		ids.append(objective["id"])
	return ids


## Localization key for an objective title; "" for an unknown id.
static func title_key(id: String) -> String:
	return _key(id, "title_key")


## Localization key for an objective hint; "" for an unknown id.
static func hint_key(id: String) -> String:
	return _key(id, "hint_key")


static func _key(id: String, field: String) -> String:
	for objective in OBJECTIVES:
		if objective["id"] == id:
			return String(objective[field])
	return ""


static func _is_known_id(id: String) -> bool:
	for objective in OBJECTIVES:
		if objective["id"] == id:
			return true
	return false


## Rebuilds `ids` in fixed objective order, dropping nothing. Keeps the stored
## order canonical so `completed_ids()` is a stable, comparable sequence.
static func _ordered(ids: PackedStringArray) -> PackedStringArray:
	var ordered := PackedStringArray()
	for objective in OBJECTIVES:
		var id: String = objective["id"]
		if ids.has(id):
			ordered.append(id)
	return ordered


func _satisfied(objective: Dictionary, state: Dictionary) -> bool:
	match String(objective.get("predicate", "")):
		PREDICATE_TAG:
			return _has_tag(state.get(KEY_COMPLETED, null), String(objective.get("tag", "")))
		PREDICATE_ROAD:
			return bool(state.get(KEY_ROAD_LINKED, false))
		PREDICATE_POPULATION:
			return _as_int(state.get(KEY_POPULATION, 0)) >= MOVE_IN_POPULATION
		_:
			return false


func _has_tag(values: Variant, tag: String) -> bool:
	if tag.is_empty():
		return false
	if not (values is Array or values is PackedStringArray):
		return false
	for value in values:
		if typeof(value) == TYPE_STRING and String(value) == tag:
			return true
	return false


func _as_int(value: Variant) -> int:
	match typeof(value):
		TYPE_INT:
			return int(value)
		TYPE_FLOAT:
			return int(value)
		TYPE_STRING, TYPE_STRING_NAME:
			return int(String(value))
		_:
			return 0
