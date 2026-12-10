extends RefCounted

## Colorblind and high-contrast palettes (docs/102 §4, docs/86).
##
## Pure static tables: no scene, node, display, or file dependency. The menu
## owns the persisted choice (`MenuSettings` `[accessibility] color_mode`) and
## the editor reads the applied value once at load; this file only maps a mode
## name to deterministic `Color` values.
##
## `off` keeps the shipped editor/UI tones so the default look does not move.
## `high_contrast` raises the luminance separation between the five semantic
## roles so they stay distinguishable by brightness alone on a dim or washed
## out display. The three CVD modes avoid the red/green/blue confusions of
## their target deficiency: protanopia and deuteranopia lean on the blue-yellow
## axis plus luminance, and tritanopia avoids blue/yellow entirely and uses
## red/green/magenta instead.
##
## `editor_material_color` covers the five editor palette materials
## (1 timber, 2 stone, 3 roof, 4 glass, 5 door). Glass is the blue entry and is
## remapped to green under tritanopia; door stays dark and saturated so it
## never collapses into the timber tone under a CVD mode.

const DEFAULT_MODE := "off"
## Display order is the Settings option order.
const MODES := ["off", "high_contrast", "protanopia", "deuteranopia", "tritanopia"]
const ROLES := ["accent", "error", "success", "warning", "selection"]
const MATERIAL_IDS := [1, 2, 3, 4, 5]

const SEMANTIC := {
	"off": {
		"accent": Color(0.35, 0.90, 1.00),
		"error": Color(0.92, 0.32, 0.30),
		"success": Color(0.35, 0.80, 0.45),
		"warning": Color(1.00, 0.70, 0.20),
		"selection": Color(1.00, 0.88, 0.42),
	},
	"high_contrast": {
		"accent": Color(0.00, 1.00, 1.00),
		"error": Color(1.00, 0.00, 0.00),
		"success": Color(0.00, 1.00, 0.00),
		"warning": Color(1.00, 0.50, 0.00),
		"selection": Color(1.00, 1.00, 1.00),
	},
	"protanopia": {
		"accent": Color(0.34, 0.71, 0.91),
		"error": Color(0.84, 0.37, 0.00),
		"success": Color(0.00, 0.62, 0.45),
		"warning": Color(0.94, 0.89, 0.26),
		"selection": Color(0.80, 0.47, 0.65),
	},
	"deuteranopia": {
		"accent": Color(0.94, 0.89, 0.26),
		"error": Color(0.80, 0.47, 0.65),
		"success": Color(0.00, 0.62, 0.45),
		"warning": Color(0.90, 0.62, 0.00),
		"selection": Color(0.34, 0.71, 0.91),
	},
	"tritanopia": {
		"accent": Color(1.00, 0.85, 0.00),
		"error": Color(0.85, 0.10, 0.10),
		"success": Color(0.00, 0.70, 0.30),
		"warning": Color(0.95, 0.55, 0.00),
		"selection": Color(0.90, 0.30, 0.60),
	},
}

const EDITOR_MATERIALS := {
	"off": {
		1: Color(0.72, 0.62, 0.48),
		2: Color(0.52, 0.50, 0.46),
		3: Color(0.35, 0.30, 0.27),
		4: Color(0.35, 0.62, 0.82),
		5: Color(0.30, 0.18, 0.10),
	},
	"high_contrast": {
		1: Color(0.95, 0.80, 0.55),
		2: Color(0.72, 0.72, 0.72),
		3: Color(0.10, 0.10, 0.10),
		4: Color(0.25, 0.85, 1.00),
		5: Color(0.55, 0.05, 0.30),
	},
	"protanopia": {
		1: Color(0.85, 0.72, 0.30),
		2: Color(0.62, 0.66, 0.72),
		3: Color(0.25, 0.24, 0.30),
		4: Color(0.30, 0.60, 0.95),
		5: Color(0.78, 0.35, 0.55),
	},
	"deuteranopia": {
		1: Color(0.80, 0.65, 0.20),
		2: Color(0.55, 0.60, 0.68),
		3: Color(0.22, 0.24, 0.30),
		4: Color(0.25, 0.55, 0.95),
		5: Color(0.70, 0.30, 0.65),
	},
	"tritanopia": {
		1: Color(0.78, 0.55, 0.20),
		2: Color(0.62, 0.55, 0.48),
		3: Color(0.25, 0.20, 0.22),
		4: Color(0.20, 0.72, 0.40),
		5: Color(0.82, 0.15, 0.15),
	},
}


## One of `MODES`; null, unknown strings, and non-strings are `off`.
static func sanitize(raw) -> String:
	if raw == null:
		return DEFAULT_MODE
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return DEFAULT_MODE
	var value := str(raw).strip_edges().to_lower()
	return value if MODES.has(value) else DEFAULT_MODE


## Display index for an option list: always 0..MODES.size()-1.
static func mode_index(raw) -> int:
	return maxi(0, MODES.find(sanitize(raw)))


## Semantic role color for a mode. Unknown roles fall back to `accent`, which
## keeps a future role from returning an invalid `Color`.
static func semantic(mode, role) -> Color:
	var table: Dictionary = SEMANTIC[sanitize(mode)]
	return table.get(str(role), table["accent"])


## Palette material color for ids 1..5. Unknown ids use the mode's timber tone
## so a future material still renders something legible.
static func editor_material_color(mode, id) -> Color:
	var table: Dictionary = EDITOR_MATERIALS[sanitize(mode)]
	return table.get(int(id), table[1])


## Relative luminance (Rec. 709 weights) for contrast assertions and tooling.
static func luminance(color: Color) -> float:
	return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b


## Smallest luminance gap between any two semantic roles in a mode. The
## high-contrast table is designed to score higher than `off`.
static func min_semantic_luminance_delta(mode) -> float:
	var gap := 1.0
	for i in ROLES.size():
		for j in range(i + 1, ROLES.size()):
			var delta := absf(
				luminance(semantic(mode, ROLES[i]))
				- luminance(semantic(mode, ROLES[j]))
			)
			gap = minf(gap, delta)
	return gap


## True when every role in a mode is a distinct color. The smoke uses this to
## pin the five tables.
static func distinct_roles(mode) -> bool:
	for i in ROLES.size():
		for j in range(i + 1, ROLES.size()):
			if semantic(mode, ROLES[i]).is_equal_approx(semantic(mode, ROLES[j])):
				return false
	return true
