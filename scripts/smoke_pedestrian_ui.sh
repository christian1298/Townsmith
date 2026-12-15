#!/usr/bin/env bash
# In-world footpath/shortcut HUD smoke (docs/100, docs/101).
#
# Boots the real world scene and drives Shift+P -> click-drag preview -> bridge
# commit with exact charge, X/pad Y kind toggle and shortcut storage, Delete
# remove mode with 50% refund, save/load persistence, pad A/B, and EN/DE chip
# copy. The scene prints one marker:
#
#   PEDESTRIAN_UI status=ok checks=<n> arm=1 preview=1 commit=1 shortcut=1 charge=1 remove=1 persist=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 240s "$GODOT_BIN" --headless \
	--path "$ROOT/godot" res://pedestrian_ui_smoke.tscn -- --pedestrian-ui-smoke 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian UI smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -q 'SCRIPT ERROR' <<<"$OUTPUT"; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian UI smoke failed: script error in output" >&2
	exit 1
fi

LINE="$(grep -E '^PEDESTRIAN_UI ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PEDESTRIAN_UI\ status=ok\ checks=[0-9]+\ arm=1\ preview=1\ commit=1\ shortcut=1\ charge=1\ remove=1\ persist=1\ pad=1\ i18n=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian UI smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^PEDESTRIAN_UI_SMOKE status=ok$' <<<"$OUTPUT"; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian UI smoke missing PEDESTRIAN_UI_SMOKE status=ok" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "PEDESTRIAN_UI_SMOKE status=ok"
