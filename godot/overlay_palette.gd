extends RefCounted

## Mode-aware world overlay/marker palettes (docs/102 §4, docs/101 color row).
##
## Pure static tables: no scene, node, display, or file dependency. The
## `off` entries are the exact shipped colors, so default worlds keep every
## existing overlay smoke/checksum byte- and color-identical. The four
## non-off modes remap the same semantic roles onto accessible sets:
##   - high_contrast: saturated extremes with >= 4.5:1 contrast on the dark
##     HUD panels and a black-to-white ordered heat ramp;
##   - protanopia / deuteranopia: blue/yellow/orange/pink hues plus
##     luminance, avoiding red/green-only distinctions (each mode has its own
##     distinct table so switching modes visibly changes the layer);
##   - tritanopia: avoids blue/yellow-only pairs and leans on red/green/
##     magenta/neutral plus luminance.
##
## Ramps keep the documented alpha windows (heatmap 0.62..0.74, demand hints
## 0.66..0.76) and non-decreasing luminance from low to high.

const ColorMode = preload("res://color_mode.gd")

const SERVICE_NETWORKS_RGB := {
	"off": {
		"water": Color(0.24, 0.60, 1.0),
		"power": Color(1.0, 0.84, 0.28),
		"school": Color(0.42, 0.90, 0.52),
		"clinic": Color(0.95, 0.55, 0.85),
		"fire": Color(1.0, 0.40, 0.30),
		"police": Color(0.55, 0.60, 1.0),
	},
	"high_contrast": {
		"water": Color(0.0, 0.55, 1.0),
		"power": Color(1.0, 1.0, 0.0),
		"school": Color(0.5, 1.0, 0.0),
		"clinic": Color(1.0, 0.0, 1.0),
		"fire": Color(1.0, 0.0, 0.0),
		"police": Color(0.65, 0.3, 1.0),
	},
	"protanopia": {
		"water": Color(0.15, 0.50, 1.0),
		"power": Color(1.0, 0.92, 0.25),
		"school": Color(0.55, 1.0, 0.80),
		"clinic": Color(0.95, 0.50, 0.80),
		"fire": Color(0.90, 0.40, 0.0),
		"police": Color(0.62, 0.38, 0.95),
	},
	"deuteranopia": {
		"water": Color(0.10, 0.55, 0.95),
		"power": Color(0.98, 0.88, 0.15),
		"school": Color(0.20, 0.85, 0.90),
		"clinic": Color(0.88, 0.35, 0.75),
		"fire": Color(0.95, 0.55, 0.05),
		"police": Color(0.60, 0.35, 0.90),
	},
	"tritanopia": {
		"water": Color(0.90, 0.90, 0.90),
		"power": Color(0.95, 0.55, 0.0),
		"school": Color(0.10, 0.80, 0.35),
		"clinic": Color(0.90, 0.20, 0.75),
		"fire": Color(0.95, 0.10, 0.10),
		"police": Color(0.70, 0.30, 0.90),
	},
}

const SERVICE_HOMES_RGB := {
	"off": {
		"served": Color(0.36, 0.88, 0.48),
		"unserved": Color(0.95, 0.28, 0.28),
		"no_coverage": Color(0.78, 0.78, 0.78),
	},
	"high_contrast": {
		"served": Color(0.5, 1.0, 0.0),
		"unserved": Color(1.0, 0.0, 0.0),
		"no_coverage": Color(1.0, 1.0, 1.0),
	},
	"protanopia": {
		"served": Color(0.55, 1.0, 0.80),
		"unserved": Color(0.90, 0.40, 0.0),
		"no_coverage": Color(0.95, 0.95, 0.95),
	},
	"deuteranopia": {
		"served": Color(0.20, 0.85, 0.90),
		"unserved": Color(0.95, 0.55, 0.05),
		"no_coverage": Color(0.92, 0.95, 0.98),
	},
	"tritanopia": {
		"served": Color(0.10, 0.80, 0.35),
		"unserved": Color(0.95, 0.10, 0.10),
		"no_coverage": Color(0.90, 0.90, 0.90),
	},
}
const SERVICE_HOMES_ALPHA := {
	"served": 0.85, "unserved": 0.90, "no_coverage": 0.55,
}

const TOURISM_RGB := {
	"off": {
		"landmark": Color(1.0, 0.84, 0.28),
		"park": Color(0.36, 0.88, 0.48),
		"civic": Color(0.72, 0.55, 1.0),
		"lodging": Color(0.24, 0.60, 1.0),
	},
	"high_contrast": {
		"landmark": Color(1.0, 1.0, 0.0),
		"park": Color(0.5, 1.0, 0.0),
		"civic": Color(1.0, 0.0, 1.0),
		"lodging": Color(0.0, 0.55, 1.0),
	},
	"protanopia": {
		"landmark": Color(1.0, 0.92, 0.25),
		"park": Color(0.55, 1.0, 0.80),
		"civic": Color(0.95, 0.50, 0.80),
		"lodging": Color(0.15, 0.50, 1.0),
	},
	"deuteranopia": {
		"landmark": Color(0.98, 0.88, 0.15),
		"park": Color(0.20, 0.85, 0.90),
		"civic": Color(0.88, 0.35, 0.75),
		"lodging": Color(0.10, 0.55, 0.95),
	},
	"tritanopia": {
		"landmark": Color(0.95, 0.55, 0.0),
		"park": Color(0.10, 0.80, 0.35),
		"civic": Color(0.90, 0.20, 0.75),
		"lodging": Color(0.95, 0.10, 0.10),
	},
}
const TOURISM_ALPHA := 0.85

