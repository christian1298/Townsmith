#!/usr/bin/env bash
# Headless contract for the read-only corner minimap (M) and its zoom/pan view.
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the fixture scene twice headless, and requires the same
# markers both times. The static EN/DE table check runs here too, so the new
# minimap keys cannot land in only one locale.
#
# Success:
#   MINIMAP status=ok checks=<n> roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1
#   MINIMAP_VIEW status=ok checks=<n> zoom=1 clamp=1 pan=1 reset=1 layers=1 pad=1
#   MINIMAP_RECENTRE status=ok checks=<n> click=1 clamp=1 outside=0 readonly=1 pad=1 i18n=1
#   MINIMAP_ROTATION status=ok checks=<n> rot90=1 rot180=1 rot270=1 span=1 readonly=1
#   MINIMAP_SMOKE status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^MINIMAP status=ok checks=[0-9]+ roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1$'
VIEW_CONTRACT='^MINIMAP_VIEW status=ok checks=[0-9]+ zoom=1 clamp=1 pan=1 reset=1 layers=1 pad=1$'
RECENTRE_CONTRACT='^MINIMAP_RECENTRE status=ok checks=[0-9]+ click=1 clamp=1 outside=0 readonly=1 pad=1 i18n=1$'
ROTATION_CONTRACT='^MINIMAP_ROTATION status=ok checks=[0-9]+ rot90=1 rot180=1 rot270=1 span=1 readonly=1$'

run_minimap() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://minimap_smoke.tscn -- --minimap-smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Minimap smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Minimap smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fq 'MINIMAP_SMOKE status=ok' <<<"$output"; then
		echo "Minimap smoke failed: no MINIMAP_SMOKE status=ok" >&2
		exit 1
	fi

	local marker view_marker recentre_marker rotation_marker
	marker="$(grep '^MINIMAP status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Minimap smoke failed: no MINIMAP status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Minimap smoke contract mismatch: $marker" >&2
		exit 1
	fi
	view_marker="$(grep '^MINIMAP_VIEW status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$view_marker" ]]; then
		echo "Minimap smoke failed: no MINIMAP_VIEW status marker" >&2
		exit 1
	fi
	if [[ ! "$view_marker" =~ $VIEW_CONTRACT ]]; then
		echo "Minimap view contract mismatch: $view_marker" >&2
		exit 1
	fi
	recentre_marker="$(grep '^MINIMAP_RECENTRE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$recentre_marker" ]]; then
		echo "Minimap smoke failed: no MINIMAP_RECENTRE status marker" >&2
		exit 1
	fi
	if [[ ! "$recentre_marker" =~ $RECENTRE_CONTRACT ]]; then
		echo "Minimap recentre contract mismatch: $recentre_marker" >&2
		exit 1
	fi
	rotation_marker="$(grep '^MINIMAP_ROTATION status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$rotation_marker" ]]; then
		echo "Minimap smoke failed: no MINIMAP_ROTATION status marker" >&2
		exit 1
	fi
	if [[ ! "$rotation_marker" =~ $ROTATION_CONTRACT ]]; then
		echo "Minimap rotation contract mismatch: $rotation_marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
	printf '%s\n' "$view_marker" >>"$log"
	printf '%s\n' "$recentre_marker" >>"$log"
	printf '%s\n' "$rotation_marker" >>"$log"
}

run_minimap "$SMOKE_DIR/first.marker"
run_minimap "$SMOKE_DIR/second.marker"

FIRST_MARKERS="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKERS="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKERS" != "$SECOND_MARKERS" ]]; then
	echo "Minimap smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKERS" >&2
	echo "  second: $SECOND_MARKERS" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Minimap smoke failed: locale table is not green" >&2
	exit 1
fi

FIRST_LINE="$(head -n 1 "$SMOKE_DIR/first.marker")"
VIEW_LINE="$(sed -n '2p' "$SMOKE_DIR/first.marker")"
RECENTRE_LINE="$(sed -n '3p' "$SMOKE_DIR/first.marker")"
ROTATION_LINE="$(sed -n '4p' "$SMOKE_DIR/first.marker")"
echo "MINIMAP_SMOKE OK ${FIRST_LINE#MINIMAP }"
echo "MINIMAP_VIEW OK ${VIEW_LINE#MINIMAP_VIEW }"
echo "MINIMAP_RECENTRE OK ${RECENTRE_LINE#MINIMAP_RECENTRE }"
echo "MINIMAP_ROTATION OK ${ROTATION_LINE#MINIMAP_ROTATION }"
