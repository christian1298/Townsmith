#!/usr/bin/env bash
# Headless design-system smoke (docs/13 §7, docs/102).
#
# Imports once (with the usual single retry for a clean worktree), then runs
# `godot/ui_theme_smoke.tscn` twice under isolated XDG directories. Both runs
# must print the same deterministic marker:
#
#   UI_THEME status=ok checks=<n> tokens=1 chrome=1 deterministic=1 contrast=1 autoload=1 controls=1 overrides=1 light=1 high_contrast=1
#
# The scene itself pins every dark, light, and high-contrast token, builds each
# Theme twice, checks WCAG AA contrast in every mode (AAA for primary text),
# asserts the UiTheme autoload themed the root, proves control overrides still
# win, and applies the light and high-contrast themes live before restoring
# dark. No display or human input is required.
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

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

CONTRACT='^UI_THEME status=ok checks=[0-9]+ tokens=1 chrome=1 deterministic=1 contrast=1 autoload=1 controls=1 overrides=1 light=1 high_contrast=1$'

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

# One isolated run. `$1` is the run label, `$2` its private XDG root.
run_once() {
	local label="$1"
	local home="$2"
	local output
	local godot_status
	mkdir -p "$home/data" "$home/config" "$home/cache"
	set +e
	output="$(
		XDG_DATA_HOME="$home/data" \
		XDG_CONFIG_HOME="$home/config" \
		XDG_CACHE_HOME="$home/cache" \
		timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://ui_theme_smoke.tscn 2>&1
	)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "UI theme smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi

	grep '^UI_THEME' <<<"$output" || true
}

MARKERS_A="$(run_once first "$SMOKE_DIR/first")"
MARKERS_B="$(run_once second "$SMOKE_DIR/second")"

STATUS_LINE="$(grep '^UI_THEME status=' <<<"$MARKERS_A" | tail -1 || true)"
if [[ -z "$STATUS_LINE" ]]; then
	echo "UI theme smoke failed: no UI_THEME status marker" >&2
	exit 1
fi
if [[ ! "$STATUS_LINE" =~ $CONTRACT ]]; then
	echo "UI theme smoke contract mismatch: $STATUS_LINE" >&2
	exit 1
fi
if [[ "$MARKERS_A" != "$MARKERS_B" ]]; then
	echo "UI theme smoke is not deterministic: the two isolated runs differ" >&2
	diff <(printf '%s\n' "$MARKERS_A") <(printf '%s\n' "$MARKERS_B") >&2 || true
	exit 1
fi

printf '%s\n' "$STATUS_LINE"
echo "UI_THEME_SMOKE status=ok"