const ZONE_RGB := {
	"off": {
		"residential": Color(0.35, 0.86, 0.45),
		"commercial": Color(0.35, 0.62, 1.0),
		"industrial": Color(1.0, 0.72, 0.30),
		"park": Color(0.20, 0.85, 0.72),
	},
	"high_contrast": {
		"residential": Color(0.5, 1.0, 0.0),
		"commercial": Color(0.0, 0.55, 1.0),
		"industrial": Color(1.0, 0.5, 0.0),
		"park": Color(0.0, 1.0, 1.0),
	},
	"protanopia": {
		"residential": Color(0.55, 1.0, 0.80),
		"commercial": Color(0.15, 0.50, 1.0),
		"industrial": Color(0.95, 0.65, 0.05),
		"park": Color(0.95, 0.50, 0.80),
	},
	"deuteranopia": {
		"residential": Color(0.20, 0.85, 0.90),
		"commercial": Color(0.10, 0.55, 0.95),
		"industrial": Color(0.95, 0.55, 0.05),
		"park": Color(0.88, 0.35, 0.75),
	},
	"tritanopia": {
		"residential": Color(0.10, 0.80, 0.35),
		"commercial": Color(0.90, 0.20, 0.75),
		"industrial": Color(0.95, 0.55, 0.0),
		"park": Color(0.95, 0.10, 0.10),
	},
}
const ZONE_ALPHA := 0.38

const ZONE_HEAT_RGB := {
	"off": {
		"demand": Color(0.30, 0.90, 0.45),
		"balanced": Color(1.0, 0.78, 0.25),
		"over": Color(0.95, 0.28, 0.24),
	},
	"high_contrast": {
		"demand": Color(0.5, 1.0, 0.0),
		"balanced": Color(1.0, 1.0, 0.0),
		"over": Color(1.0, 0.0, 0.0),
	},
	"protanopia": {
		"demand": Color(0.55, 1.0, 0.80),
		"balanced": Color(1.0, 0.92, 0.25),
		"over": Color(0.90, 0.40, 0.0),
	},
	"deuteranopia": {
		"demand": Color(0.20, 0.85, 0.90),
		"balanced": Color(0.98, 0.88, 0.15),
		"over": Color(0.95, 0.55, 0.05),
	},
	"tritanopia": {
		"demand": Color(0.10, 0.80, 0.35),
		"balanced": Color(0.95, 0.55, 0.0),
		"over": Color(0.95, 0.10, 0.10),
	},
}
const ZONE_HEAT_ALPHA := {
	"demand": 0.26, "balanced": 0.24, "over": 0.26,
}

const ZONE_PREVIEW_RGB := {
	"off": {"erase": Color(0.92, 0.92, 0.92), "invalid": Color(1.0, 0.22, 0.18)},
	"high_contrast": {"erase": Color(0.9, 0.9, 0.9), "invalid": Color(1.0, 0.0, 0.0)},
	"protanopia": {"erase": Color(0.9, 0.92, 1.0), "invalid": Color(0.95, 0.35, 0.0)},
	"deuteranopia": {"erase": Color(0.92, 0.94, 0.98), "invalid": Color(0.95, 0.45, 0.0)},
	"tritanopia": {"erase": Color(0.92, 0.92, 0.92), "invalid": Color(0.95, 0.10, 0.10)},
}

## RGB ramp stops; alpha comes from the category window below. The `off` RGB
## values are the exact shipped stops.
const DEMAND_RAMP_RGB := {
	"off": [
		Color(0.267, 0.004, 0.329),
		Color(0.255, 0.267, 0.529),
		Color(0.165, 0.471, 0.557),
		Color(0.133, 0.659, 0.518),
		Color(0.478, 0.820, 0.318),
		Color(0.992, 0.906, 0.145),
	],
	"high_contrast": [
		Color(0.02, 0.00, 0.10),
		Color(0.12, 0.08, 0.45),
		Color(0.00, 0.35, 0.85),
		Color(0.00, 0.80, 0.90),
		Color(0.85, 1.00, 0.15),
		Color(1.00, 1.00, 0.85),
	],
	"protanopia": [
		Color(0.02, 0.02, 0.18),
		Color(0.10, 0.20, 0.55),
		Color(0.15, 0.50, 0.90),
		Color(0.35, 0.85, 0.90),
		Color(0.95, 0.92, 0.30),
		Color(1.00, 0.98, 0.78),
	],
	"deuteranopia": [
		Color(0.10, 0.02, 0.16),
		Color(0.28, 0.12, 0.45),
		Color(0.20, 0.40, 0.82),
		Color(0.30, 0.75, 0.90),
		Color(0.95, 0.75, 0.15),
		Color(1.00, 0.97, 0.78),
	],
	"tritanopia": [
		Color(0.05, 0.02, 0.05),
		Color(0.35, 0.08, 0.18),
		Color(0.62, 0.14, 0.20),
		Color(0.10, 0.45, 0.20),
		Color(0.35, 0.78, 0.42),
		Color(0.95, 0.92, 0.78),
	],
}
const DEMAND_RAMP_ALPHA: Array[float] = [0.66, 0.68, 0.70, 0.72, 0.74, 0.76]
const HEATMAP_RAMP_ALPHA: Array[float] = [0.62, 0.644, 0.668, 0.692, 0.716, 0.74]

const LAND_VALUE_RGB := {
	"off": {
		"low": Color(0.62, 0.28, 0.78),
		"fair": Color(0.22, 0.58, 0.88),
		"high": Color(0.99, 0.82, 0.24),
	},
	"high_contrast": {
		"low": Color(0.65, 0.30, 1.0),
		"fair": Color(0.0, 0.55, 1.0),
		"high": Color(1.0, 1.0, 0.0),
	},
	"protanopia": {
		"low": Color(0.62, 0.38, 0.95),
		"fair": Color(0.15, 0.50, 1.0),
		"high": Color(1.0, 0.92, 0.25),
	},
	"deuteranopia": {
		"low": Color(0.60, 0.35, 0.90),
		"fair": Color(0.10, 0.55, 0.95),
		"high": Color(0.98, 0.88, 0.15),
	},
	"tritanopia": {
		"low": Color(0.78, 0.25, 0.65),
		"fair": Color(0.55, 0.80, 0.35),
		"high": Color(0.98, 0.72, 0.10),
	},
}
const LAND_VALUE_ALPHA := {"low": 0.46, "fair": 0.46, "high": 0.52}

