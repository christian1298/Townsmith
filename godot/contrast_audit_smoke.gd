extends SceneTree

## Headless WCAG contrast audit for the shipped widgets (docs/102 §4).
##
## Runs the same table in every colour mode, checks the helper against known
## values, and fails non-zero if any audited pair misses its threshold.
##
## Run:
##   godot --headless --path godot --script res://contrast_audit_smoke.gd
##
## Success marker:
##   CONTRAST_AUDIT status=ok modes=5 rows=<n> min=<ratio> fails=0 large=<n>

const ColorMode = preload("res://color_mode.gd")
const ContrastAudit = preload("res://contrast_audit.gd")


func _initialize() -> void:
	var problems := PackedStringArray()

	# Known-value assertions for the WCAG math.
	var white_black := ContrastAudit.ratio(Color.WHITE, Color.BLACK)
	if absf(white_black - 21.0) > 0.001:
		problems.append("white_on_black=%.4f" % white_black)
	var same := ContrastAudit.ratio(Color(0.42, 0.55, 0.68), Color(0.42, 0.55, 0.68))
	if absf(same - 1.0) > 0.001:
		problems.append("same_color=%.4f" % same)
	var forward := ContrastAudit.ratio(Color.WHITE, Color(0.2, 0.2, 0.2))
	var reverse := ContrastAudit.ratio(Color(0.2, 0.2, 0.2), Color.WHITE)
	if absf(forward - reverse) > 0.0001:
		problems.append("asymmetric=%.4f/%.4f" % [forward, reverse])
	if not ContrastAudit.passes(4.5, false) or ContrastAudit.passes(4.49, false):
		problems.append("normal_threshold")
	if not ContrastAudit.passes(3.0, true) or ContrastAudit.passes(2.99, true):
		problems.append("large_threshold")

	var rows := ContrastAudit.audit_rows("off")
	var large_rows := 0
	for row in rows:
		if bool(row["large"]):
			large_rows += 1

	var min_ratio := INF
	var fails := 0
	for mode in ColorMode.MODES:
		var mode_rows := ContrastAudit.audit_rows(mode)
		if mode_rows.size() != rows.size():
			problems.append("row_count:%s" % str(mode))
		for row in mode_rows:
			var value := ContrastAudit.ratio(row["fg"], row["bg"])
			min_ratio = minf(min_ratio, value)
			if not ContrastAudit.passes(value, bool(row["large"])):
				fails += 1
				print("CONTRAST_AUDIT_FAIL mode=%s row=%s ratio=%.3f min=%.1f" % [
					str(mode), str(row["name"]), value,
					ContrastAudit.LARGE_MIN if bool(row["large"]) else ContrastAudit.NORMAL_MIN,
				])
	if rows.is_empty():
		problems.append("no_rows")

	for problem in problems:
		print("CONTRAST_AUDIT_FAIL check=%s" % problem)
	var ok := problems.is_empty() and fails == 0
	var status := "ok" if ok else "error"
	print("CONTRAST_AUDIT status=%s modes=%d rows=%d min=%.2f fails=%d large=%d" % [
		status, ColorMode.MODES.size(), rows.size(), min_ratio, fails, large_rows,
	])
	quit(0 if ok else 1)
