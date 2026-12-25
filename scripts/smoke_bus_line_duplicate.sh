#!/usr/bin/env bash
# Headless contract for duplicating committed bus lines from the in-game editor
# (docs/02, docs/56, docs/101 follow-up).
#
# Boots the real `world_placement.tscn` inside `bus_line_duplicate_smoke.tscn`,
# drives Cancel-first confirmation, Esc/B/Enter-cancel/pad cancel without
# mutation, confirmed bridge duplication with a single authoritative 5000
# charge and copied stops/service/name, repeated unique naming and 48-char
# truncation, list/selection/focus/cache/overlay refresh, save/load
# determinism, stale/unknown/invalid/read-only/photo/cap/funds/bridge refusals,
# EN/DE parity, bounded a11y/pseudo, and reduced motion.
#
# Success:
#   BUS_LINE_DUPLICATE status=ok checks=<n> cancel=1 confirm=1 copy=1 name=1 charge=1 refresh=1 refuse=1 focus=1 pad=1 save=1 i18n=1 motion=1
#   BUS_LINE_DUPLICATE_SMOKE status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

CONTRACT='^BUS_LINE_DUPLICATE status=ok checks=[0-9]+ cancel=1 confirm=1 copy=1 name=1 charge=1 refresh=1 refuse=1 focus=1 pad=1 save=1 i18n=1 motion=1$'

run_bus() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 240s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://bus_line_duplicate_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Bus line duplicate smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Bus line duplicate smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fq 'BUS_LINE_DUPLICATE_SMOKE status=ok' <<<"$output"; then
		echo "Bus line duplicate smoke failed: no BUS_LINE_DUPLICATE_SMOKE status=ok" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^BUS_LINE_DUPLICATE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Bus line duplicate smoke failed: no BUS_LINE_DUPLICATE status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Bus line duplicate smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_bus "$XDG_DATA_HOME/first.marker"
run_bus "$XDG_DATA_HOME/second.marker"

FIRST_MARKER="$(cat "$XDG_DATA_HOME/first.marker")"
SECOND_MARKER="$(cat "$XDG_DATA_HOME/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Bus line duplicate smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "BUS_LINE_DUPLICATE_SMOKE OK ${FIRST_MARKER#BUS_LINE_DUPLICATE }"