const ROAD_TIER_RGB := {
	"off": {
		"dirt": Color(0.48, 0.36, 0.24),
		"paved": Color(0.42, 0.44, 0.47),
		"avenue": Color(0.12, 0.13, 0.15),
		"avenue_line": Color(0.92, 0.78, 0.22),
	},
	"high_contrast": {
		"dirt": Color(0.75, 0.55, 0.30),
		"paved": Color(0.55, 0.58, 0.65),
		"avenue": Color(0.05, 0.05, 0.08),
		"avenue_line": Color(1.0, 1.0, 0.0),
	},
	"protanopia": {
		"dirt": Color(0.58, 0.42, 0.26),
		"paved": Color(0.48, 0.50, 0.55),
		"avenue": Color(0.14, 0.15, 0.20),
		"avenue_line": Color(0.95, 0.88, 0.25),
	},
	"deuteranopia": {
		"dirt": Color(0.60, 0.44, 0.28),
		"paved": Color(0.50, 0.52, 0.56),
		"avenue": Color(0.16, 0.17, 0.21),
		"avenue_line": Color(0.98, 0.88, 0.15),
	},
	"tritanopia": {
		"dirt": Color(0.55, 0.35, 0.22),
		"paved": Color(0.46, 0.46, 0.46),
		"avenue": Color(0.12, 0.12, 0.14),
		"avenue_line": Color(0.95, 0.55, 0.0),
	},
}

const ROAD_ACCESS_RGB := {
	"off": {
		"connected": Color(0.32, 0.86, 0.46),
		"no_road": Color(0.96, 0.27, 0.24),
		"isolated_road": Color(0.93, 0.35, 0.95),
		"road_main": Color(0.70, 0.76, 0.84),
		"road_isolated": Color(1.0, 0.22, 0.16),
	},
	"high_contrast": {
		"connected": Color(0.5, 1.0, 0.0),
		"no_road": Color(1.0, 0.0, 0.0),
		"isolated_road": Color(1.0, 0.0, 1.0),
		"road_main": Color(0.75, 0.75, 0.75),
		"road_isolated": Color(1.0, 0.5, 0.0),
	},
	"protanopia": {
		"connected": Color(0.55, 1.0, 0.80),
		"no_road": Color(0.90, 0.40, 0.0),
		"isolated_road": Color(0.95, 0.50, 0.80),
		"road_main": Color(0.75, 0.82, 0.92),
		"road_isolated": Color(0.55, 0.30, 0.95),
	},
	"deuteranopia": {
		"connected": Color(0.20, 0.85, 0.90),
		"no_road": Color(0.95, 0.55, 0.05),
		"isolated_road": Color(0.88, 0.35, 0.75),
		"road_main": Color(0.78, 0.82, 0.90),
		"road_isolated": Color(0.60, 0.35, 0.90),
	},
	"tritanopia": {
		"connected": Color(0.10, 0.80, 0.35),
		"no_road": Color(0.95, 0.10, 0.10),
		"isolated_road": Color(0.90, 0.20, 0.75),
		"road_main": Color(0.75, 0.75, 0.75),
		"road_isolated": Color(1.0, 0.55, 0.0),
	},
}
const ROAD_ACCESS_ALPHA := {
	"connected": 0.92,
	"no_road": 0.95,
	"isolated_road": 0.95,
	"road_main": 0.42,
	"road_isolated": 0.88,
}

const UTILITY_LINES_RGB := {
	"off": {
		"water": Color(0.25, 0.65, 0.95),
		"power": Color(0.95, 0.8, 0.25),
	},
	"high_contrast": {
		"water": Color(0.0, 0.55, 1.0),
		"power": Color(1.0, 1.0, 0.0),
	},
	"protanopia": {
		"water": Color(0.15, 0.50, 1.0),
		"power": Color(1.0, 0.92, 0.25),
	},
	"deuteranopia": {
		"water": Color(0.10, 0.55, 0.95),
		"power": Color(0.98, 0.88, 0.15),
	},
	"tritanopia": {
		"water": Color(0.90, 0.90, 0.90),
		"power": Color(0.95, 0.55, 0.0),
	},
}

const TRANSIT_LINES := {
	"off": [
		Color(0.18, 0.78, 0.86),
		Color(0.98, 0.62, 0.20),
		Color(0.78, 0.46, 0.98),
		Color(0.95, 0.40, 0.56),
		Color(0.52, 0.86, 0.36),
		Color(0.38, 0.58, 1.0),
	],
	"high_contrast": [
		Color(0.0, 0.55, 1.0),
		Color(1.0, 1.0, 0.0),
		Color(1.0, 0.0, 1.0),
		Color(0.5, 1.0, 0.0),
		Color(1.0, 0.5, 0.0),
		Color(0.0, 1.0, 1.0),
	],
	"protanopia": [
		Color(0.15, 0.50, 1.0),
		Color(1.0, 0.92, 0.25),
		Color(0.95, 0.50, 0.80),
		Color(0.90, 0.40, 0.0),
		Color(0.55, 1.0, 0.80),
		Color(0.62, 0.38, 0.95),
	],
	"deuteranopia": [
		Color(0.10, 0.55, 0.95),
		Color(0.98, 0.88, 0.15),
		Color(0.88, 0.35, 0.75),
		Color(0.95, 0.55, 0.05),
		Color(0.20, 0.85, 0.90),
		Color(0.60, 0.35, 0.90),
	],
	"tritanopia": [
		Color(0.95, 0.10, 0.10),
		Color(0.10, 0.80, 0.35),
		Color(0.90, 0.20, 0.75),
		Color(0.95, 0.55, 0.0),
		Color(0.70, 0.30, 0.90),
		Color(0.90, 0.90, 0.90),
	],
}

