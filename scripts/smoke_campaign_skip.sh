#!/usr/bin/env bash
# Tutorial skip/replay smoke (docs/94 objectives).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_HOME="$(mktemp -d)"
trap 'rm -rf "$TMP_HOME"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$TMP_HOME" timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --tutorial-skip-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $STATUS -ne 0 ]]; then
	echo "Campaign skip smoke failed: Godot exited $STATUS" >&2
	exit 1
fi
LINE="$(grep "CAMPAIGN_SKIP " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CAMPAIGN_SKIP\ status=ok\ checks=[0-9]+\ skip=1\ replay=1$ ]]; then
	echo "Campaign skip smoke mismatch: $LINE" >&2
	exit 1
fi
echo "CAMPAIGN_SKIP_SMOKE status=ok"
