#!/usr/bin/env bash
# Headless service/utility coverage overlay contract (docs/100 B-18).
#
# Boots the real world scene, builds a fixture city (road, Cottage, Workshop)
# and drives the real U/K shortcuts, then the real F toggle, Esc, and pad B:
#
#   SERVICE_OVERLAY status=ok checks=<n> sites=<n> served=<n> unserved=<n> none=<n> legend=1 a11y=1 locale=1 dismiss=1 readonly=1
#
# It proves a home with no sites reads "no coverage" (never served), the same
# home reads served once water, power, and a school cover it, the legend and
# screen-reader rows hold, EN/DE differ, and the services/utilities/placement/
# economy checksums are unchanged across open, refresh, and close.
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
	res://service_overlay_smoke.tscn -- --service-coverage-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Service overlay smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "SERVICE_OVERLAY " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^SERVICE_OVERLAY\ status=ok\ checks=[0-9]+\ sites=[0-9]+\ served=[0-9]+\ unserved=[0-9]+\ none=[0-9]+\ legend=1\ a11y=1\ locale=1\ dismiss=1\ readonly=1$ ]]; then
	echo "Service overlay contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "SERVICE_OVERLAY_SMOKE status=ok"
