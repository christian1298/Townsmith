#!/usr/bin/env bash
# Headless terrain chunk-cell border smoke.
#
# Runs `terrain_chunk_cells_smoke.gd` twice with no display and requires both
# markers to match, including the checksum. The smoke pins near/far border
# edits in chunk (0,0), an empty four-neighbour ring, floor-division mapping
# of a distant edit, and the streamer's `chunk_cell_count()` agreement.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
LIB="$ROOT/godot/bin/libtownsmith_core.so"

if [[ ! -f "$LIB" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

MARKER_RE='^TERRAIN_CHUNK_CELLS status=ok near=2 far=1 cells=256 checksum=[0-9a-f]{8}$'
declare -a MARKERS

for run in 1 2; do
	set +e
	OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		-s res://terrain_chunk_cells_smoke.gd 2>&1)"
	GODOT_STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT" >"$OUT/run_$run.log"
	if [[ $GODOT_STATUS -ne 0 ]]; then
		cat "$OUT/run_$run.log"
		echo "Terrain chunk cells smoke failed: Godot run $run exited with status $GODOT_STATUS" >&2
		exit 1
	fi
	MARKER="$(grep -E "$MARKER_RE" "$OUT/run_$run.log" | tail -1 || true)"
	if [[ -z "$MARKER" ]]; then
		cat "$OUT/run_$run.log"
		echo "Terrain chunk cells smoke failed: run $run printed no matching marker" >&2
		exit 1
	fi
	MARKERS+=("$MARKER")
done

cat "$OUT/run_1.log"

if [[ "${MARKERS[0]}" != "${MARKERS[1]}" ]]; then
	echo "Terrain chunk cells smoke failed: markers differ across runs" >&2
	echo "  run 1: ${MARKERS[0]}" >&2
	echo "  run 2: ${MARKERS[1]}" >&2
	exit 1
fi

CHECKSUM="${MARKERS[0]##*checksum=}"
echo "TERRAIN_CHUNK_CELLS_SMOKE status=ok runs=2 checksum=$CHECKSUM"
