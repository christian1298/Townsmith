#!/usr/bin/env bash
# Editor Light/High contrast theme smoke (docs/13 §7.1/§7.2, docs/102 §4).
#
# Runs the real editor shell twice headless under isolated XDG directories and
# requires the same deterministic marker:
#   EDITOR_THEME status=ok checks=<n> light=1 hc=1 switch=1 contrast=1 restore=1
#
# The scene builds the editor UI under a forced Dark baseline, switches the
# root theme through `UiTheme.apply_mode()` (the Settings Theme row path), and
# requires the shell labels, toolbar buttons, palette/recent chips, room and
# history panels, library popup, help/onboarding overlays, objective card, and
# grid ruler to re-resolve from the active palette in Light and High contrast,
# every audited text pair to clear WCAG AA, Light to have no dark surface left,
# and Dark to restore the opening colours.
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

# Godot 4.7 can abort the very first headless import while creating the
# project cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^EDITOR_THEME status=ok checks=[0-9]+ light=1 hc=1 switch=1 contrast=1 restore=1$'

run_once() {
	local log="$1"
	local data="$2"
	local status
	mkdir -p "$data"
	set +e
	XDG_DATA_HOME="$data" timeout 120s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://editor.tscn -- --theme-smoke >"$log" 2>&1
	status=$?
	set -e
	if [[ $status -ne 0 ]]; then
		cat "$log" >&2
		echo "Editor theme smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	grep '^EDITOR_THEME ' "$log" | tail -1 || true
}

FIRST="$(run_once "$SMOKE_DIR/first.log" "$SMOKE_DIR/xdg-first")"
SECOND="$(run_once "$SMOKE_DIR/second.log" "$SMOKE_DIR/xdg-second")"

if [[ -z "$FIRST" ]]; then
	echo "Editor theme smoke failed: no EDITOR_THEME marker" >&2
	cat "$SMOKE_DIR/first.log" >&2
	exit 1
fi
if [[ "$FIRST" != "$SECOND" ]]; then
	echo "Editor theme smoke failed: the two runs differ" >&2
	echo "  first:  $FIRST" >&2
	echo "  second: $SECOND" >&2
	exit 1
fi
if [[ ! "$FIRST" =~ $CONTRACT ]]; then
	echo "Editor theme smoke contract mismatch: $FIRST" >&2
	exit 1
fi

echo "$FIRST"
echo "EDITOR_THEME_SMOKE OK"
