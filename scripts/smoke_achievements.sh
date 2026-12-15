#!/usr/bin/env bash
# Achievements modal contract (Ctrl+A; docs/100 B-58, docs/101, docs/02).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/achievements_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save/load never touches the developer's slots. It requires:
#   ACHIEVEMENTS status=ok checks=<n> earn=1 claim=1 locked=1 persist=1 pad=1 i18n=1
#
# The checks cover the 12-row grouped list, new-earned toast dedupe, claims via
# pad and keyboard, locked/duplicate/unknown refusals, modal swallowing, focus
# return, EN/DE labels and bounded a11y, save/load persistence, 1 Hz refresh,
# and photo-mode hide.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://achievements_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Achievements smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^ACHIEVEMENTS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ACHIEVEMENTS\ status=ok\ checks=[0-9]+\ earn=1\ claim=1\ locked=1\ persist=1\ pad=1\ i18n=1$ ]]; then
	echo "Achievements smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "ACHIEVEMENTS_SMOKE status=ok"
