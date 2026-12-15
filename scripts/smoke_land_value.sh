#!/usr/bin/env bash
# Land value and rent panel contract (Ctrl+V; docs/100 B-63, docs/101, docs/02).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/land_value_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save/load never touches the developer's slots. It requires:
#   LAND_VALUE_UI status=ok checks=<n> open=1 rows=1 signals=1 pad=1 persist=1 i18n=1
#
# The checks cover the neutral baseline, per-settlement rows and bands, ranked
# driver signals, EN/DE labels and bounded a11y names, keyboard/pad focus and
# modal swallowing, save/load persistence, the 1 Hz open-panel refresh, the
# deduped drop-band toast, and photo-mode hiding.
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
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://land_value_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Land value smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^LAND_VALUE_UI status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LAND_VALUE_UI\ status=ok\ checks=[0-9]+\ open=1\ rows=1\ signals=1\ pad=1\ persist=1\ i18n=1$ ]]; then
	echo "Land value smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "LAND_VALUE_UI_SMOKE OK"
