#!/usr/bin/env bash
# Read-only overlay data table live row filter contract (Ctrl+T; docs/100 B-52,
# docs/101, docs/102, docs/57 §5.16).
#
# Boots the real world scene and drives the real data table panel across
# city/service/traffic/zones states:
#   DATA_TABLE_FILTER status=ok checks=<n> match=1 nav=1 nomatch=1 empty=1 clear=1 copy=1 export=1 typed=1 pad=1 focus=1 i18n=1 bounds=1 readonly=1
#
# Covers case-insensitive trimmed matching across every displayed cell,
# combined filtered grid/cursor/Tab/Home/End/Page/keyboard/pad navigation,
# distinct no-match vs empty copy, clear/focus restore, filtered vs unfiltered
# Copy/Ctrl+C/Export TSV contents and counts, typed-key/world-hotkey isolation,
# EN/DE and bounded pseudo a11y copy, RTL direction, filter caps, and unchanged
# store checksums/render checksum.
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
SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://data_table_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Data table filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^DATA_TABLE_FILTER ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^DATA_TABLE_FILTER\ status=ok\ checks=[0-9]+\ match=1\ nav=1\ nomatch=1\ empty=1\ clear=1\ copy=1\ export=1\ typed=1\ pad=1\ focus=1\ i18n=1\ bounds=1\ readonly=1$ ]]; then
	echo "Data table filter contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "DATA_TABLE_FILTER_SMOKE status=ok"
