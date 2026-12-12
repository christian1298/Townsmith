#!/usr/bin/env bash
# Pad-only build-loop smoke (docs/101 "Gamepad coverage").
#
# Runs the real main menu and world-placement scenes from a temporary
# XDG_DATA_HOME, drives every step with synthetic joypad events, and checks
# that a focused Control exists after each transition and that the final save
# lands in the temp user directory.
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

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
mkdir -p "$TMP_ROOT/data" "$TMP_ROOT/library" "$TMP_ROOT/save"

SAVE_PATH="$TMP_ROOT/save/world.json"
set +e
OUTPUT="$(XDG_DATA_HOME="$TMP_ROOT/data" timeout 120s "$GODOT_BIN" --headless \
	--path "$ROOT/godot" -s res://gamepad_playthrough_smoke.gd -- \
	--library-root "$TMP_ROOT/library" --world-save "$SAVE_PATH" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Gamepad playthrough smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "GAMEPAD_PLAYTHROUGH " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Gamepad playthrough smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^GAMEPAD_PLAYTHROUGH\ status=ok\ steps=7\ menu=1\ library=1\ place=1\ rotate=1\ build=1\ save=1\ focus=1$ ]]; then
	echo "Gamepad playthrough contract mismatch: $LINE" >&2
	exit 1
fi
if [[ ! -f "$SAVE_PATH" ]]; then
	echo "Gamepad playthrough smoke failed: no save at $SAVE_PATH" >&2
	exit 1
fi
echo "GAMEPAD_PLAYTHROUGH_SMOKE status=ok"
