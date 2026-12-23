extends Control

## Non-gating microbenchmark for the design-system Theme factory (docs/15).
##
## Times build(), build_light(), and build_high_contrast() over ITERATIONS
## measured calls each, after WARMUP untimed calls, and reports the integer
## median in microseconds. A soft per-build ceiling turns an
## order-of-magnitude regression into a failed run; it is a developer-machine
## guard, not a CI gate, because shared runners are slower and noisier.
##
## Run:
##   godot --headless --path godot res://ui_theme_bench.tscn
##
## Success marker:
##   UI_THEME_BENCH dark_us_median=<n> light_us_median=<n> hc_us_median=<n> status=ok

const Design = preload("res://ui_theme.gd")

const WARMUP := 5
const ITERATIONS := 50
## Soft per-build budget in microseconds (docs/15). The reference desktop
## builds a full Theme well under a millisecond; the ceiling is deliberately
## generous so CI variance does not flake. Guard, not gate.
const BUDGET_US := 5000

## Last built Theme, kept referenced so the measured call's result stays alive
## for the duration of the run.
var _last_theme: Theme


func _ready() -> void:
	Design.set_mode(Design.MODE_DARK)
	var dark := _measure(Design.build)
	var light := _measure(Design.build_light)
	var high := _measure(Design.build_high_contrast)
	var over: PackedStringArray = []
	for pair in [["dark", dark], ["light", light], ["hc", high]]:
		if pair[1] > BUDGET_US:
			over.append("%s_us_median=%d" % [pair[0], pair[1]])
	var status := "ok"
	if not over.is_empty():
		status = "failed"
		print("UI_THEME_BENCH_FAIL %s budget_us=%d" % [" ".join(over), BUDGET_US])
	print(
		"UI_THEME_BENCH dark_us_median=%d light_us_median=%d hc_us_median=%d status=%s"
		% [dark, light, high, status]
	)
	get_tree().quit(0 if over.is_empty() else 1)


## Integer median microseconds of `builder` over ITERATIONS calls.
func _measure(builder: Callable) -> int:
	for _i in WARMUP:
		_last_theme = builder.call()
	var samples: Array[int] = []
	samples.resize(ITERATIONS)
	for i in ITERATIONS:
		var start := Time.get_ticks_usec()
		_last_theme = builder.call()
		samples[i] = Time.get_ticks_usec() - start
	samples.sort()
	var mid := samples.size() >> 1
	if samples.size() % 2 == 1:
		return samples[mid]
	return (samples[mid - 1] + samples[mid]) >> 1