const BUS_MARKERS := {
	"off": [
		Color(0.95, 0.35, 0.32),
		Color(0.25, 0.72, 0.95),
		Color(0.98, 0.78, 0.25),
		Color(0.45, 0.85, 0.45),
		Color(0.75, 0.5, 0.95),
		Color(0.95, 0.55, 0.85),
		Color(0.3, 0.85, 0.8),
		Color(0.95, 0.65, 0.35),
	],
	"high_contrast": [
		Color(1.0, 0.0, 0.0),
		Color(0.0, 0.55, 1.0),
		Color(1.0, 1.0, 0.0),
		Color(0.5, 1.0, 0.0),
		Color(0.65, 0.3, 1.0),
		Color(1.0, 0.0, 1.0),
		Color(0.0, 1.0, 1.0),
		Color(1.0, 0.5, 0.0),
	],
	"protanopia": [
		Color(0.90, 0.40, 0.0),
		Color(0.15, 0.50, 1.0),
		Color(1.0, 0.92, 0.25),
		Color(0.55, 1.0, 0.80),
		Color(0.62, 0.38, 0.95),
		Color(0.95, 0.50, 0.80),
		Color(0.30, 0.82, 1.0),
		Color(0.95, 0.65, 0.05),
	],
	"deuteranopia": [
		Color(0.95, 0.55, 0.05),
		Color(0.10, 0.55, 0.95),
		Color(0.98, 0.88, 0.15),
		Color(0.20, 0.85, 0.90),
		Color(0.60, 0.35, 0.90),
		Color(0.88, 0.35, 0.75),
		Color(0.35, 0.40, 0.75),
		Color(0.95, 0.75, 0.45),
	],
	"tritanopia": [
		Color(0.95, 0.10, 0.10),
		Color(0.10, 0.80, 0.35),
		Color(0.95, 0.55, 0.0),
		Color(0.90, 0.20, 0.75),
		Color(0.70, 0.30, 0.90),
		Color(0.90, 0.90, 0.90),
		Color(0.80, 0.42, 0.22),
		Color(1.0, 0.80, 0.65),
	],
}

const PEDESTRIAN_RGB := {
	"off": {
		"footpath": Color(0.88, 0.82, 0.66),
		"shortcut": Color(1.0, 0.68, 0.15),
		"highlight": Color(1.0, 0.88, 0.30),
	},
	"high_contrast": {
		"footpath": Color(0.8, 0.8, 0.8),
		"shortcut": Color(1.0, 0.5, 0.0),
		"highlight": Color(1.0, 1.0, 0.6),
	},
	"protanopia": {
		"footpath": Color(0.82, 0.88, 1.0),
		"shortcut": Color(1.0, 0.72, 0.15),
		"highlight": Color(1.0, 0.95, 0.65),
	},
	"deuteranopia": {
		"footpath": Color(0.78, 0.86, 0.96),
		"shortcut": Color(0.98, 0.62, 0.12),
		"highlight": Color(1.0, 0.92, 0.58),
	},
	"tritanopia": {
		"footpath": Color(0.85, 0.85, 0.85),
		"shortcut": Color(0.95, 0.45, 0.0),
		"highlight": Color(0.95, 0.80, 0.55),
	},
}
const PEDESTRIAN_ALPHA := {"footpath": 0.55, "shortcut": 0.72, "highlight": 0.96}

const TRAFFIC_MATERIALS_RGB := {
	"off": [
		Color(0.85, 0.2, 0.2),
		Color(0.2, 0.5, 0.85),
		Color(0.95, 0.8, 0.2),
		Color(0.9, 0.9, 0.9),
	],
	"high_contrast": [
		Color(1.0, 0.0, 0.0),
		Color(0.0, 0.55, 1.0),
		Color(1.0, 1.0, 0.0),
		Color(1.0, 1.0, 1.0),
	],
	"protanopia": [
		Color(0.90, 0.40, 0.0),
		Color(0.15, 0.50, 1.0),
		Color(1.0, 0.92, 0.25),
		Color(0.95, 0.95, 0.95),
	],
	"deuteranopia": [
		Color(0.95, 0.55, 0.05),
		Color(0.10, 0.55, 0.95),
		Color(0.98, 0.88, 0.15),
		Color(0.92, 0.95, 0.98),
	],
	"tritanopia": [
		Color(0.95, 0.10, 0.10),
		Color(0.10, 0.80, 0.35),
		Color(0.95, 0.55, 0.0),
		Color(0.90, 0.90, 0.90),
	],
}

const BUS_GHOST := {
	"off": {
		"ghost": Color(1.0, 0.86, 0.28, 0.72),
		"cursor_valid": Color(1.0, 0.96, 0.55, 0.90),
		"cursor_invalid": Color(1.0, 0.32, 0.26, 0.90),
		"remove": Color(1.0, 0.26, 0.20, 0.88),
	},
	"high_contrast": {
		"ghost": Color(1.0, 1.0, 0.0, 0.80),
		"cursor_valid": Color(1.0, 1.0, 1.0, 0.95),
		"cursor_invalid": Color(1.0, 0.0, 0.0, 0.95),
		"remove": Color(1.0, 0.0, 0.4, 0.95),
	},
	"protanopia": {
		"ghost": Color(1.0, 0.92, 0.25, 0.78),
		"cursor_valid": Color(1.0, 1.0, 0.85, 0.95),
		"cursor_invalid": Color(0.90, 0.40, 0.0, 0.95),
		"remove": Color(0.95, 0.30, 0.60, 0.95),
	},
	"deuteranopia": {
		"ghost": Color(0.98, 0.88, 0.15, 0.78),
		"cursor_valid": Color(1.0, 0.98, 0.80, 0.95),
		"cursor_invalid": Color(0.95, 0.55, 0.05, 0.95),
		"remove": Color(0.90, 0.25, 0.65, 0.95),
	},
	"tritanopia": {
		"ghost": Color(0.95, 0.55, 0.0, 0.80),
		"cursor_valid": Color(0.95, 0.92, 0.78, 0.95),
		"cursor_invalid": Color(0.95, 0.10, 0.10, 0.95),
		"remove": Color(0.90, 0.20, 0.75, 0.95),
	},
}

