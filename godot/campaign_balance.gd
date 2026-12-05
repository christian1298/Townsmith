extends RefCounted

## The M0 first-settlement balance table (docs/94 §20).
##
## Tuning is a data edit: change a knob in `BALANCE` and every caller follows.
## `validate()` returns human-readable problems so a smoke (or a future options
## screen) can reject a bad table without starting a campaign. The values are
## provisional until a recorded playtest; the accessibility/HUD code reads the
## table through the named constants below, never through a copy.

# Named defaults. `BALANCE` embeds these and the accessors fall back to them, so
# each value is written once. Keep the values in sync with `validate()`'s
# documented ranges.
const STARTING_TREASURY := 100000.0
const LOAN_AMOUNT := 50000.0
const FOUNDED_POPULATION := 10
const TOAST_SECONDS := 3.5
const INTRO_SECONDS := 2.5
const INTRO_DISTANCE_SCALE := 2.6

# The single table. `kind` selects the semantic check; `min`/`max` are the
# inclusive documented range. `doc` is player-facing operator text.
#
#   money   -> finite number, >= 0
#   count   -> whole number, >= 1
#   seconds -> finite number, > 0
#   scale   -> finite number, >= 1
const BALANCE := {
	"starting_treasury": {
		"value": STARTING_TREASURY,
		"min": 0.0,
		"max": 10000000.0,
		"kind": "money",
		"doc": "Opening cash for a new city, in abstract currency.",
	},
	"loan_amount": {
		"value": LOAN_AMOUNT,
		"min": 0.0,
		"max": 1000000.0,
		"kind": "money",
		"doc": "One emergency loan, in abstract currency.",
	},
	"founded_population": {
		"value": FOUNDED_POPULATION,
		"min": 1,
		"max": 10000,
		"kind": "count",
		"doc": "Residents required after the tutorial before the settlement is founded.",
	},
	"toast_seconds": {
		"value": TOAST_SECONDS,
		"min": 0.5,
		"max": 30.0,
		"kind": "seconds",
		"doc": "Lifetime of one transient campaign objective toast.",
	},
	"intro_seconds": {
		"value": INTRO_SECONDS,
		"min": 0.1,
		"max": 15.0,
		"kind": "seconds",
		"doc": "Duration of the one-shot New City camera fly-in.",
	},
	"intro_distance_scale": {
		"value": INTRO_DISTANCE_SCALE,
		"min": 1.0,
		"max": 10.0,
		"kind": "scale",
		"doc": "Fly-in start distance as a multiple of the normal camera distance.",
	},
}

## Fallbacks used by `value_of` when a key is missing from a caller's table.
const DEFAULTS := {
	"starting_treasury": STARTING_TREASURY,
	"loan_amount": LOAN_AMOUNT,
	"founded_population": FOUNDED_POPULATION,
	"toast_seconds": TOAST_SECONDS,
	"intro_seconds": INTRO_SECONDS,
	"intro_distance_scale": INTRO_DISTANCE_SCALE,
}


## Reads one knob, preferring `table` (defaults to `BALANCE`), then the
## documented default, then `fallback`. Unknown keys never throw.
static func value_of(key: String, fallback = null, table = null) -> Variant:
	var data: Dictionary = BALANCE if table == null else table
	if data.has(key) and data[key] is Dictionary and data[key].has("value"):
		return data[key]["value"]
	if DEFAULTS.has(key):
		return DEFAULTS[key]
	return fallback


static func starting_treasury() -> float:
	return float(value_of("starting_treasury"))


static func loan_amount() -> float:
	return float(value_of("loan_amount"))


static func founded_population() -> int:
	return int(value_of("founded_population"))


static func toast_seconds() -> float:
	return float(value_of("toast_seconds"))


static func intro_seconds() -> float:
	return float(value_of("intro_seconds"))


static func intro_distance_scale() -> float:
	return float(value_of("intro_distance_scale"))


## Returns every problem found in `table` (defaults to `BALANCE`) as a
## human-readable line. An empty result means the table is usable.
static func validate(table = null) -> PackedStringArray:
	var problems := PackedStringArray()
	var data: Dictionary = BALANCE if table == null else table
	for key in DEFAULTS:
		if not data.has(key) or not data[key] is Dictionary:
			problems.append("%s is missing" % key)
			continue
		var entry: Dictionary = data[key]
		if not entry.has("value"):
			problems.append("%s has no value" % key)
			continue
		var value = entry["value"]
		var kind := str(entry.get("kind", "number"))
		if not (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT):
			problems.append("%s must be a number (got %s)" % [key, str(value)])
			continue
		var number := float(value)
		if is_nan(number) or is_inf(number):
			problems.append("%s must be finite (got %s)" % [key, str(value)])
			continue
		if kind == "count":
			if typeof(value) != TYPE_INT:
				problems.append("%s must be a whole number (got %s)" % [key, str(value)])
			elif number < 1.0:
				problems.append("%s must be >= 1 resident (got %s)" % [key, str(value)])
		elif kind == "seconds":
			if number <= 0.0:
				problems.append("%s must be > 0 seconds (got %s)" % [key, str(value)])
		elif kind == "scale":
			if number < 1.0:
				problems.append("%s must be >= 1x (got %s)" % [key, str(value)])
		else:
			if number < 0.0:
				problems.append("%s must be non-negative (got %s)" % [key, str(value)])
		if entry.has("min") and number < float(entry["min"]):
			problems.append(
				"%s must be >= %s (got %s)" % [key, str(entry["min"]), str(value)]
			)
		if entry.has("max") and number > float(entry["max"]):
			problems.append(
				"%s must be <= %s (got %s)" % [key, str(entry["max"]), str(value)]
			)
	return problems
