#!/usr/bin/env bash
# Read-only pedestrian shortcut usage overlay smoke (docs/02, docs/100 B-63).
#
# Boots the real world scene and drives Shift+F -> coverage overlay, a fixture
# with two footpaths and a shortcut through the bridge, pooled overlay layers
# and highlight states, legend values against pedestrian_state(), read-only
# checksums, photo-mode hiding/restoration, Shift+F/pad B toggling, and EN/DE
# legend copy. Prints:
#
#   PEDESTRIAN_OVERLAY status=ok checks=<n> paths=1 shortcut=1 legend=1 readonly=1 pad=1 i18n=1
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
# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://pedestrian_overlay_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Pedestrian overlay smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -q 'SCRIPT ERROR' <<<"$OUTPUT"; then
	echo "Pedestrian overlay smoke failed: script error in output" >&2
	exit 1
fi
LINE="$(grep -E '^PEDESTRIAN_OVERLAY ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PEDESTRIAN_OVERLAY\ status=ok\ checks=[0-9]+\ paths=1\ shortcut=1\ legend=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Pedestrian overlay contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^PEDESTRIAN_OVERLAY_SMOKE status=ok$' <<<"$OUTPUT"; then
	echo "Pedestrian overlay smoke missing PEDESTRIAN_OVERLAY_SMOKE status=ok" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "PEDESTRIAN_OVERLAY_SMOKE status=ok"
