#!/usr/bin/env bash
# Editor remesh atlas smoke (docs/15): run the bench in --smoke mode with the
# texture-array layer (UV2) phase enabled and assert the marker shape.
#
# Prints: EDITOR_REMESH_ATLAS_SMOKE status=ok mode=1 uv2=1 delta=<pct>
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMPDIR="${TMPDIR:-/media/Y/tmp}"
export TMPDIR
OUTPUT="$(cargo run -q --release --manifest-path "$ROOT/Cargo.toml" -p townsmith-bench \
	--bin editor_remesh -- --smoke --atlas-uv2 2>&1)"
printf '%s\n' "$OUTPUT" | grep '^EDITOR_REMESH' || true

FULL="$(grep '^EDITOR_REMESH_ATLAS mode=full ' <<<"$OUTPUT" | tail -1 || true)"
CHUNK="$(grep '^EDITOR_REMESH_ATLAS mode=chunk ' <<<"$OUTPUT" | tail -1 || true)"
PATTERN='^EDITOR_REMESH_ATLAS mode=(full|chunk) baseline_ms=[0-9.]+ atlas_ms=[0-9.]+ delta_pct=-?[0-9.]+ combined_ms=[0-9.]+ assign_us=[0-9.]+ vertices=[1-9][0-9]* uv2=1 layer_misses=[0-9]+ layers_checksum=[0-9a-f]{16}$'
for LINE in "$FULL" "$CHUNK"; do
	if [[ ! "$LINE" =~ $PATTERN ]]; then
		echo "Editor remesh atlas contract mismatch: ${LINE:-no marker}" >&2
		exit 1
	fi
done

BASELINE="$(sed -n 's/^.*"full_ms_median":\([0-9.]*\).*$/\1/p' <<<"$OUTPUT" | tail -1)"
[[ -n "$BASELINE" ]] || {
	echo "Editor remesh baseline JSON line missing full_ms_median" >&2
	exit 1
}
DELTA="$(sed -n 's/^.*delta_pct=\([0-9.-]*\).*$/\1/p' <<<"$FULL")"
[[ -n "$DELTA" ]] || {
	echo "Editor remesh atlas full line missing delta_pct" >&2
	exit 1
}
echo "EDITOR_REMESH_ATLAS_SMOKE status=ok mode=1 uv2=1 delta=${DELTA}"
