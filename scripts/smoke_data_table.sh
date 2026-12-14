#!/usr/bin/env bash
# Read-only overlay data table contract (Ctrl+T; docs/100 B-52, docs/101, docs/102).
#
# Boots the real world scene, builds a fixture city and service coverage, and
# drives the real data table panel through keyboard and gamepad input:
#
#   DATA_TABLE status=ok checks=<n> empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1
#
# It proves the empty state, populated city and service tables with served
# counts, row/column header navigation and announcements, keyboard/pad Copy,
# Esc/B close without dismissing the active overlay, EN/DE strings, 150% scale
# fit, unchanged store checksums, and a stable deterministic render checksum.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://data_table_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Data table smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^DATA_TABLE ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^DATA_TABLE\ status=ok\ checks=[0-9]+\ empty=1\ rows=1\ nav=1\ copy=1\ pad=1\ i18n=1\ bench=1$ ]]; then
	echo "Data table contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "DATA_TABLE_SMOKE status=ok"
