#!/usr/bin/env bash
# Run the frame probe and compare it against a recorded baseline.
#
#   ./scripts/frame_gate.sh --baseline benchmarks/results/frame_probe/late_rtx3060.json \
#       --route benchmarks/routes/phase0_city_late.json --runs 3 --seconds 60
#
#   ./scripts/frame_gate.sh --baseline base.json --reuse candidate.json
#
# The probe needs real target hardware and a display; this wrapper adds no
# measurement of its own. `--reuse` exists so a recorded candidate can be
# compared without re-running the probe.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASELINE=""
CANDIDATE=""
ROUTE="$ROOT/benchmarks/routes/phase0_city_late.json"
RUNS=3
SECONDS_TO_RUN=60
TOLERANCE=5
ALLOW_HEADLESS=0
PASSTHROUGH=()

usage() {
	cat <<'USAGE'
Usage: scripts/frame_gate.sh --baseline <report.json> [options]

  --baseline <path>     Recorded frame-probe report (required)
  --reuse <path>        Compare this candidate instead of running the probe
  --route <path>        Route for a fresh probe (default: phase0_city_late)
  --runs <n>            Probe runs (default: 3)
  --seconds <n>         Measured seconds per run (default: 60)
  --tolerance <pct>     Allowed FPS drop / p95 rise (default: 5)
  --allow-headless      Permit headless reports (CI shape checks only)
  --self-test           Run the comparator self-test and exit
  -h, --help            Show this help
USAGE
}

fail() {
	echo "frame_gate: $*" >&2
	exit 2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--baseline) BASELINE="${2:-}"; shift 2 ;;
		--reuse) CANDIDATE="${2:-}"; shift 2 ;;
		--route) ROUTE="${2:-}"; shift 2 ;;
		--runs) RUNS="${2:-}"; shift 2 ;;
		--seconds) SECONDS_TO_RUN="${2:-}"; shift 2 ;;
		--tolerance) TOLERANCE="${2:-}"; shift 2 ;;
		--allow-headless) ALLOW_HEADLESS=1; shift ;;
		--self-test) python3 "$ROOT/scripts/frame_compare.py" --self-test; exit $? ;;
		-h|--help) usage; exit 0 ;;
		*) fail "unknown argument: $1" ;;
	esac
done

[[ -n "$BASELINE" ]] || { usage >&2; fail "--baseline is required"; }
[[ -f "$BASELINE" ]] || fail "baseline not found: $BASELINE"

if [[ -z "$CANDIDATE" ]]; then
	command -v "${GODOT:-godot}" >/dev/null 2>&1 || fail "Godot not found (set GODOT)"
	TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/frame-gate.XXXXXX")"
	trap 'rm -rf "$TMP_DIR"' EXIT
	CANDIDATE="$TMP_DIR/candidate.json"
	echo "FRAME_GATE probe route=$(basename "$ROUTE") runs=$RUNS seconds=$SECONDS_TO_RUN" >&2
	"$ROOT/scripts/frame_probe.sh" \
		--route "$ROUTE" --runs "$RUNS" --seconds "$SECONDS_TO_RUN" \
		--out "$CANDIDATE" "${PASSTHROUGH[@]}"
fi
[[ -f "$CANDIDATE" ]] || fail "candidate not found: $CANDIDATE"

ARGS=(--baseline "$BASELINE" --candidate "$CANDIDATE" --tolerance "$TOLERANCE")
[[ "$ALLOW_HEADLESS" == "1" ]] && ARGS+=(--allow-headless)

set +e
OUTPUT="$(python3 "$ROOT/scripts/frame_compare.py" "${ARGS[@]}")"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $STATUS -ne 0 ]]; then
	exit "$STATUS"
fi
echo "FRAME_GATE status=ok baseline=$BASELINE candidate=$CANDIDATE"
