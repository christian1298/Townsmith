#!/usr/bin/env bash
# Headless three-mode theme matrix for the key UI surfaces (docs/13 §7,
# docs/102 §4).
#
# Builds the main menu, Settings overlay, HUD, F1 dashboard shell and its
# sixteen sub-panels (sections index, demand, budget breakdown, happiness
# breakdown, production, zone mix, zone growth, district budgets, events
# summary, construction queue, service staffing, age roadmap, season, loans,
# maintenance, advisor), build catalog, district overview, pause menu, controls
# help, mod manager, save picker, the Wave 106 content browser, and the
# multiplayer recipe / road-width / building-move debug panels once in Dark,
# switches the live theme
# through Dark / Light / High contrast, and requires every surface to resolve
# to the active palette (or to be an unchanged pure Dark capture, which is
# printed as a follow-up), every text/surface pair to clear WCAG AA, and every
# resolved surface to differ across the three modes.
#
# Imports once (with the usual single retry for a clean worktree), then runs
# `godot/theme_matrix_smoke.tscn` twice under isolated XDG directories. Both
# runs must print the same deterministic markers:
#
#   THEME_MATRIX status=ok modes=3 surfaces=30 checks=<n> contrast=1
#
# Captured (build-time-colour) surfaces, when any, are printed separately as
# `THEME_MATRIX_CAPTURED` lines for the PR follow-up list. No display or human
# input is required.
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

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^THEME_MATRIX status=ok modes=3 surfaces=[0-9]+ checks=[0-9]+ contrast=1$'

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
		timeout 120s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
			res://theme_matrix_smoke.tscn 2>&1
	)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Theme matrix smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi

	grep '^THEME_MATRIX' <<<"$output" || true
}

MARKERS_A="$(run_once first "$SMOKE_DIR/first")"
MARKERS_B="$(run_once second "$SMOKE_DIR/second")"

STATUS_LINE="$(grep '^THEME_MATRIX status=' <<<"$MARKERS_A" | tail -1 || true)"
if [[ -z "$STATUS_LINE" ]]; then
	echo "Theme matrix smoke failed: no THEME_MATRIX status marker" >&2
	exit 1
fi
if [[ ! "$STATUS_LINE" =~ $CONTRACT ]]; then
	echo "Theme matrix smoke contract mismatch: $STATUS_LINE" >&2
	exit 1
fi
if [[ "$MARKERS_A" != "$MARKERS_B" ]]; then
	echo "Theme matrix smoke is not deterministic: the two isolated runs differ" >&2
	diff <(printf '%s\n' "$MARKERS_A") <(printf '%s\n' "$MARKERS_B") >&2 || true
	exit 1
fi

printf '%s\n' "$STATUS_LINE"
grep '^THEME_MATRIX_CAPTURED' <<<"$MARKERS_A" || true
echo "THEME_MATRIX_SMOKE status=ok"
