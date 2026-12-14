#!/usr/bin/env bash
# Headless education coverage contract (docs/101 B-row).
#
# Boots the dashboard Education row with the same dictionaries `city_summary()`
# feeds it, then checks the bridge's neutral defaults on a fresh core:
#
#   EDUCATION status=ok checks=<n> cover=1 capacity=1 qualify=1 decay=1 neutral=1 i18n=1
#
# It proves students/seats/qualified are rendered, a decayed share rewrites the
# row, closed or zero-capacity education shows `—`, EN/DE strings resolve, and
# a city without schools keeps zero bridge fields.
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
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://education_smoke.tscn -- --education-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Education smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "EDUCATION " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EDUCATION\ status=ok\ checks=[0-9]+\ cover=1\ capacity=1\ qualify=1\ decay=1\ neutral=1\ i18n=1$ ]]; then
	echo "Education contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "EDUCATION_SMOKE status=ok"
