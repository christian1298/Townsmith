#!/usr/bin/env bash
# Deterministic headless text-input/hotkey isolation audit (docs/100 B-326,
# docs/101, docs/102).
#
# Boots the real world scene and each remaining standalone player surface,
# focuses every audited LineEdit/TextEdit (world dashboard/modal fields,
# loans repay amount, settlement rename, bus-line editor, pause menu, Save As,
# plus chat draft, main-menu settings/slot search/slot rename/profile fields,
# mod-manager search, policy-editor fields, district-panel seed, settlement
# editor/screen fields, blueprint-browser root/filter, playtest-capture fields
# and notes TextEdit, voxel-editor placement, editor metadata fields and
# editor-help filter), injects real InputEventKey presses for every colliding
# world letter, Shift/unicode events, Ctrl editing/world chords, F-keys,
# caret/Home/End/Backspace/Delete, Enter, Escape and Tab, and verifies field
# text/caret/focus, no command/overlay/placement/camera/rotation/store
# mutation, polled camera blocking, and that normal unfocused F1/Ctrl+F/Ctrl+B/
# Escape hotkeys still work.
#
# Runs twice under isolated XDG directories; both runs must emit the exact
# same marker/checksum:
#
#   INPUT_ISOLATION status=ok checks=<n> fields=<n> letters=1 chords=1 caret=1 enter=1 escape=1 tab=1 camera=1 unfocused=1 readonly=1 checksum=<8 hex>
#   INPUT_ISOLATION_SMOKE status=ok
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

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^INPUT_ISOLATION status=ok checks=[0-9]+ fields=[0-9]+ letters=1 chords=1 caret=1 enter=1 escape=1 tab=1 camera=1 unfocused=1 readonly=1 checksum=[0-9a-f]{8}$'

run_once() {
	local label="$1"
	local home="$2"
	local output status marker
	mkdir -p "$home/data" "$home/config" "$home/cache"
	set +e
	output="$(
		XDG_DATA_HOME="$home/data" \
		XDG_CONFIG_HOME="$home/config" \
		XDG_CACHE_HOME="$home/cache" \
		timeout 180s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
			res://input_isolation_smoke.tscn 2>&1
	)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Input isolation smoke failed ($label): Godot exited with status $status" >&2
		exit 1
	fi
	marker="$(grep '^INPUT_ISOLATION status=' <<<"$output" | tail -1 || true)"
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Input isolation contract mismatch ($label): ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s' "$marker"
}

MARKER_A="$(run_once first "$SMOKE_DIR/first")"
MARKER_B="$(run_once second "$SMOKE_DIR/second")"

if [[ "$MARKER_A" != "$MARKER_B" ]]; then
	echo "Input isolation run mismatch:" >&2
	echo "  first:  $MARKER_A" >&2
	echo "  second: $MARKER_B" >&2
	exit 1
fi
printf '%s\n' "$MARKER_A"
echo "INPUT_ISOLATION_SMOKE status=ok"
