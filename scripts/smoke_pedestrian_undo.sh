#!/usr/bin/env bash
# Bounded multi-step footpath/shortcut undo history smoke (docs/02, docs/100 B-58 follow-up).
#
# Boots the real world scene and drives multiple adds/removes, sequential
# Ctrl+Z/pad undo in LIFO order with exact checksums and refunds/debits, cap
# eviction at depth 8, failed/cancel/no-op no-push, photo/pause gating,
# save/load/clear reset, stale history refusal, overlay/ribbon refresh, and
# EN/DE + bounded a11y copy. Prints:
#
#   PEDESTRIAN_UNDO_STACK status=ok checks=<n> stack=1 undo=1 refund=1 cap=1 reset=1 stale=1 pad=1 i18n=1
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
	--path "$ROOT/godot" res://pedestrian_undo_smoke.tscn -- --pedestrian-undo-smoke 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian undo stack smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -q 'SCRIPT ERROR' <<<"$OUTPUT"; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian undo stack smoke failed: script error in output" >&2
	exit 1
fi

LINE="$(grep -E '^PEDESTRIAN_UNDO_STACK ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PEDESTRIAN_UNDO_STACK\ status=ok\ checks=[0-9]+\ stack=1\ undo=1\ refund=1\ cap=1\ reset=1\ stale=1\ pad=1\ i18n=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian undo stack smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^PEDESTRIAN_UNDO_STACK_SMOKE status=ok$' <<<"$OUTPUT"; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Pedestrian undo stack smoke missing PEDESTRIAN_UNDO_STACK_SMOKE status=ok" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "PEDESTRIAN_UNDO_STACK_SMOKE status=ok"
