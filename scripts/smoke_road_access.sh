#!/usr/bin/env bash
# Headless contract for the F7 road-access diagnostics metric (docs/100 B-100).
#
# Boots the real world scene in an isolated run, drives F7 -> Shift+F7 to the
# Road access metric, and verifies empty/no-road/connected/isolated classes,
# pooled marker + road layers, legend/a11y counts, read-only checksums, pad
# cycl/toggle, photo hiding, and EN/DE copy. Prints:
#
#   ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1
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
# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^ROAD_ACCESS status=ok checks=[0-9]+ connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1$'

run_overlay() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://road_access_smoke.tscn -- --road-access-smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Road access smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Road access smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^ROAD_ACCESS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Road access smoke failed: no ROAD_ACCESS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Road access contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_overlay "$SMOKE_DIR/first.marker"
run_overlay "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Road access smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Road access smoke failed: locale table is not green" >&2
	exit 1
fi

echo "ROAD_ACCESS_SMOKE OK ${FIRST_MARKER#ROAD_ACCESS }"
