#!/usr/bin/env bash
# Headless focus-ring integrity audit across the major UI panels (docs/102).
#
# Runs `godot/focus_audit.tscn`, which instantiates the fixed panel/scene list
# from the real scenes and scripts, collects every focusable Control, and
# asserts explicit focus neighbours resolve to real focus stops plus a closed
# focus_next/focus_previous ring with no unreachable controls. It also checks a
# visible non-zero focus style clearing 3:1 contrast in Dark/Light/High contrast,
# rejects focusables behind invisible/disabled containers, and
# checks standalone fixtures free every node they add.
#
# Prints the deterministic contract:
#   FOCUS_AUDIT status=ok scenes=<n> controls=<n> rings=1 orphans=0
# and exits non-zero with `scene:control reason=...` lines on any failure.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 300s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://focus_audit.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Focus audit failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^FOCUS_AUDIT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^FOCUS_AUDIT\ status=ok\ scenes=[0-9]+\ controls=[0-9]+\ rings=1\ orphans=0$ ]]; then
	echo "Focus audit contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "FOCUS_AUDIT_SMOKE status=ok"