const ZONE_COLOR_NAME_TABLE := {
	"off": {
		"residential": "green", "commercial": "blue",
		"industrial": "amber", "park": "teal",
	},
	"high_contrast": {
		"residential": "green", "commercial": "blue",
		"industrial": "amber", "park": "teal",
	},
	"protanopia": {
		"residential": "mint", "commercial": "blue",
		"industrial": "gold", "park": "pink",
	},
	"deuteranopia": {
		"residential": "cyan", "commercial": "blue",
		"industrial": "amber", "park": "magenta",
	},
	"tritanopia": {
		"residential": "green", "commercial": "magenta",
		"industrial": "orange", "park": "red",
	},
}

const ZONE_LOTS_RGB := {
	"off": {
		"residential": Color(0.25, 0.75, 0.35),
		"commercial": Color(0.25, 0.5, 0.95),
		"industrial": Color(0.95, 0.55, 0.2),
	},
	"high_contrast": {
		"residential": Color(0.35, 1.0, 0.0),
		"commercial": Color(0.0, 0.50, 1.0),
		"industrial": Color(1.0, 0.45, 0.0),
	},
	"protanopia": {
		"residential": Color(0.45, 1.0, 0.80),
		"commercial": Color(0.10, 0.45, 1.0),
		"industrial": Color(0.92, 0.62, 0.05),
	},
	"deuteranopia": {
		"residential": Color(0.15, 0.80, 0.90),
		"commercial": Color(0.08, 0.50, 0.95),
		"industrial": Color(0.92, 0.52, 0.05),
	},
	"tritanopia": {
		"residential": Color(0.08, 0.75, 0.30),
		"commercial": Color(0.88, 0.18, 0.70),
		"industrial": Color(0.95, 0.52, 0.0),
	},
}
const ZONE_LOTS_ALPHA := 0.30


static func sanitize_mode(mode) -> String:
	return ColorMode.sanitize(mode)


static func _with_alpha(color: Color, alpha: float) -> Color:
	return Color(color.r, color.g, color.b, alpha)


static func _alpha_table(
	source: Dictionary, alphas: Dictionary
) -> Dictionary:
	var out := {}
	for key in source.keys():
		out[key] = _with_alpha(source[key], float(alphas.get(key, 1.0)))
	return out


static func _copy_colors(source: Array) -> Array[Color]:
	var out: Array[Color] = []
	for color in source:
		out.append(color as Color)
	return out


static func service_networks(mode) -> Dictionary:
	var table: Dictionary = SERVICE_NETWORKS_RGB[sanitize_mode(mode)]
	var out := {}
	for key in table.keys():
		out[key] = _with_alpha(table[key], 0.30)
	return out


static func service_homes(mode) -> Dictionary:
	return _alpha_table(
		SERVICE_HOMES_RGB[sanitize_mode(mode)], SERVICE_HOMES_ALPHA
	)


static func tourism_markers(mode) -> Dictionary:
	var table: Dictionary = TOURISM_RGB[sanitize_mode(mode)]
	var out := {}
	for key in table.keys():
		out[key] = _with_alpha(table[key], TOURISM_ALPHA)
	return out


static func zone_colors(mode) -> Dictionary:
	var table: Dictionary = ZONE_RGB[sanitize_mode(mode)]
	var out := {}
	for key in table.keys():
		out[key] = _with_alpha(table[key], ZONE_ALPHA)
	return out


static func zone_heat(mode) -> Dictionary:
	return _alpha_table(
		ZONE_HEAT_RGB[sanitize_mode(mode)], ZONE_HEAT_ALPHA
	)


static func zone_preview(mode) -> Dictionary:
	var table: Dictionary = ZONE_PREVIEW_RGB[sanitize_mode(mode)]
	return {
		"erase": _with_alpha(table["erase"], 0.5),
		"invalid": _with_alpha(table["invalid"], 0.72),
	}


static func _ramp(
	rgb_table: Dictionary, alphas: Array, mode
) -> Array[Color]:
	var source: Array = rgb_table[sanitize_mode(mode)]
	var out: Array[Color] = []
	for index in source.size():
		out.append(_with_alpha(
			source[index] as Color, float(alphas[mini(index, alphas.size() - 1)])
		))
	return out


static func demand_ramp(mode) -> Array[Color]:
	return _ramp(DEMAND_RAMP_RGB, DEMAND_RAMP_ALPHA, mode)


static func heatmap_ramp(mode) -> Array[Color]:
	return _ramp(DEMAND_RAMP_RGB, HEATMAP_RAMP_ALPHA, mode)


static func sample_ramp(stops: Array, ratio: float) -> Color:
	if stops.is_empty():
		return Color(0.7, 0.7, 0.7, 0.0)
	var value := clampf(ratio, 0.0, 1.0)
	var last := stops.size() - 1
	var scaled := value * float(last)
	var index := clampi(floori(scaled), 0, maxi(last - 1, 0))
	if last == 0:
		return stops[0] as Color
	return (stops[index] as Color).lerp(
		stops[index + 1] as Color, scaled - float(index)
	)


static func land_value_levels(mode) -> Dictionary:
	return _alpha_table(
		LAND_VALUE_RGB[sanitize_mode(mode)], LAND_VALUE_ALPHA
	)


static func road_tiers(mode) -> Dictionary:
	var table: Dictionary = ROAD_TIER_RGB[sanitize_mode(mode)]
	var out := {}
	for key in table.keys():
		out[key] = _with_alpha(table[key], 1.0)
	return out


static func road_access(mode) -> Dictionary:
	return _alpha_table(
		ROAD_ACCESS_RGB[sanitize_mode(mode)], ROAD_ACCESS_ALPHA
	)


static func utility_lines(mode) -> Dictionary:
	var table: Dictionary = UTILITY_LINES_RGB[sanitize_mode(mode)]
	var out := {}
	for key in table.keys():
		out[key] = _with_alpha(table[key], 1.0)
	return out


static func transit_lines(mode) -> Array[Color]:
	return _copy_colors(TRANSIT_LINES[sanitize_mode(mode)])


