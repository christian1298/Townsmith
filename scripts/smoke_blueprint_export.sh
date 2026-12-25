#!/usr/bin/env bash
# Read-only blueprint browser **Export TSV** contract (docs/98 §17).
#
# Runs `godot/blueprint_export_smoke.tscn` headless twice under isolated temp
# XDG_DATA_HOME dirs and requires an identical marker:
#   BLUEPRINT_EXPORT status=ok checks=<n> export=1 full=1 filter=1 sort=1 gallery=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers exact EN/DE full-catalog TSV, filter/sort/gallery/selection/cap/order
# independence, standard TSV escaping, `—` + localized Missing reasons for
# absent/invalid/wrong-type/non-finite fields, atomic `.tmp` overwrite and
# directory targets, write/mkdir failure cleanup, 1,024-row / 1 MiB caps,
# hidden/disabled empty/error/closed refusals, click/focus/pad activation,
# preserved Copy hash/Copy details shortcuts, filter focus ownership, RTL
# mirroring, pseudo-expanded a11y/status bounds, and unchanged library and
# thumbnail files/checksums.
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
CONTRACT='^BLUEPRINT_EXPORT\ status=ok\ checks=[0-9]+\ export=1\ full=1\ filter=1\ sort=1\ gallery=1\ escape=1\ absent=1\ empty=1\ bounds=1\ focus=1\ pad=1\ i18n=1\ readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://blueprint_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Blueprint export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	marker="$(grep '^BLUEPRINT_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Blueprint export contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Blueprint export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "BLUEPRINT_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
