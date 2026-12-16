#!/usr/bin/env bash
# Headless building condition effects contract (docs/02, docs/100, docs/101).
#
# Boots the real world scene with one completed acceptance house, ages the
# save 20 years, and checks the decayed condition/efficiency payloads, the
# scaled economy and industry output, the repair preview benefit, repair
# restoration, the one-shot warning toast, and EN/DE copy.
#
# Success:
#   CONDITION_EFFECT status=ok checks=<n> decayed=1 factor=1 revenue=1 repair=1 restore=1 pristine=1 toast=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 240s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://condition_effects_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Condition effects smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^CONDITION_EFFECT ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CONDITION_EFFECT\ status=ok\ checks=[0-9]+\ decayed=1\ factor=1\ revenue=1\ repair=1\ restore=1\ pristine=1\ toast=1\ i18n=1$ ]]; then
	echo "Condition effects smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