static func bus_markers(mode) -> Array[Color]:
	return _copy_colors(BUS_MARKERS[sanitize_mode(mode)])


static func pedestrian(mode) -> Dictionary:
	return _alpha_table(
		PEDESTRIAN_RGB[sanitize_mode(mode)], PEDESTRIAN_ALPHA
	)


static func bus_ghost(mode) -> Dictionary:
	return (BUS_GHOST[sanitize_mode(mode)] as Dictionary).duplicate()


static func zone_color_name(mode, kind: String) -> String:
	var table: Dictionary = ZONE_COLOR_NAME_TABLE[sanitize_mode(mode)]
	return str(table.get(kind, ""))


static func traffic_materials(mode) -> Array[Color]:
	return _copy_colors(TRAFFIC_MATERIALS_RGB[sanitize_mode(mode)])


static func zone_lots(mode) -> Dictionary:
	var table: Dictionary = ZONE_LOTS_RGB[sanitize_mode(mode)]
	var out := {}
	for key in table.keys():
		out[key] = _with_alpha(table[key], ZONE_LOTS_ALPHA)
	return out


## Read-only minimap palette tables. The `off` rows are the exact shipped
## minimap literals and alphas so default snapshots, smokes, and checksums do
## not move. Non-off rows reuse the same mode semantics as the world overlays:
## high contrast uses saturated extremes, protanopia/deuteranopia lean on
## blue/yellow/orange/pink plus luminance, and tritanopia avoids blue/yellow
## pairs in favour of green/magenta/red/orange/neutral.
const MINIMAP_ROADS_RGB := {
	"off": {
		"road": Color(0.78, 0.78, 0.72),
		"context": Color(0.55, 0.60, 0.66),
		"zones_context": Color(0.78, 0.78, 0.72),
		"regions_context": Color(0.55, 0.60, 0.66),
		"one_way": Color(1.0, 0.78, 0.20),
	},
	"high_contrast": {
		"road": Color(1.0, 1.0, 1.0),
		"context": Color(0.75, 0.80, 0.85),
		"zones_context": Color(1.0, 1.0, 1.0),
		"regions_context": Color(0.75, 0.80, 0.85),
		"one_way": Color(1.0, 1.0, 0.0),
	},
	"protanopia": {
		"road": Color(0.88, 0.90, 0.94),
		"context": Color(0.68, 0.72, 0.80),
		"zones_context": Color(0.90, 0.92, 0.96),
		"regions_context": Color(0.68, 0.72, 0.80),
		"one_way": Color(1.0, 0.95, 0.40),
	},
	"deuteranopia": {
		"road": Color(0.86, 0.90, 0.94),
		"context": Color(0.66, 0.73, 0.80),
		"zones_context": Color(0.88, 0.92, 0.95),
		"regions_context": Color(0.66, 0.73, 0.80),
		"one_way": Color(1.0, 0.72, 0.05),
	},
	"tritanopia": {
		"road": Color(0.90, 0.86, 0.82),
		"context": Color(0.72, 0.68, 0.64),
		"zones_context": Color(0.92, 0.88, 0.84),
		"regions_context": Color(0.72, 0.68, 0.64),
		"one_way": Color(0.95, 0.45, 0.90),
	},
}

const MINIMAP_KINDS_RGB := {
	"off": {
		"home": Color(0.45, 0.82, 0.50),
		"work": Color(0.45, 0.65, 0.95),
		"civic": Color(0.95, 0.78, 0.35),
	},
	"high_contrast": {
		"home": Color(0.5, 1.0, 0.0),
		"work": Color(0.0, 0.55, 1.0),
		"civic": Color(1.0, 1.0, 0.0),
	},
	"protanopia": {
		"home": Color(0.55, 1.0, 0.80),
		"work": Color(0.15, 0.50, 1.0),
		"civic": Color(1.0, 0.92, 0.25),
	},
	"deuteranopia": {
		"home": Color(0.20, 0.85, 0.90),
		"work": Color(0.10, 0.55, 0.95),
		"civic": Color(0.98, 0.88, 0.15),
	},
	"tritanopia": {
		"home": Color(0.10, 0.80, 0.35),
		"work": Color(0.90, 0.20, 0.75),
		"civic": Color(0.95, 0.55, 0.0),
	},
}

const MINIMAP_CONSTRUCTION_RGB := {
	"off": Color(0.98, 0.42, 0.82),
	"high_contrast": Color(1.0, 0.0, 1.0),
	"protanopia": Color(0.98, 0.62, 0.90),
	"deuteranopia": Color(0.95, 0.55, 0.75),
	"tritanopia": Color(0.85, 0.30, 0.55),
}
const MINIMAP_CONSTRUCTION_ALPHA := 0.95

const MINIMAP_EVENT_RGB := {
	"off": {
		"active": Color(0.98, 0.50, 0.18),
		"upcoming": Color(0.42, 0.72, 1.0),
	},
	"high_contrast": {
		"active": Color(1.0, 0.55, 0.0),
		"upcoming": Color(0.0, 1.0, 1.0),
	},
	"protanopia": {
		"active": Color(1.0, 0.80, 0.15),
		"upcoming": Color(0.35, 0.65, 1.0),
	},
	"deuteranopia": {
		"active": Color(1.0, 0.75, 0.10),
		"upcoming": Color(0.25, 0.70, 1.0),
	},
	"tritanopia": {
		"active": Color(1.0, 0.45, 0.35),
		"upcoming": Color(0.55, 0.85, 1.0),
	},
}
const MINIMAP_EVENT_ACTIVE_ALPHA := 0.98
const MINIMAP_EVENT_UPCOMING_ALPHA := 0.95

const MINIMAP_HOME_STATE_ALPHA := {
	"served": 0.95, "unserved": 0.95, "no_coverage": 0.70,
}
const MINIMAP_ZONE_ALPHA := 0.72
const MINIMAP_SITE_ALPHA := 1.0
const MINIMAP_ONEWAY_ALPHA := 0.90

