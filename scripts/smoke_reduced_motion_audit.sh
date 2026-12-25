#!/usr/bin/env bash
# Reduced-motion coverage audit (docs/102).
#
# Static: every `create_tween()` call site in a shipped `godot/*.gd` file must
# live in the shared `ui_motion.gd` helper or carry a
# `# reduced-motion: handled` annotation; `UiMotion` users must preload it and
# only the helper writes `tween_property()`.
#
# Behaviour: with the setting On the helper returns no Tween (instant final
# state) and a Mayor camera recall snaps; with it Off the spans stay under the
# 150 ms UI / 250 ms camera caps and still animate.
#
#   REDUCED_MOTION_AUDIT status=ok checks=<n> files=<n> tween_sites=<n> handled=<n> instant=1 capped=1
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" res://reduced_motion_audit_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Reduced motion audit failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "REDUCED_MOTION_AUDIT " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^REDUCED_MOTION_AUDIT\ status=ok\ checks=[0-9]+\ files=[0-9]+\ tween_sites=[0-9]+\ handled=[0-9]+\ instant=1\ capped=1$ ]]; then
	echo "Reduced motion audit contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "REDUCED_MOTION_AUDIT_SMOKE status=ok"
