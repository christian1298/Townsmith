#!/usr/bin/env bash
# Headless next-steps guide contract (docs/100, docs/101, docs/102).
#
# Boots the real world scene, completes the eight first-hour rows, opens the
# opt-in Next steps page, drives each of the five newer-tool Show me actions
# and real state changes (services overlay, building upgrade, one-way road,
# terrain edit, bus line), then checks persistence, Reset, manual tick, pad
# focus, a11y bounds, and EN/DE copy.
#
# Success:
#   TUTORIAL_TOOLS status=ok checks=<n> steps=5 show_me=1 done=1 persist=1 reset=1 pad=1 i18n=1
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

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

CONTRACT='^TUTORIAL_TOOLS status=ok checks=[0-9]+ steps=5 show_me=1 done=1 persist=1 reset=1 pad=1 i18n=1$'

run_tools() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://tutorial_tools_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Tutorial tools smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Tutorial tools smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^TUTORIAL_TOOLS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Tutorial tools smoke failed: no TUTORIAL_TOOLS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Tutorial tools smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_tools "$XDG_DATA_HOME/first.marker"
run_tools "$XDG_DATA_HOME/second.marker"

FIRST_MARKER="$(cat "$XDG_DATA_HOME/first.marker")"
SECOND_MARKER="$(cat "$XDG_DATA_HOME/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Tutorial tools smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

printf '%s\n' "$FIRST_MARKER"
echo "TUTORIAL_TOOLS_SMOKE status=ok"