const MINIMAP_DISTRICT_FILLS_RGB := {
	"off": [
		Color(0.38, 0.62, 1.0),
		Color(1.0, 0.64, 0.30),
		Color(0.72, 0.52, 1.0),
		Color(0.96, 0.46, 0.66),
		Color(0.32, 0.86, 0.78),
		Color(0.92, 0.86, 0.36),
	],
	"high_contrast": [
		Color(0.0, 0.55, 1.0),
		Color(1.0, 0.5, 0.0),
		Color(1.0, 0.0, 1.0),
		Color(0.5, 1.0, 0.0),
		Color(0.0, 1.0, 1.0),
		Color(1.0, 1.0, 0.0),
	],
	"protanopia": [
		Color(0.15, 0.50, 1.0),
		Color(1.0, 0.92, 0.25),
		Color(0.95, 0.50, 0.80),
		Color(0.90, 0.40, 0.0),
		Color(0.55, 1.0, 0.80),
		Color(0.62, 0.38, 0.95),
	],
	"deuteranopia": [
		Color(0.10, 0.55, 0.95),
		Color(0.98, 0.88, 0.15),
		Color(0.88, 0.35, 0.75),
		Color(0.95, 0.55, 0.05),
		Color(0.20, 0.85, 0.90),
		Color(0.60, 0.35, 0.90),
	],
	"tritanopia": [
		Color(0.95, 0.10, 0.10),
		Color(0.10, 0.80, 0.35),
		Color(0.90, 0.20, 0.75),
		Color(0.95, 0.55, 0.0),
		Color(0.70, 0.30, 0.90),
		Color(0.80, 0.42, 0.22),
	],
}

const MINIMAP_DISTRICT_OUTLINES_RGB := {
	"off": [
		Color(0.64, 0.82, 1.0),
		Color(1.0, 0.80, 0.56),
		Color(0.84, 0.72, 1.0),
		Color(1.0, 0.70, 0.82),
		Color(0.62, 1.0, 0.92),
		Color(1.0, 0.96, 0.62),
	],
	"high_contrast": [
		Color(0.0, 0.72, 1.0),
		Color(1.0, 0.75, 0.0),
		Color(1.0, 0.30, 1.0),
		Color(0.70, 1.0, 0.20),
		Color(0.20, 1.0, 1.0),
		Color(1.0, 1.0, 0.30),
	],
	"protanopia": [
		Color(0.55, 0.75, 1.0),
		Color(1.0, 0.97, 0.65),
		Color(1.0, 0.78, 0.92),
		Color(1.0, 0.70, 0.45),
		Color(0.78, 1.0, 0.90),
		Color(0.80, 0.65, 1.0),
	],
	"deuteranopia": [
		Color(0.55, 0.78, 1.0),
		Color(1.0, 0.95, 0.55),
		Color(1.0, 0.70, 0.88),
		Color(1.0, 0.78, 0.45),
		Color(0.65, 0.95, 1.0),
		Color(0.80, 0.65, 1.0),
	],
	"tritanopia": [
		Color(1.0, 0.55, 0.50),
		Color(0.55, 1.0, 0.65),
		Color(1.0, 0.60, 0.90),
		Color(1.0, 0.80, 0.45),
		Color(0.88, 0.65, 1.0),
		Color(1.0, 0.72, 0.55),
	],
}
const MINIMAP_DISTRICT_FILL_ALPHA := 0.30
const MINIMAP_DISTRICT_OUTLINE_ALPHA := 0.96

const MINIMAP_SETTLEMENT_RGB := {
	"off": {
		"fill": Color(0.80, 0.90, 0.82),
		"outline": Color(0.80, 0.94, 0.86),
	},
	"high_contrast": {
		"fill": Color(1.0, 1.0, 1.0),
		"outline": Color(1.0, 1.0, 1.0),
	},
	"protanopia": {
		"fill": Color(0.92, 0.95, 1.0),
		"outline": Color(0.96, 0.98, 1.0),
	},
	"deuteranopia": {
		"fill": Color(0.90, 0.94, 0.98),
		"outline": Color(0.94, 0.97, 1.0),
	},
	"tritanopia": {
		"fill": Color(0.90, 0.90, 0.90),
		"outline": Color(0.95, 0.95, 0.95),
	},
}
const MINIMAP_SETTLEMENT_FILL_ALPHA := 0.14
const MINIMAP_SETTLEMENT_OUTLINE_ALPHA := 0.95

const MINIMAP_CAMERA_RGB := {
	"off": {
		"camera": Color(0.98, 0.32, 0.26),
		"focus": Color(0.98, 0.82, 0.36),
	},
	"high_contrast": {
		"camera": Color(1.0, 0.0, 0.0),
		"focus": Color(1.0, 1.0, 1.0),
	},
	"protanopia": {
		"camera": Color(0.95, 0.45, 0.0),
		"focus": Color(1.0, 0.95, 0.55),
	},
	"deuteranopia": {
		"camera": Color(0.95, 0.55, 0.05),
		"focus": Color(1.0, 0.94, 0.50),
	},
	"tritanopia": {
		"camera": Color(0.95, 0.10, 0.10),
		"focus": Color(0.95, 0.55, 0.85),
	},
}
const MINIMAP_CONE_ALPHA := 0.22

const MINIMAP_TRAFFIC_RGB := {
	"off": {
		"stops": [
			Color(0.24, 0.45, 0.88),
			Color(0.16, 0.72, 0.74),
			Color(0.98, 0.88, 0.25),
		],
		"over": Color(0.95, 0.32, 0.24),
	},
	"high_contrast": {
		"stops": [
			Color(0.0, 0.45, 1.0),
			Color(0.0, 0.9, 0.9),
			Color(1.0, 1.0, 0.0),
		],
		"over": Color(1.0, 0.0, 0.0),
	},
	"protanopia": {
		"stops": [
			Color(0.15, 0.50, 1.0),
			Color(0.30, 0.82, 1.0),
			Color(1.0, 0.92, 0.25),
		],
		"over": Color(0.90, 0.40, 0.0),
	},
	"deuteranopia": {
		"stops": [
			Color(0.10, 0.55, 0.95),
			Color(0.20, 0.85, 0.90),
			Color(0.98, 0.88, 0.15),
		],
		"over": Color(0.95, 0.55, 0.05),
	},
	"tritanopia": {
		"stops": [
			Color(0.72, 0.35, 0.78),
			Color(0.95, 0.55, 0.0),
			Color(0.85, 0.88, 0.75),
		],
		"over": Color(0.95, 0.10, 0.10),
	},
}

