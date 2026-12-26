#!/usr/bin/env bash
# Headless contract for the F7 land-value heatmap metric (docs/57 §5.1,
# docs/101 land-value follow-up).
#
# Builds the debug GDExtension when missing, imports once with the clean
# worktree retry, and runs `godot/land_value_heatmap_smoke.tscn` twice under
# isolated temp XDG_DATA_HOME directories. Requires:
#   LAND_VALUE_HEATMAP status=ok checks=<n> ramp=1 legend=1 empty=1 outlier=1 pad=1 readonly=1 i18n=1 cells=1 cache=1 fallback=1
#
# The checks cover fixed 0..3 floor/ceiling and Low/Fair/High thresholds,
# negative/missing/outlier/zero-range rows, deterministic 16 x 16 whole-metre
# per-cell `land_value_cell` sampling/order/dedupe/cap and direct bridge parity,
# cache reuse plus cadence/centre/state invalidation, honest cached-row
# fallback for unloaded/error/missing-method paths, the real bridge fixture,
# F7/Shift+F7 cycle/select/back, keyboard Esc/B, mouse/focus buttons, pad LB/RB
# and Back, empty/closed reason text, photo hiding/restoration, Reduced motion,
# EN/DE labels, bounded pseudo a11y, layout slots, and unchanged checksums and
# save bytes. Also runs the EN/DE locale table gate.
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

CONTRACT='^LAND_VALUE_HEATMAP status=ok checks=[0-9]+ ramp=1 legend=1 empty=1 outlier=1 pad=1 readonly=1 i18n=1 cells=1 cache=1 fallback=1$'

run_heatmap() {
	local data_dir="$1"
	local log="$2"
	local output
	local godot_status
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s "$GODOT_BIN" --headless \
		--path "$ROOT/godot" res://land_value_heatmap_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Land value heatmap smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Land value heatmap smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^LAND_VALUE_HEATMAP status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Land value heatmap smoke failed: no LAND_VALUE_HEATMAP status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Land value heatmap contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_heatmap "$SMOKE_DIR/data1" "$SMOKE_DIR/first.marker"
run_heatmap "$SMOKE_DIR/data2" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Land value heatmap smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Land value heatmap smoke failed: locale table is not green" >&2
	exit 1
fi

echo "LAND_VALUE_HEATMAP_SMOKE OK ${FIRST_MARKER#LAND_VALUE_HEATMAP }"
