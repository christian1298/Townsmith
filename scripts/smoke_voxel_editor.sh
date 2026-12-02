#!/usr/bin/env bash
# Headless smoke for the standalone in-engine voxel editor panel.
#
# Runs `godot/voxel_editor.tscn --smoke` twice. The smoke rejects a missing
# placement with `blueprint.edit_unknown`, places a deterministic fixture
# blueprint through the bridge, applies one 1-voxel add (revision 0 -> 1) plus a
# second two-cell add (revision 2), then undoes that add as a removal batch and
# asserts the add-only undo rules. It then audits the screen-reader contract and
# prints exactly one `VOXEL_EDITOR_A11Y` marker (`status=ok checks=24`) plus
# exactly one `VOXEL_EDITOR_SMOKE` marker; the latter reports the undone add
# batch's revision (2). Both markers are pinned, the two markers must be
# identical, and the captured logs must diff clean. No display or human input
# is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# The scene is standalone but the project loads the GDExtension. Build it only
# when missing so a clean worktree can run the smoke.
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

run_editor() {
	local log="$1"
	local marker_file="$2"
	local output
	local godot_status
	set +e
	output="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://voxel_editor.tscn -- --smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Voxel editor smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^VOXEL_EDITOR_SMOKE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Voxel editor smoke failed: no VOXEL_EDITOR_SMOKE marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^VOXEL_EDITOR_SMOKE status=' <<<"$output")" -ne 1 ]]; then
		echo "Voxel editor smoke failed: marker must appear exactly once" >&2
		exit 1
	fi
	if [[ "$marker" != "VOXEL_EDITOR_SMOKE status=ok revision=2 code=ok undone=1" ]]; then
		echo "Voxel editor smoke contract mismatch: $marker" >&2
		exit 1
	fi

	local a11y_marker
	a11y_marker="$(grep '^VOXEL_EDITOR_A11Y ' <<<"$output" | tail -1 || true)"
	if [[ -z "$a11y_marker" ]]; then
		echo "Voxel editor smoke failed: no VOXEL_EDITOR_A11Y marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^VOXEL_EDITOR_A11Y ' <<<"$output")" -ne 1 ]]; then
		echo "Voxel editor smoke failed: a11y marker must appear exactly once" >&2
		exit 1
	fi
	if [[ "$a11y_marker" != "VOXEL_EDITOR_A11Y status=ok checks=24" ]]; then
		echo "Voxel editor a11y contract mismatch: $a11y_marker" >&2
		exit 1
	fi

	grep '^VOXEL_EDITOR' <<<"$output" >"$log" || true
	printf '%s\n' "$marker" >"$marker_file"
}

run_editor "$SMOKE_DIR/first.txt" "$SMOKE_DIR/first.marker"
run_editor "$SMOKE_DIR/second.txt" "$SMOKE_DIR/second.marker"
FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"

if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Voxel editor smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

REVISION="$(sed -E 's/.*revision=([0-9]+).*/\1/' "$SMOKE_DIR/first.marker")"

if ! diff -u "$SMOKE_DIR/first.txt" "$SMOKE_DIR/second.txt"; then
	echo "Voxel editor smoke failed: deterministic marker lines differ" >&2
	exit 1
fi

echo "VOXEL_EDITOR_SMOKE status=ok runs=2 revision=${REVISION} code=ok undone=1"
