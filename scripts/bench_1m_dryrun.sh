#!/usr/bin/env bash
# Deterministic, display-free dry run of the docs/68 1M gate pipeline.
#
# It proves the *non-render* pipeline is wired end to end:
#
#   cohort_1m -> save_1m -> streaming_scale
#     -> assemble_gate_result.sh -> check_metropolis_gate.py
#
# Every harness report is a real recorded JSON for a bounded scene, the
# assembler consumes all three, and the assembled late_metropolis_v1 file is
# asserted to be `status=insufficient` with every render field null. The
# evaluator is then run and must report `status=insufficient` with `failed=0`
# (exit 2, the documented "insufficient data" code).
#
# What this is not:
#   * it does not render, own a GPU, or need a display/Godot;
#   * it never invents FPS, frame-time, VRAM, draw-call, or triangle values;
#   * it never writes under benchmarks/results/ and produces no gate result;
#   * it does not run C1/C2 and does not replace the §10.2 sign-off.
#
# No gate-scale run is performed. The two harnesses whose smoke paths print a
# marker line but no JSON are invoked on their JSON path at smoke-scene limits:
# cohort_1m at 1,000 cohorts / 60 ticks / 1 run (the `--smoke` scene shape) and
# streaming_scale at 25,000 buildings (the `--smoke` building count). save_1m
# has a JSON-emitting `--smoke` path and is used directly.
#
# Usage:
#   ./scripts/bench_1m_dryrun.sh [--out DIR] [--keep] [--verbose]
#
#   --out DIR   write artifacts to DIR (implies --keep; never benchmarks/results/)
#   --keep      keep the default temporary directory
#   --verbose   stream each child's captured stderr
#
# On success the only stdout line is:
#   ONE_M_DRYRUN status=ok steps=4 render_inputs=0 render_gate=0
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CARGO="${CARGO:-cargo}"

OUT=""
KEEP=0
VERBOSE=0
STEPS=0
START_MS="$(date +%s%3N)"

usage() {
	sed -n '3,31p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
	case "$1" in
	--out)
		[[ $# -ge 2 ]] || {
			echo "bench_1m_dryrun: --out needs a directory" >&2
			exit 2
		}
		OUT="$2"
		KEEP=1
		shift 2
		;;
	--keep)
		KEEP=1
		shift
		;;
	--verbose)
		VERBOSE=1
		shift
		;;
	--help | -h)
		usage
		exit 0
		;;
	*)
		echo "bench_1m_dryrun: unknown argument: $1" >&2
		exit 2
		;;
	esac
done

if [[ -z "$OUT" ]]; then
	OUT="$(mktemp -d "${TMPDIR:-/tmp}/1m_dryrun.XXXXXX")"
else
	mkdir -p "$OUT"
	OUT="$(cd "$OUT" && pwd)"
fi
OUT="${OUT%/}"

