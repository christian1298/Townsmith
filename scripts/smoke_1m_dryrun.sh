#!/usr/bin/env bash
# Smoke test for scripts/bench_1m_dryrun.sh.
#
# Runs the dry run on a throwaway temp directory and asserts the exact success
# marker. It needs no display, no Godot, and writes nothing under
# benchmarks/results/; it is not a gate result.
#
# Usage:
#   ./scripts/smoke_1m_dryrun.sh [--verbose]
#
# On success the only stdout line is:
#   ONE_M_DRYRUN_SMOKE status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

OUTPUT="$("$ROOT/scripts/bench_1m_dryrun.sh" "$@")"

MARKER_RE='^ONE_M_DRYRUN status=ok steps=[0-9]+ render_inputs=0 render_gate=0$'
if ! printf '%s\n' "$OUTPUT" | grep -Eq "$MARKER_RE"; then
	echo "smoke_1m_dryrun: missing marker $MARKER_RE" >&2
	printf '%s\n' "$OUTPUT" >&2
	exit 1
fi

COUNT="$(printf '%s\n' "$OUTPUT" | grep -Ec "$MARKER_RE")"
if [[ "$COUNT" -ne 1 ]]; then
	echo "smoke_1m_dryrun: expected exactly one marker, got $COUNT" >&2
	printf '%s\n' "$OUTPUT" >&2
	exit 1
fi

if grep -Evq "$MARKER_RE" <<<"$OUTPUT"; then
	echo "smoke_1m_dryrun: unexpected stdout" >&2
	printf '%s\n' "$OUTPUT" >&2
	exit 1
fi

echo "ONE_M_DRYRUN_SMOKE status=ok"
