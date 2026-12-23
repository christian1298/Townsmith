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
##   CONTRAST_AUDIT status=ok modes=5 themes=3 rows=281 min=<ratio> fails=0 large=<n>
##
## `EXPECTED_ROWS` pins the table size: a row added or removed without updating
## the audit (and the docs/100, docs/101, docs/102 markers) fails here.

const ColorMode = preload("res://color_mode.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const Design = preload("res://ui_theme.gd")

const EXPECTED_ROWS := 281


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
	for theme_mode in Design.MODES:
		for mode in ColorMode.MODES:
			var mode_rows := ContrastAudit.audit_rows(mode, theme_mode)
			if mode_rows.size() != rows.size():
				problems.append("row_count:%s/%s" % [str(mode), str(theme_mode)])
			for row in mode_rows:
				var value := ContrastAudit.ratio(row["fg"], row["bg"])
				min_ratio = minf(min_ratio, value)
				if not ContrastAudit.passes(value, bool(row["large"])):
					fails += 1
					print("CONTRAST_AUDIT_FAIL theme=%s mode=%s row=%s ratio=%.3f min=%.1f" % [
						str(theme_mode), str(mode), str(row["name"]), value,
						ContrastAudit.LARGE_MIN if bool(row["large"]) else ContrastAudit.NORMAL_MIN,
					])
	if rows.is_empty():
		problems.append("no_rows")
	elif rows.size() != EXPECTED_ROWS:
		problems.append("row_count:%d!=%d" % [rows.size(), EXPECTED_ROWS])

	# The HUD rows are token-backed: every one of them must actually change
	# between the dark, light, and high-contrast theme sets, or a variant is
	# not being audited at all.
	var dark_rows := ContrastAudit.audit_rows("off", Design.MODE_DARK)
	var light_rows := ContrastAudit.audit_rows("off", Design.MODE_LIGHT)
	var high_rows := ContrastAudit.audit_rows("off", Design.MODE_HIGH_CONTRAST)
	var unchanged_hud := 0
	for index in dark_rows.size():
		var name := str(dark_rows[index]["name"])
		if not name.begins_with("hud.") and not name.begins_with("minimap."):
			continue
		var dark_pair := [dark_rows[index]["fg"], dark_rows[index]["bg"]]
		if dark_pair == [light_rows[index]["fg"], light_rows[index]["bg"]] \
				or dark_pair == [high_rows[index]["fg"], high_rows[index]["bg"]]:
			unchanged_hud += 1
	if unchanged_hud > 0:
		problems.append("hud_rows_not_theme_resolved=%d" % unchanged_hud)

	for problem in problems:
		print("CONTRAST_AUDIT_FAIL check=%s" % problem)
	var ok := problems.is_empty() and fails == 0
	var status := "ok" if ok else "error"
	print("CONTRAST_AUDIT status=%s modes=%d themes=%d rows=%d min=%.2f fails=%d large=%d" % [
		status, ColorMode.MODES.size(), Design.MODES.size(), rows.size(),
		min_ratio, fails, large_rows,
	])
	quit(0 if ok else 1)