# The dry run must never look like gate evidence.
case "$OUT" in
"$ROOT"/benchmarks/results/* | "$ROOT"/benchmarks/results)
	echo "bench_1m_dryrun: refusing to write under benchmarks/results/ ($OUT)" >&2
	exit 2
	;;
esac

cleanup() {
	if [[ "$KEEP" -eq 0 ]]; then
		rm -rf "$OUT"
	fi
}
trap cleanup EXIT

COHORT="$OUT/cohort_1m.json"
SAVE="$OUT/save_1m.json"
STREAMING="$OUT/streaming_scale.json"
ASSEMBLED="$OUT/late_metropolis_v1.json"

note() { printf '1m_dryrun: %s\n' "$*" >&2; }

# run_step NAME EXPECTED_JSON_CMD... captures stdout into NAME.json and stderr
# into NAME.log, so a failure is diagnosable without flooding the default run.
run_step() {
	local name="$1"
	local target="$2"
	shift 2
	local log="$OUT/$name.log"
	local begin
	begin="$(date +%s%3N)"
	note "step $((STEPS + 1)): $name"
	if ! "$@" >"$target" 2>"$log"; then
		echo "bench_1m_dryrun: $name failed (see $log)" >&2
		tail -n 40 "$log" >&2 || true
		exit 1
	fi
	STEPS=$((STEPS + 1))
	if [[ "$VERBOSE" -eq 1 ]]; then
		cat "$log" >&2
	fi
	note "step $STEPS: $name ok ($(($(date +%s%3N) - begin)) ms) -> $target"
}

run_step cohort "$COHORT" \
	"$CARGO" run --release -p townsmith-bench --bin cohort_1m -- \
	--cohorts 1000 --ticks 60 --runs 1

run_step save "$SAVE" \
	"$CARGO" run --release -p townsmith-bench --bin save_1m -- --smoke

run_step streaming "$STREAMING" \
	"$CARGO" run --release -p townsmith-bench --bin streaming_scale -- \
	--buildings 25000

run_step assemble "$OUT/assemble.log" \
	bash "$ROOT/scripts/assemble_gate_result.sh" \
	--cohort "$COHORT" --save "$SAVE" --streaming "$STREAMING" \
	--out "$ASSEMBLED"

# The assembler writes its marker to stdout; keep it next to the artifact.
if [[ -s "$OUT/assemble.log" ]]; then
	mv "$OUT/assemble.log" "$OUT/assemble.marker"
else
	echo "bench_1m_dryrun: assembler printed no marker" >&2
	exit 1
fi

# Structural assertions: real inputs in, honest insufficiency out, and no
# render number anywhere in the artifact.
python3 - "$ASSEMBLED" "$OUT" <<'PY'
import json
import sys

path, out_dir = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as handle:
    doc = json.load(handle)

RENDER_FIELDS = (
    "fps_avg",
    "fps_1pct_low",
    "fps_low_0_1pct",
    "frame_ms_p95",
    "frame_ms_p99",
    "frame_ms_p99_9",
    "frame_ms_max",
    "hitches_50ms",
    "hitches_250ms",
    "draw_calls",
    "triangles",
    "vram_mb_peak",
    "rss_mb_peak",
    "vbus_mb_peak",
    "dropped_chunks",
    "overhead_pct",
    "run_spread_pct",
)

problems = []
if doc.get("scene") != "late_metropolis_v1":
    problems.append(f"scene={doc.get('scene')!r}")
if doc.get("status") != "insufficient":
    problems.append(f"status={doc.get('status')!r} (expected insufficient)")

invented = [name for name in RENDER_FIELDS if doc.get(name) is not None]
if invented:
    problems.append(f"render fields are not null: {invented}")

inputs = doc.get("provenance", {}).get("inputs", {})
for role, scene in (
    ("cohort", "cohort_1m_v1"),
    ("save", "save_1m"),
    ("streaming", "streaming_scale"),
):
    entry = inputs.get(role)
    if not isinstance(entry, dict):
        problems.append(f"provenance.inputs.{role} missing")
        continue
    if entry.get("scene") != scene:
        problems.append(f"provenance.inputs.{role}.scene={entry.get('scene')!r}")
if "render" in inputs:
    problems.append("provenance.inputs.render is present; the dry run passes no render")

# Data must actually flow from the harness reports, not just the provenance.
if doc.get("cohort_tick_ms_p99") is None:
    problems.append("cohort_tick_ms_p99 did not flow from cohort_1m")
if doc.get("save_size_mb") is None:
    problems.append("save_size_mb did not flow from save_1m")
if not doc.get("missing"):
    problems.append("missing list is empty; render evidence is still absent")

if problems:
    for problem in problems:
        print(f"ONE_M_DRYRUN_ASSERT_FAIL {problem}", file=sys.stderr)
    raise SystemExit(1)

print(
    "ONE_M_DRYRUN_ASSERT scene=late_metropolis_v1 status=insufficient "
    f"render_fields_null={len(RENDER_FIELDS)} "
    f"inputs={','.join(sorted(inputs))} "
    f"missing={len(doc['missing'])}",
    file=sys.stderr,
)
PY

# Evaluator: documented exit 2 = insufficient data. Any other code (0 pass,
# 1 fail) means the dry run is not exercising the honest path.
set +e
python3 "$ROOT/scripts/check_metropolis_gate.py" --result "$ASSEMBLED" \
	>"$OUT/gate_check.txt" 2>&1
GATE_CODE=$?
set -e

if [[ "$GATE_CODE" -ne 2 ]]; then
	echo "bench_1m_dryrun: evaluator exit=$GATE_CODE (expected 2 = insufficient)" >&2
	tail -n 40 "$OUT/gate_check.txt" >&2 || true
	exit 1
fi
if ! grep -q '^METROPOLIS_GATE status=insufficient ' "$OUT/gate_check.txt"; then
	echo "bench_1m_dryrun: evaluator did not report status=insufficient" >&2
	tail -n 40 "$OUT/gate_check.txt" >&2
	exit 1
fi
if ! grep -q '^METROPOLIS_GATE status=insufficient .* failed=0 ' "$OUT/gate_check.txt"; then
	echo "bench_1m_dryrun: evaluator failed a check; this is not a dry run" >&2
	tail -n 40 "$OUT/gate_check.txt" >&2
	exit 1
fi

note "evaluator exit=2 status=insufficient failed=0 (documented; not a gate pass)"
note "artifacts: $OUT"

ELAPSED_MS=$(($(date +%s%3N) - START_MS))
printf 'ONE_M_DRYRUN status=ok steps=%d render_inputs=0 render_gate=0\n' "$STEPS"
note "elapsed ${ELAPSED_MS} ms"
