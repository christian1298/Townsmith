#!/usr/bin/env bash
# Deterministic Land value panel Copy / Export TSV actions contract.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/land_value_export_smoke.tscn` headless under a temp
# XDG_DATA_HOME so exports/saves never touch the developer profile. It requires:
#   LAND_VALUE_EXPORT status=ok checks=<n> copy=1 export=1 deterministic=1 escape=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   LAND_VALUE_EXPORT_SMOKE OK
#
# Checks cover exact copy/export TSV text, deterministic full Default row order
# independent of presentation sort, TSV escaping (tabs/newlines/CR/quotes),
# empty/unavailable/closed and missing/non-finite refusal (`—` + reason),
# injected export dir with atomic `.tmp` + rename and failure cleanup, 1,024-row
# / 1 MiB caps, focus ring/pad/keyboard/mouse/Ctrl+C, EN/DE/pseudo bounded a11y,
# and unchanged panel model, bridge stores, checksums, and save bytes.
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

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://land_value_export_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Land value export smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^LAND_VALUE_EXPORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LAND_VALUE_EXPORT\ status=ok\ checks=[0-9]+\ copy=1\ export=1\ deterministic=1\ escape=1\ empty=1\ bounds=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
	echo "Land value export smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "LAND_VALUE_EXPORT_SMOKE OK"