const MINIMAP_TRANSIT_RGB := {
	"off": {
		"casing": Color(0.04, 0.06, 0.09),
		"halo": Color(0.04, 0.06, 0.09),
		"outline": Color(0.96, 0.98, 1.0),
	},
	"high_contrast": {
		"casing": Color(0.0, 0.0, 0.0),
		"halo": Color(0.0, 0.0, 0.0),
		"outline": Color(1.0, 1.0, 1.0),
	},
	"protanopia": {
		"casing": Color(0.02, 0.03, 0.08),
		"halo": Color(0.02, 0.03, 0.08),
		"outline": Color(0.95, 0.95, 1.0),
	},
	"deuteranopia": {
		"casing": Color(0.02, 0.04, 0.08),
		"halo": Color(0.02, 0.04, 0.08),
		"outline": Color(0.94, 0.96, 1.0),
	},
	"tritanopia": {
		"casing": Color(0.08, 0.05, 0.07),
		"halo": Color(0.08, 0.05, 0.07),
		"outline": Color(0.98, 0.95, 0.95),
	},
}
const MINIMAP_TRANSIT_CASING_ALPHA := 0.88
const MINIMAP_TRANSIT_HALO_ALPHA := 0.95
const MINIMAP_TRANSIT_OUTLINE_ALPHA := 0.95


## Full mode-aware read-only minimap palette. `off` resolves to the exact
## shipped minimap colors/alphas; every other mode keeps the same semantic
## roles in distinct, map-readable tones.
static func minimap(mode) -> Dictionary:
	var key := sanitize_mode(mode)
	var roads: Dictionary = MINIMAP_ROADS_RGB[key]
	var kinds: Dictionary = MINIMAP_KINDS_RGB[key]
	var settlement: Dictionary = MINIMAP_SETTLEMENT_RGB[key]
	var camera: Dictionary = MINIMAP_CAMERA_RGB[key]
	var traffic: Dictionary = MINIMAP_TRAFFIC_RGB[key]
	var transit: Dictionary = MINIMAP_TRANSIT_RGB[key]
	var construction: Color = MINIMAP_CONSTRUCTION_RGB[key]
	var event_colors: Dictionary = MINIMAP_EVENT_RGB[key]
	var kinds_out := {}
	for kind in kinds.keys():
		kinds_out[kind] = _with_alpha(kinds[kind], 1.0)
	var sites_out := {}
	for kind in SERVICE_NETWORKS_RGB[key].keys():
		sites_out[kind] = _with_alpha(SERVICE_NETWORKS_RGB[key][kind], MINIMAP_SITE_ALPHA)
	var zones_out := {}
	for kind in ZONE_RGB[key].keys():
		zones_out[kind] = _with_alpha(ZONE_RGB[key][kind], MINIMAP_ZONE_ALPHA)
	var fills: Array[Color] = []
	var outlines: Array[Color] = []
	for index in (MINIMAP_DISTRICT_FILLS_RGB[key] as Array).size():
		fills.append(_with_alpha(
			MINIMAP_DISTRICT_FILLS_RGB[key][index] as Color,
			MINIMAP_DISTRICT_FILL_ALPHA
		))
		outlines.append(_with_alpha(
			MINIMAP_DISTRICT_OUTLINES_RGB[key][index] as Color,
			MINIMAP_DISTRICT_OUTLINE_ALPHA
		))
	return {
		"off": key == "off",
		"road": _with_alpha(roads["road"], 1.0),
		"road_context": _with_alpha(roads["context"], 0.55),
		"road_context_zones": _with_alpha(roads["zones_context"], 0.85),
		"road_context_regions": _with_alpha(roads["regions_context"], 0.38),
		"one_way": _with_alpha(roads["one_way"], MINIMAP_ONEWAY_ALPHA),
		"kinds": kinds_out,
		"construction": _with_alpha(construction, MINIMAP_CONSTRUCTION_ALPHA),
		"event_active": _with_alpha(
			event_colors["active"], MINIMAP_EVENT_ACTIVE_ALPHA
		),
		"event_upcoming": _with_alpha(
			event_colors["upcoming"], MINIMAP_EVENT_UPCOMING_ALPHA
		),
		"sites": sites_out,
		"home_states": _alpha_table(
			SERVICE_HOMES_RGB[key], MINIMAP_HOME_STATE_ALPHA
		),
		"zones": zones_out,
		"district_fills": fills,
		"district_outlines": outlines,
		"settlement_fill": _with_alpha(
			settlement["fill"], MINIMAP_SETTLEMENT_FILL_ALPHA
		),
		"settlement_outline": _with_alpha(
			settlement["outline"], MINIMAP_SETTLEMENT_OUTLINE_ALPHA
		),
		"camera": _with_alpha(camera["camera"], 1.0),
		"cone": _with_alpha(camera["camera"], MINIMAP_CONE_ALPHA),
		"focus": _with_alpha(camera["focus"], 1.0),
		"traffic_stops": _copy_colors(traffic["stops"]),
		"traffic_over": _with_alpha(traffic["over"], 1.0),
		"transit_casing": _with_alpha(
			transit["casing"], MINIMAP_TRANSIT_CASING_ALPHA
		),
		"transit_stop_halo": _with_alpha(
			transit["halo"], MINIMAP_TRANSIT_HALO_ALPHA
		),
		"transit_stop_outline": _with_alpha(
			transit["outline"], MINIMAP_TRANSIT_OUTLINE_ALPHA
		),
		"transit_lines": _copy_colors(TRANSIT_LINES[key]),
	}
