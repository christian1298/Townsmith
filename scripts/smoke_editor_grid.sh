#!/usr/bin/env bash
# Build grid and dimension ruler smoke (docs/98 §12).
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

# Godot 4.7 can abort the very first headless import while creating the
# project cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --grid-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Grid smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "EDITOR_GRID " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Grid smoke failed: no marker" >&2
	exit 1
fi
CHECKS="$(sed -n 's/.*checks=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
VISIBLE="$(sed -n 's/.*visible=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
LINES="$(sed -n 's/.*lines=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
LABELS="$(sed -n 's/.*labels=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
STATUS="$(sed -n 's/.*status=\([a-z_]*\).*/\1/p' <<<"$LINE")"
if [[ "$STATUS" != "ok" || "$VISIBLE" != "1" || -z "$CHECKS" \
		|| -z "$LINES" || "$LINES" -lt 1 || -z "$LABELS" || "$LABELS" -gt 42 ]]; then
	echo "Grid smoke contract mismatch: $LINE" >&2
	exit 1
fi
echo "EDITOR_GRID_SMOKE status=ok checks=$CHECKS lines=$LINES labels=$LABELS"
