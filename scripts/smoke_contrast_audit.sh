#!/usr/bin/env bash
# Per-widget WCAG contrast audit across every colour mode and theme mode (docs/102 §4).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://contrast_audit_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Contrast audit failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "CONTRAST_AUDIT " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CONTRAST_AUDIT\ status=ok\ modes=5\ themes=3\ rows=[0-9]+\ min=[0-9]+\.[0-9]+\ fails=0\ large=[0-9]+$ ]]; then
	echo "Contrast audit contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "CONTRAST_AUDIT_SMOKE status=ok"
