#!/usr/bin/env bash
# Phase 0 Godot route benchmark runner.
#
# Usage:
#   ./scripts/bench_godot.sh [RUNS] [DURATION] [ROUTE]
#   ./scripts/bench_godot.sh [RUNS] [DURATION] [ROUTE] --json
#   ./scripts/bench_godot.sh --self-test
#
# RUNS (default 3) and DURATION (default 5, seconds) are positive integers.
# ROUTE defaults to benchmarks/routes/phase0_flyover.json. Environment:
#   WARMUP           warm-up seconds (default 3)
#   GODOT_TIMEOUT    per-run timeout (default WARMUP + DURATION + 120)
#   CITY_TIER        early|mid|late for phase0_city_* routes
#   VOXEL_INSTANCES  1..210 for phase0_voxel_* routes
#   BENCH_OUT_DIR    summary directory (default benchmarks/results)
#   GODOT            Godot binary (default godot)
#
# Default text mode is unchanged: it runs Godot RUNS times, writes the summary
# to $BENCH_OUT_DIR/godot_<route>_summary.json, prints the pretty summary JSON,
# then `BENCHMARK_RESULT <path>`.
#
# --json prints exactly one compact, key-sorted JSON object on stdout instead
# of the pretty summary; Godot's own output is suppressed or left on stderr:
#   {"duration":<s>,"medians":{...},"per_run":[{...}],
#    "route":"<route basename>","runs":<n>,"status":"ok"}
# `medians` holds the same aggregated metrics as the text summary's `results`
# (frame metrics, streaming counters, commit checksums/counts, and city/voxel
# timings when the route provides them). `per_run` has one entry per run, in
# order: {"chunks_loaded":...,"city":...,"results":{...},"run":<n>,
# "streaming":...,"voxel_instances":...}. No timestamps or absolute paths are
# included, so repeated runs on the same inputs are byte-identical.
#
# A failed Godot run keeps the text-mode stderr line, prints one error object
# when --json was requested, and exits with Godot's status:
#   {"code":"godot_failed","error":"<bounded>","run":<n>,"runs":<n>,
#    "status":"error"}
# Usage errors (non-numeric/zero RUNS or DURATION, missing route, extra
# positionals, duplicate --json, --json=VALUE, unknown flags) print a bounded
# message to stderr and exit 2; when an exact --json was supplied they also
# print {"code":"bench_godot.usage","error":"<bounded>","status":"error"}.
#
# --self-test runs deterministic cases against a fake GODOT in a temp directory
# (no real Godot, no writes to benchmarks/results) and prints
# `BENCH_GODOT_JSON_SELFTEST cases=<n> status=ok`.
#
# Test-only environment (used by --self-test; no effect on normal runs):
#   BENCH_GODOT_SKIP_BUILD=1  skip the extension build and headless import
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
GODOT_BIN="${GODOT:-godot}"

# --- helpers ---------------------------------------------------------------

# Collapse a diagnostic into one line and bound it.
bounded() {
	local text="$1" max="${2:-240}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > max )); then
		text="${text:0:max-3}..."
	fi
	printf '%s' "$text"
}

# One bounded error object: {"code":...,"error":...,"status":"error"}.
emit_error_json() {
	local code="$1" message="$2"
	JSON_CODE="$code" JSON_MESSAGE="$message" python3 - <<'PY'
import json, os
print(json.dumps({
    "code": os.environ["JSON_CODE"],
    "error": os.environ["JSON_MESSAGE"],
    "status": "error",
}, sort_keys=True, separators=(",", ":"), ensure_ascii=True))
PY
}

# One bounded error object for a failed Godot run.
emit_godot_error() {
	local run="$1" message="$2"
	JSON_RUN="$run" JSON_RUNS="$RUNS" JSON_MESSAGE="$message" python3 - <<'PY'
import json, os
print(json.dumps({
    "code": "godot_failed",
    "error": os.environ["JSON_MESSAGE"],
    "run": int(os.environ["JSON_RUN"]),
    "runs": int(os.environ["JSON_RUNS"]),
    "status": "error",
}, sort_keys=True, separators=(",", ":"), ensure_ascii=True))
PY
}

