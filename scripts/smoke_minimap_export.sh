#!/usr/bin/env bash
# Headless contract for the read-only minimap Copy / Export TSV actions
# (docs/57 §5.14, docs/102 minimap row).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

run_export() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 240s "$GODOT_BIN" --headless --path "$ROOT/godot" res://minimap_export_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Minimap export smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Minimap export smoke failed: missing translation key" >&2
		exit 1
	fi
	local line
	line="$(grep '^MINIMAP_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ ! "$line" =~ ^MINIMAP_EXPORT\ status=ok\ checks=[0-9]+\ copy=1\ export=1\ full=1\ layers=1\ escape=1\ absent=1\ empty=1\ bounds=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
		echo "Minimap export contract mismatch: ${line:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$line" >"$log"
}

run_export "$SMOKE_DIR/first.marker"
run_export "$SMOKE_DIR/second.marker"
FIRST="$(cat "$SMOKE_DIR/first.marker")"
SECOND="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST" != "$SECOND" ]]; then
	echo "Minimap export smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST" >&2
	echo "  second: $SECOND" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Minimap export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "MINIMAP_EXPORT_SMOKE OK ${FIRST#MINIMAP_EXPORT }"
