#!/usr/bin/env bash
# Editor gamepad dialog smoke (docs/98 §22/§23).
#
# Opens the Library popup and the New confirmation through the real buttons and
# drives them with synthetic pad actions. A temporary XDG_DATA_HOME and
# --library-root keep the seeded packages out of the user store.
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
mkdir -p "$TMP_ROOT/data" "$TMP_ROOT/library"

set +e
OUTPUT="$(XDG_DATA_HOME="$TMP_ROOT/data" timeout 120s "$GODOT_BIN" --headless \
	--path "$ROOT/godot" res://editor.tscn -- \
	--gamepad-dialogs-smoke --library-root "$TMP_ROOT/library" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Gamepad dialog smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "EDITOR_GAMEPAD_DIALOGS " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Gamepad dialog smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^EDITOR_GAMEPAD_DIALOGS\ status=ok\ checks=[0-9]+\ library=1\ new=1\ cancel=1$ ]]; then
	echo "Gamepad dialog smoke contract mismatch: $LINE" >&2
	exit 1
fi
echo "EDITOR_GAMEPAD_DIALOGS_SMOKE status=ok"
