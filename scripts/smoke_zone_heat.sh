#!/usr/bin/env bash
# Zone demand heat hints smoke (docs/02, docs/100 B-59, docs/101).
#
# Drives the real world scene, road, painted zones, and overlay: empty city no
# tint, housing-short city green residential + red commercial/industrial, kind
# toggle updates, legend EN/DE, static reduced-motion markers, read-only
# checksums, pad stroke and build-strip focus unchanged, 1 Hz refresh and
# hide on exit/photo. The scene prints one marker:
#
#   ZONE_HEAT status=ok checks=<n> empty=1 demand=1 legend=1 readonly=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://zone_heat_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Zone heat smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^ZONE_HEAT ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ZONE_HEAT\ status=ok\ checks=[0-9]+\ empty=1\ demand=1\ legend=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Zone heat smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "ZONE_HEAT_SMOKE status=ok"
