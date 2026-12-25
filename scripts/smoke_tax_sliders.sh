#!/usr/bin/env bash
# Headless smoke for the district per-zone tax-rate rows.
#
# Runs `godot/tax_sliders_smoke.tscn` twice. Each run creates a policy through
# the real editor form, edits and confirms the residential, commercial, and
# industrial rates, proves pending values do not persist before Confirm and
# that Cancel restores, clamps a hand-edited 999%, steps a row with the pad,
# checks the live projection, and round-trips the values through a world save.
# The script requires the exact flag marker and identical output on both runs.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

run_smoke() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://tax_sliders_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Tax sliders smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^TAX_SLIDERS ' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Tax sliders smoke failed: no TAX_SLIDERS marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ ^TAX_SLIDERS\ status=ok\ checks=[0-9]+\ res=1\ com=1\ ind=1\ clamp=1\ cancel=1\ persist=1\ projection=1\ pad=1$ ]]; then
		echo "Tax sliders smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_smoke "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.marker"
FIRST="$(cat "$SMOKE_DIR/first.marker")"
SECOND="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST" != "$SECOND" ]]; then
	echo "Tax sliders smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST" >&2
	echo "  second: $SECOND" >&2
	exit 1
fi

echo "TAX_SLIDERS_SMOKE OK ${FIRST#TAX_SLIDERS }"
