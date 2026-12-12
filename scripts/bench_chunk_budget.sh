#!/usr/bin/env bash
# Fixed chunk rebuild budget benchmark (docs/15).
#
# Flies `benchmarks/routes/chunk_budget_v1.json` over the seed-2026 Phase 0
# terrain, records one CHUNK_BUDGET marker per headless run, and writes a
# 3-run median summary to benchmarks/results/chunk_budget.json.
#
# Usage:
#   ./scripts/bench_chunk_budget.sh [--runs N] [--duration S] [--warmup S]
#                                   [--budget-ms X] [--route PATH] [--out PATH]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
RUNS="${RUNS:-3}"
DURATION="${DURATION:-24}"
WARMUP="${WARMUP:-4}"
BUDGET_MS="${BUDGET_MS:-2.0}"
ROUTE="${ROUTE:-$ROOT/benchmarks/routes/chunk_budget_v1.json}"
OUT="${OUT:-$ROOT/benchmarks/results/chunk_budget.json}"

while [[ $# -gt 0 ]]; do
	case "$1" in
		--runs) RUNS="$2"; shift 2 ;;
		--duration) DURATION="$2"; shift 2 ;;
		--warmup) WARMUP="$2"; shift 2 ;;
		--budget-ms) BUDGET_MS="$2"; shift 2 ;;
		--route) ROUTE="$2"; shift 2 ;;
		--out) OUT="$2"; shift 2 ;;
		-h|--help)
			sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			echo "bench_chunk_budget.sh: unknown argument: $1" >&2
			exit 2
			;;
	esac
done

if [[ "$ROUTE" != /* ]]; then
	ROUTE="$ROOT/$ROUTE"
fi
if [[ ! -f "$ROUTE" ]]; then
	echo "Chunk budget route not found: $ROUTE" >&2
	exit 2
fi
if ! [[ "$RUNS" =~ ^[1-9][0-9]*$ ]]; then
	echo "--runs must be a positive integer (got '$RUNS')" >&2
	exit 2
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache; retry once, as the other Godot harnesses do.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

GODOT_FLAGS=()
if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
	echo "No display detected; running headless. Rebuild apply times are CPU-side and not GPU-upload evidence." >&2
	GODOT_FLAGS+=(--headless)
fi

for run in $(seq 1 "$RUNS"); do
	OUTPUT_JSON="$TMP/run_$run.json"
	LOG="$TMP/run_$run.log"
	if timeout "$((WARMUP + DURATION + 120))s" "$GODOT_BIN" "${GODOT_FLAGS[@]}" --path "$ROOT/godot" \
		res://chunk_budget_bench.tscn -- \
		--route "$ROUTE" --output "$OUTPUT_JSON" \
		--duration "$DURATION" --warmup "$WARMUP" --budget-ms "$BUDGET_MS" \
		>"$LOG" 2>&1; then
		:
	else
		status=$?
		cat "$LOG"
		echo "Chunk budget run $run failed or timed out (exit $status)" >&2
		exit "$status"
	fi
	cat "$LOG"
	if ! grep -q '^CHUNK_BUDGET status=ok ' "$LOG"; then
		echo "Chunk budget run $run did not emit CHUNK_BUDGET status=ok" >&2
		exit 1
	fi
done

python3 - "$TMP" "$OUT" "$RUNS" "$ROUTE" "$BUDGET_MS" <<'PY'
import json
import pathlib
import statistics
import sys
from datetime import datetime, timezone

tmp = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
runs = int(sys.argv[3])
route = sys.argv[4]
budget_ms = float(sys.argv[5])
records = [json.loads((tmp / f"run_{run}.json").read_text()) for run in range(1, runs + 1)]

def med(values):
    return statistics.median(values)

rebuilds = [record["rebuild"] for record in records]
frames = [record["frame_ms"] for record in records]

result = {
    "format_version": 1,
    "suite": "chunk_budget",
    "generated_at": datetime.now(timezone.utc).isoformat(),
    "runs": runs,
    "headless": all(record.get("headless", False) for record in records),
    "route": records[0].get("route"),
    "route_path": route,
    "seed": records[0].get("seed"),
    "scene": records[0].get("scene"),
    "budget_ms": budget_ms,
    "hardware": records[0].get("hardware", {}),
    "engine": records[0].get("engine", {}),
    "results": {
        "frames": med([int(record.get("frames", 0)) for record in records]),
        "frames_with_rebuilds": med([int(item.get("frames_with_rebuilds", 0)) for item in rebuilds]),
        "rebuilt": med([int(item.get("rebuilt", 0)) for item in rebuilds]),
        "rebuilt_per_frame_mean": med([float(item.get("rebuilt_per_frame_mean", 0.0)) for item in rebuilds]),
        "rebuilt_per_frame_max": med([int(item.get("rebuilt_per_frame_max", 0)) for item in rebuilds]),
        "p50_ms": med([float(item.get("p50_ms", 0.0)) for item in rebuilds]),
        "p95_ms": med([float(item.get("p95_ms", 0.0)) for item in rebuilds]),
        "max_ms": med([float(item.get("max_ms", 0.0)) for item in rebuilds]),
        "mean_ms": med([float(item.get("mean_ms", 0.0)) for item in rebuilds]),
        "total_ms": med([float(item.get("total_ms", 0.0)) for item in rebuilds]),
        "deferred": med([int(item.get("deferred", 0)) for item in rebuilds]),
        "budget_hits": med([int(item.get("budget_hits", 0)) for item in rebuilds]),
        "queue_depth_mean": med([float(item.get("queue_depth_mean", 0.0)) for item in rebuilds]),
        "queue_depth_max": med([int(item.get("queue_depth_max", 0)) for item in rebuilds]),
        "frame_ms_p50": med([float(item.get("p50", 0.0)) for item in frames]),
        "frame_ms_p95": med([float(item.get("p95", 0.0)) for item in frames]),
        "commit_checksums": [str((record.get("streaming") or {}).get("commit_checksum", "")) for record in records],
        "commit_counts": [int((record.get("streaming") or {}).get("commit_count", 0)) for record in records],
    },
    "runs_detail": [
        {
            "index": index,
            "marker": record.get("marker"),
            "rebuild": record.get("rebuild"),
            "streaming": record.get("streaming"),
        }
        for index, record in enumerate(records, 1)
    ],
}
res = result["results"]
result["marker"] = (
    "CHUNK_BUDGET status=ok frames=%d rebuilt=%d p50=%.3f p95=%.3f max=%.3f "
    "dropped=%d budget_ms=%.3f"
    % (
        int(res["frames"]),
        int(res["rebuilt"]),
        float(res["p50_ms"]),
        float(res["p95_ms"]),
        float(res["max_ms"]),
        int(res["deferred"]),
        float(budget_ms),
    )
)
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(result, indent=2) + "\n")
print(result["marker"])
print(
    "CHUNK_BUDGET_BENCH status=ok runs=%d route=%s frames=%d rebuilt=%d "
    "p50_ms=%.3f p95_ms=%.3f max_ms=%.3f deferred=%d budget_ms=%.3f out=%s"
    % (
        runs,
        result["route"],
        int(res["frames"]),
        int(res["rebuilt"]),
        float(res["p50_ms"]),
        float(res["p95_ms"]),
        float(res["max_ms"]),
        int(res["deferred"]),
        float(budget_ms),
        out,
    )
)
PY