# --- strict CLI ------------------------------------------------------------

JSON=0
SELF_TEST=0
POSITIONAL=()

usage_error() {
	local message
	message="$(bounded "$1" 240)"
	echo "bench_godot.sh: $message" >&2
	if [[ "$JSON" -eq 1 ]]; then
		emit_error_json bench_godot.usage "$message"
	fi
	exit 2
}

for arg in "$@"; do
	case "$arg" in
		--json)
			if [[ "$JSON" -eq 1 ]]; then
				usage_error "duplicate --json"
			fi
			JSON=1
			;;
		--self-test)
			if [[ "$SELF_TEST" -eq 1 ]]; then
				usage_error "duplicate --self-test"
			fi
			SELF_TEST=1
			;;
		--json=* | --self-test=*)
			usage_error "flag does not take a value: $(bounded "$arg" 80)"
			;;
		-*)
			usage_error "unknown option: $(bounded "$arg" 80)"
			;;
		*)
			POSITIONAL+=("$arg")
			;;
	esac
done
if (( ${#POSITIONAL[@]} > 3 )); then
	usage_error "too many arguments: expected [RUNS] [DURATION] [ROUTE]"
fi

RUNS=3
DURATION=5
ROUTE="$ROOT/benchmarks/routes/phase0_flyover.json"
if (( ${#POSITIONAL[@]} > 0 )); then
	RUNS="${POSITIONAL[0]}"
fi
if (( ${#POSITIONAL[@]} > 1 )); then
	DURATION="${POSITIONAL[1]}"
fi
if (( ${#POSITIONAL[@]} > 2 )); then
	ROUTE="${POSITIONAL[2]}"
fi

# --- self-test -------------------------------------------------------------

self_test() {
	local tmp
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-bench-godot-selftest.XXXXXX")"
	SELFTEST_DIR="$tmp"
	trap 'rm -rf "${SELFTEST_DIR:-}"' EXIT

	local fake_dir="$tmp/godot-bin"
	local fake="$fake_dir/godot"
	mkdir -p "$fake_dir" "$tmp/out" "$tmp/routes"

	cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
# Deterministic fake Godot for bench_godot.sh --self-test.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
output=""
city=0
voxel=0
duration="0"
warmup="0"
route=""
while (( $# )); do
	case "$1" in
		--output) output="${2:-}"; shift 2 ;;
		--city-tier) city=1; shift 2 ;;
		--voxel-instances) voxel=1; shift 2 ;;
		--duration) duration="${2:-0}"; shift 2 ;;
		--warmup) warmup="${2:-0}"; shift 2 ;;
		--route) route="${2:-}"; shift 2 ;;
		--import) exit 0 ;;
		*) shift ;;
	esac
done
if [[ "${FAKE_GODOT_FAIL:-0}" == "1" ]]; then
	echo "fake godot: injected failure" >&2
	exit 7
fi
[[ -n "$output" ]] || { echo "fake godot: missing --output" >&2; exit 9; }
n=$(( $(cat "$here/count" 2>/dev/null || echo 0) + 1 ))
printf '%s\n' "$n" > "$here/count"
VALUE=$(( n * 10 )) OUTPUT="$output" CITY="$city" VOXEL="$voxel" \
	DURATION="$duration" WARMUP="$warmup" ROUTE="$route" python3 - <<'PY'
import json, os
value = int(os.environ["VALUE"])
record = {
    "format_version": 1,
    "suite": "godot_route",
    "scene": "phase0_city" if os.environ["CITY"] == "1" else "phase0_terrain",
    "city": {
        "tier": "early",
        "population": 1000,
        "buildings": 100,
        "bounds": [0, 0, 10, 10],
        "build_ms": float(value),
        "layout_ms": float(value + 1),
        "buffer_ms": float(value + 2),
    } if os.environ["CITY"] == "1" else None,
    "voxel_instances": {
        "count": 2,
        "extent_m": 3.2,
        "build_ms": float(value),
        "mesh_build_ms": float(value + 1),
        "buffer_ms": float(value + 2),
    } if os.environ["VOXEL"] == "1" else None,
    "chunks_loaded": value,
    "streaming": {
        "chunks_loaded": value,
        "chunks_ready": 1,
        "chunks_pending": 2,
        "chunks_requested": value * 10,
        "chunks_applied": value,
        "chunks_dropped": 0,
        "in_flight": 1,
        "queue": 1,
        "dirty": 0,
        "commit_count": value,
        "commit_checksum": "0000002a",
        "rebuild_budget_ms": 2.0,
        "rebuild": {"frames": value, "rebuilt": 1, "deferred": 0},
    },
    "route": os.path.basename(os.environ.get("ROUTE") or "phase0_flyover.json"),
    "route_path": "/absolute/path/must/not/leak.json",
    "duration_s": float(os.environ["DURATION"] or 0),
    "warmup_s": float(os.environ["WARMUP"] or 0),
    "headless": True,
    "engine": {"major": 4, "minor": 7},
    "hardware": {"cpu": "fake", "gpu": "fake"},
    "frames": 10,
    "results": {
        "fps_avg": float(value),
        "fps_low_1pct": float(value) / 2.0,
        "frametime_ms_avg": float(value + 1),
        "frametime_ms_median": float(value + 2),
        "frametime_ms_p95": float(value + 3),
        "frametime_ms_p99": float(value + 4),
        "frametime_ms_min": 1.0,
        "frametime_ms_max": 99.0,
        "hitches_16ms": value,
        "hitches_33ms": 0,
        "hitches_50ms": 0,
    },
}
with open(os.environ["OUTPUT"], "w", encoding="utf-8") as handle:
    json.dump(record, handle, indent=2)
    handle.write("\n")
PY
FAKE
	chmod +x "$fake"
	printf '{}\n' > "$tmp/routes/phase0_city_early.json"
	printf '{}\n' > "$tmp/routes/phase0_voxel_instances.json"

	local out err rc cases=0
	fail() {
		echo "BENCH_GODOT_JSON_SELFTEST status=error case=$1 expected=$2 got=$3" >&2
		exit 1
	}
	expect_rc() {
		local label="$1" want="$2" got="$3"
		[[ "$got" -eq "$want" ]] || fail "$label" "exit $want" "exit $got"
	}
	reset_fake() {
		rm -f "$fake_dir/count"
	}
	run_script() {
		rc=0
		out="$(GODOT="$fake" BENCH_OUT_DIR="$tmp/out" BENCH_GODOT_SKIP_BUILD=1 \
			GODOT_TIMEOUT= WARMUP=0 \
			CITY_TIER="${CITY_TIER_TEST:-}" VOXEL_INSTANCES="${VOXEL_TEST:-0}" \
			FAKE_GODOT_FAIL="${FAKE_GODOT_FAIL_TEST:-0}" \
			"$SELF" "$@" 2>"$tmp/err")" || rc=$?
		err="$(cat "$tmp/err")"
	}
	expect_one_line() {
		local label="$1"
		[[ -n "$out" ]] || fail "$label" "one JSON object" "empty stdout"
		[[ "$out" != *$'\n'* ]] || fail "$label" "one JSON object" "multiple lines"
	}

	# 1. Default text mode is unchanged: pretty summary plus the marker, and
	# the result file is still written.
	reset_fake
	run_script
	expect_rc text-ok-exit 0 "$rc"
	[[ "$out" == *'"suite": "phase0_godot_route"'* ]] ||
		fail text-ok-summary "pretty summary" "$out"
	[[ "$(tail -1 <<<"$out")" == BENCHMARK_RESULT\ * ]] ||
		fail text-ok-marker "BENCHMARK_RESULT last" "$out"
	[[ -f "$tmp/out/godot_phase0_summary.json" ]] ||
		fail text-ok-file "summary file written" "missing"
	cases=$((cases + 1))

	# 2. JSON with an odd run count: median of 10, 20, 30 is 20.
	reset_fake
	run_script --json
	expect_rc json-odd-exit 0 "$rc"
	expect_one_line json-odd
	python3 - "$out" "$tmp" 3 20 21 20 200 <<'PY' || fail json-odd "json contract" "$out"
import json, sys
raw, tmp, runs, fps, frametime, chunks, requested = sys.argv[1:8]
runs = int(runs)
doc = json.loads(raw)
assert raw == json.dumps(doc, sort_keys=True, separators=(",", ":"), ensure_ascii=True), "not canonical"
assert set(doc) == {"duration", "medians", "per_run", "route", "runs", "status"}, sorted(doc)
assert doc["status"] == "ok", doc["status"]
assert doc["runs"] == runs and doc["duration"] == 5, doc
assert doc["route"] == "phase0_flyover.json", doc["route"]
assert "generated_at" not in raw and tmp not in raw, "volatile field"
med = doc["medians"]
assert med["fps_avg"] == float(fps), med["fps_avg"]
assert med["frametime_ms_avg"] == float(frametime), med["frametime_ms_avg"]
assert med["hitches_16ms"] == float(chunks), med["hitches_16ms"]
assert med["chunks_loaded_median"] == float(chunks), med["chunks_loaded_median"]
assert med["chunks_requested_median"] == float(requested), med["chunks_requested_median"]
assert med["commit_checksums"] == ["0000002a"] * runs, med["commit_checksums"]
assert med["commit_counts"] == [10 * i for i in range(1, runs + 1)], med["commit_counts"]
assert med["commit_order_stable"] is True, med["commit_order_stable"]
assert len(doc["per_run"]) == runs, doc["per_run"]
assert [entry["run"] for entry in doc["per_run"]] == list(range(1, runs + 1)), doc["per_run"]
for entry in doc["per_run"]:
    assert set(entry) == {"chunks_loaded", "city", "results", "run", "streaming", "voxel_instances"}, sorted(entry)
    assert entry["city"] is None and entry["voxel_instances"] is None, entry
    assert "route_path" not in json.dumps(entry), "absolute path leaked"
PY
	cases=$((cases + 1))

	# 3. JSON with an even run count: median of 10, 20 is 15.
	reset_fake
	run_script --json 2
	expect_rc json-even-exit 0 "$rc"
	expect_one_line json-even
	python3 - "$out" 2 15 16 15 150 <<'PY' || fail json-even "json contract" "$out"
import json, sys
raw, runs, fps, frametime, chunks, requested = sys.argv[1:7]
doc = json.loads(raw)
med = doc["medians"]
assert doc["runs"] == int(runs), doc["runs"]
assert med["fps_avg"] == float(fps), med["fps_avg"]
assert med["frametime_ms_avg"] == float(frametime), med["frametime_ms_avg"]
assert med["chunks_loaded_median"] == float(chunks), med["chunks_loaded_median"]
assert med["chunks_requested_median"] == float(requested), med["chunks_requested_median"]
PY
	cases=$((cases + 1))

	# 4. The JSON object is byte-identical across repeated runs.
	reset_fake
	run_script --json
	expect_rc json-repeat-first 0 "$rc"
	local first_json="$out"
	reset_fake
	run_script --json
	expect_rc json-repeat-second 0 "$rc"
	[[ "$out" == "$first_json" ]] || fail json-repeat "identical repeated JSON" "$out"
	cases=$((cases + 1))

	# 5. City route: per-run city stats feed the city medians.
	reset_fake
	CITY_TIER_TEST=early run_script --json 2 5 "$tmp/routes/phase0_city_early.json"
	expect_rc json-city-exit 0 "$rc"
	expect_one_line json-city
	python3 - "$out" <<'PY' || fail json-city "city medians" "$out"
import json, sys
doc = json.loads(sys.argv[1])
med = doc["medians"]
assert doc["route"] == "phase0_city_early.json", doc["route"]
assert med["city_build_ms"] == 15.0, med.get("city_build_ms")
assert med["city_layout_ms"] == 16.0, med.get("city_layout_ms")
assert med["city_buffer_ms"] == 17.0, med.get("city_buffer_ms")
assert all(entry["city"] for entry in doc["per_run"]), doc["per_run"]
PY
	cases=$((cases + 1))

	# 6. Voxel route: per-run voxel stats feed the voxel medians.
	reset_fake
	VOXEL_TEST=200 run_script --json 2 5 "$tmp/routes/phase0_voxel_instances.json"
	expect_rc json-voxel-exit 0 "$rc"
	expect_one_line json-voxel
	python3 - "$out" <<'PY' || fail json-voxel "voxel medians" "$out"
import json, sys
doc = json.loads(sys.argv[1])
med = doc["medians"]
assert doc["route"] == "phase0_voxel_instances.json", doc["route"]
assert med["voxel_build_ms"] == 15.0, med.get("voxel_build_ms")
assert med["voxel_mesh_build_ms"] == 16.0, med.get("voxel_mesh_build_ms")
assert med["voxel_buffer_ms"] == 17.0, med.get("voxel_buffer_ms")
assert all(entry["voxel_instances"] for entry in doc["per_run"]), doc["per_run"]
PY
	cases=$((cases + 1))

	# 7. A non-zero Godot exit propagates in JSON mode with one error object.
	reset_fake
	FAKE_GODOT_FAIL_TEST=1 run_script --json
	expect_rc godot-failure-json-exit 7 "$rc"
	expect_one_line godot-failure-json
	python3 - "$out" <<'PY' || fail godot-failure-json "error object" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "error", doc
assert doc["code"] == "godot_failed", doc
assert doc["run"] == 1 and doc["runs"] == 3, doc
assert "Godot run 1 failed" in doc["error"], doc
assert len(doc["error"]) <= 240, doc
PY
	cases=$((cases + 1))

	# 8. The same failure keeps the existing text-mode stderr line and status.
	reset_fake
	FAKE_GODOT_FAIL_TEST=1 run_script
	expect_rc godot-failure-text-exit 7 "$rc"
	[[ -z "$out" ]] || fail godot-failure-text "empty stdout" "$out"
	[[ "$err" == *"Godot run 1 failed or timed out after 125s (exit 7)"* ]] ||
		fail godot-failure-text "existing stderr message" "$err"
	cases=$((cases + 1))

	# 9. Missing route: exit 2, bounded stderr, bounded JSON error without the
	# absolute path.
	run_script --json 1 1 "$tmp/missing_route.json"
	expect_rc missing-route-exit 2 "$rc"
	[[ "$err" == *"Benchmark route not found:"* ]] ||
		fail missing-route "route error on stderr" "$err"
	python3 - "$out" "$tmp" <<'PY' || fail missing-route "usage error object" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "error" and doc["code"] == "bench_godot.usage", doc
assert sys.argv[2] not in doc["error"], doc["error"]
assert len(doc["error"]) <= 240, doc
PY
	cases=$((cases + 1))

	# 10. Strict flags: exit 2, one bounded stderr line.
	expect_usage() {
		local label="$1"
		shift
		run_script "$@"
		expect_rc "$label" 2 "$rc"
		[[ -n "$err" ]] || fail "$label" "bounded stderr" "empty"
		(( ${#err} <= 400 )) || fail "$label" "bounded stderr" "${#err} bytes"
		[[ "$err" != *$'\n'* ]] || fail "$label" "single-line stderr" "$err"
		cases=$((cases + 1))
	}
	expect_usage args-runs-zero --json 0
	expect_usage args-runs-nonnumeric abc
	expect_usage args-duration --json 1 abc
	expect_usage args-unknown --json --bogus
	expect_usage args-extra --json 1 2 route.json extra
	expect_usage args-duplicate --json --json

	# Duplicate --json still reports one bounded error object.
	python3 - "$out" <<'PY' || fail args-duplicate "error object" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc == {"code": "bench_godot.usage", "error": "duplicate --json", "status": "error"}, doc
PY
	cases=$((cases + 1))
	expect_usage args-selftest-combo --self-test --json

	# --json=VALUE is rejected without a JSON object on stdout.
	run_script --json=1
	expect_rc args-json-value-exit 2 "$rc"
	[[ -z "$out" ]] || fail args-json-value "empty stdout" "$out"
	[[ -n "$err" ]] || fail args-json-value "usage error on stderr" "empty"
	cases=$((cases + 1))

	echo "BENCH_GODOT_JSON_SELFTEST cases=$cases status=ok"
}

if [[ "$SELF_TEST" -eq 1 ]]; then
	if [[ "$JSON" -eq 1 || ${#POSITIONAL[@]} -ne 0 ]]; then
		usage_error "--self-test cannot be combined with other arguments"
	fi
	self_test
	exit 0
fi

if ! [[ "$RUNS" =~ ^[1-9][0-9]*$ ]]; then
	usage_error "RUNS must be a positive integer (got '$(bounded "$RUNS" 40)')"
fi
if ! [[ "$DURATION" =~ ^[1-9][0-9]*$ ]]; then
	usage_error "DURATION must be a positive integer number of seconds (got '$(bounded "$DURATION" 40)')"
fi

WARMUP="${WARMUP:-3}"
GODOT_TIMEOUT="${GODOT_TIMEOUT:-$((WARMUP + DURATION + 120))}"
CITY_TIER="${CITY_TIER:-}"
VOXEL_INSTANCES="${VOXEL_INSTANCES:-0}"
ROUTE_IS_CITY=false
ROUTE_IS_VOXEL=false
case "$(basename "$ROUTE")" in
	*_city_*) ROUTE_IS_CITY=true ;;
	*_voxel_*) ROUTE_IS_VOXEL=true ;;
esac
if [[ "$ROUTE" != /* ]]; then
	ROUTE="$ROOT/$ROUTE"
fi
if [[ ! -f "$ROUTE" ]]; then
	echo "Benchmark route not found: $ROUTE" >&2
	if [[ "$JSON" -eq 1 ]]; then
		emit_error_json bench_godot.usage "benchmark route not found: $(basename "$ROUTE")"
	fi
	exit 2
fi
CITY_ARGS=()
VOXEL_ARGS=()
if [[ -n "$CITY_TIER" && -n "$VOXEL_INSTANCES" && "$VOXEL_INSTANCES" != "0" ]]; then
	echo "CITY_TIER=$CITY_TIER and VOXEL_INSTANCES=$VOXEL_INSTANCES are mutually exclusive" >&2
	exit 2
fi
if [[ -n "$CITY_TIER" ]]; then
	case "$CITY_TIER" in
		early|mid|late) ;;
		*)
			echo "CITY_TIER must be early, mid, or late (got '$CITY_TIER')" >&2
			exit 2
			;;
	esac
	if [[ "$ROUTE_IS_CITY" != true ]]; then
		echo "CITY_TIER=$CITY_TIER requires a phase0_city_*.json route" >&2
		exit 2
	fi
	if [[ "$(basename "$ROUTE")" != *_${CITY_TIER}.json ]]; then
		echo "CITY_TIER=$CITY_TIER does not match route $(basename "$ROUTE")" >&2
		exit 2
	fi
	CITY_ARGS+=(--city-tier "$CITY_TIER")
elif [[ "$ROUTE_IS_CITY" == true ]]; then
	echo "City route $(basename "$ROUTE") requires CITY_TIER=early|mid|late" >&2
	exit 2
fi
if [[ "$VOXEL_INSTANCES" == "0" || -z "$VOXEL_INSTANCES" ]]; then
	VOXEL_INSTANCES=""
elif ! [[ "$VOXEL_INSTANCES" =~ ^[1-9][0-9]*$ ]]; then
	echo "VOXEL_INSTANCES must be a positive integer (got '$VOXEL_INSTANCES')" >&2
	exit 2
elif (( VOXEL_INSTANCES > 210 )); then
	echo "VOXEL_INSTANCES must be <= 210 (got '$VOXEL_INSTANCES')" >&2
	exit 2
fi
if [[ -n "$VOXEL_INSTANCES" ]]; then
	if [[ "$ROUTE_IS_VOXEL" != true ]]; then
		echo "VOXEL_INSTANCES=$VOXEL_INSTANCES requires a phase0_voxel_*.json route" >&2
		exit 2
	fi
	VOXEL_ARGS+=(--voxel-instances "$VOXEL_INSTANCES")
elif [[ "$ROUTE_IS_VOXEL" == true ]]; then
	echo "Voxel route $(basename "$ROUTE") requires VOXEL_INSTANCES=<positive integer>" >&2
	exit 2
fi
OUT_DIR="${BENCH_OUT_DIR:-$ROOT/benchmarks/results}"
mkdir -p "$OUT_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ "${BENCH_GODOT_SKIP_BUILD:-0}" != "1" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

	# Ensure the extension is registered in a clean worktree. Godot 4.7 can
	# abort the first headless import while creating the project cache; retry
	# once.
	if ! timeout "$GODOT_TIMEOUT" "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
		timeout "$GODOT_TIMEOUT" "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
	fi
fi

GODOT_FLAGS=()
if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
	echo "No display detected; running headless. Frame times are not representative of rendering." >&2
	GODOT_FLAGS+=(--headless)
fi

for run in $(seq 1 "$RUNS"); do
	OUT="$TMP/run_$run.json"
	if timeout "$GODOT_TIMEOUT" "$GODOT_BIN" "${GODOT_FLAGS[@]}" --path "$ROOT/godot" res://benchmark.tscn -- \
		--route "$ROUTE" \
		--output "$OUT" --duration "$DURATION" --warmup "$WARMUP" ${CITY_ARGS[@]+"${CITY_ARGS[@]}"} ${VOXEL_ARGS[@]+"${VOXEL_ARGS[@]}"} >/dev/null; then
		:
	else
		status=$?
		message="Godot run $run failed or timed out after ${GODOT_TIMEOUT}s (exit $status)"
		echo "$message" >&2
		if [[ "$JSON" -eq 1 ]]; then
			emit_godot_error "$run" "$(bounded "$message" 240)"
		fi
		exit "$status"
	fi
done

if [[ "$(basename "$ROUTE")" == "phase0_flyover.json" ]]; then
	SUMMARY="$OUT_DIR/godot_phase0_summary.json"
else
	SUMMARY="$OUT_DIR/godot_$(basename "$ROUTE" .json)_summary.json"
fi

python3 - "$TMP" "$SUMMARY" "$RUNS" "$JSON" "$DURATION" "$(basename "$ROUTE")" <<'PY'
import json
import pathlib
import statistics
import sys
from datetime import datetime, timezone

tmp = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
runs = int(sys.argv[3])
json_mode = sys.argv[4] == "1"
duration = int(sys.argv[5])
route_name = sys.argv[6]
records = [json.loads((tmp / f"run_{run}.json").read_text()) for run in range(1, runs + 1)]

def med(key):
    return statistics.median(record["results"][key] for record in records)

def med_stream(key):
    return statistics.median((record.get("streaming") or {}).get(key, 0) for record in records)

chunks = [
    int(value)
    for record in records
    if (value := record.get("chunks_loaded")) is not None
]
stream_records = [record.get("streaming") or {} for record in records]
commit_checksums = [str(stream.get("commit_checksum", "")) for stream in stream_records]
commit_counts = [int(stream.get("commit_count", 0)) for stream in stream_records]
city_records = [record.get("city") for record in records if record.get("city")]
voxel_records = [
    record.get("voxel_instances")
    for record in records
    if record.get("voxel_instances")
]

result = {
    "format_version": 1,
    "suite": "phase0_godot_route",
    "generated_at": datetime.now(timezone.utc).isoformat(),
    "runs": runs,
    "duration_s": records[0].get("duration_s"),
    "warmup_s": records[0].get("warmup_s"),
    "headless": records[0].get("headless", False),
    "hardware": records[0].get("hardware", {}),
    "engine": records[0].get("engine", {}),
    "route": records[0].get("route"),
    "results": {
        "fps_avg": med("fps_avg"),
        "fps_low_1pct": med("fps_low_1pct"),
        "frametime_ms_avg": med("frametime_ms_avg"),
        "frametime_ms_median": med("frametime_ms_median"),
        "frametime_ms_p95": med("frametime_ms_p95"),
        "frametime_ms_p99": med("frametime_ms_p99"),
        "hitches_16ms": med("hitches_16ms"),
        "chunks_loaded_min": min(chunks) if chunks else None,
        "chunks_loaded_median": statistics.median(chunks) if chunks else None,
        "chunks_loaded_max": max(chunks) if chunks else None,
        "chunks_requested_median": med_stream("chunks_requested") if chunks else None,
        "chunks_applied_median": med_stream("chunks_applied") if chunks else None,
        "chunks_dropped_median": med_stream("chunks_dropped") if chunks else None,
        "chunks_ready_median": med_stream("chunks_ready") if chunks else None,
        "chunks_pending_median": med_stream("chunks_pending") if chunks else None,
        "commit_checksums": commit_checksums if chunks else None,
        "commit_counts": commit_counts if chunks else None,
        "commit_order_stable": len(set(commit_checksums)) == 1 if chunks else None,
    },
}
if city_records:
    city = dict(city_records[0])
    for key in ("build_ms", "layout_ms", "buffer_ms"):
        city[key] = statistics.median(float(item.get(key, 0.0)) for item in city_records)
    result["city"] = city
    result["results"].update({
        "city_build_ms": city["build_ms"],
        "city_layout_ms": city["layout_ms"],
        "city_buffer_ms": city["buffer_ms"],
    })
if voxel_records:
    voxel = dict(voxel_records[0])
    for key in ("build_ms", "mesh_build_ms", "buffer_ms"):
        voxel[key] = statistics.median(float(item.get(key, 0.0)) for item in voxel_records)
    result["voxel_instances"] = voxel
    result["results"].update({
        "voxel_build_ms": voxel["build_ms"],
        "voxel_mesh_build_ms": voxel["mesh_build_ms"],
        "voxel_buffer_ms": voxel["buffer_ms"],
    })
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(result, indent=2) + "\n")

if json_mode:
    per_run = [
        {
            "chunks_loaded": record.get("chunks_loaded"),
            "city": record.get("city"),
            "results": record.get("results", {}),
            "run": index,
            "streaming": record.get("streaming"),
            "voxel_instances": record.get("voxel_instances"),
        }
        for index, record in enumerate(records, start=1)
    ]
    print(json.dumps({
        "duration": duration,
        "medians": result["results"],
        "per_run": per_run,
        "route": route_name,
        "runs": runs,
        "status": "ok",
    }, sort_keys=True, separators=(",", ":"), ensure_ascii=True))
else:
    print(json.dumps(result, indent=2))
    print(f"BENCHMARK_RESULT {out}")
PY
